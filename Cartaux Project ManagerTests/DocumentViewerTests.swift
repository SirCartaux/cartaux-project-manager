import AppKit
import Foundation
import Testing
@testable import Cartaux_Project_Manager

// MARK: - Geometrie

@Suite(.serialized)
@MainActor
struct DocumentViewerGeometryTests {

    private let canvasWidth: CGFloat = 800

    @Test func leftEdgeKeepsRightEdgeFixed() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200)
        let result = DocumentViewerGeometry.resized(
            start, edges: [.left], by: CGSize(width: -40, height: 0), canvasWidth: canvasWidth)
        #expect(result.maxX == start.maxX)
        #expect(result.minX == 60)
        #expect(result.width == 340)
        #expect(result.minY == start.minY)
        #expect(result.height == start.height)
    }

    @Test func rightEdgeKeepsLeftEdgeFixed() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200)
        let result = DocumentViewerGeometry.resized(
            start, edges: [.right], by: CGSize(width: 120, height: 0), canvasWidth: canvasWidth)
        #expect(result.minX == start.minX)
        #expect(result.maxX == 520)
        #expect(result.height == start.height)
    }

    @Test func topEdgeKeepsBottomEdgeFixed() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200)
        let result = DocumentViewerGeometry.resized(
            start, edges: [.top], by: CGSize(width: 0, height: 50), canvasWidth: canvasWidth)
        #expect(result.maxY == start.maxY)
        #expect(result.minY == 150)
        #expect(result.width == start.width)
    }

    @Test func bottomEdgeKeepsTopEdgeFixed() {
        let start = CGRect(x: 100, y: 100, width: 300, height: 200)
        let result = DocumentViewerGeometry.resized(
            start, edges: [.bottom], by: CGSize(width: 0, height: 70), canvasWidth: canvasWidth)
        #expect(result.minY == start.minY)
        #expect(result.maxY == 370)
        #expect(result.width == start.width)
    }

    @Test func allFourCornersChangeExactlyTheirTwoEdges() {
        let start = CGRect(x: 200, y: 150, width: 300, height: 200)

        let topLeft = DocumentViewerGeometry.resized(
            start, edges: [.top, .left], by: CGSize(width: 30, height: 20), canvasWidth: canvasWidth)
        #expect(topLeft.maxX == start.maxX)
        #expect(topLeft.maxY == start.maxY)
        #expect(topLeft.minX == 230)
        #expect(topLeft.minY == 170)

        let topRight = DocumentViewerGeometry.resized(
            start, edges: [.top, .right], by: CGSize(width: 30, height: 20), canvasWidth: canvasWidth)
        #expect(topRight.minX == start.minX)
        #expect(topRight.maxY == start.maxY)
        #expect(topRight.maxX == 530)
        #expect(topRight.minY == 170)

        let bottomLeft = DocumentViewerGeometry.resized(
            start, edges: [.bottom, .left], by: CGSize(width: 30, height: 20), canvasWidth: canvasWidth)
        #expect(bottomLeft.maxX == start.maxX)
        #expect(bottomLeft.minY == start.minY)
        #expect(bottomLeft.minX == 230)
        #expect(bottomLeft.maxY == 370)

        let bottomRight = DocumentViewerGeometry.resized(
            start, edges: [.bottom, .right], by: CGSize(width: 30, height: 20), canvasWidth: canvasWidth)
        #expect(bottomRight.minX == start.minX)
        #expect(bottomRight.minY == start.minY)
        #expect(bottomRight.maxX == 530)
        #expect(bottomRight.maxY == 370)
    }

    @Test func minimumSizeDoesNotMoveOppositeEdge() {
        let minimum = DocumentViewerGeometry.minimumSize
        let start = CGRect(x: 100, y: 100, width: minimum.width, height: minimum.height)

        // Weiter nach rechts ziehen, obwohl die Mindestbreite erreicht ist.
        let left = DocumentViewerGeometry.resized(
            start, edges: [.left], by: CGSize(width: 400, height: 0), canvasWidth: canvasWidth)
        #expect(left.maxX == start.maxX)
        #expect(left.width == minimum.width)
        #expect(left.minX == start.minX)

        let top = DocumentViewerGeometry.resized(
            start, edges: [.top], by: CGSize(width: 0, height: 400), canvasWidth: canvasWidth)
        #expect(top.maxY == start.maxY)
        #expect(top.height == minimum.height)
        #expect(top.minY == start.minY)

        // Auch an der Projektkante bleibt die gegenüberliegende Kante fest.
        let atLeft = CGRect(x: 0, y: 0, width: 400, height: 200)
        let clampedLeft = DocumentViewerGeometry.resized(
            atLeft, edges: [.left], by: CGSize(width: -100, height: 0), canvasWidth: canvasWidth)
        #expect(clampedLeft.minX == 0)
        #expect(clampedLeft.maxX == atLeft.maxX)
    }

    @Test func resizeClampsAtProjectBoundariesWithoutMovingOppositeEdge() {
        let right = DocumentViewerGeometry.resized(
            CGRect(x: 600, y: 100, width: 200, height: 200),
            edges: [.right],
            by: CGSize(width: 500, height: 0),
            canvasWidth: 800
        )
        #expect(right.minX == 600)
        #expect(right.maxX == 800)

        let top = DocumentViewerGeometry.resized(
            CGRect(x: 100, y: 20, width: 300, height: 200),
            edges: [.top],
            by: CGSize(width: 0, height: -200),
            canvasWidth: 800
        )
        #expect(top.minY == 0)
        #expect(top.maxY == 220)
    }

    @Test func movingClampsLeftTopAndRightButAllowsBelowViewport() {
        let start = CGRect(x: 20, y: 10, width: 300, height: 200)
        let moved = DocumentViewerGeometry.moved(
            start, by: CGSize(width: -100, height: -50), canvasWidth: canvasWidth)
        #expect(moved.minX == 0)
        #expect(moved.minY == 0)

        let farRight = DocumentViewerGeometry.moved(
            start, by: CGSize(width: 5000, height: 2000), canvasWidth: canvasWidth)
        #expect(farRight.maxX == canvasWidth)
        #expect(farRight.minY == 2010)

        let narrowCanvas = DocumentViewerGeometry.clampedToCanvasWidth(
            CGRect(x: 100, y: 0, width: 900, height: 400), canvasWidth: 500)
        #expect(narrowCanvas.width == 500)
        #expect(narrowCanvas.minX == 0)
    }

    @Test func contentHeightIsMaximumOfNormalHeightAndDeepestViewerPlusGap() {
        let frames = [
            CGRect(x: 0, y: 100, width: 200, height: 200),
            CGRect(x: 100, y: 600, width: 200, height: 200)
        ]
        #expect(DocumentViewerGeometry.requiredContentHeight(
            normalContentHeight: 500, viewerFrames: frames) == 900)
        #expect(DocumentViewerGeometry.requiredContentHeight(
            normalContentHeight: 1200, viewerFrames: frames) == 1200)
        #expect(DocumentViewerGeometry.requiredContentHeight(
            normalContentHeight: 500, viewerFrames: []) == 500)
    }

    @Test func initialPlacementIsNearVisibleBottomAndInsideWidth() {
        let frame = DocumentViewerGeometry.initialFrame(
            index: 0, canvasWidth: 900, viewportHeight: 600, visibleBottom: 600)
        #expect(frame.minX >= 0)
        #expect(frame.maxX <= 900)
        #expect(frame.width <= 900)
        #expect(frame.height <= 600)
        #expect(frame.maxY <= 600)
        #expect(frame.maxY > 500)

        let cascaded = DocumentViewerGeometry.initialFrame(
            index: 3, canvasWidth: 300, viewportHeight: 400, visibleBottom: 400)
        #expect(cascaded.minX >= 0)
        #expect(cascaded.maxX <= 300)
        #expect(cascaded.maxY <= 400)
    }
}

// MARK: - Tabellen-Parser

@Suite(.serialized)
struct DocumentViewerTableParserTests {

    @Test func parsesQuotedFieldsAndEscapedQuotes() {
        let text = "name,note\n\"Müller, Anna\",\"sagt \"\"Hallo\"\"\"\nBen,plain\n"
        let result = DocumentViewerDelimitedTextParser.parse(
            text, delimiter: ",", maximumRows: 100, maximumColumns: 20)
        #expect(result.truncated == false)
        #expect(result.rows.count == 3)
        #expect(result.rows[0] == ["name", "note"])
        #expect(result.rows[1] == ["Müller, Anna", "sagt \"Hallo\""])
        #expect(result.rows[2] == ["Ben", "plain"])
    }

    @Test func detectsSemicolonAndTabDelimiters() {
        #expect(DocumentViewerDelimitedTextParser.detectDelimiter(
            in: "a;b;c\n1;2;3", fileExtension: "csv") == ";")
        #expect(DocumentViewerDelimitedTextParser.detectDelimiter(
            in: "a\tb\tc\n1\t2\t3", fileExtension: "csv") == "\t")
        #expect(DocumentViewerDelimitedTextParser.detectDelimiter(
            in: "a,b,c\n1,2,3", fileExtension: "tsv") == "\t")
    }

    @Test func truncatesRowsAndColumns() {
        let text = (0..<10).map { "\($0),b,c" }.joined(separator: "\n")
        let result = DocumentViewerDelimitedTextParser.parse(
            text, delimiter: ",", maximumRows: 4, maximumColumns: 2)
        #expect(result.truncated)
        #expect(result.rows.count == 4)
        #expect(result.rows.allSatisfy { $0.count == 2 })
    }
}

// MARK: - Drop-Auflösung

@Suite(.serialized)
@MainActor
struct DocumentViewerDropResolverTests {

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func filtersDirectoriesAndNonFileURLs() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: file)
        let subfolder = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)

        let result = DocumentViewerDropResolver.sanitize([
            file,
            subfolder,
            URL(string: "https://example.com")!
        ])
        #expect(result == [file])
    }

    @Test func readsMultipleFinderFileURLsWithoutDuplicates() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.txt")
        let second = folder.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([first as NSURL, second as NSURL, first as NSURL]))

        let urls = DocumentViewerDropResolver.documentURLs(from: board)
        #expect(urls.map(\.lastPathComponent) == ["a.txt", "b.txt"])
        #expect(DocumentViewerDropResolver.hasCompatibleContent(in: board))
    }

    @Test func resolvesInternalAssetReferenceToRealFileURLs() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pasteboardURL = folder.appendingPathComponent("dragged.txt")
        let referencedURL = folder.appendingPathComponent("referenced.txt")
        try Data("a".utf8).write(to: pasteboardURL)
        try Data("b".utf8).write(to: referencedURL)

        let reference = DraggedAssetReference(
            assetIDs: [UUID()], sourceProjectID: UUID(), clientID: UUID())
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        let item = NativeDragPayload.item(for: pasteboardURL, assetReference: reference)
        #expect(board.writeObjects([item]))

        let urls = DocumentViewerDropResolver.documentURLs(from: board) { decoded in
            #expect(decoded == reference)
            return [referencedURL]
        }
        #expect(urls.map(\.lastPathComponent) == ["dragged.txt", "referenced.txt"])
    }

    @Test func directoryOnlyDropIsNotCompatible() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let subfolder = folder.appendingPathComponent("only-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)

        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([subfolder as NSURL]))
        #expect(DocumentViewerDropResolver.documentURLs(from: board).isEmpty)
        #expect(!DocumentViewerDropResolver.hasCompatibleContent(in: board))
    }
}

// MARK: - Tastatur-Zuständigkeit

@Suite(.serialized)
@MainActor
struct DocumentViewerKeyOwnershipTests {

    private func key(
        _ characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        keyCode: UInt16 = 7,
        isRepeat: Bool = false
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 1,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isRepeat,
            keyCode: keyCode
        )!
    }

    @Test func onlyPlainXIsACloseRequest() {
        #expect(DocumentViewerInputRouter.isPlainCloseKey(key("x")))
        #expect(DocumentViewerInputRouter.isPlainCloseKey(key("X"))) // ohne Shift-Taste
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("x", modifiers: .command)))
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("x", modifiers: .shift)))
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("x", modifiers: .option)))
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("x", modifiers: .control)))
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("x", isRepeat: true)))
        #expect(!DocumentViewerInputRouter.isPlainCloseKey(key("y")))
    }
}

// MARK: - Workspace / Stapel / Scrollhöhe

@Suite(.serialized)
@MainActor
struct DocumentViewerWorkspaceTests {

    private func makeWorkspace(width: CGFloat = 800, viewport: CGFloat = 500) -> DocumentViewerWorkspace {
        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: viewport, canvasWidth: width)
        return workspace
    }

    @Test func opensOneViewerPerURLWithDistinctCascadePositions() {
        let workspace = makeWorkspace()
        let urls = (0..<3).map { URL(fileURLWithPath: "/tmp/document-\($0).txt") }
        let ids = workspace.addViewers(for: urls)

        #expect(ids.count == 3)
        #expect(workspace.items.count == 3)
        #expect(Set(workspace.items.map(\.id)).count == 3)
        #expect(workspace.items.map(\.zOrder) == [1, 2, 3])
        for item in workspace.items {
            #expect(item.frame.minX >= 0)
            #expect(item.frame.maxX <= 800)
        }
        #expect(Set(workspace.items.map { $0.frame.origin }).count == 3)
        #expect(workspace.contentHeight >= workspace.visibleBottom)
    }

    @Test func topmostViewerUnderPointerRespectsStackingOrder() {
        let workspace = makeWorkspace()
        let urls = [URL(fileURLWithPath: "/tmp/first.txt"), URL(fileURLWithPath: "/tmp/second.txt")]
        let ids = workspace.addViewers(for: urls)
        let point = CGPoint(x: 100, y: 100)
        // Beide Viewer an dieselbe Stelle legen.
        for id in ids {
            workspace.commitFrame(CGRect(x: 20, y: 20, width: 300, height: 200), for: id)
        }

        #expect(workspace.topmostItem(at: point)?.id == ids[1])
        workspace.bringToFront(ids[0])
        #expect(workspace.topmostItem(at: point)?.id == ids[0])

        // Ein nicht sichtbarer (ausgescrollter) Viewer zählt nicht.
        let hiddenRect = CGRect(x: 0, y: 900, width: 400, height: 200)
        workspace.commitFrame(hiddenRect, for: ids[1])
        #expect(workspace.topmostItem(at: CGPoint(x: 100, y: 950), visibleRect: hiddenRect)?.id == ids[1])
        #expect(workspace.topmostItem(at: point, visibleRect: hiddenRect) == nil)
    }

    @Test func contentHeightGrowsBelowViewerAndShrinksOnRemoval() {
        let workspace = makeWorkspace(viewport: 500)
        let id = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/deep.txt")]).first!
        #expect(workspace.contentHeight >= 500)

        workspace.ensureContentHeight(deepestBottom: 1_200, headroom: 0)
        #expect(workspace.contentHeight >= 1_300)

        workspace.commitFrame(CGRect(x: 20, y: 1_100, width: 300, height: 200), for: id)
        workspace.trimContentHeight()
        // Unterkante 1.300 + 100 Punkte Freiraum.
        #expect(workspace.contentHeight == 1_400)

        workspace.removeViewer(id)
        #expect(workspace.contentHeight == 500)
    }

    @Test func applyCanvasFramesClampsToNarrowerCanvas() {
        let workspace = makeWorkspace(width: 800)
        let id = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/narrow.txt")]).first!
        workspace.commitFrame(CGRect(x: 700, y: 100, width: 500, height: 300), for: id)
        let item = workspace.item(withID: id)!
        #expect(item.frame.minX >= 0)
        #expect(item.frame.width <= 800)
        #expect(item.frame.maxX <= 800)
    }

    @Test func removingAllViewersResetsContentHeightAndStacking() {
        let workspace = makeWorkspace()
        _ = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")])
        workspace.removeAll()
        #expect(workspace.items.isEmpty)
        #expect(workspace.contentHeight == 0)
        let newIDs = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/c.txt")])
        #expect(workspace.item(withID: newIDs[0])?.zOrder == 1)
    }
}

// MARK: - Natives Drop-Ziel

@Suite(.serialized)
@MainActor
struct DocumentViewerDropZoneTests {

    private func makeTemporaryFile(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerDropTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("fixture".utf8).write(to: url)
        return url
    }

    @Test func finderDropOfMultipleFilesCallsViewerHandlerOnly() async throws {
        let first = try makeTemporaryFile("one.txt")
        let second = try makeTemporaryFile("two.txt")
        defer {
            try? FileManager.default.removeItem(at: first.deletingLastPathComponent())
        }

        let view = DocumentViewerDropZoneNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        var received: [URL] = []
        view.onDropURLs = { received = $0 }

        let info = SimulatedFileDraggingInfo(
            fileURLs: [first, second],
            destinationWindow: nil,
            locationInWindow: .zero
        )
        #expect(view.draggingEntered(info) == .copy)
        #expect(view.prepareForDragOperation(info))
        #expect(view.performDragOperation(info))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(received == [first, second])
    }

    @Test func directoryOnlyDropIsRejectedByDropZone() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerDropDir-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let view = DocumentViewerDropZoneNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        let info = SimulatedFileDraggingInfo(
            fileURLs: [folder], destinationWindow: nil, locationInWindow: .zero)
        #expect(view.draggingEntered(info) == [])
        #expect(!view.prepareForDragOperation(info))
    }

    @Test func dropZoneIsHitTestableOnlyForDrag() {
        let view = DocumentViewerDropZoneNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        let point = NSPoint(x: 20, y: 20)
        #expect(view.hitTest(point) == nil)
        view.forcesDragHitTestingForTests = true
        #expect(view.hitTest(point) != nil)
    }
}

// MARK: - Dateityp-Erkennung

@Suite(.serialized)
struct DocumentViewerContentKindTests {

    @Test func mapsKnownExtensionsToTheirNativeRenderer() {
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.png")) == .image)
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.pdf")) == .pdf)
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.csv")) == .table)
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.tsv")) == .table)
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.mp3")) == .audio)
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.mp4")) == .video)
        if case .text(.officeOpenXML) = DocumentViewerContentFactory.kind(
            for: URL(fileURLWithPath: "/tmp/a.docx")) {
            // erwartet
        } else {
            Issue.record("docx sollte als formatiertes Textdokument erkannt werden")
        }
        #expect(DocumentViewerContentFactory.kind(for: URL(fileURLWithPath: "/tmp/a.xlsx")) == .quickLook)
    }
}

// MARK: - Canvas-Integration

@Suite(.serialized)
@MainActor
struct DocumentViewerCanvasIntegrationTests {

    private func makeWindowWithCanvas(
        workspace: DocumentViewerWorkspace
    ) -> (NSWindow, NSScrollView, DocumentViewerCanvasView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.hasVerticalScroller = true
        let document = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 800, height: 1_200))
        scrollView.documentView = document
        window.contentView = scrollView

        let canvas = DocumentViewerCanvasView(workspace: workspace)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 1_200)
        document.addSubview(canvas)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()

        return (window, scrollView, canvas)
    }

    @Test func canvasAddsOverlappingViewersAndRemovesThemAgain() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerCanvas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.txt")
        let second = folder.appendingPathComponent("second.txt")
        try Data("erste Datei".utf8).write(to: first)
        try Data("zweite Datei".utf8).write(to: second)

        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: 500, canvasWidth: 800)
        let (window, _, canvas) = makeWindowWithCanvas(workspace: workspace)
        defer {
            canvas.tearDown()
            window.close()
        }

        let ids = workspace.addViewers(for: [first, second])
        #expect(ids.count == 2)
        #expect(canvas.viewerFrames.count == 2)

        // Beide Viewer übereinander: der zuletzt geöffnete (höchster zOrder)
        // gewinnt die Trefferprüfung.
        let overlap = CGRect(x: 50, y: 50, width: 400, height: 300)
        for id in ids {
            workspace.commitFrame(overlap, for: id)
        }
        canvas.updateFromWorkspaceIfNeeded()
        let hit = canvas.viewerContainer(atCanvasPoint: CGPoint(x: 100, y: 100))
        #expect(hit != nil)
        #expect(hit?.id == ids[1])

        // Freie Fläche bleibt durchlässig.
        #expect(canvas.hitTest(NSPoint(x: 790, y: 1_100)) == nil)

        // X schließt ausschließlich den obersten Viewer.
        canvas.closeViewerFromKeyboard(try #require(hit))
        #expect(workspace.viewerCount == 1)
        #expect(canvas.viewerFrames.count == 1)
        #expect(workspace.item(withID: ids[1]) == nil)
        #expect(workspace.item(withID: ids[0]) != nil)
    }

    @Test func canvasCommitUpdatesContentHeightAndTrimShrinksIt() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerCanvasHeight-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("document.txt")
        try Data("Inhalt".utf8).write(to: file)

        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: 500, canvasWidth: 800)
        let (window, scrollView, canvas) = makeWindowWithCanvas(workspace: workspace)
        defer {
            canvas.tearDown()
            window.close()
        }

        let id = workspace.addViewers(for: [file]).first!
        canvas.updateFromWorkspaceIfNeeded()
        workspace.ensureContentHeight(deepestBottom: 900, headroom: 0)
        #expect(workspace.contentHeight >= 1_000)

        workspace.commitFrame(CGRect(x: 20, y: 900, width: 300, height: 200), for: id)
        workspace.trimContentHeight()
        // Unterkante 1.100 + 100 Punkte Freiraum.
        #expect(workspace.contentHeight == 1_200)

        // Erst dorthin scrollen, dann ist der Viewer auch sichtbar/trefbar.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 600))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let container = try #require(canvas.viewerContainer(atCanvasPoint: CGPoint(x: 100, y: 950)))
        canvas.closeViewerFromKeyboard(container)
        #expect(workspace.viewerCount == 0)
        #expect(workspace.contentHeight == 500)
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Container-Treffer & Zoom

@Suite(.serialized)
@MainActor
struct DocumentViewerContainerTests {

    private func makeTextContainer() throws -> (DocumentViewerContainerView, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerContainer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("content.txt")
        try Data("Auswählbarer Text".utf8).write(to: file)
        let item = DocumentViewerItem(
            id: UUID(), url: file, frame: CGRect(x: 0, y: 0, width: 320, height: 240), zOrder: 1)
        let container = DocumentViewerContainerView(item: item)
        container.frame = item.frame
        container.layoutSubtreeIfNeeded()
        return (container, file)
    }

    @Test func commandDragHitsContainerButEdgesKeepPriority() throws {
        let (container, file) = try makeTextContainer()
        defer {
            container.close()
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }

        let center = NSPoint(x: 160, y: 120)
        let normalHit = container.hitTest(center)
        #expect(normalHit != nil)
        #expect(normalHit !== container)

        container.forcesCommandHitTestingForTests = true
        #expect(container.hitTest(center) === container)

        // Ecken und Kanten haben Vorrang, auch mit ⌘.
        let cornerHit = container.hitTest(NSPoint(x: 3, y: 3))
        #expect(cornerHit != nil)
        #expect(cornerHit !== container)
    }

    @Test func textViewerKeepsTextSelectableButReadOnly() throws {
        let (container, file) = try makeTextContainer()
        defer {
            container.close()
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        let text = try #require(container.contentAdapterForTesting as? DocumentViewerTextContentView)
        #expect(text.isReadOnlySelectableForTesting)
    }

    @Test func scaledContentZoomKeepsAnchorPointStable() {
        let child = NSView(frame: .zero)
        let scaled = DocumentViewerScaledContentView(contentView: child)
        scaled.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        scaled.layout()

        let anchor = CGPoint(x: 100, y: 75)
        let before = child.frame
        let u = (anchor.x - before.minX) / before.width
        let v = (anchor.y - before.minY) / before.height

        scaled.zoom(by: 2, at: anchor)
        let after = child.frame
        let newU = (anchor.x - after.minX) / after.width
        let newV = (anchor.y - after.minY) / after.height

        #expect(after.width > before.width)
        #expect(abs(u - newU) < 0.001)
        #expect(abs(v - newV) < 0.001)
    }

    @Test func canvasScrollDownMovesVisibleRectAndReturnsActualDelta() {
        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: 600, canvasWidth: 800)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let document = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 800, height: 1_200))
        scrollView.documentView = document
        window.contentView = scrollView
        let canvas = DocumentViewerCanvasView(workspace: workspace)
        canvas.frame = NSRect(x: 0, y: 0, width: 800, height: 1_200)
        document.addSubview(canvas)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        defer {
            canvas.tearDown()
            window.close()
        }

        let moved = canvas.scrollContentDown(by: 120)
        #expect(moved > 0)
        #expect(scrollView.contentView.bounds.origin.y > 0)
    }
}

// MARK: - Laden realer Dokumentformate

@Suite(.serialized)
@MainActor
struct DocumentViewerDocumentLoadingTests {

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentViewerFormats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func wordDocumentLoadsAsFormattedSelectableText() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("word-test.docx")
        let attributed = NSAttributedString(
            string: "Word Test\nZweite Zeile",
            attributes: [.font: NSFont.systemFont(ofSize: 18)]
        )
        let data = try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
        )
        try data.write(to: url)

        let result = DocumentViewerTextLoader.load(url: url, format: .officeOpenXML)
        guard case .rich(let loaded) = result else {
            Issue.record("docx sollte als formatierter Text geladen werden")
            return
        }
        #expect(loaded.string.contains("Word Test"))
    }

    @Test func tableLoaderReadsCSVWithSemicolonAndQuotes() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("table.csv")
        try Data("Name;Notiz\n\"Müller, Anna\";\"sagt \"\"Hallo\"\"\"\n".utf8).write(to: url)

        let result = DocumentViewerTableLoader.load(url: url)
        guard case .success(let table) = result else {
            Issue.record("CSV sollte lesbar sein")
            return
        }
        #expect(table.header == ["Name", "Notiz"])
        #expect(table.rows == [["Müller, Anna", "sagt \"Hallo\""]])
        #expect(table.truncated == false)
    }

    @Test func factorySelectsNativeAdapterForEachFormat() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let textURL = folder.appendingPathComponent("note.txt")
        try Data("Notiz".utf8).write(to: textURL)
        let csvURL = folder.appendingPathComponent("table.csv")
        try Data("a,b\n1,2\n".utf8).write(to: csvURL)

        let textAccess = DocumentViewerFileAccess(url: textURL)
        let textAdapter = DocumentViewerContentFactory.makeAdapter(for: textURL, access: textAccess)
        #expect(textAdapter is DocumentViewerTextContentView)
        textAdapter.teardown()
        textAccess.end()

        let tableAccess = DocumentViewerFileAccess(url: csvURL)
        let tableAdapter = DocumentViewerContentFactory.makeAdapter(for: csvURL, access: tableAccess)
        #expect(tableAdapter is DocumentViewerTableContentView)
        tableAdapter.teardown()
        tableAccess.end()

        let missingURL = folder.appendingPathComponent("does-not-exist.pdf")
        let missingAccess = DocumentViewerFileAccess(url: missingURL)
        let missingAdapter = DocumentViewerContentFactory.makeAdapter(for: missingURL, access: missingAccess)
        #expect(missingAdapter is DocumentViewerHintContentView)
        missingAdapter.teardown()
        missingAccess.end()
    }
}
