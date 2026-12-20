import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss

    @AppStorage("locus.liveActivityEnabled") private var liveActivityEnabled = false
    @ObservedObject private var activity = SessionActivityController.shared
    @State private var showImporter = false
    @State private var showPairOnDevice = false
    @State private var showNameEasterEgg = false
    @State private var tunnelIP = TunnelConfig.targetIP
    @State private var localDevVPNInstalled = LocalDevVPN.isInstalled
    @State private var tunnelDetected = LocalDevVPN.isConnected
    @State private var helperStatus = "Not checked"
    @State private var checkingHelper = false
    @Environment(\.scenePhase) private var scenePhase

    private var supportsOnDevicePairing: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        Text(pairing.hasPairingFile ? "RPPairing file installed" : "No pairing file")
                    } icon: {
                        Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(pairing.hasPairingFile ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }

                    if supportsOnDevicePairing {
                        Button {
                            showPairOnDevice = true
                        } label: {
                            Label("Pair on this iPhone", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        }
                    }

                    Button("Import RPPairing file…") { showImporter = true }
                    Button("Paste RPPairing from clipboard") {
                        do {
                            try pairing.importPairingFromClipboard()
                        } catch {
                            session.lastError = error.localizedDescription
                        }
                    }
                    if pairing.hasPairingFile {
                        Button("Remove pairing file", role: .destructive) {
                            try? pairing.removePairing()
                        }
                    }
                } header: {
                    Text("Developer pairing")
                } footer: {
                    Text(supportsOnDevicePairing
                         ? "On iOS 27, use Pair on this iPhone — no computer. RimoSpoof advertises a pairable host; confirm the 6-digit code under Settings › Privacy & Security › Developer Mode › Pair with Host. On older iOS, import an RPPairing file from idevice_pair (not a SideStore lockdown .mobiledevicepairing). LiveContainer: enable Fix File Picker on RimoSpoof, or use Paste / Share → LiveContainer → RimoSpoof."
                         : "Import an RPPairing file from idevice_pair (not a SideStore lockdown .mobiledevicepairing). If the file picker fails (common in LiveContainer), enable Fix File Picker on the app, share the file into LiveContainer → RimoSpoof, or copy the plist and use Paste.")
                }

                Section {
                    TextField("Device tunnel IP", text: $tunnelIP)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            TunnelConfig.setTargetIP(tunnelIP)
                        }
                    LabeledContent("Status") {
                        Text(tunnelDetected ? "Tunnel detected" : "Not detected")
                            .foregroundStyle(tunnelDetected ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }
                    Button("Save tunnel IP") {
                        TunnelConfig.setTargetIP(tunnelIP)
                        tunnelDetected = LocalDevVPN.isConnected
                    }
                    Button {
                        if localDevVPNInstalled {
                            LocalDevVPN.openInstalled()
                        } else {
                            LocalDevVPN.openAppStore()
                        }
                    } label: {
                        Label(
                            localDevVPNInstalled ? "Open LocalDevVPN" : "Get LocalDevVPN (App Store)",
                            systemImage: localDevVPNInstalled ? "lock.shield.fill" : "arrow.down.app.fill"
                        )
                    }
                } header: {
                    Text("Tunnel")
                } footer: {
                    Text("For Coordinates mode, connect LocalDevVPN first. Use its Device IP (usually 10.7.0.1), not its Tunnel IP (usually 10.7.1.1). Interface detection is a network check; confirm the connection inside LocalDevVPN. Start on Wi‑Fi first.")
                }

                Section {
                    Picker("Location engine", selection: $session.injectionMode) {
                        ForEach(InjectionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .disabled(session.needsStop || session.isBusy || session.routePlaybackActive || session.joystickActive)
                    if session.injectionMode == .nativeSpeed {
                        LabeledContent("Helper", value: helperStatus)
                        Button("Check native speed helper") {
                            checkingHelper = true
                            Task {
                                let result = await Task.detached { NativeSpeedEngine.check() }.value
                                switch result {
                                case .success: helperStatus = NativeSpeedEngine.supportsAltitude ? "Ready · v2" : "Ready · v1"
                                case .failure(let error): helperStatus = error.localizedDescription
                                }
                                checkingHelper = false
                            }
                        }
                        .disabled(checkingHelper)
                    }
                    NavigationLink {
                        MovementCheckView()
                    } label: {
                        Label("Movement check", systemImage: "speedometer")
                    }
                } header: {
                    Text("Movement")
                } footer: {
                    Text("Native speed is experimental: sideload the Locus Speed Helper IPA and start it from Windows using the supplied kit. Opening the helper icon alone does not start its testing service. It sends speed and course through Apple's UI-testing service. It does not simulate Core Motion or guarantee another app's driving detection. Stop spoofing before switching engines. Movement check shows the phone's actual readings.")
                }

                Section {
                    Picker("Stop simulation after", selection: $session.autoStopMinutes) {
                        Text("Off").tag(0)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                    .disabled(session.needsStop || session.isBusy || session.routePlaybackActive || session.joystickActive)
                    if let deadline = session.autoStopDeadline {
                        LabeledContent("Auto-stop") {
                            Text(deadline, style: .timer).monospacedDigit()
                        }
                    }
                } header: {
                    Text("Auto-stop")
                } footer: {
                    Text("Set this before starting. If iOS suspends the app past the deadline, RimoSpoof attempts to clear the simulated location when it can run again. Clearing needs a working connection.")
                }

                Section("Siri and Lock Screen") {
                    Toggle("Live Activity", isOn: $liveActivityEnabled)
                        .disabled(!SessionActivityController.widgetAvailable)
                    if !SessionActivityController.widgetAvailable {
                        Text("This installation has no Live Activity extension. Sign the full IPA with its widget to enable it.")
                    } else if liveActivityEnabled, let message = activity.errorMessage {
                        Text(message).foregroundStyle(.secondary)
                    } else {
                        Text("Show status and route progress on the Lock Screen without sharing route names or coordinates.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("In Shortcuts, search for RimoSpoof to pause, resume, stop or check status. Try saying “Pause the route in RimoSpoof.”")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Routes") {
                    NavigationLink {
                        ScheduledRoutesView()
                    } label: {
                        Label("Scheduled routes", systemImage: "calendar.badge.clock")
                    }
                }

                Section("Privacy") {
                    Text("Favorites, recents, and scheduled routes are stored on this iPhone. Map search and directions use Apple Maps. When OpenStreetMap lookups are on, eligible driving routes send simplified coordinates and endpoints to the public Overpass service.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("About") {
                    LabeledContent("Version", value: appVersion)
                    NavigationLink {
                        UpdateLogView()
                    } label: {
                        Label("Update log", systemImage: "list.bullet.rectangle")
                    }
                    LabeledContent("Engine", value: session.injectionMode.title)
                    Text("RimoSpoof is based on ChrisMack32/Locus (MIT). Location injection uses the MIT-licensed idevice FFI.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        showNameEasterEgg = true
                    } label: {
                        Text("RimoSpoof · built on Locus")
                            .font(.footnote.italic())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        TunnelConfig.setTargetIP(tunnelIP)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showImporter) {
            PairingDocumentPicker(
                onPick: { url in
                    showImporter = false
                    do {
                        try pairing.importPairing(from: url)
                    } catch {
                        session.lastError = error.localizedDescription
                    }
                },
                onCancel: { showImporter = false }
            )
            .ignoresSafeArea()
        }
            .sheet(isPresented: $showPairOnDevice) {
                PairOnDeviceView()
                    .environmentObject(pairing)
            }
            .fullScreenCover(isPresented: $showNameEasterEgg) {
                LocusEasterEggView()
            }
            .onAppear {
                localDevVPNInstalled = LocalDevVPN.isInstalled
                tunnelDetected = LocalDevVPN.isConnected
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    localDevVPNInstalled = LocalDevVPN.isInstalled
                    tunnelDetected = LocalDevVPN.isConnected
                }
            }
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                tunnelDetected = LocalDevVPN.isConnected
            }
        }
    }
}

struct PlacesView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Environment(\.dismiss) private var dismiss

    @State private var placeToRename: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Favorites") {
                    if session.favorites.isEmpty {
                        Text("Star a pin from the map to save it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.favorites) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeFavorite(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                                Button {
                                    placeToRename = place
                                    renameText = place.name
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(.gray)
                            }
                    }
                }

                Section("Recents") {
                    if session.recents.isEmpty {
                        Text("Teleports show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.recents) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeRecent(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                            }
                    }
                }
            }
            .navigationTitle("Places")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename Favorite", isPresented: Binding(
                get: { placeToRename != nil },
                set: { if !$0 { placeToRename = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) {
                    placeToRename = nil
                }
                Button("Save") {
                    if let place = placeToRename {
                        session.renameFavorite(place, to: renameText)
                    }
                    placeToRename = nil
                }
            } message: {
                Text("Choose a name you’ll recognize later.")
            }
        }
    }

    private func placeButton(_ place: SavedPlace) -> some View {
        Button {
            session.teleport(to: place.coordinate, pairing: pairing)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).foregroundStyle(.primary)
                Text(String(format: "%.5f, %.5f", place.latitude, place.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}
