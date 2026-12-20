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
        try await roadApproach()
        for mode in InjectionMode.allCases {
            try await flightDeparture(mode)
        }
        try await scheduledFlight()
        try await flightReconnect()
        try await cancelDuringPreflight()
        print("Session checks passed (engine failures, relaunch, Stop, resume, parked wait, road limits and flights)")
    }

    static func roadApproach() async throws {
        Transport.configure()
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        session.travelMode = .drive
        session.routeSpeedSource = .roadType
        session.speedVariationEnabled = true
        let corner = CLLocationCoordinate2D(latitude: 40.0005, longitude: -73)
        session.followRoute([start, corner, end], pairing: pairing, hints: RouteSpeedHints(speedLimitMPH: [65, 10]))
        try await waitFor("approach to a lower limit") { session.lastSentSpeed > 0 }
        let gap = RouteTiming.segmentLengths([start, corner].map {
            RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
        })[0]
        let cap = sqrt(2 * MovementSpeed.comfortableBraking * gap + pow(MovementSpeed.metersPerSecond(forMPH: 10), 2))
        precondition(abs(session.lastSentSpeed - cap) < 1e-6)
        await session.stop(pairing: pairing)?.value
    }

    static func flightDeparture(_ mode: InjectionMode) async throws {
        Transport.configure()
        let session = SpoofSession()
        session.injectionMode = mode
        session.travelMode = .fly
        session.speedMPH = 1
        session.routeSpeedSource = .target
        session.speedVariationEnabled = true
        session.realisticGPS = true
        let flight = FlightPlan.build(from: RoutePoint(latitude: start.latitude, longitude: start.longitude),
                                      to: RoutePoint(latitude: 40.01, longitude: -73))!
        let path = flight.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let hints = RouteSpeedHints(recordedMPH: flight.segmentMPH, altitudes: flight.altitudes)
        let eta = session.estimatedSeconds(for: path, hints: hints)
        precondition((30...90).contains(eta))
        session.followRoute(path, pairing: pairing, hints: hints)
        precondition(session.isFlightActive && session.routeSecondsRemaining == eta)
        try await waitFor("takeoff roll") { session.currentFlightMPH > 0 }
        precondition(abs(session.currentFlightMPH - flight.segmentMPH[0]) < 1e-6)
        precondition(session.routeSecondsRemaining < eta && session.lastAltitude == 0)
        if mode == .nativeSpeed {
            precondition(Transport.calls.prefix(2) == [.check, .set(start, speed: 0, altitude: 0)])
            precondition(session.lastSentSpeed == MovementSpeed.metersPerSecond(forMPH: flight.segmentMPH[0]))
            precondition(Transport.calls.last == .set(session.simulated!, speed: session.lastSentSpeed, altitude: 0))
        } else {
            precondition(Transport.calls.first == .set(start, speed: 0, altitude: nil))
            precondition(session.lastSentSpeed == 0 && !Transport.calls.contains(.check))
            precondition(Transport.calls.last == .set(session.simulated!, speed: 0, altitude: nil))
        }
        session.toggleRoutePause()
        precondition(session.isFlightActive && session.currentFlightMPH == 0)
        await session.stop(pairing: pairing)?.value
        precondition(!session.isFlightActive && session.currentFlightMPH == 0)
        session.realisticGPS = false
    }

    static func scheduledFlight() async throws {
        Transport.configure(supportsAltitude: false)
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        session.travelMode = .fly
        session.routeSpeedSource = .target
        session.speedMPH = 1
        session.speedVariationEnabled = true
        // A compressed profile exercises cruise, a sharp slowdown and landing.
        let path = [179.9995, -179.998, -179.9979].map {
            CLLocationCoordinate2D(latitude: 0, longitude: $0)
        }
        let hints = RouteSpeedHints(recordedMPH: [530, 40], altitudes: [0, 100, 0])
        precondition(session.scheduleRoute(path, name: "Flight", startsAt: Date().addingTimeInterval(60), hints: hints))
        var saved = session.scheduledRoutes[0]
        let eta = session.estimatedSeconds(for: path, hints: hints)
        precondition(eta < 2 && saved.duration == eta && saved.speedSource == "recorded" && !saved.variationEnabled)
        saved.speedSource = "target"
        precondition(saved.source == .recorded && saved.duration == eta)
        session.startScheduledRoute(saved.id, pairing: pairing)
        try await waitFor("incompatible helper") { !session.routePlaybackActive }
        precondition(Transport.calls == [.check] && session.simulated == nil && !session.isBusy)
        precondition(session.lastError?.contains("v2") == true)
        precondition(session.scheduledRoutes[0].status == .ready && session.scheduledRoutes[0].note == session.lastError)

        Transport.configure(failures: [1])
        session.startScheduledRoute(saved.id, pairing: pairing)
        try await waitFor("unreachable helper") { !session.routePlaybackActive }
        precondition(Transport.calls == [.check] && session.scheduledRoutes[0].status == .ready)
        Transport.configure()
        session.startScheduledRoute(saved.id, pairing: pairing)
        try await waitFor("flight crossing the date line") { session.currentFlightMPH > 0 }
        precondition(session.scheduledRoutes.isEmpty && session.isFlightActive)
        precondition(session.lastSentSpeed == MovementSpeed.metersPerSecond(forMPH: 530))
        precondition(session.simulated!.longitude < -179.99 && session.lastAltitude! > 0)
        try await waitFor("landing") { !session.routePlaybackActive }
        precondition(Transport.calls.last == .set(path.last!, speed: 0, altitude: 0))
        precondition(!session.isFlightActive && session.currentFlightMPH == 0 && session.routeCompletionFraction == 1)
        await session.stop(pairing: pairing)?.value
    }

    static func flightReconnect() async throws {
        Transport.configure(failures: [4])
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        session.travelMode = .fly
        let destination = CLLocationCoordinate2D(latitude: 40.01, longitude: -73)
        session.followRoute([start, destination], pairing: pairing,
                            hints: RouteSpeedHints(recordedMPH: [300], altitudes: [100, 200]))
        try await waitFor("interrupted flight") { session.routeInterrupted }
        let position = session.simulated!
        let altitude = session.lastAltitude!
        precondition(session.isFlightActive && session.currentFlightMPH == 0 && altitude > 100)
        Transport.configure(supportsAltitude: false)
        session.retryConnection(pairing: pairing)
        try await waitFor("older helper on retry") { session.status.isDropped }
        precondition(Transport.calls == [.check] && session.lastError?.contains("v2") == true)
        Transport.configure()
        session.retryConnection(pairing: pairing)
        try await waitFor("compatible helper on retry") { session.status == .active }
        precondition(Transport.calls == [.check, .set(position, speed: 0, altitude: altitude)])
        precondition(session.routePaused && session.isFlightActive && session.currentFlightMPH == 0)
        await session.stop(pairing: pairing)?.value
    }

    static func cancelDuringPreflight() async throws {
        let gate = DispatchSemaphore(value: 0)
        Transport.configure(gate: gate)
        let session = SpoofSession()
        session.injectionMode = .nativeSpeed
        session.travelMode = .fly
        session.followRoute([start, end], pairing: pairing,
                            hints: RouteSpeedHints(recordedMPH: [300], altitudes: [0, 100]))
        try await waitFor("pending preflight") { Transport.calls == [.check] }
        let stopping = session.stop(pairing: pairing)
        gate.signal()
        await stopping?.value
        precondition(Transport.calls == [.check, .clear])
        precondition(session.status == .idle && !session.isFlightActive && !session.isBusy)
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
