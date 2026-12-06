import AppKit
import Foundation

// MARK: - Interaktionsmodus

private enum DocumentViewerInteractionMode {
    case none
    case move
    case resize
}

// MARK: - Resize-Griffe

/// Die acht schmalen Randzonen. Sie liegen als echte AppKit-Subviews ÜBER
/// dem Inhalt und haben dadurch Vorrang vor Textauswahl, Bild-Drag und
/// Medienbedienelementen.
private enum DocumentViewerResizeHandlePosition: CaseIterable {
    case left, right, top, bottom
    case topLeft, topRight, bottomLeft, bottomRight

    var edges: DocumentViewerResizeEdges {
        switch self {
        case .left: return [.left]
        case .right: return [.right]
        case .top: return [.top]
        case .bottom: return [.bottom]
        case .topLeft: return [.top, .left]
        case .topRight: return [.top, .right]
        case .bottomLeft: return [.bottom, .left]
        case .bottomRight: return [.bottom, .right]
        }
    }

    var cursorPosition: NSCursor.FrameResizePosition {
        switch self {
        case .left: return .left
        case .right: return .right
        case .top: return .top
        case .bottom: return .bottom
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        }
    }
}

@MainActor
private final class DocumentViewerResizeHandleView: NSView {

    weak var owner: DocumentViewerContainerView?
    let position: DocumentViewerResizeHandlePosition

    init(position: DocumentViewerResizeHandlePosition) {
        self.position = position
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override var acceptsFirstResponder: Bool { false }
    override var isOpaque: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: NSCursor.frameResize(position: position.cursorPosition, directions: .all))
    }

    override func mouseDown(with event: NSEvent) {
        owner?.beginInteraction(with: event, edges: position.edges)
    }

    override func mouseDragged(with event: NSEvent) {
        owner?.continueInteraction(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        owner?.endInteraction(with: event)
    }
}

// MARK: - Viewer-Container

/// Rahmenloser Viewer. Zeigt ausschließlich den Inhalt seines Adapters –
/// keine Titelleiste, keinen Dateinamen und keine Fensterknöpfe. Nur eine
/// dezente Kontur und ein Schatten grenzen ihn ab.
@MainActor
final class DocumentViewerContainerView: NSView {

    let id: UUID
    let url: URL

    fileprivate let fileAccess: DocumentViewerFileAccess
    private let contentAdapter: DocumentViewerContentAdapter
    private let contentClip = NSView()
    private var handles: [DocumentViewerResizeHandleView] = []

    weak var canvas: DocumentViewerCanvasView?
    private(set) var isClosed = false
    private(set) var isInteracting = false

    /// Nur für Tests: simuliert gehaltene ⌘-Taste für die Trefferprüfung.
    var forcesCommandHitTestingForTests = false

    private var interactionMode: DocumentViewerInteractionMode = .none
    private var resizeEdges: DocumentViewerResizeEdges = []
    private var interactionStartPointer: NSPoint = .zero
    private var interactionStartFrame: CGRect = .zero
    private var autoScrollTimer: Timer?
    private var lastAutoScrollTime: TimeInterval = 0
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    var isFrontmost = false { didSet { updateAppearance() } }

    private let resizeHandleThickness: CGFloat = 8
    private let resizeCornerSize: CGFloat = 14
    private let autoScrollEdgeDistance: CGFloat = 56

    // MARK: Init

    init(item: DocumentViewerItem) {
        self.id = item.id
        self.url = item.url
        let access = DocumentViewerFileAccess(url: item.url)
        self.fileAccess = access
        self.contentAdapter = DocumentViewerContentFactory.makeAdapter(for: item.url, access: access)
        super.init(frame: item.frame)
        configureAppearance()
        configureContent()
        configureResizeHandles()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    deinit {
        autoScrollTimer?.invalidate()
    }

    var contentViewForTesting: NSView { contentAdapter.view }
    var contentAdapterForTesting: DocumentViewerContentAdapter { contentAdapter }
    var viewportState: DocumentViewerViewportState? { contentAdapter.viewportState }
    func restoreViewport(_ state: DocumentViewerViewportState) { contentAdapter.restoreViewport(state) }

    private func configureAppearance() {
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.masksToBounds = false
        updateAppearance()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(url.lastPathComponent)
        setAccessibilityHelp("⌘-Ziehen: bewegen. Kanten ziehen: Größe ändern. X unter dem Mauszeiger: schließen.")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderWidth = 1
            layer?.borderColor = (isHovered || isInteracting
                ? NSColor.controlAccentColor.withAlphaComponent(0.55)
                : NSColor.separatorColor.withAlphaComponent(isFrontmost ? 0.7 : 0.4)).cgColor
            layer?.shadowOpacity = isFrontmost ? 0.23 : 0.12
            layer?.shadowRadius = isFrontmost ? 16 : 9
            layer?.shadowOffset = CGSize(width: 0, height: -4)
            contentClip.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    private func configureContent() {
        contentClip.wantsLayer = true
        contentClip.layer?.masksToBounds = true
        contentClip.layer?.cornerRadius = 11
        contentClip.layer?.cornerCurve = .continuous
        contentClip.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        contentClip.frame = bounds
        contentClip.autoresizingMask = [.width, .height]
        addSubview(contentClip)

        let contentView = contentAdapter.view
        contentView.frame = contentClip.bounds
        contentView.autoresizingMask = [.width, .height]
        contentClip.addSubview(contentView)
        contentAdapter.onViewportChanged = { [weak self] in self?.canvas?.workspace?.scheduleSessionSave() }
    }

    private func configureResizeHandles() {
        for position in DocumentViewerResizeHandlePosition.allCases {
            let handle = DocumentViewerResizeHandleView(position: position)
            handle.owner = self
            addSubview(handle)
            handles.append(handle)
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Layout

    override func layout() {
        super.layout()
        contentClip.frame = bounds.insetBy(dx: 1, dy: 1)
        contentAdapter.view.frame = contentClip.bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
        layoutResizeHandles()
    }

    private func layoutResizeHandles() {
        let width = bounds.width
        let height = bounds.height
        let t = min(resizeHandleThickness, min(width, height) / 3)
        let c = min(resizeCornerSize, min(width, height) / 2)

        let frames: [DocumentViewerResizeHandlePosition: CGRect] = [
            .left: CGRect(x: 0, y: c, width: t, height: max(0, height - c * 2)),
            .right: CGRect(x: max(0, width - t), y: c, width: t, height: max(0, height - c * 2)),
            .top: CGRect(x: c, y: max(0, height - t), width: max(0, width - c * 2), height: t),
            .bottom: CGRect(x: c, y: 0, width: max(0, width - c * 2), height: t),
            .topLeft: CGRect(x: 0, y: max(0, height - c), width: c, height: c),
            .topRight: CGRect(x: max(0, width - c), y: max(0, height - c), width: c, height: c),
            .bottomLeft: CGRect(x: 0, y: 0, width: c, height: c),
            .bottomRight: CGRect(x: max(0, width - c), y: 0, width: c, height: c)
        ]

        for handle in handles {
            let newFrame = frames[handle.position] ?? .zero
            if handle.frame != newFrame {
                handle.frame = newFrame
                handle.window?.invalidateCursorRects(for: handle)
            }
        }
    }

    // MARK: Treffer

    /// Rand- und Eckgriffe liegen als Subviews über dem Inhalt und werden
    /// von `super.hitTest` zuerst gefunden. Mit ⌘ gehört der Treffer dem
    /// Container selbst (Verschieben), auch über Text und Medien.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }

        if let hit = super.hitTest(point), hit is DocumentViewerResizeHandleView {
            return hit
        }
        if forcesCommandHitTestingForTests
            || NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else {
            super.mouseDown(with: event)
            return
        }
        beginInteraction(with: event, edges: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        continueInteraction(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        endInteraction(with: event)
    }

    /// Scrollen/Magnify über dem schmalen Rand (oder einer Lücke) darf
    /// NICHT an die dahinterliegende Asset-Liste durchgereicht werden.
    override func scrollWheel(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}

    // MARK: Bewegung / Größe

    fileprivate func beginInteraction(with event: NSEvent, edges: DocumentViewerResizeEdges?) {
        guard !isClosed, let canvas else { return }

        canvas.bringViewerToFront(self)
        // Bewusst KEIN `makeFirstResponder`: Eine Textauswahl im Inhalt
        // soll ihre First-Responder-Rolle (und damit ⌘C) behalten.
        isInteracting = true
        interactionStartPointer = canvas.convert(event.locationInWindow, from: nil)
        interactionStartFrame = frame

        if let edges {
            interactionMode = .resize
            resizeEdges = edges
        } else {
            interactionMode = .move
            resizeEdges = []
        }

        updateAppearance()
        startAutoScrollTimer()
    }

    fileprivate func continueInteraction(with event: NSEvent) {
        guard isInteracting, let canvas else { return }

        applyInteraction(at: canvas.convert(event.locationInWindow, from: nil))
    }

    fileprivate func endInteraction(with event: NSEvent) {
        guard isInteracting else { return }
        isInteracting = false
        interactionMode = .none
        resizeEdges = []
        stopAutoScrollTimer()
        updateAppearance()
        NSCursor.arrow.set()

        guard let canvas else { return }
        canvas.commitFrame(frame, for: self)
    }

    private func applyInteraction(at pointer: NSPoint) {
        guard let canvas else { return }
        let canvasWidth = max(1, canvas.bounds.width)
        // Anchor to mouse-down, not the last clamped frame. Overshooting a
        // boundary must not detach the grabbed edge from the pointer.
        let delta = CGSize(width: pointer.x - interactionStartPointer.x,
                           height: pointer.y - interactionStartPointer.y)

        switch interactionMode {
        case .none:
            return
        case .move:
            frame = DocumentViewerGeometry.moved(interactionStartFrame, by: delta, canvasWidth: canvasWidth)
        case .resize:
            frame = DocumentViewerGeometry.resized(
                interactionStartFrame,
                edges: resizeEdges,
                by: delta,
                canvasWidth: canvasWidth
            )
        }

        // Während des Ziehens vorausschauend Platz schaffen, damit das
        // automatische Scrollen nicht sofort am Inhaltsende hängt.
        canvas.ensureGrowth(for: self, headroom: 0)
    }

    // MARK: Automatisches Scrollen

    private func startAutoScrollTimer() {
        stopAutoScrollTimer()
        lastAutoScrollTime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.autoScrollTick()
            }
        }
        // `.common`: Der Timer muss auch während AppKits Maus-Tracking laufen.
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func stopAutoScrollTimer() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func autoScrollTick() {
        guard isInteracting, !isClosed, let canvas, let window,
              let scrollView = canvas.enclosingScrollView else { return }

        // Sicherheitsnetz: Geht ein mouseUp verloren (Fokuswechsel,
        // Systemdialog), darf der Timer nicht endlos weiterlaufen.
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            isInteracting = false
            interactionMode = .none
            resizeEdges = []
            stopAutoScrollTimer()
            updateAppearance()
            canvas.commitFrame(frame, for: self)
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(0.05, max(0, now - lastAutoScrollTime))
        lastAutoScrollTime = now
        // A purely horizontal resize never changes Y, even near a scroll edge.
        if interactionMode == .resize, !resizeEdges.hasVerticalEdge { return }
        let pointerInWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let clip = scrollView.contentView
        let viewport = clip.convert(clip.bounds, to: nil)
        let velocity = DocumentViewerGeometry.autoScrollVelocity(
            pointer: pointerInWindow, viewport: viewport, edgeDistance: autoScrollEdgeDistance)
        guard velocity != 0 else { return }
        let requested = velocity * elapsed
        if requested > 0 { canvas.ensureGrowth(for: self, headroom: 160) }
        let actual = canvas.scrollContentDown(by: requested)
        guard abs(actual) > 0.01 else { return }
        applyInteraction(at: canvas.convert(pointerInWindow, from: nil))
    }

    // MARK: Ressourcen

    func stopPlayback() {
        contentAdapter.stopPlayback()
    }

    /// Gibt Inhalt, Player, Quick Look und Security-Scope frei. Idempotent.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let responder = window?.firstResponder as? NSView,
           responder === self || responder.isDescendant(of: self) {
            window?.makeFirstResponder(nil)
        }
        stopAutoScrollTimer()
        contentAdapter.stopPlayback()
        contentAdapter.teardown()
        fileAccess.end()
        removeFromSuperview()
    }
}
