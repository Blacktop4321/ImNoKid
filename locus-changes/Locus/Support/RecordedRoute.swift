import Foundation

struct RecordedFix: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    let timestamp: Date
    let speed: Double
    let horizontalAccuracy: Double
    var altitude: Double? = nil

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
    // Missing heights stay missing in exports. Only playback fills gaps.
    var elevations: [Double?]? = nil
    var timestamps: [Date]? = nil

    var altitudes: [Double]? { elevations.flatMap(RouteRecording.filledAltitudes) }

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
        if let elevations {
            guard elevations.count == points.count,
                  elevations.allSatisfy({ $0.map(RouteRecording.validAltitude) ?? true }) else { return false }
        }
        if let timestamps {
            guard timestamps.count == points.count,
                  timestamps.allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }),
                  zip(timestamps, timestamps.dropFirst()).allSatisfy({ $0 < $1 }) else { return false }
        }
        return points.count >= 2 && (stops?.allSatisfy { $0.isValid } ?? true) && points.allSatisfy(\.isValid)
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

    // A live Stop includes time up to the user's tap. A crash can only
    // establish how long the phone was parked through its last observation.
    func pendingStop(endingAt time: Date? = nil) -> RouteStop? {
        guard !fixes.isEmpty, let start = stationarySince, let last = lastStationary,
              last >= start else { return nil }
        let wait = max(last, time ?? last).timeIntervalSince(start)
        guard wait >= 2 else { return nil }
        return RouteStop(distance: distance, kind: .recordedStop, fixedWait: min(300, wait))
    }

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
            if let stop = pendingStop() { stops.append(stop) }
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

    static func validAltitude(_ value: Double) -> Bool {
        value.isFinite && (-500...20_000).contains(value)
    }

    static func filledAltitudes(_ values: [Double?]) -> [Double]? {
        var result: [Double] = []
        for (index, height) in values.enumerated() {
            guard let height, validAltitude(height) else { continue }
            let start = result.last ?? height
            let span = index + 1 - result.count
            for offset in 1..<span {
                result.append(start + (height - start) * Double(offset) / Double(span))
            }
            result.append(height)
        }
        guard let last = result.last else { return nil }
        result.append(contentsOf: repeatElement(last, count: values.count - result.count))
        return result
    }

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

    static func makeRoute(name: String, recordedAt: Date, accumulator: RecordingAccumulator,
                          endingAt: Date? = nil) -> RecordedRoute? {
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
        var stops = accumulator.stops
        if let stop = accumulator.pendingStop(endingAt: endingAt) { stops.append(stop) }
        return build(name: name, recordedAt: recordedAt, points: fixes.map(\.point),
                     speeds: speeds, stops: stops, altitudes: fixes.map(\.altitude),
                     timestamps: fixes.map(\.timestamp))
    }

    static func build(name: String, recordedAt: Date, points: [RoutePoint],
                      speeds: [Double], stops: [RouteStop], altitudes: [Double?]? = nil,
                      timestamps: [Date]? = nil) -> RecordedRoute? {
        guard points.count >= 2, speeds.count == points.count - 1, stops.allSatisfy(\.isValid),
              altitudes == nil || altitudes?.count == points.count,
              timestamps == nil || timestamps?.count == points.count else { return nil }
        let heights = altitudes?.map { value in value.flatMap { validAltitude($0) ? $0 : nil } }
        let hints = RouteSpeedHints(recordedMPH: speeds, stops: stops,
                                    altitudes: heights.flatMap(filledAltitudes))
        // A single real elevation surrounded by missing samples would otherwise
        // flatten to two nil endpoints and lose its original measurement.
        var boundaries: [Int] = []
        if let heights, heights.count > 10_000 {
            for i in 1..<heights.count where (heights[i] == nil) != (heights[i - 1] == nil) {
                boundaries.append(i - 1)
                boundaries.append(i)
            }
        }
        let reduced = RouteThinning.thin(points: points, hints: hints, maxPoints: 10_000, extraAnchors: boundaries)
        let retainedHeights = heights.map { values in reduced.indices.map { values[$0] } }
        let route = RecordedRoute(name: name, recordedAt: recordedAt, points: reduced.points,
                                  segmentMPH: reduced.hints.recordedMPH ?? [], stops: reduced.hints.stops,
                                  elevations: retainedHeights?.contains(where: { $0 != nil }) == true
                                    ? retainedHeights : nil,
                                  timestamps: timestamps.map { values in reduced.indices.map { values[$0] } })
        return route.isValid ? route : nil
    }
}

struct RecordingDraft: Codable {
    // Version 1.7 drafts have neither an ID nor a final Stop timestamp.
    var id: UUID?
    let accumulator: RecordingAccumulator
    let startedAt: Date
    let draftName: String
    var endedAt: Date?
}

/// The recorder serializes access on the main actor. Both files retain the
/// existing JSON format so an upgrade can recover an in-progress 1.7 drive.
struct RecordingLibrary {
    let file: URL
    var draftURL: URL {
        file.deletingLastPathComponent().appendingPathComponent("recording-in-progress.json")
    }

    enum Failure: LocalizedError {
        case incomplete, unreadableLibrary, conflict

        var errorDescription: String? {
            switch self {
            case .incomplete: return "This draft needs at least two valid moving points."
            case .unreadableLibrary: return "Saved drives could not be verified. No drives were removed."
            case .conflict: return "A different drive already has this recording’s ID."
            }
        }
    }

    private struct Entry: Decodable {
        let route: RecordedRoute?
        init(from decoder: Decoder) throws { route = try? RecordedRoute(from: decoder) }
    }

    private func readIfPresent(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func load(requireIntact: Bool = true) throws -> [RecordedRoute] {
        guard let data = try readIfPresent(file) else { return [] }
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let routes = entries.compactMap(\.route).filter(\.isValid)
        // Show any good entries but never overwrite an unreadable library with that subset.
        if requireIntact && entries.count != routes.count { throw Failure.unreadableLibrary }
        return routes
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    func checkpoint(_ draft: RecordingDraft) throws {
        try write(draft, to: draftURL)
    }

    func discardDraft() throws {
        do { try FileManager.default.removeItem(at: draftURL) }
        catch CocoaError.fileNoSuchFile { }
    }

    func update(_ edit: (inout [RecordedRoute]) throws -> Void) throws -> [RecordedRoute] {
        var routes = try load()
        try edit(&routes)
        guard routes.allSatisfy(\.isValid) else { throw Failure.unreadableLibrary }
        try write(routes, to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
        guard try load() == routes else { throw Failure.unreadableLibrary }
        return routes
    }

    func save(_ route: RecordedRoute) throws -> [RecordedRoute] {
        try update { routes in
            if let existing = routes.first(where: { $0.id == route.id }) {
                // A crash between committing the library and removing the draft
                // must not create a duplicate or undo a subsequent rename.
                var candidate = route
                candidate.name = existing.name
                guard candidate == existing else { throw Failure.conflict }
            } else {
                routes = [route] + Array(routes.prefix(19))
            }
        }
    }

    /// A failed checkpoint, decode, write, verification or cleanup can be retried.
    /// A draft is removed only after the library has been flushed and read back.
    func recover(_ current: RecordingDraft? = nil) throws -> [RecordedRoute]? {
        var draft: RecordingDraft
        if let current {
            draft = current
            try checkpoint(draft)
        } else {
            guard let data = try readIfPresent(draftURL) else { return nil }
            draft = try JSONDecoder().decode(RecordingDraft.self, from: data)
        }
        let trimmed = draft.draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = draft.endedAt == nil ? "Recovered drive" : "Drive"
        let title = trimmed.isEmpty ? "\(fallback) \(draft.startedAt.formatted())" : trimmed
        guard var route = RouteRecording.makeRoute(name: title, recordedAt: draft.startedAt,
                                                   accumulator: draft.accumulator, endingAt: draft.endedAt)
        else { throw Failure.incomplete }
        if let id = draft.id {
            route.id = id
        } else {
            draft.id = route.id
            try checkpoint(draft)
        }
        let saved = try save(route)
        try discardDraft()
        return saved
    }
}
