import Foundation

@main
struct DynamicsChecks {
    static func main() {
        func point(_ east: Double, _ north: Double) -> RoutePoint {
            RoutePoint(latitude: north / 111_195, longitude: east / 111_195)
        }
        let straight = (0..<10_000).map { point(Double($0) * 12, 0) }
        let caps = CurveSpeed.caps(points: straight)
        precondition(caps.count == 9999 && caps.allSatisfy { $0 == .infinity })
        // A dense track exercises the moving windows even when no point is 15 m away.
        let dense = (0..<10_000).map { point(Double($0) / 1000, 0) }
        precondition(CurveSpeed.caps(points: dense).count == 9999)
        var corner = [point(-24, 0), point(-12, 0)]
        for i in 0...3 {
            let angle = Double(i) * .pi / 6
            corner.append(point(22 * sin(angle), 22 * (1 - cos(angle))))
        }
        corner += [point(22, 34), point(22, 46)]
        let limit = CurveSpeed.caps(points: corner).min()!
        precondition(abs(limit / sqrt(2.5 * 20) - 1) < 0.3)
        let approach = LookAhead.cap(lengths: [150, 500, 10], segment: 0, distanceInSegment: 50) {
            [40.0, 10, 1][$0]
        }
        precondition(abs(approach - sqrt(600.0)) < 1e-8)

        var drift = SpeedDrift()
        var jitter = GPSJitter()
        for i in 0..<10_000 {
            let sample = Double(i % 101) / 100
            let value = drift.step(elapsed: 0.5, random: sample)
            precondition((0.9...1.1).contains(value))
            jitter.step(sample, Double(i % 4) / 4)
            precondition(abs(jitter.east) <= 8 && abs(jitter.north) <= 8)
            precondition((3...15).contains(jitter.horizontalAccuracy))
        }
        precondition(MovementSpeed.normalizedSegmentMPH(530) == 530)
        precondition(MovementSpeed.normalizedSegmentMPH(750) == 700)
        precondition(MovementSpeed.normalizedSegmentMPH(.nan) == 0.5)
        precondition(MovementSpeed.normalizedMPH(530) == 200)
        precondition(FlightPlan.build(from: point(0, 0), to: point(10_000, 0)) == nil)
        let jfk = RoutePoint(latitude: 40.6413, longitude: -73.7781)
        let lax = RoutePoint(latitude: 33.9416, longitude: -118.4085)
        let flight = FlightPlan.build(from: jfk, to: lax)!
        precondition(flight.points.count <= 9001 && flight.points.first == jfk && flight.points.last == lax)
        precondition(flight.altitudes.first == 0 && flight.altitudes.last == 0)
        precondition(flight.altitudes.max()! == 11_000 && flight.segmentMPH.max()! == 530)
        precondition(flight.segmentMPH.first! <= 30 && flight.segmentMPH.last! <= 30)
        let lengths = RouteTiming.segmentLengths(flight.points)
        let hints = RouteSpeedHints(recordedMPH: flight.segmentMPH, altitudes: flight.altitudes)
        precondition(hints.validated(segmentCount: lengths.count) == hints)
        precondition(hints.validated(segmentCount: lengths.count - 1).altitudes == nil)
        precondition(RouteSpeedHints(altitudes: [0, 20001]).validated(segmentCount: 1).altitudes == nil)
        let seconds = SegmentSpeeds.seconds(lengths: lengths, fromSegment: 0, distanceInSegment: 0) {
            SegmentSpeeds.mph(segment: $0, source: .recorded, hints: hints, roadMPH: { _ in 30 }, targetMPH: 30)
        }
        precondition((4.0...7.0).contains(seconds / 3600))
        print("Driving dynamics, GPS jitter and flight checks passed.")
    }
}
