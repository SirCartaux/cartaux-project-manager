import Testing
import Observation
import SwiftUI
import AppKit
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct NavigationPerformanceTests {
    @Test func selectionChangeInvalidatesOnlyPreviousAndNextRow() {
        let mirror = SelectionMirror()
        let ids = (0..<1000).map { _ in UUID() }
        mirror.itemID = ids[0]
        let invalidations = NavigationInvalidations()
        for (index, id) in ids.enumerated() {
            withObservationTracking {
                _ = mirror.itemRow(for: id).isSelected
            } onChange: {
                invalidations.record(index)
            }
        }
        withObservationTracking {
            _ = mirror.clientRow(for: ids[0]).isSelected
        } onChange: {
            invalidations.record(-1)
        }
        mirror.itemID = ids[1]
        #expect(invalidations.indices == [0, 1])
        #expect(!mirror.itemRow(for: ids[0]).isSelected)
        #expect(mirror.itemRow(for: ids[1]).isSelected)
    }

    @Test func lazyRowsAndRepeatedSelectionStayConsistent() {
        let mirror = SelectionMirror()
        let id = UUID()
        mirror.clientID = id
        let state = mirror.clientRow(for: id)
        #expect(state.isSelected)
        #expect(state === mirror.clientRow(for: id))
        let invalidations = NavigationInvalidations()
        withObservationTracking {
            _ = state.isSelected
        } onChange: {
            invalidations.record(0)
        }
        mirror.clientID = id
        #expect(invalidations.indices.isEmpty)
        mirror.clientID = nil
        #expect(!state.isSelected)
        #expect(invalidations.indices == [0])
        mirror.clientID = id
        #expect(state.isSelected)
    }

    @Test func coldPinboardIsInteractiveBeforeAnyImageFinishesLoading() {
        let manager = ProjectManager()
        let client = Client(name: "Cold navigation fixture", pinboard: Pinboard(
            backgroundFileName: "not-loaded-background.png",
            images: [PinboardImage(fileName: "not-loaded-image.png", x: 250, y: 250)],
            texts: [PinboardText(content: "Available immediately", x: 100, y: 100)]))
        manager.clients = [client]
        let view = NSHostingView(rootView: ClientPinboardView(client: client, onNavigateToProject: { _ in })
            .environment(manager))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func hasCanvas(_ view: NSView) -> Bool {
            String(describing: type(of: view)).contains("PinboardDropInteractionNSView")
                || view.subviews.contains(where: hasCanvas)
        }
        #expect(hasCanvas(view), "The customer must open before background/image loading completes")
    }

    @Test func readyPinboardHasInteractiveContentOnFirstLayout() {
        let manager = ProjectManager()
        let client = Client(name: "Navigation fixture", pinboard: Pinboard(texts: [
            PinboardText(content: "Ready immediately", x: 100, y: 100)
        ]))
        // Do not load the real database: a new manager leaves saving disabled.
        manager.clients = [client]
        let view = NSHostingView(rootView: ClientPinboardView(client: client, onNavigateToProject: { _ in })
            .environment(manager))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        // No task yield/sleep: the board must exist before the async loader runs.
        func hasCanvas(_ view: NSView) -> Bool {
            String(describing: type(of: view)).contains("PinboardDropInteractionNSView")
                || view.subviews.contains(where: hasCanvas)
        }
        #expect(hasCanvas(view), "A ready customer's board must not start as a blank loading screen")
    }

    @Test func pinboardReadinessDoesNotDecodeAndRespectsInvalidation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-navigation-\(UUID()).png")
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        let cache = PinboardImageCache.shared
        defer { cache.invalidate(url: url); try? FileManager.default.removeItem(at: url) }
        #expect(cache.containsAll([]))
        #expect(!cache.containsAll([url])) // Existing file must not be decoded by a readiness check.
        await cache.preload(urls: [url])
        #expect(cache.containsAll([url]))
        #expect(!cache.containsAll([url, url.appendingPathExtension("missing")]))
        cache.invalidate(url: url)
        #expect(!cache.containsAll([url]))
    }

    @Test func customerSwitchRejectsStaleProjectAndKeepsOwnedItems() {
        let project = Project(name: "First project")
        let entry = MoneyEntry(date: Date(), amount: 50, source: .cash)
        let invoice = Invoice(number: "TEST", date: Date(), recipientName: "", recipientStreet: "",
            recipientPostalCode: "", recipientCity: "", issuerName: "", issuerStreet: "",
            issuerPostalCode: "", issuerCity: "", lineItems: [], paymentDetails: InvoicePaymentDetails(type: .bankTransfer))
        let owner = Client(name: "Owner", projects: [project], invoices: [invoice], moneyEntries: [entry])
        let other = Client(name: "Other", projects: [Project(name: project.name)])
        for item in [ProjectListItem.project(project), .invoice(invoice), .moneyEntry(entry)] {
            #expect(item.belongs(to: owner))
            #expect(!item.belongs(to: other))
        }
    }
}

private nonisolated final class NavigationInvalidations: @unchecked Sendable {
    private let lock = NSLock()
    private var values: Set<Int> = []
    var indices: Set<Int> { lock.withLock { values } }
    func record(_ index: Int) { lock.withLock { _ = values.insert(index) } }
}
