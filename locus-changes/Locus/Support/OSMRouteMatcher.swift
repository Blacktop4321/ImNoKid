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

    private enum Keys: String, CodingKey { case elements }
    private(set) var ways: [Int64: Element] = [:]
    private(set) var nodes: [Int64: Element] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        for entry in try container.decode([Entry].self, forKey: .elements) {
            guard let element = entry.value else { continue }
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
        var number = String(tag.prefix { $0 != ";" }).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mph = number.hasSuffix("mph")
        if mph || number.hasSuffix("km/h") { number.removeLast(mph ? 3 : 4) }
        number = number.trimmingCharacters(in: .whitespaces)
        guard number.allSatisfy({ "0123456789.".contains($0) }), let value = Double(number) else { return nil }
        let result = mph ? value : value / 1.609344
        return result.isFinite && MovementSpeed.mphRange.contains(result) ? result : nil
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

    private static func projection(latitude: Double) -> (RoutePoint) -> Point {
        let scale = cos(latitude * .pi / 180) * 111_320
        return { Point($0.longitude * scale, $0.latitude * 110_540) }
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

        var midpoint: Point { start + delta * 0.5 }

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
        let xy = points.map(projection(latitude: points[0].latitude))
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

        /// Covers a corridor along the line, not its bounding box: a sparse 20 km diagonal
        /// highway edge would otherwise touch ~250 000 cells.
        mutating func insert(_ value: Value, line: Line, margin: Double) {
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

        func candidates(_ point: Point) -> [Value] { cells[Cell(point)] ?? [] }
    }

    private struct Way {
        let road: RoadClass
        let ids: Set<Int64>
        let forwardLimit: Double?
        let backwardLimit: Double?
    }

    private struct Edge {
        let way: Int
        let index: Int
        let line: Line
    }

    private struct Match {
        let edge: Edge
        let forward: Bool
    }

    private static func bestMatch(_ line: Line, grid: Grid<Edge>) -> Match? {
        var best: Match?
        var score = Double.infinity
        for edge in grid.candidates(line.midpoint) {
            let distance = edge.line.nearest(line.midpoint).distance
            guard distance <= 15 else { continue }
            let dot = (edge.line.unit * line.unit).sum()
            let angle = acos(min(1, abs(dot))) * 180 / .pi
            let candidate = distance + 0.3 * angle
            if angle <= 35, candidate < score {
                best = Match(edge: edge, forward: dot > 0)
                score = candidate
            }
        }
        return best
    }

    static func match(route: [RoutePoint], elements: OSMElements) -> OSMRouteProfile {
        let count = max(0, route.count - 1)
        var result = OSMRouteProfile(roadClasses: Array(repeating: nil, count: count),
                                     speedLimitMPH: Array(repeating: nil, count: count),
                                     stops: [], matchedFraction: 0, limitFraction: 0)
        guard count > 0, route.allSatisfy(\.isValid) else { return result }
        // shortcut: local projection ignores the date line.
        let project = projection(latitude: route.reduce(0.0) { $0 + $1.latitude } / Double(route.count))
        let xy = route.map(project)
        let lines = (0..<count).map { Line(xy[$0], xy[$0 + 1]) }
        var ways: [Way] = []
        var minimumRank: [Int64: Int] = [:]
        var roads = Grid<Edge>()
        for element in elements.ways.values.sorted(by: { $0.id < $1.id }) {
            guard let tags = element.tags, let road = roadClass(highway: tags["highway"] ?? ""),
                  let ids = element.nodes, let geometry = element.geometry else { continue }
            let index = ways.count
            let limit = maxspeedMPH(tags["maxspeed"])
            ways.append(Way(road: road, ids: Set(ids),
                            forwardLimit: maxspeedMPH(tags["maxspeed:forward"]) ?? limit,
                            backwardLimit: maxspeedMPH(tags["maxspeed:backward"]) ?? limit))
            for id in ids { minimumRank[id] = min(minimumRank[id] ?? 3, rank(road)) }
            let points = geometry.map { project($0.point) }
            for i in 1..<points.count {
                let line = Line(points[i - 1], points[i])
                guard line.length > 0 else { continue }
                roads.insert(Edge(way: index, index: i - 1, line: line), line: line, margin: 15)
            }
        }

        // Use playback's distance scale for cumulative offsets.
        let lengths = RouteTiming.segmentLengths(route)
        var offsets = [0.0]
        var path = Grid<Int>()
        var matches = [Match?](repeating: nil, count: count)
        for i in lines.indices {
            let line = lines[i]
            offsets.append(offsets[i] + lengths[i])
            if line.length > 0 { path.insert(i, line: line, margin: 12) }
            if line.length >= 0.5 {
                matches[i] = bestMatch(line, grid: roads)
            } else if i > 0 {
                matches[i] = matches[i - 1]
            }
            guard let match = matches[i] else { continue }
            let way = ways[match.edge.way]
            result.roadClasses[i] = way.road
            result.speedLimitMPH[i] = match.forward ? way.forwardLimit : way.backwardLimit
            result.matchedFraction += lengths[i]
            if result.speedLimitMPH[i] != nil { result.limitFraction += lengths[i] }
        }
        let total = offsets[count]
        guard total > 0 else { return result }
        result.matchedFraction /= total
        result.limitFraction /= total

        var stops: [RouteStop] = []
        for node in elements.nodes.values {
            guard let tags = node.tags, let lat = node.lat, let lon = node.lon,
                  let highway = tags["highway"], highway == "traffic_signals" || highway == "stop" else { continue }
            let point = project(RoutePoint(latitude: lat, longitude: lon))
            var nearest: Int?
            var distance = Double.infinity
            var position = 0.0
            for i in path.candidates(point) {
                let hit = lines[i].nearest(point)
                if hit.distance <= 12, hit.distance < distance {
                    nearest = i
                    distance = hit.distance
                    position = offsets[i] + lengths[i] * (hit.along / lines[i].length)
                }
            }
            guard let i = nearest, let match = matches[i], position > 15, total - position > 15 else { continue }
            let way = ways[match.edge.way]
            let signal = highway == "traffic_signals"
            let direction = tags[signal ? "traffic_signals:direction" : "direction"]
            if direction == "forward" || direction == "backward" {
                guard way.ids.contains(node.id), match.forward == (direction == "forward") else { continue }
            } else if !signal, tags["stop"] != "all" {
                guard way.ids.contains(node.id), rank(way.road) <= (minimumRank[node.id] ?? 3) else { continue }
            }
            stops.append(RouteStop(distance: position, kind: signal ? .trafficSignal : .stopSign))
        }
        for stop in stops.sorted(by: { $0.distance < $1.distance }) {
            if let last = result.stops.last, stop.distance - last.distance < 30 {
                if stop.kind == .trafficSignal { result.stops[result.stops.count - 1].kind = .trafficSignal }
            } else {
                result.stops.append(stop)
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
