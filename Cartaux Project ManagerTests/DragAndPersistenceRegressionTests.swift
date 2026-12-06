import AppKit
import AVFoundation
import Foundation
import Testing
@testable import Cartaux_Project_Manager

@MainActor
struct DragAndPersistenceRegressionTests {
    @Test func virtualFolderDragPreservesResolvedChildrenAndRejectsEmptyFolderFallback() {
        let view = AssetInteractionNSView(frame: .zero)
        view.isFolder = true
        view.currentURL = URL(fileURLWithPath: "/fixture/project")
        let children = [URL(fileURLWithPath: "/fixture/project/a.mov"), URL(fileURLWithPath: "/fixture/project/b.wav")]
        view.selectedURLsProvider = { children }
        #expect(view.resolvedDragURLs() == children)
        view.selectedURLsProvider = { [] }
        #expect(view.resolvedDragURLs().isEmpty)
        view.isFolder = false
        #expect(view.resolvedDragURLs() == [view.currentURL])
    }

    private func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    private func withDragFixture(_ body: (NSWindow, FileDragAnchorView, FileDragAnchorView) throws -> Void) rethrows {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = FileDragAnchorView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let second = FileDragAnchorView(frame: NSRect(x: 100, y: 0, width: 100, height: 100))
        first.fileURLProvider = { URL(fileURLWithPath: "/tmp/first.wav") }
        second.fileURLProvider = { URL(fileURLWithPath: "/tmp/second.wav") }
        window.contentView!.addSubview(first)
        window.contentView!.addSubview(second)
        try body(window, first, second)
    }

    @Test func fastDragOutsideOriginalRowKeepsOriginalFile() {
        withDragFixture { window, first, second in
            var urls: [URL] = []
            let controller = FileDragController(observesEvents: false) { _, url, _ in urls.append(url); return true }
            controller.register(first)
            controller.register(second)
            controller.handle(event(.leftMouseDown, x: 99, y: 50, window: window))
            #expect(controller.handle(event(.leftMouseDragged, x: 180, y: 50, window: window)) == nil)
            controller.handle(event(.leftMouseDragged, x: 280, y: 50, window: window))
            #expect(urls.map(\.lastPathComponent) == ["first.wav"])
        }
    }

    @Test func clicksAndDragsStartedElsewhereDoNotStartFileDrag() {
        withDragFixture { window, first, _ in
            var count = 0
            let controller = FileDragController(observesEvents: false) { _, _, _ in count += 1; return true }
            controller.register(first)
            controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
            controller.handle(event(.leftMouseDragged, x: 51, y: 50, window: window))
            controller.handle(event(.leftMouseUp, x: 51, y: 50, window: window))
            controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
            controller.handle(event(.leftMouseDown, x: 300, y: 50, window: window))
            controller.handle(event(.leftMouseDragged, x: 50, y: 50, window: window))
            #expect(count == 0)
        }
    }

    @Test func subsequentDragWorksAfterSessionEndsWithoutMouseUp() {
        withDragFixture { window, first, _ in
            var count = 0
            let controller = FileDragController(observesEvents: false) { _, _, _ in count += 1; return true }
            controller.register(first)
            for _ in 0..<3 {
                controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
                controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
                controller.resetPress()
            }
            #expect(count == 3)
        }
    }

    @Test func hiddenOrDetachedRowsCannotStartDrag() {
        withDragFixture { window, first, _ in
            var count = 0
            let controller = FileDragController(observesEvents: false) { _, _, _ in count += 1; return true }
            controller.register(first)
            first.isHidden = true
            controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
            controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
            first.isHidden = false
            controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
            first.removeFromSuperview()
            controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
            #expect(count == 0)
        }
    }

    @Test func rowHitAreaNeverExtendsBeyondItsBounds() {
        withDragFixture { _, first, second in
            #expect(first.covers(NSPoint(x: 50, y: 50)))
            #expect(!first.covers(NSPoint(x: 150, y: 50)))
            #expect(!second.covers(NSPoint(x: -1, y: 50)))
        }
    }

    @Test func nativeSessionStartsBeforeSelectionCanDetachRow() {
        withDragFixture { window, first, _ in
            var attachedAtStart = false
            let controller = FileDragController(observesEvents: false) { anchor, _, _ in
                attachedAtStart = anchor.window === window
                return true
            }
            controller.register(first)
            first.onDragStart = { first.removeFromSuperview() }
            controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
            controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
            #expect(attachedAtStart)
            #expect(first.window == nil)
        }
    }

    @Test func filePayloadHasImmediateURLsAndNoPhantomItems() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DragPayload-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = [folder.appendingPathComponent("音楽 & sound 1.wav"), folder.appendingPathComponent("clip.mov")]
        for url in urls { try Data([1, 2, 3]).write(to: url) }
        let reference = DraggedAssetReference(assetIDs: [UUID(), UUID()], sourceProjectID: UUID(), clientID: UUID())
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let items = urls.enumerated().map { index, url in
            NativeDragPayload.item(for: url, assetReference: index == 0 ? reference : nil)
        }
        #expect(items.map { $0.string(forType: .fileURL) } == urls.map { Optional($0.absoluteString) })
        #expect(board.writeObjects(items))
        #expect(board.pasteboardItems?.count == 2)
        #expect(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] == urls)
        let data = try #require(board.data(forType: .cartauxAssetReference))
        #expect(try JSONDecoder().decode(DraggedAssetReference.self, from: data) == reference)
    }

    @Test func nativePayloadPreservesWebLinks() {
        let url = URL(string: "https://example.com/path?q=1")!
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(board.writeObjects([NativeDragPayload.item(for: url)]))
        #expect(board.readObjects(forClasses: [NSURL.self]) as? [URL] == [url])
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CartauxRegression-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test func freshDatabaseIsEmpty() throws {
        try withFolder { root in
            let clients = try ProjectDatabaseStore.loadAllSynchronously(from: root)
            #expect(clients.isEmpty)
        }
    }

    @Test func corruptManifestThrowsAndLeavesBytesIntact() throws {
        try withFolder { root in
            let url = root.appendingPathComponent("manifest.json")
            let original = Data("{broken".utf8)
            try original.write(to: url)
            #expect(throws: (any Error).self) { try ProjectDatabaseStore.loadAllSynchronously(from: root) }
            #expect(try Data(contentsOf: url) == original)
        }
    }

    @Test func missingManifestWithClientFilesIsNotAnEmptyDatabase() throws {
        try withFolder { root in
            let folder = root.appendingPathComponent("clients")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("orphan.json"))
            #expect(throws: (any Error).self) { try ProjectDatabaseStore.loadAllSynchronously(from: root) }
        }
    }

    @Test func missingAndCorruptClientFilesAreReported() throws {
        try withFolder { root in
            let id = UUID()
            let manifest = "[{\"id\":\"\(id)\",\"name\":\"Fixture\",\"tags\":[]}]"
            try Data(manifest.utf8).write(to: root.appendingPathComponent("manifest.json"))
            #expect(throws: (any Error).self) { try ProjectDatabaseStore.loadAllSynchronously(from: root) }
            let folder = root.appendingPathComponent("clients")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(id).json")
            try Data("{broken".utf8).write(to: url)
            #expect(throws: (any Error).self) { try ProjectDatabaseStore.loadAllSynchronously(from: root) }
            try Data("{\"projects\":[]}".utf8).write(to: url)
            #expect(try ProjectDatabaseStore.loadAllSynchronously(from: root).map(\.id) == [id])
        }
    }

    @Test func corruptLibraryThrowsInsteadOfReturningEmpty() throws {
        try withFolder { root in
            let url = root.appendingPathComponent("library.json")
            #expect(try MediaLibraryStore.loadSynchronously(from: url) == MediaLibrary())
            try Data("bad json".utf8).write(to: url)
            #expect(throws: (any Error).self) { try MediaLibraryStore.loadSynchronously(from: url) }
        }
    }

    @Test func hashRequiresSuccessfulCompleteRead() throws {
        try withFolder { root in
            let url = root.appendingPathComponent("bytes.txt")
            try Data("abc".utf8).write(to: url)
            #expect(FileSystemService.hashFile(at: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            #expect(FileSystemService.hashFile(at: root) == nil) // Opening a directory can succeed; reading it fails.
            #expect(FileSystemService.hashFile(at: root.appendingPathComponent("missing")) == nil)
        }
    }
    @Test func waveformIncludesFinalPartialBucketAndShortFiles() {
        var accumulator = WaveformPeakAccumulator(totalFrames: 11, sampleCount: 3)
        for _ in 0..<10 { accumulator.append(meanSquare: 0) }
        accumulator.append(meanSquare: 1)
        #expect(accumulator.normalizedPeaks == [0, 0, 1])
        #expect(accumulator.completedBucketCount == 3)
        var short = WaveformPeakAccumulator(totalFrames: 2, sampleCount: 200)
        short.append(meanSquare: 1)
        short.append(meanSquare: 1)
        #expect(short.normalizedPeaks == [1, 1])
    }

    @Test func waveformUsesRMSAndHandlesSilence() {
        var accumulator = WaveformPeakAccumulator(totalFrames: 4, sampleCount: 2)
        for energy in [1.0, 1.0, 0.25, 0.25] { accumulator.append(meanSquare: energy) }
        #expect(accumulator.normalizedPeaks == [1, 0.5])
        var silence = WaveformPeakAccumulator(totalFrames: 3, sampleCount: 3)
        for energy in [Double.nan, 0, Double.infinity] { silence.append(meanSquare: energy) }
        #expect(silence.normalizedPeaks == [0, 0, 0])
    }

    @Test func simulatedDropReportsAllFiles() {
        let info = SimulatedFileDraggingInfo(fileURLs: [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")],
                                           destinationWindow: nil, locationInWindow: .zero)
        #expect(info.numberOfValidItemsForDrop == 2)
    }

    @Test func audioRenderRejectsOverwritingSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioSource-\(UUID()).wav")
        let bytes = Data("original".utf8)
        try bytes.write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try await AudioTrimRenderer.render(plan: AudioTrimPlan(originalDuration: 1), sourceURL: root,
                                               destinationURL: root, format: .linearPCM(fileExtension: "wav"))
            Issue.record("Rendering onto the source should fail")
        } catch { }
        #expect(try Data(contentsOf: root) == bytes)
    }

    @Test func cancelledAudioRenderLeavesDestinationUntouched() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CancelledAudio-\(UUID()).wav")
        let bytes = Data("existing output".utf8)
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await AudioTrimRenderer.render(plan: AudioTrimPlan(originalDuration: 1),
                                               sourceURL: url.appendingPathExtension("source"),
                                               destinationURL: url, format: .linearPCM(fileExtension: "wav"))
        }
        do {
            try await task.value
            Issue.record("Cancelled export should throw")
        } catch is CancellationError { } catch { Issue.record("Unexpected error: \(error)") }
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test func audioRenderProducesCompletePCMFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioExport-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.wav")
        let destination = root.appendingPathComponent("trim.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: source, settings: format.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            for frame in 0..<44_100 { buffer.floatChannelData![0][frame] = Float(sin(Double(frame) * 0.1)) * 0.5 }
            try file.write(from: buffer)
        }
        try await AudioTrimRenderer.render(plan: AudioTrimPlan(originalDuration: 1), sourceURL: source,
                                           destinationURL: destination, format: .linearPCM(fileExtension: "wav"))
        let output = try AVAudioFile(forReading: destination)
        #expect(abs(Int(output.length) - 44_100) <= 1)
    }

    @Test func concurrentNativeDragIsRejectedAndNextDragWorksAfterFinish() {
        let gate = NativeDragSessionGate()
        #expect(gate.claim())
        #expect(!gate.claim())
        gate.finish()
        #expect(gate.claim())
        gate.finish()
        #expect(!gate.isActive)
    }

    @Test func rejectedDragDoesNotSelectOrBlockNextPress() {
        withDragFixture { window, first, _ in
            var selections = 0
            var attempts = 0
            first.onDragStart = { selections += 1 }
            let controller = FileDragController(observesEvents: false) { _, _, _ in
                attempts += 1
                return attempts > 1
            }
            controller.register(first)
            for _ in 0..<2 {
                controller.handle(event(.leftMouseDown, x: 50, y: 50, window: window))
                controller.handle(event(.leftMouseDragged, x: 80, y: 50, window: window))
            }
            #expect(attempts == 2)
            #expect(selections == 1)
        }
    }

    @Test func transfersNeverOverwriteCollisionsOrDeleteTheirSource() throws {
        try withFolder { root in
            let source = root.appendingPathComponent("source")
            let target = root.appendingPathComponent("target")
            try Data("source".utf8).write(to: source)
            try Data("target".utf8).write(to: target)
            for move in [true, false] {
                #expect(throws: (any Error).self) {
                    try FileTransferBatch.perform([FileTransfer(source: source, destination: target)], move: move)
                }
                try FileTransferBatch.perform([FileTransfer(source: source, destination: source)], move: move)
                #expect(try Data(contentsOf: source) == Data("source".utf8))
                #expect(try Data(contentsOf: target) == Data("target".utf8))
            }
        }
    }

    @Test func failedFolderTransferRollsBackCompletedFiles() throws {
        try withFolder { root in
            let source = root.appendingPathComponent("first")
            let target = root.appendingPathComponent("target")
            try Data("original".utf8).write(to: source)
            let transfers = [FileTransfer(source: source, destination: target),
                             FileTransfer(source: root.appendingPathComponent("missing"), destination: root.appendingPathComponent("other"))]
            for move in [true, false] {
                #expect(throws: (any Error).self) { try FileTransferBatch.perform(transfers, move: move) }
                #expect(try Data(contentsOf: source) == Data("original".utf8))
                #expect(!FileManager.default.fileExists(atPath: target.path))
            }
        }
    }

    @Test func reversingMoveBatchRestoresFilesAndCanBeRepeated() throws {
        try withFolder { root in
            let source = root.appendingPathComponent("first")
            let target = root.appendingPathComponent("target")
            try Data("original".utf8).write(to: source)
            let transfers = [FileTransfer(source: source, destination: target)]
            for _ in 0..<2 {
                try FileTransferBatch.perform(transfers, move: true)
                #expect(!FileManager.default.fileExists(atPath: source.path))
                try FileTransferBatch.perform(transfers.reversed().map(\.reversed), move: true)
                #expect(try Data(contentsOf: source) == Data("original".utf8))
                #expect(!FileManager.default.fileExists(atPath: target.path))
            }
        }
    }

    @Test func transferPlanReservesSiblingNamesAndPreservesMoveIdentity() throws {
        try withFolder { root in
            let target = root.appendingPathComponent("target")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data([1]).write(to: target.appendingPathComponent("clip.wav"))
            let first = ProjectAsset(title: "First", type: .file, pathOrURL: "clip.wav")
            let second = ProjectAsset(title: "Second", type: .file, pathOrURL: "clip.wav")
            let folder = ProjectAsset(title: "Folder", type: .folder, children: [first, second])
            let move = try AssetFileTransferPlan.prepare(folder, source: root, destination: target, move: true)
            #expect(move.asset.id == folder.id)
            #expect(move.asset.children?.map(\.id) == [first.id, second.id])
            #expect(move.transfers.map { $0.destination.lastPathComponent } == ["clip (2).wav", "clip (3).wav"])
            let copy = try AssetFileTransferPlan.prepare(folder, source: root, destination: target, move: false)
            #expect(copy.asset.id != folder.id)
            #expect(copy.asset.children?.first?.id != first.id)
            #expect(copy.asset.children?.last?.id != second.id)
        }
    }

    @Test func invalidFilePathsCannotMoveProjectFolderOrEscapeIt() throws {
        try withFolder { root in
            for name in ["", ".", "..", "../outside.wav", "/tmp/outside.wav"] {
                let asset = ProjectAsset(title: "Bad path", type: .file, pathOrURL: name)
                #expect(throws: (any Error).self) {
                    try AssetFileTransferPlan.prepare(asset, source: root, destination: root, move: true)
                }
            }
            let link = ProjectAsset(title: "Link", type: .link, pathOrURL: "https://example.com")
            let plan = try AssetFileTransferPlan.prepare(link, source: root, destination: root, move: true)
            #expect(plan.transfers.isEmpty)
            #expect(plan.asset == link)
        }
    }

    @Test func failedFileUndoCanBeRetriedWithoutChangingModel() async throws {
        let undo = UndoService()
        var value = 2
        var fileAvailable = false
        undo.recordModelChange(before: 1, after: 2, summary: { "Move" }, restore: { value = $0 })
        undo.attachFileUndo(undo: { fileAvailable ? .done : .failed("Temporarily unavailable") }, redo: { .done })
        for _ in 0..<100 where !undo.canUndo { await Task.yield() }
        #expect(undo.canUndo)
        #expect(undo.undo())
        #expect(value == 2)
        #expect(undo.canUndo)
        fileAvailable = true
        #expect(undo.undo())
        #expect(value == 1)
        #expect(!undo.canUndo)
        undo.removeAll()
    }

}
