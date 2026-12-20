import Foundation

struct OSMElements: Decodable {
    struct Coordinate: Decodable {
        let lat: Double
        let lon: Double
        var point: RoutePoint { RoutePoint(latitude: lat, longitude: lon) }
    }

    struct Element: Decodable {
        let type: String
        let id: Int64
        let lat: Double?
        let lon: Double?
        let tags: [String: String]?
        let nodes: [Int64]?
        // A null entry fails this element alone.
        let geometry: [Coordinate]?
    }

    private struct Entry: Decodable {
        let value: Element?
        init(from decoder: Decoder) throws {
            value = try? Element(from: decoder)
        }
    }

    private enum Keys: String, CodingKey { case elements, remark }
    private(set) var ways: [Int64: Element] = [:]
    private(set) var nodes: [Int64: Element] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        // Overpass can time out after returning some elements, even with HTTP 200.
        if let remark = try container.decodeIfPresent(String.self, forKey: .remark),
           !remark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .remark, in: container,
                                                    debugDescription: "Incomplete Overpass response")
        }
        var entries = try container.nestedUnkeyedContainer(forKey: .elements)
        while !entries.isAtEnd {
            guard let element = try entries.decode(Entry.self).value else { continue }
            switch element.type {
            case "way":
                guard let geometry = element.geometry, geometry.count >= 2,
                      geometry.count == element.nodes?.count,
                      geometry.allSatisfy({ $0.point.isValid }) else { continue }
                ways[element.id] = element
            case "node":
                guard let lat = element.lat, let lon = element.lon,
                      RoutePoint(latitude: lat, longitude: lon).isValid else { continue }
                nodes[element.id] = element
            default: continue
            }
        }
    }

    mutating func merge(_ other: OSMElements) {
        ways.merge(other.ways) { _, new in new }
        nodes.merge(other.nodes) { _, new in new }
    }
}

struct OSMRouteProfile: Equatable {
    var roadClasses: [RoadClass?]
    var speedLimitMPH: [Double?]
    var stops: [RouteStop]
    var matchedFraction: Double
    var limitFraction: Double
}

enum OSMRouteMatcher {
    static func maxspeedMPH(_ tag: String?) -> Double? {
        guard let tag else { return nil }
        var limit: Double?
        for part in tag.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ";" || $0 == "|" }) {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let number = token.prefix { "0123456789.".contains($0) }
            guard let value = Double(number) else { return nil }
            let mph: Double
            switch token.dropFirst(number.count).trimmingCharacters(in: .whitespaces) {
            case "mph": mph = value
            case "", "km/h", "kmh", "kph", "kmph": mph = value / 1.609344
            case "knots": mph = value * 1.852 / 1.609344
            default: return nil
            }
            // A route has no lane selection. Only use an unambiguous value.
            guard MovementSpeed.mphRange.contains(mph), limit == nil || limit == mph else { return nil }
            limit = mph
        }
        return limit
    }

    private static func speedLimit(_ tags: [String: String], direction: String) -> Double? {
        // An explicit directional "none" or "signals" must not inherit a numeric general limit.
        for key in ["maxspeed:motorcar", "maxspeed:motor_vehicle", "maxspeed", "maxspeed:lanes"] {
            if let value = tags["\(key):\(direction)"] ?? tags[key] { return maxspeedMPH(value) }
        }
        return nil
    }

    static func roadClass(highway: String) -> RoadClass? {
        switch highway {
        case "motorway", "motorway_link", "trunk", "trunk_link": return .highway
        case "primary", "primary_link", "secondary", "secondary_link",
             "tertiary", "tertiary_link", "unclassified": return .mainRoad
        case "residential", "living_street", "service": return .residential
        default: return nil
        }
    }

    private static func rank(_ road: RoadClass) -> Int {
        switch road {
        case .residential: return 1
        case .mainRoad: return 2
        case .highway: return 3
        }
    }

    private typealias Point = SIMD2<Double>

    private static func projection(latitude: Double, longitude: Double) -> (RoutePoint) -> Point {
        let scale = cos(latitude * .pi / 180) * 111_320
        return {
            var delta = $0.longitude - longitude
            if abs(delta) > 180 { delta += delta > 0 ? -360 : 360 }
            return Point(delta * scale, ($0.latitude - latitude) * 110_540)
        }
    }

    private struct Line {
        let start: Point
        let delta: Point
        let length: Double
        let unit: Point

        init(_ a: Point, _ b: Point) {
            start = a
            let vector = b - a
            delta = vector
            let size = hypot(vector.x, vector.y)
            length = size
            unit = size > 0 ? vector / size : .zero
        }

        func nearest(_ point: Point) -> (distance: Double, along: Double) {
            let offset = point - start
            let along = min(length, max(0, (offset * unit).sum()))
            let difference = offset - unit * along
            return (hypot(difference.x, difference.y), along)
        }
    }

    static func simplify(_ points: [RoutePoint], toleranceMeters: Double) -> [RoutePoint] {
        return simplifiedIndices(points, toleranceMeters: toleranceMeters).map { points[$0] }
    }

    static func simplifiedIndices(_ points: [RoutePoint], toleranceMeters: Double,
                                  anchors: [Int]? = nil) -> [Int] {
        guard points.count > 2 else { return Array(points.indices) }
        let xy = points.map(projection(latitude: points[0].latitude, longitude: points[0].longitude))
        let last = points.count - 1
        var keep = Array(repeating: false, count: points.count)
        keep[0] = true
        keep[last] = true
        let required = anchors ?? [0, last]
        for index in required { keep[index] = true }
        var stack = Array(zip(required, required.dropFirst()))
        while let (lo, hi) = stack.popLast() {
            let line = Line(xy[lo], xy[hi])
            var maximum = max(0, toleranceMeters)
            var split = lo
            for i in (lo + 1)..<hi {
                let distance = line.nearest(xy[i]).distance
                if distance > maximum {
                    maximum = distance
                    split = i
                }
            }
            if split != lo {
                keep[split] = true
                stack.append((lo, split))
                stack.append((split, hi))
            }
        }
        return points.indices.filter { keep[$0] }
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
        init(x: Int, y: Int) {
            self.x = x
            self.y = y
        }

        init(_ point: Point) {
            x = Int(floor(point.x / 40))
            y = Int(floor(point.y / 40))
        }
    }

    private struct Grid<Value> {
        var cells: [Cell: [Value]] = [:]
        var longLines: [Value] = []

        /// Index the corridor along an edge, keeping memory linear in its length.
        mutating func insert(_ value: Value, line: Line, margin: Double) {
            // Bound memory for sparse routes and anomalously long map edges.
            if line.length > 2_000 {
                longLines.append(value)
                return
            }
            let step = 20.0
            let samples = max(1, Int(ceil(line.length / step)))
            let reach = margin + step / 2
            var covered = Set<Cell>()
            for i in 0...samples {
                let p = line.start + line.delta * (Double(i) / Double(samples))
                let low = Cell(Point(p.x - reach, p.y - reach))
                let high = Cell(Point(p.x + reach, p.y + reach))
                for x in low.x...high.x {
                    for y in low.y...high.y { covered.insert(Cell(x: x, y: y)) }
                }
            }
            for cell in covered { cells[cell, default: []].append(value) }
        }

        func candidates(_ point: Point) -> [Value] {
            let local = cells[Cell(point)] ?? []
            return longLines.isEmpty ? local : local + longLines
        }
    }

    private static let roadRadius = 18.0
    private static let controlRadius = 18.0

    private struct Approach {
        var junction: Int64?
        var forward: Bool?
    }

    private struct Way {
        let road: RoadClass?
        let oneWay: Bool?
        let forwardLimit: Double?
        let backwardLimit: Double?
        var controls: [Int64: Approach] = [:]

        init(tags: [String: String], highway: String) {
            road = roadClass(highway: highway)
            forwardLimit = speedLimit(tags, direction: "forward")
            backwardLimit = speedLimit(tags, direction: "backward")
            switch tags["oneway"]?.lowercased() {
            case "yes", "true", "1": oneWay = true
            case "-1", "reverse": oneWay = false
            case nil where highway == "motorway" || tags["junction"] == "roundabout": oneWay = true
            default: oneWay = nil
            }
        }
    }

    private struct Edge {
        let way: Int
        let line: Line
    }

    private struct Match: Equatable {
        let way: Int
        let forward: Bool
    }

    private struct Network {
        var ways: [Way] = []
        var edges: [Edge] = []
        var grid = Grid<Int>()
        var minimumRank: [Int64: Int] = [:]

        init(_ elements: OSMElements, project: (RoutePoint) -> Point) {
            let streets = elements.ways.values.filter { element in
                guard let highway = element.tags?["highway"] else { return false }
                // highway=road has unspecified class. Preserve MapKit's fallback for it.
                return highway == "road" || roadClass(highway: highway) != nil
            }
            // A way split for a speed change has two incident edges, a junction has at least three.
            var degree: [Int64: Int] = [:]
            for street in streets where !elements.nodes.isEmpty {
                guard let ids = street.nodes else { continue }
                for i in ids.indices { degree[ids[i], default: 0] += i == 0 || i == ids.count - 1 ? 1 : 2 }
            }

            for street in streets {
                guard let tags = street.tags, let highway = tags["highway"],
                      let ids = street.nodes, let geometry = street.geometry else { continue }
                var way = Way(tags: tags, highway: highway)
                let points = geometry.map { project($0.point) }
                var offsets = [0.0]
                for i in 1..<points.count {
                    let line = Line(points[i - 1], points[i])
                    offsets.append(offsets[i - 1] + line.length)
                    guard line.length > 0 else { continue }
                    grid.insert(edges.count, line: line, margin: roadRadius)
                    edges.append(Edge(way: ways.count, line: line))
                }
                // A stop a few metres before a junction usually applies only on the way in.
                // Look at the junction on each side, even across intervening shape points.
                let junctions = ids.indices.filter { degree[ids[$0], default: 0] >= 3 }
                var next = 0
                for (i, id) in ids.enumerated() where elements.nodes[id] != nil {
                    minimumRank[id] = min(minimumRank[id] ?? Int.max, way.road.map(rank) ?? Int.max)
                    while next < junctions.count && junctions[next] < i { next += 1 }
                    var approach = Approach()
                    var nearest = 40.0
                    for index in [next - 1, next] where junctions.indices.contains(index) {
                        let j = junctions[index]
                        let distance = abs(offsets[j] - offsets[i])
                        guard distance <= nearest else { continue }
                        approach = Approach(junction: ids[j], forward: j == i ? nil : j > i)
                        nearest = distance
                    }
                    way.controls[id] = approach
                }
                ways.append(way)
            }
        }

        func bestMatch(_ point: Point, heading: Point, previous: Match? = nil) -> Match? {
            var best: Match?
            var score = Double.infinity
            var runnerUp = Double.infinity
            for index in grid.candidates(point) {
                let edge = edges[index]
                let dot = (edge.line.unit * heading).sum()
                guard abs(dot) >= 0.82 else { continue }  // Within about 35 degrees.
                let match = Match(way: edge.way, forward: dot > 0)
                if let allowed = ways[edge.way].oneWay, match.forward != allowed { continue }
                let hit = edge.line.nearest(point)
                guard hit.distance <= roadRadius else { continue }
                let angle = acos(min(1, abs(dot))) * 180 / .pi
                let endpoint = hit.along == 0 || hit.along == edge.line.length
                if endpoint, abs(((point - edge.line.start) * edge.line.unit).sum() - hit.along) > 5 { continue }
                // Prefer an edge that actually spans the sample over a nearby end of a road.
                let candidate = hit.distance + 0.3 * angle + (endpoint ? 2 : 0) - (match == previous ? 2 : 0)
                if candidate < score {
                    if match != best { runnerUp = score }
                    score = candidate
                    best = match
                } else if match != best {
                    runnerUp = min(runnerUp, candidate)
                }
            }
            // With two equally plausible parallel roads, the way ID cannot tell us the speed.
            guard let best, runnerUp - score >= 1.5 else { return nil }
            return best
        }

        func uniquelyNearest(_ point: Point, way: Int) -> Bool {
            var distance = Double.infinity
            var other = Double.infinity
            for index in grid.candidates(point) {
                let edge = edges[index]
                let d = edge.line.nearest(point).distance
                if edge.way == way { distance = min(distance, d) } else { other = min(other, d) }
            }
            return distance <= 8 && distance + 1.5 < other
        }
    }

    private struct Encounter {
        let junction: Int64?
        let heading: Point
        let stop: RouteStop

        func duplicates(_ other: Encounter) -> Bool {
            // A return trip can revisit the same sign shortly after turning around.
            guard (heading * other.heading).sum() > -0.5 else { return false }
            let gap = abs(stop.distance - other.stop.distance)
            if let junction, let second = other.junction { return junction == second && gap < 30 }
            return gap < 15
        }
    }

    private static func isStopSign(_ tag: String?) -> Bool {
        guard let tag else { return false }
        return tag.split(whereSeparator: { $0 == ";" || $0 == "," }).contains {
            let code = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return code == "stop" || code == "us:r1-1"
        }
    }

    private static func control(_ tags: [String: String], id: Int64, point: Point, distance: Double,
                                heading: Point, match: Match, network: Network) -> RouteStop.Kind? {
        let signal = tags["highway"] == "traffic_signals" || tags["crossing"] == "traffic_signals"
        let physicalSign = isStopSign(tags["traffic_sign"])
        let forward = isStopSign(tags["traffic_sign:forward"])
        let backward = isStopSign(tags["traffic_sign:backward"])
        guard signal || tags["highway"] == "stop" || physicalSign || forward || backward else { return nil }
        let way = network.ways[match.way]
        let approach = way.controls[id]
        if approach == nil {
            // Never borrow a control from a side street, parallel carriageway or overpass.
            // A separate roadside sign can be used only when one nearby road is unambiguous.
            guard network.minimumRank[id] == nil, signal || physicalSign,
                  distance <= 10, network.uniquelyNearest(point, way: match.way) else { return nil }
        }
        let key = signal ? "traffic_signals:direction" : "traffic_sign:direction"
        let direction = (tags[key] ?? tags["direction"])?.trimmingCharacters(in: .whitespaces).lowercased()
        if direction == "forward" || direction == "backward" {
            guard approach != nil, match.forward == (direction == "forward") else { return nil }
        } else if let direction, direction != "both" {
            // Standalone signs use the compass bearing they face, opposite the approaching car.
            let compass = ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
            let degrees = compass.firstIndex(of: direction).map { Double($0) * 45 }
            guard let bearing = degrees ?? Double(direction), (0...360).contains(bearing) else { return nil }
            let radians = bearing * .pi / 180
            let facing = Point(sin(radians), cos(radians))
            guard (heading * facing).sum() < -0.7 else { return nil }
        }
        if !signal, forward || backward {
            guard approach != nil, match.forward ? forward : backward else { return nil }
        } else if direction == nil, tags["stop"] != "all", tags["crossing"] != "traffic_signals" {
            if way.oneWay == nil, let incoming = approach?.forward, match.forward != incoming { return nil }
            if !signal, let lowest = network.minimumRank[id], (way.road.map(rank) ?? Int.max) > lowest {
                return nil
            }
        }
        return signal ? .trafficSignal : .stopSign
    }

    static func match(route: [RoutePoint], elements: OSMElements) -> OSMRouteProfile {
        let count = max(0, route.count - 1)
        var result = OSMRouteProfile(roadClasses: Array(repeating: nil, count: count),
                                     speedLimitMPH: Array(repeating: nil, count: count),
                                     stops: [], matchedFraction: 0, limitFraction: 0)
        guard count > 0, route.allSatisfy(\.isValid), !elements.ways.isEmpty else { return result }
        let project = projection(latitude: route.reduce(0.0) { $0 + $1.latitude } / Double(route.count),
                                 longitude: route[0].longitude)
        let xy = route.map(project)
        let lines = (0..<count).map { Line(xy[$0], xy[$0 + 1]) }
        let network = Network(elements, project: project)

        // Use playback's distance scale for cumulative offsets.
        let lengths = RouteTiming.segmentLengths(route)
        var offsets = [0.0]
        var path = Grid<Int>()
        var previous: Match?
        for i in lines.indices {
            let line = lines[i]
            offsets.append(offsets[i] + lengths[i])
            guard line.length > 0 else { continue }
            if !elements.nodes.isEmpty { path.insert(i, line: line, margin: controlRadius) }
            // Sparse segments can span several ways. Sample them evenly, and only attribute
            // a speed to the whole segment if at least half of it has a numeric limit.
            let samples = min(2048, max(1, Int(ceil(line.length / 20))))
            var votes = [RoadClass: Int]()
            var matched = 0, limited = 0
            var minimum = Double.infinity
            for j in 0..<samples {
                let point = line.start + line.delta * ((Double(j) + 0.5) / Double(samples))
                previous = network.bestMatch(point, heading: line.unit, previous: previous)
                guard let match = previous else { continue }
                matched += 1
                let way = network.ways[match.way]
                if let road = way.road { votes[road, default: 0] += 1 }
                if let limit = match.forward ? way.forwardLimit : way.backwardLimit {
                    minimum = min(minimum, limit)
                    limited += 1
                }
            }
            result.roadClasses[i] = RoadClass.allCases.first { votes[$0, default: 0] * 2 >= samples }
            if limited * 2 >= samples { result.speedLimitMPH[i] = minimum }
            result.matchedFraction += lengths[i] * Double(matched) / Double(samples)
            result.limitFraction += lengths[i] * Double(limited) / Double(samples)
        }
        let total = offsets[count]
        guard total > 0 else { return result }
        result.matchedFraction /= total
        result.limitFraction /= total

        var encounters: [Encounter] = []
        for node in elements.nodes.values.sorted(by: { $0.id < $1.id }) {
            guard let tags = node.tags, let lat = node.lat, let lon = node.lon else { continue }
            let point = project(RoutePoint(latitude: lat, longitude: lon))
            for i in path.candidates(point) {
                let line = lines[i]
                let hit = line.nearest(point)
                // Find each local closest approach. Assign a vertex to the incoming segment.
                guard hit.distance <= controlRadius, hit.along > 0.01 else { continue }
                if line.length - hit.along < 0.01 {
                    var next = i + 1
                    while next < count && lines[next].length == 0 { next += 1 }
                    if next < count, lines[next].nearest(point).distance < hit.distance - 0.01 { continue }
                }
                let position = offsets[i] + lengths[i] * (hit.along / line.length)
                let approach = line.start + line.unit * max(0, hit.along - 3)
                guard position > 15, total - position > 15,
                      let match = network.bestMatch(approach, heading: line.unit),
                      let kind = control(tags, id: node.id, point: point, distance: hit.distance,
                                         heading: line.unit, match: match, network: network) else { continue }
                let junction = network.ways[match.way].controls[node.id]?.junction
                encounters.append(Encounter(junction: junction, heading: line.unit,
                                            stop: RouteStop(distance: position, kind: kind)))
            }
        }
        var previousEncounter: Encounter?
        for hit in encounters.sorted(by: { $0.stop.distance < $1.stop.distance }) {
            if let last = previousEncounter, hit.duplicates(last) {
                if hit.stop.kind == .trafficSignal { result.stops[result.stops.count - 1].kind = .trafficSignal }
            } else {
                result.stops.append(hit.stop)
                previousEncounter = hit
            }
        }
        return result
    }

    static func merge(profile: OSMRouteProfile?, mapKitClasses: [RoadClass]?, segmentCount: Int) -> RouteSpeedHints {
        guard let profile, profile.roadClasses.count == segmentCount, profile.speedLimitMPH.count == segmentCount else {
            return RouteSpeedHints(roadClasses: mapKitClasses)
        }
        let classes = profile.roadClasses.indices.map { i -> RoadClass in
            if let road = profile.roadClasses[i] { return road }
            if let mapKitClasses, mapKitClasses.indices.contains(i) { return mapKitClasses[i] }
            return .residential
        }
        return RouteSpeedHints(roadClasses: classes,
                               speedLimitMPH: profile.speedLimitMPH.allSatisfy { $0 == nil } ? nil : profile.speedLimitMPH,
                               stops: profile.stops.isEmpty ? nil : profile.stops)
    }
}
