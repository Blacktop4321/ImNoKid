import CoreLocation
import Foundation
import MapKit

struct RoadRoute: Identifiable {
    let id = UUID()
    let name: String
    let coordinates: [CLLocationCoordinate2D]
    let roadClasses: [RoadClass]?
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
                .map { sampledRoute($0, mode: mode) }
        }

        let stops = [start] + waypoints + [end]
        var coordinates: [CLLocationCoordinate2D] = []
        var classes: [RoadClass]? = mode == .drive ? [] : nil
        var distance = 0.0
        var expectedTravelTime = 0.0
        for (origin, destination) in zip(stops, stops.dropFirst()) {
            try Task.checkCancellation()
            let separation = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
                .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
            guard separation >= 1 else { continue }
            let routes = try await directions(from: origin, to: destination, mode: mode, alternatives: false)
            let route = routes[0]
            let leg = sampledRoute(route, mode: mode)
            let overlap = mode == .drive && joins(coordinates.last, leg.coordinates.first)
            if let legClasses = leg.roadClasses {
                if !coordinates.isEmpty && !overlap { classes?.append(legClasses[0]) }
                classes?.append(contentsOf: legClasses)
            } else {
                classes = nil
            }
            coordinates.append(contentsOf: leg.coordinates.dropFirst(overlap ? 1 : 0))
            distance += route.distance
            expectedTravelTime += route.expectedTravelTime
        }
        guard coordinates.count >= 2 else { throw noRoute }
        return [RoadRoute(name: "Via map points", coordinates: coordinates, roadClasses: classes,
                          distance: distance, expectedTravelTime: expectedTravelTime)]
    }

    private static func joins(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Bool {
        guard let a, let b else { return false }
        return CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) <= 1
    }

    @MainActor
    private static func sampledRoute(_ route: MKRoute, mode: TravelMode) -> RoadRoute {
        var coordinates: [CLLocationCoordinate2D] = []
        var classes: [RoadClass] = []
        if mode == .drive {
            for step in route.steps where step.polyline.pointCount >= 2 {
                let points = sample(polyline: step.polyline, every: 12)
                let road = RoadClassifier.roadClass(instructions: step.instructions, distanceMeters: step.distance)
                let overlap = joins(coordinates.last, points.first)
                for point in points.dropFirst(overlap ? 1 : 0) {
                    if !coordinates.isEmpty { classes.append(road) }
                    coordinates.append(point)
                }
            }
        }
        let fallback = coordinates.count < 2
        return RoadRoute(name: route.name,
                         coordinates: fallback ? sample(polyline: route.polyline, every: 12) : coordinates,
                         roadClasses: fallback ? nil : classes,
                         distance: route.distance, expectedTravelTime: route.expectedTravelTime)
    }

    @MainActor
    private static func directions(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        mode: TravelMode,
        alternatives: Bool
    ) async throws -> [MKRoute] {
        guard mode != .fly else { throw noRoute }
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
