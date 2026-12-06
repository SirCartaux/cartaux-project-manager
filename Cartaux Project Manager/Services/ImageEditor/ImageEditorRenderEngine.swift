//
//  ImageEditorRenderEngine.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Setzt aus dem Dokument EIN Bild zusammen.
//
//  ⚠️ WARUM ES NUR EINEN ZEICHENKERN GIBT:
//  Derselbe Code zeichnet die Vorschau auf dem Bildschirm UND die Datei,
//  die beim Speichern/Exportieren herauskommt (nur mit anderem Maßstab,
//  siehe `scale`). Eine getrennte Vorschau wäre schneller zu haben, aber
//  sie würde früher oder später vom Ergebnis abweichen – und dann zeigt der
//  Editor etwas anderes an, als er speichert. Genau das ist die
//  unangenehmste Art von Fehler in einem Bildprogramm.
//
//  ⚠️ ZWEI ZEICHENWELTEN, EINE RICHTUNG:
//  Der Inhalt wird mit Core Graphics gezeichnet (Pfade, Text, Verläufe) –
//  dort ist y nach UNTEN gerichtet, wie in der Oberfläche.
//  Die EBENENEFFEKTE laufen über Core Image (Weichzeichnen, Aufblähen,
//  Maskieren). Core Image rechnet mit y nach OBEN. Alle Versätze und
//  Drehungen der Effekte werden deshalb über `offsetsInImageSpace(...)`
//  umgedreht – wer hier einen Wert direkt durchreicht, bekommt Schatten,
//  die nach oben fallen.
//

import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Woher der Zeichenkern die Bilder nimmt. Als Wertepaar aus zwei
/// Funktionen, damit derselbe Kern sowohl aus dem Zwischenspeicher der
/// Sitzung als auch aus einer für den Export vorbereiteten Sammlung
/// zeichnen kann.
nonisolated struct ImageEditorRenderResolver {

    var image: (ImageEditorImageSource) -> CGImage?
    /// Dekodiert eine PNG-Maske (Freistellung).
    var mask: (Data) -> CGImage?

    /// Ein Auflöser für Sammlungen, die bereits im Speicher liegen – ohne
    /// Zugriff auf Dateisystem oder Zwischenspeicher. Für das Zeichnen im
    /// Hintergrund (Export/„Speichern unter").
    static func preloaded(
        images: [ImageEditorImageSource: CGImage],
        masks: [Data: CGImage]
    ) -> ImageEditorRenderResolver {
        ImageEditorRenderResolver(
            image: { images[$0] },
            mask: { data in masks[ImageEditorRenderResolver.fingerprint(of: data)] }
        )
    }

    /// Exact identity: different PNG masks can have identical headers and lengths.
    static func fingerprint(of data: Data) -> Data { data }

}

nonisolated enum ImageEditorRenderEngine {

    /// EIN gemeinsamer Core-Image-Kontext. `CIContext` ist teuer in der
    /// Erzeugung und wird ausdrücklich zur Wiederverwendung empfohlen.
    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    // MARK: - Maßstab für die Vorschau

    /// Damit die Vorschau beim Bewegen einer Ebene nicht bei jedem Bild
    /// hunderte Megabyte Pixel neu rechnet, wird sie höchstens in dieser
    /// Kantenlänge gezeichnet. Beim Speichern gilt `1` (volle Auflösung).
    static let previewMaxPixelSize: CGFloat = 2048

    static func previewScale(for canvasSize: CGSize) -> CGFloat {
        let longest = max(canvasSize.width, canvasSize.height)
        guard longest > previewMaxPixelSize else { return 1 }
        return previewMaxPixelSize / longest
    }

    // MARK: - Kontext

    /// Legt einen Zeichenkontext mit UMGEDREHTER y-Achse an (Ursprung links
    /// oben, y nach unten) – siehe die Erklärung im Dateikopf.
    static func makeContext(documentSize: CGSize, scale: CGFloat) -> CGContext? {
        let width = max(1, Int((documentSize.width * scale).rounded()))
        let height = max(1, Int((documentSize.height * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high
        return context
    }

    // MARK: - Das ganze Dokument

    static func render(
        document: ImageEditorDocument,
        scale: CGFloat = 1,
        resolver: ImageEditorRenderResolver,
        artwork: ((ImageEditorLayer) -> CGImage?)? = nil
    ) -> CGImage? {
        guard document.canvasSize.width >= 1, document.canvasSize.height >= 1 else { return nil }
        guard let context = makeContext(documentSize: document.canvasSize, scale: scale) else { return nil }

        if !document.canvasBackground.isNone {
            ImageEditorContentRenderer.fill(
                path: CGPath(rect: document.canvasRect, transform: nil),
                in: document.canvasRect,
                with: document.canvasBackground,
                context: context
            )
        }

        for layer in document.layers where layer.isVisible && layer.opacity > 0.001 {
            guard let artwork = artwork?(layer) ?? renderLayerArtwork(layer: layer, scale: scale, resolver: resolver) else { continue }
            draw(artwork: artwork, for: layer, in: context)
        }

        return context.makeImage()
    }

    /// Zeichnet das fertige Ebenenbild in den Dokumentkontext – angewandt
    /// werden hier Lage, Größe, Drehung, Spiegelung, Deckkraft und
    /// Füllmodus.
    private static func draw(artwork: CGImage, for layer: ImageEditorLayer, in context: CGContext) {
        let pad = effectPadding(for: layer.effects)

        context.saveGState()
        context.translateBy(x: layer.center.x, y: layer.center.y)
        if layer.rotation != 0 {
            context.rotate(by: CGFloat(layer.rotation) * .pi / 180)
        }
        context.scaleBy(
            x: layer.isFlippedHorizontally ? -1 : 1,
            y: layer.isFlippedVertically ? -1 : 1
        )
        context.setAlpha(CGFloat(layer.opacity))
        context.setBlendMode(layer.blendMode.cgBlendMode)

        let localRect = CGRect(
            x: -layer.size.width / 2 - pad,
            y: -layer.size.height / 2 - pad,
            width: layer.size.width + pad * 2,
            height: layer.size.height + pad * 2
        )
        ImageEditorContentRenderer.drawImage(
            artwork,
            in: localRect,
            context: context,
            preservingAspectRatio: false
        )
        context.restoreGState()
    }

    // MARK: - Eine Ebene

    /// Zeichnet den Inhalt EINER Ebene (ohne Deckkraft/Füllmodus – die
    /// gehören zur Komposition im Dokument) und legt die Effekte darüber.
    ///
    /// Das Ergebnis ist bewusst ein eigenes Bild und nicht direkt in das
    /// Dokument gezeichnet: Nur so wirken Schlagschatten, Schein und
    /// Prägung auf die FERTIGE Ebene (Bild samt Kontur) und nicht auf jeden
    /// einzelnen Bestandteil.
    static func renderLayerArtwork(
        layer: ImageEditorLayer,
        scale: CGFloat,
        resolver: ImageEditorRenderResolver
    ) -> CGImage? {
        let pad = effectPadding(for: layer.effects)
        let paddedSize = CGSize(
            width: layer.size.width + pad * 2,
            height: layer.size.height + pad * 2
        )
        guard paddedSize.width >= 1, paddedSize.height >= 1 else { return nil }
        guard let context = makeContext(documentSize: paddedSize, scale: scale) else { return nil }

        let box = CGRect(x: pad, y: pad, width: layer.size.width, height: layer.size.height)

        var sourceImage: CGImage?
        var cutoutMask: CGImage?
        if case .image(let imageContent) = layer.content {
            sourceImage = resolver.image(imageContent.source)
            if let maskData = imageContent.cutoutMask {
                cutoutMask = resolver.mask(maskData)
            }
        }

        ImageEditorContentRenderer.draw(
            content: layer.content,
            in: box,
            image: sourceImage,
            cutoutMask: cutoutMask,
            context: context
        )

        guard let artwork = context.makeImage() else { return nil }

        guard layer.effects.hasAnyEffect else { return artwork }
        return applyEffects(artwork: artwork, effects: layer.effects, scale: scale)
    }

    /// Wie viel Platz ein Effekt über die Ebenenbox hinaus braucht. Ohne
    /// diesen Rand würde ein weichgezeichneter Schatten an der Kante des
    /// Ebenenbildes hart abgeschnitten – der häufigste „warum sieht der
    /// Schatten so abgehackt aus"-Fehler in selbstgebauten Bildprogrammen.
    static func effectPadding(for effects: ImageEditorEffects) -> CGFloat {
        var padding: CGFloat = 2

        if effects.dropShadow.isEnabled {
            let shadow = effects.dropShadow
            padding = max(
                padding,
                shadow.blur + shadow.spread + max(abs(shadow.offsetX), abs(shadow.offsetY)) + 4
            )
        }
        if effects.outerGlow.isEnabled {
            padding = max(padding, effects.outerGlow.blur + effects.outerGlow.spread + 4)
        }
        if effects.stroke.isEnabled, effects.stroke.position != .inner {
            padding = max(padding, effects.stroke.width + 4)
        }
        if effects.bevel.isEnabled, effects.bevel.style == .outerBevel {
            padding = max(padding, effects.bevel.size + 4)
        }
        return ceil(padding)
    }

    // MARK: - Effekte (Core Image)

    private static func applyEffects(artwork: CGImage, effects: ImageEditorEffects, scale: CGFloat) -> CGImage {
        let content = CIImage(cgImage: artwork)
        let extent = content.extent
        guard !extent.isEmpty else { return artwork }

        // Reine Form (weiß, Deckkraft = Inhalt). Sie ist die Grundlage
        // sämtlicher Effekte: Statt bei jedem Effekt erneut die Kanten des
        // Inhalts zu ermitteln, gibt es genau eine solche Form.
        let shape = silhouette(of: content, color: .white)

        // Kleine Helfer, damit die Effektwerte in DOKUMENTPUNKTEN lesbar
        // bleiben (der Maßstab wird hier an einer Stelle eingerechnet) und
        // y-Versätze korrekt gespiegelt werden (siehe Dateikopf).
        func grow(_ image: CIImage, _ radius: Double) -> CIImage {
            morphology(image, radius: CGFloat(radius) * scale, maximum: true, extent: extent)
        }
        func shrink(_ image: CIImage, _ radius: Double) -> CIImage {
            morphology(image, radius: CGFloat(radius) * scale, maximum: false, extent: extent)
        }
        func soften(_ image: CIImage, _ radius: Double) -> CIImage {
            blur(image, radius: CGFloat(radius) * scale / 2, extent: extent)
        }
        func offset(_ image: CIImage, _ dx: Double, _ dy: Double) -> CIImage {
            image.transformed(by: CGAffineTransform(
                translationX: CGFloat(dx) * scale,
                y: CGFloat(-dy) * scale
            ))
        }

        var underneath: CIImage?
        var overlying: CIImage?

        // 1. Schlagschatten – zuunterst.
        if effects.dropShadow.isEnabled {
            let shadow = effects.dropShadow
            var image = silhouette(of: content, color: shadow.color)
            image = grow(image, shadow.spread)
            image = soften(image, shadow.blur)
            image = offset(image, shadow.offsetX, shadow.offsetY)
            underneath = compose(image, over: underneath)
        }

        // 2. Äußerer Schein.
        if effects.outerGlow.isEnabled {
            let glow = effects.outerGlow
            var image = silhouette(of: content, color: glow.color)
            image = grow(image, glow.spread)
            image = soften(image, glow.blur)
            underneath = compose(image, over: underneath)
        }

        // 3. Kontur außen/zentriert: ein Ring, der UNTER dem Inhalt liegt –
        // der verdeckte Teil verschwindet dadurch von selbst.
        var strokeWidth = 0.0
        if effects.stroke.isEnabled {
            strokeWidth = effects.stroke.width
        }
        if strokeWidth > 0.01 {
            switch effects.stroke.position {
            case .outer, .center:
                let outward = effects.stroke.position == .outer ? strokeWidth : strokeWidth / 2
                let band = grow(silhouette(of: content, color: effects.stroke.color), outward)
                underneath = compose(band, over: underneath)
            case .inner:
                break
            }
        }

        // 4. Der Inhalt selbst.
        var result = compose(content, over: underneath) ?? content

        // 5. Kontur innen/zentriert.
        if strokeWidth > 0.01 {
            switch effects.stroke.position {
            case .inner, .center:
                let inward = effects.stroke.position == .inner ? strokeWidth : strokeWidth / 2
                let ring = subtract(shape, shrink(shape, inward))
                let band = silhouette(of: ring, color: effects.stroke.color)
                overlying = compose(band, over: overlying)
            case .outer:
                break
            }
        }

        // 6. Innerer Schein: ein weicher Ring direkt an der Innenkante.
        if effects.innerGlow.isEnabled {
            let glow = effects.innerGlow
            let ring = subtract(shape, shrink(shape, glow.spread))
            let soft = soften(ring, glow.blur)
            let band = clip(silhouette(of: soft, color: glow.color), to: shape)
            overlying = compose(band, over: overlying)
        }

        // 7. Innenschatten: Der Inhalt, um den Versatz verschoben, vom
        // Inhalt abgezogen – übrig bleibt der Streifen an der abgewandten
        // Kante. Weichgezeichnet ist das genau der Schatten von innen.
        if effects.innerShadow.isEnabled {
            let shadow = effects.innerShadow
            let moved = offset(shape, shadow.offsetX, shadow.offsetY)
            let band = subtract(shape, moved)
            let soft = soften(band, max(shadow.blur, 1))
            let tinted = clip(silhouette(of: soft, color: shadow.color), to: shape)
            overlying = compose(tinted, over: overlying)
        }

        // 8. Prägung.
        if effects.bevel.isEnabled {
            let bevel = bevelImage(effects.bevel, shape: shape, scale: scale, extent: extent)
            if let bevel {
                overlying = compose(bevel, over: overlying)
            }
        }

        result = compose(overlying, over: result) ?? result

        // Der Zwischenspeicher darf die Größe des Ebenenbildes nicht
        // verlassen – sonst schlägt `createCGImage(from:)` fehl oder liefert
        // ein anders positioniertes Bild.
        let output = result.cropped(to: extent)
        return ciContext.createCGImage(
            output,
            from: extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        ) ?? artwork
    }

    /// Die Prägung: Licht- und Schattenkante, berechnet aus einem um die
    /// Lichtrichtung verschobenen Abdruck der Form.
    ///
    /// Bewusst NICHT über ein Höhenfeld (`CIHeightFieldFromMask`) – dessen
    /// Ergebnis ist sehr weich und wirkt bei harten Formen und Text wie
    /// verschmiert. Zwei Kantenbänder kommen der gewohnten Optik näher und
    /// sind deutlich schneller.
    private static func bevelImage(
        _ bevel: ImageEditorBevel,
        shape: CIImage,
        scale: CGFloat,
        extent: CGRect
    ) -> CIImage? {
        let size = max(1, bevel.size)
        let radians = bevel.angle * .pi / 180
        // Lichtrichtung im DOKUMENTraum (y nach unten) – 120° zeigt nach
        // links oben, wie in Photoshop.
        let lightX = cos(radians)
        let lightY = -sin(radians)

        let depth = min(max(bevel.depth, 0), 1)
        let altitude = min(max(bevel.altitude, 0), 1)
        let contrast = depth * (1.4 - altitude)

        func offset(_ image: CIImage, _ dx: Double, _ dy: Double) -> CIImage {
            image.transformed(by: CGAffineTransform(
                translationX: CGFloat(dx) * scale,
                y: CGFloat(-dy) * scale
            ))
        }

        let surface: CIImage
        var restrictTo: CIImage?
        switch bevel.style {
        case .innerBevel, .emboss, .pillowEmboss:
            surface = shape
        case .outerBevel:
            surface = morphology(shape, radius: CGFloat(size) * scale, maximum: true, extent: extent)
            restrictTo = subtract(surface, shape)
        }

        let towardLight = offset(surface, -lightX * size, -lightY * size)
        let awayFromLight = offset(surface, lightX * size, lightY * size)
        let blurRadius = CGFloat(size) * scale * 0.5

        var highlightBand = blur(subtract(surface, towardLight), radius: blurRadius, extent: extent)
        var shadowBand = blur(subtract(surface, awayFromLight), radius: blurRadius, extent: extent)

        if let restrictTo {
            highlightBand = clip(highlightBand, to: restrictTo)
            shadowBand = clip(shadowBand, to: restrictTo)
        }

        var highlightColor = bevel.highlightColor
        var shadowColor = bevel.shadowColor
        if bevel.style == .pillowEmboss {
            swap(&highlightColor, &shadowColor)
        }
        highlightColor.alpha *= contrast
        shadowColor.alpha *= contrast

        var stack: CIImage?
        stack = compose(silhouette(of: shadowBand, color: shadowColor), over: stack)
        stack = compose(silhouette(of: highlightBand, color: highlightColor), over: stack)
        return stack
    }

    // MARK: - Core-Image-Bausteine

    /// Eine einfarbige Fläche in der Form von `image` – die Grundlage aller
    /// Effekte.
    ///
    /// `CISourceInCompositing` ist hier genau das Richtige: Es behält die
    /// Farbe der Quelle und übernimmt die Deckkraft des Hintergrunds. Weiß
    /// mit der Deckkraft des Inhalts ergibt dessen exakten Umriss.
    private static func silhouette(of image: CIImage, color: ImageEditorColor) -> CIImage {
        let solid = CIImage(
            color: CIColor(
                red: color.red,
                green: color.green,
                blue: color.blue,
                alpha: color.alpha
            )
        )
        .cropped(to: image.extent)
        return solid.applyingFilter("CISourceInCompositing", parameters: [
            kCIInputBackgroundImageKey: image
        ])
    }

    private static func morphology(_ image: CIImage, radius: CGFloat, maximum: Bool, extent: CGRect) -> CIImage {
        guard radius > 0.01 else { return image }
        return image
            .clampedToExtent()
            .applyingFilter(maximum ? "CIMorphologyMaximum" : "CIMorphologyMinimum", parameters: [
                kCIInputRadiusKey: radius
            ])
            .cropped(to: extent)
    }

    private static func blur(_ image: CIImage, radius: CGFloat, extent: CGRect) -> CIImage {
        guard radius > 0.01 else { return image }
        return image
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [
                kCIInputRadiusKey: radius
            ])
            .cropped(to: extent)
    }

    /// `first` über `second` legen (`second` darf fehlen).
    private static func compose(_ first: CIImage?, over second: CIImage?) -> CIImage? {
        guard let first else { return second }
        guard let second else { return first }
        return first.applyingFilter("CISourceOverCompositing", parameters: [
            kCIInputBackgroundImageKey: second
        ])
    }

    /// `first` ohne die Stellen, an denen `second` Deckkraft hat.
    private static func subtract(_ first: CIImage, _ second: CIImage) -> CIImage {
        first.applyingFilter("CISourceOutCompositing", parameters: [
            kCIInputBackgroundImageKey: second
        ])
    }

    /// `image` auf die Form von `mask` begrenzen.
    private static func clip(_ image: CIImage, to mask: CIImage) -> CIImage {
        image.applyingFilter("CISourceInCompositing", parameters: [
            kCIInputBackgroundImageKey: mask
        ])
    }

    // MARK: - Masken dekodieren

    /// Dekodiert eine als PNG gespeicherte Maske. Bewusst hier und nicht im
    /// Modell: Das Modell bleibt dadurch frei von Bildverarbeitung, und der
    /// Zwischenspeicher der Sitzung kann denselben Weg mitbenutzen.
    static func decodeMask(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Packt eine Maske als PNG. Bewusst PNG (verlustfrei) und nicht JPEG –
    /// eine leicht verschmierte Kante würde beim Freistellen als grauer
    /// Saum sichtbar.
    static func encodeMask(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
