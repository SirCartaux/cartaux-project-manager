//
//  ImageEditorExporter.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Das fertige Bild als Datei.
//

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ImageEditorExporter {

    /// Die Formate, in denen gespeichert werden kann. PNG ist die
    /// Voreinstellung: Ein Overlay braucht Transparenz, und genau die
    /// verlieren JPEG und HEIC.
    enum Format: String, CaseIterable, Identifiable, Sendable {

        case png
        case jpeg
        case tiff

        var id: String { rawValue }

        init?(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "png": self = .png
            case "jpg", "jpeg": self = .jpeg
            case "tif", "tiff": self = .tiff
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .png: return "PNG (Transparenz)"
            case .jpeg: return "JPEG (klein, keine Transparenz)"
            case .tiff: return "TIFF (verlustfrei, groß)"
            }
        }

        var fileExtension: String { rawValue }

        var utType: UTType {
            switch self {
            case .png: return .png
            case .jpeg: return .jpeg
            case .tiff: return .tiff
            }
        }

        var supportsTransparency: Bool {
            self != .jpeg
        }
    }

    /// Kodiert ein Bild.
    ///
    /// ⚠️ JPEG UND TRANSPARENZ: JPEG kennt keine Deckkraft. Ein Overlay mit
    /// transparentem Hintergrund würde dabei auf Schwarz oder Weiß gelegt –
    /// je nach Programm unterschiedlich. Deshalb wird vorher geprüft und die
    /// Oberfläche warnt (siehe `ImageEditorSession.export`).
    static func data(from image: CGImage, format: Format, quality: Double = 0.9) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            format.utType.identifier as CFString,
            1,
            nil
        ) else { return nil }

        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        var output = image
        if format == .jpeg {
            // JPEG erhält einen verlässlichen weißen Hintergrund.
            guard let context = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let flattened = context.makeImage() else { return nil }
            output = flattened
        }
        CGImageDestinationAddImage(destination, output, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Ein kleines Vorschaubild – für die Vorlagenliste und die Anzeige in
    /// der Oberfläche. Bewusst auf eine feste Kantenlänge begrenzt: Ein
    /// Vorschaubild in voller Auflösung in jeder Vorlagendatei wäre
    /// verschwendeter Speicher.
    static func thumbnail(from image: CGImage, maxPixelSize: CGFloat = 320) -> CGImage? {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxPixelSize else { return image }
        let factor = maxPixelSize / longest
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))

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

    /// Schreibt Daten an einen Ort und legt fehlende Ordner an.
    static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Hat das Bild überhaupt durchsichtige Stellen? Wird gebraucht, um vor
    /// dem Speichern als JPEG ehrlich warnen zu können, statt das Ergebnis
    /// stillschweigend zu entwerten.
    static func hasTransparency(_ image: CGImage) -> Bool {
        guard let alpha = image.alphaInfo as CGImageAlphaInfo? else { return false }
        switch alpha {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }

        // Stichprobe statt vollständiger Prüfung: Ein 6000-Punkte-Bild
        // Pixel für Pixel zu prüfen würde beim Speichern spürbar dauern.
        // Für die Warnung genügt es zu wissen, ob es überhaupt durchsichtige
        // Stellen gibt – und die liegen bei einem Overlay zuhauf vor.
        let sampleSize = 128
        let width = min(image.width, sampleSize)
        let height = min(image.height, sampleSize)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { raw -> Bool in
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
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return false }
        for index in stride(from: 3, to: bytes.count, by: 4) where bytes[index] < 250 {
            return true
        }
        return false
    }
}
