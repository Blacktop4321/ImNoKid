import Foundation

@main
struct DriveCSVChecks {
    static func main() throws {
        try checkQuotedCSV()
        try checkExplicitUnits()
        try checkSeparateDrives()
        try checkGaps()
        checkInvalidCSV()
        print("Drive CSV checks passed")
    }

    static func checkExplicitUnits() throws {
        for (header, value) in [("timestamp_ms", "2500"), ("timestamp_s", "2.5")] {
            let tracks = try decode("lat,long,\(header)\n0,0,0\n0,0.0001,\(value)\n")
            precondition(tracks.count == 1)
            precondition(tracks[0].samples.map(\.time?.timeIntervalSince1970) == [0, 2.5])
        }
    }

    static func decode(_ text: String) throws -> [GPXTrack] {
        try DriveCSV.decode(Data(text.utf8))
    }

    static func checkQuotedCSV() throws {
        let csv = """
        \u{feff}"Trip ID",Notes,Longitude,LATITUDE,Time (UTC),Elevation (m)
        "Trip ""A"", west","line 1
        line 2","-122","37",2025-01-01T01:00:00.125+01:00,10.5
        "Trip ""A"", west",,"-122",37,1735689605.125,
        "Trip ""A"", west",end,-122.001,37,1735689615125,-2
        """.replacingOccurrences(of: "\n", with: "\r\n")
        let tracks = try decode(csv)
        precondition(tracks.count == 1 && tracks[0].title.contains("Trip \"A\", west"))
        let samples = tracks[0].samples
        precondition(samples.map(\.point.longitude) == [-122, -122, -122.001])
        precondition(samples.map(\.ele) == [10.5, nil, -2])
        precondition(samples.compactMap { $0.time?.timeIntervalSince1970 } ==
                     [1_735_689_600.125, 1_735_689_605.125, 1_735_689_615.125])
        let drive = GPXCodec.recording(samples, name: tracks[0].title)!
        precondition(drive.stops?.first?.expectedWait == 5 && abs(drive.duration - 15) < 0.001)
    }

    static func checkSeparateDrives() throws {
        let tracks = try decode("""
        lat,lng,drive_id,speed
        0,0,A,35
        0,0.001,A,40
        0,0.002,B,30
        0,0.003,A,25
        0,0.004,A,20

        0,0.005,A,20
        0,0.006,A,20
        0,1,A,10
        0,1.001,A,8
        """)
        precondition(tracks.map(\.id) == [0, 1, 2, 3])
        precondition(tracks.map { $0.samples.map(\.point.longitude) } ==
                     [[0, 0.001], [0.003, 0.004], [0.005, 0.006], [1, 1.001]])
        for track in tracks {
            precondition(track.samples.allSatisfy { $0.time == nil && $0.ele == nil })
            precondition(GPXCodec.recording(track.samples, name: track.title) == nil)
        }
    }

    static func checkGaps() throws {
        let tracks = try decode("""
        lat,lon,timestamp
        0,0,1735689600
        0,0.0001,1735689605
        0,0.0002,
        0,0.0003,1735690506
        0,0.0004,1735690511
        0,0.0005,1735689600
        0,0.0006,1735689605
        0,0.0106,1735689606
        0,0.0107,1735689611
        """)
        precondition(tracks.map(\.samples.count) == [3, 2, 2, 2])
        precondition(tracks[0].samples.last?.time == nil)
        precondition(tracks.map { $0.samples[0].point.longitude } == [0, 0.0003, 0.0005, 0.0106])

        let tied = try decode("""
        lat,lon,time
        0,0,1735689600
        0,0.001,1735689600
        0,0.2,1735689600
        0,0.201,1735689600
        """)
        precondition(tied.map(\.samples.count) == [2, 2])
        precondition(tied.allSatisfy { GPXCodec.recording($0.samples, name: $0.title) == nil })
    }

    static func checkInvalidCSV() {
        for csv in ["", "lat,lon\n1,2", "lat,lon\n1,2\n\n1,2.001", "lat,lon\n1,2\n1,2",
                    "x,y\n1,2\n1,2.001", "lat,lon,lng\n1,2,3\n1,2.001,3.001",
                    "lat,lon\n1,2\n1,2.001\n1,999\n1,2.002", "lat,lon\n1,2\nNaN,3\n1,2.001",
                    "lat,lon\n1,2\n1,2.001\n1", "lat,lon\n1,2\n1,2.001\n1,2,3",
                    "lat,lon\n1,2\n1,2.001\n\"1,2", "lat,lon\n1,2\n1,2.001\n\"1\"x,2",
                    "lat,lon,alt\n1,2,0\n1,2.001,inf"] {
            precondition((try? decode(csv)) == nil, csv)
        }
        for time in ["03/04/2025", "20250101", "2025-01-01T00:00:01", "2025-02-30T00:00:00Z",
                     "2025-01-01T00:00:01Zjunk", "nan", "1e15"] {
            do {
                _ = try decode("lat,long,time\n1,2,1735689600\n1,2.0001,1735689601\n1,2.0002,\(time)")
                preconditionFailure(time)
            } catch {
                precondition(error.localizedDescription.contains("row 4"))
            }
        }
        precondition((try? DriveCSV.decode(Data([0xff, 0xfe, 0]))) == nil)
    }
}
