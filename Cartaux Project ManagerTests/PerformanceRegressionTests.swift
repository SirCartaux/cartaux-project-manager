import Testing
import Foundation
import AppKit
@testable import Cartaux_Project_Manager

@MainActor
struct PerformanceRegressionTests {
    private func pixels(_ image: CGImage) -> Data {
        image.dataProvider?.data as Data? ?? Data()
    }

    private func sampleDocument() -> ImageEditorDocument {
        var text = ImageEditorTextContent.default
        text.text = "Grüße – CPM"
        text.fontSize = 22
        text.isBold = true
        let layer = ImageEditorLayer(center: CGPoint(x: 150, y: 65),
            size: CGSize(width: 230, height: 40), content: .text(text))
        return ImageEditorDocument(canvasSize: CGSize(width: 320, height: 180), layers: [layer])
    }

    @Test func movingAndRotatingReuseArtworkWithoutChangingRenderedPixels() async throws {
        let worker = ImageEditorPreviewRenderer()
        var document = sampleDocument()
        for index in 0..<30 {
            document.layers[0].center.x = 140 + CGFloat(index)
            document.layers[0].rotation = Double(index)
            document.layers[0].opacity = 0.5 + Double(index) / 60
            let actual = try #require(await worker.render(document: document, images: [:], projectFolder: nil, accessURL: nil))
            let reference = try #require(ImageEditorRenderEngine.render(document: document, resolver: .preloaded(images: [:], masks: [:])))
            #expect(pixels(actual) == pixels(reference))
        }
        #expect(await worker.artworkRenderCount == 1)
        if case .text(var text) = document.layers[0].content {
            text.text = "Geändert"
            document.layers[0].content = .text(text)
        }
        let updated = try #require(await worker.render(document: document, images: [:], projectFolder: nil, accessURL: nil))
        let reference = try #require(ImageEditorRenderEngine.render(document: document, resolver: .preloaded(images: [:], masks: [:])))
        #expect(pixels(updated) == pixels(reference))
        #expect(await worker.artworkRenderCount == 2)
    }

    @Test func resizingInvalidatesArtworkAndFullResolutionStaysFullResolution() async throws {
        let worker = ImageEditorPreviewRenderer()
        var document = sampleDocument()
        document.canvasSize = CGSize(width: 2500, height: 250)
        let preview = try #require(await worker.render(document: document, images: [:], projectFolder: nil, accessURL: nil))
        #expect(preview.width == 2048)
        document.layers[0].size.width += 20
        let full = try #require(await worker.render(document: document, images: [:], projectFolder: nil, accessURL: nil, scale: 1))
        #expect(full.width == 2500 && full.height == 250)
        #expect(await worker.artworkRenderCount == 2)
    }

    @Test func maskKeysDoNotConfuseEqualLengthEqualHeaderData() {
        let a = Data(repeating: 1, count: 64)
        var b = a
        b[63] = 2
        #expect(a.count == b.count && a.prefix(32) == b.prefix(32))
        #expect(ImageEditorRenderResolver.fingerprint(of: a) != ImageEditorRenderResolver.fingerprint(of: b))
    }

    @Test func liveBrushDoesNotPoisonCachedArtwork() async throws {
        let worker = ImageEditorPreviewRenderer()
        let context = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try #require(context.makeImage())
        let data = try #require(ImageEditorExporter.data(from: image, format: .png))
        let source = ImageEditorImageSource.embedded(pngData: data)
        var content = ImageEditorImageContent(source: source, pixelSize: CGSize(width: 16, height: 16))
        content.cutoutMask = data
        let layer = ImageEditorLayer(center: CGPoint(x: 8, y: 8), size: CGSize(width: 16, height: 16), content: .image(content))
        let document = ImageEditorDocument(canvasSize: CGSize(width: 16, height: 16), layers: [layer])
        let before = try #require(await worker.render(document: document, images: [source: image], projectFolder: nil, accessURL: nil))
        let live = ImageEditorPreviewRenderer.LiveMask(layerID: layer.id, data: data,
            alpha: Array(repeating: 0, count: 256), size: CGSize(width: 16, height: 16))
        let erased = try #require(await worker.render(document: document, images: [source: image], projectFolder: nil, accessURL: nil, liveMask: live))
        let restored = try #require(await worker.render(document: document, images: [source: image], projectFolder: nil, accessURL: nil))
        #expect(pixels(before) != pixels(erased))
        #expect(pixels(before) == pixels(restored))
    }

    @Test func latestPreviewWinsAfterRapidChangesAndUndo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMPreviewTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = ImageEditorSession(launch: ImageEditorLaunch(), templateStore: ImageEditorTemplateStore(folderURL: folder))
        session.document = sampleDocument()
        session.selectedLayerIDs = [session.document.layers[0].id]
        session.history.reset(to: session.document)
        for _ in 0..<100 {
            session.updateSelectedLayer(name: "Verschieben", record: false) { $0.center.x += 1 }
        }
        session.endMutation(name: "Verschieben")
        session.undo()
        await session.waitForPreview()
        let image = try #require(session.renderedImage)
        let reference = try #require(ImageEditorRenderEngine.render(document: session.document, resolver: .preloaded(images: [:], masks: [:])))
        #expect(pixels(image) == pixels(reference))
        session.cancelRendering()
    }

    @Test func indexedSearchMatchesExistingSearchIncludingNestedAssetsAndLimits() async throws {
        let assets = (0..<50).map { ProjectAsset(title: "Entwurf \($0)", type: .file) }
        let folder = ProjectAsset(title: "Bilder", type: .folder, children: assets)
        let clients = [Client(name: "Kunde Müller", projects: [Project(name: "Sommerfilm", assets: [folder])])]
        let built = try await GlobalSearchEngine.makeIndex(in: clients)
        for query in ["", "  ", "MÜLLER", "sommer", "Entwurf", "Bilder", "Musik", "Greenscreen", "Nicht vorhanden"] {
            let actual = try await built.index.search(query)
            let expected = GlobalSearchEngine.search(query, in: clients)
            #expect(actual.map(\.title) == expected.map(\.title))
            #expect(actual.map(\.ids) == expected.map { $0.items.map(\.id) })
        }
        let empty = try await built.index.search("Entwurf", limitPerGroup: 0)
        #expect(empty.isEmpty)
    }

    @Test func cancelledSearchCannotPublishResults() async throws {
        let index = GlobalSearchIndex(groups: [.init(title: "Dateien", entries:
            (0..<20_000).map { .init(id: "\($0)", fields: ["Datei \($0)"]) }, showsWhenEmpty: false)])
        let task = Task { try await index.search("Kein Treffer") }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Cancelled search returned results")
        } catch is CancellationError {
        } catch { Issue.record("Unexpected error: \(error)") }
    }

    @Test func directorySnapshotExcludesHiddenFoldersAndSymlinks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMWatchTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Bild.png")
        try Data([1, 2, 3]).write(to: file)
        try Data([4]).write(to: folder.appendingPathComponent(".hidden"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Unterordner"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Link"), withDestinationURL: file)
        let entries = try #require(await BlockingWork.run { WatchFolderSnapshot.read(folder) })
        #expect(entries.count == 1)
        #expect(entries.first?.url.lastPathComponent == "Bild.png")
        #expect(entries.first?.size == 3)
    }

    @Test func concurrentSavesKeepBothAndOverwriteOnlyWhenRequested() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMWriteTest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = ImageEditorProjectWriter()
        async let first = writer.write(data: Data([1]), fileName: "Bilder/Entwurf.png", folder: folder, accessURL: nil, overwrite: false)
        async let second = writer.write(data: Data([2]), fileName: "Bilder/Entwurf.png", folder: folder, accessURL: nil, overwrite: false)
        let names = try await [first, second]
        #expect(Set(names) == ["Bilder/Entwurf.png", "Bilder/Entwurf [1].png"])
        let saved = try names.map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        #expect(Set(saved) == [Data([1]), Data([2])])
        let replaced = try await writer.write(data: Data([3]), fileName: names[0], folder: folder, accessURL: nil, overwrite: true)
        #expect(replaced == names[0])
        #expect(try Data(contentsOf: folder.appendingPathComponent(names[0])) == Data([3]))
        #expect(try Data(contentsOf: folder.appendingPathComponent(names[1])) == saved[1])
    }
}
