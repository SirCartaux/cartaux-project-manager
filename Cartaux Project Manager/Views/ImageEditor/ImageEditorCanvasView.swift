//
//  ImageEditorCanvasView.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Zeichenfläche.
//
//  ⚠️ DIE ZEICHENFLÄCHE ZEIGT NUR DAS GERENDERTE BILD.
//  Was man sieht, ist genau das Ergebnis des Zeichenkerns
//  (`session.renderedImage`) – kein zweiter, „schnellerer" Zeichenweg für
//  die Anzeige. Alles, was zusätzlich sichtbar ist (Auswahlrahmen,
//  Anfasserpunkte, Zuschnitt, Pinselkreis), ist reine BEDIENOBERFLÄCHE und
//  liegt als Ebene darüber. Diese Trennung ist der Grund, warum die
//  Vorschau nie vom gespeicherten Ergebnis abweichen kann.
//
//  ⚠️ ZWEI KOORDINATENSYSTEME:
//  * DOKUMENT – Pixel der Leinwand, Ursprung links oben.
//  * ANSICHT – Punkte auf dem Bildschirm, nach Zoom.
//  Die Umrechnung liegt in `CanvasMetrics`. Wer hier eine Position
//  berechnet, benutzt sie – gemischte Systeme sind in einem Bildprogramm
//  die zuverlässigste Fehlerquelle.
//
//  ⚠️ AUFBAU: Bewusst in mehrere kleine Bausteine zerlegt. Ein einziger,
//  großer `body` hat in diesem Projekt schon einmal den Typ-Prüfer
//  scheitern lassen (siehe `ProjectDetailView`) – die Auswahlhilfen sind
//  deshalb eigene `@ViewBuilder`-Eigenschaften.
//

import SwiftUI
import AppKit

// MARK: - Umrechnung

/// Die Umrechnung zwischen Dokument- und Ansichtskoordinaten.
struct CanvasMetrics {

    let zoom: CGFloat
    let documentSize: CGSize

    var displaySize: CGSize {
        CGSize(width: documentSize.width * zoom, height: documentSize.height * zoom)
    }

    func viewPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * zoom, y: point.y * zoom)
    }

    func viewRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x * zoom,
            y: rect.origin.y * zoom,
            width: rect.width * zoom,
            height: rect.height * zoom
        )
    }

    func documentPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / zoom, y: point.y / zoom)
    }

    func documentRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x / zoom,
            y: rect.origin.y / zoom,
            width: rect.width / zoom,
            height: rect.height / zoom
        )
    }
}

// MARK: - Anfasserpunkte

/// Die greifbaren Punkte einer Auswahl.
enum ImageEditorHandle: String, CaseIterable, Identifiable {

    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    case rotation

    var id: String { rawValue }

    /// Die Lage des Punktes in der lokalen Ebenenbox (Anteile: 0 … 1).
    var unitPoint: CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: 0, y: 0)
        case .top: return CGPoint(x: 0.5, y: 0)
        case .topRight: return CGPoint(x: 1, y: 0)
        case .right: return CGPoint(x: 1, y: 0.5)
        case .bottomRight: return CGPoint(x: 1, y: 1)
        case .bottom: return CGPoint(x: 0.5, y: 1)
        case .bottomLeft: return CGPoint(x: 0, y: 1)
        case .left: return CGPoint(x: 0, y: 0.5)
        case .rotation: return CGPoint(x: 0.5, y: 0)
        }
    }

    static let resizeHandles: [ImageEditorHandle] = [
        .topLeft, .top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left
    ]

    var changesWidth: Bool {
        switch self {
        case .topLeft, .left, .bottomLeft, .topRight, .right, .bottomRight: return true
        default: return false
        }
    }

    var changesHeight: Bool {
        switch self {
        case .topLeft, .top, .topRight, .bottomLeft, .bottom, .bottomRight: return true
        default: return false
        }
    }

    /// Der gegenüberliegende Punkt – er bleibt beim Ziehen stehen.
    var opposite: ImageEditorHandle? {
        switch self {
        case .topLeft: return .bottomRight
        case .top: return .bottom
        case .topRight: return .bottomLeft
        case .right: return .left
        case .bottomRight: return .topLeft
        case .bottom: return .top
        case .bottomLeft: return .topRight
        case .left: return .right
        case .rotation: return nil
        }
    }
}

// MARK: - Die Zeichenfläche

struct ImageEditorCanvasView: View {

    @Bindable var session: ImageEditorSession

    // MARK: Zug-Zustand

    /// Läuft gerade ein Zug? Wird beim ersten `onChanged` gesetzt und beim
    /// Loslassen wieder zurückgenommen.
    @State var isDragging = false
    @State var hoverLocation: CGPoint?

    /// Doppelklick-Erkennung (gleiches Muster wie in den Kacheln der App).
    @State var lastClickDate = Date.distantPast
    @State var lastClickPoint = CGPoint.zero

    /// Werkzeugspezifischer Zustand während des Zuges.
    @State var shapeDraftStart: CGPoint?
    @State var shapeDraftCurrent: CGPoint?
    @State var cropDraftStart: CGPoint?
    @State var cropDraftCurrent: CGPoint?
    @State var brushPreviousPoint: CGPoint?
    @State var draggedLayerStartCenters: [UUID: CGPoint] = [:]
    @State var selectionDragStart: CGPoint?
    @State var extendingSelection = false
    /// Die Ebene, wie sie beim Beginn des Skalierens/Drehens aussah. Alle
    /// Zwischenschritte werden daraus berechnet, nie aufaddiert.
    @State var transformStartLayer: ImageEditorLayer?
    @State var transformHandle: ImageEditorHandle = .bottomRight
    @State var rotationStartAngle: Double?
    @State var penDragNodeID: UUID?
    @State var penDragHandle: ImageEditorPenHandle = .point

    /// Der Name des Koordinatenraums, in dem alle Mauspositionen gemeldet
    /// werden. Ein Name und nicht die Standardebene, weil die Zeichenfläche
    /// in einer ScrollView liegt – ohne ihn wären die Werte um die
    /// Bildlaufposition verschoben.
    static let canvasSpace = "imageEditorCanvasSpace"

    private let canvasPadding: CGFloat = 56

    var metrics: CanvasMetrics {
        CanvasMetrics(zoom: session.zoom, documentSize: session.document.canvasSize)
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            canvasStack
                .padding(canvasPadding)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Aufbau

    private var canvasStack: some View {
        ZStack(alignment: .topLeading) {
            transparencyCheckerboard
            renderedContent
            interactionOverlay
        }
        .frame(width: max(1, metrics.displaySize.width), height: max(1, metrics.displaySize.height))
        .background(
            Rectangle()
                .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .coordinateSpace(name: Self.canvasSpace)
        .contentShape(Rectangle())
        .gesture(canvasGesture)
        .onContinuousHover(coordinateSpace: .named(Self.canvasSpace)) { phase in
            switch phase {
            case .active(let point): hoverLocation = point
            case .ended: hoverLocation = nil
            }
        }
    }

    /// Die Schachbrettfläche zeigt, was durchsichtig ist – ohne sie wäre
    /// „kein Hintergrund" von „weißer Hintergrund" nicht zu unterscheiden.
    private var transparencyCheckerboard: some View {
        Image(nsImage: Self.checkerImage)
            .resizable(resizingMode: .tile)
            .frame(width: metrics.displaySize.width, height: metrics.displaySize.height)
    }

    private static let checkerImage: NSImage = {
        let size: CGFloat = 16
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        NSColor(white: 0.87, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: size / 2, height: size / 2).fill()
        NSRect(x: size / 2, y: size / 2, width: size / 2, height: size / 2).fill()
        image.unlockFocus()
        return image
    }()

    @ViewBuilder
    private var renderedContent: some View {
        if let image = session.renderedImage {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: metrics.displaySize.width, height: metrics.displaySize.height)
        }
    }

    // MARK: Bedienoberfläche über dem Bild

    private var interactionOverlay: some View {
        overlayShapes
            .frame(width: metrics.displaySize.width, height: metrics.displaySize.height, alignment: .topLeading)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var overlayShapes: some View {
        ZStack(alignment: .topLeading) {
            switch session.tool {
            case .crop:
                cropOverlay
            case .shape:
                shapePreviewOverlay
            case .pen:
                penOverlay
            case .eraser, .restore:
                brushCursorOverlay
            case .magicWand:
                wandHintOverlay
            case .select, .text, .eyedropper:
                selectionOverlay
            }
        }
        .frame(width: metrics.displaySize.width, height: metrics.displaySize.height, alignment: .topLeading)
    }

    // MARK: Auswahl

    @ViewBuilder
    private var selectionOverlay: some View {
        ForEach(session.selectedLayers) { layer in
            selectionOutline(for: layer)
        }
    }

    @ViewBuilder
    private func selectionOutline(for layer: ImageEditorLayer) -> some View {
        let corners = layer.corners.map { metrics.viewPoint($0) }

        ZStack(alignment: .topLeading) {
            Path { path in
                guard let first = corners.first else { return }
                path.move(to: first)
                for point in corners.dropFirst() { path.addLine(to: point) }
                path.closeSubpath()
            }
            .stroke(
                Color.accentColor,
                style: StrokeStyle(lineWidth: 1.5, dash: layer.isLocked ? [4, 3] : [])
            )

            if !layer.isLocked, session.selectedLayerIDs.count == 1 {
                ForEach(ImageEditorHandle.resizeHandles) { handle in
                    handleMark(at: handlePosition(handle, for: layer))
                }
                rotationHandle(for: layer)
            }
        }
    }

    private func handleMark(at point: CGPoint) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
            .frame(width: 9, height: 9)
            .position(point)
    }

    @ViewBuilder
    private func rotationHandle(for layer: ImageEditorLayer) -> some View {
        let stem = rotationStem(for: layer)
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: stem.base)
                path.addLine(to: stem.tip)
            }
            .stroke(Color.accentColor, lineWidth: 1.5)

            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                .frame(width: 11, height: 11)
                .position(stem.tip)
        }
    }

    /// Die Lage eines Anfassers in Ansichtskoordinaten.
    func handlePosition(_ handle: ImageEditorHandle, for layer: ImageEditorLayer) -> CGPoint {
        let local = CGPoint(
            x: (handle.unitPoint.x - 0.5) * layer.size.width,
            y: (handle.unitPoint.y - 0.5) * layer.size.height
        )
        return metrics.viewPoint(layer.documentPoint(fromLocal: local))
    }

    /// Der Drehpunkt sitzt 26 Punkte über der Oberkante – in
    /// Ebenenrichtung, damit er bei einer gedrehten Ebene mitwandert.
    func rotationStem(for layer: ImageEditorLayer) -> (base: CGPoint, tip: CGPoint) {
        let offset = 26 / max(0.05, metrics.zoom)
        let base = layer.documentPoint(fromLocal: CGPoint(x: 0, y: -layer.size.height / 2))
        let tip = layer.documentPoint(fromLocal: CGPoint(x: 0, y: -layer.size.height / 2 - offset))
        return (metrics.viewPoint(base), metrics.viewPoint(tip))
    }

    // MARK: Zuschneiden

    @ViewBuilder
    private var cropOverlay: some View {
        let rect = metrics.viewRect(session.pendingCropRect ?? cropRectBeingDrawn ?? session.document.canvasRect)

        ZStack(alignment: .topLeading) {
            // Alles außerhalb des Ausschnitts abdunkeln.
            Path { path in
                path.addRect(CGRect(origin: .zero, size: metrics.displaySize))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))

            Path { path in
                path.addRect(rect)
            }
            .stroke(Color.white, lineWidth: 1.5)

            // Drittel-Regel – beim Zuschneiden eine der wenigen Hilfen, die
            // man wirklich benutzt.
            Path { path in
                for step in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(step) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    let y = rect.minY + rect.height * CGFloat(step) / 3
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.75)
        }
    }

    var cropRectBeingDrawn: CGRect? {
        guard let start = cropDraftStart, let current = cropDraftCurrent else { return nil }
        let a = metrics.documentPoint(start)
        let b = metrics.documentPoint(current)
        return CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    // MARK: Form-Vorschau

    @ViewBuilder
    private var shapePreviewOverlay: some View {
        if let start = shapeDraftStart, let current = shapeDraftCurrent {
            Path { path in
                path.addRect(CGRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                ))
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
        }
    }

    // MARK: Stift

    @ViewBuilder
    private var penOverlay: some View {
        if let draft = session.penDraft {
            penDraftOverlay(draft)
        } else if let layer = session.selectedLayer, case .pen(let pen) = layer.content {
            penLayerOverlay(layer: layer, pen: pen)
        }
    }

    @ViewBuilder
    private func penDraftOverlay(_ draft: ImageEditorPenContent) -> some View {
        let points = draft.nodes.map { metrics.viewPoint(draftPoint($0.point)) }

        ZStack(alignment: .topLeading) {
            Path { path in
                guard let first = points.first else { return }
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
            }
            .stroke(Color.accentColor, lineWidth: 1.5)

            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                nodeMark(at: point, isSelected: false)
            }
        }
    }

    @ViewBuilder
    private func penLayerOverlay(layer: ImageEditorLayer, pen: ImageEditorPenContent) -> some View {
        ZStack(alignment: .topLeading) {
            penOutlinePath(layer: layer, pen: pen)

            ForEach(pen.nodes) { node in
                ForEach(handlesFor(node: node), id: \.0) { handle, point in
                    nodeMark(
                        at: metrics.viewPoint(point),
                        isSelected: handle == .point && session.selectedPenNodeID == node.id
                    )
                }
            }
        }
    }

    /// Die dünne Umrisslinie über einer Pfadebene – sie zeigt, welche Punkte
    /// wozu gehören. Der Pfad selbst wird ja bereits aus dem Dokument
    /// gezeichnet (er ist Teil des Bildes), hier geht es nur um die
    /// Bedienhilfe.
    private func penOutlinePath(layer: ImageEditorLayer, pen: ImageEditorPenContent) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                guard let cgPath = ImageEditorContentRenderer.path(
                    for: pen,
                    in: CGRect(origin: .zero, size: layer.size)
                ) else { return }

                // Der Pfad wird in Ebenenkoordinaten gebaut; hier wird er
                // über die Ebenenlage in den Dokumentraum und von dort in
                // Ansichtskoordinaten übertragen.
                let local = CGAffineTransform(
                    translationX: -layer.size.width / 2,
                    y: -layer.size.height / 2
                )
                let rotated = CGAffineTransform(rotationAngle: CGFloat(layer.rotation) * .pi / 180)
                let placed = CGAffineTransform(translationX: layer.center.x, y: layer.center.y)
                let transform = local
                    .concatenating(rotated)
                    .concatenating(placed)
                    .concatenating(CGAffineTransform(scaleX: metrics.zoom, y: metrics.zoom))
                path.addPath(Path(cgPath), transform: transform)
            }
            .stroke(Color.accentColor.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func nodeMark(at point: CGPoint, isSelected: Bool) -> some View {
        Rectangle()
            .fill(isSelected ? Color.accentColor : Color.white)
            .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1.5))
            .frame(width: 8, height: 8)
            .position(point)
    }

    /// Die sichtbaren Ausgleichspunkte eines Stützpunkts, in
    /// Dokumentkoordinaten.
    func handlesFor(node: ImageEditorPenNode) -> [(ImageEditorPenHandle, CGPoint)] {
        guard let layer = session.selectedLayer else { return [] }
        var result: [(ImageEditorPenHandle, CGPoint)] = []
        if node.controlIn != .zero {
            result.append((.controlIn, session.documentPoint(
                forNormalizedPoint: CGPoint(x: node.point.x + node.controlIn.x, y: node.point.y + node.controlIn.y),
                in: layer
            )))
        }
        if node.controlOut != .zero {
            result.append((.controlOut, session.documentPoint(
                forNormalizedPoint: CGPoint(x: node.point.x + node.controlOut.x, y: node.point.y + node.controlOut.y),
                in: layer
            )))
        }
        result.append((.point, session.documentPoint(forNormalizedPoint: node.point, in: layer)))
        return result
    }

    /// Punkt eines noch nicht abgeschlossenen Pfades (normiert auf die
    /// Leinwand) in Dokumentkoordinaten.
    private func draftPoint(_ normalized: CGPoint) -> CGPoint {
        CGPoint(
            x: normalized.x * session.document.canvasSize.width,
            y: normalized.y * session.document.canvasSize.height
        )
    }

    // MARK: Pinsel und Zauberstab

    @ViewBuilder
    private var brushCursorOverlay: some View {
        if let location = hoverLocation {
            let radius = session.brushRadius / 2 * session.zoom
            Circle()
                .stroke(Color.white, lineWidth: 1.5)
                .background(Circle().stroke(Color.black.opacity(0.55), lineWidth: 3))
                .frame(width: radius * 2, height: radius * 2)
                .position(location)
        }
    }

    @ViewBuilder
    private var wandHintOverlay: some View {
        if let location = hoverLocation {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .position(x: location.x + 14, y: location.y - 14)
        }
    }
}
