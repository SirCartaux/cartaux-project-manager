import CoreGraphics

// MARK: - Resize-Richtungen

/// Die Kanten eines Viewers, die gerade gezogen werden. Eine Ecke ist einfach
/// die Kombination ihrer beiden Kanten (z.B. `.top` + `.left`), dadurch gibt
/// es genau EINE Resize-Implementierung für alle acht Richtungen.
struct DocumentViewerResizeEdges: OptionSet, Hashable {
    let rawValue: Int

    static let left   = DocumentViewerResizeEdges(rawValue: 1 << 0)
    static let right  = DocumentViewerResizeEdges(rawValue: 1 << 1)
    static let top    = DocumentViewerResizeEdges(rawValue: 1 << 2)
    static let bottom = DocumentViewerResizeEdges(rawValue: 1 << 3)

    static let horizontal: DocumentViewerResizeEdges = [.left, .right]
    static let vertical: DocumentViewerResizeEdges = [.top, .bottom]

    var hasHorizontalEdge: Bool { !intersection(.horizontal).isEmpty }
    var hasVerticalEdge: Bool { !intersection(.vertical).isEmpty }

    /// Für den passenden Cursor: Ecke, Kante oder (leer) nichts.
    var isCorner: Bool { hasHorizontalEdge && hasVerticalEdge }
}

// MARK: - Geometrie (rein, ohne AppKit)

/// Alle Positions- und Größenregeln des Dokumenten-Bereichs an EINER Stelle.
///
/// Bewusst `CoreGraphics`-only: So lässt sich die komplette Logik ohne
/// laufende App testen – inklusive der Zusicherung, dass beim Verkleinern
/// an einer Kante immer die GEGENÜBERLIEGENDE Kante stehen bleibt.
enum DocumentViewerGeometry {

    /// Unter dieser Größe lässt sich ein Viewer nicht mehr sinnvoll bedienen.
    static let minimumSize = CGSize(width: 220, height: 150)

    /// Startgröße eines Viewers. Wird an die verfügbare Projektbreite und
    /// die sichtbare Höhe angepasst (siehe `initialFrame`).
    static let preferredSize = CGSize(width: 560, height: 430)

    /// Freiraum unter dem tiefsten Viewer, damit dessen Unterkante beim
    /// vollständigen Herunterscrollen nicht am Fensterrand klebt.
    static let bottomContentGap: CGFloat = 100

    /// Abstand der Startposition vom unteren sichtbaren Rand.
    static let placementBottomInset: CGFloat = 24

    /// Versatz mehrerer gleichzeitig abgelegter Viewer.
    static let cascadeStep: CGFloat = 26

    // MARK: Begrenzungen

    /// Passt Breite und X-Position in den Projektbereich ein. Die Höhe und
    /// die Unterkante bleiben unangetastet – nach unten darf ein Viewer
    /// bewusst über den sichtbaren Bereich hinauswachsen.
    static func clampedToCanvasWidth(_ frame: CGRect, canvasWidth: CGFloat) -> CGRect {
        let available = max(1, canvasWidth)
        var result = frame
        let maxWidth = max(1, available)
        result.size.width = min(maxWidth, max(1, result.width))
        let maxX = max(0, available - result.width)
        result.origin.x = min(max(result.origin.x, 0), maxX)
        if result.origin.y < 0 { result.origin.y = 0 }
        return result
    }

    /// Verschiebt den kompletten Viewer. Links/rechts und oben wird
    /// begrenzt, unten absichtlich NICHT (der Scrollinhalt wächst mit).
    static func moved(_ frame: CGRect, by delta: CGSize, canvasWidth: CGFloat) -> CGRect {
        var result = frame
        result.origin.x += delta.width
        result.origin.y += delta.height
        return clampedToCanvasWidth(result, canvasWidth: canvasWidth)
    }

    // MARK: Acht Resize-Richtungen

    /// Verändert NUR die in `edges` genannten Kanten.
    ///
    /// Die jeweils gegenüberliegende Kante wird aus dem Ausgangsrechteck
    /// übernommen und nie verschoben. Wird die Mindestgröße erreicht, bleibt
    /// die Bewegung an dieser Grenze stehen – es gibt keinen Sprung und
    /// keine zentrierte/symmetrische Skalierung.
    static func resized(
        _ frame: CGRect,
        edges: DocumentViewerResizeEdges,
        by delta: CGSize,
        canvasWidth: CGFloat
    ) -> CGRect {
        guard !edges.isEmpty else { return frame }

        let availableWidth = max(1, canvasWidth)
        let minWidth = min(minimumSize.width, availableWidth)
        let minHeight = minimumSize.height

        var minX = frame.minX
        var maxX = frame.maxX
        var minY = frame.minY
        var maxY = frame.maxY

        if edges.contains(.left) {
            // Rechte Kante bleibt exakt stehen.
            let upper = max(0, maxX - minWidth)
            minX = min(max(frame.minX + delta.width, 0), upper)
        }
        if edges.contains(.right) {
            // Linke Kante bleibt exakt stehen.
            let lower = min(availableWidth, minX + minWidth)
            maxX = max(min(frame.maxX + delta.width, availableWidth), lower)
        }
        if edges.contains(.top) {
            // Untere Kante bleibt exakt stehen.
            let upper = max(0, maxY - minHeight)
            minY = min(max(frame.minY + delta.height, 0), upper)
        }
        if edges.contains(.bottom) {
            // Obere Kante bleibt exakt stehen.
            maxY = max(frame.maxY + delta.height, minY + minHeight)
        }

        let result = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        // Eine reine Horizontal-/Vertikal-Geste darf die jeweils andere
        // Ausdehnung nicht verändern; `resized` fasst sie ohnehin nicht an.
        return result
    }

    // MARK: Scrollhöhe

    /// Window coordinates are unflipped: the lower edge has the smaller Y.
    /// Smooth acceleration avoids a jump as the pointer enters the edge zone.
    static func autoScrollVelocity(pointer: CGPoint, viewport: CGRect, edgeDistance: CGFloat = 56) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0, edgeDistance > 0,
              pointer.x >= viewport.minX, pointer.x <= viewport.maxX else { return 0 }
        let bottom = pointer.y - viewport.minY
        let top = viewport.maxY - pointer.y
        if bottom < edgeDistance {
            let strength = min(1, max(0, 1 - bottom / edgeDistance))
            return 900 * strength * strength
        }
        if top < edgeDistance {
            let strength = min(1, max(0, 1 - top / edgeDistance))
            return -900 * strength * strength
        }
        return 0
    }

    /// Erforderliche Höhe des scrollbaren Projektinhalts.
    ///
    /// Es gilt der GRÖSSERE Wert aus:
    ///  1. normaler Inhaltshöhe (Asset-Liste bzw. sichtbarer Bereich) und
    ///  2. tiefster Viewer-Unterkante plus Freiraum.
    static func requiredContentHeight(
        normalContentHeight: CGFloat,
        viewerFrames: [CGRect],
        gap: CGFloat = bottomContentGap
    ) -> CGFloat {
        let normal = max(0, normalContentHeight)
        guard let deepestBottom = viewerFrames.map(\.maxY).max() else {
            return normal
        }
        return max(normal, deepestBottom + max(0, gap))
    }

    // MARK: Startposition

    /// Startgröße und -position eines neuen Viewers.
    ///
    /// `visibleBottom` ist die Unterkante des aktuell sichtbaren
    /// Scroll-Ausschnitts im Inhalts-Koordinatensystem. Der Viewer landet
    /// nahe daran, aber so, dass er ganz oder größtenteils sichtbar ist.
    static func initialFrame(
        index: Int,
        canvasWidth: CGFloat,
        viewportHeight: CGFloat,
        visibleBottom: CGFloat
    ) -> CGRect {
        let availableWidth = max(1, canvasWidth)
        let horizontalMargin: CGFloat = 24
        let width = min(
            preferredSize.width,
            max(min(minimumSize.width, availableWidth), availableWidth - horizontalMargin * 2)
        )

        let usableViewport = viewportHeight > 0 ? viewportHeight : preferredSize.height + placementBottomInset * 2
        let height = min(
            preferredSize.height,
            max(minimumSize.height, usableViewport - placementBottomInset * 2)
        )

        // Bei vielen gleichzeitig abgelegten Dateien nicht beliebig weit
        // nach oben staffeln – sonst wäre der oberste Viewer nicht mehr
        // größtenteils sichtbar.
        let step = CGFloat(min(max(0, index), 6)) * cascadeStep
        let maxX = max(0, availableWidth - width)
        let x = min(horizontalMargin + step, maxX)
        let bottomInset = placementBottomInset + step
        let bottom = max(0, visibleBottom - bottomInset)
        let y = max(0, bottom - height)

        return clampedToCanvasWidth(
            CGRect(x: x, y: y, width: width, height: height),
            canvasWidth: availableWidth
        )
    }

    /// Wie viel zusätzlicher Scroll-Platz unterhalb aller Viewer nötig ist.
    static func extraScrollSpace(
        viewerFrames: [CGRect],
        viewportHeight: CGFloat,
        gap: CGFloat = bottomContentGap
    ) -> CGFloat {
        let required = requiredContentHeight(
            normalContentHeight: max(0, viewportHeight),
            viewerFrames: viewerFrames,
            gap: gap
        )
        return max(0, required - max(0, viewportHeight))
    }
}
