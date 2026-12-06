import Testing
import AppKit
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct NativeDragPresentationTests {
    @Test func previewStaysAtPointerRatherThanSourceTileCenter() {
        let url = URL(fileURLWithPath: "/tmp/pointer-test.wav")
        for pointer in [NSPoint(x: 4, y: 10), NSPoint(x: 900, y: 40), NSPoint(x: -50, y: 600)] {
            let item = NativeDragPresentation.item(for: url, at: pointer)
            #expect(item.draggingFrame.size == NSSize(width: 48, height: 48))
            #expect(item.draggingFrame.midX == pointer.x)
            #expect(item.draggingFrame.midY == pointer.y)
        }
    }

    @Test func largeSelectionsHaveBoundedPreviewOffsetsAndImmediatePayloads() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let pointer = NSPoint(x: 600, y: 100)
        let reference = DraggedAssetReference(assetIDs: [UUID()], sourceProjectID: UUID(), clientID: UUID())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DragPresentation-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = (0..<100).map { folder.appendingPathComponent("音楽 & Sound \($0).wav") }
        for url in urls { try Data([0]).write(to: url) }
        let items = urls.enumerated().map { index, url in
            NativeDragPresentation.item(for: url, at: pointer, index: index,
                                        assetReference: index == 0 ? reference : nil)
        }
        for item in items {
            #expect(item.draggingFrame.size == NSSize(width: 48, height: 48))
            #expect(abs(item.draggingFrame.midX - pointer.x) <= 8)
            #expect(abs(item.draggingFrame.midY - pointer.y) <= 8)
        }
        let payloads = try items.map { try #require($0.item as? NSPasteboardItem) }
        #expect(payloads.map { $0.string(forType: .fileURL) } == urls.map { Optional($0.absoluteString) })
        #expect(payloads.allSatisfy { item in !item.types.contains { $0.rawValue.localizedCaseInsensitiveContains("promise") } })
        #expect(board.writeObjects(payloads))
        #expect(board.pasteboardItems?.count == urls.count)
        #expect(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] == urls)
        #expect(try JSONDecoder().decode(DraggedAssetReference.self,
            from: #require(board.data(forType: .cartauxAssetReference))) == reference)
    }

    @Test func dragIconsAreRasterizedOncePerTypeAndNotResizedByRows() {
        let first = NativeDragPresentation.icon(for: URL(fileURLWithPath: "/tmp/first.wav"))
        let second = NativeDragPresentation.icon(for: URL(fileURLWithPath: "/tmp/second.WAV"))
        #expect(first === second)
        #expect(first.size == NSSize(width: 48, height: 48))
        #expect(!first.representations.isEmpty)
        #expect(first.representations.allSatisfy { !($0 is NSCustomImageRep) })
    }
}
