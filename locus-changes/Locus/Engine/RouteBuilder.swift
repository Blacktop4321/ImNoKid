import CoreLocation
import Foundation
import MapKit

struct RoadRoute: Identifiable {
    let id = UUID()
    let name: String
    let coordinates: [CLLocationCoordinate2D]
    let distance: CLLocationDistance
    let expectedTravelTime: TimeInterval

    var estimatedSpeedMPH: Double? {
        guard expectedTravelTime.isFinite, expectedTravelTime > 0,
              distance.isFinite, distance > 0 else { return nil }
        return MovementSpeed.mph(forMetersPerSecond: distance / expectedTravelTime)
    }
}

enum RouteBuilder {
    @MainActor
    static func roadRoutes(
        from start: CLLocationCoordinate2D,
        through waypoints: [CLLocationCoordinate2D],
        to end: CLLocationCoordinate2D,
        mode: TravelMode
    ) async throws -> [RoadRoute] {
        if waypoints.isEmpty {
            return try await directions(from: start, to: end, mode: mode, alternatives: true)
                .map { route in
                    RoadRoute(name: route.name, coordinates: sample(polyline: route.polyline, every: 12),
                              distance: route.distance, expectedTravelTime: route.expectedTravelTime)
                }
        }

        let stops = [start] + waypoints + [end]
        var coordinates: [CLLocationCoordinate2D] = []
        var distance = 0.0
        var expectedTravelTime = 0.0
        for (origin, destination) in zip(stops, stops.dropFirst()) {
            try Task.checkCancellation()
            let separation = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
                .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
            guard separation >= 1 else { continue }
            let routes = try await directions(from: origin, to: destination, mode: mode, alternatives: false)
            let route = routes[0]
            coordinates.append(contentsOf: sample(polyline: route.polyline, every: 12))
            distance += route.distance
            expectedTravelTime += route.expectedTravelTime
        }
        guard coordinates.count >= 2 else { throw noRoute }
        return [RoadRoute(name: "Via map points", coordinates: coordinates,
                          distance: distance, expectedTravelTime: expectedTravelTime)]
    }

    @MainActor
    private static func directions(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        mode: TravelMode,
        alternatives: Bool
    ) async throws -> [MKRoute] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
        request.transportType = mode.mkTransportType
        request.requestsAlternateRoutes = alternatives
        let result = try await MKDirections(request: request).calculate()
        let routes = result.routes.filter { $0.polyline.pointCount >= 2 && $0.distance > 0 }
        guard !routes.isEmpty else { throw noRoute }
        return routes
    }

    private static var noRoute: NSError {
        NSError(domain: "RimoSpoof", code: 1, userInfo: [NSLocalizedDescriptionKey: "No route found. Try moving a map point onto the road you want."])
    }

    static func sample(polyline: MKPolyline, every meters: CLLocationDistance) -> [CLLocationCoordinate2D] {
        var coords = [CLLocationCoordinate2D](repeating: .init(), count: polyline.pointCount)
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        return sample(coordinates: coords, every: meters)
    }

    static func sample(coordinates: [CLLocationCoordinate2D], every meters: CLLocationDistance) -> [CLLocationCoordinate2D] {
        guard coordinates.count > 1 else { return coordinates }
        var sampled = [coordinates[0]]
        for (a, b) in zip(coordinates, coordinates.dropFirst()) {
            let dist = CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            let steps = max(1, Int(ceil(dist / meters)))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                sampled.append(CLLocationCoordinate2D(
                    latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: a.longitude + (b.longitude - a.longitude) * t
                ))
            }
        }
        return sampled
    }
}

enum GPXCodec {
    static func parse(_ url: URL) throws -> [CLLocationCoordinate2D] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        var coords: [CLLocationCoordinate2D] = []
        let pattern = #"lat="([^"]+)"[^>]*lon="([^"]+)""#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match,
                  let latR = Range(match.range(at: 1), in: text),
                  let lonR = Range(match.range(at: 2), in: text),
                  let lat = Double(text[latR]),
                  let lon = Double(text[lonR]) else { return }
            coords.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
        // Also support lon before lat
        if coords.isEmpty {
            let alt = #"lon="([^"]+)"[^>]*lat="([^"]+)""#
            let altRegex = try NSRegularExpression(pattern: alt)
            altRegex.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match,
                      let lonR = Range(match.range(at: 1), in: text),
                      let latR = Range(match.range(at: 2), in: text),
                      let lon = Double(text[lonR]),
                      let lat = Double(text[latR]) else { return }
                coords.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
            }
        }
        guard !coords.isEmpty else {
            throw NSError(domain: "RimoSpoof", code: 2, userInfo: [NSLocalizedDescriptionKey: "No track points found in GPX"])
        }
        return coords
    }

    static func export(_ coordinates: [CLLocationCoordinate2D], name: String = "RimoSpoof Route") -> String {
        var body = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="RimoSpoof" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(name)</name>
            <trkseg>

        """
        for c in coordinates {
            body += String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\"></trkpt>\n", c.latitude, c.longitude)
        }
        body += """
            </trkseg>
          </trk>
        </gpx>
        """
        return body
    }
}
