import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct GPXTrack: Identifiable {
    let id: Int
    let title: String
    let samples: [GPXCodec.Sample]
    var altitudes: [Double]? { RouteRecording.filledAltitudes(samples.map(\.ele)) }
}

enum GPXCodec {
    struct Sample {
        let point: RoutePoint
        var time: Date? = nil
        var ele: Double? = nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private enum Node { case document, gpx, track, segment, route, point, time, elevation, ignored }
        private var stack: [Node] = [.document]
        private var namespace: String?
        private var trackNumber = 0
        private var segmentNumber = 0
        private var routeNumber = 0
        private var samples = [Sample]()
        private var current: Sample?
        private var text = ""
        private(set) var tracks = [GPXTrack]()
        private(set) var failure: Error?

        private func fail(_ parser: XMLParser, _ message: String) {
            failure = GPXCodec.error("GPX line \(parser.lineNumber). \(message)")
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI uri: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard failure == nil, let parent = stack.last else { return }
            if parent == .document {
                guard name == "gpx" else { return fail(parser, "Expected a GPX document.") }
                namespace = uri
                stack.append(.gpx)
                return
            }
            // Do not mistake an extension, metadata or waypoint for a route sample.
            if parent == .ignored || uri != namespace {
                stack.append(.ignored)
                return
            }
            switch (parent, name) {
            case (.gpx, "trk"):
                trackNumber += 1
                segmentNumber = 0
                stack.append(.track)
            case (.track, "trkseg"):
                segmentNumber += 1
                stack.append(.segment)
            case (.gpx, "rte"):
                routeNumber += 1
                stack.append(.route)
            case (.segment, "trkpt"), (.route, "rtept"):
                guard let lat = attributes["lat"].flatMap(Double.init),
                      let lon = attributes["lon"].flatMap(Double.init),
                      RoutePoint(latitude: lat, longitude: lon).isValid else {
                    // Silently discarding the point would join its two neighbours.
                    return fail(parser, "Invalid latitude or longitude.")
                }
                current = Sample(point: RoutePoint(latitude: lat, longitude: lon))
                stack.append(.point)
            case (.point, "time"), (.point, "ele"):
                text = ""
                stack.append(name == "time" ? .time : .elevation)
            case (_, "trk"), (_, "trkseg"), (_, "trkpt"), (_, "rte"), (_, "rtept"):
                fail(parser, "Misplaced \(name).")
            default:
                stack.append(.ignored)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if stack.last == .time || stack.last == .elevation { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard failure == nil, let node = stack.popLast() else { return }
            switch node {
            case .time:
                current?.time = GPXCodec.timestamp(text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .elevation:
                if let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite {
                    current?.ele = value
                }
            case .point:
                if let current { samples.append(current) }
                current = nil
            case .segment, .route:
                // Always reset at a boundary, including after an unusable singleton.
                if samples.count >= 2 {
                    let label = node == .route ? "Route \(routeNumber)" : "Track \(trackNumber) · Segment \(segmentNumber)"
                    tracks.append(GPXTrack(id: tracks.count, title: "\(label) · \(samples.count) points", samples: samples))
                }
                samples = []
            default: break
            }
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "RimoSpoof", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func decodeSegments(_ url: URL) throws -> [GPXTrack] {
        #if canImport(Darwin)
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        #endif
        return try decodeSegments(Data(contentsOf: url))
    }

    static func decodeSegments(_ data: Data) throws -> [GPXTrack] {
        guard !data.contains(0), data.range(of: Data("<!DOCTYPE".utf8)) == nil else {
            throw error("Use UTF-8 GPX without a document type declaration.")
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let success = parser.parse()
        if let failure = reader.failure { throw failure }
        guard success, parser.parserError == nil else { throw error("Malformed GPX file.") }
        guard !reader.tracks.isEmpty else { throw error("No GPX segment or route with at least two points.") }
        return reader.tracks
    }

    // Legacy single-track callers must never accidentally bridge disconnected tracks.
    static func parse(_ data: Data) throws -> [Sample] {
        let tracks = try decodeSegments(data)
        guard tracks.count == 1 else { throw error("Choose one GPX segment to import.") }
        return tracks[0].samples
    }

    static func parse(_ url: URL) throws -> [Sample] {
        let tracks = try decodeSegments(url)
        guard tracks.count == 1 else { throw error("Choose one GPX segment to import.") }
        return tracks[0].samples
    }

    static func recording(_ samples: [Sample], name: String) -> RecordedRoute? {
        // Longest increasing subsequence avoids losing a track to one future-dated fix.
        var tails: [Int] = []
        var previous = Array(repeating: -1, count: samples.count)
        for (i, sample) in samples.enumerated() {
            guard let time = sample.time else { continue }
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if samples[tails[mid]].time! < time { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 { previous[i] = tails[lo - 1] }
            if lo == tails.count { tails.append(i) } else { tails[lo] = i }
        }
        guard tails.count >= 2, tails.count * 10 >= samples.count * 9, var index = tails.last else { return nil }
        var order: [Int] = []
        while index >= 0 {
            order.append(index)
            index = previous[index]
        }
        let first = samples[order.last!]
        var points = [first.point]
        var elevations = [first.ele]
        var timestamps = [first.time!]
        var lastTime = first.time!
        var previousPoint = first.point
        var distance = 0.0
        var speeds: [Double] = []
        var stops: [RouteStop] = []
        for i in order.reversed().dropFirst() {
            let sample = samples[i]
            let dt = sample.time!.timeIntervalSince(lastTime)
            lastTime = sample.time!
            let gap = RouteTiming.segmentLengths([previousPoint, sample.point])[0]
            previousPoint = sample.point
            // Same rule as live recording: barely moving means parked, not a slow segment.
            if gap / dt < RouteRecording.minimumMovingSpeed {
                if let last = stops.last, last.distance == distance {
                    stops[stops.count - 1].fixedWait = min(300, last.expectedWait + dt)
                } else {
                    stops.append(RouteStop(distance: distance, kind: .recordedStop, fixedWait: min(300, dt)))
                }
                continue
            }
            let length = RouteTiming.segmentLengths([points.last!, sample.point])[0]
            if length > 0 {
                speeds.append(MovementSpeed.normalizedSegmentMPH(MovementSpeed.mph(forMetersPerSecond: length / dt)))
                points.append(sample.point)
                elevations.append(sample.ele)
                timestamps.append(lastTime)
                distance += length
            }
        }
        stops.removeAll { ($0.fixedWait ?? 0) < 2 }
        return RouteRecording.build(name: name, recordedAt: first.time!, points: points, speeds: speeds,
                                    stops: stops, altitudes: elevations, timestamps: timestamps)
    }

    static func export(_ points: [RoutePoint], name: String = "RimoSpoof Route",
                       hints: RouteSpeedHints = .none, start: Date = Date(),
                       timestamps: [Date]? = nil, elevations: [Double?]? = nil) -> String {
        let valid = hints.validated(segmentCount: points.count - 1)
        let times = timestamps?.count == points.count ? timestamps : nil
        let heights = elevations?.count == points.count ? elevations : nil
        let lengths = RouteTiming.segmentLengths(points)
        let stops = valid.stops ?? []
        var samples = [Sample]()
        var next = 0
        var distance = 0.0
        var time = start
        for (i, point) in points.enumerated() {
            // Do not export interpolated heights as measurements when source data exists.
            let elevation = heights != nil ? heights?[i] : valid.altitudes?[i]
            if i > 0 { distance += lengths[i - 1] }
            if let times {
                time = times[i]
            } else if let speeds = valid.recordedMPH, i > 0 {
                time.addTimeInterval(RouteTiming.seconds(distance: lengths[i - 1], speedMPH: speeds[i - 1]))
            }
            guard times != nil || valid.recordedMPH != nil else {
                samples.append(Sample(point: point, ele: elevation))
                continue
            }
            samples.append(Sample(point: point, time: time, ele: elevation))
            while next < stops.count && stops[next].distance <= distance + 0.001 {
                time.addTimeInterval(stops[next].expectedWait)
                samples.append(Sample(point: point, time: time, ele: elevation))
                next += 1
            }
        }
        return export(samples, name: name)
    }

    /// Direct re-export of an unedited import keeps even partial measurements and every parked fix.
    static func export(_ samples: [Sample], name: String) -> String {
        let escaped = name.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="RimoSpoof" xmlns="http://www.topografix.com/GPX/1/1">
          <trk><name>\(escaped)</name><trkseg>

        """
        let decimal = FloatingPointFormatStyle<Double>.number
            .locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.significantDigits(1...17))
        for sample in samples {
            xml += "    <trkpt lat=\"\(decimal.format(sample.point.latitude))\" lon=\"\(decimal.format(sample.point.longitude))\">"
            if let ele = sample.ele, ele.isFinite { xml += "<ele>\(decimal.format(ele))</ele>" }
            if let time = sample.time { xml += "<time>\(timestampString(time))</time>" }
            xml += "</trkpt>\n"
        }
        return xml + "  </trkseg></trk>\n</gpx>"
    }

    private static let utc = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func timestamp(_ value: String) -> Date? {
        // A malformed time counts as missing under the existing 90% rule.
        let format = #/([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]{1,9})?(Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])/#
        guard let match = value.wholeMatch(of: format),
              let date = try? utc.parse(match.1 + "Z"), utc.format(date) == match.1 + "Z" else { return nil }
        if match.2 == nil && match.3 == "Z" { return date }
        return try? (match.2 == nil ? utc : fractional).parse(value)
    }

    private static func timestampString(_ date: Date) -> String {
        // Formatting fractions directly with ISO8601DateFormatter loses sub-millisecond precision.
        let seconds = date.timeIntervalSinceReferenceDate
        let whole = seconds.rounded(.down)
        let nanos = Int(((seconds - whole) * 1e9).rounded())
        if nanos == 1_000_000_000 { return utc.format(Date(timeIntervalSinceReferenceDate: whole + 1)) }
        let stamp = utc.format(Date(timeIntervalSinceReferenceDate: whole))
        guard nanos != 0 else { return stamp }
        return stamp.dropLast() + String(format: ".%09dZ", nanos)
    }
}
