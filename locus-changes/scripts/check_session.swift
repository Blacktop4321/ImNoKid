import Foundation

@main @MainActor
struct SessionTests {
    static let start = CLLocationCoordinate2D(latitude: 40, longitude: -73)
    static let end = CLLocationCoordinate2D(latitude: 40.001, longitude: -73)
    static let pairing = PairingStore()

    static func waitFor(_ description: String, _ condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while !condition() {
            precondition(ProcessInfo.processInfo.systemUptime < deadline, "Timed out waiting for \(description)")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    static func main() async throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: UserDefaults.domain) }
        for mode in InjectionMode.allCases {
            try await failedClear(mode)
            try await clearDuringSet(mode)
        }
        try await interruptedRoute()
        try await interruptedHold()
        try await failedEndpoint()
        print("Session checks passed (simulated engine failures, relaunch, queued Stop, explicit resume and parked wait)")
    }

    static func failedClear(_ mode: InjectionMode) async throws {
        Transport.configure(failures: [2])
        let session = SpoofSession()
        session.injectionMode = mode
        session.teleport(to: start, pairing: pairing)
        try await waitFor("first location") { session.simulated == start }

        let stopping = session.stop(pairing: pairing)
        precondition(session.clearPending && session.status == .clearing)
        await stopping?.value
        guard case .clearFailed = session.status else { fatalError("Failed clear reported as stopped") }
        precondition(session.clearPending && session.simulated == start)
        // Dismissing the error must leave a visible, actionable failure state.
        session.lastError = nil
        session.teleport(to: end, pairing: pairing)
        session.followRoute([start, end], pairing: pairing)
        session.startJoystick(pairing: pairing)
        session.startRecording()
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(Transport.calls.count == 2 && Transport.calls.last == .clear)
        precondition(!session.routePlaybackActive && !session.joystickActive && !session.recorder.isRecording)

        let relaunched = SpoofSession()
        precondition(relaunched.clearPending && relaunched.injectionMode == mode)
        relaunched.teleport(to: end, pairing: pairing)
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(Transport.calls.count == 2)
        await relaunched.stop(pairing: pairing)?.value
        precondition(Transport.calls.count == 3 && Transport.calls.last == .clear)
        precondition(!relaunched.clearPending && relaunched.simulated == nil && relaunched.status == .idle)
        precondition(!SpoofSession().clearPending)
    }

    static func clearDuringSet(_ mode: InjectionMode) async throws {
        let gate = DispatchSemaphore(value: 0)
        Transport.configure(gate: gate)
        let session = SpoofSession()
        session.injectionMode = mode
        session.followRoute([start, end], pairing: pairing)
        try await waitFor("pending initial set") { Transport.calls.count == 1 }
        let stopping = session.stop(pairing: pairing)
        precondition(session.clearPending)
        session.stop(pairing: pairing)
        session.teleport(to: end, pairing: pairing)
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(Transport.calls.count == 1, "Clear must wait for the in-flight set")
        gate.signal()
        await stopping?.value
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(Transport.calls == [.set(start, speed: 0, altitude: nil), .clear])
        precondition(session.simulated == nil && !session.clearPending && session.status == .idle)
        precondition(!session.isBusy && !session.routePlaybackActive)
    }

    static func interruptedRoute() async throws {
        // Start and first movement succeed. The next movement and first retry fail.
        Transport.configure(failures: [3, 4])
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        session.speedMPH = 20
        session.followRoute([start, end], pairing: pairing, hints: RouteSpeedHints(altitudes: [10, 20]))
        try await waitFor("route interruption") { session.routeInterrupted }
        precondition(session.routePlaybackActive && session.routePaused && session.status.isDropped)
        session.toggleRoutePause()
        precondition(session.routePaused, "Resume must wait for a successful connection")
        guard case .set(let lastGood, _, let elevation) = Transport.calls[1] else { fatalError() }
        precondition(lastGood != start && session.simulated == lastGood)
        let remaining = session.routeRemainingDistance
        let expected = (end.latitude - lastGood.latitude) / (end.latitude - start.latitude)
        precondition(abs(remaining / session.routeTotalDistance - expected) < 0.0001,
                     "Progress advanced past the acknowledged fix")
        session.retryConnection(pairing: pairing)
        try await waitFor("failed retry") { Transport.calls.count >= 4 && session.status.isDropped }
        precondition(session.routeInterrupted && session.routePaused)
        session.retryConnection(pairing: pairing)
        try await waitFor("reconnected hold") { session.status == .active }
        precondition(Transport.calls.last == .set(lastGood, speed: 0, altitude: elevation))
        try await Task.sleep(nanoseconds: 800_000_000)
        precondition(session.routePaused && session.routePlaybackActive && session.routeRemainingDistance == remaining)
        session.toggleRoutePause()
        try await waitFor("resumed movement") { session.routeRemainingDistance < remaining }
        precondition(!session.routeInterrupted && !session.routePaused)
        precondition(remaining - session.routeRemainingDistance < 8, "Interruption counted as movement")
        await session.stop(pairing: pairing)?.value
        precondition(session.status == .idle && !session.routePlaybackActive)
    }

    static func failedEndpoint() async throws {
        Transport.configure(failures: [2])
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        let nearby = CLLocationCoordinate2D(latitude: 40.00001, longitude: -73)
        session.speedMPH = 20
        session.followRoute([start, nearby], pairing: pairing, hints: RouteSpeedHints(altitudes: [5, 6]))
        try await waitFor("failed endpoint") { session.routeInterrupted }
        let arrival = Transport.Command.set(nearby, speed: 0, altitude: 6)
        precondition(Transport.calls.last == arrival && session.routeCompletionFraction == 0)
        session.retryConnection(pairing: pairing)
        try await waitFor("retry before endpoint") { session.status == .active }
        precondition(session.simulated == start && session.routePaused)
        session.toggleRoutePause()
        try await waitFor("confirmed arrival") { !session.routePlaybackActive }
        precondition(Transport.calls.last == arrival && session.routeCompletionFraction == 1)
        precondition(session.simulated == nearby && session.needsStop)
        await session.stop(pairing: pairing)?.value
        precondition(!session.needsStop && session.lastClearedAt != nil && session.lastSentAt == nil)
    }

    static func interruptedHold() async throws {
        Transport.configure(failures: [2])
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        let stop = RouteStop(distance: 0, kind: .recordedStop, fixedWait: 2)
        session.followRoute([start, end], pairing: pairing, hints: RouteSpeedHints(stops: [stop], altitudes: [42, 42]))
        try await waitFor("disconnect while stationary") { session.routeInterrupted }
        precondition(session.routePlaybackActive && session.routePaused)
        session.retryConnection(pairing: pairing)
        try await waitFor("connection during stop") { session.status == .active }
        precondition(Transport.calls.last == .set(start, speed: 0, altitude: 42))
        try await Task.sleep(nanoseconds: 900_000_000)
        session.toggleRoutePause()
        let resumed = ProcessInfo.processInfo.systemUptime
        try await waitFor("departure after stop") { session.simulated != start }
        precondition(ProcessInfo.processInfo.systemUptime - resumed >= 1.9, "Lost parked time during interruption")
        await session.stop(pairing: pairing)?.value
        precondition(session.status == .idle)
    }
}
