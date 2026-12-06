import AppKit
import Foundation
import Testing
@testable import Cartaux_Project_Manager

/// Bildzugriffe im View-Aufbau dürfen ausschließlich Speicher-Lookups sein.
@Suite(.serialized)
struct ImageCacheRenderPathTests {

    /// Erzeugt eine echte, kleine PNG-Datei.
    private func makePNG(_ size: Int = 16) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-image-\(UUID()).png")
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }

    @Test func cachedLookupNeverReadsOrDecodes() throws {
        let url = try makePNG()
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = PinboardImageCache()
        #expect(cache.cachedImage(at: url) == nil)
        #expect(cache.decodeCount == 0, "A render-path lookup must not start a decode")
        #expect(!cache.isKnownFailure(at: url))
    }

    @Test func concurrentIdenticalImageRequestsShareOneDecode() async throws {
        let url = try makePNG(64)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = PinboardImageCache()
        let before = cache.decodeCount
        let requests = (0..<20).map { _ in Task { await cache.loadImage(at: url) } }
        for request in requests { #expect(await request.value != nil) }
        #expect(cache.decodeCount - before == 1, "20 identical requests must decode once")
        #expect(cache.cachedImage(at: url) != nil)
    }

    @Test func missingPinboardFileIsNegativelyCachedUntilInvalidated() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-missing-\(UUID()).png")
        let cache = PinboardImageCache()
        let before = cache.decodeCount
        #expect(await cache.loadImage(at: url) == nil)
        #expect(cache.decodeCount - before == 1)
        #expect(cache.isKnownFailure(at: url))

        // Kein zweiter Versuch bei jedem Render.
        #expect(await cache.loadImage(at: url) == nil)
        #expect(cache.decodeCount - before == 1, "A known failure must not be retried on every body pass")

        // Datei erscheint später: erst die Invalidierung macht sie sichtbar.
        let data = try #require(try makePNGData())
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await cache.loadImage(at: url) == nil)
        let invalidationsBefore = cache.invalidationCount
        cache.invalidate(url: url)
        #expect(cache.invalidationCount == invalidationsBefore + 1)
        #expect(await cache.loadImage(at: url) != nil)
    }

    @Test func preloadFillsTheSameCacheTheViewReads() async throws {
        let url = try makePNG(32)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = PinboardImageCache()
        await cache.preload(urls: [url])
        #expect(cache.containsAll([url]))
        #expect(cache.cachedImage(at: url) != nil)
    }

    @Test func clientIconLookupIsMemoryOnlyAndWarmupFillsTheSameCache() throws {
        let url = try makePNG(24)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = ClientIconCache()
        #expect(cache.cachedImage(for: url.path) == nil)
        #expect(cache.decodeCount == 0, "A render-path lookup must not decode an icon")
        #expect(cache.cachedImage(for: "") == nil)
        #expect(cache.isKnownFailure(for: ""))

        cache.warmUp(paths: [url.path])
        #expect(cache.cachedImage(for: url.path) != nil)
        #expect(cache.decodeCount == 0, "Warm-up is synchronous and must not count as an async decode")
    }

    @Test func invalidClientIconPathIsNotRetriedForever() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-missing-icon-\(UUID()).png").path
        let cache = ClientIconCache()
        #expect(await cache.loadImage(path: path) == nil)
        #expect(cache.isKnownFailure(for: path))
        let before = cache.decodeCount
        #expect(await cache.loadImage(path: path) == nil)
        #expect(cache.decodeCount == before)
    }

    // MARK: - Regressionen aus dem Review (2026-11-01)

    /// Ein Decode, der VOR einer Invalidierung gestartet wurde, darf das
    /// neue Bild weder überschreiben noch an neue Wartende liefern.
    @Test func invalidateDuringDecodeCannotPublishTheOldImage() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-stale-\(UUID()).png")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); gate.signal() }
        let probe = ImageDecodeProbe()
        let oldImage = NSImage(size: NSSize(width: 10, height: 10))
        let newImage = NSImage(size: NSSize(width: 20, height: 20))
        let cache = PinboardImageCache(decodeOverride: { _ in
            let index = probe.begin()
            if index == 1 {
                gate.wait()
                return oldImage
            }
            return newImage
        })

        let first = Task { await cache.loadImage(at: url) }
        for _ in 0..<2000 where !probe.didEnter { try await Task.sleep(for: .milliseconds(1)) }
        #expect(probe.didEnter)

        cache.invalidate(url: url)
        let second = Task { await cache.loadImage(at: url) }
        gate.signal()

        #expect((await first.value) === oldImage, "Der alte Wartende bekommt sein Ergebnis")
        #expect((await second.value) === newImage, "Neue Anfragen dürfen nicht am alten Auftrag hängen")
        #expect(cache.cachedImage(at: url) === newImage,
                "Ein Decode der alten Generation darf den Cache nicht überschreiben")
        #expect(cache.decodeCount == 2)
    }

    /// Ein veralteter Fehlschlag darf einen inzwischen ersetzten Pfad nicht
    /// erneut negativ belegen.
    @Test func staleFailureDoesNotPoisonTheNewGeneration() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-stale-failure-\(UUID()).png")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); gate.signal() }
        let probe = ImageDecodeProbe()
        let goodImage = NSImage(size: NSSize(width: 30, height: 30))
        let cache = PinboardImageCache(decodeOverride: { _ in
            let index = probe.begin()
            if index == 1 {
                gate.wait()
                return nil
            }
            return goodImage
        })

        let first = Task { await cache.loadImage(at: url) }
        for _ in 0..<2000 where !probe.didEnter { try await Task.sleep(for: .milliseconds(1)) }
        cache.invalidate(url: url)
        let second = Task { await cache.loadImage(at: url) }
        gate.signal()

        #expect(await first.value == nil)
        #expect((await second.value) === goodImage)
        #expect(cache.cachedImage(at: url) === goodImage)
        #expect(!cache.isKnownFailure(at: url),
                "Der alte Fehlschlag darf die neue Generation nicht blockieren")
    }

    /// Zwei parallele, identische Anfragen teilen sich weiterhin genau
    /// einen Decode – auch mit dem deterministischen Speicher.
    @Test func boundedStoreKeepsTheNewestCostBudget() {
        let store = DecodedImageStore(costLimit: 1000)
        let first = NSImage(size: NSSize(width: 10, height: 10))
        let second = NSImage(size: NSSize(width: 20, height: 20))
        store.insert(first, for: "a", cost: 600)
        store.insert(second, for: "b", cost: 600)
        #expect(store.image(for: "a") == nil, "Die harte Byte-Grenze verdrängt den ältesten Eintrag")
        #expect(store.image(for: "b") === second)
        #expect(store.byteCost <= 1000)
    }

    private func makePNGData() throws -> Data? {
        let url = try makePNG(16)
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }
}

/// Thread-sicheres Zählwerk für den injizierten Decoder.
private final class ImageDecodeProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var entered = false
    func begin() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        entered = true
        return count
    }
    var didEnter: Bool { lock.lock(); defer { lock.unlock() }; return entered }
}
