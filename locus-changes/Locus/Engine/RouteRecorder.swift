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
    @Published var lastError: String?
    @Published var draftName = ""

    private let manager = CLLocationManager()
    @Published private(set) var stopCount = 0
    @Published private(set) var liveCoordinates: [CLLocationCoordinate2D] = []
    private var accumulator = RecordingAccumulator()
    private var lastPreview = Date.distantPast
    private var timer: Timer?
    private struct Draft: Codable {
        let accumulator: RecordingAccumulator
        let startedAt: Date
        let draftName: String
    }
    private var draftURL: URL {
        file.deletingLastPathComponent().appendingPathComponent("recording-in-progress.json")
    }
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
        manager.distanceFilter = kCLDistanceFilterNone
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
        for event in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(checkpoint(_:)), name: event, object: nil)
        }
        recover()
    }

    private func recover() {
        guard FileManager.default.fileExists(atPath: draftURL.path) else { return }
        defer { try? FileManager.default.removeItem(at: draftURL) }
        guard let data = try? Data(contentsOf: draftURL),
              let draft = try? JSONDecoder().decode(Draft.self, from: data),
              let route = RouteRecording.makeRoute(name: "Recovered drive \(draft.startedAt.formatted())",
                                                    recordedAt: draft.startedAt, accumulator: draft.accumulator) else { return }
        self.save(route)
        if lastError == nil { lastError = "Recovered an unfinished recording." }
    }

    @objc private func checkpoint(_ sender: Any) {
        guard isRecording, let startedAt else { return }
        do {
            try FileManager.default.createDirectory(at: draftURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let draft = Draft(accumulator: accumulator, startedAt: startedAt, draftName: draftName)
            try JSONEncoder().encode(draft).write(to: draftURL, options: .atomic)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func start() {
        guard !isRecording else { return }
        lastError = nil
        accumulator = RecordingAccumulator()
        stopCount = 0
        lastPreview = .distantPast
        fixCount = 0
        recordedDistance = 0
        draftName = ""
        startedAt = Date()
        isRecording = true
        timer = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(checkpoint(_:)),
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
        defer {
            accumulator = RecordingAccumulator()
            try? FileManager.default.removeItem(at: draftURL)
        }
        guard save else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "Drive \(start.formatted())" : trimmed
        guard let route = RouteRecording.makeRoute(name: title, recordedAt: start, accumulator: accumulator) else {
            lastError = "Recording was too short to save. Drive at least two points."
            return
        }
        self.save(route)
    }

    func save(_ route: RecordedRoute) {
        guard route.isValid, !savedRoutes.contains(where: { $0.id == route.id }) else { return }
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
            let previousCount = self.fixCount
            for location in locations where location.timestamp >= start {
                let fix = RecordedFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                      timestamp: location.timestamp, speed: location.speed,
                                      horizontalAccuracy: location.horizontalAccuracy)
                guard self.accumulator.add(fix) else { continue }
                self.fixCount = self.accumulator.fixes.count
                self.stopCount = self.accumulator.stops.count
                self.recordedDistance = self.accumulator.distance
                if self.fixCount == RouteRecording.maximumPoints {
                    self.stop(save: true, name: self.draftName)
                    return
                }
            }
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
                self.stop(save: self.fixCount >= 2, name: self.draftName)
            }
            self.lastError = error.localizedDescription
        }
    }
}
