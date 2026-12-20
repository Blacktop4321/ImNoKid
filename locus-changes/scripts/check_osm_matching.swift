import Foundation

@main
struct OSMChecks {
    static func main() throws {
        let scale = 111_320 * cos(40.0 * Double.pi / 180)
        func lon(_ meters: Double) -> Double { -75 + meters / scale }
        let route = (0...40).map { RoutePoint(latitude: 40, longitude: lon(Double($0) * 10)) }
        let json = """
        {"elements":[
          {"type":"way","id":1,"nodes":[1,2,3,4],
           "tags":{"highway":"residential","maxspeed":"25 mph"},
           "geometry":[{"lat":40,"lon":-75},{"lat":40,"lon":\(lon(150))},
                       {"lat":40,"lon":\(lon(300))},{"lat":40,"lon":\(lon(400))}]},
          {"type":"way","id":2,"nodes":[5,3,6,7],
           "tags":{"highway":"primary","maxspeed":"50"},
           "geometry":[{"lat":39.999,"lon":\(lon(300))},{"lat":40,"lon":\(lon(300))},
                       {"lat":40.000072,"lon":\(lon(300))},{"lat":40.001,"lon":\(lon(300))}]},
          {"type":"node","id":2,"lat":40,"lon":\(lon(150)),"tags":{"highway":"traffic_signals"}},
          {"type":"node","id":8,"lat":40,"lon":\(lon(160)),"tags":{"highway":"traffic_signals"}},
          {"type":"node","id":6,"lat":40.000072,"lon":\(lon(300)),"tags":{"highway":"stop"}},
          {"type":"node","id":3,"lat":40,"lon":\(lon(300)),"tags":{"highway":"stop"}},
          {"type":"way","id":9,"nodes":[1,2],"geometry":[{"lat":40,"lon":-75},null]},
          {"type":"way","id":10,"nodes":[1],"geometry":[]},
          {"type":"unknown","id":99},{"type":"node","id":"invalid"}
        ]}
        """
        func decode(_ value: String) throws -> OSMElements {
            try JSONDecoder().decode(OSMElements.self, from: Data(value.utf8))
        }
        let partial = json.replacingOccurrences(of: "\"elements\"", with: "\"remark\":\"runtime error\",\"elements\"")
        precondition((try? decode(partial)) == nil)
        let elements = try decode(json)
        precondition(elements.ways.count == 2 && elements.nodes.count == 4)
        let profile = OSMRouteMatcher.match(route: route, elements: elements)
        precondition(profile.roadClasses.count == 40 && profile.roadClasses.allSatisfy { $0 == .residential })
        precondition(profile.speedLimitMPH.count == 40 && profile.speedLimitMPH.allSatisfy { $0 == 25 })
        precondition(abs(profile.limitFraction - 1) < 1e-6 && abs(profile.matchedFraction - 1) < 1e-6)
        let stops = profile.stops
        precondition(stops.count == 2)
        precondition(stops[0].kind == .trafficSignal && abs(stops[0].distance - 150) < 3)
        precondition(stops[1].kind == .stopSign && abs(stops[1].distance - 300) < 3)

        // Remove the junction sign to prove that merging didn't hide a cross-street false positive.
        let withoutJunction = try decode(json.replacingOccurrences(of: "\"node\",\"id\":3", with: "\"node\",\"id\":33"))
        precondition(OSMRouteMatcher.match(route: route, elements: withoutJunction).stops == [stops[0]])
        let variant = try decode(json.replacingOccurrences(of: "25 mph", with: "25 mph\",\"maxspeed:forward\":\"30 mph"))
        let forward = OSMRouteMatcher.match(route: route, elements: variant)
        let reverse = OSMRouteMatcher.match(route: Array(route.reversed()), elements: variant)
        precondition(forward.speedLimitMPH.allSatisfy { $0 == 30 })
        precondition(reverse.speedLimitMPH.allSatisfy { $0 == 25 })
        let north = [39.999, 40.0, 40.001].map { RoutePoint(latitude: $0, longitude: lon(300)) }
        // The side street's sign is north of the intersection. It applies to southbound traffic.
        precondition(OSMRouteMatcher.match(route: north, elements: withoutJunction).stops.isEmpty)
        let south = Array(north.reversed())
        precondition(OSMRouteMatcher.match(route: south, elements: withoutJunction).stops.count == 1)
        let noSideSign = json.replacingOccurrences(of: #""node","id":6"#, with: #""node","id":66"#)
        let minorOnly = try decode(noSideSign)
        precondition(OSMRouteMatcher.match(route: north, elements: minorOnly).stops.isEmpty)
        let allWay = try decode(noSideSign.replacingOccurrences(of: #""highway":"stop""#,
                                                                with: #""highway":"stop","stop":"all""#))
        precondition(OSMRouteMatcher.match(route: north, elements: allWay).stops.count == 1)
        let turn = [route[0], route[30], north[2]]
        let turning = OSMRouteMatcher.match(route: turn, elements: elements)
        precondition(turning.stops.map(\.kind) == [.trafficSignal, .stopSign])

        // Co-located signals are one event per approach, even on a tight turnaround.
        let around = OSMRouteMatcher.match(route: [route[0], route[16], route[0]], elements: elements)
        precondition(around.stops.count == 2 && around.stops.allSatisfy { $0.kind == .trafficSignal })
        precondition(abs(around.stops[1].distance - 170) < 2)
        // The same spacing between two separately connected junctions must preserve both.
        let adjacent = try decode("""
        {"elements":[
          {"type":"way","id":1,"nodes":[1,2,3,4],"tags":{"highway":"residential"},
           "geometry":[{"lat":40,"lon":-75},{"lat":40,"lon":\(lon(150))},
                       {"lat":40,"lon":\(lon(160))},{"lat":40,"lon":\(lon(400))}]},
          {"type":"way","id":2,"nodes":[2,5],"tags":{"highway":"residential"},
           "geometry":[{"lat":40,"lon":\(lon(150))},{"lat":40.001,"lon":\(lon(150))}]},
          {"type":"way","id":3,"nodes":[3,6],"tags":{"highway":"residential"},
           "geometry":[{"lat":40,"lon":\(lon(160))},{"lat":39.999,"lon":\(lon(160))}]},
          {"type":"node","id":2,"lat":40,"lon":\(lon(150)),"tags":{"highway":"traffic_signals"}},
          {"type":"node","id":3,"lat":40,"lon":\(lon(160)),"tags":{"highway":"stop","direction":"forward"}}
        ]}
        """)
        precondition(OSMRouteMatcher.match(route: route, elements: adjacent).stops.map(\.kind) == [.trafficSignal, .stopSign])
        precondition(OSMRouteMatcher.match(route: Array(route.reversed()), elements: adjacent).stops.count == 1)

        let twoRoads = """
        {"elements":[
          {"type":"way","id":1,"nodes":[1,2,3],"tags":{"highway":"primary","oneway":"yes","maxspeed":"45 mph"},
           "geometry":[{"lat":39.99996,"lon":-75},{"lat":39.99996,"lon":\(lon(200))},{"lat":39.99996,"lon":\(lon(400))}]},
          {"type":"way","id":2,"nodes":[4,5,6],"tags":{"highway":"service","oneway":"-1","maxspeed:backward":"15 mph"},
           "geometry":[{"lat":40.00004,"lon":-75},{"lat":40.00004,"lon":\(lon(200))},{"lat":40.00004,"lon":\(lon(400))}]},
          {"type":"node","id":5,"lat":40.00004,"lon":\(lon(200)),"tags":{"highway":"traffic_signals"}}
        ]}
        """
        let parallel = try decode(twoRoads)
        let east = OSMRouteMatcher.match(route: route, elements: parallel)
        let west = OSMRouteMatcher.match(route: Array(route.reversed()), elements: parallel)
        precondition(east.speedLimitMPH.allSatisfy { $0 == 45 } && east.stops.isEmpty)
        precondition(west.speedLimitMPH.allSatisfy { $0 == 15 } && west.stops.count == 1)
        let twoWay = try decode(twoRoads.replacingOccurrences(of: "yes", with: "no")
            .replacingOccurrences(of: #""-1""#, with: #""no""#))
        let ambiguous = OSMRouteMatcher.match(route: route, elements: twoWay)
        precondition(ambiguous.matchedFraction == 0 && ambiguous.limitFraction == 0 && ambiguous.stops.isEmpty)

        // Directional signs, a duplicate pair of signal nodes and an independently mapped sign.
        let controls = try decode("""
        {"elements":[
          {"type":"way","id":1,"nodes":[1,2,3,4,5,6,7],
           "tags":{"highway":"secondary","maxspeed":"45 mph","maxspeed:backward":"signals"},
           "geometry":[{"lat":40,"lon":-75},{"lat":40,"lon":\(lon(50))},{"lat":40,"lon":\(lon(100))},
                       {"lat":40,"lon":\(lon(150))},{"lat":40,"lon":\(lon(200))},{"lat":40,"lon":\(lon(210))},
                       {"lat":40,"lon":\(lon(400))}]},
          {"type":"node","id":2,"lat":40,"lon":\(lon(50)),"tags":{"traffic_sign:forward":"US:R1-1"}},
          {"type":"node","id":3,"lat":40,"lon":\(lon(100)),"tags":{"traffic_sign:backward":"stop"}},
          {"type":"node","id":4,"lat":40,"lon":\(lon(150)),
           "tags":{"highway":"traffic_signals","traffic_signals:direction":"backward"}},
          {"type":"node","id":5,"lat":40,"lon":\(lon(200)),"tags":{"crossing":"traffic_signals"}},
          {"type":"node","id":6,"lat":40,"lon":\(lon(210)),"tags":{"highway":"traffic_signals"}},
          {"type":"node","id":8,"lat":39.99997,"lon":\(lon(300)),"tags":{"traffic_sign":"US:R1-1","direction":"270"}}
        ]}
        """)
        let returnTrip = [route[0], route[40], route[40], route[0]]
        let visits = OSMRouteMatcher.match(route: returnTrip, elements: controls)
        precondition(visits.speedLimitMPH == [45, nil, nil])
        precondition(abs(visits.limitFraction - 0.5) < 1e-6)
        precondition(visits.stops.map(\.kind) == [.stopSign, .trafficSignal, .stopSign, .trafficSignal,
                                               .trafficSignal, .stopSign])
        for (hit, expected) in zip(visits.stops, [50.0, 200, 300, 590, 650, 700]) {
            precondition(abs(hit.distance - expected) < 2)
        }

        // Multiple real speed zones or a short overlap must not be replaced by one midpoint.
        let zones = """
        {"elements":[
          {"type":"way","id":1,"nodes":[1,2],"tags":{"highway":"secondary","maxspeed:lanes":"25 mph|25 mph"},
           "geometry":[{"lat":40,"lon":-75},{"lat":40,"lon":\(lon(100))}]},
          {"type":"way","id":2,"nodes":[2,3],"tags":{"highway":"secondary","maxspeed":"45 mph"},
           "geometry":[{"lat":40,"lon":\(lon(100))},{"lat":40,"lon":\(lon(400))}]}
        ]}
        """
        let span = [route[0], route[40]]
        let mixed = OSMRouteMatcher.match(route: span, elements: try decode(zones))
        precondition(mixed.speedLimitMPH == [25] && abs(mixed.limitFraction - 1) < 1e-6)
        let missing = try decode(zones.replacingOccurrences(of: "45 mph", with: "none"))
        let sparse = OSMRouteMatcher.match(route: span, elements: missing)
        precondition(sparse.speedLimitMPH == [nil] && abs(sparse.limitFraction - 0.25) < 0.03)

        // A sparse 20 km diagonal motorway edge must still match without a giant bounding box.
        let diagonal = """
        {"elements":[{"type":"way","id":50,"nodes":[50,51],"tags":{"highway":"motorway","maxspeed":"65 mph"},
          "geometry":[{"lat":40,"lon":-75},{"lat":40.127,"lon":-74.834}]}]}
        """
        let along = (0...100).map { i -> RoutePoint in
            let t = Double(i) / 100
            return RoutePoint(latitude: 40 + 0.127 * t, longitude: -75 + 0.166 * t)
        }
        let highway = OSMRouteMatcher.match(route: along, elements: try decode(diagonal))
        precondition(highway.roadClasses.allSatisfy { $0 == .highway } && highway.speedLimitMPH.allSatisfy { $0 == 65 })

        let wrongWay = OSMRouteMatcher.match(route: [along.last!, along[0]], elements: try decode(diagonal))
        precondition(wrongWay.matchedFraction == 0)

        // A shorter path across the date line must not generate a world-spanning grid.
        let across = [179.999, 180, -179.999].map { RoutePoint(latitude: 0, longitude: $0) }
        let dateLine = try decode("""
        {"elements":[{"type":"way","id":1,"nodes":[1,2,3],"tags":{"highway":"road","maxspeed":"35 mph"},
         "geometry":[{"lat":0,"lon":179.999},{"lat":0,"lon":-180},{"lat":0,"lon":-179.999}]},
         {"type":"node","id":2,"lat":0,"lon":-180,"tags":{"crossing":"traffic_signals"}}]}
        """)
        let crossing = OSMRouteMatcher.match(route: [across[0], across[2]], elements: dateLine)
        precondition(OSMRouteMatcher.simplify(across, toleranceMeters: 1) == [across[0], across[2]])
        precondition(crossing.stops.count == 1 && abs(crossing.stops[0].distance - 111) < 1)
        precondition(crossing.speedLimitMPH == [35])
        let unknown = OSMRouteMatcher.merge(profile: crossing, mapKitClasses: [.mainRoad], segmentCount: 1)
        precondition(unknown.roadClasses == [.mainRoad])

        for tag in ["35 mph", "35mph", " 35 MPH ; 35mph", "35 mph|35 mph"] {
            precondition(OSMRouteMatcher.maxspeedMPH(tag) == 35)
        }
        for tag in ["50", "50 km/h", "50kmh", "50 KPH", "50 kmph"] {
            precondition(abs((OSMRouteMatcher.maxspeedMPH(tag) ?? 0) - 31.0686) < 0.0001)
        }
        for tag: String? in ["none", "US:urban", "walk", "signals", "", "201 mph", "40;30", "35 mph ; 30",
                             "50|70", "50|", "35 mph @ (Mo-Fr)", "0", "-2", "NaN", "1e2", nil] {
            precondition(OSMRouteMatcher.maxspeedMPH(tag) == nil)
        }
        precondition(OSMRouteMatcher.roadClass(highway: "trunk_link") == .highway)
        precondition(OSMRouteMatcher.roadClass(highway: "secondary") == .mainRoad)
        precondition(OSMRouteMatcher.roadClass(highway: "service") == .residential)
        precondition(OSMRouteMatcher.roadClass(highway: "path") == nil)
        let many = (0..<10_000).map { RoutePoint(latitude: 40, longitude: lon(Double($0))) }
        precondition(OSMRouteMatcher.simplify(many, toleranceMeters: 5) == [many[0], many[9999]])
        let fallback = OSMRouteMatcher.merge(profile: profile, mapKitClasses: [.highway], segmentCount: 1)
        precondition(fallback == RouteSpeedHints(roadClasses: [.highway]))
        precondition(RouteStop.waitSeconds(kind: .trafficSignal, roll: 0.39, fraction: 1) == 0)
        precondition(RouteStop.waitSeconds(kind: .trafficSignal, roll: 0.4, fraction: 2) == 40)
        precondition(RouteStop.waitSeconds(kind: .stopSign, roll: 0, fraction: 0.5) == 2.75)
        precondition(MovementSpeed.brakingCap(distanceToStop: 20) == 10)
        precondition(MovementSpeed.brakingCap(distanceToStop: .infinity) == 0)
        precondition(SegmentSpeeds.expectedStopSeconds(stops: stops, after: 0) == 16.25)
        precondition(SegmentSpeeds.expectedStopSeconds(stops: stops, after: stops[0].distance) == 2.75)
        var hints = RouteSpeedHints(roadClasses: [.highway], speedLimitMPH: [30], stops: Array(stops.reversed()))
        precondition(SegmentSpeeds.mph(segment: 0, source: .roadType, hints: hints,
                                       roadMPH: { $0.defaultMPH }, targetMPH: 10) == 30)
        hints.speedLimitMPH = [.infinity]
        let valid = hints.validated(segmentCount: 1)
        precondition(valid.speedLimitMPH == nil && valid.stops == stops)
        print("OpenStreetMap checks passed")
    }
}
