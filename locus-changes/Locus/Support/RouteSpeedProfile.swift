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

struct RouteSpeedHints: Equatable {
    var roadClasses: [RoadClass]?
    var recordedMPH: [Double]?
    static let none = RouteSpeedHints()

    func validated(segmentCount: Int) -> RouteSpeedHints {
        var result = self
        if roadClasses?.count != segmentCount { result.roadClasses = nil }
        if recordedMPH?.count != segmentCount ||
            recordedMPH?.allSatisfy({ $0.isFinite && MovementSpeed.mphRange.contains($0) }) != true {
            result.recordedMPH = nil
        }
        return result
    }

    /// The source playback actually uses: a missing recording falls back to road types, then target.
    func availableSource(_ source: RouteSpeedSource) -> RouteSpeedSource {
        if source == .recorded, recordedMPH != nil { return .recorded }
        if source != .target, roadClasses != nil { return .roadType }
        return .target
    }
}

enum SegmentSpeeds {
    static func mph(segment: Int, source: RouteSpeedSource, hints: RouteSpeedHints,
                    roadMPH: (RoadClass) -> Double, targetMPH: Double) -> Double {
        let source = hints.availableSource(source)
        if source == .recorded, let values = hints.recordedMPH, values.indices.contains(segment) {
            return MovementSpeed.normalizedMPH(values[segment])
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
