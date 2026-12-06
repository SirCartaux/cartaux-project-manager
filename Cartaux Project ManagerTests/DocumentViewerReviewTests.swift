import AppKit
import PDFKit
import Testing
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct DocumentViewerReviewTests {
    @Test func rightEdgesAndCornersCanShrinkWithoutMovingOppositeEdges() {
        let start = CGRect(x: 100, y: 100, width: 500, height: 400)
        for edges: DocumentViewerResizeEdges in [.right, [.right, .top], [.right, .bottom]] {
            let resized = DocumentViewerGeometry.resized(start, edges: edges,
                by: CGSize(width: -150, height: 0), canvasWidth: 900)
            #expect(resized.width == 350)
            #expect(resized.minX == start.minX)
            #expect(resized.minY == start.minY)
            #expect(resized.maxY == start.maxY)
            let minimum = DocumentViewerGeometry.resized(start, edges: edges,
                by: CGSize(width: -1000, height: 0), canvasWidth: 900)
            #expect(minimum.width == DocumentViewerGeometry.minimumSize.width)
            #expect(minimum.minX == start.minX)
        }
    }

    @Test func edgeAutoscrollIsSmoothBidirectionalAndStaysInProject() {
        let viewport = CGRect(x: 100, y: 200, width: 700, height: 500)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 400, y: 450), viewport: viewport) == 0)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 400, y: 200), viewport: viewport) == 900)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 400, y: 700), viewport: viewport) == -900)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 90, y: 200), viewport: viewport) == 0)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 400, y: 256), viewport: viewport) == 0)
        #expect(DocumentViewerGeometry.autoScrollVelocity(pointer: CGPoint(x: 400, y: 100), viewport: viewport) == 900)
        #expect(DocumentViewerGeometry.clampedToCanvasWidth(
            CGRect(x: 20, y: 0, width: 0, height: 100), canvasWidth: 10).maxX <= 10)
    }

    @Test func nativeScrollSupportsBothDirectionsAndClampsAtTop() {
        let workspace = DocumentViewerWorkspace()
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let canvas = DocumentViewerCanvasView(workspace: workspace)
        canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 1400)
        scroll.documentView = canvas
        defer { canvas.tearDown() }
        let down = canvas.scrollContentDown(by: 240)
        #expect(abs(down - 240) < 1)
        let up = canvas.scrollContentDown(by: -100)
        #expect(abs(up + 100) < 1)
        _ = canvas.scrollContentDown(by: -2000)
        #expect(abs(canvas.visibleRectInCanvas()!.minY) < 1)
    }

    @Test func scalingPreservesNativeContentSizeAcrossZoomAndResize() {
        let child = NSView()
        let view = DocumentViewerScaledContentView(contentView: child)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layout()
        let originalBounds = child.bounds
        view.zoom(by: 2, at: CGPoint(x: 200, y: 150))
        #expect(child.bounds == originalBounds)
        #expect(child.frame.size == CGSize(width: 800, height: 600))
        view.frame.size = CGSize(width: 600, height: 400)
        view.layout()
        #expect(child.bounds == originalBounds)
        #expect(child.frame.size == CGSize(width: 800, height: 600))
    }

    @Test func zoomLimitsMatchNativeScrollViewLimits() {
        let scroll = DocumentViewerZoomingScrollView()
        scroll.minimumZoom = 0.35
        scroll.maximumZoom = 6
        #expect(scroll.minMagnification == 0.35)
        #expect(scroll.maxMagnification == 6)
    }

    @Test func legacyGermanTextDoesNotBecomeUTF16Garbage() throws {
        let data = try #require("Größe: „schön“".data(using: .windowsCP1252))
        #expect(DocumentViewerTextLoader.decode(data) == "Größe: „schön“")
        let utf16 = try #require("Größe".data(using: .utf16))
        #expect(DocumentViewerTextLoader.decode(utf16) == "Größe")
    }

    @Test func documentPackagesAreAcceptedButNormalFoldersAreNot() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("Notes.rtfd", isDirectory: true)
        let application = folder.appendingPathComponent("Some.app", isDirectory: true)
        try FileManager.default.createDirectory(at: document, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: application, withIntermediateDirectories: true)
        #expect(DocumentViewerDropResolver.sanitize([folder, document, application]) == [document])
    }

    @Test func pdfZoomPreservesPointOnActualPage() throws {
        let pdf = PDFDocument()
        let image = NSImage(size: NSSize(width: 1000, height: 1200))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1000, height: 1200).fill()
        image.unlockFocus()
        let page = try #require(PDFPage(image: image))
        pdf.insert(page, at: 0)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = DocumentViewerPDFView(frame: CGRect(x: 0, y: 0, width: 500, height: 400))
        window.contentView = view
        defer { window.close() }
        view.autoScales = false
        view.minScaleFactor = 0.1
        view.maxScaleFactor = 8
        view.document = pdf
        view.scaleFactor = 1
        view.layoutDocumentView()
        window.contentView?.layoutSubtreeIfNeeded()
        let anchor = CGPoint(x: 240, y: 190)
        let pointOnPage = view.convert(anchor, to: page)
        view.zoom(by: 1.5, at: anchor)
        let after = view.convert(pointOnPage, from: page)
        #expect(abs(after.x - anchor.x) < 2)
        #expect(abs(after.y - anchor.y) < 2)
    }

    @Test func draggingBackFromBoundaryKeepsOriginalPointerAnchor() throws {
        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: 600, canvasWidth: 800)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let canvas = DocumentViewerCanvasView(workspace: workspace)
        window.contentView = canvas
        canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let id = workspace.addViewers(for: [URL(fileURLWithPath: "/missing-review.txt")])[0]
        workspace.commitFrame(CGRect(x: 100, y: 100, width: 300, height: 250), for: id)
        canvas.updateFromWorkspaceIfNeeded()
        let viewer = try #require(canvas.viewerContainer(atCanvasPoint: CGPoint(x: 200, y: 200)))
        defer { canvas.tearDown(); window.close() }
        func event(_ type: NSEvent.EventType, x: CGFloat) -> NSEvent {
            let point = canvas.convert(CGPoint(x: x, y: 200), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        viewer.mouseDown(with: event(.leftMouseDown, x: 200))
        viewer.mouseDragged(with: event(.leftMouseDragged, x: -100))
        #expect(viewer.frame.minX == 0)
        viewer.mouseDragged(with: event(.leftMouseDragged, x: 0))
        #expect(viewer.frame.minX == 0)
        viewer.mouseDragged(with: event(.leftMouseDragged, x: 150))
        #expect(viewer.frame.minX == 50)
        viewer.mouseUp(with: event(.leftMouseUp, x: 150))
    }
}

@Suite(.serialized)
@MainActor
struct DocumentViewerSessionTests {
    /// GEÄNDERT (asynchrones Speichern): `suspendSession()` wartet nicht
    /// mehr auf die Platte. Die Disk-Prüfungen warten deshalb ausdrücklich
    /// auf den Writer-Abschluss – die alte synchrone Garantie wird nicht
    /// wegen dieses Tests konserviert.
    @Test func restoresSeparateProjectsAfterStoreAndWorkspaceRecreation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerSessions-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let client = UUID(), projectA = UUID(), projectB = UUID()
        let store = DocumentViewerSessionStore(directory: root)
        let workspace = DocumentViewerWorkspace()
        workspace.updateScrollMetrics(offset: 0, viewportHeight: 600, canvasWidth: 900)
        workspace.restoreSession(clientID: client, projectID: projectA, store: store)
        await workspace.waitForPendingRestore()
        let ids = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/photo.png"), URL(fileURLWithPath: "/tmp/note.txt")])
        let frame = CGRect(x: 90, y: 850, width: 450, height: 350)
        workspace.commitFrame(frame, for: ids[0])
        workspace.bringToFront(ids[0])
        let viewport = DocumentViewerViewportState(zoom: 2.5, offset: CGPoint(x: 120, y: 240))
        workspace.captureViewerState = { [ids[0]: viewport] }
        workspace.suspendSession()
        #expect(workspace.items.isEmpty)
        workspace.restoreSession(clientID: client, projectID: projectB, store: store)
        await workspace.waitForPendingRestore()
        #expect(workspace.items.isEmpty)
        let other = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/other.pdf")])[0]
        workspace.suspendSession()
        await store.flush()

        // A new store bypasses the in-memory cache and reads the atomic file.
        let fresh = DocumentViewerWorkspace()
        let diskStore = DocumentViewerSessionStore(directory: root)
        fresh.restoreSession(clientID: client, projectID: projectA, store: diskStore)
        await fresh.waitForPendingRestore()
        #expect(fresh.viewerCount == 2)
        #expect(fresh.item(withID: ids[0])?.frame == frame)
        #expect(fresh.viewport(for: ids[0]) == viewport)
        #expect(fresh.items.max(by: { $0.zOrder < $1.zOrder })?.id == ids[0])
        #expect(fresh.contentHeight == frame.maxY + 100)
        fresh.removeViewer(ids[1]) // Explicit close must remain closed next time.
        fresh.suspendSession()
        await diskStore.flush()
        fresh.restoreSession(clientID: client, projectID: projectA,
            store: DocumentViewerSessionStore(directory: root))
        await fresh.waitForPendingRestore()
        #expect(fresh.viewerCount == 1)
        #expect(fresh.item(withID: ids[1]) == nil)
        fresh.suspendSession()
        fresh.restoreSession(clientID: client, projectID: projectB, store: diskStore)
        await fresh.waitForPendingRestore()
        #expect(fresh.items.map(\.id) == [other])
        fresh.suspendSession()
    }

    // MARK: - Navigationspfad ohne Disk-Barriere

    /// Ein künstlich blockierter Writer darf `suspendSession()` und eine
    /// danach eingereihte Main-Actor-Aktion nicht aufhalten.
    @Test func suspendSessionNeverWaitsForABlockedWriter() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerBlocked-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); gate.signal() }
        let entered = FlagProbe()
        let store = DocumentViewerSessionStore(directory: root) { data, url in
            entered.set()
            gate.wait()
            try DocumentViewerSessionWriter.defaultSink(data, url)
        }
        let client = UUID(), project = UUID()
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: client, projectID: project, store: store)
        await workspace.waitForPendingRestore()
        workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/blocked.png")])
        workspace.suspendSession()
        #expect(workspace.items.isEmpty, "suspendSession must tear down without waiting for the writer")

        // The main actor is still free while the writer is blocked.
        var mainActorRan = false
        await Task { @MainActor in mainActorRan = true }.value
        #expect(mainActorRan)
        for _ in 0..<1000 where !entered.value { try await Task.sleep(for: .milliseconds(2)) }
        #expect(entered.value, "The writer should have started and be blocked")
        gate.signal()
        await store.flush()
        let reloaded = DocumentViewerWorkspace()
        reloaded.restoreSession(clientID: client, projectID: project,
                                store: DocumentViewerSessionStore(directory: root))
        await reloaded.waitForPendingRestore()
        #expect(reloaded.viewerCount == 1)
        #expect(reloaded.items.first?.url.lastPathComponent == "blocked.png")
    }

    /// A → B → A: Ein verspäteter Auftrag für ein FRÜHERES A darf den
    /// aktuellen Stand nicht überschreiben – auch nicht, wenn die
    /// Projekt-ID wieder übereinstimmt.
    @Test func lateLoadForEarlierProjectVisitIsIgnored() async throws {
        let store = DeferredSessionStore()
        let client = UUID(), projectA = UUID(), projectB = UUID()
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: client, projectID: projectA, store: store)
        await Self.waitForPendingLoads(store, count: 1)
        workspace.restoreSession(clientID: client, projectID: projectB, store: store)
        await Self.waitForPendingLoads(store, count: 2)
        workspace.restoreSession(clientID: client, projectID: projectA, store: store)
        await Self.waitForPendingLoads(store, count: 3)
        #expect(store.pendingLoads.count == 3)

        store.completeLoad(at: 2, with: .loaded(Self.preparedSession([UUID()])))
        await workspace.waitForPendingRestore()
        let applied = workspace.items.map(\.id)
        #expect(applied.count == 1)

        // Older requests now return late, one after the other.
        store.completeLoad(at: 0, with: .loaded(Self.preparedSession([UUID()])))
        store.completeLoad(at: 1, with: .loaded(Self.preparedSession([UUID(), UUID()])))
        for _ in 0..<20 { await Task.yield() }
        #expect(workspace.items.map(\.id) == applied, "A late older load must never replace the current state")
    }

    /// Verlassen, während der Restore noch läuft, darf eine vorhandene
    /// Sitzungsdatei nicht mit einer leeren Sitzung überschreiben.
    @Test func leavingBeforeRestoreFinishesDoesNotPersistAnEmptySession() async throws {
        let store = DeferredSessionStore()
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: UUID(), projectID: UUID(), store: store)
        await Self.waitForPendingLoads(store, count: 1)
        #expect(store.pendingLoads.count == 1)
        workspace.suspendSession()
        #expect(store.saveCount == 0, "An unfinished restore must not be persisted as an empty session")
        #expect(workspace.items.isEmpty)
        // Ladevorgang sauber beenden, damit der Task nicht hängen bleibt.
        store.completeLoad(at: 0, with: .missing)
        await workspace.waitForPendingRestore()
        #expect(store.saveCount == 0)
    }

    // MARK: - Regressionen aus dem Review (2026-11-01)

    /// Ein während des Ladens hinzugefügtes Dokument darf die gespeicherte
    /// Anordnung NICHT ersetzen: Basis und lokale Aktion werden
    /// zusammengeführt – auch wenn die Ansicht vorher verschwindet.
    @Test func addingDuringRestoreMergesWithTheStoredSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerMerge-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let client = UUID(), project = UUID()

        // 1) Ausgangssitzung mit zwei Viewern und einer Geometrie.
        let seedStore = DocumentViewerSessionStore(directory: root)
        let seed = DocumentViewerWorkspace()
        seed.restoreSession(clientID: client, projectID: project, store: seedStore)
        await seed.waitForPendingRestore()
        let existing = seed.addViewers(for: [
            URL(fileURLWithPath: "/tmp/existing-1.pdf"),
            URL(fileURLWithPath: "/tmp/existing-2.pdf")
        ])
        let existingFrame = CGRect(x: 80, y: 640, width: 420, height: 330)
        seed.commitFrame(existingFrame, for: existing[0])
        seed.suspendSession()
        await seedStore.flush()

        // 2) Leser, der auf Kommando wartet.
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); gate.signal() }
        let entered = FlagProbe()
        let store = DocumentViewerSessionStore(directory: root, read: { url in
            entered.set()
            gate.wait()
            return try Data(contentsOf: url)
        })
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: client, projectID: project, store: store)
        for _ in 0..<2000 where !entered.value { try await Task.sleep(for: .milliseconds(2)) }
        #expect(entered.value)

        // 3) Während des Ladens ein Dokument hinzufügen und die Ansicht
        //    sofort verlassen.
        let added = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/new-during-load.pdf")])[0]
        workspace.suspendSession()
        #expect(workspace.items.isEmpty)

        // 4) Leser freigeben: Der Zusammenführungs-Task schreibt Basis + neu.
        gate.signal()
        await workspace.waitForPendingRestore()
        await store.flush()

        // 5) Frischer Store liest das Ergebnis.
        let finalStore = DocumentViewerSessionStore(directory: root)
        let fresh = DocumentViewerWorkspace()
        fresh.restoreSession(clientID: client, projectID: project, store: finalStore)
        await fresh.waitForPendingRestore()
        #expect(fresh.viewerCount == 3, "Existing and newly added viewers must both survive")
        #expect(fresh.item(withID: existing[0])?.frame == existingFrame)
        #expect(fresh.item(withID: existing[1]) != nil)
        #expect(fresh.item(withID: added)?.url.lastPathComponent == "new-during-load.pdf")
    }

    /// Ein zwischenzeitlich gespeicherter Stand muss AUCH für einen zweiten
    /// Aufrufer gelten, der sich demselben Leseauftrag anschließt.
    @Test func joinedReaderSeesTheNewestSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerJoined-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = UUID(), project = UUID()

        // Alte Sitzung von der Platte.
        let oldSession = DocumentViewerSavedSession(items: [
            DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/old.pdf"),
                frame: CGRect(x: 10, y: 10, width: 300, height: 200), zOrder: 1)
        ], scrollOffset: 100)
        let fileURL = root.appendingPathComponent("\(client.uuidString)-\(project.uuidString).json")
        try JSONEncoder().encode(oldSession).write(to: fileURL)

        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); gate.signal() }
        let entered = FlagProbe()
        let store = DocumentViewerSessionStore(directory: root, read: { _ in
            entered.set()
            gate.wait()
            return try JSONEncoder().encode(oldSession)
        })

        let first = Task { await store.loadSession(clientID: client, projectID: project) }
        for _ in 0..<2000 where !entered.value { try await Task.sleep(for: .milliseconds(2)) }
        #expect(entered.value)
        let second = Task { await store.loadSession(clientID: client, projectID: project) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(store.inFlightLoadCount == 1, "The second caller must join the running read")

        // Während beide warten, wird ein NEUERER Stand gespeichert.
        let newSession = DocumentViewerSavedSession(items: [
            DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/new.pdf"),
                frame: CGRect(x: 20, y: 20, width: 320, height: 240), zOrder: 1)
        ], scrollOffset: 999)
        store.save(newSession, clientID: client, projectID: project)

        gate.signal()
        let firstResult = await first.value
        let secondResult = await second.value
        #expect(firstResult.preparedSession?.scrollOffset == 999)
        #expect(secondResult.preparedSession?.scrollOffset == 999,
                "A joined reader must not return the stale on-disk session")
        await store.flush()
    }

    /// Ein Ladefehler darf die vorhandene Datei nicht durch einen
    /// Teilstand ersetzen.
    @Test func loadFailureDuringAddDoesNotOverwriteTheStoredSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerFail-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let client = UUID(), project = UUID()
        let fileURL = root.appendingPathComponent("\(client.uuidString)-\(project.uuidString).json")
        let original = DocumentViewerSavedSession(items: [
            DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/original.pdf"),
                frame: CGRect(x: 10, y: 10, width: 300, height: 200), zOrder: 1)
        ], scrollOffset: 42)
        try JSONEncoder().encode(original).write(to: fileURL)
        let originalData = try Data(contentsOf: fileURL)

        let store = DocumentViewerSessionStore(directory: root, read: { _ in
            struct Boom: Error {}
            throw Boom()
        })
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: client, projectID: project, store: store)
        await workspace.waitForPendingRestore()
        _ = workspace.addViewers(for: [URL(fileURLWithPath: "/tmp/added.pdf")])
        workspace.suspendSession()
        await workspace.waitForPendingRestore()
        await store.flush()

        #expect(try Data(contentsOf: fileURL) == originalData,
                "An unreadable session must not be replaced by a partial snapshot")
    }

    /// Eine fehlende Sitzung wird negativ gecacht; erst eine
    /// Invalidierung lässt einen späteren Save sichtbar werden.
    @Test func missingSessionIsNegativelyCachedUntilInvalidated() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerMissing-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let client = UUID(), project = UUID()
        let store = DocumentViewerSessionStore(directory: root)
        let first = await store.loadSession(clientID: client, projectID: project)
        guard case .missing = first else {
            Issue.record("Expected a missing session: \(first)")
            return
        }
        #expect(store.cachedSession(clientID: client, projectID: project) != nil)

        // A save makes the session available in memory immediately …
        store.save(DocumentViewerSavedSession(items: [
            DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/later.png"),
                frame: CGRect(x: 10, y: 10, width: 200, height: 200), zOrder: 1)
        ]), clientID: client, projectID: project)
        if case .loaded = store.cachedSession(clientID: client, projectID: project) {} else {
            Issue.record("A save must be visible in the memory cache immediately")
        }
        await store.flush()

        // … and an invalidation forces the disk path again.
        store.invalidate(clientID: client, projectID: project)
        #expect(store.cachedSession(clientID: client, projectID: project) == nil)
        let reloaded = await store.loadSession(clientID: client, projectID: project)
        guard case .loaded(let session) = reloaded else {
            Issue.record("Expected the flushed session from disk: \(reloaded)")
            return
        }
        #expect(session.items.count == 1)
    }

    /// Lässt die gerade gestarteten Lade-Tasks tatsächlich laufen, bis die
    /// erwartete Anzahl Anfragen beim Fake angekommen ist.
    private static func waitForPendingLoads(_ store: DeferredSessionStore, count: Int) async {
        for _ in 0..<500 where store.pendingLoads.count < count {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private static func preparedSession(_ ids: [UUID]) -> DocumentViewerPreparedSession {
        DocumentViewerPreparedSession(items: ids.enumerated().map { index, id in
            DocumentViewerPreparedItem(
                item: DocumentViewerSavedItem(id: id, url: URL(fileURLWithPath: "/tmp/\(id).txt"),
                    frame: CGRect(x: 40, y: 40, width: 320, height: 240), zOrder: index + 1),
                resolvedURL: URL(fileURLWithPath: "/tmp/\(id).txt"),
                bookmarkWasStale: false)
        })
    }

    @Test func scaledViewportRestoresEvenBeforeFirstLayout() throws {
        let first = DocumentViewerScaledContentView(contentView: NSView())
        first.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        first.layout()
        first.zoom(by: 2, at: CGPoint(x: 100, y: 75))
        let saved = try #require(first.viewportState)
        let child = NSView()
        let reopened = DocumentViewerScaledContentView(contentView: child)
        reopened.restoreViewport(saved)
        #expect(reopened.viewportState == saved)
        reopened.frame = first.frame
        reopened.layout()
        #expect(reopened.viewportState == saved)
        #expect(child.bounds.size == CGSize(width: 400, height: 300))
    }

    @Test func textViewportRestoresAfterAsynchronousLoading() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ViewerText-\(UUID()).txt")
        try (0..<400).map { "Zeile \($0): Auswählbarer Text" }.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = DocumentViewerTextContentView(url: url, format: .plain)
        text.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        let state = DocumentViewerViewportState(zoom: 1.8, offset: CGPoint(x: 20, y: 500))
        text.restoreViewport(state)
        defer { text.teardown() }
        for _ in 0..<100 {
            text.layoutSubtreeIfNeeded()
            if let scroll = text.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
               scroll.magnification > 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let restored = try #require(text.viewportState)
        if let scroll = text.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView,
           let document = scroll.documentView as? NSTextView {
            print("Text restore layout: \(document.frame) chars=\(document.string.count) container=\(String(describing: document.textContainer?.containerSize)) used=\(String(describing: document.textContainer.flatMap { document.layoutManager?.usedRect(for: $0) }))")
        }
        #expect(abs(restored.zoom - state.zoom) < 0.01)
        #expect(abs(restored.offset.y - state.offset.y) < 2, "Restored \(restored), expected \(state)")
    }

    @Test func invalidSavedFramesDoNotCreateBrokenViews() {
        let invalid = DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/a"),
            frame: CGRect(x: 0, y: 0, width: -10, height: 200), zOrder: 1)
        #expect(!invalid.isValid)
        #expect(!DocumentViewerViewportState(zoom: .infinity, offset: .zero).isValid)
    }
}

// MARK: - Test-Doubles für die Persistenz

/// Liefert Ladeergebnisse erst auf Kommando – so lassen sich
/// Rückkehr-Reihenfolgen (A → B → A) deterministisch prüfen.
@MainActor
private final class DeferredSessionStore: DocumentViewerSessionStoring {
    struct PendingLoad {
        let clientID: UUID
        let projectID: UUID
        let continuation: CheckedContinuation<DocumentViewerSessionLoadOutcome, Never>
    }

    private(set) var pendingLoads: [PendingLoad] = []
    private(set) var saveCount = 0
    private var cache: [String: DocumentViewerCachedSession] = [:]

    private func key(_ clientID: UUID, _ projectID: UUID) -> String {
        "\(clientID.uuidString)-\(projectID.uuidString)"
    }

    func cachedSession(clientID: UUID, projectID: UUID) -> DocumentViewerCachedSession? {
        cache[key(clientID, projectID)]
    }

    func loadSession(clientID: UUID, projectID: UUID) async -> DocumentViewerSessionLoadOutcome {
        await withCheckedContinuation { continuation in
            pendingLoads.append(PendingLoad(clientID: clientID, projectID: projectID,
                                            continuation: continuation))
        }
    }

    func completeLoad(at index: Int, with outcome: DocumentViewerSessionLoadOutcome) {
        guard pendingLoads.indices.contains(index) else { return }
        let pending = pendingLoads[index]
        if case .loaded(let session) = outcome {
            cache[key(pending.clientID, pending.projectID)] = .loaded(session)
        }
        pending.continuation.resume(returning: outcome)
    }

    func save(_ session: DocumentViewerSavedSession, clientID: UUID, projectID: UUID) {
        saveCount += 1
        cache[key(clientID, projectID)] = .loaded(DocumentViewerPreparedSession(
            items: session.items.map {
                DocumentViewerPreparedItem(item: $0, resolvedURL: $0.url, bookmarkWasStale: false)
            }, scrollOffset: session.scrollOffset))
    }

    func flush() async {}
    func flushSynchronously() {}
}

/// Thread-sicheres Ein-Flag-Orakel für Blockier-Tests (nie auf dem Main
/// Actor auf eine Semaphore warten).
private nonisolated final class FlagProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false
    func set() { lock.lock(); storage = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return storage }
}
