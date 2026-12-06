//
//  ImageEditorBackgroundRemover.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Hintergrund entfernen – auf zwei Wegen.
//
//  1. AUTOMATISCH (Vision) – für „Person/Freisteller vor unruhigem
//     Hintergrund". Das Systemmodell erkennt die Hauptmotive und liefert
//     eine Maske. Das ist der bequeme Weg und in den meisten Fällen
//     sofort brauchbar.
//  2. ZAUBERSTAB (Flutfüllung per Farbe) – für „einfarbiger Hintergrund".
//     Zuverlässig und vorhersagbar, weil der Nutzer die Toleranz selbst
//     einstellt und sofort sieht, was passiert.
//
//  Beide Wege liefern nur ZAHLEN (Deckkraftwerte) – das Ergebnis ist eine
//  Maske, kein bearbeitetes Bild. Das Original bleibt unangetastet, siehe
//  `ImageEditorImageContent.cutoutMask`.
//

import Foundation
import CoreGraphics
import CoreImage
import Vision

enum ImageEditorBackgroundRemover {

    /// Auflösung, in der die Flutfüllung rechnet. Bewusst deutlich unter der
    /// Maskengröße: Für „welcher Bereich gehört zusammen" ist eine grobe
    /// Auflösung völlig ausreichend, und die Maske wird beim Hochskalieren
    /// ohnehin weich – genau die Kante, die man haben will.
    private static let floodFillPixelSize = 1400

    // MARK: - Automatisch (Vision)

    /// Fragt das Systemmodell nach einer Freistellungsmaske.
    ///
    /// Läuft bewusst NICHT im Hauptablauf: Das Modell braucht je nach
    /// Bildgröße mehrere Sekunden, und in der Zeit darf die Oberfläche nicht
    /// stehen.
    static func automaticAlphaMask(for image: CGImage) async -> [UInt8]? {
        let target = ImageEditorMaskUtilities.maskSize(
            for: CGSize(width: image.width, height: image.height)
        )
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: computeAutomaticMask(image: image, targetSize: target))
            }
        }
    }

    private static func computeAutomaticMask(image: CGImage, targetSize: CGSize) -> [UInt8]? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            print("Freistellen (automatisch) fehlgeschlagen: \(error)")
            return nil
        }

        guard let observation = request.results?.first,
              !observation.allInstances.isEmpty else {
            // Kein Motiv erkannt – kein Fehler, aber auch kein Ergebnis.
            return nil
        }

        let pixelBuffer: CVPixelBuffer
        do {
            pixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
        } catch {
            print("Freistellen (automatisch): Maske nicht erzeugbar: \(error)")
            return nil
        }

        let maskImage = CIImage(cvPixelBuffer: pixelBuffer)
        // `CIMaskToAlpha` ist genau für diesen Fall gedacht: Ein
        // Graustufenbild („Maske") wird zu weißer Farbe mit der Helligkeit
        // als Deckkraft.
        let asAlpha = maskImage.applyingFilter("CIMaskToAlpha")

        let sourceExtent = asAlpha.extent
        guard sourceExtent.width > 1, sourceExtent.height > 1 else { return nil }

        let scaled = asAlpha.transformed(by: CGAffineTransform(
            scaleX: targetSize.width / sourceExtent.width,
            y: targetSize.height / sourceExtent.height
        ))

        let targetRect = CGRect(origin: .zero, size: targetSize)
        guard let result = ImageEditorRenderEngine.ciContext.createCGImage(
            scaled,
            from: targetRect,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        ) else { return nil }

        return ImageEditorMaskUtilities.alphaValues(of: result)?.values
    }

    // MARK: - Zauberstab

    /// Wählt ab einem Punkt alles aus, was farblich nahe genug liegt.
    ///
    /// - Parameters:
    ///   - seedNormalized: Der angeklickte Punkt, 0 … 1 (also unabhängig von
    ///     der Bildgröße – die Ansicht kennt nur Anteile).
    ///   - tolerance: 0 … 1. 0 trifft nur genau dieselbe Farbe, 1 alles.
    ///   - contiguous: Nur den Zusammenhang um den Klick herum (Standard)
    ///     oder im ganzen Bild jede ähnliche Farbe.
    /// - Returns: Deckkraftwerte in Maskengröße: 0, wo weggenommen wird.
    static func magicWandAlphaMask(
        for image: CGImage,
        seedNormalized: CGPoint,
        tolerance: Double,
        contiguous: Bool
    ) -> [UInt8]? {
        let imageSize = CGSize(width: image.width, height: image.height)
        guard imageSize.width > 1, imageSize.height > 1 else { return nil }

        let workSize = workingSize(for: imageSize)
        let width = max(1, Int(workSize.width))
        let height = max(1, Int(workSize.height))

        guard let buffer = rgbaBuffer(of: image, width: width, height: height) else { return nil }

        let seedX = min(width - 1, max(0, Int(seedNormalized.x * CGFloat(width))))
        let seedY = min(height - 1, max(0, Int(seedNormalized.y * CGFloat(height))))
        let seedIndex = seedY * width + seedX

        let seedRed = Double(buffer[seedIndex * 4])
        let seedGreen = Double(buffer[seedIndex * 4 + 1])
        let seedBlue = Double(buffer[seedIndex * 4 + 2])

        // Die größtmögliche Farbabweichung im RGB-Würfel – Bezugsgröße für
        // die Toleranz, damit „0,3" unabhängig von der Bit-Tiefe dasselbe
        // bedeutet.
        let maxDistance = (3.0 * 255.0 * 255.0).squareRoot()
        let threshold = min(max(tolerance, 0), 1) * maxDistance
        let thresholdSquared = threshold * threshold

        func matches(_ index: Int) -> Bool {
            let offset = index * 4
            let dr = Double(buffer[offset]) - seedRed
            let dg = Double(buffer[offset + 1]) - seedGreen
            let db = Double(buffer[offset + 2]) - seedBlue
            return (dr * dr + dg * dg + db * db) <= thresholdSquared
        }

        var selected = [Bool](repeating: false, count: width * height)

        if contiguous {
            // Flutfüllung. Bewusst mit einem eigenen Stapel statt mit
            // Rekursion – bei einem einfarbigen Hintergrund wären das
            // Millionen Aufrufe tief.
            var stack: [Int] = [seedIndex]
            stack.reserveCapacity(1024)
            while let index = stack.popLast() {
                if selected[index] { continue }
                guard matches(index) else { continue }
                selected[index] = true

                let x = index % width
                let y = index / width
                if x > 0 { stack.append(index - 1) }
                if x < width - 1 { stack.append(index + 1) }
                if y > 0 { stack.append(index - width) }
                if y < height - 1 { stack.append(index + width) }
            }
        } else {
            for index in 0..<(width * height) where matches(index) {
                selected[index] = true
            }
        }

        // Deckkraft: Weggenommen wird 0, alles andere bleibt 1.
        var alpha = [UInt8](repeating: 255, count: width * height)
        for index in 0..<(width * height) where selected[index] {
            alpha[index] = 0
        }

        guard let rough = ImageEditorMaskUtilities.makeImage(alpha: alpha, size: workSize) else { return nil }
        let target = ImageEditorMaskUtilities.maskSize(for: imageSize)
        guard let smooth = ImageEditorMaskUtilities.resized(rough, to: target) else { return nil }
        return ImageEditorMaskUtilities.alphaValues(of: smooth)?.values
    }

    // MARK: - Farbe aufnehmen (Pipette)

    /// Die Farbe an einem Punkt. Auch hier normiert (0 … 1), damit die
    /// Ansicht keine Bildgröße kennen muss.
    static func color(at normalizedPoint: CGPoint, in image: CGImage) -> ImageEditorColor? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        guard let buffer = rgbaBuffer(of: image, width: width, height: height, scaleDown: false) else { return nil }

        let x = min(width - 1, max(0, Int(normalizedPoint.x * CGFloat(width))))
        let y = min(height - 1, max(0, Int(normalizedPoint.y * CGFloat(height))))
        let offset = (y * width + x) * 4

        return ImageEditorColor(
            red: Double(buffer[offset]) / 255,
            green: Double(buffer[offset + 1]) / 255,
            blue: Double(buffer[offset + 2]) / 255,
            alpha: Double(buffer[offset + 3]) / 255
        )
    }

    // MARK: - Hilfsgrößen

    private static func workingSize(for imageSize: CGSize) -> CGSize {
        let longest = max(imageSize.width, imageSize.height)
        guard longest > CGFloat(floodFillPixelSize) else { return imageSize }
        let factor = CGFloat(floodFillPixelSize) / longest
        return CGSize(
            width: max(1, (imageSize.width * factor).rounded()),
            height: max(1, (imageSize.height * factor).rounded())
        )
    }

    /// Zeichnet das Bild in einen lesbaren RGBA-Puffer.
    private static func rgbaBuffer(
        of image: CGImage,
        width: Int,
        height: Int,
        scaleDown: Bool = true
    ) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = scaleDown ? .medium : .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }
}
