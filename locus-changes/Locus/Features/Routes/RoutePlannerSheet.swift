import CoreLocation
import SwiftUI

struct RoutePlannerSheet: View {
    @Binding var start: CLLocationCoordinate2D?
    @Binding var end: CLLocationCoordinate2D?
    @Binding var isRouting: Bool
    var path: [CLLocationCoordinate2D]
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

    private var distance: Double {
        RouteTiming.segmentLengths(path.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }).reduce(0, +)
    }

    private var duration: TimeInterval {
        RouteTiming.seconds(distance: distance, speedMPH: session.speedMPH)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Speed") {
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

                Section("Route estimate") {
                    if path.count >= 2, distance > 0 {
                        LabeledContent("Distance", value: RouteTiming.distanceText(distance))
                        LabeledContent("Travel time", value: RouteTiming.durationText(duration))
                        LabeledContent("Arrive if started now") {
                            Text(Date().addingTimeInterval(duration), style: .time)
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

                Section("Road route") {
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
                    .disabled(path.count < 2 || distance == 0 || isRouting || session.routePlaybackActive || session.isBusy)
                    Button(action: onImportGPX) {
                        Label("Import GPX", systemImage: "square.and.arrow.down")
                    }
                    Button(action: onExportGPX) {
                        Label("Export GPX", systemImage: "square.and.arrow.up")
                    }
                }

                Section {
                    Text("Travel mode selects roads or footpaths. Target speed applies during playback and at full joystick movement. Turn on speed variation for changes of up to 10%.")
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
                        scheduleSaved = session.scheduleRoute(path, name: scheduledName, startsAt: scheduledAt)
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
