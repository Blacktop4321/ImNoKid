import Foundation

struct RouteImport {
    let tracks: [GPXTrack]
    let isHistory: Bool
    let name: String
    static let sizeLimit = 64 * 1024 * 1024

    static func read(_ url: URL) throws -> RouteImport {
        #if canImport(Darwin)
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        #endif
        guard url.isFileURL else { throw URLError(.unsupportedURL) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let next = try handle.read(upToCount: 1_048_576), !next.isEmpty {
            try Task.checkCancellation()
            guard data.count + next.count <= sizeLimit else {
                throw NSError(domain: "RouteImport", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "The file exceeds 64 MB. Export a smaller date range or split it into individual trips."
                ])
            }
            data.append(next)
        }
        return try decode(data, name: url.deletingPathExtension().lastPathComponent)
    }

    static func decode(_ data: Data, name: String) throws -> RouteImport {
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
        let first = bytes.first { $0 != 32 && $0 != 10 && $0 != 9 && $0 != 13 }
        switch first {
        case 60: // <
            return RouteImport(tracks: try GPXCodec.decodeSegments(data), isHistory: false, name: name)
        case 123, 91: // { or [
            return RouteImport(tracks: try DriveHistory.decode(data), isHistory: true, name: name)
        default:
            return RouteImport(tracks: try DriveCSV.decode(data), isHistory: true, name: name)
        }
    }

    struct Selection {
        let track: GPXTrack
        let recording: RecordedRoute?
        let title: String
        let points: [RoutePoint]
        let elevations: [Double]?
    }

    func prepare(_ track: GPXTrack) -> Selection {
        let title = isHistory ? track.title : (tracks.count > 1 ? name + " · " + track.title : name)
        let samples = track.samples
        // A coarse Timeline may assign the same minute to several points.
        // Never drop those points or infer an instantaneous speed between them.
        let usableTiming = !isHistory || zip(samples, samples.dropFirst()).allSatisfy { a, b in
            guard let start = a.time, let end = b.time else { return false }
            return end > start
        }
        if usableTiming, let recording = GPXCodec.recording(samples, name: title),
           !isHistory || recording.segmentMPH.allSatisfy({ $0 <= RouteRecording.maximumPlausibleMPH }) {
            return Selection(track: track, recording: recording, title: title,
                             points: recording.points, elevations: recording.altitudes)
        }

        // Subdivide sparse paths for street matching and editing. Preserve all
        // original samples for export and avoid expanding a long file unboundedly.
        let raw = samples.map(\.point)
        let heights = track.altitudes
        let lengths = RouteTiming.segmentLengths(raw)
        let budget = RouteRecording.maximumPoints - raw.count
        guard budget > 0, let first = raw.first else {
            return Selection(track: track, recording: nil, title: title, points: raw, elevations: heights)
        }
        let spacing = max(10, lengths.reduce(0, +) / Double(budget))
        var points = [first]
        var elevations: [Double] = heights.map { [$0[0]] } ?? []
        for (i, length) in lengths.enumerated() {
            let pieces = max(1, Int(ceil(length / spacing)))
            let a = raw[i], b = raw[i + 1]
            let delta = (b.longitude - a.longitude).remainder(dividingBy: 360)
            for j in 1..<pieces {
                let t = Double(j) / Double(pieces)
                let lon = (a.longitude + t * delta).remainder(dividingBy: 360)
                points.append(RoutePoint(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: lon))
                if let heights { elevations.append(heights[i] + t * (heights[i + 1] - heights[i])) }
            }
            points.append(b)
            if let heights { elevations.append(heights[i + 1]) }
        }
        return Selection(track: track, recording: nil, title: title, points: points,
                         elevations: heights == nil ? nil : elevations)
    }
}
