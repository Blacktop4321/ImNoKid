import Foundation

enum FlightPlan {
    static let minimumDistanceMeters = 1_000.0

    static func build(from: RoutePoint, to: RoutePoint)
        -> (points: [RoutePoint], segmentMPH: [Double], altitudes: [Double])? {
        let distance = RouteTiming.segmentLengths([from, to])[0]
        guard distance >= minimumDistanceMeters else { return nil }

        // Below 20 km, shorten the rolls and scale speed by the square root of
        // runway length. This keeps acceleration similar even on a 1 km demo.
        let scale = min(1, distance / 20_000)
        let takeoff = 2_000 * scale
        let touchdown = distance - 1_500 * scale
        let airborne = touchdown - takeoff
        let rotationMPH = 165 * sqrt(scale)
        let landingMPH = 160 * sqrt(scale)
        let cruiseMPH = min(530, 280 + max(0, distance / 1_000 - 100) * 0.5) * sqrt(scale)
        // Leave a level cruise between the climb and descent on short flights.
        let height = min(11_000, airborne * 0.018)
        func airborneProfile(_ x: Double) -> (mph: Double, altitude: Double) {
            let climb = (x - takeoff) * 0.055 / height
            let descent = (touchdown - x) * 0.05 / height
            let t = min(1, climb, descent)
            let smooth = t * t * (3 - 2 * t)
            let runwayMPH = climb < descent ? rotationMPH : landingMPH
            return (runwayMPH + (cruiseMPH - runwayMPH) * smooth, height * smooth)
        }

        // Slerp in an orthonormal basis of the great-circle plane.
        let radians = Double.pi / 180
        func vector(_ point: RoutePoint) -> SIMD3<Double> {
            let lat = point.latitude * radians
            let lon = point.longitude * radians
            return SIMD3(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
        }
        let a = vector(from)
        let b = vector(to)
        let dot = a.x * b.x + a.y * b.y + a.z * b.z
        let tangent = b - a * dot
        let length = hypot(hypot(tangent.x, tangent.y), tangent.z)
        let angle = atan2(length, dot)
        // Antipodes have no unique course. Start due east in that case.
        let east = SIMD3(-sin(from.longitude * radians), cos(from.longitude * radians), 0.0)
        let direction = length > 1e-12 ? tangent / length : east
        func point(_ x: Double) -> RoutePoint {
            let theta = angle * (x / distance)
            let v = a * cos(theta) + direction * sin(theta)
            return RoutePoint(latitude: atan2(v.z, hypot(v.x, v.y)) / radians,
                              longitude: atan2(v.y, v.x) / radians)
        }

        var points = [from]
        var altitudes = [0.0]
        var speeds: [Double] = []

        // Sample the rolls at roughly one-second intervals of constant
        // acceleration. Each segment's mean speed reproduces its travel time.
        func appendRoll(start: Double, end: Double, fromMPH: Double, toMPH: Double) {
            let mean = MovementSpeed.metersPerSecond(forMPH: (fromMPH + toMPH) / 2)
            let count = Int(ceil((end - start) / mean))
            for i in 1...count {
                let t = Double(i) / Double(count)
                let fraction = t * (2 * fromMPH + (toMPH - fromMPH) * t) / (fromMPH + toMPH)
                let x = i == count ? end : start + (end - start) * fraction
                points.append(x == distance ? to : point(x))
                altitudes.append(0)
                speeds.append(fromMPH + (toMPH - fromMPH) * (Double(i) - 0.5) / Double(count))
            }
        }
        appendRoll(start: 0, end: takeoff, fromMPH: 12, toMPH: rotationMPH)

        // Keep enough samples to resolve the climb on the shortest route
        // and leave room for both rolls within the 9,000-segment budget.
        let count = min(8_900, max(40, Int(ceil(airborne / 150))))
        for i in 1...count {
            let x = takeoff + airborne * Double(i) / Double(count)
            let midpoint = takeoff + airborne * (Double(i) - 0.5) / Double(count)
            points.append(point(x))
            altitudes.append(i == count ? 0 : airborneProfile(x).altitude)
            speeds.append(airborneProfile(midpoint).mph)
        }
        appendRoll(start: touchdown, end: distance, fromMPH: landingMPH, toMPH: 0)
        return (points, speeds, altitudes)
    }
}
