import AppKit
import SwiftUI

/// Remember only an actual drag of the native sidebar edge, never a project
/// divider movement or an automatic adjustment caused by resizing the window.
struct SidebarWidthRecorder: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private var monitor: Any?
        private var startWidth: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            startWidth = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func observe(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            if event.type == .leftMouseDown {
                let point = convert(event.locationInWindow, from: nil)
                startWidth = abs(point.x - bounds.maxX) <= 6 && bounds.minY...bounds.maxY ~= point.y
                    ? bounds.width : nil
            } else if let startWidth {
                self.startWidth = nil
                let width = min(440, max(140, bounds.width.rounded()))
                if abs(width - startWidth) > 1 {
                    AppSettingsStore.shared.data.sidebar.width = width
                }
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
