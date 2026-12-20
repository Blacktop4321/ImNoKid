import Foundation

@main
struct RouteFeatureChecks {
    static func close(_ actual: Double, _ expected: Double) {
        precondition(abs(actual - expected) < 1e-6, "\(actual) != \(expected)")
    }

    static func main() throws {
        checkProfiles()
        checkRecording()
        try checkDriveFeatures()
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
        close(old.duration, RouteTiming.seconds(distance: old.distance, speedMPH: 18) + 13.5)
        old.travelMode = "fly"
        old.recordedMPH = [530]
        old.altitudes = [0, 11000]
        let flightData = try JSONEncoder().encode(old)
        let flight = try JSONDecoder().decode(ScheduledRoute.self, from: flightData)
        precondition(flight.isValid && flight.hints == old.hints)
        close(flight.duration, flight.distance / (530 * 0.44704) + 13.5)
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

    static func checkDriveFeatures() throws {
        func fix(_ i: Int, _ seconds: Double, _ speed: Double) -> RecordedFix {
            RecordedFix(latitude: Double(i) / 1000, longitude: 0,
                        timestamp: Date(timeIntervalSince1970: seconds), speed: speed, horizontalAccuracy: 5)
        }
        for duration in [1.0, 30, 600] {
            var state = RecordingAccumulator()
            precondition(state.add(fix(0, 0, 10)))
            precondition(state.add(fix(1, 10, 10)))
            let position = state.distance
            precondition(!state.add(fix(1, 11, 0)))
            precondition(!state.add(fix(1, 11 + duration, 0)))
            let data = try JSONEncoder().encode(state)
            var resumed = try JSONDecoder().decode(RecordingAccumulator.self, from: data)
            precondition(resumed.fixes == state.fixes && resumed.distance == position)
            precondition(resumed.add(fix(2, 21 + duration, 10)))
            if duration < 2 {
                precondition(resumed.stops.isEmpty)
            } else {
                let stop = RouteStop(distance: position, kind: .recordedStop, fixedWait: min(duration, 300))
                precondition(resumed.stops == [stop])
                close(stop.waitSeconds(roll: 0, fraction: 1), min(duration, 300))
            }
        }
        let invalidWaits: [Double?] = [nil, -1, 301, Double.infinity, Double.nan]
        for value in invalidWaits {
            let stop = RouteStop(distance: 1, kind: .recordedStop, fixedWait: value)
            precondition(RouteSpeedHints(stops: [stop]).validated(segmentCount: 1).stops == nil)
        }
        let points = (0...100).map { fix($0, 0, 1).point }
        let speeds = (0..<100).map { $0.isMultiple(of: 2) ? 10.0 : 30.0 }
        let original = RecordedRoute(name: "Old", recordedAt: Date(), points: points, segmentMPH: speeds)
        let legacy = try JSONDecoder().decode(RecordedRoute.self, from: JSONEncoder().encode(original))
        precondition(legacy.stops == nil && legacy.isValid)
        let middle = original.distance / 2
        precondition(RouteGeometry.point(atDistance: 0, points: points) == points.first)
        precondition(RouteGeometry.point(atDistance: original.distance, points: points) == points.last)
        close(RouteGeometry.point(atDistance: middle, points: points)!.latitude, 0.05)
        let stop = RouteStop(distance: middle, kind: .recordedStop, fixedWait: 30)
        var limits = Array<Double?>(repeating: nil, count: 100)
        limits[2] = 40
        limits[20] = 25
        let alternating = RouteThinning.thin(points: points, hints: RouteSpeedHints(recordedMPH: speeds), maxPoints: 5)
        precondition(alternating.points == points && alternating.hints.recordedMPH == speeds)
        // With a uniform pace, geometry can still shrink to just endpoints and stop anchors.
        let hints = RouteSpeedHints(recordedMPH: Array(repeating: 15, count: 100), speedLimitMPH: limits, stops: [stop])
        let thin = RouteThinning.thin(points: points, hints: hints, maxPoints: 5)
        precondition(thin.points.count <= 5 && thin.points.first == points.first && thin.points.last == points.last)
        precondition(thin.points.contains(points[50]))
        precondition(thin.hints.speedLimitMPH! == [25, nil])
        precondition(abs(thin.hints.stops![0].distance - middle) < 5)
        let reduced = RecordedRoute(name: "New", recordedAt: Date(), points: thin.points,
                                    segmentMPH: thin.hints.recordedMPH!, stops: thin.hints.stops)
        precondition(abs(reduced.duration - 30 - original.duration) < original.duration * 0.005)

        let long = (0...10_000).map { RoutePoint(latitude: Double($0) / 100_000, longitude: 0) }
        let longSpeeds = Array(repeating: 20.0, count: long.count - 1)
        let longDrive = RouteRecording.build(name: "Long", recordedAt: Date(), points: long,
                                             speeds: longSpeeds, stops: [])!
        precondition(longDrive.points.count <= 10_000 && longDrive.points.last == long.last)
        let splitPace = Array(repeating: 10.0, count: 5000) + Array(repeating: 30.0, count: 5000)
        var terrain = Array(repeating: 42.0, count: long.count)
        terrain[7000] = 65
        let hills = RouteThinning.thin(points: long, hints: RouteSpeedHints(recordedMPH: splitPace, altitudes: terrain), maxPoints: 10_000)
        precondition(hills.indices.contains(5000) && hills.indices.contains(7000))
        precondition(hills.hints.altitudes?.max() == 65)
        for (index, value) in hills.hints.recordedMPH!.enumerated() {
            close(value, hills.indices[index] < 5000 ? 10 : 30)
        }
        var sparseHeights = Array<Double?>(repeating: nil, count: long.count)
        sparseHeights[314] = 71
        let sparse = RouteRecording.build(name: "Sparse", recordedAt: Date(), points: long,
                                          speeds: longSpeeds, stops: [], altitudes: sparseHeights)!
        precondition(sparse.elevations?.compactMap { $0 } == [71])
        precondition(sparse.points.contains(long[314]) && sparse.altitudes?.last == 71)
        var partial = points.prefix(10).enumerated().map { index, point in
            GPXCodec.Sample(point: point, time: Date(timeIntervalSince1970: Double(index) * 10))
        }
        partial[1].time = Date(timeIntervalSince1970: 999)
        precondition(GPXCodec.recording(partial, name: "90%") != nil)
        partial[3].time = nil
        precondition(GPXCodec.recording(partial, name: "80%") == nil)

        let xml = """
        <gpx><bounds minlat="0" minlon="0"/><rte>
        <rtept lon='0' lat="0"><ele>15</ele><time>2026-01-01T00:00:00Z</time></rtept>
        <rtept lat='0' lon="0"><time>2026-01-01T00:00:03.250Z</time></rtept>
        <rtept lat='0.001' lon='0'><time>2026-01-01T00:00:13.250Z</time></rtept>
        </rte></gpx>
        """
        let samples = try GPXCodec.parse(Data(xml.utf8))
        precondition(samples.count == 3 && samples[0].ele == 15)
        let drive = GPXCodec.recording(samples, name: "A&B")!
        close(drive.duration, 13.25)
        close(drive.stops![0].expectedWait, 3.25)
        let profile = RouteSpeedHints(recordedMPH: drive.segmentMPH, stops: drive.stops, altitudes: [15, 20])
        let exported = GPXCodec.export(drive.points, name: drive.name, hints: profile, start: drive.recordedAt)
        precondition(exported.contains("A&amp;B"))
        let parsed = try GPXCodec.parse(Data(exported.utf8))
        precondition(parsed.map(\.time) == samples.map(\.time) && parsed.last?.ele == 20)

        // A slow walk sampled every 5 s (7 m apart) has no stops.
        let walk = (0..<20).map { i in
            GPXCodec.Sample(point: RoutePoint(latitude: Double(i) * 7 / 111_195, longitude: 0),
                            time: Date(timeIntervalSince1970: Double(i) * 5))
        }
        precondition(GPXCodec.recording(walk, name: "Walk")!.stops?.isEmpty != false)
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
