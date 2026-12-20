import CoreLocation
import Foundation
import MapKit
import UIKit
import UserNotifications

enum TravelMode: String, CaseIterable, Identifiable {
    case walk, run, cycle, drive, fly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "Walk"
        case .run: return "Run"
        case .cycle: return "Cycle"
        case .drive: return "Drive"
        case .fly: return "Fly"
        }
    }

    var icon: String {
        switch self {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "bicycle"
        case .drive: return "car.fill"
        case .fly: return "airplane"
        }
    }

    /// Base meters per second before natural variation.
    var baseSpeed: CLLocationSpeed {
        switch self {
        case .walk: return 1.4
        case .run: return 3.3
        case .cycle: return 6.5
        case .drive: return 13.4
        case .fly: return 230
        }
    }

    var mkTransportType: MKDirectionsTransportType {
        switch self {
        case .walk, .run: return .walking
        case .cycle: return .cycling
        case .drive: return .automobile
        case .fly: return .automobile
        }
    }
}

enum SpoofStatus: Equatable {
    case idle
    case connecting
    case active
    case reconnecting
    case dropped(String)
    case clearing
    case clearFailed(String)

    var label: String {
        switch self {
        case .idle: return "Not Spoofing"
        case .connecting: return "Starting…"
        case .active: return "Spoofing"
        case .reconnecting: return "Reconnecting…"
        case .dropped: return "Interrupted"
        case .clearing: return "Clearing…"
        case .clearFailed: return "Clear unconfirmed"
        }
    }

    var isDropped: Bool {
        if case .dropped = self { return true }
        return false
    }
}

@MainActor
final class SpoofSession: ObservableObject {
    let recorder: RouteRecorder
    @Published var realisticGPS = UserDefaults.standard.bool(forKey: "locus.realisticGPS") {
        didSet { UserDefaults.standard.set(realisticGPS, forKey: "locus.realisticGPS") }
    }
    private var jitter = GPSJitter()
    @Published private(set) var lastAltitude: Double?
    @Published private(set) var lastSentAt: Date?
    @Published private(set) var lastClearedAt: Date?
    @Published private(set) var routeInterrupted = false
    private var clearTask: Task<Void, Never>?
    private static let clearKey = "locus.pendingClearEngine"
    var clearPending: Bool {
        if case .clearFailed = status { return true }
        return status == .clearing
    }

    var needsStop: Bool { clearPending || simulated != nil || isSpoofing || status == .connecting }
    private var warnedAboutHelper = false
    private var routeCaps: [Double] = []
    private let engineQueue = DispatchQueue(label: "locus.session.sends", qos: .userInitiated)
    private var sendInFlight = false
    private var pendingSends = 0
    private var sendRevision = 0
    private weak var currentPairing: PairingStore?

    @Published private(set) var activeRouteHints = RouteSpeedHints.none
    @Published var useOSMRoadData: Bool = UserDefaults.standard.object(forKey: "locus.useOSMRoadData") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useOSMRoadData, forKey: "locus.useOSMRoadData") }
    }
    private var holdingRouteStop = false
    @Published var routeSpeedSource: RouteSpeedSource = RouteSpeedSource(
        rawValue: UserDefaults.standard.string(forKey: "locus.routeSpeedSource") ?? ""
    ) ?? .roadType {
        didSet {
            UserDefaults.standard.set(routeSpeedSource.rawValue, forKey: "locus.routeSpeedSource")
            if oldValue != routeSpeedSource { refreshCurveCaps() }
        }
    }
    @Published private(set) var roadSpeedMPH: [RoadClass: Double] = {
        let saved = UserDefaults.standard.dictionary(forKey: "locus.roadSpeedMPH") as? [String: Double]
        return Dictionary(uniqueKeysWithValues: RoadClass.allCases.map { road in
            (road, MovementSpeed.normalizedMPH(saved?[road.rawValue] ?? road.defaultMPH))
        })
    }() {
        didSet { UserDefaults.standard.set(roadSpeedSettings, forKey: "locus.roadSpeedMPH") }
    }
    private var roadSpeedSettings: [String: Double] {
        Dictionary(uniqueKeysWithValues: roadSpeedMPH.map { ($0.key.rawValue, $0.value) })
    }
    private var routeLengths: [Double] = []
    private var routeSegment = 0
    private var routeSegmentDistance = 0.0

    @Published var status: SpoofStatus = .idle
    @Published var pin: CLLocationCoordinate2D?
    @Published var simulated: CLLocationCoordinate2D?
    @Published var travelMode: TravelMode = .walk {
        didSet {
            if oldValue != travelMode {
                customSpeedMPH = nil
                refreshCurveCaps()
            }
        }
    }
    @Published private var customSpeedMPH: Double? = nil
    @Published var speedVariationEnabled = false
    @Published var mapStyleIndex: Int = 0
    @Published var lastError: String?
    @Published var isBusy = false
    @Published var joystickActive = false
    @Published private(set) var routePlaybackActive = false
    @Published private(set) var isFlightActive = false
    @Published private var lastFlightMPH = 0.0
    // Profile speed is visible even in Coordinates mode, where lastSentSpeed stays zero.
    var currentFlightMPH: Double { isFlightActive && !routePaused ? lastFlightMPH : 0 }

    @Published private(set) var routePaused = false
    @Published private(set) var routeTotalDistance = 0.0
    @Published private(set) var routeRemainingDistance = 0.0
    @Published private(set) var activeRouteCoordinates: [CLLocationCoordinate2D] = []
    @Published private(set) var scheduledRoutes: [ScheduledRoute] = []
    @Published private(set) var scheduleNotificationNote: String?
    @Published var injectionMode: InjectionMode = InjectionMode(
        rawValue: UserDefaults.standard.string(forKey: "locus.injectionMode") ?? "coordinates"
    ) ?? .coordinates {
        didSet { UserDefaults.standard.set(injectionMode.rawValue, forKey: "locus.injectionMode") }
    }
    @Published private(set) var lastSentSpeed = 0.0
    @Published private(set) var lastSentCourse = -1.0

    @Published var favorites: [SavedPlace] = []
    @Published var recents: [SavedPlace] = []

    @Published var autoStopMinutes = UserDefaults.standard.integer(forKey: "locus.autoStopMinutes") {
        didSet { UserDefaults.standard.set(autoStopMinutes, forKey: "locus.autoStopMinutes") }
    }
    @Published private(set) var autoStopDeadline: Date?
    private var autoStopTimer: Timer?
    private var resendTimer: Timer?
    private var healthTimer: Timer?
    private var joystickTimer: Timer?
    private var routeTask: Task<Void, Never>?
    private var routeGeneration = UUID()
    private var routeClockResetTime = 0.0
    private var schedulerTimer: Timer?
    private var schedulerForeground = false
    private var joystickLastTick = 0.0
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var joystickVector: CGVector = .zero
    private let locationKeeper = BackgroundKeepAlive()

    private let favoritesKey = "locus.favorites"
    private let recentsKey = "locus.recents"
    private let schedulesKey = "locus.scheduledRoutes"

    init() {
        recorder = RouteRecorder()
        if let raw = UserDefaults.standard.string(forKey: Self.clearKey),
           let engine = InjectionMode(rawValue: raw) {
            injectionMode = engine
            status = .clearFailed("The previous clear was not confirmed. Reconnect and retry.")
        }
        favorites = SavedPlace.load(key: favoritesKey)
        recents = SavedPlace.load(key: recentsKey)
        if let data = UserDefaults.standard.data(forKey: schedulesKey),
           let saved = try? JSONDecoder().decode([ScheduledRoute].self, from: data) {
            scheduledRoutes = Array(saved.filter(\.isValid).prefix(10)).sorted { $0.startsAt < $1.startsAt }
        }
    }

    var isSpoofing: Bool {
        if case .active = status { return true }
        if case .reconnecting = status { return true }
        return false
    }

    var speedMPH: Double {
        get { customSpeedMPH ?? MovementSpeed.normalizedMPH(MovementSpeed.mph(forMetersPerSecond: travelMode.baseSpeed)) }
        set { customSpeedMPH = MovementSpeed.normalizedMPH(newValue) }
    }

    func resetSpeedToPreset() {
        customSpeedMPH = nil
    }

    func startRecording() {
        guard !isBusy, !needsStop, !routePlaybackActive, !joystickActive else {
            recorder.lastError = "Stop simulating first. Recording uses this phone's real GPS."
            return
        }
        recorder.start()
    }

    func roadMPH(_ road: RoadClass) -> Double {
        roadSpeedMPH[road] ?? road.defaultMPH
    }

    func setRoadMPH(_ value: Double, for road: RoadClass) {
        roadSpeedMPH[road] = MovementSpeed.normalizedMPH(value)
    }

    private func plannedMPH(_ index: Int, hints: RouteSpeedHints) -> Double {
        SegmentSpeeds.mph(segment: index, source: routeSpeedSource, hints: hints,
                          roadMPH: roadMPH, targetMPH: speedMPH)
    }

    private func refreshCurveCaps() {
        guard routePlaybackActive, activeRouteCoordinates.count > 1 else { return }
        let points = activeRouteCoordinates.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        routeCaps = curveCaps(points, hints: activeRouteHints)
    }

    private func curveCaps(_ points: [RoutePoint], hints: RouteSpeedHints) -> [Double] {
        guard travelMode != .walk, travelMode != .fly,
              hints.availableSource(routeSpeedSource) != .recorded else {
            return Array(repeating: .infinity, count: points.count - 1)
        }
        return CurveSpeed.caps(points: points)
    }

    private func usesFlightProfile(_ hints: RouteSpeedHints) -> Bool {
        travelMode == .fly && hints.recordedMPH != nil && hints.altitudes != nil
    }

    private func estimate(_ lengths: [Double], hints: RouteSpeedHints, caps: [Double],
                          flight: Bool, segment: Int = 0, traveled: Double = 0) -> TimeInterval {
        let source = flight ? .recorded : routeSpeedSource
        let target = speedMPH
        let speeds = roadSpeedMPH
        var waits = 0.0
        if let stops = hints.stops {
            let position = lengths.prefix(segment).reduce(traveled, +)
            waits = SegmentSpeeds.expectedStopSeconds(stops: stops, after: position == 0 ? -1 : position)
        }
        return waits + SegmentSpeeds.seconds(lengths: lengths, fromSegment: segment, distanceInSegment: traveled) {
            let mph = SegmentSpeeds.mph(segment: $0, source: source, hints: hints,
                              roadMPH: { speeds[$0] ?? $0.defaultMPH }, targetMPH: target)
            return min(mph, MovementSpeed.mph(forMetersPerSecond: caps[$0]))
        }
    }

    var routeSecondsRemaining: TimeInterval {
        estimate(routeLengths, hints: activeRouteHints, caps: routeCaps, flight: isFlightActive,
                 segment: routeSegment, traveled: routeSegmentDistance)
    }

    func estimatedSeconds(for coordinates: [CLLocationCoordinate2D], hints: RouteSpeedHints) -> TimeInterval {
        let points = coordinates.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        guard points.count >= 2 else { return 0 }
        let lengths = RouteTiming.segmentLengths(points)
        let valid = hints.validated(segmentCount: lengths.count)
        return estimate(lengths, hints: valid, caps: curveCaps(points, hints: valid),
                        flight: usesFlightProfile(valid))
    }

    var routeCompletionFraction: Double {
        guard routeTotalDistance > 0 else { return 0 }
        return min(1, max(0, 1 - routeRemainingDistance / routeTotalDistance))
    }

    private func movementSpeedMetersPerSecond() -> Double {
        let speed = MovementSpeed.metersPerSecond(forMPH: speedMPH)
        return speed * (speedVariationEnabled ? Double.random(in: 0.9...1.1) : 1)
    }

    func teleport(to coordinate: CLLocationCoordinate2D, pairing: PairingStore) {
        guard !isBusy, !clearPending, !routeInterrupted else { return }
        guard pairing.hasPairingFile || injectionMode == .nativeSpeed else {
            lastError = "Import an RPPairing file in Settings first."
            return
        }
        cancelRoute()
        stopJoystick()
        pin = coordinate
        let generation = routeGeneration
        Task {
            guard generation == routeGeneration else { return }
            await apply(coordinate, pairing: pairing, markRecent: true)
        }
    }

    @discardableResult
    func stop(pairing: PairingStore) -> Task<Void, Never>? {
        if let clearTask { return clearTask }
        guard needsStop || routePlaybackActive || joystickActive || sendInFlight else { return nil }
        // Persist only the engine. A relaunch must never imply a failed clear succeeded.
        UserDefaults.standard.set(injectionMode.rawValue, forKey: Self.clearKey)
        status = .clearing
        lastError = nil
        autoStopTimer?.invalidate()
        autoStopTimer = nil
        autoStopDeadline = nil
        cancelRoute()
        stopJoystick()
        // Supersede any resting fix scheduled by cancellation before clearing.
        routeGeneration = UUID()
        stopResend()
        stopHealth()
        sendRevision += 1
        let native = injectionMode == .nativeSpeed
        let path = pairing.pairingPath
        let ip = TunnelConfig.targetIP
        isBusy = true
        let task = Task {
            // engineQueue also serializes this clear behind any outstanding set.
            let result: Result<Void, Error> = await performSend {
                native ? NativeSpeedEngine.clear().mapError { $0 as Error }
                       : LocationEngine.clear(pairingPath: path, deviceIP: ip).mapError { $0 as Error }
            }
            clearTask = nil
            isBusy = false
            finishStop(result)
        }
        clearTask = task
        return task
    }

    private func finishStop(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            UserDefaults.standard.removeObject(forKey: Self.clearKey)
            lastClearedAt = Date()
            lastSentAt = nil
            lastError = nil
            lastAltitude = nil
            simulated = nil
            lastSentSpeed = 0
            lastSentCourse = -1
            status = .idle
            endBackground()
            // Keep location updates running so the map puck / locate button
            // can return to the real GPS fix (not the leftover pin).
            locationKeeper.start()
        case .failure(let error):
            let message = "Clear unconfirmed. A simulated location may still be active. Reconnect and tap Retry clear. " + error.localizedDescription
            status = .clearFailed(message)
            lastError = message
            postDropNotification(message)
        }
    }

    private func startAutoStopIfNeeded(pairing: PairingStore) {
        guard autoStopDeadline == nil, autoStopMinutes > 0 else { return }
        let deadline = Date().addingTimeInterval(TimeInterval(autoStopMinutes) * 60)
        autoStopDeadline = deadline
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoStopDeadline == deadline else { return }
                self.stop(pairing: pairing)
            }
        }
        autoStopTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    private func enforceAutoStop(pairing: PairingStore) -> Bool {
        guard let deadline = autoStopDeadline, Date() >= deadline else { return false }
        stop(pairing: pairing)
        return true
    }

    /// Best-known real device coordinate (not the teleport pin).
    var realCoordinate: CLLocationCoordinate2D? {
        locationKeeper.lastKnownCoordinate
    }

    /// Start lightweight GPS updates for the map puck / locate button.
    func startLocationUpdates() {
        locationKeeper.start()
    }

    func startJoystick(pairing: PairingStore) {
        guard !joystickActive, !isBusy, !clearPending, !routeInterrupted else { return }
        guard pairing.hasPairingFile || injectionMode == .nativeSpeed else {
            lastError = "Import an RPPairing file in Settings first."
            return
        }
        let start = simulated ?? pin ?? locationKeeper.lastKnownCoordinate
        guard let start else {
            lastError = "Drop a pin or teleport somewhere before using the joystick."
            return
        }
        cancelRoute()
        let generation = routeGeneration
        Task {
            guard routeGeneration == generation,
                  await apply(start, pairing: pairing, markRecent: false, showBusy: true, moving: true),
                  generation == routeGeneration, !recorder.isRecording else { return }
            beginJoystickTimer(pairing: pairing, generation: generation)
        }
    }

    private func beginJoystickTimer(pairing: PairingStore, generation: UUID) {
        joystickActive = true
        joystickLastTick = ProcessInfo.processInfo.systemUptime
        joystickTimer?.invalidate()
        joystickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.routeGeneration == generation else { return }
                await self.tickJoystick(pairing: pairing)
            }
        }
    }

    func updateJoystick(vector: CGVector) {
        joystickVector = vector
    }

    func stopJoystick() {
        let wasActive = joystickActive
        if wasActive { routeGeneration = UUID() }
        joystickActive = false
        joystickVector = .zero
        joystickTimer?.invalidate()
        joystickTimer = nil
        if wasActive { sendRestingSpeed() }
    }

    func followRoute(_ coordinates: [CLLocationCoordinate2D], pairing: PairingStore,
                     scheduledID: UUID? = nil, hints: RouteSpeedHints = .none) {
        guard !isBusy, !clearPending, !routeInterrupted else { return }
        guard pairing.hasPairingFile || injectionMode == .nativeSpeed else {
            lastError = "Import an RPPairing file in Settings first."
            return
        }
        let points = coordinates.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        guard points.count >= 2, points.allSatisfy(\.isValid) else {
            lastError = "Build or import a valid route first."
            return
        }
        let lengths = RouteTiming.segmentLengths(points)
        let totalDistance = lengths.reduce(0, +)
        guard totalDistance > 0 else {
            lastError = "The route needs two different locations."
            return
        }
        cancelRoute()
        stopJoystick()
        let generation = UUID()
        routeGeneration = generation
        routePlaybackActive = true
        routePaused = false
        routeInterrupted = false
        routeClockResetTime = ProcessInfo.processInfo.systemUptime
        routeTotalDistance = totalDistance
        routeRemainingDistance = totalDistance
        activeRouteCoordinates = coordinates
        activeRouteHints = hints.validated(segmentCount: points.count - 1)
        routeCaps = curveCaps(points, hints: activeRouteHints)
        let heights = activeRouteHints.altitudes
        isFlightActive = usesFlightProfile(activeRouteHints)
        lastFlightMPH = 0
        let flightSpeeds = isFlightActive ? activeRouteHints.recordedMPH : nil
        warnedAboutHelper = false
        routeLengths = lengths
        routeTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if self.routeGeneration == generation {
                    self.routePlaybackActive = false
                    self.isFlightActive = false
                    self.routePaused = false
                    self.routeInterrupted = false
                    self.routeTask = nil
                    self.routeGeneration = UUID()
                }
            }
            guard self.routeGeneration == generation else { return }
            let started = await self.apply(coordinates[0], pairing: pairing, markRecent: true,
                                           showBusy: true, altitude: heights?.first)
            guard self.routeGeneration == generation else { return }
            guard started, self.isSpoofing else {
                if let scheduledID {
                    self.markScheduleReady(scheduledID, note: self.lastError ?? "Could not start. Check the location connection and try again.")
                }
                return
            }
            if let scheduledID {
                self.cancelScheduledRoute(scheduledID)
            }
            var progress = PlaybackProgress(
                segmentLengths: lengths,
                startedAt: ProcessInfo.processInfo.systemUptime
            )
            var drift = SpeedDrift()
            var currentSpeed: Double?
            var elapsed = 0.0
            var nextStopIndex = 0
            var nextStopWait: Double?
            let stops = self.activeRouteHints.stops ?? []
            while !progress.hasFinished {
                if Task.isCancelled || self.routeGeneration != generation || self.status == .idle { return }
                progress.rebaseClock(to: self.routeClockResetTime)
                if self.routePaused {
                    progress.rebaseClock(to: ProcessInfo.processInfo.systemUptime)
                    do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                    continue
                }
                let traveled = progress.totalDistance - progress.remainingDistance
                let usesStops = !stops.isEmpty
                var brakingDistance: Double?
                if usesStops, nextStopIndex < stops.count {
                    let stop = stops[nextStopIndex]
                    let gap = stop.distance - traveled
                    if gap < -1 {
                        nextStopIndex += 1
                        nextStopWait = nil
                        continue
                    }
                    let wait = nextStopWait ?? (stop.kind == .recordedStop ? stop.expectedWait :
                        stop.waitSeconds(roll: Double.random(in: 0...1), fraction: Double.random(in: 0...1)))
                    nextStopWait = wait
                    if wait > 0, gap <= 1 {
                        guard await self.holdStop(seconds: wait, generation: generation, pairing: pairing) else { return }
                        nextStopIndex += 1
                        nextStopWait = nil
                        currentSpeed = 0
                        elapsed = 0
                        progress.rebaseClock(to: ProcessInfo.processInfo.systemUptime)
                        continue
                    } else if wait > 0 {
                        brakingDistance = gap
                    } else if gap <= 0 {
                        nextStopIndex += 1
                        nextStopWait = nil
                        continue
                    }
                }
                let speed: Double
                if let flightSpeeds {
                    // The flight profile already includes acceleration and braking.
                    speed = MovementSpeed.metersPerSecond(forMPH: flightSpeeds[progress.segmentIndex])
                } else {
                    let factor = self.speedVariationEnabled
                        ? drift.step(elapsed: elapsed, random: Double.random(in: 0...1)) : 1
                    let limits = self.activeRouteHints.availableSource(self.routeSpeedSource) == .roadType
                        ? self.activeRouteHints.speedLimitMPH : nil
                    var planned = LookAhead.cap(lengths: lengths, segment: progress.segmentIndex,
                                                distanceInSegment: progress.distanceInSegment) { j in
                        let mph = self.plannedMPH(j, hints: self.activeRouteHints)
                        let variation = limits?[j] == nil ? factor : min(1, factor)
                        return min(MovementSpeed.metersPerSecond(forMPH: mph) * variation, self.routeCaps[j])
                    }
                    if let gap = brakingDistance {
                        planned = min(planned, max(MovementSpeed.minimumRollingSpeed,
                                                   MovementSpeed.brakingCap(distanceToStop: gap - 1)))
                    }
                    let ramped = MovementSpeed.ramped(current: currentSpeed ?? planned, target: planned, elapsed: elapsed)
                    guard ramped.isFinite else { return }
                    speed = usesStops ? max(ramped, MovementSpeed.minimumRollingSpeed) : ramped
                }
                guard speed > 0 else { return }
                var interval = min(MovementSpeed.maximumStepSeconds, progress.remainingInSegment / speed)
                if let gap = brakingDistance {
                    interval = min(interval, max(0.05, (gap - 0.5) / speed))
                }
                let deadline = progress.lastUpdateTime + interval
                let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    return
                }
                if Task.isCancelled || self.routeGeneration != generation { return }
                if self.routePaused {
                    progress.rebaseClock(to: ProcessInfo.processInfo.systemUptime)
                    continue
                }
                progress.rebaseClock(to: self.routeClockResetTime)
                let now = ProcessInfo.processInfo.systemUptime
                elapsed = min(PlaybackProgress.maximumCatchUpSeconds, now - progress.lastUpdateTime)
                currentSpeed = speed
                // A late wake-up can exceed the planned interval. Discard excess catch-up at a stop.
                if let gap = brakingDistance {
                    progress.rebaseClock(to: now - (gap - 0.5) / speed)
                }
                // Only advance the public progress and the stop cursor after acknowledgement.
                let checkpoint = progress
                progress.advance(to: now, metersPerSecond: speed)
                let coordinate: CLLocationCoordinate2D
                if progress.hasFinished {
                    coordinate = coordinates[coordinates.count - 1]
                } else {
                    let start = coordinates[progress.segmentIndex]
                    let end = coordinates[progress.segmentIndex + 1]
                    coordinate = CLLocationCoordinate2D(
                        latitude: start.latitude + (end.latitude - start.latitude) * progress.fraction,
                        longitude: Self.interpolatedLongitude(start.longitude, end.longitude, fraction: progress.fraction)
                    )
                }
                let course = progress.hasFinished ? -1 : NativeLocationPayload.bearing(
                    fromLatitude: coordinates[progress.segmentIndex].latitude,
                    fromLongitude: coordinates[progress.segmentIndex].longitude,
                    toLatitude: coordinates[progress.segmentIndex + 1].latitude,
                    toLongitude: coordinates[progress.segmentIndex + 1].longitude
                )
                let altitude = heights.map { values -> Double in
                    let i = progress.segmentIndex
                    if progress.hasFinished { return values[i] }
                    return values[i] + (values[i + 1] - values[i]) * progress.fraction
                }
                let accepted = await self.apply(coordinate, pairing: pairing, markRecent: false,
                                                speed: progress.hasFinished ? 0 : speed, course: course, altitude: altitude)
                guard self.routeGeneration == generation, self.status != .idle else { return }
                if !accepted {
                    progress = checkpoint
                    progress.rebaseClock(to: ProcessInfo.processInfo.systemUptime)
                    currentSpeed = nil
                    elapsed = 0
                    continue
                }
                self.routeSegment = progress.segmentIndex
                self.routeSegmentDistance = progress.distanceInSegment
                self.routeRemainingDistance = progress.remainingDistance
            }
            // A timed GPX can include a pause at the final coordinate.
            for stop in stops.dropFirst(nextStopIndex) where abs(stop.distance - progress.totalDistance) <= 1 {
                let wait = nextStopWait ?? stop.waitSeconds(roll: Double.random(in: 0...1),
                                                            fraction: Double.random(in: 0...1))
                nextStopWait = nil
                if wait > 0 {
                    guard await self.holdStop(seconds: wait, generation: generation, pairing: pairing) else { return }
                }
            }
        }
    }

    private func holdStop(seconds: Double, generation: UUID, pairing: PairingStore) async -> Bool {
        guard let coordinate = simulated else { return false }
        holdingRouteStop = true
        defer {
            if routeGeneration == generation { holdingRouteStop = false }
        }
        var remaining = seconds
        var resendAt = 0.0
        while remaining > 0 {
            guard !Task.isCancelled, routeGeneration == generation, status != .idle else { return false }
            let start = ProcessInfo.processInfo.systemUptime
            if !routeInterrupted, start >= resendAt {
                await apply(coordinate, pairing: pairing, markRecent: false, speed: 0, course: -1, altitude: lastAltitude)
                guard routeGeneration == generation, status != .idle else { return false }
                resendAt = start + 5
            }
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return false }
            guard !Task.isCancelled, routeGeneration == generation, status != .idle else { return false }
            if !routePaused {
                remaining -= max(0, ProcessInfo.processInfo.systemUptime - max(start, routeClockResetTime))
            }
        }
        return true
    }

    func toggleRoutePause() {
        guard routePlaybackActive, !clearPending, !isBusy else { return }
        if routeInterrupted {
            guard status == .active else { return }
            routeInterrupted = false
        }
        routePaused.toggle()
        routeClockResetTime = ProcessInfo.processInfo.systemUptime
        if routePaused && !isBusy { sendRestingSpeed() }
    }

    func stopRoute() {
        guard routePlaybackActive else { return }
        // A cancelled first set can still reach the device before it returns.
        if isBusy, simulated == nil, let pairing = currentPairing {
            stop(pairing: pairing)
            return
        }
        cancelRoute()
    }

    private static func interpolatedLongitude(_ start: Double, _ end: Double, fraction: Double) -> Double {
        let delta = (end - start + 540).truncatingRemainder(dividingBy: 360) - 180
        let value = start + delta * fraction
        return (value + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    private func cancelRoute() {
        let wasActive = routePlaybackActive
        routeTask?.cancel()
        routeTask = nil
        routeGeneration = UUID()
        isBusy = false
        routeCaps = []
        holdingRouteStop = false
        routePlaybackActive = false
        isFlightActive = false
        routePaused = false
        routeInterrupted = false
        routeTotalDistance = 0
        routeRemainingDistance = 0
        activeRouteCoordinates = []
        activeRouteHints = .none
        routeLengths = []
        routeSegment = 0
        routeSegmentDistance = 0
        if wasActive { sendRestingSpeed() }
    }

    func scheduleRoute(_ coordinates: [CLLocationCoordinate2D], name: String, startsAt: Date,
                       hints: RouteSpeedHints = .none) -> Bool {
        guard scheduledRoutes.count < 10 else {
            lastError = "You can keep up to 10 scheduled routes. Cancel one before adding another."
            return false
        }
        guard startsAt > Date() else {
            lastError = "Choose a start time in the future."
            return false
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = coordinates.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        let reduced = RouteThinning.thin(points: input, hints: hints, maxPoints: 10_000)
        let hints = reduced.hints
        let flight = usesFlightProfile(hints)
        let route = ScheduledRoute(name: trimmed.isEmpty ? "Scheduled route" : trimmed,
            points: reduced.points,
            startsAt: startsAt, speedMPH: speedMPH, variationEnabled: !flight && speedVariationEnabled,
            travelMode: travelMode.rawValue, injectionMode: injectionMode.rawValue,
            roadClasses: hints.roadClasses, recordedMPH: hints.recordedMPH,
            speedSource: (flight ? .recorded : routeSpeedSource).rawValue, roadSpeedMPH: roadSpeedSettings,
            speedLimitMPH: hints.speedLimitMPH, stops: hints.stops, altitudes: hints.altitudes)
        guard route.isValid else {
            lastError = "Choose a route with at least two distinct valid locations."
            return false
        }
        scheduledRoutes.append(route)
        scheduledRoutes.sort { $0.startsAt < $1.startsAt }
        saveScheduledRoutes()
        scheduleReminder(for: route)
        return true
    }

    func cancelScheduledRoute(_ id: UUID) {
        guard let route = scheduledRoutes.first(where: { $0.id == id }) else { return }
        scheduledRoutes.removeAll { $0.id == id }
        saveScheduledRoutes()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [route.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [route.notificationID])
    }

    func startScheduledRoute(_ id: UUID, pairing: PairingStore) {
        guard let route = scheduledRoutes.first(where: { $0.id == id }) else { return }
        guard !clearPending else {
            markScheduleReady(id, note: "Retry clear before starting another route.")
            return
        }
        guard !recorder.isRecording else {
            markScheduleReady(id, note: "Stop recording, then tap Start now.")
            return
        }
        guard !routePlaybackActive, !joystickActive, !isBusy else {
            markScheduleReady(id, note: "Another route or joystick is active. Stop it, then tap Start now.")
            return
        }
        guard let engine = InjectionMode(rawValue: route.injectionMode),
              let mode = TravelMode(rawValue: route.travelMode), route.isValid else {
            markScheduleReady(id, note: "The saved route could not be read. Cancel it and schedule again.")
            return
        }
        guard engine == .nativeSpeed || pairing.hasPairingFile else {
            markScheduleReady(id, note: "Import or create a pairing file, then tap Start now.")
            return
        }
        guard engine == injectionMode || simulated == nil else {
            markScheduleReady(id, note: "Stop the current spoof before starting a route with a different location engine.")
            return
        }
        injectionMode = engine
        travelMode = mode
        if !route.isFlight {
            speedMPH = route.speedMPH
            routeSpeedSource = RouteSpeedSource(rawValue: route.speedSource ?? "") ?? .target
            speedVariationEnabled = route.variationEnabled
        }
        if route.source == .roadType {
            for road in RoadClass.allCases {
                setRoadMPH(route.roadSpeedMPH?[road.rawValue] ?? route.speedMPH, for: road)
            }
        }
        markScheduleReady(id, note: "Starting…")
        followRoute(route.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                    pairing: pairing, scheduledID: id, hints: route.hints)
    }

    func setSchedulerForeground(_ active: Bool, pairing: PairingStore) {
        guard active != schedulerForeground else { return }
        schedulerForeground = active
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        guard active else { return }
        enforceAutoStop(pairing: pairing)
        // Opening the app after a due time requires a deliberate Start now.
        checkScheduledRoutes(pairing: pairing, canStartAutomatically: false)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.schedulerForeground else { return }
                self.checkScheduledRoutes(pairing: pairing,
                    canStartAutomatically: UIApplication.shared.applicationState == .active)
            }
        }
        schedulerTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkScheduledRoutes(pairing: PairingStore, canStartAutomatically: Bool) {
        let now = Date()
        for route in scheduledRoutes {
            switch route.decision(at: now, canStartAutomatically: canStartAutomatically,
                                  isBusy: routePlaybackActive || joystickActive || isBusy || clearPending) {
            case .wait: break
            case .start: startScheduledRoute(route.id, pairing: pairing)
            case .needsOpen:
                markScheduleReady(route.id, note: "The start time passed while the app was inactive. Tap Start now when ready.")
            case .busy:
                markScheduleReady(route.id, note: "Another route or joystick was active at the start time. Tap Start now when ready.")
            }
        }
    }

    private func markScheduleReady(_ id: UUID, note: String) {
        guard let index = scheduledRoutes.firstIndex(where: { $0.id == id }) else { return }
        scheduledRoutes[index].status = .ready
        scheduledRoutes[index].note = note
        saveScheduledRoutes()
    }

    private func saveScheduledRoutes() {
        if let data = try? JSONEncoder().encode(scheduledRoutes) {
            UserDefaults.standard.set(data, forKey: schedulesKey)
        }
    }

    private func scheduleReminder(for route: ScheduledRoute) {
        Task { [weak self] in
            let center = UNUserNotificationCenter.current()
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                guard let self else { return }
                guard allowed else {
                    self.scheduleNotificationNote = "Notifications are off. Keep RimoSpoof open for a scheduled start."
                    return
                }
                guard self.scheduledRoutes.contains(where: { $0.id == route.id && $0.status == .waiting }) else { return }
                let content = UNMutableNotificationContent()
                content.title = "RimoSpoof route ready"
                content.body = "\(route.name): open RimoSpoof and tap Start now. Keep the location connection available."
                content.sound = .default
                let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: route.startsAt)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                try await center.add(UNNotificationRequest(identifier: route.notificationID, content: content, trigger: trigger))
                if !self.scheduledRoutes.contains(where: { $0.id == route.id }) {
                    center.removePendingNotificationRequests(withIdentifiers: [route.notificationID])
                }
                self.scheduleNotificationNote = nil
            } catch {
                self?.scheduleNotificationNote = "The route was saved, but its reminder could not be scheduled."
            }
        }
    }

    func addFavorite(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        // Don't let a generic star overwrite a named favorite for the same spot.
        if let existing = favorites.first(where: { $0.id == place.id }),
           Self.isGenericFavoriteName(place.name),
           !Self.isGenericFavoriteName(existing.name) {
            return
        }
        favorites.removeAll { $0.id == place.id }
        favorites.insert(place, at: 0)
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func renameFavorite(_ place: SavedPlace, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = favorites.firstIndex(where: { $0.id == place.id }) else { return }
        favorites[index].name = trimmed
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeFavorite(_ place: SavedPlace) {
        favorites.removeAll { $0.id == place.id }
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeRecent(_ place: SavedPlace) {
        recents.removeAll { $0.id == place.id }
        SavedPlace.save(recents, key: recentsKey)
    }

    /// Best display name for starring the current pin (search title, matching recent, etc.).
    func suggestedFavoriteName(for coordinate: CLLocationCoordinate2D, fallback: String? = nil) -> String {
        if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let favorite = favorites.first(where: { $0.id == SavedPlace(name: "", latitude: coordinate.latitude, longitude: coordinate.longitude).id }),
           !Self.isGenericFavoriteName(favorite.name) {
            return favorite.name
        }
        if let recent = recents.first(where: {
            abs($0.latitude - coordinate.latitude) < 0.00015 && abs($0.longitude - coordinate.longitude) < 0.00015
        }), !Self.isGenericFavoriteName(recent.name) {
            return recent.name
        }
        return Self.coordinateLabel(coordinate)
    }

    private static func coordinateLabel(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
    }

    private static func isGenericFavoriteName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Favorite" { return true }
        // Coordinate-looking labels from older teleports.
        let parts = trimmed.split(separator: ",")
        if parts.count == 2,
           Double(parts[0].trimmingCharacters(in: .whitespaces)) != nil,
           Double(parts[1].trimmingCharacters(in: .whitespaces)) != nil {
            return true
        }
        return false
    }

    // Submit in actor order, including clears that arrive during a slow set.
    private func performSend<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        pendingSends += 1
        sendInFlight = true
        defer {
            pendingSends -= 1
            sendInFlight = pendingSends > 0
        }
        return await withCheckedContinuation { continuation in
            engineQueue.async { continuation.resume(returning: work()) }
        }
    }

    @discardableResult
    private func apply(_ coordinate: CLLocationCoordinate2D, pairing: PairingStore,
                       markRecent: Bool, speed: Double = 0, course: Double = -1,
                       showBusy: Bool = false, altitude: Double? = nil, moving: Bool = false) async -> Bool {
        guard !clearPending else { return false }
        guard !recorder.isRecording else {
            lastError = "Stop recording before simulating a location."
            status = .idle
            return false
        }
        guard !enforceAutoStop(pairing: pairing) else { return false }
        let generation = routeGeneration
        let revision = sendRevision
        if showBusy || markRecent { isBusy = true }
        // Check before the first fix and on reconnect. A v1 helper silently
        // drops altitude and caps speed at 100 m/s even when set succeeds.
        if isFlightActive, injectionMode == .nativeSpeed, markRecent || status == .reconnecting {
            let issue: String? = await performSend {
                if case .failure(let error) = NativeSpeedEngine.check() { return error.localizedDescription }
                guard NativeSpeedEngine.supportsAltitude else {
                    return "Flight requires Native Speed helper v2 for altitude and full speed. Update the helper or choose Coordinates for position only."
                }
                return nil
            }
            guard generation == routeGeneration else { return false }
            if let issue {
                isBusy = false
                if status == .reconnecting { status = .dropped(issue) }
                lastError = issue
                return false
            }
        }
        if status == .idle || status.isDropped {
            status = .connecting
        }
        currentPairing = pairing
        let (result, limit) = await send(coordinate, pairing: pairing, speed: speed, course: course,
                                         altitude: altitude, moving: routePlaybackActive || joystickActive || moving)
        guard generation == routeGeneration else { return false }
        if showBusy || markRecent { isBusy = false }
        guard revision == sendRevision else { return false }
        switch result {
        case .success:
            lastAltitude = altitude
            if isFlightActive { lastFlightMPH = MovementSpeed.mph(forMetersPerSecond: speed) }
            lastSentAt = Date()
            lastSentSpeed = injectionMode == .nativeSpeed ? min(speed, limit) : 0
            lastSentCourse = injectionMode == .nativeSpeed ? course : -1
            simulated = coordinate
            pin = coordinate
            status = .active
            startAutoStopIfNeeded(pairing: pairing)
            if !routePlaybackActive || !warnedAboutHelper { lastError = nil }
            if routePlaybackActive, limit == 100, !warnedAboutHelper,
               altitude != nil || speed > limit || (showBusy && activeRouteHints.availableSource(routeSpeedSource) == .recorded &&
                (activeRouteHints.recordedMPH?.max() ?? 0) > MovementSpeed.mph(forMetersPerSecond: limit)) {
                warnedAboutHelper = true
                lastError = "Update the Native Speed helper to send speeds above 224 mph and altitude."
            }
            beginBackground()
            locationKeeper.start()
            startResend(pairing: pairing)
            startHealth(pairing: pairing)
            if markRecent {
                pushRecent(coordinate)
            }
            return true
        case .failure(let error):
            if simulated != nil {
                connectionLost(error)
            } else {
                lastError = error.localizedDescription
                status = .idle
            }
            return false
        }
    }

    private func connectionLost(_ error: Error) {
        guard !clearPending else { return }
        let notify = !routeInterrupted && !status.isDropped
        if routePlaybackActive {
            routePaused = true
            routeInterrupted = true
            routeClockResetTime = ProcessInfo.processInfo.systemUptime
        }
        status = .dropped(error.localizedDescription)
        if notify {
            lastError = error.localizedDescription
            postDropNotification(error.localizedDescription)
        }
    }

    func retryConnection(pairing: PairingStore) {
        guard status.isDropped, !sendInFlight, !isBusy, let coordinate = simulated else { return }
        let generation = routeGeneration
        status = .reconnecting
        Task {
            guard generation == routeGeneration, status == .reconnecting else { return }
            // Restore just the last acknowledged position. The user decides when to move.
            await apply(coordinate, pairing: pairing, markRecent: false, showBusy: true, altitude: lastAltitude)
        }
    }

    private func tickJoystick(pairing: PairingStore) async {
        guard !sendInFlight else { return }
        guard joystickActive, let current = simulated else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(max(0, now - joystickLastTick), PlaybackProgress.maximumCatchUpSeconds)
        joystickLastTick = now
        let magnitude = hypot(joystickVector.dx, joystickVector.dy)
        guard magnitude > 0.08 else {
            if lastSentSpeed > 0 { sendRestingSpeed() }
            return
        }
        let nx = joystickVector.dx / magnitude
        let ny = -joystickVector.dy / magnitude
        let speed = movementSpeedMetersPerSecond() * min(1.0, magnitude)
        let meters = speed * elapsed
        let next = offset(coordinate: current, eastMeters: nx * meters, northMeters: ny * meters)
        let course = (atan2(Double(nx), Double(ny)) * 180 / .pi + 360)
            .truncatingRemainder(dividingBy: 360)
        await apply(next, pairing: pairing, markRecent: false, speed: speed, course: course)
    }

    private func send(_ coordinate: CLLocationCoordinate2D, pairing: PairingStore,
                      speed: Double, course: Double, altitude: Double?, moving: Bool)
        async -> (Result<Void, Error>, Double) {
        var fix = coordinate
        var accuracy: Double?
        if moving && realisticGPS && !isFlightActive {
            jitter.step(Double.random(in: 0...1), Double.random(in: 0...1))
            fix = offset(coordinate: coordinate, eastMeters: jitter.east, northMeters: jitter.north)
            fix.latitude = min(90, max(-90, fix.latitude))
            fix.longitude = Self.interpolatedLongitude(coordinate.longitude, fix.longitude, fraction: 1)
            accuracy = jitter.horizontalAccuracy
        }
        let latitude = fix.latitude
        let longitude = fix.longitude
        switch injectionMode {
        case .coordinates:
            let path = pairing.pairingPath
            let ip = TunnelConfig.targetIP
            return await performSend {
                let result = LocationEngine.set(latitude: latitude, longitude: longitude,
                                                pairingPath: path, deviceIP: ip)
                return (result.mapError { $0 as Error }, Double.infinity)
            }
        case .nativeSpeed:
            return await performSend { [accuracy] in
                let result = NativeSpeedEngine.set(latitude: latitude, longitude: longitude, speed: speed,
                                                   course: course, altitude: altitude, horizontalAccuracy: accuracy)
                return (result.mapError { $0 as Error }, NativeSpeedEngine.maxSpeed)
            }
        }
    }

    private func sendRestingSpeed() {
        guard (injectionMode == .nativeSpeed && lastSentSpeed > 0) || sendInFlight,
              let coordinate = simulated,
              let pairing = currentPairing else { return }
        let generation = routeGeneration
        sendRevision += 1
        let revision = sendRevision
        Task {
            guard generation == routeGeneration, revision == sendRevision,
                  !enforceAutoStop(pairing: pairing) else { return }
            let (result, _) = await send(coordinate, pairing: pairing, speed: 0, course: -1,
                                         altitude: lastAltitude, moving: routePlaybackActive || joystickActive)
            guard generation == routeGeneration, revision == sendRevision else { return }
            switch result {
            case .success:
                lastSentAt = Date()
                lastSentSpeed = 0
                lastSentCourse = -1
                if status == .connecting { status = .active }
            case .failure(let error):
                connectionLost(error)
            }
        }
    }

    private func startResend(pairing: PairingStore) {
        resendTimer?.invalidate()
        resendTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.resendTimer != nil,
                      !self.sendInFlight, !self.isBusy, !self.enforceAutoStop(pairing: pairing), let sim = self.simulated,
                      self.status == .active, !self.holdingRouteStop, (!self.routePlaybackActive || self.routePaused),
                      !self.joystickActive else { return }
                let generation = self.routeGeneration
                let revision = self.sendRevision
                let (result, _) = await self.send(sim, pairing: pairing, speed: 0, course: -1,
                                                 altitude: self.lastAltitude, moving: self.routePlaybackActive)
                guard generation == self.routeGeneration, revision == self.sendRevision else { return }
                if case .failure(let error) = result { self.connectionLost(error) }
                else { self.lastSentAt = Date() }
            }
        }
    }

    private func stopResend() {
        resendTimer?.invalidate()
        resendTimer = nil
    }

    private func startHealth(pairing: PairingStore) {
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.healthTimer != nil,
                      !self.sendInFlight, !self.isBusy, !self.enforceAutoStop(pairing: pairing), self.simulated != nil else { return }
                let generation = self.routeGeneration
                let native = self.injectionMode == .nativeSpeed
                let active = await self.performSend {
                    native ? NativeSpeedEngine.isSessionActive : LocationEngine.isSessionActive
                }
                guard generation == self.routeGeneration, !self.sendInFlight, !self.isBusy else { return }
                if !active && self.status == .active {
                    self.connectionLost(LocationEngineError.notActive)
                }
                if self.status.isDropped { self.retryConnection(pairing: pairing) }
            }
        }
    }

    private func stopHealth() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    private func pushRecent(_ coordinate: CLLocationCoordinate2D) {
        pushNamedRecent(
            name: Self.coordinateLabel(coordinate),
            coordinate: coordinate
        )
    }

    func pushNamedRecent(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        recents.removeAll {
            abs($0.latitude - place.latitude) < 0.00015 && abs($0.longitude - place.longitude) < 0.00015
        }
        recents.insert(place, at: 0)
        if recents.count > 20 { recents = Array(recents.prefix(20)) }
        SavedPlace.save(recents, key: recentsKey)
    }

    private func beginBackground() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.endBackground()
        }
    }

    private func endBackground() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func postDropNotification(_ message: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = clearPending ? "RimoSpoof clear unconfirmed" : "RimoSpoof connection interrupted"
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func offset(coordinate: CLLocationCoordinate2D, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
        let earth = 6378137.0
        let dLat = northMeters / earth * (180 / .pi)
        let dLon = eastMeters / (earth * cos(coordinate.latitude * .pi / 180)) * (180 / .pi)
        return CLLocationCoordinate2D(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
    }
}
