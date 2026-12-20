import Combine
import CoreLocation
import Foundation
import UIKit

@MainActor
final class RouteRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var isRecording = false
    @Published private(set) var fixCount = 0
    @Published private(set) var recordedDistance = 0.0
    @Published private(set) var startedAt: Date?
    @Published private(set) var savedRoutes: [RecordedRoute] = []
    @Published private(set) var hasPendingDraft = false
    @Published var lastError: String?
    @Published var draftName = ""

    private let manager = CLLocationManager()
    @Published private(set) var stopCount = 0
    @Published private(set) var liveCoordinates: [CLLocationCoordinate2D] = []
    private var accumulator = RecordingAccumulator()
    private var lastPreview = Date.distantPast
    private var timer: Timer?
    private var draftID = UUID()
    private var pendingDraft: RecordingDraft?
    private var lastWrittenFix: Date?
    private var lastWrittenName = ""
    private let library = RecordingLibrary(file: URL.applicationSupportDirectory
        .appendingPathComponent("RimoSpoof", isDirectory: true)
        .appendingPathComponent("recorded-routes.json"))

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        do { savedRoutes = try library.load(requireIntact: false) }
        catch { lastError = error.localizedDescription }
        for event in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(checkpoint(_:)), name: event, object: nil)
        }
        retrySave()
    }

    func retrySave() {
        guard !isRecording else { return }
        do {
            if let routes = try library.recover(pendingDraft) {
                savedRoutes = routes
                lastError = pendingDraft == nil ? "Recovered an unfinished recording." : nil
            }
            pendingDraft = nil
            hasPendingDraft = false
        } catch {
            // Keep the final in-memory snapshot too, even if the last disk checkpoint failed.
            hasPendingDraft = true
            lastError = "Recording not saved. \(error.localizedDescription) Retry or discard the draft before recording again."
        }
    }

    func discardDraft() {
        guard !isRecording else { return }
        do {
            try library.discardDraft()
            pendingDraft = nil
            hasPendingDraft = false
            lastError = nil
        } catch {
            hasPendingDraft = true
            lastError = "Could not discard the draft. \(error.localizedDescription)"
        }
    }

    @objc private func checkpoint(_ sender: Any) {
        guard isRecording, let startedAt, let last = accumulator.fixes.last else { return }
        let latest = accumulator.lastStationary ?? last.timestamp
        guard latest != lastWrittenFix || draftName != lastWrittenName else { return }
        do {
            try library.checkpoint(RecordingDraft(id: draftID, accumulator: accumulator, startedAt: startedAt,
                                                  draftName: draftName))
            lastWrittenFix = latest
            lastWrittenName = draftName
        } catch {
            lastError = "Unable to checkpoint this drive. \(error.localizedDescription)"
        }
    }

    func start() {
        guard !isRecording, !hasPendingDraft else { return }
        lastError = nil
        accumulator = RecordingAccumulator()
        stopCount = 0
        lastPreview = .distantPast
        fixCount = 0
        recordedDistance = 0
        draftName = ""
        draftID = UUID()
        lastWrittenFix = nil
        lastWrittenName = ""
        startedAt = Date()
        isRecording = true
        timer = Timer.scheduledTimer(timeInterval: 5, target: self, selector: #selector(checkpoint(_:)),
                                     userInfo: nil, repeats: true)
        manager.requestAlwaysAuthorization()
        manager.startUpdatingLocation()
    }

    func stop(save: Bool, name: String) {
        guard isRecording, let start = startedAt else { return }
        manager.stopUpdatingLocation()
        isRecording = false
        startedAt = nil
        timer?.invalidate()
        timer = nil
        liveCoordinates = []
        defer { accumulator = RecordingAccumulator() }
        guard save else { discardDraft(); return }
        guard !accumulator.fixes.isEmpty else {
            lastError = "No moving GPS fixes were recorded."
            return
        }
        pendingDraft = RecordingDraft(id: draftID, accumulator: accumulator, startedAt: start,
                                      draftName: name, endedAt: Date())
        retrySave()
    }

    func save(_ route: RecordedRoute) {
        guard route.isValid, !savedRoutes.contains(where: { $0.id == route.id }) else { return }
        do { savedRoutes = try library.save(route) }
        catch { lastError = error.localizedDescription }
    }

    func delete(_ id: UUID) {
        do { savedRoutes = try library.update { $0.removeAll { $0.id == id } } }
        catch { lastError = error.localizedDescription }
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            savedRoutes = try library.update { routes in
                if let index = routes.firstIndex(where: { $0.id == id }) { routes[index].name = trimmed }
            }
        } catch { lastError = error.localizedDescription }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.isRecording, let start = self.startedAt else { return }
            let previousCount = self.fixCount
            for location in locations where location.timestamp >= start {
                let fix = RecordedFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                      timestamp: location.timestamp, speed: location.speed,
                                      horizontalAccuracy: location.horizontalAccuracy,
                                      altitude: location.verticalAccuracy >= 0 && RouteRecording.validAltitude(location.altitude)
                                        ? location.altitude : nil)
                let accepted = self.accumulator.add(fix)
                self.stopCount = self.accumulator.stops.count + (self.accumulator.pendingStop() == nil ? 0 : 1)
                guard accepted else { continue }
                self.fixCount = self.accumulator.fixes.count
                self.recordedDistance = self.accumulator.distance
                if self.fixCount == RouteRecording.maximumPoints {
                    self.stop(save: true, name: self.draftName)
                    return
                }
            }
            if previousCount < 2 && self.fixCount >= 2 { self.checkpoint(manager) }
            let now = Date()
            guard self.fixCount >= 2, self.fixCount != previousCount, now.timeIntervalSince(self.lastPreview) >= 2 else { return }
            self.lastPreview = now
            let preview = RouteThinning.thin(points: self.accumulator.fixes.map(\.point),
                                             hints: .none, maxPoints: 2_000)
            self.liveCoordinates = preview.points.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.isRecording else { return }
            if (error as? CLError)?.code == .locationUnknown { return }
            if (error as? CLError)?.code == .denied {
                self.stop(save: true, name: self.draftName)
                if self.hasPendingDraft { return }
            }
            self.lastError = error.localizedDescription
        }
    }
}
