//
//  ImageEditorContentRenderer.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Zeichnet den INHALT einer Ebene in einen
//  Core-Graphics-Kontext (Bild, Text, Form, Pfad).
//
//  ⚠️ KOORDINATENSYSTEM – die eine Regel, die hier gilt:
//  Alle Kontexte dieses Editors sind GESPIEGELT aufgebaut (Ursprung links
//  oben, y nach unten – wie in der Oberfläche, siehe
//  `ImageEditorRenderEngine.makeContext`). Core Graphics zeichnet von Haus
//  aus mit y nach oben. Ein Bild oder eine Textzeile erscheint in einem
//  gespiegelten Kontext deshalb auf dem Kopf, wenn man es einfach so
//  zeichnet. Genau dafür gibt es hier die zwei Helfer
//  `drawImage(_:in:context:)` und `drawText(_:in:context:)` – sie drehen
//  lokal um die Mitte zurück. Wer hier etwas ergänzt, muss das ebenfalls
//  tun; ein `context.draw(...)` ohne diese Umkehr ist immer ein Fehler.
//

import Foundation
import CoreGraphics
import CoreText
import AppKit

nonisolated enum ImageEditorContentRenderer {

    // MARK: - Einstieg

    /// Zeichnet den Inhalt einer Ebene in deren lokale Box.
    ///
    /// - `box`: Rechteck der Ebene im lokalen Raum (Ursprung (0,0), weil der
    ///   Kontext bereits auf die Box eingestellt ist).
    static func draw(
        content: ImageEditorLayerContent,
        in box: CGRect,
        image: CGImage?,
        cutoutMask: CGImage?,
        context: CGContext
    ) {
        switch content {
        case .image(let imageContent):
            drawImageContent(imageContent, in: box, image: image, cutoutMask: cutoutMask, context: context)

        case .text(let textContent):
            drawText(textContent, in: box, context: context)

        case .shape(let shapeContent):
            drawShape(shapeContent, in: box, context: context)

        case .pen(let penContent):
            drawPen(penContent, in: box, context: context)
        }
    }

    /// Wie groß ist der Inhalt „von Natur aus"? Wird beim Anlegen einer
    /// Textebene gebraucht (automatischer Rahmen) und beim Setzen des
    /// Stift-Werkzeugs.
    static func naturalSize(for content: ImageEditorLayerContent) -> CGSize? {
        switch content {
        case .image(let imageContent):
            return imageContent.pixelSize
        case .text(let textContent):
            return measureText(textContent)
        case .shape(let shapeContent):
            // Formen haben kein Eigenmaß – ein sinnvoller Startwert.
            return shapeContent.kind.isLinear
                ? CGSize(width: 420, height: 24)
                : CGSize(width: 420, height: 280)
        case .pen:
            return nil
        }
    }

    // MARK: - Bild

    private static func drawImageContent(
        _ content: ImageEditorImageContent,
        in box: CGRect,
        image: CGImage?,
        cutoutMask: CGImage?,
        context: CGContext
    ) {
        guard let image else { return }

        // ⚠️ Die Freistellungsmaske wird in einer eigenen Transparenz-Ebene
        // angewandt: `destinationIn` würde sonst die bereits gezeichneten
        // EBENEN DARUNTER auslöschen, nicht nur dieses Bild.
        if let cutoutMask {
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawImage(image, in: box, context: context)
            context.setBlendMode(.destinationIn)
            drawImage(cutoutMask, in: box, context: context)
            context.setBlendMode(.normal)
            context.endTransparencyLayer()
            context.restoreGState()
        } else {
            drawImage(image, in: box, context: context)
        }
    }

    /// Zeichnet ein Bild formatfüllend in `rect` – mit der nötigen
    /// Rückdrehung im gespiegelten Kontext.
    ///
    /// `preservingAspectRatio` ist der Normalfall: Ein Bild mit anderem
    /// Seitenverhältnis als seine Rahmenbox wird mittig eingepasst statt
    /// verzerrt. Beim Zeichnen des FERTIGEN Ebenenbildes (siehe
    /// `ImageEditorRenderEngine.render`) ist es dagegen ausdrücklich
    /// `false`: Dort stimmen die Maße bis auf Rundungsreste überein, und ein
    /// „Einpassen" würde sie um einen Bruchteil verkleinern – das kostet
    /// Schärfe und verschiebt die Ebene minimal.
    static func drawImage(
        _ image: CGImage,
        in rect: CGRect,
        context: CGContext,
        preservingAspectRatio: Bool = true
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let sourceSize = CGSize(width: image.width, height: image.height)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return }

        let target: CGRect
        if preservingAspectRatio {
            let scale = min(rect.width / sourceSize.width, rect.height / sourceSize.height)
            let drawWidth = sourceSize.width * scale
            let drawHeight = sourceSize.height * scale
            target = CGRect(
                x: rect.midX - drawWidth / 2,
                y: rect.midY - drawHeight / 2,
                width: drawWidth,
                height: drawHeight
            )
        } else {
            target = rect
        }

        context.saveGState()
        context.translateBy(x: target.midX, y: target.midY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: -target.width / 2,
            y: -target.height / 2,
            width: target.width,
            height: target.height
        ))
        context.restoreGState()
    }

    // MARK: - Text

    /// Core Text font creation is safe on the rendering worker; no NSFontManager singleton.
    static func resolveFont(_ content: ImageEditorTextContent) -> CTFont {
        let base = content.fontName.isEmpty
            ? CTFontCreateUIFontForLanguage(.system, content.fontSize, nil)
                ?? CTFontCreateWithName("Helvetica" as CFString, content.fontSize, nil)
            : CTFontCreateWithName(content.fontName as CFString, content.fontSize, nil)
        var traits: CTFontSymbolicTraits = []
        if content.isBold { traits.insert(.traitBold) }
        if content.isItalic { traits.insert(.traitItalic) }
        guard !traits.isEmpty else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, content.fontSize, nil, traits, traits) ?? base
    }

    /// Die Textattribute (Schrift, Farbe, Laufweite, Zeilenabstand,
    /// Bündigkeit) – von Messung und Zeichnen gemeinsam benutzt, damit
    /// Rahmen und Darstellung nie auseinanderlaufen.
    static func attributes(for content: ImageEditorTextContent) -> [NSAttributedString.Key: Any] {
        let font = resolveFont(content)
        let paragraph = NSMutableParagraphStyle()
        switch content.alignment {
        case .leading: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        case .justified: paragraph.alignment = .justified
        }
        // ⚠️ `lineHeightMultiple` bezieht sich auf die ZEILENHÖHE DER
        // SCHRIFT, nicht auf die Schriftgröße. Für eine Angabe wie „1,2"
        // (Vielfaches der Schriftgröße) muss deshalb auf die natürliche
        // Zeilenhöhe der Schrift umgerechnet werden.
        let naturalLineHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        if naturalLineHeight > 0 {
            paragraph.lineHeightMultiple = CGFloat(content.lineHeight) * content.fontSize / naturalLineHeight
        }
        return [
            .font: font,
            .foregroundColor: content.color.nsColor,
            .kern: content.tracking,
            .paragraphStyle: paragraph
        ]
    }

    private static func attributedString(for content: ImageEditorTextContent) -> NSAttributedString {
        NSAttributedString(string: content.renderedText, attributes: attributes(for: content))
    }

    /// Misst den Text. Bei einem automatischen Rahmen ohne Umbruch (die
    /// Breite darf wachsen), bei festem Rahmen mit der Rahmenbreite als
    /// Umbruchgrenze.
    static func measureText(_ content: ImageEditorTextContent, constrainedToWidth width: CGFloat? = nil) -> CGSize {
        let attributed = attributedString(for: content)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let constraint = CGSize(
            width: width ?? .greatestFiniteMagnitude,
            height: .greatestFiniteMagnitude
        )
        var fitRange = CFRange()
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            constraint,
            &fitRange
        )
        // Core Text meldet bei Blocksatz schon einmal eine Winzigkeit zu
        // wenig Breite – ein halber Punkt Luft verhindert, dass die letzte
        // Zeile umbricht.
        return CGSize(width: ceil(size.width) + 1, height: ceil(size.height))
    }

    private static func drawText(_ content: ImageEditorTextContent, in box: CGRect, context: CGContext) {
        guard !content.text.isEmpty else { return }

        context.saveGState()

        // Streckung um die MITTE der Box – so bleibt der Text an seinem
        // Platz, egal wie er verzerrt wird.
        if content.horizontalScale != 1 || content.verticalScale != 1 {
            context.translateBy(x: box.midX, y: box.midY)
            context.scaleBy(x: CGFloat(content.horizontalScale), y: CGFloat(content.verticalScale))
            context.translateBy(x: -box.midX, y: -box.midY)
        }

        let attributed = attributedString(for: content)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)

        // ⚠️ Der Rahmen wird bewusst etwas höher angesetzt als die Box: Bei
        // einer festen Box würde ein zu langer Text sonst abgeschnitten. Die
        // Darstellung darf über den Rahmen hinausragen – wie in Illustrator.
        let layoutHeight = max(box.height, measureText(content, constrainedToWidth: box.width).height) + 8
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: box.width, height: layoutHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)

        context.textMatrix = .identity
        context.translateBy(x: box.minX, y: box.maxY)
        context.scaleBy(x: 1, y: -1)
        CTFrameDraw(frame, context)

        context.restoreGState()
    }

    // MARK: - Form

    /// Baut den Pfad einer Form innerhalb von `box`.
    static func path(for shape: ImageEditorShapeContent, in box: CGRect) -> CGPath {
        switch shape.kind {
        case .rectangle:
            return CGPath(rect: box, transform: nil)

        case .roundedRectangle, .speechBubble:
            let tailHeight = shape.kind == .speechBubble ? box.height * shape.bubbleTailWidth : 0
            let body = CGRect(
                x: box.minX,
                y: box.minY,
                width: box.width,
                height: max(1, box.height - tailHeight)
            )
            let radius = min(shape.cornerRadius, min(body.width, body.height) / 2)
            let path = CGMutablePath()
            path.addRoundedRect(in: body, cornerWidth: radius, cornerHeight: radius)
            if shape.kind == .speechBubble, tailHeight > 0 {
                // Ein Schwanz unten links, wie ihn Sprechblasen üblicherweise
                // haben. Bewusst als Teil DESSELBEN Pfades: Nur so ist die
                // Blase eine einzige Fläche (kein Naht-Rand in der Füllung).
                let tailWidth = max(1, body.width * 0.16)
                path.move(to: CGPoint(x: body.minX + body.width * 0.18, y: body.maxY - 1))
                path.addLine(to: CGPoint(x: body.minX + body.width * 0.16, y: box.maxY))
                path.addLine(to: CGPoint(x: body.minX + body.width * 0.18 + tailWidth, y: body.maxY - 1))
                path.closeSubpath()
            }
            return path

        case .ellipse:
            return CGPath(ellipseIn: box, transform: nil)

        case .triangle:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: box.midX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            path.closeSubpath()
            return path

        case .polygon:
            return polygonPath(in: box, sides: max(3, shape.polygonSides), rotationDegrees: -90)

        case .star:
            return starPath(
                in: box,
                points: max(3, shape.starPoints),
                innerRatio: min(max(shape.starInnerRatio, 0.1), 0.9)
            )

        case .line:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: box.minX, y: box.midY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
            return path

        case .arrow:
            let thickness = max(2, box.height * 0.42)
            let headLength = min(box.width * 0.42, box.height * 1.1)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: box.minX, y: box.midY - thickness / 2))
            path.addLine(to: CGPoint(x: box.maxX - headLength, y: box.midY - thickness / 2))
            path.addLine(to: CGPoint(x: box.maxX - headLength, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
            path.addLine(to: CGPoint(x: box.maxX - headLength, y: box.maxY))
            path.addLine(to: CGPoint(x: box.maxX - headLength, y: box.midY + thickness / 2))
            path.addLine(to: CGPoint(x: box.minX, y: box.midY + thickness / 2))
            path.closeSubpath()
            return path
        }
    }

    private static func polygonPath(in box: CGRect, sides: Int, rotationDegrees: Double) -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: box.midX, y: box.midY)
        let radiusX = box.width / 2
        let radiusY = box.height / 2
        for index in 0..<sides {
            let angle = rotationDegrees * .pi / 180 + (2 * .pi * Double(index) / Double(sides))
            let point = CGPoint(
                x: center.x + radiusX * cos(angle),
                y: center.y + radiusY * sin(angle)
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private static func starPath(in box: CGRect, points: Int, innerRatio: Double) -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: box.midX, y: box.midY)
        let radiusX = box.width / 2
        let radiusY = box.height / 2
        let step = .pi / Double(points)
        for index in 0..<(points * 2) {
            let isOuter = index % 2 == 0
            let factor = isOuter ? 1.0 : innerRatio
            let angle = -Double.pi / 2 + Double(index) * step
            let point = CGPoint(
                x: center.x + radiusX * CGFloat(cos(angle) * factor),
                y: center.y + radiusY * CGFloat(sin(angle) * factor)
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private static func drawShape(_ shape: ImageEditorShapeContent, in box: CGRect, context: CGContext) {
        let path = path(for: shape, in: box)

        if shape.kind.isLinear {
            // Linie und Pfeil haben keine Füllung mit Bedeutung – hier ist
            // die Stärke die eigentliche „Füllung".
            context.saveGState()
            context.addPath(path)
            context.setStrokeColor(shape.fill.representativeColor.cgColor)
            context.setLineWidth(max(1, shape.strokeWidth > 0 ? shape.strokeWidth : box.height * 0.25))
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.strokePath()
            context.restoreGState()
            return
        }

        fill(path: path, in: box, with: shape.fill, context: context)

        if shape.hasStroke {
            context.saveGState()
            context.addPath(path)
            context.setStrokeColor(shape.strokeColor.cgColor)
            context.setLineWidth(shape.strokeWidth)
            context.setLineJoin(.round)
            context.strokePath()
            context.restoreGState()
        }
    }

    // MARK: - Pfad (Stift)

    /// Baut den Pfad aus den normierten Stützpunkten.
    static func path(for pen: ImageEditorPenContent, in box: CGRect) -> CGPath? {
        guard pen.nodes.count >= 2 else { return nil }

        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: box.minX + point.x * box.width, y: box.minY + point.y * box.height)
        }
        func offset(_ node: ImageEditorPenNode, _ control: CGPoint) -> CGPoint {
            local(CGPoint(x: node.point.x + control.x, y: node.point.y + control.y))
        }

        let path = CGMutablePath()
        let first = pen.nodes[0]
        path.move(to: local(first.point))

        for index in 0..<(pen.nodes.count - 1) {
            let current = pen.nodes[index]
            let next = pen.nodes[index + 1]
            path.addCurve(
                to: local(next.point),
                control1: offset(current, current.controlOut),
                control2: offset(next, next.controlIn)
            )
        }

        if pen.isClosed, let last = pen.nodes.last, let firstNode = pen.nodes.first {
            path.addCurve(
                to: local(firstNode.point),
                control1: offset(last, last.controlOut),
                control2: offset(firstNode, firstNode.controlIn)
            )
            path.closeSubpath()
        }

        return path
    }

    private static func drawPen(_ pen: ImageEditorPenContent, in box: CGRect, context: CGContext) {
        guard let path = path(for: pen, in: box) else { return }

        if pen.isClosed, !pen.fill.isNone {
            fill(path: path, in: box, with: pen.fill, context: context)
        }

        if pen.hasStroke {
            context.saveGState()
            context.addPath(path)
            context.setStrokeColor(pen.strokeColor.cgColor)
            context.setLineWidth(pen.strokeWidth)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.strokePath()
            context.restoreGState()
        }
    }

    // MARK: - Füllung

    /// Füllt einen Pfad – einfarbig oder mit einem Verlauf über die Box.
    static func fill(path: CGPath, in box: CGRect, with fill: ImageEditorFill, context: CGContext) {
        switch fill {
        case .none:
            return

        case .solid(let color):
            context.saveGState()
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
            context.restoreGState()

        case .gradient(let gradient):
            guard let cgGradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [gradient.startColor.cgColor, gradient.endColor.cgColor] as CFArray,
                locations: [0, 1]
            ) else { return }

            // Die Verlaufsachse liegt über die Mitte der Box; ihre Länge
            // entspricht der Projektion der Box auf die Richtung. Damit ist
            // der Verlauf unabhängig von der Form immer vollständig sichtbar.
            let radians = gradient.angle * .pi / 180
            let direction = CGPoint(x: cos(radians), y: sin(radians))
            let halfLength = (abs(direction.x) * box.width + abs(direction.y) * box.height) / 2
            let center = CGPoint(x: box.midX, y: box.midY)
            let start = CGPoint(
                x: center.x - direction.x * halfLength,
                y: center.y - direction.y * halfLength
            )
            let end = CGPoint(
                x: center.x + direction.x * halfLength,
                y: center.y + direction.y * halfLength
            )

            context.saveGState()
            context.addPath(path)
            context.clip()
            context.drawLinearGradient(cgGradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
    }
}
