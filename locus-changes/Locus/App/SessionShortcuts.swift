import AppIntents
import Foundation

private enum ShortcutError: LocalizedError {
    case noRoute, unavailable, noSession, unconfirmed

    var errorDescription: String? {
        switch self {
        case .noRoute: return "There is no active route."
        case .unavailable: return "Check the connection in RimoSpoof before changing playback."
        case .noSession: return "There is no simulated session to clear."
        case .unconfirmed: return "Clear is unconfirmed. Open RimoSpoof and choose Retry clear."
        }
    }
}

extension SpoofSession {
    /// A repeated voice command must never toggle the session the other way.
    fileprivate func setPausedFromShortcut(_ paused: Bool) throws -> String {
        guard routePlaybackActive else { throw ShortcutError.noRoute }
        guard status == .active, !isBusy, !clearPending else { throw ShortcutError.unavailable }
        if routePaused != paused { toggleRoutePause() }
        guard routePaused == paused else { throw ShortcutError.unavailable }
        return activityState.label
    }

    fileprivate func clearFromShortcut(pairing: PairingStore) async throws {
        // Stop coalesces repeated requests and returns the in-flight clear task.
        guard let task = stop(pairing: pairing) else { throw ShortcutError.noSession }
        await task.value
        guard !clearPending, status == .idle, simulated == nil else { throw ShortcutError.unconfirmed }
    }
}

struct PauseRouteIntent: AppIntent {
    static var title: LocalizedStringResource { "Pause Route" }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = try LocusRuntime.session.setPausedFromShortcut(true)
        return .result(dialog: "\(summary)")
    }
}

struct ResumeRouteIntent: AppIntent {
    static var title: LocalizedStringResource { "Resume Route" }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = try LocusRuntime.session.setPausedFromShortcut(false)
        return .result(dialog: "\(summary)")
    }
}

struct StopSimulationIntent: AppIntent {
    static var title: LocalizedStringResource { "Stop Location Simulation" }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await LocusRuntime.session.clearFromShortcut(pairing: LocusRuntime.pairing)
        return .result(dialog: "The location engine confirmed the clear. Check for a fresh GPS reading.")
    }
}

struct SimulationStatusIntent: AppIntent {
    static var title: LocalizedStringResource { "Get Simulation Status" }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let state = LocusRuntime.session.activityState
        return .result(dialog: "\(state.label)")
    }
}

struct SessionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PauseRouteIntent(),
                    phrases: ["Pause the route in \(.applicationName)"],
                    shortTitle: "Pause Route", systemImageName: "pause.fill")
        AppShortcut(intent: ResumeRouteIntent(),
                    phrases: ["Resume the route in \(.applicationName)"],
                    shortTitle: "Resume Route", systemImageName: "play.fill")
        AppShortcut(intent: StopSimulationIntent(),
                    phrases: ["Stop simulation in \(.applicationName)"],
                    shortTitle: "Stop Simulation", systemImageName: "stop.fill")
        AppShortcut(intent: SimulationStatusIntent(),
                    phrases: ["Check simulation status in \(.applicationName)"],
                    shortTitle: "Simulation Status", systemImageName: "info.circle")
    }
}
