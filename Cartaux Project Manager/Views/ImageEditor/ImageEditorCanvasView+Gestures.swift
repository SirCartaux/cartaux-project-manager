//
//  ImageEditorCanvasView+Gestures.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Mausbedienung der Zeichenfläche.
//
//  ⚠️ WARUM ALLES IN EINEM GESTENERKENNER STECKT:
//  SwiftUI auf macOS bietet keinen bequemen Weg, „Klick", „Ziehen" und
//  „Doppelklick" getrennt zu behandeln, ohne dass sie sich gegenseitig
//  ausschließen. Deshalb gibt es EINEN Erkenner mit Mindestabstand 0; er
//  entscheidet beim Loslassen anhand der zurückgelegten Strecke, ob es ein
//  Klick war. Dasselbe Vorgehen benutzt das Foto-Wurf-Feature der App.
//
//  ⚠️ ALLES WIRD AUS DEM AUSGANGSPUNKT GERECHNET.
//  Beim Ziehen, Skalieren und Drehen wird bei jeder Bewegung der neue Wert
//  aus dem GESPEICHERTEN Ausgangszustand berechnet – nicht schrittweise
//  aufaddiert. Ein Aufaddieren nimmt bei jeder Mausbewegung Rundungsfehler
//  mit, und die Ebene „wandert" dann langsam vom Zeiger weg.
//
//  ⚠️ RÜCKNAHME UND ZIEHEN:
//  Während des Zuges wird mit `record: false` verändert; aufgezeichnet wird
//  erst beim Loslassen (`endMutation`). So ist ein Zug EIN
//  Rücknahmeschritt und nicht zweihundert.
//

import SwiftUI
import AppKit

extension ImageEditorCanvasView {

    // MARK: - Der Erkenner

    var canvasGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in handleDragChanged(value) }
            .onEnded { value in handleDragEnded(value) }
    }

    /// Ab welcher Strecke gilt eine Bewegung nicht mehr als Klick?
    private var clickTolerance: CGFloat { 4 }

    // MARK: - Beginnen

    func handleDragChanged(_ value: DragGesture.Value) {
        let startDoc = metrics.documentPoint(value.startLocation)
        let currentDoc = metrics.documentPoint(value.location)

        if !isDragging {
            isDragging = true
            beginDrag(
                viewLocation: value.startLocation,
                documentPoint: startDoc
            )
        }

        continueDrag(
            currentDocumentPoint: currentDoc,
            viewLocation: value.location
        )
    }

    func handleDragEnded(_ value: DragGesture.Value) {
        let startDoc = metrics.documentPoint(value.startLocation)
        let currentDoc = metrics.documentPoint(value.location)
        let distance = hypot(
            value.location.x - value.startLocation.x,
            value.location.y - value.startLocation.y
        )

        // Wurde der Erkenner ohne jede Bewegung beendet (möglich, wenn der
        // Zug schon mit `isDragging == false` abbricht), fehlt der Aufbau –
        // dann einmal nachholen.
        if !isDragging {
            isDragging = true
            beginDrag(viewLocation: value.startLocation, documentPoint: startDoc)
        }

        endDrag(
            documentPoint: currentDoc,
            startDocumentPoint: startDoc,
            viewLocation: value.location,
            wasClick: distance <= clickTolerance
        )
        resetDragState()
    }

    private func resetDragState() {
        isDragging = false
        shapeDraftStart = nil
        shapeDraftCurrent = nil
        cropDraftStart = nil
        cropDraftCurrent = nil
        brushPreviousPoint = nil
        draggedLayerStartCenters = [:]
        selectionDragStart = nil
        extendingSelection = false
        transformStartLayer = nil
        rotationStartAngle = nil
        penDragNodeID = nil
    }

    // MARK: - Beginnen je Werkzeug

    private func beginDrag(viewLocation: CGPoint, documentPoint: CGPoint) {
        session.flushPendingTextEdit()
        switch session.tool {
        case .select:
            beginSelectDrag(documentPoint: documentPoint)

        case .crop:
            cropDraftStart = viewLocation
            cropDraftCurrent = viewLocation

        case .shape:
            shapeDraftStart = viewLocation
            shapeDraftCurrent = viewLocation

        case .pen:
            beginPenDrag(documentPoint: documentPoint)

        case .eraser, .restore:
            let normalized = normalizedImagePoint(atDocumentPoint: documentPoint)
            if let normalized {
                session.beginMaskStroke(atNormalizedPoint: normalized)
                brushPreviousPoint = normalized
            }

        case .magicWand, .eyedropper, .text:
            break
        }
    }

    /// Auswählen: erst die Anfasserpunkte der aktuellen Auswahl prüfen (sie
    /// liegen über allem), dann die oberste Ebene unter dem Zeiger.
    private func beginSelectDrag(documentPoint: CGPoint) {
        selectionDragStart = documentPoint
        extendingSelection = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
        if let layer = session.selectedLayer, !layer.isLocked, session.selectedLayerIDs.count == 1 {
            let viewPoint = metrics.viewPoint(documentPoint)
            let tolerance: CGFloat = 9

            let stem = rotationStem(for: layer)
            if hypot(viewPoint.x - stem.tip.x, viewPoint.y - stem.tip.y) <= tolerance {
                transformStartLayer = layer
                transformHandle = .rotation
                extendingSelection = false
                rotationStartAngle = Double(atan2(documentPoint.y - layer.center.y, documentPoint.x - layer.center.x))
                return
            }

            for handle in ImageEditorHandle.resizeHandles {
                let position = handlePosition(handle, for: layer)
                if hypot(viewPoint.x - position.x, viewPoint.y - position.y) <= tolerance {
                    transformStartLayer = layer
                    transformHandle = handle
                    extendingSelection = false
                    return
                }
            }
        }

        guard let hit = session.document.topmostLayer(at: documentPoint) else { return }
        if extendingSelection {
            session.selectLayer(id: hit.id, extending: true)
            if !session.selectedLayerIDs.contains(hit.id) { return }
        } else if !session.selectedLayerIDs.contains(hit.id) {
            session.selectLayer(id: hit.id)
        }
        for layer in session.selectedLayers where !layer.isLocked {
            draggedLayerStartCenters[layer.id] = layer.center
        }
    }

    private func beginPenDrag(documentPoint: CGPoint) {
        penDragNodeID = nil

        // Liegt der Klick auf einem Stützpunkt der gewählten Pfadebene, wird
        // dieser gezogen – sonst entsteht später ein neuer.
        if let layer = session.selectedLayer,
           case .pen = layer.content,
           !layer.isLocked,
           let hit = session.penNode(
                near: documentPoint,
                in: layer,
                tolerance: 11 / max(0.05, session.zoom)
           ) {
            penDragNodeID = hit.id
            penDragHandle = hit.handle
            session.selectedPenNodeID = hit.id
            session.selectedPenHandle = hit.handle
        }
    }

    // MARK: - Fortsetzen

    private func continueDrag(currentDocumentPoint: CGPoint, viewLocation: CGPoint) {
        switch session.tool {
        case .select:
            continueSelectDrag(documentPoint: currentDocumentPoint)

        case .crop:
            cropDraftCurrent = viewLocation

        case .shape:
            shapeDraftCurrent = viewLocation

        case .pen:
            if let nodeID = penDragNodeID,
               let layer = session.selectedLayer,
               case .pen = layer.content {
                session.movePenNode(
                    layerID: layer.id,
                    nodeID: nodeID,
                    handle: penDragHandle,
                    toDocumentPoint: currentDocumentPoint,
                    record: false
                )
            }

        case .eraser, .restore:
            guard session.isMaskStrokeActive else { return }
            let normalized = normalizedImagePoint(atDocumentPoint: currentDocumentPoint)
            if let normalized, let previous = brushPreviousPoint {
                session.continueMaskStroke(toNormalizedPoint: normalized, fromNormalizedPoint: previous)
            }
            brushPreviousPoint = normalized

        case .magicWand, .eyedropper, .text:
            break
        }
    }

    private func continueSelectDrag(documentPoint: CGPoint) {
        // Drehen
        if let layer = transformStartLayer, transformHandle == .rotation {
            let radians = atan2(
                documentPoint.y - layer.center.y,
                documentPoint.x - layer.center.x
            )
            // Der Winkel beim Greifen ist der Bezugspunkt; ein Klick
            // neben der Griffmitte darf die Ebene nicht verdrehen.
            var degrees = layer.rotation + (Double(radians) - (rotationStartAngle ?? Double(radians))) * 180 / .pi
            if NSEvent.modifierFlags.contains(.shift) { degrees = (degrees / 15).rounded() * 15 }
            var updated = layer
            updated.rotation = Self.normalizedRotation(degrees)
            session.mutate(name: "Ebene drehen", record: false) { document in
                document.update(updated)
            }
            return
        }

        // Skalieren
        if let layer = transformStartLayer {
            resizeLayer(layer, toDocumentPoint: documentPoint)
            return
        }

        // Verschieben
        guard let start = selectionDragStart else { return }
        session.moveLayers(from: draggedLayerStartCenters, dragStart: start, dragCurrent: documentPoint)
    }

    /// Skalieren über einen Anfasser. Der gegenüberliegende Punkt bleibt
    /// stehen; mit gedrückter Umschalttaste bleibt das Seitenverhältnis.
    private func resizeLayer(_ layer: ImageEditorLayer, toDocumentPoint documentPoint: CGPoint) {
        let handle = transformHandle
        guard handle != .rotation else { return }

        let opposite = handle.opposite ?? .bottomRight
        let fixedLocal = CGPoint(
            x: (opposite.unitPoint.x - 0.5) * layer.size.width,
            y: (opposite.unitPoint.y - 0.5) * layer.size.height
        )

        // In das lokale System der AUSGANGSEBENE umrechnen – so bleibt auch
        // eine gedrehte Ebene richtig skalierbar.
        let localPoint = layer.localPoint(fromDocument: documentPoint)

        var newWidth = layer.size.width
        var newHeight = layer.size.height
        if handle.changesWidth { newWidth = abs(localPoint.x - fixedLocal.x) }
        if handle.changesHeight { newHeight = abs(localPoint.y - fixedLocal.y) }

        if NSEvent.modifierFlags.contains(.shift),
           layer.size.width > 0, layer.size.height > 0 {
            let aspect = layer.size.width / layer.size.height
            if handle.changesWidth { newHeight = newWidth / aspect }
            if handle.changesHeight, !handle.changesWidth { newWidth = newHeight * aspect }
        }

        newWidth = max(8, newWidth)
        newHeight = max(8, newHeight)

        // Die neue Mitte liegt auf halbem Weg zwischen dem festen Punkt und
        // der neuen Gegenkante.
        let signX: CGFloat = handle.unitPoint.x < 0.5 ? 1 : (handle.unitPoint.x > 0.5 ? -1 : 0)
        let signY: CGFloat = handle.unitPoint.y < 0.5 ? 1 : (handle.unitPoint.y > 0.5 ? -1 : 0)
        let localCenter = CGPoint(
            x: fixedLocal.x + signX * newWidth / 2,
            y: fixedLocal.y + signY * newHeight / 2
        )

        var updated = layer
        updated.size = CGSize(width: newWidth, height: newHeight)
        updated.center = layer.documentPoint(fromLocal: localCenter)
        session.mutate(name: "Ebene skalieren", record: false) { document in
            document.update(updated)
        }
    }

    private static func normalizedRotation(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value < -180 { value += 360 }
        return (value * 10).rounded() / 10
    }

    // MARK: - Beenden

    private func endDrag(
        documentPoint: CGPoint,
        startDocumentPoint: CGPoint,
        viewLocation: CGPoint,
        wasClick: Bool
    ) {
        switch session.tool {
        case .select:
            endSelectDrag(documentPoint: documentPoint, wasClick: wasClick)

        case .crop:
            if let rect = cropRectBeingDrawn, rect.width >= 8, rect.height >= 8 {
                session.pendingCropRect = CGRect(
                    x: rect.origin.x.rounded(),
                    y: rect.origin.y.rounded(),
                    width: rect.width.rounded(),
                    height: rect.height.rounded()
                )
            }

        case .shape:
            if let start = shapeDraftStart, let current = shapeDraftCurrent {
                let a = metrics.documentPoint(start)
                let b = metrics.documentPoint(current)
                session.addShapeLayer(rect: CGRect(
                    x: min(a.x, b.x),
                    y: min(a.y, b.y),
                    width: abs(b.x - a.x),
                    height: abs(b.y - a.y)
                ))
            }

        case .pen:
            endPenDrag(documentPoint: documentPoint)

        case .eraser, .restore:
            if session.isMaskStrokeActive {
                session.endMaskStroke()
            }

        case .magicWand:
            if wasClick, let normalized = normalizedImagePoint(atDocumentPoint: documentPoint) {
                session.applyMagicWand(atNormalizedPoint: normalized)
            }

        case .eyedropper:
            if let normalized = normalizedImagePoint(atDocumentPoint: documentPoint) {
                session.pickColor(atNormalizedPoint: normalized)
            }

        case .text:
            if wasClick {
                if isDoubleClick(at: viewLocation) {
                    beginTextEditing(atDocumentPoint: documentPoint)
                } else {
                    session.addTextLayer(at: startDocumentPoint)
                }
            }
        }
    }

    private func endSelectDrag(documentPoint: CGPoint, wasClick: Bool) {
        if let layer = transformStartLayer {
            if let updated = session.document.layer(withID: layer.id) {
                let changed = updated.size != layer.size
                    || abs(updated.center.x - layer.center.x) > 0.01
                    || abs(updated.center.y - layer.center.y) > 0.01
                    || abs(updated.rotation - layer.rotation) > 0.01
                if changed {
                    session.endMutation(name: transformHandle == .rotation ? "Ebene drehen" : "Ebene skalieren")
                }
            }
        } else if !draggedLayerStartCenters.isEmpty {
            session.endMutation(name: "Ebene verschieben")
        }

        guard wasClick, !extendingSelection, transformStartLayer == nil else { return }

        if isDoubleClick(at: metrics.viewPoint(documentPoint)) {
            beginTextEditing(atDocumentPoint: documentPoint)
            return
        }

        if session.document.topmostLayer(at: documentPoint) == nil {
            session.clearSelection()
        }
    }

    private func endPenDrag(documentPoint: CGPoint) {
        if let nodeID = penDragNodeID {
            if let layer = session.selectedLayer, case .pen = layer.content {
                session.movePenNode(
                    layerID: layer.id,
                    nodeID: nodeID,
                    handle: penDragHandle,
                    toDocumentPoint: documentPoint,
                    record: false
                )
                session.endMutation(name: "Stützpunkt verschieben")
            }
            return
        }

        // Doppelklick auf ein Segment fügt einen Stützpunkt ein.
        if isDoubleClick(at: metrics.viewPoint(documentPoint)),
           !session.isDrawingPenPath,
           let layer = session.selectedLayer,
           case .pen = layer.content {
            session.insertPenNode(layerID: layer.id, atDocumentPoint: documentPoint)
            return
        }

        if session.isDrawingPenPath {
            session.addPenNode(atDocumentPoint: documentPoint)
        } else {
            session.beginPenDraft(atDocumentPoint: documentPoint)
        }
    }

    // MARK: - Textbearbeitung

    /// Doppelklick auf eine Textebene öffnet die Eingabe direkt auf der
    /// Fläche – ohne Umweg über die Eigenschaftenleiste. Genau das erwartet
    /// man von einem Textwerkzeug.
    private func beginTextEditing(atDocumentPoint documentPoint: CGPoint) {
        guard let layer = session.document.topmostLayer(at: documentPoint),
              case .text = layer.content, !layer.isLocked else { return }
        session.selectLayer(id: layer.id)
        session.tool = .text
        session.textEditingLayerID = layer.id
    }

    // MARK: - Hilfsgrößen

    /// Der Punkt innerhalb der BILDFLÄCHE der ausgewählten Bildebene
    /// (Anteile 0 … 1) – oder `nil`, wenn dort kein Bild liegt.
    func normalizedImagePoint(atDocumentPoint documentPoint: CGPoint) -> CGPoint? {
        guard let layer = session.selectedLayer else { return nil }
        return session.normalizedImagePoint(documentPoint, inLayer: layer)
    }

    func isDoubleClick(at viewPoint: CGPoint) -> Bool {
        let now = Date()
        let isClose = hypot(viewPoint.x - lastClickPoint.x, viewPoint.y - lastClickPoint.y) < 6
        let isQuick = now.timeIntervalSince(lastClickDate) < 0.4
        let result = isClose && isQuick
        lastClickDate = now
        lastClickPoint = viewPoint
        return result
    }
}
