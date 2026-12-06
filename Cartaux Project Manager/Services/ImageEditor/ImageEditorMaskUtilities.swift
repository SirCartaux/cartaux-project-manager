//
//  ImageEditorMaskUtilities.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Freistellungsmaske als reine Zahlenreihe.
//
//  ⚠️ WARUM NICHT DIREKT ALS BILD:
//  „Hintergrund per Farbe entfernen" und der Radierer müssen einzelne Pixel
//  LESEN und SCHREIBEN. Auf einem `CGImage` geht das nicht – es ist
//  unveränderlich. Also wird die Maske für die Dauer einer Bearbeitung in
//  ein gewöhnliches Feld aus 8-Bit-Werten umgewandelt, dort bearbeitet und
//  anschließend wieder als Bild verpackt.
//
//  ⚠️ WARUM DIE MASKE KLEINER SEIN DARF ALS DAS BILD:
//  Sie ist 2400 Punkte in der längsten Kante groß statt bis zu 6000. Der
//  Unterschied ist im Ergebnis nicht zu sehen (die Maske wird beim Zeichnen
//  ohnehin auf die Ebenengröße gestreckt, und eine leicht weiche Kante ist
//  beim Freistellen sogar erwünscht), aber er ist beim Rechnen zu spüren:
//  Ein Feld dieser Größe belegt 5,8 MB statt 36 MB – und beim Malen wird es
//  bei jeder Bewegung angefasst.
//

import Foundation
import CoreGraphics
import CoreImage

nonisolated enum ImageEditorMaskUtilities {

    /// Obergrenze für die Auflösung einer Maske (längste Kante).
    static let maxMaskPixelSize = 2400

    /// In welcher Auflösung wird die Maske zu einem Bild geführt?
    static func maskSize(for imageSize: CGSize) -> CGSize {
        let longest = max(imageSize.width, imageSize.height)
        guard longest > CGFloat(maxMaskPixelSize) else {
            return CGSize(width: max(1, imageSize.width), height: max(1, imageSize.height))
        }
        let factor = CGFloat(maxMaskPixelSize) / longest
        return CGSize(
            width: max(1, (imageSize.width * factor).rounded()),
            height: max(1, (imageSize.height * factor).rounded())
        )
    }

    /// Ein vollständig deckendes Feld in Maskengröße („nichts weggerechnet").
    static func fullyOpaque(size: CGSize) -> [UInt8] {
        let count = max(1, Int(size.width)) * max(1, Int(size.height))
        return [UInt8](repeating: 255, count: count)
    }

    // MARK: - Feld ↔ Bild

    /// Verpackt Deckkraftwerte als Bild: weiß, mit der Deckkraft aus dem
    /// Feld.
    ///
    /// ⚠️ VORMULTIPLIZIERT: Mit `.premultipliedLast` gilt für Weiß, dass
    /// ALLE vier Bytes gleich dem Deckkraftwert sind (Farbe × Deckkraft).
    /// Deshalb genügt es, den Wert viermal zu schreiben – kein
    /// Umrechnen nötig.
    static func makeImage(alpha: [UInt8], size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        guard alpha.count >= width * height else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            let value = alpha[index]
            let offset = index * 4
            bytes[offset] = value
            bytes[offset + 1] = value
            bytes[offset + 2] = value
            bytes[offset + 3] = value
        }

        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// Liest die Deckkraftwerte aus einem Bild.
    static func alphaValues(of image: CGImage) -> (values: [UInt8], size: CGSize)? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var values = [UInt8](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            values[index] = bytes[index * 4 + 3]
        }
        return (values, CGSize(width: width, height: height))
    }

    /// Eine bestehende Maske auf die geforderte Größe bringen (weiche
    /// Zwischenwerte beim Vergrößern – deshalb nicht abgeschnitten, sondern
    /// gezeichnet).
    static func resized(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        if image.width == width, image.height == height { return image }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Weichzeichnen der Kanten – macht eine hart gestempelte Maske (Zauberstab)
    /// anschlussfähig an die weichen Kanten eines Fotos. Ohne das sähe eine
    /// Freistellung aus wie ausgeschnitten mit der Schere.
    static func feathered(_ image: CGImage, radius: Double) -> CGImage? {
        guard radius > 0.01 else { return image }
        let input = CIImage(cgImage: image)
        let extent = input.extent
        let output = input
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
        return ImageEditorRenderEngine.ciContext.createCGImage(
            output,
            from: extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
    }

    // MARK: - Pinsel

    /// Ein Pinselabdruck im Feld.
    ///
    /// `erase` unterscheidet die beiden Richtungen: Beim Wegräumen wird die
    /// Deckkraft bis auf null gesenkt (der Bereich verschwindet), beim
    /// Wiederherstellen bis auf eins erhöht (der Bereich kommt zurück).
    /// Der Übergang ist bewusst weich (siehe `hardness`), weil eine harte
    /// Kante an einem Pinselstrich sofort auffällt.
    static func stamp(
        into buffer: inout [UInt8],
        size: CGSize,
        center: CGPoint,
        radius: Double,
        erase: Bool,
        hardness: Double
    ) {
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        guard radius >= 0.5 else { return }

        let minX = max(0, Int(center.x - radius))
        let maxX = min(width - 1, Int(center.x + radius))
        let minY = max(0, Int(center.y - radius))
        let maxY = min(height - 1, Int(center.y + radius))
        guard minX <= maxX, minY <= maxY else { return }

        let radiusSquared = radius * radius
        let innerRadius = radius * min(max(hardness, 0), 0.98)

        for y in minY...maxY {
            for x in minX...maxX {
                let dx = Double(x) - Double(center.x)
                let dy = Double(y) - Double(center.y)
                let distanceSquared = dx * dx + dy * dy
                guard distanceSquared <= radiusSquared else { continue }

                // Voll wirksam im Kern, danach linear auslaufend.
                let distance = distanceSquared.squareRoot()
                let strength: Double
                if distance <= innerRadius || radius == innerRadius {
                    strength = 1
                } else {
                    strength = max(0, (radius - distance) / (radius - innerRadius))
                }

                let index = y * width + x
                let current = Double(buffer[index]) / 255
                let target = erase ? 0.0 : 1.0
                let updated = current + (target - current) * strength
                buffer[index] = UInt8(min(255, max(0, (updated * 255).rounded())))
            }
        }
    }

    /// Verbindet zwei Stützpunkte eines Pinselstrichs mit Abdrucken, damit
    /// bei schneller Mausbewegung keine Lücke entsteht.
    static func stampLine(
        into buffer: inout [UInt8],
        size: CGSize,
        from start: CGPoint,
        to end: CGPoint,
        radius: Double,
        erase: Bool,
        hardness: Double
    ) {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let step = max(1, radius * 0.35)
        let steps = max(1, Int((distance / step).rounded(.up)))
        for index in 0...steps {
            let t = Double(index) / Double(steps)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            stamp(into: &buffer, size: size, center: point, radius: radius, erase: erase, hardness: hardness)
        }
    }
}
