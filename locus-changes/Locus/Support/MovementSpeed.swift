import Foundation

enum MovementSpeed {
    static let metersPerSecondPerMPH = 0.44704
    static let mphRange: ClosedRange<Double> = 0.5...200
    static let segmentMPHRange: ClosedRange<Double> = 0.5...700

    static func normalizedSegmentMPH(_ value: Double) -> Double {
        guard value.isFinite else { return segmentMPHRange.lowerBound }
        return min(segmentMPHRange.upperBound, max(segmentMPHRange.lowerBound, value))
    }

    static let maximumStepSeconds = 0.5

    static let comfortableBraking = 2.5
    static let minimumRollingSpeed = 1.0

    static func brakingCap(distanceToStop: Double) -> Double {
        guard distanceToStop.isFinite else { return 0 }
        return sqrt(2 * comfortableBraking * max(0, distanceToStop))
    }

    static func normalizedMPH(_ value: Double) -> Double {
        guard value.isFinite else { return mphRange.lowerBound }
        return min(mphRange.upperBound, max(mphRange.lowerBound, value))
    }

    static func metersPerSecond(forMPH value: Double) -> Double {
        value * metersPerSecondPerMPH
    }

    static func mph(forMetersPerSecond value: Double) -> Double {
        value / metersPerSecondPerMPH
    }

    static func ramped(current: Double, target: Double, elapsed: Double) -> Double {
        guard current.isFinite, current >= 0, target.isFinite, target >= 0,
              elapsed.isFinite, elapsed >= 0 else { return target }
        return target > current ? min(target, current + 2.5 * elapsed)
                                : max(target, current - 3.5 * elapsed)
    }

    struct Step {
        let distanceMeters: Double
        let delaySeconds: Double
    }

    /// Short final segments keep the same planned speed as full segments.
    static func nextStep(remainingMeters: Double, metersPerSecond: Double) -> Step? {
        guard remainingMeters.isFinite, remainingMeters > 0,
              metersPerSecond.isFinite, metersPerSecond > 0 else { return nil }
        let distance = min(remainingMeters, metersPerSecond * maximumStepSeconds)
        return Step(distanceMeters: distance, delaySeconds: distance / metersPerSecond)
    }
}
