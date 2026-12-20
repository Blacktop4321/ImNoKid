import Foundation

@main
struct DriveHistoryChecks {
    static func main() throws {
        try checkAndroidTimeline()
        try checkIOSTimeline()
        try checkVisitBoundaries()
        try checkTakeout()
        try checkRecords()
        try checkBoundaries()
        try checkInvalidInput()
        print("Google Maps history checks passed")
    }

    static func decode(_ json: String) throws -> [GPXTrack] {
        try DriveHistory.decode(Data(json.utf8))
    }

    static func checkAndroidTimeline() throws {
        let tracks = try decode("""
        {"semanticSegments":[
          {"startTime":"2025-01-01T00:00:00Z","timelinePath":[
            {"point":"37.7000000°, -122.4000000°","time":"2025-01-01T00:00:05.125Z"},
            {"point":"37.7020000°, -122.4000000°","time":"2025-01-01T00:01:05.125Z"}]},
          {"startTime":"2025-01-01T00:02:00Z","timelinePath":[
            {"point":"37.704°, -122.4°","time":"2025-01-01T00:02:05.125Z"},
            {"point":"37.705°, -122.4°","time":"2025-01-01T00:03:10Z"},
            {"point":"37.705°, -122.4°","time":"2025-01-01T00:03:40Z"},
            {"point":"37.706°, -122.4°","time":"2025-01-01T00:04:01Z"},
            {"point":"37.707°, -122.4°","time":"2025-01-01T00:04:10Z"}]},
          {"startTime":"2025-01-01T00:03:00Z","endTime":"2025-01-01T00:04:00Z","visit":{}},
          {"startTime":"2025-01-01T00:00:00Z","endTime":"2025-01-01T00:03:00Z",
           "activity":{"topCandidate":{"type":"IN_PASSENGER_VEHICLE"}}},
          {"startTime":"2025-01-01T00:04:00Z","endTime":"2025-01-01T00:08:00Z",
           "activity":{"topCandidate":{"type":"in passenger vehicle"}}}
        ]}
        """)
        precondition(tracks.map(\.id) == [0, 1] && tracks.map(\.samples.count) == [2, 3])
        precondition(tracks.allSatisfy { $0.title.hasPrefix("Drive") && $0.title.contains("points") })
        let drive = GPXCodec.recording(tracks[1].samples, name: tracks[1].title)!
        precondition(drive.points[0] == RoutePoint(latitude: 37.7, longitude: -122.4))
        precondition(abs(drive.recordedAt.timeIntervalSince1970 - 1_735_689_605.125) < 1e-6)
        precondition(abs(drive.duration - 120) < 1e-6)
    }

    static func checkIOSTimeline() throws {
        let tracks = try decode("""
        [
          {"startTime":"2025-01-01T01:00:00.000+0100","timelinePath":[
            {"point":"geo:-33.8,151.1","durationMinutesOffsetFromStartTime":"1"},
            {"point":"geo:-33.81,151.1","durationMinutesOffsetFromStartTime":3}]},
          {"startTime":"2025-01-02T01:00:00+01:00","timelinePath":[
            {"point":"geo:-33.8,151.1","durationMinutesOffsetFromStartTime":"2"},
            {"point":"geo:-33.801,151.1","durationMinutesOffsetFromStartTime":"2"},
            {"point":"geo:-33.802,151.1","time":"invalid"}]},
          {"startTime":"2025-01-03T01:00:00+01:00","timelinePath":[
            {"point":"geo:-33.8,151.1"}, {"point":"geo:-33.801,151.1"}]}
        ]
        """)
        precondition(tracks.count == 3 && tracks[0].samples.allSatisfy { $0.time == nil })
        precondition(tracks[1].samples[0].time == tracks[1].samples[1].time && tracks[1].samples[2].time == nil)
        precondition(GPXCodec.recording(tracks[1].samples, name: "Minute precision") == nil)
        let times = tracks[2].samples.compactMap(\.time).map(\.timeIntervalSince1970)
        precondition(times == [1_735_689_660, 1_735_689_780])
        precondition(tracks[2].samples[0].point == RoutePoint(latitude: -33.8, longitude: 151.1))
    }

    static func checkTakeout() throws {
        let tracks = try decode("""
        {"timelineObjects":[
          {"placeVisit":{"location":{"latitudeE7":1,"longitudeE7":2}}},
          {"activitySegment":{"activityType":"IN_PASSENGER_VEHICLE",
            "simplifiedRawPath":{"points":[
              {"latE7":350000000,"lngE7":-1000000000,"timestamp":"2025-01-01T00:00:00Z"},
              {"latE7":350010000,"lngE7":-1000000000,"timestampMs":"1735689610000"}]},
            "waypointPath":{"waypoints":[{"latE7":1,"lngE7":2},{"latE7":3,"lngE7":4}]}}},
          {"activitySegment":{"activityType":"WALKING","duration":{"startTimestampMs":1735689630000},
            "simplifiedRawPath":{"points":[{"latE7":350000000,"lngE7":-1000000000},{"latE7":null}]},
            "waypointPath":{"waypoints":[{"latE7":350010000,"lngE7":-1000000000},
                                         {"latE7":350020000,"lngE7":-1000000000}]}}}
        ]}
        """)
        precondition(tracks.map(\.samples.count) == [2, 2])
        precondition(tracks[0].title.hasPrefix("Walk") && tracks[0].samples.allSatisfy { $0.time == nil })
        precondition(tracks[1].samples[0].point == RoutePoint(latitude: 35, longitude: -100))
        precondition(tracks[1].samples[1].time?.timeIntervalSince1970 == 1_735_689_610)
    }

    static func checkVisitBoundaries() throws {
        let tracks = try decode("""
        [{"startTime":"2025-06-01T00:00:00Z","endTime":"2025-06-01T00:01:00Z",
          "activity":{"topCandidate":{"type":"DRIVING"}}},
         {"startTime":"2025-06-01T00:01:00Z","endTime":"2025-06-01T00:02:00Z","visit":{}},
         {"startTime":"2025-06-01T00:03:30Z","endTime":"2025-06-01T00:04:30Z","visit":{}},
         {"startTime":"2025-06-01T00:00:00Z","timelinePath":[
           {"point":"geo:0,0","durationMinutesOffsetFromStartTime":0},
           {"point":"geo:0,0.001","durationMinutesOffsetFromStartTime":1},
           {"point":"geo:0,0.002","durationMinutesOffsetFromStartTime":2},
           {"point":"geo:0,0.003","durationMinutesOffsetFromStartTime":3},
           {"point":"geo:0,0.004","durationMinutesOffsetFromStartTime":5},
           {"point":"geo:0,0.005","durationMinutesOffsetFromStartTime":6}]}]
        """)
        precondition(tracks.map(\.samples.count) == [2, 2, 2])
        precondition(tracks[2].title.hasPrefix("Drive"))
    }

    static func checkRecords() throws {
        let tracks = try decode("""
        {"locations":[
          {"deviceTag":1,"latitudeE7":350040000,"longitudeE7":-1000000000,"timestampMs":1735693220000},
          {"deviceTag":2,"latitudeE7":350020000,"longitudeE7":-1000000000,"timestampMs":"1735693205000"},
          {"deviceTag":1,"latitudeE7":350030000,"longitudeE7":-1000000000,"timestampMs":1735693210000},
          {"deviceTag":2,"latitudeE7":350010000,"longitudeE7":-1000000000,"timestampMs":1735693195000},
          {"deviceTag":1,"latitudeE7":350020000,"longitudeE7":-1000000000,"timestamp":"2025-01-01T00:00:30Z"},
          {"deviceTag":1,"latitudeE7":350010000,"longitudeE7":-1000000000,"timestampMs":"1735689620000","altitude":72}
        ]}
        """)
        precondition(tracks.map(\.samples.count) == [2, 2, 2])
        precondition(tracks.map { $0.samples[0].time!.timeIntervalSince1970 } == [1_735_693_210, 1_735_693_195, 1_735_689_620])
        precondition(tracks[2].samples.map(\.ele) == [72, nil])
    }

    static func checkBoundaries() throws {
        let tracks = try decode("""
        [{"timelinePath":[
          {"point":"0,0","time":"2025-01-01T01:00:00Z"},
          {"point":"0,0.001","time":"2025-01-01T01:00:10Z"},
          {"point":"0,0.002"},
          {"point":"0,0.003","time":"2025-01-01T01:55:00Z"},
          {"point":"0,0.004","time":"2025-01-01T01:55:10Z"},
          {"point":"0,0.04","time":"2025-01-01T01:55:11Z"},
          {"point":"0,0.041","time":"2025-01-01T01:55:21Z"},
          {"point":"90.5,0.04"},
          {"point":"0,0.042"},{"point":"0,0.043"},
          {"point":"45,0.044"},{"point":"45,0.045"}
        ]}]
        """)
        precondition(tracks.map(\.samples.count) == [2, 2, 3, 2, 2])
        precondition(tracks.map { $0.samples[0].point.longitude } == [0.04, 0.003, 0, 0.042, 0.044])
    }

    static func checkInvalidInput() throws {
        for json in [
            "invalid", "{}", "[]", #"{"locations":[{"latitudeE7":true,"longitudeE7":0}]}"#,
            #"[{"timelinePath":[{"point":"0,0"},{"point":"NaN,0"},{"point":"0,0.001"}]}]"#,
            #"[{"timelinePath":[{"point":"0,0"}]},{"timelinePath":[{"point":"0,0.001"}]}]"#,
            #"[{"timelinePath":[{"point":"0,0"},{"point":"0,0"}]}]"#,
            #"{"semanticSegments":[{"activity":{"start":"geo:0,0","end":"geo:0,0.001"}}]}"#
        ] {
            do {
                _ = try decode(json)
                preconditionFailure("Unusable history accepted")
            } catch {
                precondition(error.localizedDescription.contains("Google Maps"))
            }
        }
    }
}
