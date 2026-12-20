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

    private var flying: Bool { session.travelMode == .fly }

    private var hasSpeedProfile: Bool {
        hints.recordedMPH != nil || hints.roadClasses != nil || hints.speedLimitMPH != nil
    }

    private func flightSummary(distance: Double, duration: TimeInterval) -> String? {
        guard isFlight, let mph = hints.recordedMPH?.max(), let height = hints.altitudes?.max() else { return nil }
        let feet = Int((height / 0.3048).rounded())
        return "Flight · \(RouteTiming.distanceText(distance)) · \(RouteTiming.durationText(duration)) · cruise \(Int(mph.rounded())) mph at \(feet) ft"
    }

    private var speedSection: some View {
        let source = hints.availableSource(session.routeSpeedSource)
        return Section("Speed") {
            Toggle("Realistic GPS jitter", isOn: $session.realisticGPS)
            Text("Adds a few meters of drifting GPS error and varying accuracy, like a real phone.")
                .font(.footnote).foregroundStyle(.secondary)
            if isFlight && session.injectionMode == .coordinates {
                Text("Coordinates mode sends position only. Use Native Speed for flight speed and altitude.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if session.travelMode == .drive {
                Toggle("Use OpenStreetMap speed limits and stops", isOn: $session.useOSMRoadData)
                if let osmStatus {
                    Text(osmStatus).font(.footnote).foregroundStyle(.secondary)
                }
                Text("When enabled, driving routes send simplified coordinates, including both endpoints, to the public Overpass API. Recordings and timed GPX routes skip this lookup. Map data © OpenStreetMap contributors.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if hasSpeedProfile {
                Picker("Speed source", selection: Binding(
                    get: { hints.availableSource(session.routeSpeedSource) },
                    set: { session.routeSpeedSource = $0 }
                )) {
                    ForEach(RouteSpeedSource.allCases.filter { hints.availableSource($0) == $0 }) { option in
                        Text(option == .recorded && isFlight ? "Flight" : option.title).tag(option)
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
                Text("Uses posted speed limits from OpenStreetMap where known, otherwise these road-type speeds.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .recorded:
                Text(isFlight ? "Uses the planned flight speed from takeoff through landing." : "Uses the speeds from your recording or timed GPX track.")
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
            if hints.stops?.contains(where: { $0.kind != .recordedStop }) == true {
                Text("Stops fully at stop signs. Traffic lights are random: about 40% green, otherwise a 5–40 second red.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if source != .target {
                Toggle("Vary speed ±10%", isOn: $session.speedVariationEnabled)
            }
        }
    }

    var body: some View {
        let geometry = RouteGeometry(path.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) })
        let distance = geometry.cumulative.last ?? 0
        let duration = session.estimatedSeconds(for: path, hints: hints)
        NavigationStack {
            List {
                speedSection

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
                        Text("Build, draw, or import a route to see its travel time.")
                            .foregroundStyle(.secondary)
                    }
                    Text("Estimates use the selected speed. Speed changes, variation, pauses, and connection delays can change arrival.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                if session.routePlaybackActive {
                    Section("Current route") { RouteProgressCard() }
                }

                Section(flying ? "Flight" : "Road route") {
                    if flying {
                        Text("Put the start and end pins on airports.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Use current location or pin as start") {
                        start = session.simulated ?? session.pin ?? session.realCoordinate
                    }
                    Button("Use current pin as end") {
                        end = session.pin
                    }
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
                            Label(flying ? "Build flight" : "Find routes", systemImage: flying ? "airplane" : "road.lanes")
                        }
                    }
                    .disabled(isRouting || end == nil)
                    if !flying {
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

                Section("Play / draw / GPX") {
                    Button {
                        onUseDrawn()
                    } label: {
                        Label("Use drawn path from map", systemImage: "pencil.tip")
                    }
                    .disabled(drawnPointCount < 2 || session.routePlaybackActive)
                    Button(action: onPlay) {
                        Label("Follow route", systemImage: "play.fill")
                    }
                    .disabled(path.count < 2 || distance == 0 || isRouting || session.routePlaybackActive || session.isBusy || session.clearPending)
                    if session.clearPending {
                        Text("Clear the previous simulation before starting a route. Use Retry clear on the map if needed.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(action: onImportGPX) {
                        Label("Import GPX", systemImage: "square.and.arrow.down")
                    }
                    Button(action: onExportGPX) {
                        Label("Export GPX", systemImage: "square.and.arrow.up")
                    }
                }

                RecordingSection(recorder: session.recorder, imported: imported, onLoad: onLoadRecording)

                Section {
                    Text("Travel mode selects roads or footpaths. The joystick always uses target speed at full movement. Turn on speed variation for changes of up to 10%.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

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
                    .disabled(path.count < 2 || distance == 0 || isRouting)
                    if scheduleSaved {
                        Label("Schedule saved", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(LocusTheme.statusGood)
                    }
                }

                ScheduledRoutesSection()
            }
            .navigationTitle("Routes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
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
