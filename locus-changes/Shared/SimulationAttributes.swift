import ActivityKit
import Foundation

/// No pins, route names, pairing details, or engine error messages leave the app.
struct SimulationAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case idle = "No active session"
        case starting = "Starting"
        case running = "Route playing"
        case paused = "Route paused"
        case interrupted = "Connection lost"
        case readyToResume = "Ready to resume"
        case reconnecting = "Reconnecting"
        case holding = "Holding location"
        case joystick = "Joystick active"
        case clearing = "Clearing location"
        case clearFailed = "Retry clear"

        var caution: Bool {
            self == .interrupted || self == .clearFailed || self == .reconnecting
        }

        var symbol: String {
            switch self {
            case .clearFailed, .interrupted: return "exclamationmark.triangle.fill"
            case .paused, .readyToResume: return "pause.circle.fill"
            case .reconnecting, .starting, .clearing: return "arrow.triangle.2.circlepath"
            case .running: return "point.topleft.down.to.point.bottomright.curvepath"
            case .joystick: return "gamecontroller.fill"
            case .holding, .idle: return "location.circle.fill"
            }
        }
    }

    struct ContentState: Codable, Hashable {
        let phase: Phase
        let routeFraction: Double?
        let updatedAt: Date

        var label: String {
            guard let routeFraction else { return phase.rawValue }
            return "\(phase.rawValue), \(Int(routeFraction * 100))% of distance"
        }
    }
}
