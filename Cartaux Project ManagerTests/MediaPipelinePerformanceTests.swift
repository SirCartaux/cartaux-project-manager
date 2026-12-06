import Testing
import AppKit
@testable import Cartaux_Project_Manager

private actor ControlledMediaWork {
    private(set) var started: [Int] = []
    private var pending: [Int: CheckedContinuation<Int, Never>] = [:]

    func load(_ id: Int) async -> Int {
        started.append(id)
        return await withCheckedContinuation { pending[id] = $0 }
    }

    func finish(_ id: Int) { pending.removeValue(forKey: id)?.resume(returning: id) }
}

private func eventually(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !(await condition()) {
        if ContinuousClock.now > deadline {
            throw NSError(domain: "MediaPipelineTestTimeout", code: 1)
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}

struct MediaWorkPoolTests {
    @Test func identicalRequestsShareOneWorkerAndCancelIndependently() async throws {
        let pool = CoalescingWorkPool<String, Int>(limit: 3)
        let worker = ControlledMediaWork()
        let callers = (0..<30).map { _ in Task { try await pool.value(for: "same") { await worker.load(1) } } }
        try await eventually { await pool.pendingRequestCount == 30 }
        try await eventually { await worker.started.count == 1 }
        callers[0].cancel()
        do { _ = try await callers[0].value; Issue.record("Cancelled caller received a value") }
        catch is CancellationError { }
        #expect(await pool.pendingRequestCount == 29)
        await worker.finish(1)
        for caller in callers.dropFirst() { #expect(try await caller.value == 1) }
        #expect(await worker.started == [1])
        print("MEDIA_COALESCING: 30 concurrent callers, 1 actual worker")
    }

    @Test func obsoleteQueuedRequestsNeverStartAndSlotsRemainBounded() async throws {
        let pool = CoalescingWorkPool<Int, Int>(limit: 3)
        let worker = ControlledMediaWork()
        let active = (0..<3).map { id in Task { try await pool.value(for: id) { await worker.load(id) } } }
        try await eventually { await worker.started.count == 3 }
        let obsolete = (3..<103).map { id in Task { try await pool.value(for: id) { await worker.load(id) } } }
        try await eventually { await pool.pendingRequestCount == 103 }
        obsolete.forEach { $0.cancel() }
        for task in obsolete {
            do { _ = try await task.value; Issue.record("Cancelled queue item completed") }
            catch is CancellationError { }
        }
        #expect(await worker.started.count == 3)
        let latest = Task { try await pool.value(for: 103) { await worker.load(103) } }
        for id in 0..<3 { await worker.finish(id) }
        for task in active { _ = try await task.value }
        try await eventually { await worker.started.contains(103) }
        await worker.finish(103)
        #expect(try await latest.value == 103)
        #expect(await worker.started.count == 4)
        print("MEDIA_CANCELLATION: 100 obsolete queued requests, 0 workers started")
    }

    @Test func nonCooperativeCancelledWorkerCannotFreeSlotOrOverwriteReplacement() async throws {
        let pool = CoalescingWorkPool<String, Int>(limit: 1)
        let worker = ControlledMediaWork()
        let old = Task { try await pool.value(for: "same") { await worker.load(1) } }
        try await eventually { await worker.started == [1] }
        old.cancel()
        do { _ = try await old.value; Issue.record("Cancellation ignored") } catch is CancellationError { }
        let new = Task { try await pool.value(for: "same") { await worker.load(2) } }
        try await eventually { await pool.pendingRequestCount == 1 }
        #expect(await worker.started == [1])
        await worker.finish(1)
        try await eventually { await worker.started == [1, 2] }
        await worker.finish(2)
        #expect(try await new.value == 2)
    }

    @Test func failureReleasesSlotAndCanBeRetried() async throws {
        let pool = CoalescingWorkPool<String, Int>(limit: 1)
        do {
            _ = try await pool.value(for: "key") { throw NSError(domain: "fixture", code: 1) }
            Issue.record("Failure ignored")
        } catch { #expect(!(error is CancellationError)) }
        #expect(try await pool.value(for: "key") { 42 } == 42)
    }
}

@MainActor
struct ThumbnailCachePerformanceTests {
    @Test func previewSizeAndFileChangesInvalidateCache() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-thumbnail-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        func writeImage(width: Int) throws {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 400,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
        }
        try writeImage(width: 800)
        let provider = AssetThumbnailProvider()
        let infoProvider = MediaFileInfoProvider()
        #expect(await infoProvider.info(for: url, kind: .image).pixelSize == CGSize(width: 800, height: 400))
        let small = try #require(await provider.thumbnail(for: url, maxPixelSize: 40))
        let large = try #require(await provider.thumbnail(for: url, maxPixelSize: 200))
        #expect(small.size.width == 80)
        #expect(large.size.width == 400)
        let repeated = try #require(await provider.thumbnail(for: url, maxPixelSize: 200))
        #expect(large === repeated)
        try writeImage(width: 400)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: url.path)
        let changed = try #require(await provider.thumbnail(for: url, maxPixelSize: 200))
        #expect(changed !== large)
        #expect(changed.size.width == changed.size.height)
        #expect(await infoProvider.info(for: url, kind: .image).pixelSize == CGSize(width: 400, height: 400))
        #expect(await provider.thumbnail(for: url, maxPixelSize: .nan) == nil)
        try FileManager.default.removeItem(at: url)
        #expect(await infoProvider.info(for: url, kind: .image).byteSize == nil)
    }
}

private actor CountingMetadataProvider: MediaMetadataProvider {
    private(set) var count = 0
    nonisolated func canHandle(url: URL, kind: MediaMetadata.Kind) -> Bool { true }
    func loadMetadata(url: URL, base: MediaMetadata) async throws -> MediaMetadata {
        count += 1
        try await Task.sleep(for: .milliseconds(100))
        return base
    }
}

struct MetadataCoalescingTests {
    @Test func concurrentMetadataRequestsUseOneProviderAndCacheRefreshesAfterReplacement() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-metadata-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1]).write(to: url)
        let provider = CountingMetadataProvider()
        let service = MediaMetadataService(providers: [provider])
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<30 { group.addTask { _ = await service.metadata(for: url) } }
        }
        #expect(await provider.count == 1)
        #expect(await service.metadata(for: url).file?.byteCount == 1)
        try Data([1, 2]).write(to: url)
        #expect(await service.metadata(for: url).file?.byteCount == 2)
        #expect(await provider.count == 2)
    }
}

private actor StalledMetadataProvider: MediaMetadataProvider {
    let worker = ControlledMediaWork()
    nonisolated func canHandle(url: URL, kind: MediaMetadata.Kind) -> Bool { true }
    func loadMetadata(url: URL, base: MediaMetadata) async throws -> MediaMetadata {
        _ = await worker.load(Int(url.lastPathComponent)!)
        return base
    }
}

struct MetadataTimeoutPerformanceTests {
    @Test func timeoutsDoNotAccumulateUnboundedNonCooperativeProviders() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-stalled-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for i in 0..<7 { try Data([1]).write(to: directory.appendingPathComponent("\(i)")) }
        let provider = StalledMetadataProvider()
        let worker = await provider.worker
        let service = MediaMetadataService(providers: [provider], timeout: .milliseconds(200))
        for i in 0..<6 {
            let result = await service.metadata(for: directory.appendingPathComponent("\(i)"))
            #expect(result.limitation == .timedOut)
        }
        #expect(await worker.started == [0, 1, 2])
        for i in 0..<3 { await worker.finish(i) }
        let recovered = Task { await service.metadata(for: directory.appendingPathComponent("6")) }
        try await eventually { await worker.started.contains(6) }
        await worker.finish(6)
        #expect(await recovered.value.limitation == nil)
        #expect(await worker.started == [0, 1, 2, 6])
    }

    @Test func blockingSampleLoopsReceiveCancellationOffMainThread() async throws {
        let started = AsyncStream<Void>.makeStream()
        let operation = Task {
            await BlockingWork.runCancellable { cancelled in
                let onMainThread = Thread.isMainThread
                started.continuation.yield(())
                started.continuation.finish()
                while !cancelled() { Thread.sleep(forTimeInterval: 0.001) }
                return onMainThread
            }
        }
        for await _ in started.stream { break }
        operation.cancel()
        #expect(await operation.value == false)
    }
}
