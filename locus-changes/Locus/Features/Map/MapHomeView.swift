import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct MapHomeView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore

    @StateObject private var search = PlaceSearchCompleter()
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var routeStart: CLLocationCoordinate2D?
    @State private var routeEnd: CLLocationCoordinate2D?
    @State private var routeCoords: [CLLocationCoordinate2D] = []
    @State private var loadedFlight: RouteSpeedHints?
    @State private var importedSelection: RouteImport.Selection?
    @State private var historyImport = false
    @State private var pendingImport: RouteImport?
    @State private var importFilter = ""
    @State private var importing = false
    @State private var roadEdits = RoadEdits()
    @AppStorage("locus.stopAtEveryLight") private var stopAtEveryLight = false
    @State private var showSegments = false
    @State private var importError: String?
    @State private var liveDrive: [CLLocationCoordinate2D] = []
    @State private var loadedRecording: RecordedRoute?
    @State private var osmProfile: OSMRouteProfile?
    @State private var osmStatus: String?
    @State private var osmTask: Task<Void, Never>?
    @State private var osmToken: UUID?
    @State private var roadRoutes: [RoadRoute] = []
    @State private var selectedRoadRouteID: UUID?
    @State private var useEstimatedPace = false
    @State private var routeWaypoints: [CLLocationCoordinate2D] = []
    @State private var editWaypoints = false
    @State private var activeRouteRequest: UUID?
    @State private var routeRequest: Task<Void, Never>?
    @State private var isRouting = false

    private var selectedRoadRoute: RoadRoute? {
        roadRoutes.first { $0.id == selectedRoadRouteID }
    }
    @State private var showRouteSheet = false
    @State private var showGPXImporter = false
    @State private var drawnPath: [CLLocationCoordinate2D] = []
    @State private var drawMode = false
    @State private var lastDrawingPoint: CGPoint?
    @State private var pinSelected = false
    @State private var isDraggingPin = false
    @State private var suppressNextMapTap = false
    /// Set when the pin comes from search / a named place so starring keeps the title.
    @State private var pinPlaceName: String?

    private var mapStyle: MapStyle {
        switch session.mapStyleIndex {
        case 1: return .hybrid(elevation: .realistic)
        case 2: return .imagery(elevation: .realistic)
        default: return .standard(elevation: .realistic)
        }
    }

    var body: some View {
        let overlay = routeOverlay
        ZStack(alignment: .top) {
            // Keep Map inside the safe layout bounds so MapProxy.convert matches
            // finger position. Ignoring the safe area makes the tiles full-bleed but
            // shifts convert() upward by ~status-bar height.
            MapReader { proxy in
                Map(position: $position, interactionModes: drawMode ? [] : .all) {
                    UserAnnotation()

                    if let pin = session.pin, !drawMode && !editWaypoints {
                        Annotation("", coordinate: pin, anchor: .bottom) {
                            MapDropPin(
                                selected: pinSelected,
                                isDragging: isDraggingPin,
                                onSelect: {
                                    searchFocused = false
                                    suppressNextMapTap = true
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                        pinSelected.toggle()
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        suppressNextMapTap = false
                                    }
                                },
                                onRemove: {
                                    suppressNextMapTap = true
                                    withAnimation {
                                        session.pin = nil
                                        pinSelected = false
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        suppressNextMapTap = false
                                    }
                                },
                                onDragBegan: {
                                    searchFocused = false
                                    suppressNextMapTap = true
                                    pinSelected = false
                                    isDraggingPin = true
                                },
                                onDragMoved: { globalPoint in
                                    if let coord = proxy.convert(globalPoint, from: .global) {
                                        session.pin = coord
                                    }
                                },
                                onDragEnded: {
                                    isDraggingPin = false
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                        suppressNextMapTap = false
                                    }
                                }
                            )
                        }
                    }
                    if let sim = session.simulated {
                        Annotation("Spoof", coordinate: sim) {
                            ZStack {
                                Circle().fill(LocusTheme.accent.opacity(0.25)).frame(width: 44, height: 44)
                                Circle().fill(LocusTheme.accent).frame(width: 14, height: 14)
                                    .overlay(Circle().stroke(.white, lineWidth: 2))
                            }
                        }
                    }
                    if !session.routePlaybackActive {
                        ForEach(roadRoutes) { route in
                            if route.id != selectedRoadRouteID {
                                MapPolyline(coordinates: route.coordinates)
                                    .stroke(.gray.opacity(0.75), lineWidth: 4)
                            }
                        }
                    }
                    ForEach(routeWaypoints.indices, id: \.self) { index in
                        Annotation("Via \(index + 1)", coordinate: routeWaypoints[index]) {
                            Text("\(index + 1)")
                                .font(.caption.bold())
                                .padding(7)
                                .background(.regularMaterial, in: Circle())
                                .allowsHitTesting(false)
                        }
                    }
                    ForEach(overlay.lines) { line in
                        MapPolyline(coordinates: line.coordinates)
                            .stroke(line.color, lineWidth: 5)
                    }
                    ForEach(overlay.markers) { marker in
                        Annotation(marker.title, coordinate: marker.coordinate) {
                            Image(systemName: marker.symbol)
                                .foregroundStyle(marker.color)
                                .background(Circle().fill(.white))
                        }
                        .annotationTitles(.hidden)
                    }
                    if liveDrive.count > 1 {
                        MapPolyline(coordinates: liveDrive).stroke(.purple, lineWidth: 4)
                    }
                    if drawnPath.count > 1 {
                        MapPolyline(coordinates: drawnPath)
                            .stroke(LocusTheme.accentSecondary, style: StrokeStyle(lineWidth: 4, dash: [6, 4]))
                    }
                }
                .mapStyle(mapStyle)
                .mapControlVisibility(.hidden)
                .onTapGesture { point in
                    searchFocused = false
                    guard !suppressNextMapTap, !isDraggingPin else { return }
                    pinSelected = false
                    placePin(at: point, proxy: proxy)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { drag in
                            if lastDrawingPoint == nil {
                                placePin(at: drag.startLocation, proxy: proxy)
                                lastDrawingPoint = drag.startLocation
                            }
                            if let last = lastDrawingPoint,
                               hypot(drag.location.x - last.x, drag.location.y - last.y) >= 8 {
                                placePin(at: drag.location, proxy: proxy)
                                lastDrawingPoint = drag.location
                            }
                        }
                        .onEnded { drag in
                            if let last = lastDrawingPoint, last != drag.location {
                                placePin(at: drag.location, proxy: proxy)
                            }
                            lastDrawingPoint = nil
                        },
                    including: drawMode ? .all : .none
                )
            }
            .background(Color.black.ignoresSafeArea())

            topChrome
        }
        .onAppear {
            session.startLocationUpdates()
        }
        .onChange(of: session.travelMode) { _, mode in
            if loadedFlight != nil || activeRouteRequest != nil || !roadRoutes.isEmpty { clearRoadOptions() }
            if mode == .fly {
                routeStart = nil
                routeEnd = nil
                resetLoadedRoute()
                routeWaypoints.removeAll()
                editWaypoints = false
                showRouteSheet = !session.routePlaybackActive
            }
            refreshRoadData()
        }
        .onChange(of: roadEdits) { _, edits in
            if edits.hasSpeedEdits { session.routeSpeedSource = .roadType }
        }
        .onChange(of: session.useOSMRoadData) { _, _ in refreshRoadData() }
        .onChange(of: session.pin?.latitude) { _, newValue in
            if newValue == nil { pinSelected = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .locusImportGPX)) { note in
            guard let url = note.object as? URL else { return }
            importGPX(url)
        }
        .onReceive(session.recorder.$liveCoordinates) { liveDrive = $0 }
        .sheet(isPresented: $showRouteSheet) { routePlanner }
    }

    private var plannedPath: [CLLocationCoordinate2D] {
        routeCoords.isEmpty && session.travelMode != .fly ? drawnPath : routeCoords
    }

    private var routePlanner: some View {
        RoutePlannerSheet(
            start: Binding(get: { routeStart }, set: { routeStart = $0; clearRoadOptions() }),
            end: Binding(get: { routeEnd }, set: { routeEnd = $0; clearRoadOptions() }),
            isRouting: $isRouting,
            path: plannedPath,
            hints: currentHints,
            isFlight: loadedFlight != nil,
            osmStatus: osmStatus,
            roadLookupRunning: osmTask != nil,
            baseHints: baseHints,
            roadEdits: $roadEdits,
            stopAtEveryLight: $stopAtEveryLight,
            canEditRoad: loadedRecording == nil && routeCoords.count > 1,
            skipLookup: historyImport || loadedRecording != nil,
            onRefresh: { refreshRoadData(keepPrevious: true) },
            importing: importing,
            importedTitle: importedSelection?.title,
            onLoadRecording: loadRecording,
            imported: importedSelection?.recording,
            roadRoutes: roadRoutes,
            useEstimatedPace: $useEstimatedPace,
            onApplyMapPace: applyMapPace,
            drawnPointCount: drawnPath.count,
            selectedRoadRoute: selectedRoadRoute,
            waypointCount: routeWaypoints.count,
            onSelectRoute: selectRoadRoute,
            onEditWaypoints: {
                editWaypoints = true
                drawMode = false
                showRouteSheet = false
                if let route = selectedRoadRoute { frameRoute(route.coordinates) }
            },
            onClearWaypoints: {
                routeWaypoints.removeAll()
                clearRoadOptions()
                buildRoadRoute()
            },
            onBuild: buildRoadRoute,
            onPlay: playRoute,
            onImportGPX: { showGPXImporter = true },
            onExportGPX: exportGPX,
            onUseDrawn: {
                useDrawnPath()
            }
        )
        .presentationDetents([.medium, .large])
        .fileImporter(isPresented: $showGPXImporter, allowedContentTypes: [.json, .commaSeparatedText, .xml, .data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                importGPX(url)
            } else if case .failure(let error) = result {
                importError = error.localizedDescription
            }
        }
        .interactiveDismissDisabled(importing)
        .sheet(isPresented: $showSegments, onDismiss: { pendingImport = nil }) {
            segmentPicker
        }
        .alert("Route import", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(importError ?? "") }
    }

    private var segmentPicker: some View {
        let tracks = pendingImport?.tracks ?? []
        let results = importFilter.isEmpty ? tracks : tracks.filter { $0.title.localizedCaseInsensitiveContains(importFilter) }
        return NavigationStack {
            List {
                Section {
                    ForEach(results) { track in
                        Button(track.title) {
                            guard let file = pendingImport else { return }
                            showSegments = false
                            selectTrack(track, in: file)
                        }
                    }
                } footer: {
                    Text("Choose one continuous section. Separate trips and segments stay apart.")
                }
            }
            .searchable(text: $importFilter, prompt: "Filter by date or title")
            .navigationTitle("Choose a trip or segment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showSegments = false }
                }
            }
        }
    }

    private func placePin(at point: CGPoint, proxy: MapProxy) {
        guard let coord = proxy.convert(point, from: .local) else { return }
        if editWaypoints {
            guard routeWaypoints.count < 8 else {
                session.lastError = "Use up to 8 via points. Undo the last point to add another."
                return
            }
            routeWaypoints.append(coord)
            clearRoadOptions()
        } else if drawMode {
            drawnPath.append(coord)
        } else {
            session.pin = coord
            pinPlaceName = nil
            pinSelected = false
        }
    }

    private var currentHints: RouteSpeedHints {
        var hints = baseHints
        guard session.travelMode == .drive, loadedRecording == nil, loadedFlight == nil else { return hints }
        if !roadEdits.isEmpty {
            hints = roadEdits.applying(to: hints, points: routeCoords.map {
                RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
            })
        }
        return stopAtEveryLight ? hints.stoppingAtEveryLight() : hints
    }

    private var baseHints: RouteSpeedHints {
        guard !routeCoords.isEmpty else { return .none }
        let count = routeCoords.count - 1
        if let loadedFlight { return loadedFlight }
        if let loadedRecording, selectedRoadRoute == nil {
            return RouteSpeedHints(recordedMPH: loadedRecording.segmentMPH, stops: loadedRecording.stops,
                                   altitudes: loadedRecording.altitudes).validated(segmentCount: count)
        }
        var hints = OSMRouteMatcher.merge(profile: osmProfile, mapKitClasses: selectedRoadRoute?.roadClasses,
                                          segmentCount: count)
        hints.altitudes = importedSelection?.elevations
        return hints.validated(segmentCount: count)
    }

    private func clearRoadData() {
        osmTask?.cancel()
        osmTask = nil
        osmToken = nil
        osmProfile = nil
        osmStatus = nil
    }

    private func refreshRoadData(keepPrevious: Bool = false) {
        let fallback = keepPrevious ? osmProfile : nil
        clearRoadData()
        guard session.travelMode == .drive, session.useOSMRoadData, !historyImport,
              loadedFlight == nil, loadedRecording == nil, routeCoords.count >= 2 else { return }
        osmProfile = fallback
        let token = UUID()
        osmToken = token
        osmStatus = "Loading OpenStreetMap road data…"
        let points = routeCoords.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        osmTask = Task { @MainActor in
            defer {
                if osmToken == token { osmTask = nil }
            }
            do {
                let profile = try await OverpassClient.profile(route: points)
                guard !Task.isCancelled, osmToken == token else { return }
                guard profile.matchedFraction > 0 || !profile.stops.isEmpty else {
                    osmStatus = fallback == nil ? "No OpenStreetMap roads matched this route."
                        : "The refresh found no roads. Keeping the previous match."
                    return
                }
                osmProfile = profile
                let matched = Int((profile.matchedFraction * 100).rounded())
                let percent = Int((profile.limitFraction * 100).rounded())
                let lights = profile.stops.filter { $0.kind == .trafficSignal }.count
                let signs = profile.stops.count - lights
                let lightText = lights == 1 ? "1 traffic light" : "\(lights) traffic lights"
                let signText = signs == 1 ? "1 stop sign" : "\(signs) stop signs"
                osmStatus = "\(matched)% road match · \(percent)% mapped limits · \(lightText) · \(signText)"
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, osmToken == token else { return }
                let suffix = fallback == nil ? "" : " Keeping the previous match."
                osmStatus = "Road lookup failed. \(error.localizedDescription)\(suffix)"
            }
        }
    }

    private func resetLoadedRoute() {
        clearRoadOptions()
        roadEdits = RoadEdits()
        loadedFlight = nil
        loadedRecording = nil
        importedSelection = nil
        historyImport = false
        routeCoords.removeAll()
    }

    private func loadRecording(_ route: RecordedRoute) {
        if session.travelMode == .fly { session.travelMode = .drive }
        resetLoadedRoute()
        routeWaypoints.removeAll()
        useEstimatedPace = false
        routeCoords = route.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        loadedRecording = route
        session.routeSpeedSource = .recorded
        frameRoute(routeCoords)
    }

    private var visibleRoute: [CLLocationCoordinate2D] {
        session.routePlaybackActive ? session.activeRouteCoordinates : routeCoords
    }

    private struct LineRun: Identifiable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
    }

    private struct StopMarker: Identifiable {
        let id: Int
        let coordinate: CLLocationCoordinate2D
        let title: String
        let symbol: String
        let color: Color
    }

    private var routeOverlay: (lines: [LineRun], markers: [StopMarker]) {
        let path = visibleRoute
        guard path.count > 1 else { return ([], []) }
        let hints = session.routePlaybackActive ? session.activeRouteHints : currentHints
        var markers: [StopMarker] = []
        if let stops = hints.stops, !stops.isEmpty {
            let geometry = RouteGeometry(path.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) })
            for (i, stop) in stops.enumerated() {
                guard let point = geometry.point(atDistance: stop.distance) else { continue }
                let coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
                let style: (String, String, Color)
                switch stop.kind {
                case .trafficSignal: style = ("Traffic light", "light.beacon.max", .orange)
                case .stopSign: style = ("Stop sign", "octagon.fill", .red)
                case .recordedStop: style = ("Recorded stop", "pause.circle.fill", .indigo)
                }
                markers.append(StopMarker(id: i, coordinate: coordinate, title: style.0, symbol: style.1, color: style.2))
            }
        }
        let single = [LineRun(id: 0, coordinates: path, color: LocusTheme.accent)]
        guard !(session.routePlaybackActive ? session.isFlightActive : loadedFlight != nil),
              hints.recordedMPH != nil || hints.speedLimitMPH != nil || hints.roadClasses != nil else {
            return (single, markers)
        }
        var lines: [LineRun] = []
        let colors: [Color] = [.green, .blue, .orange, .red]
        var start = 0, previous = -1
        for i in 0..<(path.count - 1) {
            let mph = SegmentSpeeds.mph(segment: i, source: session.routeSpeedSource, hints: hints,
                                        roadMPH: session.roadMPH, targetMPH: session.speedMPH)
            let bucket = mph < 30 ? 0 : mph < 45 ? 1 : mph < 60 ? 2 : 3
            if i > 0 && previous != bucket {
                lines.append(LineRun(id: start, coordinates: Array(path[start...i]), color: colors[previous]))
                if lines.count >= 300 { return (single, markers) }
                start = i
            }
            previous = bucket
        }
        lines.append(LineRun(id: start, coordinates: Array(path[start...]), color: colors[previous]))
        return (lines, markers)
    }

    private var topChrome: some View {
        VStack(spacing: 10) {
            StatusBarView()

            if session.routePlaybackActive { RouteProgressCard() }

            searchBar

            if !searchText.isEmpty && !search.results.isEmpty {
                searchResults
            }

            HStack(alignment: .center, spacing: 10) {
                mapChromeButtons
                Spacer(minLength: 0)
                locateButton
            }

            if editWaypoints || drawMode {
                mapEditingControls
            } else if roadRoutes.count > 1 && !session.routePlaybackActive {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(roadRoutes.indices, id: \.self) { index in
                            let route = roadRoutes[index]
                            Button {
                                selectRoadRoute(route)
                            } label: {
                                Label("Route \(index + 1) · \(RouteTiming.durationText(route.expectedTravelTime))",
                                      systemImage: route.id == selectedRoadRouteID ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
        .safeAreaPadding(.top, 8)
    }

    private var mapEditingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(editWaypoints
                 ? "Tap the road just after the turn you want. Add points in travel order."
                 : "Tap or drag on the map to draw your path.")
                .font(.footnote)
            HStack {
                Button("Undo") {
                    if editWaypoints {
                        if !routeWaypoints.isEmpty { routeWaypoints.removeLast() }
                        clearRoadOptions()
                    } else if !drawnPath.isEmpty {
                        drawnPath.removeLast()
                    }
                }
                .disabled(editWaypoints ? routeWaypoints.isEmpty : drawnPath.isEmpty)
                Spacer()
                if editWaypoints {
                    Button("Rebuild route") {
                        editWaypoints = false
                        buildRoadRoute()
                    }
                } else {
                    Button("Use drawn path") { useDrawnPath() }
                        .disabled(drawnPath.count < 2)
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search places", text: $searchText)
                .textInputAutocapitalization(.words)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit {
                    searchFocused = false
                }
                .onChange(of: searchText) { _, value in
                    search.query = value
                }
            if searchFocused || !searchText.isEmpty {
                Button {
                    searchText = ""
                    search.query = ""
                    searchFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear and dismiss keyboard")
            }
            if searchFocused {
                Button("Done") {
                    searchFocused = false
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(LocusTheme.accent)
            }
        }
        .padding(12)
        .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var searchResults: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(search.results.prefix(5), id: \.self) { item in
                Button {
                    select(completion: item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().opacity(0.3)
            }
        }
        .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var mapChromeButtons: some View {
        HStack(spacing: 4) {
            chromeIconButton("square.3.layers.3d") {
                session.mapStyleIndex = (session.mapStyleIndex + 1) % 3
            }
            chromeIconButton("point.topleft.down.to.point.bottomright.curvepath") {
                showRouteSheet = true
            }
            chromeIconButton(drawMode ? "pencil.tip.crop.circle.badge.minus" : "pencil.tip.crop.circle") {
                editWaypoints = false
                lastDrawingPoint = nil
                drawMode.toggle()
            }
            .foregroundStyle(drawMode ? LocusTheme.accentSecondary : .primary)

            if session.pin != nil {
                chromeIconButton("star.circle") {
                    if let pin = session.pin {
                        let name = session.suggestedFavoriteName(for: pin, fallback: pinPlaceName)
                        session.addFavorite(name: name, coordinate: pin)
                    }
                }
            }
        }
        .padding(6)
        .locusGlass(.clear, in: Capsule())
        .contentShape(Capsule())
    }

    private var locateButton: some View {
        Button {
            searchFocused = false
            goToCurrentLocation()
        } label: {
            Image(systemName: "location.fill")
                .font(.body.weight(.semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .locusGlass(.interactive, in: Circle())
        .foregroundStyle(.primary)
        .contentShape(Circle())
        .accessibilityLabel("Current location")
    }

    /// Centers on the spoofed fix while spoofing, otherwise the real GPS —
    /// never the leftover teleport pin (`.automatic` would frame that marker).
    private func goToCurrentLocation() {
        let meters: CLLocationDistance = 900
        withAnimation(.easeInOut(duration: 0.35)) {
            if session.needsStop, let sim = session.simulated {
                position = .region(MKCoordinateRegion(
                    center: sim,
                    latitudinalMeters: meters,
                    longitudinalMeters: meters
                ))
            } else if let real = session.realCoordinate {
                position = .region(MKCoordinateRegion(
                    center: real,
                    latitudinalMeters: meters,
                    longitudinalMeters: meters
                ))
            } else {
                position = .userLocation(
                    followsHeading: false,
                    fallback: .region(MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090),
                        latitudinalMeters: 2000,
                        longitudinalMeters: 2000
                    ))
                )
            }
        }
    }

    private func chromeIconButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private func select(completion: MKLocalSearchCompletion) {
        Task {
            let request = MKLocalSearch.Request(completion: completion)
            if let response = try? await MKLocalSearch(request: request).start(),
               let item = response.mapItems.first {
                let coord = item.placemark.coordinate
                let title = item.name ?? completion.title
                await MainActor.run {
                    session.pin = coord
                    pinPlaceName = title
                    position = .region(MKCoordinateRegion(center: coord, latitudinalMeters: 1200, longitudinalMeters: 1200))
                    searchText = ""
                    search.query = ""
                    searchFocused = false
                    session.addFavorite(name: title, coordinate: coord)
                    session.pushNamedRecent(name: title, coordinate: coord)
                }
            }
        }
    }

    private func clearRoadOptions() {
        clearRoadData()
        routeRequest?.cancel()
        routeRequest = nil
        activeRouteRequest = nil
        isRouting = false
        if loadedFlight != nil || !roadRoutes.isEmpty {
            roadEdits = RoadEdits()
            loadedFlight = nil
            routeCoords.removeAll()
        }
        roadRoutes.removeAll()
        selectedRoadRouteID = nil
    }

    private func buildRoadRoute() {
        guard let start = routeStart ?? session.simulated ?? session.realCoordinate ?? session.pin,
              let end = routeEnd else {
            session.lastError = "Set a route start and end."
            return
        }
        resetLoadedRoute()
        routeStart = start
        if session.travelMode == .fly {
            routeWaypoints.removeAll()
            guard let flight = FlightPlan.build(
                from: RoutePoint(latitude: start.latitude, longitude: start.longitude),
                to: RoutePoint(latitude: end.latitude, longitude: end.longitude)
            ) else {
                session.lastError = "Choose flight endpoints at least 1 km apart."
                return
            }
            routeCoords = flight.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            loadedFlight = RouteSpeedHints(recordedMPH: flight.segmentMPH, altitudes: flight.altitudes)
            frameRoute(routeCoords)
            return
        }
        let request = UUID()
        activeRouteRequest = request
        let waypoints = routeWaypoints
        let mode = session.travelMode
        isRouting = true
        routeRequest = Task { @MainActor in
            defer {
                if activeRouteRequest == request {
                    activeRouteRequest = nil
                    routeRequest = nil
                    isRouting = false
                }
            }
            do {
                let options = try await RouteBuilder.roadRoutes(from: start, through: waypoints, to: end, mode: mode)
                guard !Task.isCancelled, activeRouteRequest == request, let first = options.first else { return }
                roadRoutes = options
                selectRoadRoute(first)
            } catch {
                guard !Task.isCancelled, activeRouteRequest == request else { return }
                session.lastError = error.localizedDescription
            }
        }
    }

    private func selectRoadRoute(_ route: RoadRoute) {
        guard selectedRoadRouteID != route.id else { return }
        roadEdits = RoadEdits()
        selectedRoadRouteID = route.id
        routeCoords = route.coordinates
        applyMapPace()
        frameRoute(route.coordinates)
        refreshRoadData()
    }

    private func applyMapPace() {
        guard useEstimatedPace, let pace = selectedRoadRoute?.estimatedSpeedMPH else { return }
        session.speedMPH = pace
        session.speedVariationEnabled = false
    }

    private func frameRoute(_ path: [CLLocationCoordinate2D]) {
        guard let first = path.first else { return }
        var rect = MKPolyline(coordinates: path, count: path.count).boundingMapRect
        // Wrap the map at the date line instead of zooming out to the whole world.
        if rect.width > MKMapRect.world.width / 2 {
            let anchor = MKMapPoint(first).x
            let xs = path.map { anchor + (MKMapPoint($0).x - anchor).remainder(dividingBy: MKMapRect.world.width) }
            if let lo = xs.min(), let hi = xs.max(), hi - lo < rect.width {
                rect = MKMapRect(x: lo, y: rect.minY, width: hi - lo, height: rect.height)
            }
        }
        let horizontalPadding = max(rect.width * 0.2, 1_000)
        let verticalPadding = max(rect.height * 0.35, 1_500)
        position = .rect(rect.insetBy(dx: -horizontalPadding, dy: -verticalPadding))
    }

    private func useDrawnPath() {
        guard drawnPath.count >= 2 else { return }
        if session.travelMode == .fly { session.travelMode = .drive }
        resetLoadedRoute()
        routeWaypoints.removeAll()
        useEstimatedPace = false
        routeCoords = RouteBuilder.sample(coordinates: drawnPath, every: 10)
        drawnPath.removeAll()
        drawMode = false
        refreshRoadData()
    }

    private func playRoute() {
        let path = plannedPath
        guard path.count >= 2, session.travelMode != .fly || loadedFlight != nil else {
            session.lastError = "Build or draw a route first."
            return
        }
        showRouteSheet = false
        session.followRoute(path, pairing: pairing, hints: currentHints)
    }

    private func importGPX(_ url: URL) {
        guard !session.routePlaybackActive else {
            session.lastError = "End the current route before importing another one."
            return
        }
        guard !importing, !showSegments else { return }
        showRouteSheet = true
        importing = true
        importError = nil
        Task { @MainActor in
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try RouteImport.read(url)
                }.value
                if file.tracks.count == 1, let track = file.tracks.first {
                    selectTrack(track, in: file)
                } else {
                    pendingImport = file
                    importFilter = ""
                    importing = false
                    showSegments = true
                }
            } catch {
                importing = false
                importError = error.localizedDescription
            }
        }
    }

    private func selectTrack(_ track: GPXTrack, in file: RouteImport) {
        importing = true
        Task { @MainActor in
            let selection = await Task.detached(priority: .userInitiated) { file.prepare(track) }.value
            importing = false
            guard !session.routePlaybackActive else {
                importError = "End the current route before importing."
                return
            }
            if file.isHistory || session.travelMode == .fly { session.travelMode = .drive }
            if let recording = selection.recording {
                loadRecording(recording)
                importedSelection = selection
                historyImport = file.isHistory
                return
            }
            resetLoadedRoute()
            routeWaypoints.removeAll()
            useEstimatedPace = false
            historyImport = file.isHistory
            importedSelection = selection
            routeCoords = selection.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            session.pin = routeCoords.first
            frameRoute(routeCoords)
            refreshRoadData()
        }
    }

    private func exportGPX() {
        let path = plannedPath
        guard !path.isEmpty else {
            session.lastError = "Nothing to export."
            return
        }
        let points = path.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        let gpx: String
        if let importedSelection {
            gpx = GPXCodec.export(importedSelection.track.samples, name: importedSelection.title)
        } else {
            gpx = GPXCodec.export(points, name: loadedRecording?.name ?? "RimoSpoof Route",
                                  hints: routeCoords.isEmpty ? .none : currentHints,
                                  start: loadedRecording?.recordedAt ?? Date(),
                                  timestamps: loadedRecording?.timestamps, elevations: loadedRecording?.elevations)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RimoSpoof-Route.gpx")
        do {
            try gpx.data(using: .utf8)?.write(to: url)
            let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let root = scene.keyWindow?.rootViewController {
                var presenter = root
                while let presented = presenter.presentedViewController { presenter = presented }
                if let popover = av.popoverPresentationController {
                    popover.sourceView = presenter.view
                    popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY,
                                                width: 1, height: 1)
                }
                presenter.present(av, animated: true)
            }
        } catch {
            session.lastError = error.localizedDescription
        }
    }
}

private extension UIWindowScene {
    var keyWindow: UIWindow? { windows.first { $0.isKeyWindow } }
}

@MainActor
final class PlaceSearchCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    var query: String = "" {
        didSet {
            completer.queryFragment = query
        }
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let items = completer.results
        Task { @MainActor in self.results = items }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.results = [] }
    }
}
