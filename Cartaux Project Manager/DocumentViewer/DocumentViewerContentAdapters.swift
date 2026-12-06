import AppKit
import AVFoundation
import AVKit
import CoreGraphics
import ImageIO
import QuickLookUI
import UniformTypeIdentifiers

// MARK: - Inhaltsschnittstelle

/// Jeder Dateityp bekommt eine eigene `NSView`, die genau den Inhalt zeigt –
/// ohne Titelleiste, Dateiname, Schließen-Knopf oder zusätzliche Werkzeuge.
@MainActor
protocol DocumentViewerContentAdapter: AnyObject {
    /// Die tatsächlich einzuhängende View (bei den meisten Adaptern `self`).
    var view: NSView { get }
    /// Player pausieren, bevor der Viewer verschwindet.
    func stopPlayback()
    /// Alle Ressourcen freigeben (Ladevorgänge, Quick-Look-Instanz, Player).
    func teardown()
    var viewportState: DocumentViewerViewportState? { get }
    var onViewportChanged: (() -> Void)? { get set }
    func restoreViewport(_ state: DocumentViewerViewportState)
}

@MainActor
class DocumentViewerBaseContentView: NSView, DocumentViewerContentAdapter {
    var view: NSView { self }
    func stopPlayback() {}
    func teardown() {}
    var onViewportChanged: (() -> Void)?
    var viewportState: DocumentViewerViewportState? { nil }
    func restoreViewport(_ state: DocumentViewerViewportState) {}
}

// MARK: - Sicherer Dateizugriff

/// Hält den Security-Scope einer Datei für die gesamte Lebensdauer des
/// Viewers offen. `end()` ist idempotent und wird beim Schließen gerufen.
final class DocumentViewerFileAccess {
    let url: URL
    private var scopes: [URL]

    init(url: URL) {
        self.url = url
        scopes = Self.beginLease(for: url)
    }

    var isReadable: Bool {
        FileManager.default.isReadableFile(atPath: url.path)
    }

    func end() {
        let active = scopes
        scopes.removeAll()
        active.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    static func beginLease(for url: URL) -> [URL] {
        let path = url.standardizedFileURL.path
        let roots = [BookmarkService.shared.overallFolderURL, BookmarkService.shared.mediaFolderURL]
            .compactMap { $0 }.filter {
                let root = $0.standardizedFileURL.path
                return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
            }
        return ([url] + roots).filter { $0.startAccessingSecurityScopedResource() }
    }

    deinit {
        scopes.forEach { $0.stopAccessingSecurityScopedResource() }
    }
}

// MARK: - Asynchrones Laden

/// Wird beim Schließen des Viewers ungültig. Ein verspätetes Ladeergebnis
/// wird verworfen, statt in eine bereits abgebaute View zu schreiben.
nonisolated final class DocumentViewerLoadToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

enum DocumentViewerLoadPipeline {
    // Bound simultaneous decodes when a batch of large files is dropped.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "CPM.DocumentViewer.Loading"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 3
        return queue
    }()
    /// Dekodieren/Lesen außerhalb des UI-Threads, Ergebnis auf dem Main
    /// Thread – nur wenn der Viewer in der Zwischenzeit nicht geschlossen
    /// wurde.
    static func run<T>(
        token: DocumentViewerLoadToken,
        url: URL? = nil,
        work: @escaping () -> T,
        completion: @escaping (T) -> Void
    ) {
        // Keep a separate lease until decoding finishes, even if the user
        // closes the viewer while a non-cancellable system importer is busy.
        let scopes = url.map { DocumentViewerFileAccess.beginLease(for: $0) } ?? []
        queue.addOperation {
            defer { scopes.forEach { $0.stopAccessingSecurityScopedResource() } }
            guard !token.isCancelled else { return }
            let result = work()
            DispatchQueue.main.async {
                guard !token.isCancelled else { return }
                completion(result)
            }
        }
    }
}

// MARK: - Bilder

nonisolated enum DocumentViewerImageLoader {
    /// Dekodiert genau EINMAL. Große Bilder werden auf 4096 Pixel in der
    /// längeren Kante heruntergerechnet (ImageIO-Thumbnail), damit mehrere
    /// geöffnete Viewer nicht den Speicher sprengen.
    static func load(url: URL, maximumPixelSize: Int = 4096) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let longestSide = max(pixelWidth, pixelHeight)
        let maxPixel = longestSide > 0
            ? min(longestSide, maximumPixelSize)
            : maximumPixelSize

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }
}

@MainActor
final class DocumentViewerImageContentView: DocumentViewerBaseContentView {

    private let token = DocumentViewerLoadToken()
    private let reportedURL: URL
    private var image: CGImage?
    private var zoomScale: CGFloat = 0
    private var panOffset: CGSize = .zero
    private var didInitialFit = false
    private var lastDragPoint: NSPoint?
    private var quickLookFallback: DocumentViewerQuickLookContentView?
    private var pendingViewport: DocumentViewerViewportState?

    private let minimumZoom: CGFloat = 0.02
    private let maximumZoom: CGFloat = 12

    init(url: URL) {
        self.reportedURL = url
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        DocumentViewerLoadPipeline.run(token: token, url: url, work: {
            DocumentViewerImageLoader.load(url: url)
        }, completion: { [weak self] loaded in
            guard let self else { return }
            guard let loaded else {
                // ImageIO kann z.B. ein Spezialformat nicht rastern, für
                // das macOS aber eine Quick-Look-Vorschau hat.
                self.installQuickLookFallback()
                return
            }
            self.image = loaded
            self.didInitialFit = false
            self.needsLayout = true
            self.needsDisplay = true
        })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        guard let image, !didInitialFit, bounds.width > 1, bounds.height > 1 else {
            clampPan()
            return
        }
        let fit = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        zoomScale = min(max(fit, minimumZoom), 1)
        didInitialFit = true
        panOffset = .zero
        if let pendingViewport {
            self.pendingViewport = nil
            restoreViewport(pendingViewport)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        guard let image else { return }

        let scale = zoomScale > 0 ? zoomScale : 1
        let drawSize = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let center = CGPoint(
            x: bounds.midX + panOffset.width,
            y: bounds.midY + panOffset.height
        )
        let rect = CGRect(
            x: center.x - drawSize.width / 2,
            y: center.y - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        NSGraphicsContext.current?.cgContext.draw(image, in: rect)
    }

    // MARK: Maus (normaler Drag verschiebt den Bildinhalt)

    override func mouseDown(with event: NSEvent) {
        lastDragPoint = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastDragPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        panOffset.width += point.x - last.x
        panOffset.height += point.y - last.y
        lastDragPoint = point
        clampPan()
        needsDisplay = true
        onViewportChanged?()
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    // MARK: Scrollen / Zoomen

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
            // Die Bild-View ist NICHT geflippt (y wächst nach oben). Ein
            // Scrollen nach oben (positives Delta) muss den Inhalt nach
            // unten bewegen – daher die umgekehrten Vorzeichen.
            panOffset.width += event.scrollingDeltaX
            panOffset.height -= event.scrollingDeltaY
            clampPan()
            needsDisplay = true
            onViewportChanged?()
            return
        }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        zoom(by: pow(1.12, delta), at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    private func zoom(by factor: CGFloat, at point: NSPoint) {
        guard image != nil, factor > 0 else { return }
        let oldScale = zoomScale > 0 ? zoomScale : 1
        let newScale = min(max(oldScale * factor, minimumZoom), maximumZoom)
        guard abs(newScale - oldScale) > 0.0001 else { return }

        let center = CGPoint(x: bounds.midX + panOffset.width, y: bounds.midY + panOffset.height)
        let contentPoint = CGPoint(
            x: (point.x - center.x) / oldScale,
            y: (point.y - center.y) / oldScale
        )
        zoomScale = newScale
        let newCenter = CGPoint(
            x: point.x - contentPoint.x * newScale,
            y: point.y - contentPoint.y * newScale
        )
        panOffset = CGSize(
            width: newCenter.x - bounds.midX,
            height: newCenter.y - bounds.midY
        )
        clampPan()
        needsDisplay = true
        onViewportChanged?()
    }

    override var viewportState: DocumentViewerViewportState? {
        if let pendingViewport { return pendingViewport }
        if let quickLookFallback { return quickLookFallback.viewportState }
        guard didInitialFit else { return nil }
        return DocumentViewerViewportState(zoom: zoomScale, offset: CGPoint(x: panOffset.width, y: panOffset.height))
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        if let quickLookFallback { quickLookFallback.restoreViewport(state); return }
        guard didInitialFit else { pendingViewport = state; return }
        zoomScale = min(max(state.zoom, minimumZoom), maximumZoom)
        panOffset = CGSize(width: state.offset.x, height: state.offset.y)
        clampPan()
        needsDisplay = true
    }

    private func clampPan() {
        guard let image, zoomScale > 0 else {
            panOffset = .zero
            return
        }
        let scaledWidth = CGFloat(image.width) * zoomScale
        let scaledHeight = CGFloat(image.height) * zoomScale
        let maxX = max(0, (scaledWidth - bounds.width) / 2)
        let maxY = max(0, (scaledHeight - bounds.height) / 2)
        panOffset.width = min(max(panOffset.width, -maxX), maxX)
        panOffset.height = min(max(panOffset.height, -maxY), maxY)
    }

    private func installQuickLookFallback() {
        guard quickLookFallback == nil else { return }
        let fallback = DocumentViewerQuickLookContentView(url: reportedURL)
        fallback.view.frame = bounds
        fallback.view.autoresizingMask = [.width, .height]
        addSubview(fallback.view)
        quickLookFallback = fallback
        fallback.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
        if let pendingViewport { fallback.restoreViewport(pendingViewport); self.pendingViewport = nil }
    }

    override func teardown() {
        token.cancel()
        image = nil
        quickLookFallback?.teardown()
        quickLookFallback?.view.removeFromSuperview()
        quickLookFallback = nil
    }
}

// MARK: - Scroll-Container mit Mausrad-Zoom

/// `NSScrollView`-Unterklasse für Text und Tabellen.
///
/// Präzises Trackpad-Scrollen bleibt beim nativen Scrollen (super), ein
/// klassisches Mausrad zoomt am Zeiger. Pinch übernimmt `allowsMagnification`
/// von AppKit. Beide Gesten blockieren sich dadurch nicht gegenseitig.
@MainActor
final class DocumentViewerZoomingScrollView: NSScrollView {
    var minimumZoom: CGFloat = 0.25 { didSet { minMagnification = minimumZoom } }
    var maximumZoom: CGFloat = 6 { didSet { maxMagnification = maximumZoom } }
    var onViewportChanged: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
            super.scrollWheel(with: event)
            onViewportChanged?()
            return
        }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        zoom(by: pow(1.12, delta), at: convert(event.locationInWindow, from: nil))
    }

    func zoom(by factor: CGFloat, at pointInSelf: NSPoint) {
        guard allowsMagnification, factor > 0 else { return }
        let old = magnification
        let new = min(max(old * factor, minimumZoom), maximumZoom)
        guard abs(new - old) > 0.0001 else { return }
        let pointInClipView = contentView.convert(pointInSelf, from: self)
        setMagnification(new, centeredAt: pointInClipView)
        onViewportChanged?()
    }

    var viewportState: DocumentViewerViewportState {
        DocumentViewerViewportState(zoom: magnification, offset: contentView.bounds.origin)
    }

    func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        magnification = min(max(state.zoom, minimumZoom), maximumZoom)
        layoutSubtreeIfNeeded()
        var proposed = contentView.bounds
        proposed.origin = state.offset
        contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(contentView)
    }
}

// MARK: - Skalierter Inhalt (Video, Audio, Quick Look)

/// Legt eine beliebige Inhalts-View in einen festen Ausschnitt und skaliert
/// sie bei Zoom über ihren tatsächlichen Frame. Dadurch bleiben Hit-Tests
/// (z.B. die Wiedergabeknöpfe eines Players) korrekt, anders als bei einer
/// reinen Layer-Transformation.
@MainActor
final class DocumentViewerScaledContentView: DocumentViewerBaseContentView, NSGestureRecognizerDelegate {

    private(set) var contentView: NSView
    private var zoomScale: CGFloat = 1
    private var panOffset: CGSize = .zero
    private var referenceSize: CGSize = .zero
    private var pendingViewport: DocumentViewerViewportState?
    private let wheelOverlay = DocumentViewerWheelOverlay()
    private var panStart: CGSize = .zero

    private let minimumZoom: CGFloat = 0.4
    private let maximumZoom: CGFloat = 6

    init(contentView: NSView, allowsMousePanning: Bool = false) {
        self.contentView = contentView
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        addSubview(contentView)
        wheelOverlay.target = self
        addSubview(wheelOverlay)
        if allowsMousePanning {
            let pan = NSPanGestureRecognizer(target: self, action: #selector(panContent(_:)))
            pan.buttonMask = 1
            pan.delegate = self
            addGestureRecognizer(pan)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        guard !NSEvent.modifierFlags.contains(.command) else { return false }
        let point = gestureRecognizer.location(in: self)
        var hit = contentView.hitTest(point)
        // Native media controls retain scrubbing/clicking; only the media
        // surface itself is draggable. Quick Look text selection is untouched.
        while let current = hit, current !== self {
            if current is NSControl || current is NSTextView { return false }
            hit = current.superview
        }
        return true
    }

    @objc private func panContent(_ gesture: NSPanGestureRecognizer) {
        if gesture.state == .began { panStart = panOffset }
        guard gesture.state == .began || gesture.state == .changed else { return }
        let delta = gesture.translation(in: self)
        panOffset = CGSize(width: panStart.width + delta.x, height: panStart.height + delta.y)
        clampPan()
        layoutContent()
        onViewportChanged?()
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        wheelOverlay.frame = bounds
        if referenceSize == .zero, bounds.width > 1, bounds.height > 1 {
            referenceSize = bounds.size
            if let pendingViewport {
                self.pendingViewport = nil
                restoreViewport(pendingViewport)
            }
        }
        clampPan()
        layoutContent()
        onViewportChanged?()
    }

    private func layoutContent() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scaled = CGSize(width: referenceSize.width * zoomScale, height: referenceSize.height * zoomScale)
        let centerX = bounds.midX + panOffset.width
        let centerY = bounds.midY + panOffset.height
        contentView.frame = CGRect(
            x: centerX - scaled.width / 2,
            y: centerY - scaled.height / 2,
            width: scaled.width,
            height: scaled.height
        )
        contentView.autoresizingMask = []
        // A stable bounds size scales the actual content and its hit regions.
        // Merely enlarging the frame lets Quick Look reflow at its old zoom.
        contentView.bounds = CGRect(origin: .zero, size: referenceSize)
    }

    // MARK: Vom Wheel-Overlay

    func handleScroll(_ event: NSEvent, from overlay: NSView) {
        if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
            panOffset.width += event.scrollingDeltaX
            panOffset.height += event.scrollingDeltaY
            clampPan()
            layoutContent()
            onViewportChanged?()
            return
        }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        zoom(by: pow(1.12, delta), at: point)
    }

    func handleMagnify(_ event: NSEvent, from overlay: NSView) {
        let point = convert(event.locationInWindow, from: nil)
        zoom(by: 1 + event.magnification, at: point)
    }

    func zoom(by factor: CGFloat, at point: NSPoint) {
        guard factor > 0, bounds.width > 1, bounds.height > 1 else { return }
        let old = zoomScale
        let new = min(max(old * factor, minimumZoom), maximumZoom)
        guard abs(new - old) > 0.0001 else { return }

        let oldFrame = currentContentFrame()
        guard oldFrame.width > 0, oldFrame.height > 0 else { return }
        let u = (point.x - oldFrame.minX) / oldFrame.width
        let v = (point.y - oldFrame.minY) / oldFrame.height

        zoomScale = new
        let scaled = CGSize(width: referenceSize.width * new, height: referenceSize.height * new)
        let originX = point.x - u * scaled.width
        let originY = point.y - v * scaled.height
        panOffset = CGSize(
            width: originX - (bounds.width - scaled.width) / 2,
            height: originY - (bounds.height - scaled.height) / 2
        )
        clampPan()
        layoutContent()
        onViewportChanged?()
    }

    override var viewportState: DocumentViewerViewportState? {
        if let pendingViewport { return pendingViewport }
        guard referenceSize != .zero else { return nil }
        return DocumentViewerViewportState(zoom: zoomScale,
            offset: CGPoint(x: panOffset.width, y: panOffset.height), referenceSize: referenceSize)
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        guard bounds.width > 1, bounds.height > 1 else { pendingViewport = state; return }
        zoomScale = min(max(state.zoom, minimumZoom), maximumZoom)
        referenceSize = state.referenceSize ?? bounds.size
        panOffset = CGSize(width: state.offset.x, height: state.offset.y)
        clampPan()
        layoutContent()
    }

    private func currentContentFrame() -> CGRect {
        let scaled = CGSize(width: referenceSize.width * zoomScale, height: referenceSize.height * zoomScale)
        return CGRect(
            x: bounds.midX + panOffset.width - scaled.width / 2,
            y: bounds.midY + panOffset.height - scaled.height / 2,
            width: scaled.width,
            height: scaled.height
        )
    }

    private func clampPan() {
        let maxX = max(0, (referenceSize.width * zoomScale - bounds.width) / 2)
        let maxY = max(0, (referenceSize.height * zoomScale - bounds.height) / 2)
        panOffset.width = min(max(panOffset.width, -maxX), maxX)
        panOffset.height = min(max(panOffset.height, -maxY), maxY)
    }

    override func stopPlayback() {
        (contentView as? DocumentViewerContentAdapter)?.stopPlayback()
    }

    override func teardown() {
        (contentView as? DocumentViewerContentAdapter)?.teardown()
        contentView.removeFromSuperview()
    }
}

/// Liegt unsichtbar über Video/Quick-Look und ist AUSSCHLIESSLICH für
/// Scroll-/Magnify-Ereignisse treffbar. Klicks und die nativen
/// Wiedergabeknöpfe gehen unverändert an den Inhalt darunter.
@MainActor
final class DocumentViewerWheelOverlay: NSView {
    weak var target: DocumentViewerScaledContentView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let type = NSApp.currentEvent?.type else { return nil }
        switch type {
        case .scrollWheel, .magnify, .smartMagnify:
            return super.hitTest(point)
        default:
            return nil
        }
    }

    override func scrollWheel(with event: NSEvent) {
        target?.handleScroll(event, from: self)
    }

    override func magnify(with event: NSEvent) {
        target?.handleMagnify(event, from: self)
    }
}

/// Wie `DocumentViewerWheelOverlay`, aber mit frei gesetzten Callbacks.
/// Wird über Text, Tabellen und PDF gelegt, damit Mausrad-Zoom und Pinch
/// zuverlässig ankommen, während Klicks und Textauswahl ungehindert den
/// Inhalt darunter erreichen.
@MainActor
final class DocumentViewerScrollEventOverlay: NSView {
    var onScroll: ((NSEvent) -> Void)?
    var onMagnify: ((NSEvent) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let type = NSApp.currentEvent?.type else { return nil }
        switch type {
        case .scrollWheel, .magnify, .smartMagnify:
            return super.hitTest(point)
        default:
            return nil
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if let onScroll {
            onScroll(event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        if let onMagnify {
            onMagnify(event)
        } else {
            super.magnify(with: event)
        }
    }
}

// MARK: - Audio / Video

@MainActor
final class DocumentViewerMediaContentView: DocumentViewerBaseContentView {

    private let player: AVPlayer
    private let playerView: AVPlayerView
    private let scaledContent: DocumentViewerScaledContentView

    init(url: URL, isVideo: Bool) {
        let player = AVPlayer(url: url)
        self.player = player

        let playerView = AVPlayerView(frame: .zero)
        playerView.player = player
        playerView.controlsStyle = .inline
        playerView.videoGravity = .resizeAspect
        // Keine Maximieren-/Vollbild-Schaltfläche: Der Viewer bleibt ein
        // eingebetteter Inhalt und öffnet kein zweites Fenster.
        playerView.showsFullScreenToggleButton = false
        playerView.allowsPictureInPicturePlayback = false
        self.playerView = playerView

        self.scaledContent = DocumentViewerScaledContentView(contentView: playerView, allowsMousePanning: true)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        scaledContent.layer?.backgroundColor = (isVideo ? NSColor.black : NSColor.controlBackgroundColor).cgColor
        addSubview(scaledContent)
        scaledContent.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override func layout() {
        super.layout()
        scaledContent.frame = bounds
    }

    override func stopPlayback() {
        player.pause()
    }

    override var viewportState: DocumentViewerViewportState? {
        var state = scaledContent.viewportState
        let time = player.currentTime().seconds
        if time.isFinite, time >= 0 { state?.playbackTime = time }
        return state
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        scaledContent.restoreViewport(state)
        if let time = state.playbackTime {
            player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
        }
    }

    override func teardown() {
        player.pause()
        playerView.player = nil
        player.replaceCurrentItem(with: nil)
        scaledContent.teardown()
        scaledContent.removeFromSuperview()
    }
}

// MARK: - Quick Look (Fallback für sonstige Formate)

@MainActor
final class DocumentViewerQuickLookContentView: DocumentViewerBaseContentView {

    private let quickLookView: QLPreviewView?
    private let scaledContent: DocumentViewerScaledContentView

    init(url: URL) {
        // `QLPreviewView(frame:style:)` ist failable. Schlägt die Instanz
        // fehl, zeigen wir stattdessen einen kompakten Hinweis – aber ohne
        // eine Quick-Look-Instanz vorzutäuschen.
        let preview = QLPreviewView(frame: .zero, style: .compact)
        preview?.shouldCloseWithWindow = false
        preview?.autostarts = false
        preview?.previewItem = url as NSURL
        preview?.refreshPreviewItem()
        self.quickLookView = preview

        let hosted: NSView = preview ?? DocumentViewerHintContentView(
            title: "Keine Vorschau verfügbar",
            detail: url.lastPathComponent
        )
        self.scaledContent = DocumentViewerScaledContentView(contentView: hosted)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        addSubview(scaledContent)
        scaledContent.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override func layout() {
        super.layout()
        scaledContent.frame = bounds
    }

    override func teardown() {
        quickLookView?.close()
        scaledContent.teardown()
        scaledContent.removeFromSuperview()
    }

    override var viewportState: DocumentViewerViewportState? { scaledContent.viewportState }
    override func restoreViewport(_ state: DocumentViewerViewportState) { scaledContent.restoreViewport(state) }
}

// MARK: - Kompakter Hinweis

@MainActor
final class DocumentViewerHintContentView: DocumentViewerBaseContentView {

    init(title: String, detail: String?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "doc.questionmark", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        titleField.textColor = .labelColor
        titleField.alignment = .center
        titleField.maximumNumberOfLines = 0

        let stack = NSStackView(views: [icon, titleField])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10

        if let detail, !detail.isEmpty {
            let detailField = NSTextField(labelWithString: detail)
            detailField.font = .systemFont(ofSize: 11)
            detailField.textColor = .secondaryLabelColor
            detailField.alignment = .center
            detailField.maximumNumberOfLines = 2
            detailField.lineBreakMode = .byTruncatingMiddle
            stack.addArrangedSubview(detailField)
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }
}
