import Foundation

struct RouteGeometry {
    let points: [RoutePoint]
    let cumulative: [Double]

    init(_ points: [RoutePoint]) {
        self.points = points
        var sums = [0.0]
        for length in RouteTiming.segmentLengths(points) { sums.append(sums.last! + length) }
        cumulative = sums
    }

    func upperIndex(_ distance: Double) -> Int {
        var lo = 1
        var hi = points.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if cumulative[mid] < distance { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func point(atDistance distance: Double, points: [RoutePoint]) -> RoutePoint? {
        RouteGeometry(points).point(atDistance: distance)
    }

    func point(atDistance distance: Double) -> RoutePoint? {
        guard points.count > 1, distance > 0 else { return points.first }
        guard distance < cumulative.last! else { return points.last }
        let i = upperIndex(distance)
        let t = (distance - cumulative[i - 1]) / (cumulative[i] - cumulative[i - 1])
        let a = points[i - 1], b = points[i]
        var delta = b.longitude - a.longitude
        if abs(delta) > 180 { delta += delta > 0 ? -360 : 360 }
        var lon = a.longitude + t * delta
        if abs(lon) > 180 { lon += lon > 0 ? -360 : 360 }
        return RoutePoint(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: lon)
    }
}

enum RouteThinning {
    static func thin(points: [RoutePoint], hints: RouteSpeedHints, maxPoints: Int, extraAnchors: [Int] = [])
        -> (points: [RoutePoint], hints: RouteSpeedHints, indices: [Int]) {
        guard points.count > max(2, maxPoints) else { return (points, hints, Array(points.indices)) }
        let old = RouteGeometry(points)
        let d = old.cumulative
        let source = hints.validated(segmentCount: points.count - 1)
        var required: Set<Int> = [0, points.count - 1]
        required.formUnion(extraAnchors.filter { points.indices.contains($0) })
        for stop in source.stops ?? [] {
            let i = old.upperIndex(stop.distance)
            required.insert(d[i] - stop.distance < stop.distance - d[i - 1] ? i : i - 1)
        }
        // A straight line can contain a speed change or a hill. Geometry
        // alone cannot represent either. Keep the time series aligned, even
        // when these anchors (like stop anchors) exceed the soft point budget.
        if let speeds = source.recordedMPH {
            for i in 1..<speeds.count where abs(speeds[i] - speeds[i - 1]) > 1e-6 {
                required.insert(i)
            }
        }
        // Keep the exact boundaries of mapped and manually edited speed zones.
        // Taking the minimum across a long straight road would extend a short
        // slow zone into every adjacent block when saving a schedule.
        for i in 1..<(points.count - 1) {
            if source.speedLimitMPH?[i] != source.speedLimitMPH?[i - 1] ||
                source.roadClasses?[i] != source.roadClasses?[i - 1] {
                required.insert(i)
            }
        }
        if let heights = source.altitudes {
            for i in 1..<(heights.count - 1) {
                let before = heights[i] - heights[i - 1]
                let after = heights[i + 1] - heights[i]
                // Retain both edges of plateaus as well as local extrema.
                if before != after && before * after <= 0 { required.insert(i) }
            }
        }
        let anchors = required.sorted()
        var tolerance = 1.0
        var indices: [Int]
        repeat {
            indices = OSMRouteMatcher.simplifiedIndices(points, toleranceMeters: tolerance, anchors: anchors)
            tolerance *= 2
        } while indices.count > max(maxPoints, anchors.count)
        let result = indices.map { points[$0] }
        let new = RouteGeometry(result).cumulative
        var mapped = RouteSpeedHints()
        let spans = Array(zip(indices, indices.dropFirst()))
        mapped.roadClasses = source.roadClasses.map { classes in
            spans.map { lo, hi in
                var longest = lo
                for i in (lo + 1)..<hi {
                    if d[i + 1] - d[i] > d[longest + 1] - d[longest] { longest = i }
                }
                return classes[longest]
            }
        }
        mapped.speedLimitMPH = source.speedLimitMPH.map { limits in
            spans.map { lo, hi in limits[lo..<hi].compactMap { $0 }.min() }
        }
        mapped.recordedMPH = source.recordedMPH.map { speeds in
            spans.enumerated().map { j, span in
                if span.1 == span.0 + 1 { return speeds[span.0] }
                var time = 0.0
                for i in span.0..<span.1 { time += (d[i + 1] - d[i]) / speeds[i] }
                // Use the new chord length so cutting a corner does not shorten playback.
                return time > 0 ? MovementSpeed.normalizedSegmentMPH((new[j + 1] - new[j]) / time) : speeds[span.0]
            }
        }
        mapped.altitudes = source.altitudes.map { heights in indices.map { heights[$0] } }
        var j = 0
        mapped.stops = source.stops?.map { stop in
            while j + 2 < indices.count && d[indices[j + 1]] < stop.distance { j += 1 }
            let start = d[indices[j]], length = d[indices[j + 1]] - start
            let fraction = length > 0 ? min(1, max(0, (stop.distance - start) / length)) : 0
            var copy = stop
            copy.distance = new[j] + fraction * (new[j + 1] - new[j])
            return copy
        }
        return (result, mapped, indices)
    }
}
