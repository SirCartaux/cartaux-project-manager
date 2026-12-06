//
//  ImageEditorSession+Pen.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Das Stift-Werkzeug – Pfade mit bearbeitbaren
//  Stützpunkten.
//
//  ⚠️ WARUM DIE STÜTZPUNKTE NORMIERT GESPEICHERT WERDEN:
//  Sie liegen als Anteile (0 … 1) der Ebenenbox vor (siehe
//  `ImageEditorPenNode`). Dadurch bleibt ein Pfad beim Skalieren der Ebene
//  in Form, ohne dass ein einziger Wert nachgerechnet werden muss – und die
//  Rücknahme vergleicht nur Zahlen, die sich tatsächlich geändert haben.
//
//  ⚠️ ZWEI ZUSTÄNDE, ZWEI BOXEN:
//  Solange ein Pfad GEZEICHNET wird (`penDraft`), bezieht sich „normiert"
//  auf die ganze LEINWAND – es gibt ja noch keine Ebene. Beim Abschließen
//  wird der Pfad auf seine eigene Bounding-Box zusammengezogen und daraus
//  eine Ebene (`commitPenDraft`). Danach bezieht sich „normiert" auf diese
//  Box. Beide Wege sind über `normalizedPoint(forDocumentPoint:)` bzw.
//  `penBox(for:)` gekapselt, damit diese Umrechnung an genau einer Stelle
//  steht.
//

import Foundation
import CoreGraphics

extension ImageEditorSession {

    // MARK: - Pfad zeichnen

    /// Beginnt einen neuen Pfad. Der erste Stützpunkt liegt an `docPoint`.
    @discardableResult
    func beginPenDraft(atDocumentPoint docPoint: CGPoint) -> UUID? {
        var draft = ImageEditorPenContent()
        draft.nodes = [ImageEditorPenNode(point: normalizedDraftPoint(docPoint))]
        draft.fill = currentFill
        draft.strokeColor = shapeStrokeColor
        draft.strokeWidth = penStrokeWidth
        draft.isClosed = false
        penDraft = draft
        selectedPenNodeID = draft.nodes.first?.id
        selectedPenHandle = .point
        return draft.nodes.first?.id
    }

    /// Einen weiteren Stützpunkt anhängen.
    @discardableResult
    func addPenNode(atDocumentPoint docPoint: CGPoint) -> UUID? {
        guard var draft = penDraft else { return beginPenDraft(atDocumentPoint: docPoint) }
        let node = ImageEditorPenNode(point: normalizedDraftPoint(docPoint))
        draft.nodes.append(node)
        penDraft = draft
        selectedPenNodeID = node.id
        selectedPenHandle = .point
        scheduleRender()
        return node.id
    }

    /// Beim Ziehen direkt nach dem Setzen entstehen die Ausgleichspunkte –
    /// das ist das Verhalten, das man vom Stift kennt: Klick setzt eine
    /// Ecke, Ziehen eine Kurve.
    func dragPenDraftHandle(nodeID: UUID, controlOffsetNormalized offset: CGPoint) {
        guard var draft = penDraft,
              let index = draft.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        draft.nodes[index].controlIn = CGPoint(x: -offset.x, y: -offset.y)
        draft.nodes[index].controlOut = offset
        penDraft = draft
        scheduleRender()
    }

    /// Den Pfad abschließen und zu einer Ebene machen.
    func commitPenDraft() {
        guard let draft = penDraft else { return }
        penDraft = nil
        selectedPenNodeID = nil

        guard draft.nodes.count >= 2 else { return }
        let canvas = document.canvasSize
        guard canvas.width > 1, canvas.height > 1 else { return }

        // Bounding-Box über Ankerpunkte UND Ausgleichspunkte – sonst würde
        // eine Kurve an der Kante der neuen Box abgeschnitten.
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        func include(_ point: CGPoint) {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        for node in draft.nodes {
            include(node.point)
            include(CGPoint(x: node.point.x + node.controlIn.x, y: node.point.y + node.controlIn.y))
            include(CGPoint(x: node.point.x + node.controlOut.x, y: node.point.y + node.controlOut.y))
        }

        // Etwas Luft, damit eine Kontur nicht über den Rand läuft.
        let padding = 0.004
        minX = max(0, minX - padding)
        minY = max(0, minY - padding)
        maxX = min(1, maxX + padding)
        maxY = min(1, maxY + padding)

        let spanX = max(0.0001, maxX - minX)
        let spanY = max(0.0001, maxY - minY)

        var content = draft
        content.nodes = draft.nodes.map { node in
            var converted = node
            converted.point = CGPoint(x: (node.point.x - minX) / spanX, y: (node.point.y - minY) / spanY)
            converted.controlIn = CGPoint(x: node.controlIn.x / spanX, y: node.controlIn.y / spanY)
            converted.controlOut = CGPoint(x: node.controlOut.x / spanX, y: node.controlOut.y / spanY)
            return converted
        }

        let box = CGRect(
            x: minX * canvas.width,
            y: minY * canvas.height,
            width: spanX * canvas.width,
            height: spanY * canvas.height
        )
        let layer = ImageEditorLayer(
            name: "Pfad",
            center: CGPoint(x: box.midX, y: box.midY),
            size: box.size,
            content: .pen(content)
        )
        insert(layer, name: "Pfad zeichnen")
        statusMessage = "Pfad mit \(content.nodes.count) Stützpunkten angelegt"
    }

    func cancelPenDraft() {
        guard penDraft != nil else { return }
        penDraft = nil
        selectedPenNodeID = nil
        statusMessage = "Pfad verworfen"
    }

    var isDrawingPenPath: Bool { penDraft != nil }

    // MARK: - Stützpunkte einer bestehenden Pfadebene

    /// Die Box, auf die sich die normierten Werte eines Pfades beziehen.
    func penBox(for layer: ImageEditorLayer) -> CGRect {
        CGRect(
            x: layer.center.x - layer.size.width / 2,
            y: layer.center.y - layer.size.height / 2,
            width: layer.size.width,
            height: layer.size.height
        )
    }

    /// Dokumentpunkt → normierter Punkt (0 … 1) der Pfadbox.
    func normalizedPoint(forDocumentPoint docPoint: CGPoint, in layer: ImageEditorLayer) -> CGPoint {
        let local = layer.localPoint(fromDocument: docPoint)
        return CGPoint(
            x: (local.x + layer.size.width / 2) / max(1, layer.size.width),
            y: (local.y + layer.size.height / 2) / max(1, layer.size.height)
        )
    }

    /// Normierter Punkt → Dokumentpunkt.
    func documentPoint(forNormalizedPoint point: CGPoint, in layer: ImageEditorLayer) -> CGPoint {
        let local = CGPoint(
            x: point.x * layer.size.width - layer.size.width / 2,
            y: point.y * layer.size.height - layer.size.height / 2
        )
        return layer.documentPoint(fromLocal: local)
    }

    private func normalizedDraftPoint(_ docPoint: CGPoint) -> CGPoint {
        let canvas = document.canvasSize
        return CGPoint(
            x: min(1, max(0, docPoint.x / max(1, canvas.width))),
            y: min(1, max(0, docPoint.y / max(1, canvas.height)))
        )
    }

    /// Den nächstgelegenen Stützpunkt einer Pfadebene finden – für das
    /// Greifen mit der Maus.
    func penNode(near docPoint: CGPoint, in layer: ImageEditorLayer, tolerance: CGFloat) -> (id: UUID, handle: ImageEditorPenHandle)? {
        guard case .pen(let pen) = layer.content else { return nil }

        var best: (UUID, ImageEditorPenHandle, CGFloat)?
        for node in pen.nodes {
            let anchor = documentPoint(forNormalizedPoint: node.point, in: layer)
            let anchorDistance = hypot(anchor.x - docPoint.x, anchor.y - docPoint.y)
            if anchorDistance <= tolerance, best == nil || anchorDistance < best!.2 {
                best = (node.id, .point, anchorDistance)
            }

            // Die Ausgleichspunkte werden nur angeboten, wenn der Stützpunkt
            // eine Kurve hat – bei einer reinen Ecke gibt es sie nicht.
            if node.controlIn != .zero {
                let point = documentPoint(
                    forNormalizedPoint: CGPoint(x: node.point.x + node.controlIn.x, y: node.point.y + node.controlIn.y),
                    in: layer
                )
                let distance = hypot(point.x - docPoint.x, point.y - docPoint.y)
                if distance <= tolerance, best == nil || distance < best!.2 {
                    best = (node.id, .controlIn, distance)
                }
            }
            if node.controlOut != .zero {
                let point = documentPoint(
                    forNormalizedPoint: CGPoint(x: node.point.x + node.controlOut.x, y: node.point.y + node.controlOut.y),
                    in: layer
                )
                let distance = hypot(point.x - docPoint.x, point.y - docPoint.y)
                if distance <= tolerance, best == nil || distance < best!.2 {
                    best = (node.id, .controlOut, distance)
                }
            }
        }

        guard let best else { return nil }
        return (best.0, best.1)
    }

    /// Einen Stützpunkt (oder einen seiner Ausgleichspunkte) verschieben.
    ///
    /// `record: false` während des Ziehens, damit der ganze Zug EIN
    /// Rücknahmeschritt ist.
    func movePenNode(
        layerID: UUID,
        nodeID: UUID,
        handle: ImageEditorPenHandle,
        toDocumentPoint docPoint: CGPoint,
        record: Bool = false
    ) {
        guard var layer = document.layer(withID: layerID),
              case .pen(var pen) = layer.content,
              let index = pen.nodes.firstIndex(where: { $0.id == nodeID }) else { return }

        let normalized = normalizedPoint(forDocumentPoint: docPoint, in: layer)

        switch handle {
        case .point:
            pen.nodes[index].point = normalized

        case .controlIn, .controlOut:
            let offset = CGPoint(
                x: normalized.x - pen.nodes[index].point.x,
                y: normalized.y - pen.nodes[index].point.y
            )
            if handle == .controlIn {
                pen.nodes[index].controlIn = offset
                // ⚠️ Ausgleichspunkt mitnehmen: Ein Stützpunkt mit nur EINEM
                // Ausgleichspunkt ergibt eine Kurve mit Knick. Wer den einen
                // zieht, will in aller Regel eine glatte Kurve.
                if pen.nodes[index].controlOut != .zero {
                    pen.nodes[index].controlOut = CGPoint(x: -offset.x, y: -offset.y)
                }
            } else {
                pen.nodes[index].controlOut = offset
                if pen.nodes[index].controlIn != .zero {
                    pen.nodes[index].controlIn = CGPoint(x: -offset.x, y: -offset.y)
                }
            }
        }

        layer.content = .pen(pen)
        mutate(name: "Stützpunkt verschieben", record: record) { document in
            document.update(layer)
        }
    }

    /// Einen Stützpunkt mitten in ein Segment einfügen (Doppelklick auf die
    /// Linie) – sitzt genau auf der Kurve, damit sich die Form nicht ändert.
    func insertPenNode(layerID: UUID, atDocumentPoint docPoint: CGPoint) {
        guard var layer = document.layer(withID: layerID),
              case .pen(var pen) = layer.content,
              !pen.nodes.isEmpty else { return }

        let point = normalizedPoint(forDocumentPoint: docPoint, in: layer)

        // Das Segment mit der kleinsten Entfernung zum neuen Punkt wählen –
        // das ist das, worauf der Nutzer gezeigt hat.
        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude
        let count = pen.isClosed ? pen.nodes.count : pen.nodes.count - 1
        for index in 0..<count {
            let start = pen.nodes[index].point
            let end = pen.nodes[(index + 1) % pen.nodes.count].point
            let distance = Self.distanceToSegment(point: point, start: start, end: end)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }

        pen.nodes.insert(ImageEditorPenNode(point: point), at: bestIndex + 1)
        layer.content = .pen(pen)
        mutate(name: "Stützpunkt einfügen") { document in
            document.update(layer)
        }
    }

    func deleteSelectedPenNode(layerID: UUID) {
        guard var layer = document.layer(withID: layerID),
              case .pen(var pen) = layer.content,
              let nodeID = selectedPenNodeID,
              let index = pen.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        guard pen.nodes.count > 2 else {
            statusMessage = "Ein Pfad braucht mindestens zwei Stützpunkte."
            return
        }
        pen.nodes.remove(at: index)
        layer.content = .pen(pen)
        selectedPenNodeID = nil
        mutate(name: "Stützpunkt löschen") { document in
            document.update(layer)
        }
    }

    /// Den ausgewählten Stützpunkt in eine Ecke verwandeln (Ausgleichspunkte
    /// entfernen) bzw. umgekehrt glätten.
    func setSelectedPenNodeIsCorner(layerID: UUID, isCorner: Bool) {
        guard var layer = document.layer(withID: layerID),
              case .pen(var pen) = layer.content,
              let nodeID = selectedPenNodeID,
              let index = pen.nodes.firstIndex(where: { $0.id == nodeID }) else { return }

        if isCorner {
            pen.nodes[index].controlIn = .zero
            pen.nodes[index].controlOut = .zero
        } else {
            // Eine weiche Kurve aus den Nachbarn ableiten – eine
            // Voreinstellung, die man danach von Hand nachzieht.
            let previous = pen.nodes[(index - 1 + pen.nodes.count) % pen.nodes.count].point
            let next = pen.nodes[(index + 1) % pen.nodes.count].point
            let direction = CGPoint(x: (next.x - previous.x) * 0.25, y: (next.y - previous.y) * 0.25)
            pen.nodes[index].controlOut = direction
            pen.nodes[index].controlIn = CGPoint(x: -direction.x, y: -direction.y)
        }

        layer.content = .pen(pen)
        mutate(name: isCorner ? "Stützpunkt zur Ecke machen" : "Stützpunkt glätten") { document in
            document.update(layer)
        }
    }

    func setPenClosed(layerID: UUID, isClosed: Bool) {
        guard var layer = document.layer(withID: layerID),
              case .pen(var pen) = layer.content else { return }
        pen.isClosed = isClosed
        layer.content = .pen(pen)
        mutate(name: isClosed ? "Pfad schließen" : "Pfad öffnen") { document in
            document.update(layer)
        }
    }

    private static func distanceToSegment(point: CGPoint, start: CGPoint, end: CGPoint) -> Double {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        var t = ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        t = min(1, max(0, t))
        return hypot(point.x - (start.x + t * dx), point.y - (start.y + t * dy))
    }

    // MARK: - Bildbereich innerhalb einer Bildebene

    /// Wie das Bild innerhalb der Ebenenbox wirklich liegt.
    ///
    /// ⚠️ Nötig für Zauberstab und Pipette: Der Zeichenkern passt ein Bild
    /// seitenverhältnistreu ein (siehe `ImageEditorContentRenderer.drawImage`).
    /// Hat die Ebene ein anderes Verhältnis als das Bild, bleibt links/rechts
    /// oder oben/unten ein Rand – dann zeigt ein Klick auf die Ecke der
    /// Ebene auf keine Bildpixel mehr, und die Umrechnung in Bildanteile
    /// wäre ohne diese Funktion falsch.
    func imageRect(inLayer layer: ImageEditorLayer) -> CGRect? {
        guard case .image(let content) = layer.content else { return nil }
        let pixelSize = content.pixelSize
        guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let scale = min(layer.size.width / pixelSize.width, layer.size.height / pixelSize.height)
        let width = pixelSize.width * scale
        let height = pixelSize.height * scale
        return CGRect(
            x: layer.center.x - width / 2,
            y: layer.center.y - height / 2,
            width: width,
            height: height
        )
    }

    /// Ein Dokumentpunkt als Anteil (0 … 1) innerhalb der BILDFLÄCHE einer
    /// Bildebene. `nil`, wenn außerhalb.
    func normalizedImagePoint(_ docPoint: CGPoint, inLayer layer: ImageEditorLayer) -> CGPoint? {
        guard let rect = imageRect(inLayer: layer), rect.width > 0, rect.height > 0 else { return nil }
        let local = layer.localPoint(fromDocument: docPoint)
        let centerX = rect.midX - layer.center.x
        let centerY = rect.midY - layer.center.y
        let x = (local.x - centerX) / rect.width + 0.5
        let y = (local.y - centerY) / rect.height + 0.5
        guard x >= 0, x <= 1, y >= 0, y <= 1 else { return nil }
        return CGPoint(x: x, y: y)
    }
}
