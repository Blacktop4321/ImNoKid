import Combine
import CoreLocation
import Foundation

@MainActor
final class RouteRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var isRecording = false
    @Published private(set) var fixCount = 0
    @Published private(set) var recordedDistance = 0.0
    @Published private(set) var startedAt: Date?
    @Published private(set) var savedRoutes: [RecordedRoute] = []
    @Published var lastError: String?
    @Published var draftName = ""

    private let manager = CLLocationManager()
    private var fixes: [RecordedFix] = []
    private let file = URL.applicationSupportDirectory
        .appendingPathComponent("RimoSpoof", isDirectory: true)
        .appendingPathComponent("recorded-routes.json")

    private struct Entry: Decodable {
        let route: RecordedRoute?

        init(from decoder: Decoder) throws {
            route = try? RecordedRoute(from: decoder)
        }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
                savedRoutes = Array(entries.compactMap(\.route).filter(\.isValid).prefix(20))
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func start() {
        guard !isRecording else { return }
        lastError = nil
        fixes.removeAll()
        fixCount = 0
        recordedDistance = 0
        draftName = ""
        startedAt = Date()
        isRecording = true
        manager.requestAlwaysAuthorization()
        manager.startUpdatingLocation()
    }

    func stop(save: Bool, name: String) {
        guard isRecording, let start = startedAt else { return }
        manager.stopUpdatingLocation()
        isRecording = false
        startedAt = nil
        defer { fixes.removeAll() }
        guard save else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "Drive \(start.formatted())" : trimmed
        guard let route = RouteRecording.makeRoute(name: title, recordedAt: start, fixes: fixes) else {
            lastError = "Recording was too short to save. Drive at least two points."
            return
        }
        savedRoutes = [route] + Array(savedRoutes.prefix(19))
        persist()
    }

    func delete(_ id: UUID) {
        savedRoutes.removeAll { $0.id == id }
        persist()
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = savedRoutes.firstIndex(where: { $0.id == id }) else { return }
        savedRoutes[index].name = trimmed
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(savedRoutes).write(to: file, options: .atomic)
        } catch {
            lastError = error.localizedDescription
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.isRecording, let start = self.startedAt else { return }
            for location in locations where location.timestamp >= start {
                let fix = RecordedFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                      timestamp: location.timestamp, speed: location.speed,
                                      horizontalAccuracy: location.horizontalAccuracy)
                guard RouteRecording.shouldAccept(fix, after: self.fixes.last) else { continue }
                if let last = self.fixes.last { self.recordedDistance += last.distance(to: fix) }
                self.fixes.append(fix)
                self.fixCount = self.fixes.count
                if self.fixCount == RouteRecording.maximumPoints {
                    self.stop(save: true, name: self.draftName)
                    return
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.isRecording else { return }
            if (error as? CLError)?.code == .locationUnknown { return }
            if (error as? CLError)?.code == .denied {
                self.stop(save: self.fixCount >= 2, name: self.draftName)
            }
            self.lastError = error.localizedDescription
        }
    }
}
