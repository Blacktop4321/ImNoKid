import Foundation

enum GPXCodec {
    struct Sample {
        let point: RoutePoint
        var time: Date? = nil
        var ele: Double? = nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var samples: [Sample] = []
        var current: Sample?
        var text = ""
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()

        override init() {
            super.init()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            text = ""
            guard elementName == "trkpt" || elementName == "rtept" else { return }
            current = nil
            guard let lat = Double(attributeDict["lat"] ?? ""),
                  let lon = Double(attributeDict["lon"] ?? "") else { return }
            let point = RoutePoint(latitude: lat, longitude: lon)
            if point.isValid { current = Sample(point: point) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if current != nil { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            guard current != nil else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName {
            case "time": current?.time = fractional.date(from: value) ?? plain.date(from: value)
            case "ele": current?.ele = Double(value)
            case "trkpt", "rtept":
                if let current { samples.append(current) }
                current = nil
            default: break
            }
        }
    }

    static func parse(_ url: URL) throws -> [Sample] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try parse(Data(contentsOf: url))
    }

    static func parse(_ data: Data) throws -> [Sample] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.samples.isEmpty else {
            throw NSError(domain: "RimoSpoof", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "No valid track found in GPX."])
        }
        return reader.samples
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
                distance += length
            }
        }
        stops.removeAll { ($0.fixedWait ?? 0) < 2 }
        return RouteRecording.build(name: name, recordedAt: first.time!, points: points, speeds: speeds, stops: stops)
    }

    static func export(_ points: [RoutePoint], name: String = "RimoSpoof Route",
                       hints: RouteSpeedHints = .none, start: Date = Date()) -> String {
        let escaped = name.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="RimoSpoof" xmlns="http://www.topografix.com/GPX/1/1">
          <trk><name>\(escaped)</name><trkseg>

        """
        let valid = hints.validated(segmentCount: points.count - 1)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let lengths = RouteTiming.segmentLengths(points)
        let stops = valid.stops ?? []
        var next = 0
        var distance = 0.0
        var time = start
        for (i, point) in points.enumerated() {
            var prefix = "    <trkpt lat=\"\(point.latitude)\" lon=\"\(point.longitude)\">"
            if let heights = valid.altitudes { prefix += "<ele>\(heights[i])</ele>" }
            if let speeds = valid.recordedMPH {
                if i > 0 {
                    distance += lengths[i - 1]
                    time.addTimeInterval(RouteTiming.seconds(distance: lengths[i - 1], speedMPH: speeds[i - 1]))
                }
                xml += prefix + "<time>\(formatter.string(from: time))</time></trkpt>\n"
                while next < stops.count && stops[next].distance <= distance + 0.001 {
                    time.addTimeInterval(stops[next].expectedWait)
                    xml += prefix + "<time>\(formatter.string(from: time))</time></trkpt>\n"
                    next += 1
                }
            } else {
                xml += prefix + "</trkpt>\n"
            }
        }
        return xml + "  </trkseg></trk>\n</gpx>"
    }
}
