import Foundation

@main
struct RouteFeatureChecks {
    static func close(_ actual: Double, _ expected: Double) {
        precondition(abs(actual - expected) < 1e-6, "\(actual) != \(expected)")
    }

    static func main() throws {
        checkProfiles()
        checkRecording()
        let legacy = """
        {"id":"FD9877E7-60F8-4FEF-A19C-BD88EA106E10","name":"Old drive",
         "points":[{"latitude":0,"longitude":0},{"latitude":0,"longitude":1}],
         "startsAt":1000,"speedMPH":30,"variationEnabled":false,
         "travelMode":"drive","injectionMode":"coordinates","status":"waiting"}
        """
        var old = try JSONDecoder().decode(ScheduledRoute.self, from: Data(legacy.utf8))
        precondition(old.isValid && old.source == .target && old.hints == .none)
        old.roadClasses = [.mainRoad, .highway]
        precondition(!old.isValid)
        old.roadClasses = [.mainRoad]
        old.speedSource = "roadType"
        old.roadSpeedMPH = ["mainRoad": 37]
        precondition(old.isValid)
        close(old.duration, RouteTiming.seconds(distance: old.distance, speedMPH: 37))
        let v14 = try JSONEncoder().encode(old)
        let previous = try JSONDecoder().decode(ScheduledRoute.self, from: v14)
        precondition(previous.isValid && previous.roadClasses == [.mainRoad])
        precondition(previous.speedLimitMPH == nil && previous.stops == nil)
        old.speedLimitMPH = [25]
        old.stops = [RouteStop(distance: 100, kind: .trafficSignal)]
        let encoded = try JSONEncoder().encode(old)
        let drive = try JSONDecoder().decode(ScheduledRoute.self, from: encoded)
        precondition(drive.isValid && drive.hints == old.hints)
        close(drive.duration, RouteTiming.seconds(distance: drive.distance, speedMPH: 25) + 13.5)
        old.recordedMPH = [18]
        old.speedSource = "recorded"
        close(old.duration, RouteTiming.seconds(distance: old.distance, speedMPH: 18))
        old.travelMode = "fly"
        old.recordedMPH = [530]
        old.altitudes = [0, 11000]
        let flightData = try JSONEncoder().encode(old)
        let flight = try JSONDecoder().decode(ScheduledRoute.self, from: flightData)
        precondition(flight.isValid && flight.hints == old.hints)
        close(flight.duration, flight.distance / (530 * 0.44704))
        old.altitudes = [0]
        precondition(!old.isValid)
        old.altitudes = nil
        old.recordedMPH = [.infinity]
        precondition(!old.isValid)

        // A mile at 30 mph takes two minutes; live speed changes update ETA.
        close(RouteTiming.seconds(distance: 1609.344, speedMPH: 30), 120)
        close(RouteTiming.seconds(distance: 1609.344, speedMPH: 60), 60)
        precondition(RouteTiming.durationText(61) == "1 min 1 sec")
        precondition(RouteTiming.durationText(3600) == "1 hr 0 min")
        precondition(RouteTiming.seconds(distance: .nan, speedMPH: 30) == 0)
        let points = [RoutePoint(latitude: 0, longitude: 179.9),
                      RoutePoint(latitude: 0, longitude: -179.9)]
        let acrossDateLine = RouteTiming.segmentLengths(points).reduce(0, +)
        precondition(acrossDateLine > 22_000 && acrossDateLine < 22_500)

        // Pausing for a minute holds distance; resuming advances normally.
        var progress = PlaybackProgress(segmentLengths: [5, 0, 95], startedAt: 0)
        progress.advance(to: 1, metersPerSecond: 10)
        close(progress.remainingDistance, 90)
        progress.rebaseClock(to: 61)
        close(progress.remainingDistance, 90)
        progress.advance(to: 61.5, metersPerSecond: 10)
        close(progress.remainingDistance, 85)
        var briefPause = PlaybackProgress(segmentLengths: [100], startedAt: 0)
        briefPause.rebaseClock(to: 0.4)
        briefPause.advance(to: 0.5, metersPerSecond: 10)
        close(briefPause.remainingDistance, 99)

        let due = Date(timeIntervalSince1970: 1000)
        var scheduled = ScheduledRoute(name: "Test", points: points, startsAt: due,
            speedMPH: 30, variationEnabled: false, travelMode: "drive", injectionMode: "nativeSpeed")
        precondition(scheduled.isValid)
        precondition(scheduled.decision(at: due.addingTimeInterval(-1), canStartAutomatically: true, isBusy: false) == .wait)
        precondition(scheduled.decision(at: due, canStartAutomatically: true, isBusy: false) == .start)
        precondition(scheduled.decision(at: due, canStartAutomatically: false, isBusy: false) == .needsOpen)
        precondition(scheduled.decision(at: due, canStartAutomatically: true, isBusy: true) == .busy)
        scheduled.status = .ready
        precondition(scheduled.decision(at: due, canStartAutomatically: true, isBusy: false) == .wait)
        let data = try JSONEncoder().encode([scheduled])
        let restored = try JSONDecoder().decode([ScheduledRoute].self, from: data)[0]
        precondition(restored.id == scheduled.id && restored.status == .ready && restored.points == points)
        scheduled.points[0] = RoutePoint(latitude: 91, longitude: 0)
        precondition(!scheduled.isValid)
        print("Speed profiles, recording, ETA, playback, scheduling, and persistence checks passed.")
    }

    static func checkProfiles() {
        for text in ["Merge onto I-95 N", "US-1", "US 101", "Hwy 7", "Take the FREEWAY"] {
            precondition(RoadClassifier.roadClass(instructions: text, distanceMeters: 300) == .highway)
        }
        precondition(RoadClassifier.roadClass(instructions: "Take exit 12", distanceMeters: 300) == .mainRoad)
        precondition(RoadClassifier.roadClass(instructions: "Turn right onto Oak St", distanceMeters: 300) == .residential)
        precondition(RoadClassifier.roadClass(instructions: "Turn left onto Whyte St", distanceMeters: 300) == .residential)
        precondition(RoadClassifier.roadClass(instructions: "", distanceMeters: 2500) == .mainRoad)
        let hints = RouteSpeedHints(roadClasses: [.highway], recordedMPH: [32])
        precondition(hints.validated(segmentCount: 2) == .none)
        func mph(_ source: RouteSpeedSource, _ index: Int, _ profile: RouteSpeedHints) -> Double {
            SegmentSpeeds.mph(segment: index, source: source, hints: profile,
                              roadMPH: { $0.defaultMPH }, targetMPH: 10)
        }
        close(mph(.target, 0, hints), 10)
        close(mph(.roadType, 0, hints), 65)
        close(mph(.recorded, 0, hints), 32)
        close(mph(.roadType, 0, .none), 10)
        close(mph(.recorded, -1, hints), 10)
        close(mph(.roadType, 1, hints), 10)
        // A missing recording falls back to road types, matching what the planner shows.
        let roads = RouteSpeedHints(roadClasses: [.residential], recordedMPH: nil)
        precondition(roads.availableSource(.recorded) == .roadType)
        close(mph(.recorded, 0, roads), 25)
        precondition(RouteSpeedHints.none.availableSource(.roadType) == .target)
        let seconds = SegmentSpeeds.seconds(lengths: [100, 1609.344, .nan, -1, 1609.344],
                                            fromSegment: 1, distanceInSegment: 804.672) { $0 == 1 ? 30 : 60 }
        close(seconds, 120)
        close(MovementSpeed.ramped(current: 5, target: 20, elapsed: 2), 10)
        close(MovementSpeed.ramped(current: 20, target: 5, elapsed: 2), 13)
        close(MovementSpeed.ramped(current: 5, target: 6, elapsed: 2), 6)
    }

    static func checkRecording() {
        func fix(_ latitude: Double, _ time: Double, speed: Double = 4, accuracy: Double = 5) -> RecordedFix {
            RecordedFix(latitude: latitude, longitude: 0, timestamp: Date(timeIntervalSince1970: time),
                        speed: speed, horizontalAccuracy: accuracy)
        }
        let a = fix(0, 1)
        let b = fix(0.0001, 3, speed: 6)
        precondition(RouteRecording.shouldAccept(a, after: nil))
        precondition(RouteRecording.shouldAccept(b, after: a))
        precondition(!RouteRecording.shouldAccept(fix(0, 1, accuracy: 31), after: nil))
        precondition(!RouteRecording.shouldAccept(fix(0, 1, accuracy: -1), after: nil))
        precondition(!RouteRecording.shouldAccept(fix(91, 1), after: nil))
        precondition(!RouteRecording.shouldAccept(fix(0.00001, 2), after: a))
        precondition(!RouteRecording.shouldAccept(fix(0.0001, 1), after: a))
        precondition(!RouteRecording.shouldAccept(fix(0.001, 2), after: a))
        close(RouteRecording.segmentMPH(from: a, to: b), MovementSpeed.mph(forMetersPerSecond: 5))
        close(RouteRecording.segmentMPH(from: a, to: fix(0.0001, 3, speed: -1)),
              MovementSpeed.mph(forMetersPerSecond: a.distance(to: b) / 2))
        precondition(!RouteRecording.shouldAccept(fix(0.0001, 3, speed: 0.2), after: a))
        close(RouteRecording.segmentMPH(from: fix(0, 1, speed: 0), to: fix(0.0001, 3, speed: 0.4)),
              MovementSpeed.mph(forMetersPerSecond: a.distance(to: b) / 2))
        precondition(RouteRecording.makeRoute(name: "Short", recordedAt: a.timestamp, fixes: [a]) == nil)
        let route = RouteRecording.makeRoute(name: "Drive", recordedAt: a.timestamp, fixes: [a, b])
        precondition(route?.isValid == true)
        close(route?.averageMPH ?? 0, MovementSpeed.mph(forMetersPerSecond: 5))
    }
}
