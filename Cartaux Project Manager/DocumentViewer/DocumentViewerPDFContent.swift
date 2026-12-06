import AppKit
import PDFKit

// MARK: - PDF

@MainActor
final class DocumentViewerPDFContentView: DocumentViewerBaseContentView {

    private let token = DocumentViewerLoadToken()
    private let pdfView = DocumentViewerPDFView(frame: .zero)
    private let scrollOverlay = DocumentViewerScrollEventOverlay()
    private var didInitialFit = false
    private var hint: DocumentViewerHintContentView?
    private var pendingViewport: DocumentViewerViewportState?

    init(url: URL) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor

        pdfView.frame = bounds
        pdfView.autoresizingMask = [.width, .height]
        pdfView.autoScales = false
        pdfView.minScaleFactor = 0.1
        pdfView.maxScaleFactor = 8
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .textBackgroundColor
        addSubview(pdfView)

        scrollOverlay.onScroll = { [weak self] event in
            self?.pdfView.scrollWheel(with: event)
            self?.onViewportChanged?()
        }
        scrollOverlay.onMagnify = { [weak self] event in
            self?.pdfView.magnify(with: event)
            self?.onViewportChanged?()
        }
        addSubview(scrollOverlay)

        DocumentViewerLoadPipeline.run(token: token, url: url, work: {
            PDFDocument(url: url)
        }, completion: { [weak self] document in
            guard let self else { return }
            guard let document else {
                self.showHint("Dieses PDF kann nicht geöffnet werden.")
                return
            }
            self.pdfView.document = document
            self.pdfView.layoutDocumentView()
            self.fitInitialScale(force: true)
        })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override func layout() {
        super.layout()
        pdfView.frame = bounds
        scrollOverlay.frame = bounds
        hint?.frame = bounds
        fitInitialScale(force: false)
    }

    /// Setzt den Zoom NUR beim ersten sinnvollen Layout. Spätere
    /// Größenänderungen verändern den sichtbaren Ausschnitt, nicht den Zoom.
    private func fitInitialScale(force: Bool) {
        guard pdfView.document != nil, bounds.width > 1, bounds.height > 1 else { return }
        guard force || !didInitialFit else { return }
        pdfView.layoutDocumentView()
        let fit = pdfView.scaleFactorForSizeToFit
        guard fit.isFinite, fit > 0 else { return }
        pdfView.scaleFactor = min(max(fit, pdfView.minScaleFactor), 4)
        didInitialFit = true
        if let pendingViewport { self.pendingViewport = nil; restoreViewport(pendingViewport) }
    }

    override var viewportState: DocumentViewerViewportState? {
        if let pendingViewport { return pendingViewport }
        guard didInitialFit, let clip = pdfView.documentView?.enclosingScrollView?.contentView else { return nil }
        return DocumentViewerViewportState(zoom: pdfView.scaleFactor, offset: clip.bounds.origin)
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        guard didInitialFit else { pendingViewport = state; return }
        pdfView.scaleFactor = min(max(state.zoom, pdfView.minScaleFactor), pdfView.maxScaleFactor)
        pdfView.layoutDocumentView()
        guard let scroll = pdfView.documentView?.enclosingScrollView else { return }
        var proposed = scroll.contentView.bounds
        proposed.origin = state.offset
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(proposed).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func showHint(_ message: String) {
        guard hint == nil else { return }
        pdfView.removeFromSuperview()
        scrollOverlay.removeFromSuperview()
        let view = DocumentViewerHintContentView(title: message, detail: nil)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        hint = view
    }

    override func teardown() {
        token.cancel()
        pdfView.document = nil
        pdfView.removeFromSuperview()
        scrollOverlay.removeFromSuperview()
        hint?.removeFromSuperview()
        hint = nil
    }
}

/// PDFView-Unterklasse mit Mausrad-Zoom am Zeiger. Normales Ziehen bleibt
/// die native Textauswahl; präzises Trackpad-Scrollen bleibt natives
/// Scrollen; Pinch zoomt.
@MainActor
final class DocumentViewerPDFView: PDFView {

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
            documentView?.enclosingScrollView?.scrollWheel(with: event)
            return
        }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        zoom(by: pow(1.12, delta), at: convert(event.locationInWindow, from: nil))
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    func zoom(by factor: CGFloat, at point: NSPoint) {
        guard document != nil, factor > 0 else { return }
        let old = scaleFactor
        let new = min(max(old * factor, minScaleFactor), maxScaleFactor)
        guard abs(new - old) > 0.0001 else { return }

        // A document-view coordinate is not stable when PDFKit relays out
        // pages. Preserve the point in PDF page coordinates instead.
        guard let page = page(for: point, nearest: true) else { return }
        let pagePoint = convert(point, to: page)

        scaleFactor = new
        layoutDocumentView()

        guard let documentView, let scrollView = documentView.enclosingScrollView else { return }
        let clipView = scrollView.contentView
        let after = clipView.convert(convert(pagePoint, from: page), from: self)
        let desired = clipView.convert(point, from: self)
        var proposed = clipView.bounds
        proposed.origin.x += after.x - desired.x
        proposed.origin.y += after.y - desired.y
        clipView.scroll(to: clipView.constrainBoundsRect(proposed).origin)
        scrollView.reflectScrolledClipView(clipView)
    }
}
