import AppKit
import SwiftUI

// MARK: - SwiftUI-Host

/// Kleiner Wrapper um den Canvas. NUR diese View liest `contentHeight` aus
/// dem Workspace; eine Änderung (z.B. Wachsen des Scrollbereichs) wertet
/// deshalb nicht die große `ProjectDetailView` neu aus.
struct DocumentViewerCanvasHost: View {
    let workspace: DocumentViewerWorkspace

    var body: some View {
        DocumentViewerCanvasRepresentable(workspace: workspace)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: max(0.01, workspace.contentHeight), alignment: .topLeading)
    }
}

// MARK: - NSViewRepresentable

private struct DocumentViewerCanvasRepresentable: NSViewRepresentable {
    let workspace: DocumentViewerWorkspace

    func makeNSView(context: Context) -> DocumentViewerCanvasView {
        let canvas = DocumentViewerCanvasView(workspace: workspace)
        return canvas
    }

    func updateNSView(_ nsView: DocumentViewerCanvasView, context: Context) {
        nsView.workspace = workspace
        nsView.installWorkspaceCallback()
        nsView.updateFromWorkspaceIfNeeded()
    }

    static func dismantleNSView(_ nsView: DocumentViewerCanvasView, coordinator: ()) {
        nsView.tearDown()
    }
}

// MARK: - Canvas (transparente Ebene über dem Asset-Inhalt)

/// Positioniert alle Viewer im Koordinatensystem des scrollbaren
/// Projektinhalts. In freien Bereichen gibt `hitTest` `nil` zurück, damit
/// Klicks, Scrollgesten und Asset-Interaktionen unverändert funktionieren.
@MainActor
final class DocumentViewerCanvasView: NSView {

    weak var workspace: DocumentViewerWorkspace?

    private var viewerViews: [UUID: DocumentViewerContainerView] = [:]
    private var lastCanvasWidth: CGFloat = 0
    private var isSyncing = false

    // MARK: Init

    init(workspace: DocumentViewerWorkspace) {
        self.workspace = workspace
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        installWorkspaceCallback()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func installWorkspaceCallback() {
        guard let workspace else { return }
        workspace.onChange = { [weak self] change in
            MainActor.assumeIsolated {
                self?.handleWorkspaceChange(change)
            }
        }
        workspace.captureViewerState = { [weak self] in
            guard let self else { return [:] }
            self.workspace?.applyCanvasFrames(self.viewerFrames)
            return self.viewerViews.compactMapValues(\.viewportState)
        }
    }

    // MARK: Lebenszyklus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            DocumentViewerInputRouter.shared.unregister(self)
        } else {
            DocumentViewerInputRouter.shared.register(self)
            syncViewers()
        }
    }

    func updateFromWorkspaceIfNeeded() {
        guard let workspace else { return }
        // Normalfall: Der onChange-Callback hat bereits synchronisiert.
        // Dieser Abgleich fängt nur den Fall ab, dass Viewer VOR dem
        // Erscheinen des Canvas hinzugefügt wurden.
        let itemIDs = Set(workspace.items.map(\.id))
        if itemIDs != Set(viewerViews.keys) {
            syncViewers()
        }
    }

    func tearDown() {
        // Snapshot vormerken; der Hintergrund-Writer schließt ab, ohne den
        // Main Actor zu blockieren.
        workspace?.saveSession()
        DocumentViewerInputRouter.shared.unregister(self)
        workspace?.onChange = nil
        workspace?.captureViewerState = nil
        for container in viewerViews.values {
            container.close()
        }
        viewerViews.removeAll()
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        if workspace?.pendingScrollOffset != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, let workspace = self.workspace,
                      let offset = workspace.pendingScrollOffset,
                      self.bounds.height >= workspace.contentHeight - 1,
                      self.enclosingScrollView != nil,
                      let visible = self.visibleRectInCanvas() else { return }
                workspace.pendingScrollOffset = nil
                _ = self.scrollContentDown(by: offset - visible.minY)
            }
        }
        guard bounds.width > 1 else { return }
        guard abs(bounds.width - lastCanvasWidth) > 0.5 else { return }
        lastCanvasWidth = bounds.width

        // Für die Startplatzierung neuer Viewer die tatsächliche Breite
        // melden (kein beobachteter Wert, daher kein Re-Render).
        if let workspace {
            workspace.updateScrollMetrics(
                offset: workspace.scrollOffset,
                viewportHeight: workspace.viewportHeight,
                canvasWidth: bounds.width
            )
        }

        // Fenster verkleinert/vergrößert: Breite und X-Position sinnvoll
        // anpassen, aber niemals den Zoom im Inhalt zurücksetzen.
        var frames: [UUID: CGRect] = [:]
        for (id, container) in viewerViews {
            var frame = container.frame
            frame.size.width = min(max(1, frame.width), bounds.width)
            frame.origin.x = min(max(0, frame.origin.x), max(0, bounds.width - frame.width))
            frame.origin.y = max(0, frame.origin.y)
            if frame != container.frame {
                container.frame = frame
            }
            frames[id] = frame
        }
        workspace?.applyCanvasFrames(frames)
    }

    /// Nur für Tests/Diagnose.
    var viewerFrames: [UUID: CGRect] {
        viewerViews.mapValues(\.frame)
    }

    // MARK: Treffer

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }

        for subview in subviews.reversed() where !subview.isHidden {
            if let hit = subview.hitTest(local) {
                return hit
            }
        }
        // Freie Fläche: Der Canvas selbst ist NICHT treffbar.
        return nil
    }

    /// Der oberste sichtbare Viewer unter einem Fensterpunkt.
    func viewerContainer(atWindowPoint point: NSPoint) -> DocumentViewerContainerView? {
        viewerContainer(atCanvasPoint: convert(point, from: nil))
    }

    func viewerContainer(atCanvasPoint point: CGPoint) -> DocumentViewerContainerView? {
        guard let visible = visibleRectInCanvas(), visible.contains(point) else { return nil }
        for subview in subviews.reversed() {
            guard let container = subview as? DocumentViewerContainerView,
                  !container.isClosed else { continue }
            if container.frame.contains(point) { return container }
        }
        return nil
    }

    /// Sichtbarer Ausschnitt der umgebenden ScrollView, im Canvas-System.
    func visibleRectInCanvas() -> CGRect? {
        guard let scrollView = enclosingScrollView else { return bounds }
        let clipView = scrollView.contentView
        let inWindow = clipView.convert(clipView.bounds, to: nil)
        return convert(inWindow, from: nil)
    }

    // MARK: Stapelreihenfolge

    func bringViewerToFront(_ container: DocumentViewerContainerView) {
        guard !container.isClosed else { return }
        // Reines Umsortieren, kein Entfernen (sonst würde der Viewer aus
        // dem Fenster genommen und könnte seine Ressourcen verlieren).
        addSubview(container, positioned: .above, relativeTo: nil)
        workspace?.bringToFront(container.id)
    }

    func closeViewerFromKeyboard(_ container: DocumentViewerContainerView) {
        workspace?.removeViewer(container.id)
        syncViewers()
        DispatchQueue.main.async { [weak self] in
            self?.validateScrollPosition()
        }
    }

    // MARK: Workspace-Synchronisierung

    private func handleWorkspaceChange(_ change: DocumentViewerWorkspaceChange) {
        switch change {
        case .viewersChanged:
            syncViewers()
        case .stackingChanged:
            syncStacking()
        case .frameCommitted(let id):
            guard let workspace,
                  let item = workspace.item(withID: id),
                  let container = viewerViews[id],
                  !container.isInteracting else { return }
            if container.frame != item.frame {
                container.frame = item.frame
            }
        }
    }

    private func syncViewers() {
        guard !isSyncing, let workspace else { return }
        isSyncing = true
        defer { isSyncing = false }

        let items = workspace.items
        let liveIDs = Set(items.map(\.id))

        for id in viewerViews.keys.filter({ !liveIDs.contains($0) }) {
            viewerViews[id]?.close()
            viewerViews.removeValue(forKey: id)
        }

        for item in items where viewerViews[item.id] == nil {
            let container = DocumentViewerContainerView(item: item)
            container.canvas = self
            container.frame = item.frame
            addSubview(container)
            viewerViews[item.id] = container
            if let state = workspace.viewport(for: item.id) { container.restoreViewport(state) }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.16
                container.layer?.add(fade, forKey: "viewerAppearance")
            }
        }

        for item in items {
            guard let container = viewerViews[item.id], !container.isInteracting,
                  container.frame != item.frame else { continue }
            container.frame = item.frame
        }

        syncStacking()
        lastCanvasWidth = 0
        needsLayout = true
    }

    private func syncStacking() {
        guard let workspace else { return }
        let frontID = workspace.items.max(by: { $0.zOrder < $1.zOrder })?.id
        for item in workspace.items.sorted(by: { $0.zOrder < $1.zOrder }) {
            guard let container = viewerViews[item.id] else { continue }
            container.isFrontmost = item.id == frontID
            addSubview(container, positioned: .above, relativeTo: nil)
        }
    }

    // MARK: Während des Ziehens

    func ensureGrowth(for container: DocumentViewerContainerView, headroom: CGFloat) {
        let deepest = viewerViews.values.map(\.frame.maxY).max() ?? container.frame.maxY
        workspace?.ensureContentHeight(deepestBottom: deepest, headroom: headroom)
    }

    /// Positive Werte scrollen abwärts, negative aufwärts. AppKit begrenzt
    /// den Ausschnitt inklusive Insets und unabhängig von der Y-Ausrichtung.
    func scrollContentDown(by amount: CGFloat) -> CGFloat {
        guard let scrollView = enclosingScrollView,
              let visibleBefore = visibleRectInCanvas() else { return 0 }
        let clipView = scrollView.contentView
        let start = clipView.convert(visibleBefore.origin, from: self)
        let target = clipView.convert(CGPoint(x: visibleBefore.minX, y: visibleBefore.minY + amount), from: self)
        var proposed = clipView.bounds
        proposed.origin.y += target.y - start.y
        clipView.scroll(to: clipView.constrainBoundsRect(proposed).origin)
        scrollView.reflectScrolledClipView(clipView)

        guard let visibleAfter = visibleRectInCanvas() else { return 0 }
        return visibleAfter.minY - visibleBefore.minY
    }

    func commitFrame(_ frame: CGRect, for container: DocumentViewerContainerView) {
        guard let workspace else { return }
        workspace.commitFrame(frame, for: container.id)
        workspace.trimContentHeight()
        if let item = workspace.item(withID: container.id), item.frame != container.frame {
            container.frame = item.frame
        }
        DispatchQueue.main.async { [weak self] in
            self?.validateScrollPosition()
        }
    }

    /// Verhindert ungültige Scrollpositionen, nachdem der Zusatzraum
    /// (z.B. nach dem Hochziehen oder Schließen) wieder entfernt wurde.
    func validateScrollPosition() {
        guard let scrollView = enclosingScrollView else { return }
        let clipView = scrollView.contentView
        let origin = clipView.constrainBoundsRect(clipView.bounds).origin
        guard origin != clipView.bounds.origin else { return }
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }
}
