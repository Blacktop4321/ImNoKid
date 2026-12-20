import Foundation

@main
struct RouteImportChecks {
    static func main() throws {
        let csv = """
        latitude,longitude,timestamp,altitude
        0,179.999,2025-01-01T00:00:00Z,20
        0,-179.999,2025-01-01T00:00:00Z,40
        """
        let file = try RouteImport.decode(Data(csv.utf8), name: "path")
        precondition(file.isHistory && file.tracks.count == 1)
        let chosen = file.prepare(file.tracks[0])
        precondition(chosen.recording == nil && chosen.points.count > 20)
        precondition(chosen.points.allSatisfy { abs($0.longitude) >= 179.999 })
        precondition(chosen.elevations?.count == chosen.points.count && chosen.elevations?.last == 40)
        precondition(chosen.track.samples.count == 2)
        let timed = """
        [{"startTime":"2025-01-01T01:00:00Z","timelinePath":[
          {"point":"geo:0,0","durationMinutesOffsetFromStartTime":0},
          {"point":"geo:0.001,0","durationMinutesOffsetFromStartTime":1}]}]
        """
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data(("\u{FEFF}  " + timed).utf8).write(to: tmp)
        let timeline = try RouteImport.read(tmp)
        let drive = timeline.prepare(timeline.tracks[0])
        precondition(timeline.isHistory && abs((drive.recording?.duration ?? 0) - 60) < 0.01)
        let exported = GPXCodec.export(drive.track.samples, name: drive.title)
        let gpx = try RouteImport.decode(Data(exported.utf8), name: "exported")
        precondition(!gpx.isHistory && gpx.prepare(gpx.tracks[0]).recording != nil)
        let signs = [RouteStop(distance: 4, kind: .trafficSignal),
                     RouteStop(distance: 8, kind: .stopSign),
                     RouteStop(distance: 10, kind: .recordedStop, fixedWait: 7)]
        let hints = RouteSpeedHints(stops: signs).stoppingAtEveryLight()
        let stops = hints.stops!
        precondition(stops[0].waitSeconds(roll: 0.01, fraction: 0.1) == 15)
        precondition(stops[0].expectedWait == 15 && stops[1...] == signs[1...])
        precondition(!RouteStop(distance: 8, kind: .trafficSignal, fixedWait: .nan).isValid)
        let path = (0...400).map { RoutePoint(latitude: Double($0) / 1000, longitude: 0) }
        let chunks = OverpassClient.chunks(path)
        precondition(chunks.count == 3 && chunks.first?.first == path.first && chunks.last?.last == path.last)
        for (a, b) in zip(chunks, chunks.dropFirst()) { precondition(a.last == b.first) }
        let query = OverpassClient.query(chunks[0])
        precondition(query.contains("[crossing=traffic_signals]") && query.contains("US:R1-1"))
        precondition(query.contains("0.000000,0.000000") && query.contains(".w out body geom;"))
        precondition(OverpassClient.chunks([]).isEmpty)
        print("Route import, light policy and road query checks passed")
    }
}
