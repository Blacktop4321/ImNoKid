import CoreLocation
import SwiftUI

struct MovementCheckView: View {
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var probe = MovementProbe()

    private var reportedSpeed: String {
        guard let location = probe.location,
              location.speed.isFinite, location.speed >= 0 else { return "Unavailable" }
        return String(format: "%.1f mph", MovementSpeed.mph(forMetersPerSecond: location.speed))
    }

    @EnvironmentObject private var pairing: PairingStore

    private var clearCheck: String {
        guard let cleared = session.lastClearedAt, let fix = probe.location,
              fix.timestamp > cleared, fix.horizontalAccuracy >= 0,
              abs(fix.timestamp.timeIntervalSinceNow) < 15 else { return "Waiting for a fresh fix" }
        guard let source = fix.sourceInformation else { return "Source unavailable" }
        return source.isSimulatedBySoftware ? "Still marked simulated" : "Fresh fix, no simulation flag"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Playback", value: session.activityPhase.rawValue)
                if case .clearFailed(let reason) = session.status {
                    Text(reason).foregroundStyle(.orange)
                    Button("Retry clear") { session.stop(pairing: pairing) }
                } else if session.status == .idle, session.lastClearedAt != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        LabeledContent("After clear", value: clearCheck)
                    }
                }
                LabeledContent("Selected speed", value: String(format: "%.1f mph", session.speedMPH))
                LabeledContent("Location engine", value: session.injectionMode.title)
                if session.injectionMode == .nativeSpeed {
                    if let sent = session.lastSentAt {
                        LabeledContent("Last acknowledged", value: sent.formatted(date: .omitted, time: .standard))
                        LabeledContent("Speed sent to helper", value: String(format: "%.1f mph",
                            MovementSpeed.mph(forMetersPerSecond: session.lastSentSpeed)))
                        if let altitude = session.lastAltitude {
                            LabeledContent("Route altitude", value: String(format: "%.0f m", altitude))
                        }
                    }
                    LabeledContent("Core Motion simulation", value: "Not provided")
                }
            } header: {
                Text("RimoSpoof")
            } footer: {
                Text("Selected speed controls route and joystick movement. Start a route before opening this page to check it while playing.")
            }

            Section {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let location = probe.location, abs(context.date.timeIntervalSince(location.timestamp)) > 15 {
                        LabeledContent("iOS reported speed", value: "Stale · " + reportedSpeed)
                            .foregroundStyle(.orange)
                    } else {
                        LabeledContent("iOS reported speed", value: reportedSpeed)
                    }
                }
                if let location = probe.location, location.speedAccuracy >= 0 {
                    LabeledContent("Speed accuracy", value: String(format: "±%.1f mph",
                        MovementSpeed.mph(forMetersPerSecond: location.speedAccuracy)))
                }
                if let location = probe.location, location.course >= 0 {
                    LabeledContent("iOS reported heading", value: String(format: "%.0f°", location.course))
                }
                if let location = probe.location {
                    LabeledContent("Location updated", value: location.timestamp.formatted(date: .omitted, time: .standard))
                    if location.verticalAccuracy >= 0 {
                        LabeledContent("iOS altitude", value: String(format: "%.0f ± %.0f m", location.altitude, location.verticalAccuracy))
                    }
                    if location.horizontalAccuracy >= 0 {
                        LabeledContent("Location accuracy", value: String(format: "±%.0f m", location.horizontalAccuracy))
                    }
                    if let source = location.sourceInformation {
                        LabeledContent("Simulated location", value: source.isSimulatedBySoftware ? "Yes" : "No")
                    }
                }
                if let error = probe.locationError {
                    Text(error).foregroundStyle(.secondary)
                }
            } header: {
                Text("iPhone location reading")
            } footer: {
                Text("Unavailable means iOS has not supplied RimoSpoof with a valid speed. An old update time means the reading may be stale.")
            }

            Section {
                LabeledContent("Activity", value: probe.activity)
                LabeledContent("Confidence", value: probe.confidence)
                LabeledContent("Motion permission", value: probe.motionPermission)
                LabeledContent("Location permission", value: probe.locationPermission)
            } header: {
                Text("iPhone motion reading")
            } footer: {
                Text("These are readings received by RimoSpoof. Life360 may interpret them differently. This check reads motion; it does not simulate it. Permissions here apply to RimoSpoof separately from Life360.")
            }
        }
        .navigationTitle("Movement check")
        .onAppear { probe.start() }
        .onDisappear { probe.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { probe.updatePermissions() }
        }
    }
}
