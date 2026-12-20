import SwiftUI

/// App Intents can be invoked before the main window appears. They must use
/// the same session and pairing as the UI, including pending clear attempts.
@MainActor
enum LocusRuntime {
    static let session = SpoofSession()
    static let pairing = PairingStore()
}

@main
struct LocusApp: App {
    @StateObject private var session = LocusRuntime.session
    @StateObject private var pairing = LocusRuntime.pairing
    @AppStorage("locus.liveActivityEnabled") private var liveActivityEnabled = false
    @AppStorage(SetupGate.defaultsKey) private var setupComplete = false
    @Environment(\.scenePhase) private var scenePhase

    /// Map when setup finished, or when already paired outside this walkthrough.
    private var showMap: Bool {
        setupComplete || (pairing.hasPairingFile && !SetupGate.isInProgress)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if showMap {
                    RootView()
                } else {
                    SetupFlowView(initialStep: SetupGate.initialStep(hasPairingFile: pairing.hasPairingFile)) {
                        SetupGate.markComplete()
                        setupComplete = true
                    }
                }
            }
            .environmentObject(session)
            .environmentObject(pairing)
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                handleIncoming(url)
            }
            .onAppear {
                SessionActivityController.shared.configure(enabled: liveActivityEnabled)
                session.setSchedulerForeground(scenePhase == .active, pairing: pairing)
                if !setupComplete, pairing.hasPairingFile, !SetupGate.isInProgress {
                    SetupGate.markComplete()
                    setupComplete = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                session.setSchedulerForeground(phase == .active, pairing: pairing)
                if phase == .active { SessionActivityController.shared.refresh(force: true) }
            }
            .onChange(of: liveActivityEnabled) { _, enabled in
                SessionActivityController.shared.configure(enabled: enabled)
            }
        }
    }

    private func handleIncoming(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["plist", "mobiledevicepairing", "mobiledevicepair"].contains(ext) {
            try? pairing.importPairing(from: url)
        } else if url.isFileURL, ["gpx", "json", "csv", "xml"].contains(ext) {
            NotificationCenter.default.post(name: .locusImportGPX, object: url)
        }
    }
}

extension Notification.Name {
    static let locusImportGPX = Notification.Name("locusImportGPX")
}
