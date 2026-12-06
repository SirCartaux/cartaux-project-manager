import Testing
import SwiftUI
import AppKit
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct InputAndInvoiceRegressionTests {
    private final class FixtureWindow: NSWindow {
        var simulatedMouse = NSPoint(x: -1000, y: -1000)
        override var mouseLocationOutsideOfEventStream: NSPoint { simulatedMouse }
    }

    private func window() -> FixtureWindow {
        let window = FixtureWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func key(in window: NSWindow, code: UInt16 = 0, text: String = "a") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: text,
                        charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }

    @Test func projectSearchIgnoresOtherWindowsAndHiddenProjects() {
        let project = window(), settings = window()
        defer { project.close(); settings.close() }
        let scope = ProjectSearchInputScope()
        let anchor = NSView(frame: project.contentView!.bounds)
        project.contentView!.addSubview(anchor)
        scope.view = anchor
        #expect(scope.accepts(key(in: project), keyWindow: project))
        #expect(!scope.accepts(key(in: settings), keyWindow: settings))
        #expect(!scope.accepts(key(in: settings), keyWindow: project))
        #expect(!scope.accepts(key(in: project), keyWindow: nil))
        anchor.isHidden = true
        #expect(!scope.accepts(key(in: project), keyWindow: project))
        anchor.isHidden = false
        anchor.removeFromSuperview()
        #expect(!scope.accepts(key(in: project), keyWindow: project))
    }

    @Test func textEditorsKeepLettersSpacesDeleteAndArrows() {
        let project = window()
        defer { project.close() }
        let scope = ProjectSearchInputScope()
        let anchor = NSView()
        project.contentView!.addSubview(anchor)
        scope.view = anchor
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        project.contentView!.addSubview(editor)
        #expect(project.makeFirstResponder(editor))
        for code: UInt16 in [0, 49, 51, 53, 123, 124] {
            #expect(!scope.accepts(key(in: project, code: code), keyWindow: project))
        }
        let field = NSSearchField(frame: NSRect(x: 0, y: 40, width: 200, height: 24))
        project.contentView!.addSubview(field)
        #expect(project.makeFirstResponder(field))
        #expect(!scope.accepts(key(in: project), keyWindow: project))
        project.makeFirstResponder(nil)
        #expect(scope.accepts(key(in: project), keyWindow: project))
    }

    @Test func invoiceHoverKeepsOpeningSeparateFromPayment() async throws {
        let invoice = Invoice(number: "TEST", date: Date(), recipientName: "", recipientStreet: "",
            recipientPostalCode: "", recipientCity: "", issuerName: "", issuerStreet: "",
            issuerPostalCode: "", issuerCity: "", lineItems: [], paymentDetails: InvoicePaymentDetails(type: .bankTransfer))
        var opened = 0, paid = 0
        let host = NSHostingView(rootView: InvoiceLedgerRow(invoice: invoice, freshness: 1,
            onSelect: { opened += 1 }, onHoverChange: { _ in }, onMarkPaid: { paid += 1 }))
        let window = window()
        defer { window.contentView = nil; window.close() }
        window.title = "Invoice regression fixture"
        window.contentView = host
        window.orderFront(nil)
        // Let the initial window-layout mouse-exit event settle before
        // simulating hover, independently of the real pointer position.
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        func trackingViews(_ view: NSView) -> [NSView] {
            (String(describing: type(of: view)).contains("TrackingNSView") ? [view] : [])
                + view.subviews.flatMap(trackingViews)
        }
        let tracking = trackingViews(host)
        #expect(tracking.count == 1, "Only the stable outer row should track hover")
        let hoverView = try #require(tracking.first)
        window.simulatedMouse = hoverView.convert(NSPoint(x: hoverView.bounds.midX, y: hoverView.bounds.midY), to: nil)
        for view in tracking { view.mouseEntered(with: key(in: window)) }
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
            return result
        }
        func elements(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
            guard depth < 12 else { return [] }
            return [element] + (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
                .flatMap { elements($0, depth: depth + 1) }
        }
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        let windows = try #require(attribute(app, kAXWindowsAttribute) as? [AXUIElement])
        let fixture = try #require(windows.first { attribute($0, kAXTitleAttribute) as? String == window.title })
        let controls = elements(fixture)
        let open = try #require(controls.first { attribute($0, kAXIdentifierAttribute) as? String == "invoice.open" })
        let markPaid = try #require(controls.first { attribute($0, kAXIdentifierAttribute) as? String == "invoice.markPaid" })
        let sizeValue = try #require(attribute(markPaid, kAXSizeAttribute))
        var size = CGSize.zero
        #expect(AXValueGetValue(unsafeBitCast(sizeValue, to: AXValue.self), .cgSize, &size))
        #expect(size.width <= 24, "The payment target must remain checkbox-sized")
        #expect(AXUIElementPerformAction(open, kAXPressAction as CFString) == .success)
        #expect(opened == 1)
        #expect(paid == 0)
        #expect(AXUIElementPerformAction(markPaid, kAXPressAction as CFString) == .success)
        #expect(paid == 1)
        #expect(opened == 1)
        window.simulatedMouse = NSPoint(x: -1000, y: -1000)
        for view in tracking { view.mouseExited(with: key(in: window)) }
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        #expect(elements(fixture).filter { attribute($0, kAXIdentifierAttribute) as? String == "invoice.markPaid" }.isEmpty)
    }
}
