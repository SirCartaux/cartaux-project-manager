import AppKit
import Foundation
import Testing
@testable import Cartaux_Project_Manager

/// Regressionen zu den Zustandsfehlern aus dem Review (2026-11-01):
/// Kundenicon nach Pfadwechsel, Pinnwand-Hintergrund nach Austausch.
@Suite(.serialized)
@MainActor
struct ViewStateRegressionTests {

    private func makePNG(_ size: Int = 16) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-state-\(UUID()).png")
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }

    // MARK: - Kundenicon

    /// Dieselbe Loader-Instanz nacheinander mit Pfad A, B und leerem Pfad:
    /// Ein alter lokaler Wert darf nie für einen anderen Pfad erscheinen.
    @Test func clientIconLoaderReplacesAndClearsIconsOnPathChange() async throws {
        let pathA = try makePNG(24)
        let pathB = try makePNG(32)
        defer {
            try? FileManager.default.removeItem(at: pathA)
            try? FileManager.default.removeItem(at: pathB)
        }
        let cache = ClientIconCache()
        // A ist vorgewärmt, B wird kalt geladen.
        cache.warmUp(paths: [pathA.path])
        let loader = ClientIconLoader(cache: cache)

        await loader.load(path: pathA.path)
        #expect(loader.image(for: pathA.path) != nil)
        #expect(loader.loadedPath == pathA.path)

        // Pfadwechsel auf ein fehlendes Icon: der alte lokale Wert darf
        // NICHT weiter angezeigt werden.
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPM-missing-icon-\(UUID()).png").path
        await loader.load(path: missing)
        #expect(loader.image(for: missing) == nil)
        #expect(loader.loadedPath == nil, "Der alte Pfad darf nicht als aktuell gelten")

        // Gültiger neuer Pfad (kalt) wird nachgeladen.
        await loader.load(path: pathB.path)
        #expect(loader.image(for: pathB.path) != nil)
        #expect(loader.loadedPath == pathB.path)

        // Leerer Pfad: sofort Fallback, kein alter Wert.
        await loader.load(path: "")
        #expect(loader.image(for: "") == nil)
        #expect(loader.loadedPath == nil)
        #expect(loader.loadedImage == nil)
    }

    @Test func clientIconLoaderRejectsLateResultsAndEmptyPaths() {
        #expect(!ClientIconLoader.shouldPublish(request: 1, current: 2, isCancelled: false))
        #expect(!ClientIconLoader.shouldPublish(request: 2, current: 3, isCancelled: false))
        #expect(ClientIconLoader.shouldPublish(request: 2, current: 2, isCancelled: false))
        #expect(!ClientIconLoader.shouldPublish(request: 2, current: 2, isCancelled: true))
    }

    // MARK: - Pinnwand-Hintergrund

    private func image(_ width: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: width, height: width))
    }

    /// Ersetzen unter GLEICHEM Dateinamen: Der alte lokale Wert (gleiche
    /// URL!) ist nach der Invalidierung ungültig, das neue Bild gewinnt.
    @Test func backgroundAfterReplacementIgnoresTheOldLocalValue() {
        let primary = URL(fileURLWithPath: "/tmp/background.jpg")
        let fallback = URL(fileURLWithPath: "/tmp/default-background.jpg")
        let oldImage = image(10)
        let newImage = image(20)
        var cache: [URL: NSImage] = [primary: newImage]
        var failures: Set<URL> = []

        let resolved = PinboardBackgroundResolver.image(
            candidates: [primary, fallback],
            loaded: .init(url: primary, invalidations: 3, image: oldImage),
            invalidations: 4,
            cached: { cache[$0] },
            isKnownFailure: { failures.contains($0) })
        #expect(resolved === newImage)
    }

    @Test func backgroundFallbackDoesNotHideAPendingPrimary() {
        let primary = URL(fileURLWithPath: "/tmp/background.jpg")
        let fallback = URL(fileURLWithPath: "/tmp/default-background.jpg")
        let fallbackImage = image(10)

        // Der Standard ist gecacht, der (vorrangige) eigene Hintergrund
        // aber noch nicht geladen: NICHT den Fallback zeigen.
        let pending = PinboardBackgroundResolver.image(
            candidates: [primary, fallback],
            loaded: nil,
            invalidations: 0,
            cached: { $0 == fallback ? fallbackImage : nil },
            isKnownFailure: { _ in false })
        #expect(pending == nil)

        // Erst wenn der vorrangige Kandidat nachweislich fehlt, darf der
        // Fallback erscheinen.
        let failed = PinboardBackgroundResolver.image(
            candidates: [primary, fallback],
            loaded: nil,
            invalidations: 0,
            cached: { $0 == fallback ? fallbackImage : nil },
            isKnownFailure: { $0 == primary })
        #expect(failed === fallbackImage)
    }

    @Test func backgroundWithoutCandidatesShowsNoImage() {
        let resolved = PinboardBackgroundResolver.image(
            candidates: [], loaded: nil, invalidations: 0,
            cached: { _ in self.image(1) }, isKnownFailure: { _ in false })
        #expect(resolved == nil)
    }

    @Test func backgroundReplacementThroughTheCacheProducesANewImage() async throws {
        let url = try makePNG(16)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = PinboardImageCache()
        let first = try #require(await cache.loadImage(at: url))
        let firstSize = first.size
        let invalidationsBefore = cache.invalidationCount

        // Datei unter demselben Pfad ersetzen.
        let replacement = try makePNG(48)
        let replacementData = try Data(contentsOf: replacement)
        try replacementData.write(to: url)
        try? FileManager.default.removeItem(at: replacement)
        cache.invalidate(url: url)
        #expect(cache.invalidationCount == invalidationsBefore + 1)

        let second = try #require(await cache.loadImage(at: url))
        #expect(second.size != firstSize)
        #expect(cache.cachedImage(at: url) === second)
        // Alte, auf denselben Pfad geladene Werte sind jetzt ungültig.
        let resolved = PinboardBackgroundResolver.image(
            candidates: [url],
            loaded: .init(url: url, invalidations: invalidationsBefore, image: first),
            invalidations: cache.invalidationCount,
            cached: { cache.cachedImage(at: $0) },
            isKnownFailure: { cache.isKnownFailure(at: $0) })
        #expect(resolved === second)
    }
}
