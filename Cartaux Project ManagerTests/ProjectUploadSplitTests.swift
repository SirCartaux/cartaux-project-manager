import AppKit
import SwiftUI
import Testing
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct ProjectUploadSplitTests {
    @Observable final class PanelState {
        var isPresented = false
        var projectWidth = 300.0
    }

    private final class Marker: NSView {}
    private struct EditorMarker: NSViewRepresentable {
        func makeNSView(context: Context) -> Marker { Marker() }
        func updateNSView(_ view: Marker, context: Context) {}
    }

    private struct Fixture: View {
        let state: PanelState
        var body: some View {
            ProjectUploadSplit(isPresented: state.isPresented) {
                EditorMarker()
            } panel: {
                Text("Upload")
            }
        }
    }

    @Test func openingResizingAndClosingKeepsTheEditorMounted() async throws {
        let state = PanelState()
        let host = NSHostingView(rootView: Fixture(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func descendant<T: NSView>(_ type: T.Type, of view: NSView) -> T? {
            if let found = view as? T { return found }
            for child in view.subviews {
                if let found = descendant(type, of: child) { return found }
            }
            return nil
        }
        func settle() async {
            // SwiftUI reports native divider geometry on a later layout pass.
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        await settle()
        let editor = try #require(descendant(Marker.self, of: host))
        #expect(descendant(NSSplitView.self, of: host) == nil)
        #expect(abs(editor.frame.width - 1200) < 2)

        func leftEdge(_ view: NSView) -> CGFloat {
            view.convert(view.bounds, to: window.contentView).minX
        }
        let origin = leftEdge(editor)
        state.isPresented = true
        await settle()
        let divider = try #require(descendant(PaneDivider.Handle.self, of: host))
        #expect(descendant(Marker.self, of: host) === editor)
        #expect(abs(leftEdge(editor) - origin) < 1)
        let originalWidth = editor.frame.width
        #expect(divider.accessibilityPerformIncrement())
        await settle()
        #expect(abs(editor.frame.width - originalWidth - 10) < 1)
        #expect(abs(leftEdge(editor) - origin) < 1)

        // A narrow detail column moves the panel below the editor.
        window.setContentSize(NSSize(width: 620, height: 700))
        await settle()
        #expect(descendant(Marker.self, of: host) === editor)
        #expect(abs(leftEdge(editor) - origin) < 1)
        #expect(abs(editor.frame.width - 620) < 1)
        #expect(editor.frame.height < 700)

        state.isPresented = false
        await settle()
        #expect(descendant(PaneDivider.Handle.self, of: host) == nil)
        #expect(descendant(Marker.self, of: host) === editor)
        #expect(abs(editor.frame.width - 620) < 1)
        #expect(abs(editor.frame.height - 700) < 1)
    }

    @Test func draggingTheProjectDividerOnlyResizesTheProjectList() async throws {
        let sidebar = Marker()
        let middle = Marker()
        let detail = Marker()
        struct Track: NSViewRepresentable {
            let marker: Marker
            func makeNSView(context: Context) -> Marker { marker }
            func updateNSView(_ view: Marker, context: Context) {}
        }
        let state = PanelState()
        let saved = Bindable(state).projectWidth
        let host = NSHostingView(rootView: NavigationSplitView {
            Track(marker: sidebar).navigationSplitViewColumnWidth(min: 140, ideal: 210, max: 440)
        } detail: {
            ProjectColumns(mode: .projectManager, projectWidth: saved) {
                Track(marker: middle)
            } detail: {
                Track(marker: detail)
            }
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func settle() async {
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
        func findDivider(_ view: NSView) -> PaneDivider.Handle? {
            if let divider = view as? PaneDivider.Handle { return divider }
            return view.subviews.lazy.compactMap(findDivider).first
        }
        await settle()
        let divider = try #require(findDivider(host))
        let clientWidth = sidebar.bounds.width
        let initialDetail = detail.convert(detail.bounds, to: host)
        #expect(abs(middle.bounds.width - 300) < 1)
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 100),
                                            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let center = divider.convert(NSPoint(x: divider.bounds.midX, y: divider.bounds.midY), to: host)
        let hit = host.hitTest(center)
        #expect(hit === divider || hit?.isDescendant(of: divider) == true)
        let x = divider.convert(divider.bounds, to: nil).midX
        divider.mouseDown(with: try mouse(.leftMouseDown, x: x))
        divider.mouseDragged(with: try mouse(.leftMouseDragged, x: x + 75))
        await settle()
        #expect(state.projectWidth == 300)
        #expect(abs(middle.bounds.width - 375) < 1)
        #expect(abs(sidebar.bounds.width - clientWidth) < 1)
        divider.mouseUp(with: try mouse(.leftMouseUp, x: x + 75))
        await settle()
        #expect(state.projectWidth == 375)
        #expect(abs(sidebar.bounds.width - clientWidth) < 1)
        #expect(abs(detail.convert(detail.bounds, to: host).minX - initialDetail.minX - 75) < 1)
    }
}
