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
        precondition(OSMRouteMatcher.match(route: north, elements: withoutJunction).stops.count == 1)
        let noSideSign = try decode(json.replacingOccurrences(of: "\"node\",\"id\":6", with: "\"node\",\"id\":66"))
        precondition(OSMRouteMatcher.match(route: north, elements: noSideSign).stops.isEmpty)

        // A sparse 20 km diagonal motorway edge must index as a corridor and still match.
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

        for tag in ["35 mph", "35mph", " 35 mph ; 30"] {
            precondition(OSMRouteMatcher.maxspeedMPH(tag) == 35)
        }
        for tag in ["50", "50 km/h"] {
            precondition(abs((OSMRouteMatcher.maxspeedMPH(tag) ?? 0) - 31.0686) < 0.0001)
        }
        precondition(OSMRouteMatcher.maxspeedMPH("40;30") == 40 / 1.609344)
        for tag: String? in ["none", "US:urban", "walk", "signals", "", "201 mph", nil] {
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
