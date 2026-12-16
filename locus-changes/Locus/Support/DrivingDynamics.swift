import Foundation

enum CurveSpeed {
    static func caps(points: [RoutePoint], lateralAcceleration: Double = 2.5) -> [Double] {
        guard points.count > 1 else { return [] }
        var distances = [0.0]
        for length in RouteTiming.segmentLengths(points) {
            distances.append(distances.last! + length)
        }
        var caps = Array(repeating: Double.infinity, count: points.count - 1)
        var left = 0
        var right = 1
        func bearing(_ a: Int, _ b: Int) -> Double {
            NativeLocationPayload.bearing(fromLatitude: points[a].latitude, fromLongitude: points[a].longitude,
                                          toLatitude: points[b].latitude, toLongitude: points[b].longitude)
        }
        for i in 1..<caps.count {
            while left + 1 < i && distances[i] - distances[left + 1] >= 15 { left += 1 }
            right = max(right, i + 1)
            while right < caps.count && distances[right] - distances[i] < 15 { right += 1 }
            let incoming = bearing(left, i)
            let outgoing = bearing(i, right)
            guard incoming >= 0, outgoing >= 0 else { continue }
            let difference = abs(incoming - outgoing)
            let turn = min(difference, 360 - difference) * .pi / 180
            guard turn >= 0.02 else { continue }
            // Each chord measures heading at its midpoint. Use the arc between those midpoints.
            let arc = (distances[right] - distances[left]) / 2
            let limit = max(3, sqrt(lateralAcceleration * arc / turn))
            caps[i - 1] = min(caps[i - 1], limit)
            caps[i] = limit
        }
        return caps
    }
}

enum LookAhead {
    static func cap(lengths: [Double], segment: Int, distanceInSegment: Double,
                    horizon: Double = 400, braking: Double = MovementSpeed.comfortableBraking,
                    targetAt: (Int) -> Double) -> Double {
        guard lengths.indices.contains(segment) else { return 0 }
        var limit = targetAt(segment)
        var distance = max(0, lengths[segment] - distanceInSegment)
        for j in (segment + 1)..<lengths.count {
            guard distance <= horizon else { break }
            let target = targetAt(j)
            limit = min(limit, sqrt(target * target + 2 * braking * distance))
            distance += lengths[j]
        }
        return limit
    }
}

struct SpeedDrift {
    var factor = 1.0

    mutating func step(elapsed: Double, random: Double) -> Double {
        let decay = exp(-max(0, elapsed) / 15)
        let change = (2 * random - 1) * 0.08 * sqrt(1 - decay * decay)
        factor = min(1.1, max(0.9, 1 + (factor - 1) * decay + change))
        return factor
    }
}

struct GPSJitter {
    private(set) var east = 0.0
    private(set) var north = 0.0
    private(set) var horizontalAccuracy = 4.0

    mutating func step(_ u: Double, _ v: Double) {
        let radius = 0.9 * sqrt(-2 * log(max(Double.leastNormalMagnitude, u)))
        let angle = 2 * Double.pi * v
        east = min(8, max(-8, 0.92 * east + radius * cos(angle)))
        north = min(8, max(-8, 0.92 * north + radius * sin(angle)))
        horizontalAccuracy = min(15, max(3, 4 + hypot(east, north) * 1.5))
    }
}
