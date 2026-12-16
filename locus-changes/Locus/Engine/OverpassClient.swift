import Foundation

enum OverpassClient {
    static func profile(route: [RoutePoint]) async throws -> OSMRouteProfile {
        let elements = try await fetch(route: route)
        try Task.checkCancellation()
        let worker = Task.detached(priority: .utility) {
            OSMRouteMatcher.match(route: route, elements: elements)
        }
        return await worker.value
    }

    static func fetch(route: [RoutePoint]) async throws -> OSMElements {
        guard route.allSatisfy(\.isValid) else { throw URLError(.badURL) }
        let points = OSMRouteMatcher.simplify(route, toleranceMeters: 5)
        var result = OSMElements()
        var start = 0
        while start + 1 < points.count {
            try Task.checkCancellation()
            let end = min(start + 250, points.count)
            let chunk = try await request(points[start..<end])
            result.merge(chunk)
            start = end - 1
        }
        return result
    }

    private static func request(_ points: ArraySlice<RoutePoint>) async throws -> OSMElements {
        let locale = Locale(identifier: "en_US_POSIX")
        let coordinates = points.map {
            String(format: "%.6f,%.6f", locale: locale, $0.latitude, $0.longitude)
        }.joined(separator: ",")
        let query = """
        [out:json][timeout:60];
        way(around:20,\(coordinates))[highway~"^(motorway|motorway_link|trunk|trunk_link|primary|primary_link|secondary|secondary_link|tertiary|tertiary_link|unclassified|residential|living_street|service)$"]->.w;
        node(around:15,\(coordinates))[highway~"^(traffic_signals|stop)$"]->.s;
        .w out body geom;
        .s out body;
        """
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let body = query.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://overpass-api.de/api/interpreter") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = Data("data=\(body)".utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("RimoSpoof/1.5 (iOS)", forHTTPHeaderField: "User-Agent")
        var retried = false
        while true {
            try Task.checkCancellation()
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let code = http.statusCode
            if code == 200 { return try JSONDecoder().decode(OSMElements.self, from: data) }
            let busy = code == 429 || code == 504
            if busy && !retried {
                retried = true
                try await Task.sleep(nanoseconds: 3_000_000_000)
                continue
            }
            let message = busy ? "OpenStreetMap server busy" : "OpenStreetMap request failed"
            throw NSError(domain: "Overpass", code: code,
                          userInfo: [NSLocalizedDescriptionKey: "\(message) (HTTP \(code))"])
        }
    }
}
