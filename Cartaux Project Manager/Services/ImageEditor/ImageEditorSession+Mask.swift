//
//  ImageEditorSession+Mask.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Alles, was mit der Freistellungsmaske zu tun hat –
//  automatisches Freistellen, Zauberstab, Pinsel und die Pipette.
//
//  ⚠️ ALLE PUNKTE SIND NORMIERT (0 … 1):
//  Die Ansicht kennt nur Anteile der Ebenenbox, nicht die Bildpixel – denn
//  dort ist die Ebene vielleicht gerade auf 30 % verkleinert dargestellt.
//  Die Umrechnung in Maskenpixel passiert genau hier, an einer Stelle.
//

import Foundation
import CoreGraphics
import SwiftUI

extension ImageEditorSession {

    // MARK: - Auflösung der Maske

    /// In welcher Auflösung wird die Maske DIESER Ebene geführt?
    func maskSize(for content: ImageEditorImageContent) -> CGSize {
        ImageEditorMaskUtilities.maskSize(for: content.pixelSize)
    }

    /// Die aktuellen Deckkraftwerte einer Bildebene – oder ein vollständig
    /// deckendes Feld, wenn es noch keine Maske gibt.
    func currentMaskValues(for content: ImageEditorImageContent) -> [UInt8] {
        let size = maskSize(for: content)
        guard let data = content.cutoutMask,
              let image = imageStore.mask(for: data),
              let resized = ImageEditorMaskUtilities.resized(image, to: size),
              let values = ImageEditorMaskUtilities.alphaValues(of: resized) else {
            return ImageEditorMaskUtilities.fullyOpaque(size: size)
        }
        return values.values
    }

    /// Verpackt Deckkraftwerte als PNG und schreibt sie in die Ebene.
    ///
    /// ⚠️ `record: false` beim Zwischenschritt: Beim Malen entsteht so eine
    /// ganze Serie von Zwischenständen. Aufgezeichnet wird nur der letzte
    /// (siehe `endMaskStroke`) – sonst bräuchte es einen Rücknahmeschritt je
    /// Pinselbewegung.
    func applyMaskValues(_ values: [UInt8], to layerID: UUID, name: String, record: Bool) {
        guard var layer = document.layer(withID: layerID), !layer.isLocked,
              case .image(var content) = layer.content,
              let image = ImageEditorMaskUtilities.makeImage(alpha: values, size: maskSize(for: content)),
              let data = ImageEditorRenderEngine.encodeMask(image) else { return }

        content.cutoutMask = data
        layer.content = .image(content)
        mutate(name: name, record: record) { document in
            document.update(layer)
        }
    }

    /// Die Freistellung einer Ebene vollständig aufheben – das Bild ist
    /// danach wieder so, wie es hereinkam.
    func clearCutout(layerID: UUID) {
        guard var layer = document.layer(withID: layerID), !layer.isLocked,
              case .image(var content) = layer.content else { return }
        guard content.cutoutMask != nil else {
            statusMessage = "Diese Ebene ist nicht freigestellt."
            return
        }
        content.cutoutMask = nil
        layer.content = .image(content)
        discardLiveMask()
        mutate(name: "Freistellung aufheben") { document in
            document.update(layer)
        }
        statusMessage = "Freistellung aufgehoben"
    }

    // MARK: - Automatisch freistellen

    /// Die bequeme Variante: Das Systemmodell erkennt das Motiv.
    func removeBackgroundAutomatically(layerID: UUID? = nil) async {
        guard !isBusy else { return }
        let targetID = layerID ?? selectedLayer?.id
        guard let targetID,
              let layer = document.layer(withID: targetID),
              case .image(let content) = layer.content else {
            statusMessage = "Für das automatische Freistellen muss eine Bildebene ausgewählt sein."
            return
        }
        guard !layer.isLocked else {
            statusMessage = "Die Ebene „\(layer.name)“ ist gesperrt."
            return
        }
        guard let image = imageStore.image(for: content.source, projectFolder: projectFolder) else {
            errorMessage = "Das Bild konnte nicht geladen werden."
            return
        }

        isBusy = true
        busyMessage = "Motiv wird erkannt …"
        let values = await ImageEditorBackgroundRemover.automaticAlphaMask(for: image)
        isBusy = false
        busyMessage = nil

        guard let values else {
            errorMessage = "Es wurde kein Motiv erkannt. Versuche es mit dem Zauberstab – der arbeitet mit einer festen Hintergrundfarbe zuverlässiger."
            return
        }

        guard document.layer(withID: targetID) == layer else {
            statusMessage = "Die Ebene wurde inzwischen geändert. Bitte Freistellen erneut starten."
            return
        }
        discardLiveMask()
        applyMaskValues(values, to: targetID, name: "Hintergrund entfernen", record: true)
        statusMessage = "Hintergrund entfernt"
    }

    // MARK: - Zauberstab

    /// Entfernt per Klick alles farblich Ähnliche. `point` ist normiert
    /// (0 … 1) und bezieht sich auf die Box der ausgewählten Bildebene.
    func applyMagicWand(atNormalizedPoint point: CGPoint, layerID: UUID? = nil) {
        let targetID = layerID ?? selectedLayer?.id
        guard let targetID,
              let layer = document.layer(withID: targetID),
              case .image(let content) = layer.content else {
            statusMessage = "Für den Zauberstab muss eine Bildebene ausgewählt sein."
            return
        }
        guard !layer.isLocked else {
            statusMessage = "Die Ebene „\(layer.name)“ ist gesperrt."
            return
        }
        guard let image = imageStore.image(for: content.source, projectFolder: projectFolder) else {
            errorMessage = "Das Bild konnte nicht geladen werden."
            return
        }

        isBusy = true
        busyMessage = "Bereich wird erfasst …"
        let wand = ImageEditorBackgroundRemover.magicWandAlphaMask(
            for: image,
            seedNormalized: point,
            tolerance: wandTolerance,
            contiguous: wandContiguous
        )
        isBusy = false
        busyMessage = nil

        guard let wand else {
            errorMessage = "Der Bereich konnte nicht erfasst werden."
            return
        }

        // Mit einer bereits vorhandenen Freistellung VERKNÜPFEN (nicht
        // ersetzen): So kann man mit mehreren Klicks nacheinander mehrere
        // Farbflächen entfernen – erst der Himmel, dann der Boden.
        let size = maskSize(for: content)
        var current = currentMaskValues(for: content)
        guard current.count == wand.count else { return }
        for index in 0..<current.count {
            current[index] = UInt8(Double(current[index]) * Double(wand[index]) / 255)
        }

        discardLiveMask()
        applyMaskValues(current, to: targetID, name: "Freistellen (Zauberstab)", record: true)
        statusMessage = "Bereich entfernt – Toleranz \(Int(wandTolerance * 100)) %"
    }

    // MARK: - Pinsel

    /// Einen Pinselstrich beginnen. Der Strich wird im Speicher geführt und
    /// erst beim Loslassen Teil des Dokuments (siehe `endMaskStroke`).
    func beginMaskStroke(atNormalizedPoint point: CGPoint) {
        guard let layer = selectedLayer,
              case .image(let content) = layer.content,
              !layer.isLocked else { return }

        let size = maskSize(for: content)

        // ⚠️ Ohne Maske gibt es nichts zu überlagern. Deshalb wird hier –
        // ohne Rücknahmeschritt – eine vollständig deckende Maske als
        // Grundlage gesetzt. Erst dadurch kann die Vorschau den Strich
        // überhaupt zeigen.
        if content.cutoutMask == nil {
            if let image = ImageEditorMaskUtilities.makeImage(alpha: ImageEditorMaskUtilities.fullyOpaque(size: size), size: size),
               let data = ImageEditorRenderEngine.encodeMask(image),
               var updatedLayer = document.layer(withID: layer.id),
               case .image(var updatedContent) = updatedLayer.content {
                updatedContent.cutoutMask = data
                updatedLayer.content = .image(updatedContent)
                mutate(name: "Freistellen (Pinsel)", record: false) { document in
                    document.update(updatedLayer)
                }
            }
        }

        guard let fresh = document.layer(withID: layer.id),
              case .image(let freshContent) = fresh.content,
              let maskData = freshContent.cutoutMask else { return }

        liveMaskLayerID = layer.id
        liveMaskSize = size
        liveMaskBuffer = currentMaskValues(for: freshContent)
        setLiveMaskFingerprint(ImageEditorRenderResolver.fingerprint(of: maskData))
        stampMaskStroke(atNormalizedPoint: point, previousNormalizedPoint: nil)
    }

    func continueMaskStroke(toNormalizedPoint point: CGPoint, fromNormalizedPoint previous: CGPoint) {
        guard liveMaskBuffer != nil else { return }
        stampMaskStroke(atNormalizedPoint: point, previousNormalizedPoint: previous)
    }

    private func stampMaskStroke(atNormalizedPoint point: CGPoint, previousNormalizedPoint previous: CGPoint?) {
        guard var buffer = liveMaskBuffer,
              let maskLayerID = liveMaskLayerID,
              let layer = document.layer(withID: maskLayerID),
              case .image = layer.content else { return }

        // Der Pinselradius wird in Dokumentpunkten eingestellt und hier auf
        // Maskenpixel umgerechnet.
        let scale = liveMaskSize.width / max(1, layer.size.width)
        let radius = max(1, brushRadius * scale)
        let center = CGPoint(x: point.x * liveMaskSize.width, y: point.y * liveMaskSize.height)
        let erase = tool != .restore

        if let previous {
            let start = CGPoint(x: previous.x * liveMaskSize.width, y: previous.y * liveMaskSize.height)
            ImageEditorMaskUtilities.stampLine(
                into: &buffer,
                size: liveMaskSize,
                from: start,
                to: center,
                radius: radius,
                erase: erase,
                hardness: brushHardness
            )
        } else {
            ImageEditorMaskUtilities.stamp(
                into: &buffer,
                size: liveMaskSize,
                center: center,
                radius: radius,
                erase: erase,
                hardness: brushHardness
            )
        }

        liveMaskBuffer = buffer
        scheduleRender()
    }

    /// Den Strich abschließen – aus dem Speicherzustand wird EIN
    /// Rücknahmeschritt.
    func endMaskStroke() {
        guard let buffer = liveMaskBuffer, let layerID = liveMaskLayerID else { return }
        liveMaskBuffer = nil
        liveMaskLayerID = nil
        setLiveMaskFingerprint(nil)

        guard let layer = document.layer(withID: layerID),
              case .image(let content) = layer.content,
              content.cutoutMask != nil else { return }

        applyMaskValues(buffer, to: layerID, name: tool == .restore ? "Freistellen wiederherstellen" : "Freistellen (Pinsel)", record: false)
        endMutation(name: tool == .restore ? "Freistellen wiederherstellen" : "Freistellen (Pinsel)")
    }

    func discardLiveMask() {
        liveMaskBuffer = nil
        liveMaskLayerID = nil
        setLiveMaskFingerprint(nil)
    }

    /// Läuft gerade ein Pinselstrich?
    var isMaskStrokeActive: Bool { liveMaskBuffer != nil }

    // MARK: - Pipette

    /// Die Farbe an einem Punkt der ausgewählten Bildebene aufnehmen.
    func pickColor(atNormalizedPoint point: CGPoint) {
        guard let layer = selectedImageLayer,
              case .image(let content) = layer.content else {
            statusMessage = "Die Pipette arbeitet auf einer Bildebene."
            return
        }
        guard let image = imageStore.image(for: content.source, projectFolder: projectFolder),
              let color = ImageEditorBackgroundRemover.color(at: point, in: image) else {
            return
        }

        activeColor = color
        fillColor = color
        if let selected = selectedLayer {
            switch selected.content {
            case .text, .pen:
                // Text- und Pfadfarbe direkt mitnehmen – das ist zu 99 % die
                // Absicht, wenn man die Pipette auf so einer Ebene benutzt.
                setColor(color, on: selected.id)
            default:
                break
            }
        }
        statusMessage = "Farbe aufgenommen"
    }

    // MARK: - Farbe einer Ebene setzen

    func setColor(_ color: ImageEditorColor, on layerID: UUID) {
        guard var layer = document.layer(withID: layerID) else { return }
        switch layer.content {
        case .text(var content):
            content.color = color
            layer.content = .text(content)
        case .shape(var content):
            content.fill = colorFillPreservingGradient(content.fill, color: color)
            layer.content = .shape(content)
        case .pen(var content):
            content.fill = colorFillPreservingGradient(content.fill, color: color)
            layer.content = .pen(content)
        case .image:
            return
        }
        mutate(name: "Farbe ändern", record: false) { document in
            document.update(layer)
        }
        endMutation(name: "Farbe ändern")
    }

    /// Beim Setzen einer Farbe soll ein eingestellter VERLAUF nicht
    /// verloren gehen – nur seine Grundfarbe ändert sich.
    private func colorFillPreservingGradient(_ fill: ImageEditorFill, color: ImageEditorColor) -> ImageEditorFill {
        switch fill {
        case .gradient(let gradient):
            var updated = gradient
            updated.startColor = color
            return .gradient(updated)
        case .none, .solid:
            return .solid(color)
        }
    }
}
