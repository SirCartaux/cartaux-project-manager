import Testing
import Foundation
import AppKit
import ImageIO
@testable import Cartaux_Project_Manager

@MainActor
struct ImageEditorRegressionTests {
    private func withSession(_ body: (ImageEditorSession) throws -> Void) rethrows {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMEditorTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ImageEditorTemplateStore(folderURL: folder)
        let session = ImageEditorSession(launch: ImageEditorLaunch(), templateStore: store)
        session.document = ImageEditorDocument(canvasSize: CGSize(width: 800, height: 600))
        session.history.reset(to: session.document)
        try body(session)
    }

    private func withSessionAsync(_ body: (ImageEditorSession) async throws -> Void) async rethrows {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMEditorTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = ImageEditorSession(launch: ImageEditorLaunch(), templateStore: ImageEditorTemplateStore(folderURL: folder))
        session.document = ImageEditorDocument(canvasSize: CGSize(width: 800, height: 600))
        session.history.reset(to: session.document)
        try await body(session)
        session.cancelRendering()
    }

    private func layer(_ name: String = "Form", x: CGFloat = 100, y: CGFloat = 100) -> ImageEditorLayer {
        ImageEditorLayer(name: name, center: CGPoint(x: x, y: y),
                         size: CGSize(width: 80, height: 60), content: .shape(ImageEditorShapeContent()))
    }

    @Test func draggingPreservesGrabOffsetAndGroupSpacing() {
        withSession { session in
            let a = layer("A"), b = layer("B", x: 300, y: 200)
            session.document.layers = [a, b]
            session.history.reset(to: session.document)
            let starts = [a.id: a.center, b.id: b.center]
            let grab = CGPoint(x: 72, y: 81)
            session.moveLayers(from: starts, dragStart: grab, dragCurrent: grab)
            #expect(session.document.layers == [a, b]) // Clicking must not move anything.
            session.moveLayers(from: starts, dragStart: grab, dragCurrent: CGPoint(x: 92, y: 111))
            #expect(session.document.layers[0].center == CGPoint(x: 120, y: 130))
            #expect(session.document.layers[1].center == CGPoint(x: 320, y: 230))
            session.endMutation(name: "Verschieben")
            session.undo()
            #expect(session.document.layers == [a, b])
            session.redo()
            #expect(session.document.layers[0].center == CGPoint(x: 120, y: 130))
        }
    }

    @Test func dragReturningToOriginRestoresPosition() {
        withSession { session in
            let a = layer()
            session.document.layers = [a]
            session.moveLayers(from: [a.id: a.center], dragStart: .zero, dragCurrent: CGPoint(x: 20, y: 30))
            session.moveLayers(from: [a.id: a.center], dragStart: .zero, dragCurrent: .zero)
            #expect(session.document.layers == [a])
        }
    }

    @Test func immediateUndoAndRedoPreserveUncommittedText() {
        withSession { session in
            var text = ImageEditorTextContent.default
            text.text = "Vorher"
            let a = ImageEditorLayer(center: .zero, size: CGSize(width: 100, height: 40), content: .text(text))
            session.document.layers = [a]
            session.selectedLayerIDs = [a.id]
            session.history.reset(to: session.document)
            session.updateSelectedText(name: "Text", record: false) { $0.text = "Nachher" }
            session.scheduleHistoryCommit(name: "Text")
            let edited = session.document
            #expect(session.canUndo)
            session.undo()
            #expect(session.document.layers == [a])
            #expect(session.canRedo)
            session.redo()
            #expect(session.document == edited)
        }
    }

    @Test func typingAndNextActionHaveSeparateUndoSteps() {
        withSession { session in
            let a = layer()
            session.document.layers = [a]
            session.selectedLayerIDs = [a.id]
            session.history.reset(to: session.document)
            session.updateSelectedLayer(name: "Name", record: false) { $0.name = "Neu" }
            session.scheduleHistoryCommit(name: "Name")
            session.duplicateSelection()
            session.undo()
            #expect(session.document.layers.count == 1)
            #expect(session.document.layers[0].name == "Neu")
            session.undo()
            #expect(session.document.layers == [a])
        }
    }

    @Test func lockedLayersCannotBeDeletedOrEdited() {
        withSession { session in
            var a = layer("Gesperrt"); a.isLocked = true
            let b = layer("Frei")
            session.document.layers = [a, b]
            session.selectedLayerIDs = [a.id]
            session.updateSelectedLayer(name: "Verschieben") { $0.center = .zero }
            session.updateSelectedShape(name: "Form") { $0.cornerRadius = 999 }
            #expect(session.document.layers[0] == a)
            session.selectedLayerIDs = [a.id, b.id]
            session.deleteSelection()
            #expect(session.document.layers == [a])
            #expect(session.selectedLayerIDs == [a.id])
        }
    }

    @Test func extendedSelectionTogglesWithoutLosingOtherLayers() {
        withSession { session in
            let a = layer("A"), b = layer("B")
            session.document.layers = [a, b]
            session.selectLayer(id: a.id)
            session.selectLayer(id: b.id, extending: true)
            #expect(session.selectedLayerIDs == [a.id, b.id])
            #expect(session.selectedLayer?.id == b.id)
            session.selectLayer(id: a.id, extending: true)
            #expect(session.selectedLayerIDs == [b.id])
        }
    }

    @Test func groupStackOrderStaysStableAtBoundary() {
        withSession { session in
            let a = layer("A"), b = layer("B"), c = layer("C"), d = layer("D")
            session.document.layers = [a, b, c, d]
            session.selectedLayerIDs = [b.id, c.id]
            session.bringSelectionForward()
            #expect(session.document.layers.map(\.id) == [a.id, d.id, b.id, c.id])
            session.bringSelectionForward()
            #expect(session.document.layers.map(\.id) == [a.id, d.id, b.id, c.id])
            session.sendSelectionBackward()
            #expect(session.document.layers.map(\.id) == [a.id, b.id, c.id, d.id])
        }
    }

    @Test func alignmentUsesRotatedBoundsAndPreservesGroup() {
        withSession { session in
            var a = layer("A"); a.rotation = 45
            let b = layer("B", x: 300)
            session.document.layers = [a, b]
            session.selectedLayerIDs = [a.id, b.id]
            session.history.reset(to: session.document)
            session.alignSelection(to: .left)
            let bounds = session.document.layers.map(\.boundingBox).reduce(CGRect.null) { $0.union($1) }
            #expect(abs(bounds.minX) < 0.001)
            #expect(abs(session.document.layers[1].center.x - session.document.layers[0].center.x - 200) < 0.001)
            session.undo()
            #expect(session.document.layers == [a, b])
        }
    }

    @Test func fitAndCropIncludeCanvasPadding() {
        withSession { session in
            session.canvasViewportSize = CGSize(width: 600, height: 500)
            session.fitToViewport()
            #expect(800 * session.zoom + 112 <= 600.001)
            #expect(600 * session.zoom + 112 <= 500.001)
            session.tool = .crop
            session.pendingCropRect = CGRect(x: 50, y: 50, width: 400, height: 300)
            session.applyCrop()
            #expect(session.document.canvasSize == CGSize(width: 400, height: 300))
            #expect(session.tool == .select)
            #expect(session.pendingCropRect == nil)
            session.undo()
            #expect(session.document.canvasSize == CGSize(width: 800, height: 600))
        }
    }

    @Test func subsequentSaveReusesWrittenFile() {
        withSession { session in
            #expect(!session.shouldOverwriteProjectFile(named: "Bild.png"))
            session.savedFileName = "Bild 2.png"
            #expect(session.saveTargetFileName == "Bild 2.png")
            #expect(session.shouldOverwriteProjectFile(named: "Bild 2.png"))
            #expect(!session.shouldOverwriteProjectFile(named: "Bild.png"))
        }
    }

    @Test func applyingTemplateCanBeUndone() async throws {
        try await withSessionAsync { session in
            let original = session.document
            let template = try #require(await session.templateStore.save(id: nil, name: "Test",
                document: ImageEditorDocument(canvasSize: CGSize(width: 100, height: 100), layers: [layer()]),
                thumbnailPNG: nil, embedImage: { _ in nil }))
            session.applyTemplate(id: template.id)
            #expect(session.document.layers.count == 1)
            session.undo()
            #expect(session.document == original)
            session.redo()
            #expect(session.document.canvasSize == CGSize(width: 100, height: 100))
        }
    }

    @Test func formatAliasesAndJPEGWhiteBackground() throws {
        #expect(ImageEditorExporter.Format(fileExtension: "JPG") == .jpeg)
        #expect(ImageEditorExporter.Format(fileExtension: "tif") == .tiff)
        #expect(ImageEditorExporter.Format(fileExtension: "webp") == nil)
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let transparent = try #require(context.makeImage())
        let data = try #require(ImageEditorExporter.data(from: transparent, format: .jpeg))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        let image = try #require(NSBitmapImageRep(data: data))
        let color = try #require(image.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
        #expect(color.redComponent > 0.98 && color.greenComponent > 0.98 && color.blueComponent > 0.98)
    }

    @Test func imageBatchImportIsOneUndoableStepAndSelfContained() async throws {
        try await withSessionAsync { session in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMImageImport-\(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let context = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let image = try #require(context.makeImage())
            let data = try #require(ImageEditorExporter.data(from: image, format: .png))
            let urls = [folder.appendingPathComponent("A.png"), folder.appendingPathComponent("B.png")]
            for url in urls { try data.write(to: url) }
            await session.importImages(from: urls)
            #expect(session.document.layers.map(\.name) == ["A", "B"])
            #expect(session.selectedLayerIDs.count == 2)
            #expect(session.history.depth == 1)
            for layer in session.document.layers {
                guard case .image(let content) = layer.content, case .embedded = content.source else {
                    Issue.record("Imported image must be embedded")
                    return
                }
            }
            session.undo()
            #expect(session.document.layers.isEmpty)
            session.redo()
            #expect(session.document.layers.count == 2)
        }
    }
    @Test func previewUpdatesDuringContinuousChangesAndPendingTextUndoStaysStable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CPMPreviewTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = ImageEditorSession(launch: ImageEditorLaunch(), templateStore: ImageEditorTemplateStore(folderURL: folder))
        session.document = ImageEditorDocument(canvasSize: CGSize(width: 64, height: 64), layers: [layer()])
        session.selectedLayerIDs = [session.document.layers[0].id]
        session.history.reset(to: session.document)
        for index in 0..<20 {
            session.updateSelectedLayer(name: "Bewegen", record: false) { $0.center.x = CGFloat(index) }
            try await Task.sleep(for: .milliseconds(5))
        }
        // A trailing debounce would never render while changes keep arriving.
        #expect(session.renderedImage != nil)
        session.endMutation(name: "Bewegen")
        let original = session.document
        session.updateSelectedLayer(name: "Name", record: false) { $0.name = "Neu" }
        session.scheduleHistoryCommit(name: "Name", delay: .milliseconds(40))
        let edited = session.document
        session.undo()
        #expect(session.document == original)
        try await Task.sleep(for: .milliseconds(80))
        #expect(session.document == original)
        #expect(session.canRedo)
        session.redo()
        #expect(session.document == edited)
    }

    @Test func projectImageLaunchLoadsFromClientThenProjectFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPMOpenImage-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let asset = ProjectAsset(title: "Vorschau", type: .file, pathOrURL: "Bilder/Entwurf ä.png")
        let project = Project(name: "Sommerfilm", assets: [asset])
        let client = Client(name: "Kunde Müller", projects: [project])
        let folder = root.appendingPathComponent(client.name).appendingPathComponent(project.name)
        let file = folder.appendingPathComponent(asset.pathOrURL)
        let context = try #require(CGContext(data: nil, width: 24, height: 16, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let data = try #require(ImageEditorExporter.data(from: image, format: .png))
        try ImageEditorExporter.write(data, to: file)
        let launch = ImageEditorLaunch.projectAsset(asset, in: project, client: client)
        #expect(launch.clientID == client.id && launch.projectID == project.id)
        let clientName = try #require(launch.clientName)
        let projectName = try #require(launch.projectName)
        let fileName = try #require(launch.fileName)
        let resolvedFolder = root.appendingPathComponent(clientName).appendingPathComponent(projectName)
        let loaded = try #require(ImageEditorImageStore().image(for: .projectFile(fileName: fileName), projectFolder: resolvedFolder))
        #expect(loaded.width == 24 && loaded.height == 16)
    }

}
