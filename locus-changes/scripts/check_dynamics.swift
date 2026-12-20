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
        precondition(FlightPlan.minimumDistanceMeters == 1_000)
        let origin = point(0, 0)
        precondition(FlightPlan.build(from: origin, to: point(999, 0)) == nil)
        precondition(FlightPlan.build(from: origin, to: point(.nan, 0)) == nil)
        for distance in [1_000.0, 3_500, 10_000, 19_999, 20_000, 100_000, 600_000] {
            let destination = point(distance, 0)
            let plan = FlightPlan.build(from: origin, to: destination)!
            let lengths = RouteTiming.segmentLengths(plan.points)
            precondition(plan.points.first == origin && plan.points.last == destination)
            precondition(lengths.allSatisfy { $0 > 0 } && lengths.count <= 9_000)
            precondition(abs(lengths.reduce(0, +) / distance - 1) < 1e-5)
            precondition(plan.altitudes.count == plan.points.count && plan.segmentMPH.count == lengths.count)
            precondition(plan.altitudes.first == 0 && plan.altitudes.last == 0)
            precondition(plan.altitudes.allSatisfy { (0...11_000).contains($0) })
            let peak = plan.altitudes.max()!
            let cruise = plan.segmentMPH.max()!
            precondition(peak > 0 && plan.altitudes.filter { $0 == peak }.count > 1)
            precondition(cruise > 60 && plan.segmentMPH.filter { $0 == cruise }.count > 1)
            precondition(plan.segmentMPH.last! < 3)
            for profile in [plan.segmentMPH, plan.altitudes] {
                let top = profile.firstIndex(of: profile.max()!)!
                precondition(zip(profile, profile.dropFirst()).enumerated().allSatisfy { i, pair in
                    i < top ? pair.0 <= pair.1 : pair.0 >= pair.1
                })
            }
        }

        let west = RoutePoint(latitude: 10, longitude: 179.9)
        let east = RoutePoint(latitude: 10, longitude: -179.9)
        let crossing = FlightPlan.build(from: west, to: east)!
        precondition(crossing.points.allSatisfy { $0.isValid && abs($0.longitude) >= 179.9 })
        let direct = RouteTiming.segmentLengths([west, east])[0]
        precondition(abs(RouteTiming.segmentLengths(crossing.points).reduce(0, +) - direct) < 0.01)
        let antipode = FlightPlan.build(from: origin, to: RoutePoint(latitude: 0, longitude: 180))!
        precondition(antipode.points.allSatisfy(\.isValid) && antipode.points.count <= 9_001)
        precondition(RouteTiming.segmentLengths(antipode.points).allSatisfy { $0 > 0 && $0 < 2_500 })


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
