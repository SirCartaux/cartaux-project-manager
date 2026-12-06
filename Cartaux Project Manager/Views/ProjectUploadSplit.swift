import AppKit
import SwiftUI

/// The client list lives in the native sidebar. The project divider measures
/// distances within the remaining area and only changes the middle column.
struct ProjectColumns<ListContent: View, Detail: View>: View {
    let mode: AppMode
    @Binding var projectWidth: Double
    @ViewBuilder let list: () -> ListContent
    @ViewBuilder let detail: () -> Detail
    @State private var dragWidth: CGFloat?
    @State private var libraryWidth: CGFloat = 220

    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.width
            let minimum: CGFloat = mode == .library ? 80 : 220
            let maximum = min(620, max(minimum, available - 420 - PaneDivider.thickness))
            let preferred = mode == .library ? libraryWidth : CGFloat(projectWidth)
            let width = min(maximum, max(minimum, dragWidth ?? preferred))
            HStack(spacing: 0) {
                list()
                    .frame(width: width, height: geometry.size.height, alignment: .topLeading)
                    .clipped()
                PaneDivider(label: "Projektliste anpassen", axis: .horizontal, value: width,
                            limits: minimum...maximum) { value, finished in
                    if finished {
                        if mode == .library { libraryWidth = value }
                        else { projectWidth = Double(value) }
                        dragWidth = nil
                    } else { dragWidth = value }
                }
                detail()
                    .frame(width: max(0, available - width - PaneDivider.thickness),
                           height: geometry.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
        .frame(minWidth: (mode == .library ? 80 : 220) + PaneDivider.thickness + 420)
    }
}

/// A single layout owns the real editor and upload panes. No placeholder or
/// asynchronously copied width can move the editor across its leading edge.
struct ProjectUploadSplit<Editor: View, Panel: View>: View {
    let isPresented: Bool
    @ViewBuilder let editor: () -> Editor
    @ViewBuilder let panel: () -> Panel
    @State private var panelWidth: CGFloat?
    @State private var panelHeight: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let stacked = size.width < 420 + PaneDivider.thickness + TransferUploadConstants.panelMinWidth
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
            let length = stacked ? size.height : size.width
            let usable = max(0, length - PaneDivider.thickness)
            let minimum = stacked ? min(160, usable / 2) : TransferUploadConstants.panelMinWidth
            let maximum = max(minimum, usable - (stacked ? min(200, usable / 2) : 420))
            let preferred = (stacked ? panelHeight : panelWidth) ?? usable / 2
            let panelSize = min(maximum, max(minimum, preferred))
            let editorSize = isPresented ? max(0, usable - panelSize) : length
            layout {
                editor()
                    .frame(width: stacked ? size.width : editorSize,
                           height: stacked ? editorSize : size.height, alignment: .topLeading)
                    .clipped()
                if isPresented {
                    PaneDivider(label: "Upload-Bereich anpassen", axis: stacked ? .vertical : .horizontal,
                                value: editorSize, limits: (usable - maximum)...(usable - minimum)) { next, _ in
                        if stacked { panelHeight = usable - next } else { panelWidth = usable - next }
                    }
                    panel()
                        .frame(width: stacked ? size.width : panelSize,
                               height: stacked ? panelSize : size.height, alignment: .topLeading)
                        .clipped()
                }
            }
        }
    }
}

/// AppKit supplies stable window coordinates throughout a drag, including
/// when the pointer outruns a narrow divider. Accessibility uses the same resize path.
struct PaneDivider: NSViewRepresentable {
    static let thickness: CGFloat = 6
    let label: String
    let axis: Axis
    let value: CGFloat
    let limits: ClosedRange<CGFloat>
    let resize: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.axis = axis
        view.value = value
        view.limits = limits
        view.resize = resize
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityLabel(label)
        view.setAccessibilityValue(NSNumber(value: Double(value)))
        view.setAccessibilityOrientation(axis == .horizontal ? .vertical : .horizontal)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Handle, context: Context) -> CGSize? {
        axis == .horizontal ? CGSize(width: Self.thickness, height: proposal.height ?? 1)
                            : CGSize(width: proposal.width ?? 1, height: Self.thickness)
    }

    final class Handle: NSView {
        var axis: Axis = .horizontal {
            didSet { if axis != oldValue { needsDisplay = true; window?.invalidateCursorRects(for: self) } }
        }
        var value: CGFloat = 0
        var limits: ClosedRange<CGFloat> = 0...0
        var resize: ((CGFloat, Bool) -> Void)?
        private var start: (point: NSPoint, value: CGFloat)?
        override var acceptsFirstResponder: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            let line = axis == .horizontal
                ? NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height)
                : NSRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1)
            line.fill()
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
        }

        override func mouseDown(with event: NSEvent) { start = (event.locationInWindow, value) }
        override func mouseDragged(with event: NSEvent) { drag(event, finished: false) }
        override func mouseUp(with event: NSEvent) { drag(event, finished: true); start = nil }

        private func drag(_ event: NSEvent, finished: Bool) {
            guard let start else { return }
            let point = event.locationInWindow
            let delta = axis == .horizontal ? point.x - start.point.x : start.point.y - point.y
            set(start.value + delta, finished: finished)
        }

        private func set(_ proposed: CGFloat, finished: Bool) {
            resize?(min(limits.upperBound, max(limits.lowerBound, proposed)), finished)
        }

        override func accessibilityPerformIncrement() -> Bool { set(value + 10, finished: true); return true }
        override func accessibilityPerformDecrement() -> Bool { set(value - 10, finished: true); return true }
    }
}
