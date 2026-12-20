import Foundation

@main
struct RoadEditChecks {
    static func main() throws {
        let points = (0...4).map { RoutePoint(latitude: 0, longitude: Double($0) / 1000) }
        let pause = RouteStop(distance: 130, kind: .recordedStop, fixedWait: 19)
        let sign = RouteStop(distance: 130, kind: .stopSign)
        let light = RouteStop(distance: 340, kind: .trafficSignal)
        let hints = RouteSpeedHints(roadClasses: [.residential, .residential, .mainRoad, .mainRoad],
                                    recordedMPH: [20, 21, 22, 23], speedLimitMPH: [20, nil, 40, nil],
                                    stops: [pause, sign, light], altitudes: [10, 11, 12, 13, 14])
        var edits = RoadEdits()
        precondition(edits.isEmpty && edits.applying(to: hints, points: points) == hints)
        edits.setLimit(35, segments: 1..<4)
        edits.setLimit(25, segments: 2..<3)
        precondition(edits.hasSpeedEdits)
        let speeds = edits.applying(to: hints, points: points)
        precondition(speeds.speedLimitMPH == [20, 35, 25, 35])
        precondition(speeds.stops == hints.stops && speeds.roadClasses == hints.roadClasses)
        precondition(speeds.altitudes == hints.altitudes && speeds.recordedMPH == hints.recordedMPH)
        precondition(edits.applying(to: .none, points: points).speedLimitMPH == [nil, 35, 25, 35])
        edits.undo()
        precondition(edits.applying(to: hints, points: points).speedLimitMPH == [20, 35, 35, 35])

        // The same local changes survive a map result arriving late.
        edits.setControl(.trafficSignal, at: 133)
        edits.setControl(.stopSign, at: 55)
        let correction = RouteStop(distance: 133, kind: .trafficSignal)
        let added = RouteStop(distance: 55, kind: .stopSign)
        precondition(edits.applying(to: .none, points: points).stops == [added, correction])
        precondition(edits.applying(to: hints, points: points).stops == [added, pause, correction, light])
        edits.removeControl(light)
        edits.removeControl(pause)
        edits.setControl(.recordedStop, at: 100)
        let result = edits.applying(to: hints, points: points)
        precondition(result.stops == [added, pause, correction])
        precondition(result.validated(segmentCount: 4) == result)
        precondition(SegmentSpeeds.mph(segment: 1, source: .roadType, hints: result,
                                       roadMPH: { $0.defaultMPH }, targetMPH: 10) == 35)
        precondition(SegmentSpeeds.mph(segment: 1, source: .recorded, hints: result,
                                       roadMPH: { $0.defaultMPH }, targetMPH: 10) == 21)
        let drive = ScheduledRoute(name: "Edited road", points: points, startsAt: Date(),
                                   speedMPH: 45, variationEnabled: false, travelMode: "drive",
                                   injectionMode: "coordinates", roadClasses: result.roadClasses,
                                   recordedMPH: result.recordedMPH, speedSource: "roadType",
                                   speedLimitMPH: result.speedLimitMPH, stops: result.stops,
                                   altitudes: result.altitudes)
        let data = try JSONEncoder().encode(drive)
        let saved = try JSONDecoder().decode(ScheduledRoute.self, from: data)
        precondition(saved.isValid && saved.hints == result)
        let travel = RouteTiming.seconds(distance: drive.distance / 4, speedMPH: 20)
            + RouteTiming.seconds(distance: 3 * drive.distance / 4, speedMPH: 35)
        precondition(abs(saved.duration - travel - 19 - 2.75 - 13.5) < 1e-6)
        edits.undo()
        precondition(edits.applying(to: hints, points: points).stops?.last == light)
        edits = RoadEdits()
        edits.removeControl(sign)
        precondition(!edits.hasSpeedEdits)
        precondition(edits.applying(to: hints, points: points).stops == [pause, light])
        edits.undo()
        edits.undo()
        precondition(edits.isEmpty && edits.applying(to: hints, points: points) == hints)

        edits.setLimit(.nan, segments: 0..<1)
        edits.setLimit(500, segments: 0..<1)
        edits.setLimit(30, segments: -1..<2)
        edits.setLimit(30, segments: 1..<1)
        edits.setControl(.stopSign, at: .infinity)
        edits.setControl(.stopSign, at: 0)
        precondition(edits.isEmpty)
        edits.setControl(.stopSign, at: 500)
        edits.setLimit(30, segments: 1..<5)
        precondition(edits.applying(to: hints, points: points) == hints)
        precondition(edits.applying(to: .none, points: []) == .none)

        let path = RouteGeometry([points[0]] + points + [points[4]])
        let halfway = path.distance(nearestTo: RoutePoint(latitude: 0.0001, longitude: 0.0015))!
        precondition(abs(halfway - path.cumulative.last! * 0.375) < 1e-6)
        precondition(path.segment(at: 0) == 1)
        precondition(path.segment(at: halfway) == 2)
        precondition(path.segment(at: path.cumulative[3]) == 3)
        precondition(path.segment(at: path.cumulative.last!) == 4)
        precondition(RouteGeometry([]).distance(nearestTo: points[0]) == nil)
        precondition(RouteGeometry([points[0], points[0]]).segment(at: 0) == nil)
        let crossing = RouteGeometry([RoutePoint(latitude: 0, longitude: 179.9),
                                      RoutePoint(latitude: 0, longitude: -179.9)])
        let center = crossing.distance(nearestTo: RoutePoint(latitude: 0, longitude: 180))!
        precondition(abs(center - crossing.cumulative.last! / 2) < 1e-6)
        print("Road corrections, undo, recorded pauses and route selection checks passed.")
    }
}
