import Foundation

@main
struct RecordingChecks {
    static func time(_ seconds: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: 800_000_000.123456 + seconds)
    }

    static func fix(_ seconds: Double, _ latitude: Double, speed: Double = 10,
                    altitude: Double? = nil) -> RecordedFix {
        RecordedFix(latitude: latitude, longitude: 0, timestamp: time(seconds), speed: speed,
                    horizontalAccuracy: 5, altitude: altitude)
    }

    static func expectFailure(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("Expected a recording error") } catch {}
    }

    static func main() throws {
        var state = RecordingAccumulator()
        precondition(state.add(fix(0, 0, altitude: 10)))
        precondition(state.add(fix(10, 0.001)))
        precondition(state.add(fix(20, 0.002, altitude: 22)))
        precondition(!state.add(fix(21, 0.002, speed: 0)))
        precondition(state.pendingStop() == nil)
        precondition(!state.add(fix(30, 0.00201, speed: 0)))
        let unfinished = RouteRecording.makeRoute(name: "Draft", recordedAt: time(0), accumulator: state)!
        precondition(unfinished.stops == [RouteStop(distance: state.distance, kind: .recordedStop, fixedWait: 9)])
        let finished = RouteRecording.makeRoute(name: "Test", recordedAt: time(0), accumulator: state,
                                                endingAt: time(45))!
        precondition(finished.stops?.count == 1 && finished.stops?.last?.expectedWait == 24)
        precondition(abs(finished.duration - unfinished.duration - 15) < 1e-6)
        precondition(state.stops.isEmpty && state.pendingStop(endingAt: time(900))?.expectedWait == 300)
        precondition(finished.elevations == [10, nil, 22])
        precondition(finished.altitudes == [10, 16, 22])
        precondition(finished.timestamps == [time(0), time(10), time(20)])
        precondition(RouteRecording.filledAltitudes([nil, .nan, 25, 30_000, nil]) == Array(repeating: 25, count: 5))
        precondition(RouteRecording.filledAltitudes([nil, .infinity, -700]) == nil)
        var invalid = finished
        invalid.timestamps = [time(10), time(10), time(20)]
        precondition(!invalid.isValid)
        invalid = finished
        invalid.elevations = [10, 22]
        precondition(!invalid.isValid)

        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let library = RecordingLibrary(file: folder.appendingPathComponent("recorded-routes.json"))
        let draft = RecordingDraft(id: UUID(), accumulator: state, startedAt: time(0),
                                    draftName: " Station ", endedAt: time(45))

        // Force both stop and recovery to fail, even when the test user has elevated privileges.
        try fm.createDirectory(at: library.file, withIntermediateDirectories: false)
        expectFailure { _ = try library.recover(draft) }
        let checkpoint = try Data(contentsOf: library.draftURL)
        expectFailure { _ = try library.recover() }
        let afterFailure = try Data(contentsOf: library.draftURL)
        precondition(checkpoint == afterFailure)
        try fm.removeItem(at: library.file)
        let saved = try library.recover()!
        precondition(saved.count == 1 && saved[0].name == "Station" && saved[0].id == draft.id)
        precondition(saved[0].stops == finished.stops && saved[0].elevations == finished.elevations)
        precondition(!fm.fileExists(atPath: library.draftURL.path))

        // Simulate termination after the library was committed but before draft deletion.
        try checkpoint.write(to: library.draftURL)
        let retry = try library.recover()
        precondition(retry == saved && !fm.fileExists(atPath: library.draftURL.path))
        let none = try library.recover()
        precondition(none == nil)

        // Corruption in either file cannot silently delete a draft or replace saved drives.
        let bad = Data("{".utf8)
        try bad.write(to: library.draftURL)
        expectFailure { _ = try library.recover() }
        let retained = try Data(contentsOf: library.draftURL)
        precondition(retained == bad)
        try library.discardDraft()
        try library.discardDraft()
        let oldFile = try Data(contentsOf: library.file)
        let damaged = Data("[{}]".utf8)
        try damaged.write(to: library.file)
        expectFailure { _ = try library.recover(draft) }
        let intact = try Data(contentsOf: library.file)
        precondition(intact == damaged && fm.fileExists(atPath: library.draftURL.path))
        try library.discardDraft()
        try oldFile.write(to: library.file)

        // A decoded but incomplete draft must also survive a failed save.
        var short = RecordingAccumulator()
        precondition(short.add(fix(0, 0)))
        try library.checkpoint(RecordingDraft(accumulator: short, startedAt: time(0), draftName: ""))
        expectFailure { _ = try library.recover() }
        precondition(fm.fileExists(atPath: library.draftURL.path))
        try library.discardDraft()

        // A legacy draft without an ID must get the same stable ID on every retry.
        try library.checkpoint(RecordingDraft(accumulator: state, startedAt: time(0), draftName: "Legacy"))
        try fm.createDirectory(at: folder.appendingPathComponent("blocked"), withIntermediateDirectories: false)
        let blocked = RecordingLibrary(file: folder.appendingPathComponent("blocked"))
        expectFailure { _ = try blocked.recover() }
        let upgraded = try JSONDecoder().decode(RecordingDraft.self, from: Data(contentsOf: library.draftURL))
        let drives = try library.recover()!
        precondition(upgraded.id != nil && drives.count == 2 && drives[0].id == upgraded.id)
        precondition(drives[0].stops == unfinished.stops && drives[1] == saved[0])
        print("Recording checkpoints, recovery, terminal stops and elevation checks passed.")
    }
}
