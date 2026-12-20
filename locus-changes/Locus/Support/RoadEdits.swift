import Foundation

/// Replay local corrections over the latest map data, including a lookup that
/// finishes while the editor is open. The planner owns one history per route.
struct RoadEdits: Equatable {
    private enum Change: Equatable {
        case limit(Double, Range<Int>)
        case place(RouteStop)
        case remove(RouteStop)
    }

    private var changes: [Change] = []
    var isEmpty: Bool { changes.isEmpty }
    var hasSpeedEdits: Bool {
        changes.contains {
            if case .limit = $0 { return true }
            return false
        }
    }

    mutating func setLimit(_ mph: Double, segments: Range<Int>) {
        guard MovementSpeed.mphRange.contains(mph), segments.lowerBound >= 0, !segments.isEmpty else { return }
        changes.append(.limit(mph, segments))
    }

    mutating func setControl(_ kind: RouteStop.Kind, at distance: Double) {
        guard kind != .recordedStop, distance.isFinite, distance > 0 else { return }
        changes.append(.place(RouteStop(distance: distance, kind: kind)))
    }

    mutating func removeControl(_ stop: RouteStop) {
        guard stop.kind != .recordedStop else { return }
        changes.append(.remove(stop))
    }

    mutating func undo() {
        _ = changes.popLast()
    }

    /// A second tap at the same intersection should change the sign, not queue
    /// two waits. Compare distance along the path so return trips stay separate.
    static func control(near distance: Double, in stops: [RouteStop]) -> RouteStop? {
        stops.lazy.filter { $0.kind != .recordedStop && abs($0.distance - distance) <= 8 }
            .min { abs($0.distance - distance) < abs($1.distance - distance) }
    }

    func applying(to hints: RouteSpeedHints, points: [RoutePoint]) -> RouteSpeedHints {
        guard !isEmpty, points.count > 1, points.allSatisfy(\.isValid) else { return hints }
        let total = RouteTiming.segmentLengths(points).reduce(0, +)
        guard total > 0 else { return hints }
        let count = points.count - 1
        var result = hints
        var limits = hints.speedLimitMPH
        var stops = hints.stops ?? []
        for change in changes {
            switch change {
            case let .limit(mph, segments):
                guard segments.upperBound <= count else { continue }
                if limits?.count != count { limits = Array(repeating: nil, count: count) }
                for i in segments { limits?[i] = mph }
            case let .place(stop):
                guard stop.distance < total else { continue }
                if let old = Self.control(near: stop.distance, in: stops),
                   let index = stops.firstIndex(of: old) {
                    stops[index] = stop
                } else {
                    stops.append(stop)
                }
            case let .remove(stop):
                stops.removeAll { $0 == stop }
            }
        }
        result.speedLimitMPH = limits
        if stops != hints.stops ?? [] {
            result.stops = stops.isEmpty ? nil : stops.sorted { $0.distance < $1.distance }
        }
        return result
    }
}

extension RouteGeometry {
    /// Project a tap onto the nearest segment, preserving the playback distance
    /// scale even on a sparse track where the tap falls between two fixes.
    func distance(nearestTo tap: RoutePoint) -> Double? {
        guard tap.isValid, points.count > 1 else { return nil }
        let scale = cos(tap.latitude * .pi / 180)
        var best = Double.infinity
        var distance: Double?
        for i in 1..<points.count where cumulative[i] > cumulative[i - 1] {
            let a = points[i - 1], b = points[i]
            let x = (tap.longitude - a.longitude).remainder(dividingBy: 360) * scale
            let y = tap.latitude - a.latitude
            let dx = (b.longitude - a.longitude).remainder(dividingBy: 360) * scale
            let dy = b.latitude - a.latitude
            let squared = dx * dx + dy * dy
            guard squared > 0 else { continue }
            let fraction = min(1, max(0, (x * dx + y * dy) / squared))
            let offset = hypot(x - fraction * dx, y - fraction * dy)
            if offset < best {
                best = offset
                distance = cumulative[i - 1] + fraction * (cumulative[i] - cumulative[i - 1])
            }
        }
        return distance
    }

    /// At a vertex, show the limit for the road ahead. At the destination,
    /// show the final approach. Skip repeated points in either case.
    func segment(at distance: Double) -> Int? {
        guard let total = cumulative.last, total > 0, distance.isFinite else { return nil }
        return upperIndex(min(total, max(0, distance).nextUp)) - 1
    }
}
