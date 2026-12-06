import AppKit
import SwiftUI

// MARK: - Unterer Viewer-Drop

/// Ungefähr 80 Punkte hohe Ablagezone am unteren sichtbaren Rand des
/// Projektbereichs. Sie liegt als Overlay der `assetScrollSection` bei und
/// gehört dadurch ausdrücklich NICHT zum gesamten Fenster oder zu einem
/// daneben geöffneten Upload-Panel.
///
/// Sichtbar wird sie erst während eines passenden Drags. Ohne Drag gibt die
/// native Fläche jeden Treffer an den darunterliegenden Inhalt weiter (siehe
/// `DocumentViewerDropZoneNSView.hitTest`).
struct DocumentViewerDropZone: View {

    let resolveReference: (DraggedAssetReference) -> [URL]
    let onDropURLs: ([URL]) -> Void

    @State private var isTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            // Die eigentliche native Drop-Fläche. Sie ist transparent und
            // nur während eines Drags hit-testbar.
            DocumentViewerDropZoneRepresentable(
                isTargeted: $isTargeted,
                resolveReference: resolveReference,
                onDropURLs: onDropURLs
            )

            if isTargeted {
                VStack {
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Image(systemName: "doc.viewfinder")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Zum Anzeigen loslassen")
                            .font(.appFont(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        Capsule().fill(Color.accentColor.opacity(0.92))
                    )
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
                    .padding(.bottom, 12)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(height: 80)
        .frame(maxWidth: .infinity)
        .background {
            // Sehr dezente Einblendung, optisch an den oberen
            // `TransferTopEdgeHintView` angelehnt.
            if isTargeted {
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.10)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.8), value: isTargeted)
    }
}

// MARK: - SwiftUI-Anbindung

private struct DocumentViewerDropZoneRepresentable: NSViewRepresentable {

    @Binding var isTargeted: Bool
    let resolveReference: (DraggedAssetReference) -> [URL]
    let onDropURLs: ([URL]) -> Void

    func makeNSView(context: Context) -> DocumentViewerDropZoneNSView {
        let view = DocumentViewerDropZoneNSView()
        view.registerForDraggedTypes([.fileURL, .URL, .cartauxAssetReference])
        update(view)
        return view
    }

    func updateNSView(_ nsView: DocumentViewerDropZoneNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: DocumentViewerDropZoneNSView) {
        let binding = $isTargeted
        view.onTargetedChanged = { targeted in
            // Wie bei den übrigen nativen Drop-Zielen: State-Update erst im
            // nächsten Runloop-Zyklus, nicht mitten aus AppKits Drop-Callback.
            DispatchQueue.main.async {
                binding.wrappedValue = targeted
            }
        }
        view.resolveReference = resolveReference
        view.onDropURLs = onDropURLs
    }
}

// MARK: - Native Drop-Fläche

final class DocumentViewerDropZoneNSView: NSView {

    var onTargetedChanged: ((Bool) -> Void)?
    var resolveReference: ((DraggedAssetReference) -> [URL])?
    var onDropURLs: (([URL]) -> Void)?

    /// Nur für Tests: erzwingt, dass `hitTest` die Fläche als Treffer
    /// zurückgibt. Im echten Betrieb entscheidet die Ereignisart.
    var forcesDragHitTestingForTests = false

    private var isTargeted = false
    private weak var forwardedMouseView: NSView?

    // MARK: Konfiguration

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    // MARK: Treffer-Weiterleitung

    /// WARUM NICHT IMMER `nil`: Eine View, deren `hitTest` pauschal `nil`
    /// liefert, wird von AppKit auch als natives Drop-Ziel übersprungen.
    /// Deshalb ist die Fläche genau dann treffbar, wenn gerade ein Drag
    /// läuft. Ohne Drag bleibt sie vollständig durchsichtig für Klicks,
    /// Scrollgesten und Asset-Interaktionen.
    override func hitTest(_ point: NSPoint) -> NSView? {
        FileDragTrace.write("VIEWER REVIEW target hit event=\(String(describing: NSApp.currentEvent?.type)) buttons=\(NSEvent.pressedMouseButtons) point=\(point) bounds=\(frame) accepts=\(shouldReceiveHitTesting)")
        guard shouldReceiveHitTesting else { return nil }
        return super.hitTest(point)
    }

    private var shouldReceiveHitTesting: Bool {
        if forcesDragHitTestingForTests { return true }
        if isTargeted { return true }
        guard let event = NSApp.currentEvent else {
            // In der Drag-Schleife kann `currentEvent` fehlen. Die
            // gedrückte Maustaste ist dann der einzige Hinweis.
            return NSEvent.pressedMouseButtons & 1 != 0
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            // Ein normaler Druck/Klick gehört dem Inhalt darunter.
            return false
        case .leftMouseDragged, .rightMouseDragged:
            // Eine laufende native Drag-Session wird über genau diesen
            // Pfad gefunden. Ohne gedrückte Taste ist es aber kein Drag.
            return NSEvent.pressedMouseButtons & 1 != 0
        default:
            // AppKit fragt während einer Drag-Session teils mit einem
            // anderen Ereignistyp (`appKitDefined`). Die gedrückte
            // Maustaste bleibt hier der verlässliche Hinweis.
            return NSEvent.pressedMouseButtons & 1 != 0
        }
    }

    /// Wenn die Fläche ausnahmsweise doch einen normalen Druck bekommt,
    /// wird dieser an die tatsächliche View darunter weitergegeben. So
    /// blockiert die Zone auch in diesem Randfall keine Asset-Klicks.
    private func viewBelow(_ event: NSEvent) -> NSView? {
        guard let contentView = window?.contentView else { return nil }
        let wasHidden = isHidden
        isHidden = true
        defer { isHidden = wasHidden }
        return contentView.hitTest(event.locationInWindow)
    }

    override func mouseDown(with event: NSEvent) {
        if let target = viewBelow(event) {
            forwardedMouseView = target
            target.mouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let target = forwardedMouseView {
            target.mouseDragged(with: event)
        } else {
            super.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let target = forwardedMouseView {
            target.mouseUp(with: event)
        } else {
            super.mouseUp(with: event)
        }
        forwardedMouseView = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if let target = viewBelow(event) {
            target.rightMouseDown(with: event)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if let target = viewBelow(event) {
            target.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        if let target = viewBelow(event) {
            target.magnify(with: event)
        } else {
            super.magnify(with: event)
        }
    }

    // MARK: NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDragTrace.write("VIEWER REVIEW drag entered")
        return updateTargetState(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateTargetState(for: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setTargeted(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setTargeted(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        DocumentViewerDropResolver.hasCompatibleContent(in: sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setTargeted(false)

        let pasteboard = sender.draggingPasteboard
        let resolve = resolveReference
        let urls = DocumentViewerDropResolver.documentURLs(
            from: pasteboard,
            resolveReference: resolve
        )
        guard !urls.isEmpty else { return false }

        // Erst NACH dem Ende der Drag-Session in den SwiftUI-Zustand
        // schreiben (gleiches Muster wie `AssetMoveDropTargetNSView`).
        let handler = onDropURLs
        DispatchQueue.main.async {
            handler?(urls)
        }
        return true
    }

    private func updateTargetState(for sender: NSDraggingInfo) -> NSDragOperation {
        let compatible = DocumentViewerDropResolver.hasCompatibleContent(in: sender.draggingPasteboard)
        setTargeted(compatible)
        return compatible ? .copy : []
    }

    private func setTargeted(_ targeted: Bool) {
        guard targeted != isTargeted else { return }
        isTargeted = targeted
        onTargetedChanged?(targeted)
    }
}
