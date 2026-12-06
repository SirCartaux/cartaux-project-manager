import Testing
import SwiftUI
import AppKit
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct ProjectAssetPerformanceTests {
    @Test func scrollingLargeAssetListUpdatesOnlyPointerTarget() throws {
        let window = AssetTestWindow(contentRect: NSRect(x: 100, y: 100, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 40000))
        var hover: [Int: Bool] = [:]
        var infoCalls = 0
        var scrollCalls = 0
        let tiles = (0..<1000).map { index in
            let tile = AssetInteractionNSView(frame: NSRect(x: 20, y: index * 40, width: 200, height: 30))
            tile.onHoverStateChanged = { hover[index] = $0 }
            tile.onHoverInfo = { _, _, _ in infoCalls += 1 }
            tile.onScrollActivity = { scrollCalls += 1 }
            document.addSubview(tile)
            return tile
        }
        scroll.documentView = document
        window.contentView = scroll
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        let coordinator = AssetScrollHoverCoordinator.attach(to: scroll.contentView)
        defer {
            coordinator.detach(tiles[0]) // Release the extra test registration.
            window.contentView = nil
            window.close()
        }
        #expect(window.isKeyWindow)
        // Hold the pointer still while the document moves beneath it.
        scroll.contentView.postsBoundsChangedNotifications = false
        let point = tiles[0].convert(CGPoint(x: 20, y: 15), to: nil)
        coordinator.refreshHover(at: point)
        #expect(hover[0] == true)
        infoCalls = 0; scrollCalls = 0
        coordinator.refreshHover(at: point)
        #expect(infoCalls == 1)
        #expect(scrollCalls == 1, "1,000 retained tiles must produce only one scroll callback")

        scroll.contentView.scroll(to: CGPoint(x: 0, y: 40))
        infoCalls = 0; scrollCalls = 0
        coordinator.refreshHover(at: point)
        #expect(hover[0] == false)
        #expect(hover[1] == true, "Stationary-pointer hover must follow scrolling")
        #expect(infoCalls == 2) // Previous exits, new target enters.
        #expect(scrollCalls == 1)

        coordinator.refreshHover(at: CGPoint(x: -100, y: -100))
        #expect(hover[1] == false)
        #expect(coordinator.hoveredView == nil)
        print("Asset scroll regression: 1,000 tiles, 1 callback per tick; hover follows scrolling.")
    }

    @Test func swiftUITilesKeepHoverAndDeferDragResolutionUntilAnAction() throws {
        var urlRequests = 0
        var transferChecks = 0
        var hovered = false
        let root = ScrollView {
            VStack {
                Text("Asset fixture").frame(width: 220, height: 40)
                    .multiFileDrag(currentURL: URL(fileURLWithPath: "/tmp/fixture.psd"),
                        selectedURLs: { urlRequests += 1; return [] },
                        isSelected: false, onClick: {}, onDoubleClick: {}, onRename: {}, onDelete: {},
                        onHoverStateChanged: { hovered = $0 },
                        canDropOnTopEdge: { transferChecks += 1; return false })
                Color.clear.frame(height: 1000)
            }
        }
        let hosting = NSHostingView(rootView: root)
        let window = AssetTestWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = hosting
        window.orderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        func findTile(_ view: NSView) -> AssetInteractionNSView? {
            if let tile = view as? AssetInteractionNSView { return tile }
            for child in view.subviews { if let tile = findTile(child) { return tile } }
            return nil
        }
        let tile = try #require(findTile(hosting))
        let clip = try #require(tile.enclosingScrollView?.contentView)
        let coordinator = AssetScrollHoverCoordinator.attach(to: clip)
        defer { coordinator.detach(tile) }
        coordinator.refreshHover(at: tile.convert(CGPoint(x: 50, y: 20), to: nil))
        #expect(hovered, "Hit testing must reach SwiftUI's native asset overlay")
        #expect(urlRequests == 0)
        #expect(transferChecks == 0, "Layout and hover must not resolve upload selections")
        #expect(tile.canDropOnTopEdge() == false)
        #expect(transferChecks == 1)
    }

    @Test func assetTrackingAreaIsReusedAcrossLayoutPasses() throws {
        let tile = AssetInteractionNSView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        tile.updateTrackingAreas()
        let area = try #require(tile.trackingAreas.first)
        for width in 200..<300 {
            tile.setFrameSize(NSSize(width: width, height: 30))
            tile.updateTrackingAreas()
            #expect(tile.trackingAreas.count == 1)
            #expect(tile.trackingAreas.first === area)
        }
    }

    @Test func iconsLoadOffMainThreadAndConcurrentRequestsShareWork() async {
        let calls = IconLookupCalls()
        let cache = AssetAppIconCache { _, _ in
            calls.record()
            Thread.sleep(forTimeInterval: 0.03) // Simulate slow LaunchServices.
            return NSImage(size: NSSize(width: 18, height: 18))
        }
        #expect(cache.cachedIcon(forExtension: "psd") == nil)
        #expect(calls.count == 0, "Rendering may only read the memory cache")
        let requests = (0..<50).map { _ in Task { await cache.icon(forExtension: "PSD") } }
        for request in requests { #expect(await request.value != nil) }
        #expect(calls.count == 1)
        #expect(!calls.ranOnMainThread)
        #expect(cache.cachedIcon(forExtension: "psd") != nil)
        _ = await cache.icon(forExtension: "psd")
        #expect(calls.count == 1)
        print("Asset icon regression: 50 concurrent tiles, 1 background lookup.")
    }

    @Test func badgeFormatsSkipSystemLookupAndMissingIconsAreCached() async {
        let calls = IconLookupCalls()
        let cache = AssetAppIconCache { _, _ in calls.record(); return nil }
        for ext in ["png", "jpg", "mp4", "wav", "zip", ""] {
            #expect(await cache.icon(forExtension: ext) == nil)
        }
        #expect(calls.count == 0)
        #expect(await cache.icon(forExtension: "psd") == nil)
        #expect(await cache.icon(forExtension: "PSD") == nil)
        #expect(calls.count == 1, "Unavailable author icons must be negatively cached")
        #expect(!calls.ranOnMainThread)
    }
}

private nonisolated final class IconLookupCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0
    private var mainThread = false
    func record() {
        lock.lock(); defer { lock.unlock() }
        total += 1
        mainThread = mainThread || Thread.isMainThread
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return total }
    var ranOnMainThread: Bool { lock.lock(); defer { lock.unlock() }; return mainThread }
}

// The test runner need not steal keyboard focus from the user's current app.
private final class AssetTestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
