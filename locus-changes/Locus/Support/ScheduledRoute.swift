import Foundation

struct ScheduledRoute: Codable, Identifiable {
    enum Status: String, Codable { case waiting, ready }
    enum Decision: Equatable { case wait, start, needsOpen, busy }

    var id = UUID()
    var name: String
    var points: [RoutePoint]
    var startsAt: Date
    var speedMPH: Double
    var variationEnabled: Bool
    var travelMode: String
    var injectionMode: String
    var status: Status = .waiting
    var note: String?
    var roadClasses: [RoadClass]? = nil
    var recordedMPH: [Double]? = nil
    var speedSource: String? = nil
    var roadSpeedMPH: [String: Double]? = nil
    var speedLimitMPH: [Double?]? = nil
    var stops: [RouteStop]? = nil
    var altitudes: [Double]? = nil

    var hints: RouteSpeedHints {
        RouteSpeedHints(roadClasses: roadClasses, recordedMPH: recordedMPH,
                        speedLimitMPH: speedLimitMPH, stops: stops, altitudes: altitudes)
    }

    var isFlight: Bool { travelMode == "fly" && recordedMPH != nil && altitudes != nil }

    var source: RouteSpeedSource {
        // Older schedules may have saved a manual speed source with a flight.
        if isFlight { return .recorded }
        return hints.availableSource(RouteSpeedSource(rawValue: speedSource ?? "") ?? .target)
    }

    var distance: Double { RouteTiming.segmentLengths(points).reduce(0, +) }
    var duration: TimeInterval {
        let selected = source
        let waits = SegmentSpeeds.expectedStopSeconds(stops: stops, after: -1)
        return waits + SegmentSpeeds.seconds(lengths: RouteTiming.segmentLengths(points), fromSegment: 0,
                                     distanceInSegment: 0) { index in
            SegmentSpeeds.mph(segment: index, source: selected, hints: hints,
                              roadMPH: { roadSpeedMPH?[$0.rawValue] ?? speedMPH }, targetMPH: speedMPH)
        }
    }

    var isValid: Bool {
        points.count >= 2 && points.allSatisfy(\.isValid)
            && startsAt.timeIntervalSinceReferenceDate.isFinite
            && speedMPH.isFinite && MovementSpeed.mphRange.contains(speedMPH)
            && ["walk", "run", "cycle", "drive", "fly"].contains(travelMode)
            && ["coordinates", "nativeSpeed"].contains(injectionMode)
            && hints.validated(segmentCount: points.count - 1) == hints
            && (speedSource == nil || RouteSpeedSource(rawValue: speedSource ?? "") != nil)
            && (roadSpeedMPH?.values.allSatisfy { $0.isFinite && MovementSpeed.mphRange.contains($0) } ?? true)
            && distance > 0
    }

    var notificationID: String { "rimo.route.\(id.uuidString)" }

    func decision(at now: Date, canStartAutomatically: Bool, isBusy: Bool) -> Decision {
        guard status == .waiting, startsAt <= now else { return .wait }
        guard canStartAutomatically else { return .needsOpen }
        return isBusy ? .busy : .start
    }
}
