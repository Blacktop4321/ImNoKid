import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum OverpassClient {
    static func profile(route: [RoutePoint]) async throws -> OSMRouteProfile {
        let elements = try await fetch(route: route)
        try Task.checkCancellation()
        let worker = Task.detached(priority: .utility) {
            OSMRouteMatcher.match(route: route, elements: elements)
        }
        let profile = await worker.value
        try Task.checkCancellation()
        return profile
    }

    static func fetch(route: [RoutePoint]) async throws -> OSMElements {
        guard route.allSatisfy(\.isValid) else { throw URLError(.badURL) }
        var result = OSMElements()
        for points in chunks(route) {
            try Task.checkCancellation()
            result.merge(try await request(points))
        }
        return result
    }

    /// Overlap each query by one point, so a junction at a boundary is included
    /// from both directions. Keep long straight roads within the distance budget too.
    static func chunks(_ route: [RoutePoint]) -> [ArraySlice<RoutePoint>] {
        let lengths = RouteTiming.segmentLengths(route)
        var start = 0, distance = 0.0
        var chunks = [ArraySlice<RoutePoint>]()
        func append(through end: Int) {
            let points = OSMRouteMatcher.simplify(Array(route[start...end]), toleranceMeters: 2)
            var lower = 0
            while lower + 1 < points.count {
                let upper = min(lower + 250, points.count)
                chunks.append(points[lower..<upper])
                lower = upper - 1
            }
            start = end
            distance = 0
        }
        for (i, length) in lengths.enumerated() {
            distance += length
            if distance >= 15_000 || i + 1 == lengths.count { append(through: i + 1) }
        }
        return chunks
    }

    static func query(_ points: ArraySlice<RoutePoint>) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let coordinates = points.map {
            String(format: "%.6f,%.6f", locale: locale, $0.latitude, $0.longitude)
        }.joined(separator: ",")
        return """
        [out:json][timeout:60];
        way(around:32,\(coordinates))[highway~"^(motorway|motorway_link|trunk|trunk_link|primary|primary_link|secondary|secondary_link|tertiary|tertiary_link|unclassified|residential|living_street|service|road)$"]->.w;
        (
          node(around:24,\(coordinates))[highway~"^(traffic_signals|stop)$"];
          node(around:24,\(coordinates))[crossing=traffic_signals];
          node(around:24,\(coordinates))[~"^traffic_sign(:(forward|backward))?$"~"(^|[;, ])(stop|US:R1-1)([;, ]|$)",i];
        )->.s;
        .w out body geom;
        .s out body;
        """
    }

    private static func request(_ points: ArraySlice<RoutePoint>) async throws -> OSMElements {
        let query = query(points)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let body = query.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://overpass-api.de/api/interpreter") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 75)
        request.httpMethod = "POST"
        request.httpBody = Data("data=\(body)".utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("RimoSpoof/1.9 (iOS)", forHTTPHeaderField: "User-Agent")
        var retried = false
        while true {
            try Task.checkCancellation()
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let code = http.statusCode
            if code == 200 {
                do { return try JSONDecoder().decode(OSMElements.self, from: data) }
                catch {
                    throw NSError(domain: "Overpass", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "The road server returned incomplete data. Retry the lookup or edit the route manually."
                    ])
                }
            }
            let busy = code == 429 || code == 504
            if busy && !retried {
                retried = true
                let delay = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 5
                if delay > 60 { throw URLError(.resourceUnavailable) }
                try await Task.sleep(nanoseconds: UInt64(max(3, delay)) * 1_000_000_000)
                continue
            }
            let message = busy ? "OpenStreetMap server busy" : "OpenStreetMap request failed"
            throw NSError(domain: "Overpass", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "\(message) (HTTP \(code))"])
        }
    }
}
