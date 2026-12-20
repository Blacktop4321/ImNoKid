import MapKit
import SwiftUI

struct RoadEditorView: View {
    let points: [RoutePoint]
    let baseHints: RouteSpeedHints
    @Binding var edits: RoadEdits
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        let geometry = RouteGeometry(points)
        NavigationStack {
            Group {
                if let total = geometry.cumulative.last, total > 0, points.allSatisfy(\.isValid) {
                    RoadEditor(geometry: geometry, total: total, coordinates: points.map(\.mapCoordinate),
                               hints: edits.applying(to: baseHints, points: points), edits: $edits)
                } else {
                    ContentUnavailableView("Build a route first", systemImage: "road.lanes")
                }
            }
            .navigationTitle("Edit roads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { edits.undo() } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(edits.isEmpty)
                    Button("Reset") { confirmReset = true }
                        .disabled(edits.isEmpty)
                        .confirmationDialog("Remove all manual road edits for this route?",
                                            isPresented: $confirmReset, titleVisibility: .visible) {
                            Button("Reset road edits", role: .destructive) { edits = RoadEdits() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private extension RoutePoint {
    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Keep slider updates separate from preparing the route and applying edits.
private struct RoadEditor: View {
    let geometry: RouteGeometry
    let total: Double
    let coordinates: [CLLocationCoordinate2D]
    let hints: RouteSpeedHints
    @Binding var edits: RoadEdits
    @State private var position: MapCameraPosition = .automatic
    @State private var distance = 0.0
    @State private var editingStops = false
    @State private var start: Int?
    @State private var limit = 35

    private var controls: [RouteStop] { (hints.stops ?? []).filter { $0.kind != .recordedStop } }

    private var selectedLimit: String {
        guard let index = geometry.segment(at: distance), let limits = hints.speedLimitMPH,
              limits.indices.contains(index), let mph = limits[index] else { return "Unknown" }
        return "\(mph.formatted(.number.precision(.fractionLength(0...1)))) mph"
    }

    private var stretch: Range<Int>? {
        guard let start, distance > geometry.cumulative[start] else { return nil }
        return start..<geometry.upperIndex(distance)
    }

    private func mileage(_ meters: Double) -> String {
        String(format: "%.3f mi", meters / RouteTiming.metersPerMile)
    }

    var body: some View {
        GeometryReader { size in
            VStack(spacing: 0) {
                routeMap
                    .frame(height: size.size.height * 0.36)
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent("Posted limit", value: selectedLimit)
                            positionSlider
                            Text("\(mileage(distance)) of \(mileage(total))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Picker("Edit", selection: $editingStops) {
                            Text("Speed limit").tag(false)
                            Text("Stops & lights").tag(true)
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("Tap the map or move the slider")
                    }
                    if editingStops {
                        stopSection
                    } else {
                        speedSection
                    }
                }
            }
        }
    }

    private var positionSlider: some View {
        HStack {
            Button {
                distance = geometry.cumulative[geometry.upperIndex(distance) - 1]
            } label: {
                Label("Previous route point", systemImage: "chevron.left")
            }
            .disabled(distance <= 0)
            Slider(value: $distance, in: 0...total)
                .accessibilityLabel("Distance from route start")
                .accessibilityValue(mileage(distance))
            Button {
                distance = geometry.cumulative[geometry.upperIndex(distance.nextUp)]
            } label: {
                Label("Next route point", systemImage: "chevron.right")
            }
            .disabled(distance >= total)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private var routeMap: some View {
        let stops = controls
        return MapReader { proxy in
            Map(position: $position) {
                MapPolyline(coordinates: coordinates).stroke(.blue, lineWidth: 5)
                if !editingStops, let start {
                    if let stretch {
                        MapPolyline(coordinates: Array(coordinates[start...stretch.upperBound]))
                            .stroke(.purple, lineWidth: 7)
                        Marker("B", coordinate: coordinates[stretch.upperBound]).tint(.purple)
                    }
                    Marker("A", coordinate: coordinates[start]).tint(.purple)
                }
                ForEach(stops.indices, id: \.self) { index in
                    let stop = stops[index]
                    if let point = geometry.point(atDistance: stop.distance) {
                        let sign = stop.kind == .stopSign
                        Annotation(sign ? "Stop sign" : "Traffic light", coordinate: point.mapCoordinate) {
                            Image(systemName: sign ? "octagon.fill" : "light.beacon.max")
                                .foregroundStyle(sign ? Color.red : Color.orange)
                                .padding(3).background(.white, in: Circle())
                                .allowsHitTesting(false)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                if let point = geometry.point(atDistance: distance) {
                    Annotation("Selected point", coordinate: point.mapCoordinate) {
                        Circle().stroke(.white, lineWidth: 3)
                            .background(Circle().fill(.black)).frame(width: 18, height: 18)
                            .shadow(radius: 2).allowsHitTesting(false)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .onTapGesture { point in
                guard let tap = proxy.convert(point, from: .local),
                      let snapped = geometry.distance(nearestTo: RoutePoint(
                        latitude: tap.latitude, longitude: tap.longitude)) else { return }
                distance = snapped
            }
            .overlay(alignment: .topTrailing) {
                Button { position = .automatic } label: {
                    Label("Show full route", systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly).padding(12).background(.regularMaterial, in: Circle())
                }
                .padding(8)
            }
        }
    }

    private var speedSection: some View {
        Section {
            Stepper(value: $limit, in: 1...Int(MovementSpeed.mphRange.upperBound)) {
                Menu {
                    ForEach(1...18, id: \.self) { n in
                        Button("\(n * 5) mph") { limit = n * 5 }
                    }
                } label: {
                    Label("\(limit) mph", systemImage: "chevron.down.circle")
                }
            }
            if let start {
                Button("Clear A at \(mileage(geometry.cumulative[start]))") { self.start = nil }
                if let stretch {
                    Button("Apply \(limit) mph to B at \(mileage(geometry.cumulative[stretch.upperBound]))") {
                        applyLimit(to: stretch)
                    }
                } else {
                    Text("Move forward to choose the end of the stretch.").foregroundStyle(.secondary)
                }
                Button("Apply \(limit) mph to route end") { applyLimit(to: start..<(coordinates.count - 1)) }
            } else {
                Button("Mark start (A) here") { start = geometry.segment(at: distance) }
            }
        } header: {
            Text("New speed limit")
        } footer: {
            Text("Mark A, then move the dot to choose B. Limits cover whole route segments. Use Road type for playback. Edits apply only to this route.")
        }
    }

    private func applyLimit(to segments: Range<Int>) {
        edits.setLimit(Double(limit), segments: segments)
        start = nil
    }

    @ViewBuilder private var stopSection: some View {
        let stops = controls
        let nearby = RoadEdits.control(near: distance, in: stops)
        Section {
            if let nearby {
                let sign = nearby.kind == .stopSign
                Button(sign ? "Change to traffic light" : "Change to stop sign") {
                    edits.setControl(sign ? .trafficSignal : .stopSign, at: nearby.distance)
                }
                Button(sign ? "Remove stop sign" : "Remove traffic light", role: .destructive) {
                    edits.removeControl(nearby)
                }
            } else if distance > 0 && distance < total {
                Button("Add stop sign") { edits.setControl(.stopSign, at: distance) }
                Button("Add traffic light") { edits.setControl(.trafficSignal, at: distance) }
            } else {
                Text("Choose a point between the start and end.").foregroundStyle(.secondary)
            }
        } header: {
            Text(nearby.map { "Control at \(mileage($0.distance))" } ?? "At the selected point")
        }
        if !stops.isEmpty {
            Section("Stops and lights along the route") {
                ForEach(stops.indices, id: \.self) { index in
                    let stop = stops[index]
                    Button {
                        distance = stop.distance
                        if let point = geometry.point(atDistance: distance) {
                            position = .region(MKCoordinateRegion(center: point.mapCoordinate,
                                                                  latitudinalMeters: 350, longitudinalMeters: 350))
                        }
                    } label: {
                        LabeledContent(stop.kind == .stopSign ? "Stop sign" : "Traffic light",
                                       value: mileage(stop.distance))
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { edits.removeControl(stop) }
                    }
                }
            }
        }
    }
}
