import Foundation

enum FlightPlan {
    static func build(from: RoutePoint, to: RoutePoint)
        -> (points: [RoutePoint], segmentMPH: [Double], altitudes: [Double])? {
        let distance = RouteTiming.segmentLengths([from, to])[0]
        guard distance >= 20_000 else { return nil }
        let cruise = min(530, max(280, 280 + (distance / 1000 - 100) * 0.5))
        let airborne = distance - 3500
        let requiredRun = 1.0 / 0.055 + 1.0 / 0.05
        let height = min(11_000, 0.04 * distance, airborne / requiredRun)
        let touchdown = distance - 1500
        func profile(_ x: Double) -> (mph: Double, altitude: Double) {
            if x <= 2000 { return (20 + 145 * x / 2000, 0) }
            if x >= touchdown { return (20 + 140 * (distance - x) / 1500, 0) }
            let climb = (x - 2000) * 0.055 / height
            let descent = (touchdown - x) * 0.05 / height
            let t = min(1, climb, descent)
            let smooth = t * t * (3 - 2 * t)
            let runway = climb < descent ? 165.0 : 160.0
            return (runway + (cruise - runway) * smooth, height * smooth)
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

        let spacing = max(150, distance / 9000)
        let count = min(9000, Int(ceil(distance / spacing)))
        var points = [from]
        var altitudes = [0.0]
        var speeds: [Double] = []
        var previous = 0.0
        // Reserve near-150 m samples for both rolls even on long flights.
        func appendLeg(to end: Double, segments: Int) {
            let start = previous
            for i in 1...segments {
                let x = i == segments ? end : start + (end - start) * Double(i) / Double(segments)
                points.append(x == distance ? to : point(x))
                altitudes.append(profile(x).altitude)
                speeds.append(profile((previous + x) / 2).mph)
                previous = x
            }
        }
        appendLeg(to: 2000, segments: 14)
        appendLeg(to: touchdown, segments: count - 24)
        appendLeg(to: distance, segments: 10)
        return (points, speeds, altitudes)
    }
}
