import ActivityKit
import Combine
import Foundation
import UIKit

extension SpoofSession {
    /// Both Siri and the Lock Screen prioritize connection and cleanup state
    /// over a route that may still be marked as playing.
    var activityPhase: SimulationAttributes.Phase {
        switch status {
        case .clearing: return .clearing
        case .clearFailed: return .clearFailed
        case .reconnecting: return .reconnecting
        case .dropped: return .interrupted
        case .connecting: return .starting
        case .idle: return .idle
        case .active:
            if routePlaybackActive {
                if routeInterrupted { return .readyToResume }
                return routePaused ? .paused : .running
            }
            return joystickActive ? .joystick : .holding
        }
    }

    var activityState: SimulationAttributes.ContentState {
        let fraction = routeCompletionFraction
        return .init(phase: activityPhase,
                     routeFraction: routePlaybackActive && fraction.isFinite ? min(1, max(0, fraction)) : nil,
                     updatedAt: Date())
    }
}

@MainActor
final class SessionActivityController: ObservableObject {
    static let shared = SessionActivityController()
    static let widgetAvailable = Bundle.main.builtInPlugInsURL.map {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("RouteActivity.appex").path)
    } ?? false

    @Published private(set) var errorMessage: String?

    private typealias Live = Activity<SimulationAttributes>
    private var current: Live?
    private var observers: Set<AnyCancellable> = []
    private var enabled = false
    private var lastPhase: SimulationAttributes.Phase?
    private var lastRefresh = 0.0
    private var pending = false
    private var refreshing = false

    private init() {}

    func configure(enabled: Bool) {
        observers.removeAll()
        self.enabled = enabled && Self.widgetAvailable
        if self.enabled {
            // Read after @Published has committed the new state. Keep observing
            // while the app runs in the background with the screen locked.
            LocusRuntime.session.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &observers)
            Timer.publish(every: 20, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &observers)
        }
        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        let phase = LocusRuntime.session.activityPhase
        let now = ProcessInfo.processInfo.systemUptime
        // Report state changes promptly, coalesce progress and heartbeat updates.
        guard force || phase != lastPhase || (enabled && phase != .idle && now - lastRefresh >= 15) else {
            return
        }
        lastPhase = phase
        lastRefresh = now
        pending = true
        guard !refreshing else { return }
        refreshing = true
        Task { @MainActor in
            // ActivityKit suspends on update/end. Always consume the most
            // recent state before yielding ownership to another refresh.
            while pending {
                pending = false
                await applyLatest()
            }
            refreshing = false
        }
    }

    private func applyLatest() async {
        let state = LocusRuntime.session.activityState
        guard enabled, state.phase != .idle else {
            // Close any orphan left by an earlier process too.
            for live in Live.activities { await live.end(nil, dismissalPolicy: .immediate) }
            current = nil
            errorMessage = nil
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            errorMessage = "Live Activities are disabled in iOS Settings."
            return
        }
        let content = ActivityContent(state: state, staleDate: state.updatedAt.addingTimeInterval(60))
        if current == nil {
            current = Live.activities.first { $0.activityState == .active || $0.activityState == .stale }
        }
        if let current {
            // Respect manual dismissal until the session ends.
            guard current.activityState == .active || current.activityState == .stale else { return }
            await current.update(content)
            errorMessage = nil
            return
        }
        // A new local activity needs the foreground. Retry when the app opens.
        guard UIApplication.shared.applicationState == .active else { return }
        do {
            current = try Live.request(attributes: SimulationAttributes(), content: content, pushType: nil)
            errorMessage = nil
        } catch {
            errorMessage = "Live Activity unavailable. \(error.localizedDescription)"
        }
    }
}
