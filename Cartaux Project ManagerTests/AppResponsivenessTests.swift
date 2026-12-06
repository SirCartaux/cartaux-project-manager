import Testing
import Foundation
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct AppResponsivenessTests {
    @Test func inactiveInfoOverlayNeverStartsAnimation() {
        let clock = InfoModeGlowClock()
        for _ in 0..<100 { clock.release() }
        #expect(!clock.isReleasing, "An initially hidden overlay must not run an invisible 60 Hz animation")
        #expect(clock.snapshot(at: Date().timeIntervalSinceReferenceDate).strength == 0)
    }

    @Test func infoAnimationActuallyStopsAfterFadingOut() async throws {
        let clock = InfoModeGlowClock()
        clock.start()
        clock.release()
        #expect(clock.isReleasing)
        try await Task.sleep(for: .milliseconds(750))
        #expect(!clock.isReleasing)
        #expect(clock.snapshot(at: Date().timeIntervalSinceReferenceDate).strength == 0)
        clock.release()
        #expect(!clock.isReleasing, "Already stopped overlays must not restart their timeline")
    }

    @Test func reopeningInfoCancelsOldFadeAndLeavingStopsIt() async throws {
        let clock = InfoModeGlowClock()
        defer { clock.stop() }
        clock.start()
        clock.release()
        try await Task.sleep(for: .milliseconds(200))
        clock.start()
        try await Task.sleep(for: .milliseconds(550))
        #expect(!clock.isReleasing)
        #expect(clock.snapshot(at: Date().timeIntervalSinceReferenceDate).strength > 0)
        clock.stop()
        #expect(clock.snapshot(at: Date().timeIntervalSinceReferenceDate).strength == 0)
    }

    @Test func navigationWritesDoNotRunOnMainAndFlushKeepsNewestSnapshot() async throws {
        let probe = WriterProbe()
        let gate = DispatchSemaphore(value: 0)
        let writer = BackgroundJSONWriter { data, _ in
            probe.record(data)
            if data == Data([1]) { gate.wait() }
        }
        let url = URL(fileURLWithPath: "/unused-test-sink")
        writer.enqueue(Data([1]), to: url, label: "test")
        writer.enqueue(Data([2]), to: url, label: "test")
        // The UI executor remains free while the worker is deliberately blocked.
        for _ in 0..<100 where probe.values.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        let firstRanInBackground = probe.firstRanInBackground
        gate.signal() // Always unblock before assertions / synchronous quit-flush.
        writer.flush(Data([3]), to: url, label: "test")
        #expect(firstRanInBackground)
        #expect(probe.values == [Data([1]), Data([2]), Data([3])])
    }

    @Test func settingsWritesStayAtomicAndOrderedOnDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-writer-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("nested/settings.json")
        let writer = BackgroundJSONWriter()
        for i in 0..<100 {
            writer.enqueue(try JSONEncoder().encode(["revision": i]), to: url, label: "test")
        }
        writer.flush(try JSONEncoder().encode(["revision": 100]), to: url, label: "test")
        #expect(try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url)) == ["revision": 100])
    }

    @Test func finderPlanIgnoresAssetPinboardAndTimerChanges() {
        let root = URL(fileURLWithPath: "/fixture")
        var client = Client(name: "Customer", projects: [Project(name: "Project")])
        let before = FinderSidebarPlan.folders(in: [client], root: root)
        client.projects[0].assets = (0..<2000).map { ProjectAsset(title: "Asset \($0)", type: .file) }
        client.projects[0].timerRunningSince = Date()
        client.pinboard = Pinboard(texts: [PinboardText(content: "Changed", x: 100, y: 100)])
        #expect(FinderSidebarPlan.folders(in: [client], root: root) == before)
        client.projects[0].name = "Renamed"
        #expect(FinderSidebarPlan.folders(in: [client], root: root) != before)
        client.projects[0].isActive = false
        #expect(FinderSidebarPlan.folders(in: [client], root: root).isEmpty)
        #expect(FinderSidebarPlan.folders(in: [client], root: nil).isEmpty)
    }

    @Test func finderChecksExistingPathsAndHonorsCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-finder-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try await FinderSidebarPlan.existingFolders([root, root.appendingPathComponent("missing")]) == [root])
        let request = Task { try await FinderSidebarPlan.existingFolders(Array(repeating: root, count: 10000)) }
        request.cancel()
        do {
            _ = try await request.value
            Issue.record("Cancelled path checks must not continue to a Finder update")
        } catch is CancellationError { }
    }

    @Test func automaticUpdatesSkipDeepUndoComparisonsButEditsStillUndo() async {
        let undo = UndoService()
        let probe = ComparisonProbe()
        let before = CountedValue(value: 1, probe: probe)
        let after = CountedValue(value: 2, probe: probe)
        var restored = after
        undo.withoutRecording {
            for _ in 0..<100 {
                undo.recordModelChange(before: before, after: after, summary: { "Derived" }, restore: { restored = $0 })
            }
        }
        #expect(probe.count == 0, "Background metadata updates must not traverse the full model for undo")
        undo.recordModelChange(before: before, after: before, summary: { "No change" }, restore: { restored = $0 })
        #expect(!undo.canUndo)
        undo.recordModelChange(before: before, after: after, summary: { "Edit" }, restore: { restored = $0 })
        for _ in 0..<100 where !undo.canUndo { await Task.yield() }
        #expect(undo.canUndo)
        #expect(undo.undo())
        #expect(restored.value == 1)
        undo.removeAll()
    }
}

private final class ComparisonProbe { var count = 0 }
private struct CountedValue: Equatable {
    let value: Int
    let probe: ComparisonProbe
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.probe.count += 1
        return lhs.value == rhs.value
    }
}

private nonisolated final class WriterProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Data] = []
    private var background = false
    func record(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        if storage.isEmpty { background = !Thread.isMainThread }
        storage.append(data)
    }
    var values: [Data] { lock.lock(); defer { lock.unlock() }; return storage }
    var firstRanInBackground: Bool { lock.lock(); defer { lock.unlock() }; return background }
}
