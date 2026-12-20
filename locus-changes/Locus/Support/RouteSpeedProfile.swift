import Foundation

enum RoadClass: String, Codable, CaseIterable, Identifiable {
    case residential, mainRoad, highway

    var id: String { rawValue }

    var title: String {
        switch self {
        case .residential: return "Residential"
        case .mainRoad: return "Main road"
        case .highway: return "Highway"
        }
    }

    var defaultMPH: Double {
        switch self {
        case .residential: return 25
        case .mainRoad: return 45
        case .highway: return 65
        }
    }
}

enum RoadClassifier {
    static func roadClass(instructions: String, distanceMeters: Double) -> RoadClass {
        let highway = #"\b(interstate|freeway|expressway|motorway|turnpike|thruway|tollway|highway|hwy|parkway|pkwy|(I|US)[- ]?\d+)\b"#
        let main = #"\b(exit|ramp|boulevard|blvd|avenue|ave|route|state road|(SR|CR)[- ]?\d+)\b"#
        if instructions.range(of: highway, options: [.regularExpression, .caseInsensitive]) != nil {
            return .highway
        }
        if distanceMeters >= 2000 || instructions.range(of: main, options: [.regularExpression, .caseInsensitive]) != nil {
            return .mainRoad
        }
        return .residential
    }
}

enum RouteSpeedSource: String, Codable, CaseIterable, Identifiable {
    case target, roadType, recorded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .target: return "Target"
        case .roadType: return "Road type"
        case .recorded: return "Recorded"
        }
    }
}

struct RouteStop: Codable, Equatable {
    enum Kind: String, Codable { case trafficSignal, stopSign, recordedStop }
    var distance: Double
    var kind: Kind
    var fixedWait: Double? = nil

    var isValid: Bool {
        guard distance.isFinite, distance >= 0 else { return false }
        guard let fixedWait else { return kind != .recordedStop }
        return fixedWait.isFinite && (0...300).contains(fixedWait)
    }

    func waitSeconds(roll: Double, fraction: Double) -> Double {
        Self.waitSeconds(kind: kind, roll: roll, fraction: fraction, fixedWait: fixedWait)
    }

    static func waitSeconds(kind: Kind, roll: Double, fraction: Double, fixedWait: Double? = nil) -> Double {
        let f = min(1, max(0, fraction))
        switch kind {
        case .recordedStop: return fixedWait ?? 0
        case .stopSign: return 1.5 + 2.5 * f
        case .trafficSignal: return fixedWait ?? (min(1, max(0, roll)) < 0.4 ? 0 : 5 + 35 * f)
        }
    }

    var expectedWait: Double {
        switch kind {
        case .recordedStop: return fixedWait ?? 0
        case .stopSign: return 2.75
        case .trafficSignal: return fixedWait ?? 13.5
        }
    }
}

struct RouteSpeedHints: Equatable {
    var roadClasses: [RoadClass]?
    var recordedMPH: [Double]?
    var speedLimitMPH: [Double?]? = nil
    var stops: [RouteStop]? = nil
    var altitudes: [Double]? = nil
    static let none = RouteSpeedHints()

    func stoppingAtEveryLight() -> RouteSpeedHints {
        var copy = self
        copy.stops = stops?.map { stop in
            guard stop.kind == .trafficSignal else { return stop }
            return RouteStop(distance: stop.distance, kind: .trafficSignal, fixedWait: 15)
        }
        return copy
    }

    func validated(segmentCount: Int) -> RouteSpeedHints {
        var result = self
        if roadClasses?.count != segmentCount { result.roadClasses = nil }
        if recordedMPH?.count != segmentCount ||
            recordedMPH?.allSatisfy({ $0.isFinite && MovementSpeed.segmentMPHRange.contains($0) }) != true {
            result.recordedMPH = nil
        }
        if let altitudes, altitudes.count != segmentCount + 1 ||
            !altitudes.allSatisfy({ $0.isFinite && (-500...20000).contains($0) }) {
            result.altitudes = nil
        }
        if let limits = speedLimitMPH,
           limits.count != segmentCount || limits.contains(where: { value in
               guard let value else { return false }
               return !value.isFinite || !MovementSpeed.mphRange.contains(value)
           }) {
            result.speedLimitMPH = nil
        }
        if let stops {
            result.stops = stops.allSatisfy { $0.isValid }
                ? stops.sorted { $0.distance < $1.distance } : nil
        }
        return result
    }

    /// The source playback actually uses: a missing recording falls back to road types, then target.
    func availableSource(_ source: RouteSpeedSource) -> RouteSpeedSource {
        if source == .recorded, recordedMPH != nil { return .recorded }
        if source != .target, roadClasses != nil || speedLimitMPH != nil { return .roadType }
        return .target
    }
}

enum SegmentSpeeds {
    static func expectedStopSeconds(stops: [RouteStop]?, after traveled: Double) -> TimeInterval {
        (stops ?? []).reduce(0.0) { $0 + ($1.distance > traveled ? $1.expectedWait : 0) }
    }

    static func mph(segment: Int, source: RouteSpeedSource, hints: RouteSpeedHints,
                    roadMPH: (RoadClass) -> Double, targetMPH: Double) -> Double {
        let source = hints.availableSource(source)
        if source == .recorded, let values = hints.recordedMPH, values.indices.contains(segment) {
            return MovementSpeed.normalizedSegmentMPH(values[segment])
        }
        if source == .roadType, let limits = hints.speedLimitMPH,
           limits.indices.contains(segment), let limit = limits[segment] {
            return MovementSpeed.normalizedMPH(limit)
        }
        if source == .roadType, let classes = hints.roadClasses, classes.indices.contains(segment) {
            return MovementSpeed.normalizedMPH(roadMPH(classes[segment]))
        }
        return MovementSpeed.normalizedMPH(targetMPH)
    }

    static func seconds(lengths: [Double], fromSegment: Int, distanceInSegment: Double,
                        speedMPH: (Int) -> Double) -> TimeInterval {
        guard lengths.indices.contains(fromSegment) else { return 0 }
        var total = 0.0
        for index in fromSegment..<lengths.count {
            let length = lengths[index]
            guard length.isFinite, length > 0 else { continue }
            let traveled = index == fromSegment ? max(0, distanceInSegment) : 0
            total += RouteTiming.seconds(distance: length - traveled, speedMPH: speedMPH(index))
        }
        return total
    }
}
