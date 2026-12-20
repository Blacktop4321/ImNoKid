// Test-only substitutes for the platform types and device transports used by SpoofSession.
import Foundation

enum UserDefaults {
    static let domain = "rimo.session.tests.\(UUID().uuidString)"
    static let standard = Foundation.UserDefaults(suiteName: domain)!
}

protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
typealias CLLocationSpeed = Double
struct CLLocationCoordinate2D: Equatable {
    var latitude: Double
    var longitude: Double
}
struct CGVector {
    static let zero = CGVector(dx: 0, dy: 0)
    var dx: Double
    var dy: Double
}
enum MKDirectionsTransportType { case walking, cycling, automobile }
enum UIBackgroundTaskIdentifier { case invalid, active }
struct UIApplication {
    static let shared = UIApplication()
    enum State { case active }
    let applicationState = State.active
    func beginBackgroundTask(expirationHandler: @escaping () -> Void) -> UIBackgroundTaskIdentifier { .active }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {}
}
struct BackgroundKeepAlive {
    var lastKnownCoordinate: CLLocationCoordinate2D? { nil }
    func start() {}
}
final class RouteRecorder {
    var lastError: String?
    var isRecording = false
    func start() { isRecording = true }
}
@MainActor final class PairingStore {
    var hasPairingFile = true
    let pairingPath = "test"
}
enum TunnelConfig { static let targetIP = "127.0.0.1" }

final class UNMutableNotificationContent {
    enum Sound { case `default` }
    var title = ""
    var body = ""
    var sound: Sound?
}
struct UNCalendarNotificationTrigger {
    let dateMatching: DateComponents
    let repeats: Bool
}
struct UNNotificationRequest {
    let identifier: String
    let content: UNMutableNotificationContent
    let trigger: UNCalendarNotificationTrigger?
}
struct UNUserNotificationCenter {
    enum Permission { case alert, sound }
    static func current() -> Self { Self() }
    func removePendingNotificationRequests(withIdentifiers: [String]) {}
    func removeDeliveredNotifications(withIdentifiers: [String]) {}
    func requestAuthorization(options: [Permission], completion: (Bool, Error?) -> Void) {}
    func requestAuthorization(options: [Permission]) async throws -> Bool { false }
    func add(_ request: UNNotificationRequest) {}
    func add(_ request: UNNotificationRequest) async throws {}
}

// Synchronous, just like both engines. A gate lets Stop race a pending device write
// without relying on thread scheduling or a real offline device.
enum Transport {
    enum Failure: Error { case disconnected }
    enum Command: Equatable {
        case check
        case set(CLLocationCoordinate2D, speed: Double, altitude: Double?)
        case clear
    }

    struct State {
        var calls: [Command] = []
        var supportsAltitude = true
        var failures: Set<Int> = []
        var gate: DispatchSemaphore?
    }
    private static let lock = NSLock()
    private static var state = State()
    static var calls: [Command] { lock.withLock { state.calls } }

    static var supportsAltitude: Bool { lock.withLock { state.supportsAltitude } }

    static func configure(failures: Set<Int> = [], gate: DispatchSemaphore? = nil, supportsAltitude: Bool = true) {
        lock.withLock { state = State(supportsAltitude: supportsAltitude, failures: failures, gate: gate) }
    }

    static func perform(_ command: Command) -> Result<Void, Failure> {
        let (shouldFail, gate) = lock.withLock {
            state.calls.append(command)
            defer { state.gate = nil }
            return (state.failures.contains(state.calls.count), state.gate)
        }
        if let gate { precondition(gate.wait(timeout: .now() + 5) == .success, "Blocked send timed out") }
        return shouldFail ? .failure(.disconnected) : .success(())
    }
}

enum NativeSpeedEngine {
    static var supportsAltitude: Bool { Transport.supportsAltitude }
    static var maxSpeed: Double { supportsAltitude ? 350 : 100 }
    static func check() -> Result<Void, Transport.Failure> { Transport.perform(.check) }
    static let isSessionActive = true
    static func set(latitude: Double, longitude: Double, speed: Double, course: Double,
                    altitude: Double?, horizontalAccuracy: Double?) -> Result<Void, Transport.Failure> {
        Transport.perform(.set(.init(latitude: latitude, longitude: longitude), speed: speed, altitude: altitude))
    }
    static func clear() -> Result<Void, Transport.Failure> { Transport.perform(.clear) }
}
enum LocationEngineError: Error { case notActive }
enum LocationEngine {
    static let isSessionActive = true
    static func set(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String)
        -> Result<Void, Transport.Failure> {
        Transport.perform(.set(.init(latitude: latitude, longitude: longitude), speed: 0, altitude: nil))
    }
    static func clear(pairingPath: String, deviceIP: String) -> Result<Void, Transport.Failure> {
        Transport.perform(.clear)
    }
}
