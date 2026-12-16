import Foundation

struct RecordedFix: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    let timestamp: Date
    let speed: Double
    let horizontalAccuracy: Double

    var point: RoutePoint { RoutePoint(latitude: latitude, longitude: longitude) }

    func distance(to other: RecordedFix) -> Double {
        RouteTiming.segmentLengths([point, other.point])[0]
    }
}

struct RecordedRoute: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var recordedAt: Date
    var points: [RoutePoint]
    var segmentMPH: [Double]
    var stops: [RouteStop]? = nil

    var distance: Double { RouteTiming.segmentLengths(points).reduce(0, +) }

    var duration: TimeInterval {
        zip(RouteTiming.segmentLengths(points), segmentMPH).reduce(SegmentSpeeds.expectedStopSeconds(stops: stops, after: -1)) {
            $0 + RouteTiming.seconds(distance: $1.0, speedMPH: $1.1)
        }
    }

    var averageMPH: Double {
        let seconds = duration
        return seconds > 0 ? MovementSpeed.mph(forMetersPerSecond: distance / seconds) : 0
    }

    var isValid: Bool {
        points.count >= 2 && (stops?.allSatisfy { $0.isValid } ?? true) && points.allSatisfy(\.isValid)
            && segmentMPH.count == points.count - 1
            && segmentMPH.allSatisfy { $0.isFinite && MovementSpeed.segmentMPHRange.contains($0) }
            && distance > 0
    }
}

struct RecordingAccumulator: Codable {
    var fixes: [RecordedFix] = []
    var distance = 0.0
    var stops: [RouteStop] = []
    var stationarySince: Date?
    var lastStationary: Date?

    mutating func add(_ fix: RecordedFix) -> Bool {
        guard fix.speed.isFinite, fix.point.isValid, (0...RouteRecording.maximumAccuracyMeters).contains(fix.horizontalAccuracy),
              fix.timestamp.timeIntervalSinceReferenceDate.isFinite,
              fix.timestamp > (lastStationary ?? fixes.last?.timestamp ?? .distantPast) else { return false }
        if fix.speed >= 0 && fix.speed < RouteRecording.minimumMovingSpeed {
            if stationarySince == nil { stationarySince = fix.timestamp }
            lastStationary = fix.timestamp
            return false
        }
        guard RouteRecording.shouldAccept(fix, after: fixes.last) else { return false }
        if let last = fixes.last {
            if let start = stationarySince, let end = lastStationary, end.timeIntervalSince(start) >= 2 {
                stops.append(RouteStop(distance: distance, kind: .recordedStop,
                                       fixedWait: min(300, end.timeIntervalSince(start))))
            }
            distance += last.distance(to: fix)
        }
        stationarySince = nil
        lastStationary = nil
        fixes.append(fix)
        return true
    }
}

enum RouteRecording {
    static let minimumSpacingMeters = 8.0
    static let maximumAccuracyMeters = 30.0
    static let maximumPoints = 40_000
    static let maximumPlausibleMPH = 200.0
    static let minimumMovingSpeed = 0.5 // m/s

    static func shouldAccept(_ fix: RecordedFix, after last: RecordedFix?) -> Bool {
        guard fix.point.isValid, (0...maximumAccuracyMeters).contains(fix.horizontalAccuracy),
              fix.timestamp.timeIntervalSinceReferenceDate.isFinite else { return false }
        guard let last else { return true }
        let elapsed = fix.timestamp.timeIntervalSince(last.timestamp)
        guard elapsed > 0 else { return false }
        // GPS drifts while parked; a near-zero reported speed means the car is not moving.
        if fix.speed >= 0, fix.speed < minimumMovingSpeed { return false }
        let distance = last.distance(to: fix)
        return distance >= minimumSpacingMeters
            && MovementSpeed.mph(forMetersPerSecond: distance / elapsed) <= maximumPlausibleMPH
    }

    static func segmentMPH(from a: RecordedFix, to b: RecordedFix, wait: Double = 0) -> Double {
        let reported = (a.speed + b.speed) / 2
        let speed = a.speed >= 0 && b.speed >= 0 && reported >= minimumMovingSpeed
            ? reported
            : a.distance(to: b) / max(0.001, b.timestamp.timeIntervalSince(a.timestamp) - wait)
        return MovementSpeed.normalizedSegmentMPH(MovementSpeed.mph(forMetersPerSecond: speed))
    }

    static func makeRoute(name: String, recordedAt: Date, fixes: [RecordedFix]) -> RecordedRoute? {
        makeRoute(name: name, recordedAt: recordedAt, accumulator: RecordingAccumulator(fixes: fixes))
    }

    static func makeRoute(name: String, recordedAt: Date, accumulator: RecordingAccumulator) -> RecordedRoute? {
        let fixes = accumulator.fixes
        guard (2...maximumPoints).contains(fixes.count) else { return nil }
        var distance = 0.0
        var next = 0
        var speeds: [Double] = []
        for (a, b) in zip(fixes, fixes.dropFirst()) {
            var wait = 0.0
            if next < accumulator.stops.count, accumulator.stops[next].distance <= distance + 0.001 {
                wait = accumulator.stops[next].expectedWait
                next += 1
            }
            speeds.append(segmentMPH(from: a, to: b, wait: wait))
            distance += a.distance(to: b)
        }
        return build(name: name, recordedAt: recordedAt, points: fixes.map(\.point),
                     speeds: speeds, stops: accumulator.stops)
    }

    static func build(name: String, recordedAt: Date, points: [RoutePoint],
                      speeds: [Double], stops: [RouteStop]) -> RecordedRoute? {
        let hints = RouteSpeedHints(recordedMPH: speeds, stops: stops)
        let reduced = RouteThinning.thin(points: points, hints: hints, maxPoints: 10_000)
        let route = RecordedRoute(name: name, recordedAt: recordedAt, points: reduced.points,
                                  segmentMPH: reduced.hints.recordedMPH ?? [], stops: reduced.hints.stops)
        return route.isValid ? route : nil
    }
}
