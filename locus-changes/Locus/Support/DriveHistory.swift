import Foundation

/// Google Maps Timeline exports. Only paths are routes. Visits and activity
/// summaries provide boundaries, never a straight line between two places.
enum DriveHistory {
    private typealias Sample = GPXCodec.Sample

    static func decode(_ data: Data) throws -> [GPXTrack] {
        let decoder = JSONDecoder()
        var collector = Collector()
        if let file = try? decoder.decode(Export.self, from: data) {
            if let segments = file.semanticSegments {
                collector.timeline(segments)
            } else if let objects = file.timelineObjects {
                collector.takeout(objects)
            } else if let fixes = file.locations {
                collector.records(fixes)
            }
        } else if let segments = try? decoder.decode([Segment].self, from: data) {
            collector.timeline(segments)
        } else {
            throw error("Couldn’t read this Timeline file. Choose a Google Maps Timeline or Location History JSON export.")
        }
        collector.finish()
        guard !collector.tracks.isEmpty else {
            throw error("No usable Google Maps paths. Choose a Timeline export with at least two distinct locations on one path. Visits and trip summaries alone can’t replay a drive.")
        }
        let newestFirst = collector.tracks.sorted { $0.date > $1.date }
        return newestFirst.enumerated().map { index, track in
            GPXTrack(id: index, title: track.title, samples: track.samples)
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "RimoSpoof", code: 4, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // Decode only the fields needed for playback. Exports may contain large
    // collections of unrelated signals, addresses and other private metadata.
    private struct Export: Decodable {
        let semanticSegments: [Segment]?
        let timelineObjects: [TimelineObject]?
        let locations: [Fix]?
    }

    private struct Segment: Decodable {
        struct Visit: Decodable {}
        struct Activity: Decodable {
            struct Candidate: Decodable { let type: String? }
            let topCandidate: Candidate?
        }
        let startTime: String?
        let endTime: String?
        let visit: Visit?
        let activity: Activity?
        let timelinePath: [Fix]?
    }

    private struct TimelineObject: Decodable {
        struct Trip: Decodable {
            struct Duration: Decodable {
                private enum Key: String, CodingKey { case startTimestamp, startTimestampMs }
                let start: Date?

                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: Key.self)
                    let iso = try? fields.decode(String.self, forKey: .startTimestamp)
                    let millis = (try? fields.decode(Double.self, forKey: .startTimestampMs))
                        ?? (try? fields.decode(String.self, forKey: .startTimestampMs)).flatMap(Double.init)
                    start = iso.flatMap(timestamp) ?? millis.flatMap(milliseconds)
                }
            }
            struct RawPath: Decodable { let points: [Fix]? }
            struct WaypointPath: Decodable { let waypoints: [Fix]? }
            let activityType: String?
            let duration: Duration?
            let simplifiedRawPath: RawPath?
            let waypointPath: WaypointPath?
        }
        let activitySegment: Trip?
    }

    private static func timestamp(_ text: String) -> Date? {
        // Some exports use +HHMM instead of +HH:MM.
        let zone = text.suffix(5)
        if zone.first == "+" || zone.first == "-" {
            return GPXCodec.timestamp(text.dropLast(2) + ":" + text.suffix(2))
        }
        return GPXCodec.timestamp(text)
    }

    private static func milliseconds(_ value: Double) -> Date? {
        guard (0..<253_402_300_800_000).contains(value) else { return nil }
        return Date(timeIntervalSince1970: value / 1000)
    }

    private static func coordinate(_ value: String) -> RoutePoint? {
        let pair = value.hasPrefix("geo:") ? value.dropFirst(4) : value[...]
        let fields = pair.split(separator: ",", omittingEmptySubsequences: false)
        func degrees(_ field: Substring) -> Double? {
            let number = field.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(number.hasSuffix("°") ? String(number.dropLast()) : number)
        }
        guard fields.count == 2, let lat = degrees(fields[0]), let lon = degrees(fields[1]) else { return nil }
        return RoutePoint(latitude: lat, longitude: lon)
    }

    private struct Fix: Decodable {
        private enum Key: String, CodingKey {
            case point, time, durationMinutesOffsetFromStartTime
            case latitudeE7, longitudeE7, latE7, lngE7, altitude, timestamp, timestampMs, deviceTag
        }
        var sample: Sample?
        var minutes: Double?
        var device: String?

        init(from decoder: Decoder) throws {
            guard let fields = try? decoder.container(keyedBy: Key.self) else { return }
            func text(_ key: Key) -> String? { try? fields.decodeIfPresent(String.self, forKey: key) }
            func number(_ key: Key) -> Double? {
                (try? fields.decodeIfPresent(Double.self, forKey: key)) ?? text(key).flatMap(Double.init)
            }
            device = text(.deviceTag) ?? (try? fields.decodeIfPresent(Int.self, forKey: .deviceTag)).map(String.init)
            let point: RoutePoint
            if let value = text(.point), let parsed = coordinate(value) {
                point = parsed
            } else if let lat = number(.latitudeE7) ?? number(.latE7),
                      let lon = number(.longitudeE7) ?? number(.lngE7) {
                point = RoutePoint(latitude: lat / 1e7, longitude: lon / 1e7)
            } else { return }
            guard point.isValid else { return }
            let time = (text(.time) ?? text(.timestamp)).flatMap(timestamp) ?? number(.timestampMs).flatMap(milliseconds)
            let altitude = number(.altitude).flatMap { RouteRecording.validAltitude($0) ? $0 : nil }
            sample = Sample(point: point, time: time, ele: altitude)
            minutes = number(.durationMinutesOffsetFromStartTime)
        }

        func relative(to start: Date?) -> Sample? {
            guard var sample, sample.time == nil, let start, let minutes,
                  (0...1440).contains(minutes) else { return sample }
            sample.time = start.addingTimeInterval(minutes * 60)
            return sample
        }
    }

    private static func activityName(_ type: String?) -> String {
        switch type?.uppercased().replacingOccurrences(of: " ", with: "_") {
        case "IN_PASSENGER_VEHICLE", "IN_VEHICLE", "IN_CAR", "DRIVING": return "Drive"
        case "WALKING", "ON_FOOT": return "Walk"
        case "CYCLING", "ON_BICYCLE": return "Bike ride"
        default: return "Timeline path"
        }
    }

    private struct Collector {
        var tracks: [(date: Date, title: String, samples: [Sample])] = []
        var samples: [Sample] = []
        var label = "Timeline path"
        var startDate: Date?
        var lastTimed: Sample?

        mutating func finish() {
            defer { samples = []; lastTimed = nil }
            guard let first = samples.first, samples.contains(where: { $0.point != first.point }) else { return }
            let date = samples.lazy.compactMap(\.time).first ?? startDate
            let when = date?.formatted(date: .abbreviated, time: .shortened) ?? "Undated"
            let title = "\(label) · \(when) · \(samples.count) points"
            tracks.append((date ?? .distantPast, title, samples))
        }

        mutating func append(_ sample: Sample?) {
            // Break at a bad fix instead of silently joining its neighbors.
            guard let sample else { finish(); return }
            if let previous = samples.last, GPXCodec.startsNewDrive(after: previous, next: sample, lastTimed: lastTimed) {
                finish()
            }
            samples.append(sample)
            if sample.time != nil { lastTimed = sample }
        }

        private struct Window {
            let start: Date
            let end: Date
            let label: String?
        }

        private enum Group: Equatable {
            case activity(Int)
            case visit
            // A visit still splits a path when no GPS fixes land inside it.
            case unclassified(block: Int, precedingWindows: Int)
        }

        private func group(at date: Date?, in windows: [Window], block: Int) -> Group {
            guard let date else { return .unclassified(block: block, precedingWindows: 0) }
            var lo = 0, hi = windows.count
            while lo < hi {
                let mid = (lo + hi) / 2
                let window = windows[mid]
                // A point at the exact boundary belongs to the activity. It
                // might be the only recorded arrival or departure point.
                if window.start < date || (window.start == date && window.label != nil) {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            if lo > 0 {
                let window = windows[lo - 1]
                if window.label != nil, date <= window.end { return .activity(lo - 1) }
                if date < window.end { return .visit }
            }
            return .unclassified(block: block, precedingWindows: lo)
        }

        mutating func timeline(_ segments: [Segment]) {
            // A path block can cover several trips. Boundaries are separate
            // entries in both on-device formats, sometimes after the paths.
            let windows = segments.compactMap { segment -> Window? in
                guard segment.visit != nil || segment.activity != nil,
                      let start = segment.startTime.flatMap(timestamp),
                      let end = segment.endTime.flatMap(timestamp), end > start else { return nil }
                let name = segment.visit == nil ? activityName(segment.activity?.topCandidate?.type) : nil
                return Window(start: start, end: end, label: name)
            }.sorted { $0.start < $1.start }
            let blocks = segments.compactMap { segment -> (Date?, [Fix])? in
                guard let path = segment.timelinePath else { return nil }
                return (segment.startTime.flatMap(timestamp), path)
            }.sorted { ($0.0 ?? .distantPast) < ($1.0 ?? .distantPast) }
            var previous: Group?
            for (block, (start, path)) in blocks.enumerated() {
                for (index, fix) in path.enumerated() {
                    let sample = fix.relative(to: start)
                    // Use the last observation for grouping only. Never attach
                    // it to an untimed point as if it were a measurement.
                    let date = sample?.time ?? (index > 0 ? lastTimed?.time : nil)
                    let current = group(at: date, in: windows, block: block)
                    if current != previous { finish() }
                    previous = current
                    switch current {
                    case .visit: continue
                    case .activity(let i): label = windows[i].label ?? "Timeline path"
                    case .unclassified: label = "Timeline path"
                    }
                    startDate = start
                    append(sample)
                }
            }
        }

        mutating func takeout(_ objects: [TimelineObject]) {
            for object in objects {
                guard let trip = object.activitySegment else { continue }
                startDate = trip.duration?.start
                label = activityName(trip.activityType)
                // Google sometimes provides both. Prefer timed fixes and
                // expose waypoints only if no usable raw route survives.
                for path in [trip.simplifiedRawPath?.points, trip.waypointPath?.waypoints] {
                    guard let path else { continue }
                    let before = tracks.count
                    for fix in path { append(fix.sample) }
                    finish()
                    if tracks.count > before { break }
                }
            }
        }

        mutating func records(_ fixes: [Fix]) {
            // Raw Records exports can interleave phones or run newest first.
            for (_, var device) in Dictionary(grouping: fixes, by: \.device) {
                if let first = device.first?.sample?.time, let last = device.last?.sample?.time, first > last {
                    device.reverse()
                }
                for fix in device {
                    // Without a path boundary, undated observations cannot
                    // safely be associated with either neighboring journey.
                    append(fix.sample?.time == nil ? nil : fix.sample)
                }
                finish()
            }
        }
    }
}
