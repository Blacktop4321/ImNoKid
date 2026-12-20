import Foundation

@main
struct GPXChecks {
    static func main() throws {
        try checkDisconnectedTracks()
        try checkRoutesAndExtensions()
        try checkTimedExport()
        try checkIncompleteInput()
        print("GPX checks passed")
    }

    static func checkDisconnectedTracks() throws {
        let data = Data("""
        <gpx><trk>
          <trkseg>
            <trkpt lat="0" lon="0"><time>2025-01-01T00:00:00Z</time></trkpt>
            <trkpt lat="0.0001" lon="0"><time>2025-01-01T00:00:05Z</time></trkpt>
          </trkseg>
          <trkseg>
            <trkpt lat="0.0101" lon="0"><time>2025-01-01T00:00:10Z</time></trkpt>
            <trkpt lat="0.0102" lon="0"><time>2025-01-01T00:00:15Z</time></trkpt>
          </trkseg>
        </trk></gpx>
        """.utf8)
        let tracks = try GPXCodec.decodeSegments(data)
        precondition(tracks.map(\.samples.count) == [2, 2])
        precondition((try? GPXCodec.parse(data)) == nil)
        let a = tracks[0].samples[1], b = tracks[1].samples[0]
        let gap = RouteTiming.segmentLengths([a.point, b.point])[0]
        let mph = MovementSpeed.mph(forMetersPerSecond: gap / b.time!.timeIntervalSince(a.time!))
        precondition(abs(mph - 497.47) < 0.05)
        for track in tracks {
            let route = GPXCodec.recording(track.samples, name: track.title)!
            precondition(route.segmentMPH.count == 1 && route.segmentMPH[0] < 5)
            precondition(abs(route.duration - 5) < 0.001)
        }
    }

    static func checkRoutesAndExtensions() throws {
        let data = Data("""
        <g:gpx xmlns:g="http://www.topografix.com/GPX/1/0" xmlns:other="urn:other">
          <g:wpt lat="1" lon="1"/>
          <g:rte><g:rtept lat="2" lon="1"/><g:rtept lat="3" lon="1"/></g:rte>
          <g:trk><g:trkseg><g:trkpt lat="99.0e-2" lon="0"/></g:trkseg>
          <g:trkseg>
            <g:trkpt lat="4" lon="1">
              <g:extensions><g:time>2025-01-01T00:00:00Z</g:time></g:extensions>
              <other:ele>100</other:ele>
            </g:trkpt>
            <g:trkpt lat="5" lon="1"><g:ele><![CDATA[-17.25]]></g:ele></g:trkpt>
          </g:trkseg></g:trk>
          <g:trk><g:trkseg><g:trkpt lat="6" lon="1"/><g:trkpt lat="7" lon="1"/></g:trkseg></g:trk>
          <g:rte><g:rtept lat="8" lon="1"/><g:rtept lat="9" lon="1"/></g:rte>
        </g:gpx>
        """.utf8)
        let tracks = try GPXCodec.decodeSegments(data)
        precondition(tracks.map(\.id) == [0, 1, 2, 3])
        precondition(tracks.map { $0.samples.map(\.point.latitude) } == [[2, 3], [4, 5], [6, 7], [8, 9]])
        precondition(tracks.flatMap(\.samples).compactMap(\.time).isEmpty)
        precondition(tracks.flatMap(\.samples).compactMap(\.ele) == [-17.25])
        precondition(tracks[0].altitudes == nil && tracks[1].altitudes == [-17.25, -17.25])
    }

    static func checkTimedExport() throws {
        let samples = try GPXCodec.parse(Data("""
        <gpx><rte>
          <rtept lat="-0.00000001" lon="132.12345678901234">
            <ele> 0 </ele><time>2025-01-01T01:00:00.009+01:00</time>
          </rtept>
          <rtept lat="-0.00000001" lon="132.12345678901234">
            <time>2025-01-01T00:00:20.009555Z</time>
          </rtept>
          <rtept lat="0.001" lon="132.12345678901234"><time>2025-01-01T00:00:30Z</time></rtept>
          <rtept lat="0.002" lon="132.12345678901234">
            <ele>45.6</ele><time>2025-01-01T00:00:40Z</time>
          </rtept>
        </rte></gpx>
        """.utf8))
        let xml = GPXCodec.export(samples, name: "A & B")
        precondition(xml.contains("A &amp; B"))
        let direct = try GPXCodec.parse(Data(xml.utf8))
        precondition(direct.map(\.point) == samples.map(\.point))
        precondition(direct.map(\.ele) == [0, nil, nil, 45.6])
        precondition(direct.map(\.time) == samples.map(\.time))
        let drive = GPXCodec.recording(samples, name: "A & B")!
        precondition(abs(drive.recordedAt.timeIntervalSince1970 - 1_735_689_600.009) < 1e-6)
        precondition(abs(drive.stops![0].expectedWait - 20.000555) < 1e-6)
        precondition(drive.elevations == [0, nil, 45.6] && drive.altitudes == [0, 22.8, 45.6])
        let restored = try JSONDecoder().decode(RecordedRoute.self, from: JSONEncoder().encode(drive))
        // Even a different speed profile must not move the original arrival times.
        let hints = RouteSpeedHints(recordedMPH: [25, 25], stops: restored.stops, altitudes: restored.altitudes)
        let saved = GPXCodec.export(restored.points, name: restored.name, hints: hints,
                                    timestamps: restored.timestamps, elevations: restored.elevations)
        let parsed = try GPXCodec.parse(Data(saved.utf8))
        precondition(parsed.map(\.time) == samples.map(\.time))
        precondition(parsed.map(\.ele) == [0, 0, nil, 45.6])
    }

    static func checkIncompleteInput() throws {
        let route = #"<rte><rtept lat="0" lon="0"/><rtept lat="1" lon="1"/></rte>"#
        for xml in ["<gpx/>", "<gpx>\(route)", "<foo>\(route)</foo>", "<!DOCTYPE gpx><gpx>\(route)</gpx>",
                    #"<gpx><rte><rtept lat="1" lon="1"/></rte><rte><rtept lat="2" lon="2"/></rte></gpx>"#,
                    #"<gpx><rte><rtept lat="0" lon="0"/><rtept lat="500" lon="0"/><rtept lat="1" lon="1"/></rte></gpx>"#] {
            precondition((try? GPXCodec.decodeSegments(Data(xml.utf8))) == nil, xml)
        }
        for stamp in ["", "2025-01-01T00:00:00Z", "2024-01-01T00:00:00Z",
                      "2025-02-30T00:00:00Z", "2026-01-01T00:00:00Zjunk"] {
            let samples = try GPXCodec.parse(Data("""
            <gpx><rte>
              <rtept lat="1" lon="2"><time>2025-01-01T00:00:00Z</time></rtept>
              <rtept lat="2" lon="2"><time>\(stamp)</time></rtept>
            </rte></gpx>
            """.utf8))
            precondition(GPXCodec.recording(samples, name: "Untimed") == nil)
        }
    }
}
