import CoreLocation
import SwiftUI

struct RoutePlannerSheet: View {
    @Binding var start: CLLocationCoordinate2D?
    @Binding var end: CLLocationCoordinate2D?
    @Binding var isRouting: Bool
    var path: [CLLocationCoordinate2D]
    var hints: RouteSpeedHints
    var isFlight: Bool
    var osmStatus: String?
    var roadLookupRunning: Bool
    var baseHints: RouteSpeedHints
    @Binding var roadEdits: RoadEdits
    @Binding var stopAtEveryLight: Bool
    var canEditRoad: Bool
    var skipLookup: Bool
    var onRefresh: () -> Void
    var importing: Bool
    var importedTitle: String?
    var onLoadRecording: (RecordedRoute) -> Void
    var imported: RecordedRoute?
    var roadRoutes: [RoadRoute]
    @Binding var useEstimatedPace: Bool
    var onApplyMapPace: () -> Void
    var drawnPointCount: Int
    var selectedRoadRoute: RoadRoute?
    var waypointCount: Int
    var onSelectRoute: (RoadRoute) -> Void
    var onEditWaypoints: () -> Void
    var onClearWaypoints: () -> Void
    var onBuild: () -> Void
    var onPlay: () -> Void
    var onImportGPX: () -> Void
    var onExportGPX: () -> Void
    var onUseDrawn: () -> Void

    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss
    @State private var scheduledName = "My route"
    @State private var scheduledAt = Date().addingTimeInterval(900)
    @State private var scheduleSaved = false
    @State private var showRoadEditor = false
    @State private var airport: Endpoint?
    private enum Endpoint: String, Identifiable {
        case departure = "Departure airport"
        case arrival = "Arrival airport"
        var id: String { rawValue }
    }

    private var flying: Bool { session.travelMode == .fly }

    private var hasSpeedProfile: Bool {
        hints.recordedMPH != nil || hints.roadClasses != nil || hints.speedLimitMPH != nil
    }

    private func flightSummary(distance: Double, duration: TimeInterval) -> String? {
        guard isFlight, let mph = hints.recordedMPH?.max(), let height = hints.altitudes?.max() else { return nil }
        let feet = Int((height / 0.3048).rounded())
        return "Flight · \(RouteTiming.distanceText(distance)) · \(RouteTiming.durationText(duration)) · cruise \(Int(mph.rounded())) mph at \(feet) ft"
    }

    private var routePoints: [RoutePoint] {
        path.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
    }

    @ViewBuilder private var roadSection: some View {
        if session.travelMode == .drive && !skipLookup {
            Section("Street data") {
                Toggle("Use OpenStreetMap speed limits and stops", isOn: $session.useOSMRoadData)
                if let osmStatus {
                    Text(osmStatus).font(.footnote).foregroundStyle(.secondary)
                }
                if canEditRoad && session.useOSMRoadData && !roadLookupRunning {
                    Button("Refresh road data", action: onRefresh)
                }
                Text("Lookups send simplified driving routes and endpoints to the public Overpass API. Coverage varies. Map data © OpenStreetMap contributors.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if session.travelMode == .drive && canEditRoad {
            Section("Limits and stops") {
                Button { showRoadEditor = true } label: {
                    Label("Review limits and stops", systemImage: "map")
                }
                .disabled(session.routePlaybackActive)
                if !roadEdits.isEmpty {
                    Text("Edits apply to this path and new schedules. Rebuilding or changing routes clears the edits.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("Stop at every traffic light", isOn: $stopAtEveryLight)
                Text(stopAtEveryLight
                    ? "Pause for 15 seconds at each mapped or added light. Light colors are simulated."
                    : "About 40% of lights are simulated green. Reds last 5–40 seconds. Stop signs always trigger a stop.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var speedSection: some View {
        let source = hints.availableSource(session.routeSpeedSource)
        return Section("Speed") {
            Toggle("Realistic GPS jitter", isOn: $session.realisticGPS)
            Text("Adds a few meters of drifting GPS error and varying accuracy.")
                .font(.footnote).foregroundStyle(.secondary)
            if hasSpeedProfile {
                Picker("Speed source", selection: Binding(
                    get: { hints.availableSource(session.routeSpeedSource) },
                    set: { session.routeSpeedSource = $0 }
                )) {
                    ForEach(RouteSpeedSource.allCases.filter { hints.availableSource($0) == $0 }) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            switch source {
            case .roadType:
                ForEach(RoadClass.allCases) { road in
                    Stepper(value: Binding(get: { session.roadMPH(road) },
                                           set: { session.setRoadMPH($0, for: road) }),
                            in: MovementSpeed.mphRange, step: 0.5) {
                        Text("\(road.title) · \(session.roadMPH(road), specifier: "%.1f") mph")
                    }
                }
                Text("Manual limits take priority, followed by mapped limits. Unmapped sections use road-type speeds or your target if the road type is unknown.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .recorded:
                Text("Uses speeds from a recording or estimates between timestamped positions.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .target:
                if let pace = selectedRoadRoute?.estimatedSpeedMPH {
                    Toggle("Use Apple Maps estimated pace", isOn: $useEstimatedPace)
                        .onChange(of: useEstimatedPace) { _, enabled in
                            if enabled { onApplyMapPace() }
                        }
                    Text("Maps estimates \(pace, specifier: "%.1f") mph on average for this route. You can override it below.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                MovementSpeedControls(onManualChange: { useEstimatedPace = false })
            }
            if hints.stops?.contains(where: { $0.kind == .recordedStop }) == true {
                Text("Recorded pauses replay with any speed source.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if source != .target {
                Toggle("Vary speed ±10%", isOn: $session.speedVariationEnabled)
            }
        }
    }

    private var flightIssue: String? {
        guard let start, let end else { return "Choose a departure and an arrival airport, or use two pins." }
        let distance = RouteTiming.segmentLengths([start, end].map {
            RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
        })[0]
        return distance >= FlightPlan.minimumDistanceMeters ? nil : "Choose endpoints at least 1 km (0.62 mi) apart."
    }

    private var flightSection: some View {
        Section("Flight") {
            Button { airport = .departure } label: {
                Label("Find departure airport", systemImage: "airplane.departure")
            }
            Button { airport = .arrival } label: {
                Label("Find arrival airport", systemImage: "airplane.arrival")
            }
            Menu("Use a map location") {
                Button("Current position as departure") { start = session.simulated ?? session.realCoordinate }
                    .disabled(session.simulated == nil && session.realCoordinate == nil)
                Button("Pin as departure") { start = session.pin }.disabled(session.pin == nil)
                Button("Pin as arrival") { end = session.pin }.disabled(session.pin == nil)
                Button("Swap endpoints") {
                    let original = start
                    start = end
                    end = original
                }.disabled(start == nil || end == nil)
            }
            LabeledContent("From", value: coordText(start))
            LabeledContent("To", value: coordText(end))
            if let flightIssue {
                Text(flightIssue).font(.footnote).foregroundStyle(.secondary)
            }
            Button(action: onBuild) {
                Label(isFlight ? "Rebuild flight" : "Build flight", systemImage: "airplane")
            }
            .disabled(flightIssue != nil || isRouting || session.routePlaybackActive)
            Text(session.injectionMode == .coordinates
                 ? "Coordinates sends positions only. Native Speed with helper v2 also sends planned speed and altitude."
                 : "Start Native Speed helper v2 on your PC before takeoff. Fly follows the flight profile automatically.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .sheet(item: $airport) { endpoint in
            AirportSearchView(title: endpoint.rawValue) { coordinate in
                if endpoint == .departure { start = coordinate } else { end = coordinate }
            }
        }
    }

    @ViewBuilder private var importSection: some View {
        Section("Import and export") {
            if importing {
                ProgressView("Reading route…")
            }
            Button(action: onImportGPX) {
                Label("Import GPX, Timeline or CSV", systemImage: "square.and.arrow.down")
            }
            .disabled(importing || session.routePlaybackActive)
            if let importedTitle {
                Text(importedTitle).font(.subheadline.weight(.medium))
                Text(imported == nil
                    ? "Path only. This section lacks reliable timing. Choose a playback speed."
                    : "Timed path. Recorded pace is estimated between samples. Sparse points may cut across turns.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(action: onExportGPX) {
                Label("Export GPX", systemImage: "square.and.arrow.up")
            }
            .disabled(path.count < 2 || importing)
            DisclosureGroup("Where to find a previous drive") {
                Text("In Google Maps on iPhone, open your profile → Settings → Location & Privacy → Export Timeline data. Save the JSON file in Files, then import it here.")
                Text("A map link or visited place has no recorded path. For CSV, use latitude and longitude columns with an optional timestamp and trip_id. Files can be up to 64 MB.")
                Text("Timeline and CSV are parsed on this device and skip public road lookups. Untimed GPX follows your street data setting.")
            }.font(.footnote)
        }
    }

    var body: some View {
        let geometry = RouteGeometry(routePoints)
        let distance = geometry.cumulative.last ?? 0
        let duration = session.estimatedSeconds(for: path, hints: hints)
        NavigationStack {
            List {
                if flying {
                    flightSection
                } else {
                    roadSection
                    speedSection
                }

                Section("Route estimate") {
                    if let summary = flightSummary(distance: distance, duration: duration) {
                        Text(summary)
                    } else if path.count >= 2, distance > 0 {
                        LabeledContent("Distance", value: RouteTiming.distanceText(distance))
                        LabeledContent("Travel time", value: RouteTiming.durationText(duration))
                        LabeledContent("Arrive if started now") {
                            Text(Date().addingTimeInterval(duration), style: .time)
                        }
                        if let heights = hints.altitudes, !isFlight {
                            ElevationProfile(distances: geometry.cumulative, heights: heights)
                        }
                        if !isFlight && hasSpeedProfile {
                            SpeedLegend()
                        }
                    } else {
                        Text(flying ? "Build a flight to preview takeoff, cruise and landing." : "Build, draw, or import a route to see its travel time.")
                            .foregroundStyle(.secondary)
                    }
                    Text(flying ? "Speeds and altitudes are simulated. Short flights use a reduced profile."
                                 : "Speed changes, variation, pauses and connection delays can change arrival.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if session.routePlaybackActive {
                    Section("Current route") { RouteProgressCard() }
                }

                if !flying {
                    Section("Road route") {
                        Button("Use current position as start") {
                            start = session.simulated ?? session.realCoordinate
                        }
                        .disabled(session.simulated == nil && session.realCoordinate == nil)
                        Button("Use current pin as start") { start = session.pin }
                            .disabled(session.pin == nil)
                        Button("Use current pin as end") { end = session.pin }
                            .disabled(session.pin == nil)
                        LabeledContent("Start") {
                            Text(coordText(start)).font(.caption.monospaced())
                        }
                        LabeledContent("End") {
                            Text(coordText(end)).font(.caption.monospaced())
                        }
                        Button {
                            onBuild()
                        } label: {
                            if isRouting {
                                ProgressView()
                            } else {
                                Label("Find routes", systemImage: "road.lanes")
                            }
                        }
                        .disabled(isRouting || end == nil)
                        Button(action: onEditWaypoints) {
                            Label(waypointCount == 0 ? "Change turns on map" : "Edit via points (\(waypointCount))",
                                  systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                        .disabled(end == nil || isRouting || session.routePlaybackActive)
                        if waypointCount > 0 {
                            Button("Clear via points", action: onClearWaypoints)
                                .disabled(isRouting || session.routePlaybackActive)
                        }
                    }
                }

                if !roadRoutes.isEmpty {
                    Section("Route options") {
                        ForEach(roadRoutes.indices, id: \.self) { index in
                            let option = roadRoutes[index]
                            Button {
                                onSelectRoute(option)
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(option.name.isEmpty ? "Route \(index + 1)" : option.name)
                                        Text("\(RouteTiming.distanceText(option.distance)) · \(RouteTiming.durationText(option.expectedTravelTime))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: selectedRoadRoute?.id == option.id ? "checkmark.circle.fill" : "circle")
                                }
                            }
                            .disabled(session.routePlaybackActive)
                        }
                    }
                }

                Section("Playback") {
                    if !flying {
                        Button(action: onUseDrawn) {
                            Label("Use drawn path from map", systemImage: "pencil.tip")
                        }
                        .disabled(drawnPointCount < 2 || session.routePlaybackActive)
                    }
                    Button(action: onPlay) {
                        Label(flying ? "Start flight" : "Follow route", systemImage: "play.fill")
                    }
                    .disabled(path.count < 2 || distance == 0 || (flying && !isFlight) || isRouting || session.routePlaybackActive || session.isBusy || session.clearPending)
                    if session.clearPending {
                        Text("Clear the previous simulation before starting a route. Use Retry clear on the map if needed.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if roadLookupRunning {
                        Text("Road lookup in progress. Wait to include the latest limits and stops in playback and schedules.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                importSection

                RecordingSection(recorder: session.recorder, imported: imported, onLoad: onLoadRecording)

                Section("Schedule this route") {
                    TextField("Route name", text: $scheduledName)
                    DatePicker("Start", selection: $scheduledAt, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    if distance > 0 {
                        LabeledContent("Estimated arrival") {
                            Text(scheduledAt.addingTimeInterval(duration), style: .date)
                            Text(scheduledAt.addingTimeInterval(duration), style: .time)
                        }
                    }
                    Button {
                        scheduleSaved = session.scheduleRoute(path, name: scheduledName, startsAt: scheduledAt, hints: hints)
                    } label: {
                        Label("Schedule route", systemImage: "calendar.badge.plus")
                    }
                    .disabled(path.count < 2 || distance == 0 || (flying && !isFlight) || isRouting)
                    if scheduleSaved {
                        Label("Schedule saved", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(LocusTheme.statusGood)
                    }
                }

                ScheduledRoutesSection()
            }
            .disabled(importing)
            .navigationTitle(flying ? "Plan a flight" : "Routes")
            .sheet(isPresented: $showRoadEditor) {
                RoadEditorView(points: routePoints, baseHints: baseHints, edits: $roadEdits)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.disabled(importing)
                }
            }
        }
    }

    private func coordText(_ c: CLLocationCoordinate2D?) -> String {
        guard let c else { return "—" }
        return String(format: "%.5f, %.5f", c.latitude, c.longitude)
    }
}

private struct RecordingSection: View {
    @ObservedObject var recorder: RouteRecorder
    var imported: RecordedRoute?
    var onLoad: (RecordedRoute) -> Void
    @EnvironmentObject private var session: SpoofSession
    @State private var confirmDiscard = false

    private func discardButton(draft: Bool) -> some View {
        Button(draft ? "Discard draft" : "Discard", role: .destructive) { confirmDiscard = true }
            .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard recording", role: .destructive) {
                    if draft {
                        recorder.discardDraft()
                    } else {
                        recorder.stop(save: false, name: "")
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes the unsaved recording.")
            }
    }

    var body: some View {
        Section("Record a real route") {
            if let error = recorder.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if let imported, !recorder.savedRoutes.contains(where: { $0.id == imported.id }) {
                Button("Save to recordings") { recorder.save(imported) }
            }
            if recorder.isRecording {
                LabeledContent("Points", value: "\(recorder.fixCount) · \(recorder.stopCount) stops")
                LabeledContent("Distance", value: RouteTiming.distanceText(recorder.recordedDistance))
                if let start = recorder.startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        LabeledContent("Elapsed", value: RouteTiming.durationText(context.date.timeIntervalSince(start)))
                    }
                }
                TextField("Recording name", text: $recorder.draftName)
                Button("Stop and save") { recorder.stop(save: true, name: recorder.draftName) }
                discardButton(draft: false)
            } else {
                if recorder.hasPendingDraft {
                    Text("An unsaved draft is waiting. Retry the save or discard the draft before recording again.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Retry save") { recorder.retrySave() }
                    discardButton(draft: true)
                } else {
                    Button("Start recording") { session.startRecording() }
                        .disabled(session.simulated != nil || session.isBusy || session.clearPending)
                    if session.simulated != nil || session.clearPending {
                        Text("Clear the simulated location first. Recording uses this phone's real GPS.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Allow location Always and keep RimoSpoof running while you drive.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(recorder.savedRoutes) { route in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(route.name)
                            Text("\(route.stops?.count ?? 0) stops · \(RouteTiming.distanceText(route.distance)) · \(RouteTiming.durationText(route.duration)) · \(route.averageMPH, specifier: "%.1f") mph")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Load") { onLoad(route) }
                            .buttonStyle(.borderless)
                            .disabled(session.routePlaybackActive)
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { recorder.savedRoutes[$0].id }
                    ids.forEach { recorder.delete($0) }
                }
            }
        }
    }
}
