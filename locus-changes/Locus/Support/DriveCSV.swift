import Foundation

extension GPXCodec {
    /// History exports may have no trip boundaries. Keep their file order and
    /// start a new drive at a long pause, clock reset or implausible jump.
    static func startsNewDrive(after previous: Sample, next: Sample, lastTimed: Sample? = nil) -> Bool {
        // An untimed fix must not hide a gap between two timed fixes.
        if previous.time == nil, let lastTimed, next.time != nil,
           startsNewDrive(after: lastTimed, next: next) { return true }
        let meters = RouteTiming.segmentLengths([previous.point, next.point])[0]
        if let start = previous.time, let end = next.time, start != end {
            let elapsed = end.timeIntervalSince(start)
            return elapsed < 0 || elapsed > 15 * 60 ||
                MovementSpeed.mph(forMetersPerSecond: meters / elapsed) > RouteRecording.maximumPlausibleMPH
        }
        // Some exports only resolve times to the minute. Tied times tell us
        // nothing about speed, so use the same distance guard as untimed rows.
        return meters > 10_000
    }
}

/// One position per row, in travel order. Never sort rows or merge repeated trip IDs.
enum DriveCSV {
    private static func error(_ message: String) -> NSError {
        NSError(domain: "RimoSpoof", code: 3, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private enum TimeUnit { case automatic, seconds, milliseconds }

    private struct Columns {
        private let epochPattern = #/([0-9]{1,15})(?:\.[0-9]{1,9})?/#
        let count: Int
        let latitude: Int
        let longitude: Int
        let time: Int?
        let timeUnit: TimeUnit
        let elevation: Int?
        let trip: Int?

        init(_ header: [String]) throws {
            count = header.count
            let names = header.map { $0.lowercased().filter { !" _-()".contains($0) } }
            func column(_ aliases: Set<String>) throws -> Int? {
                let hits = names.indices.filter { aliases.contains(names[$0]) }
                guard hits.count <= 1 else {
                    throw error("CSV has multiple columns for \(header[hits[0]]). Keep just one.")
                }
                return hits.first
            }
            guard let lat = try column(["lat", "latitude"]),
                  let lon = try column(["lon", "lng", "long", "longitude"]) else {
                throw error("CSV needs latitude and longitude columns, with one position per row.")
            }
            latitude = lat
            longitude = lon
            let generic: Set<String> = ["time", "timestamp", "datetime", "recordedat", "timeutc", "timestamputc"]
            let seconds: Set<String> = ["timestamps", "unixseconds"]
            let millis: Set<String> = ["timestampms", "unixmilliseconds"]
            time = try column(generic.union(seconds).union(millis))
            if let time, seconds.contains(names[time]) { timeUnit = .seconds }
            else if let time, millis.contains(names[time]) { timeUnit = .milliseconds }
            else { timeUnit = .automatic }
            elevation = try column(["ele", "elevation", "alt", "altitude", "elevationm", "altitudem"])
            trip = try column(["trip", "tripid", "driveid", "trackid", "routeid", "segmentid"])
        }

        func sample(_ row: [String], number: Int) throws -> GPXCodec.Sample {
            guard row.count == count else {
                throw error("CSV row \(number) has \(row.count) fields. Expected \(count).")
            }
            guard let lat = Double(row[latitude]), let lon = Double(row[longitude]),
                  RoutePoint(latitude: lat, longitude: lon).isValid else {
                throw error("CSV row \(number) has invalid latitude or longitude.")
            }
            var sample = GPXCodec.Sample(point: RoutePoint(latitude: lat, longitude: lon))
            if let time, !row[time].isEmpty {
                guard let date = timestamp(row[time]) else {
                    let format = timeUnit == .automatic
                        ? "an ISO 8601 time with a time zone or a Unix timestamp in 10 or 13 digits"
                        : "a Unix timestamp in the units given by the header"
                    throw error("CSV row \(number) needs \(format).")
                }
                sample.time = date
            }
            if let elevation, !row[elevation].isEmpty {
                guard let meters = Double(row[elevation]), RouteRecording.validAltitude(meters) else {
                    throw error("CSV row \(number) has invalid elevation. Use −500 to 20,000 meters or leave it blank.")
                }
                sample.ele = meters
            }
            return sample
        }

        private func timestamp(_ text: String) -> Date? {
            if timeUnit == .automatic, text.contains("T") { return GPXCodec.timestamp(text) }
            // Restrict unlabelled epochs to conventional widths. A calendar date or a
            // spreadsheet serial number must never silently become a time in 1970.
            guard let numeric = text.wholeMatch(of: epochPattern),
                  let value = Double(text) else { return nil }
            let seconds: Double
            switch timeUnit {
            case .automatic where numeric.1.count == 10, .seconds: seconds = value
            case .automatic where numeric.1.count == 13, .milliseconds: seconds = value / 1_000
            case .automatic: return nil
            }
            guard seconds < 253_402_300_800 else { return nil }  // Year 10000
            return Date(timeIntervalSince1970: seconds)
        }
    }

    // Consume a single logical row. A quoted field may include commas, CRLF or
    // escaped quotes, even in unused columns. Reject broken quoting before it
    // can shift a coordinate into the wrong column.
    private static func readRow(_ input: inout Substring, number: Int) throws -> [String] {
        var fields: [String] = []
        while true {
            input = input.drop(while: { $0 == " " || $0 == "\t" })
            var field = ""
            if input.first == "\"" {
                input.removeFirst()
                while true {
                    guard let end = input.firstIndex(of: "\"") else {
                        throw error("CSV row \(number) has an unclosed quote.")
                    }
                    field += input[..<end]
                    input = input[input.index(after: end)...]
                    guard input.first == "\"" else { break }
                    field.append(input.removeFirst())
                }
                input = input.drop(while: { $0 == " " || $0 == "\t" })
            } else {
                let value = input.prefix { !$0.isNewline && $0 != "," && $0 != "\"" }
                field = String(value)
                input = input[value.endIndex...]
            }
            fields.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !input.isEmpty else { return fields }
            let separator = input.removeFirst()
            if separator.isNewline { return fields }
            guard separator == "," else { throw error("CSV row \(number) has invalid quoting.") }
        }
    }

    static func decode(_ data: Data) throws -> [GPXTrack] {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw error("Save the CSV as UTF-8 text.")
        }
        var input = text[...]
        if input.first == "\u{feff}" { input.removeFirst() }
        var number = 0
        var columns: Columns?
        var tracks: [GPXTrack] = []
        var samples: [GPXCodec.Sample] = []
        var lastTimed: GPXCodec.Sample?
        var trip = ""
        func finish() {
            if let first = samples.first, samples.contains(where: { $0.point != first.point }) {
                let label = trip.isEmpty ? "" : " · " + trip.prefix(60)
                let date = samples.lazy.compactMap(\.time).first
                let when = date.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
                let title = "Drive \(tracks.count + 1)\(label)\(when) · \(samples.count) points"
                tracks.append(GPXTrack(id: tracks.count, title: title, samples: samples))
            }
            samples = []
            lastTimed = nil
        }

        while !input.isEmpty {
            number += 1
            if number.isMultiple(of: 1_024) { try Task.checkCancellation() }
            let row = try readRow(&input, number: number)
            if row.allSatisfy(\.isEmpty) {
                finish()
                continue
            }
            guard let header = columns else {
                columns = try Columns(row)
                continue
            }
            let sample = try header.sample(row, number: number)
            let id = header.trip.map { row[$0] } ?? ""
            if let last = samples.last,
               trip != id || GPXCodec.startsNewDrive(after: last, next: sample, lastTimed: lastTimed) {
                finish()
            }
            trip = id
            samples.append(sample)
            if sample.time != nil { lastTimed = sample }
        }
        finish()
        guard !tracks.isEmpty else { throw error("No CSV drive with at least two distinct positions.") }
        return tracks
    }
}
