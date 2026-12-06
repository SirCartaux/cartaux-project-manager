import Foundation
import AppKit
import SwiftUI

enum DelightExportError: LocalizedError {
    case renderFailed
    case noDownloadsFolder
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "Das Meme konnte nicht gezeichnet werden."
        case .noDownloadsFolder:
            return "Der Download-Ordner wurde nicht gefunden."
        case .writeFailed(let detail):
            return "Das Meme konnte nicht gespeichert werden: \(detail)"
        }
    }
}

/// Rendert die Meme-Karte in ein PNG, speichert sie in „Downloads“ und
/// legt sie auf die Zwischenablage.
///
/// **Warum Downloads und kein Speichern-Dialog?** Ein Meme ist ein
/// Nebenprodukt, kein Dokument. Ein Dialog würde den Fluss unterbrechen,
/// den die Einblendung gerade auflockern soll. Der Knopf sagt danach
/// sichtbar „In Downloads gespeichert“; wer das nicht will, klickt ihn
/// nicht.
@MainActor
enum DelightImageExporter {

    static func render(item: DelightItem, photo: DelightPhotoAsset?) -> NSImage? {
        let renderer = ImageRenderer(
            content: MemeExportCard(item: item, photo: photo)
                .frame(width: 1080, height: 1350))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let cgImage = renderer.cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 1080, height: 1350))
    }

    @discardableResult
    static func saveToDownloads(item: DelightItem, photo: DelightPhotoAsset?) throws -> URL {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw DelightExportError.noDownloadsFolder
        }
        return try save(item: item, photo: photo, in: downloads)
    }

    /// Schreibbare Fassung für Tests und andere Zielordner. `saveToDownloads`
    /// ist nur noch die dünne Hülle um diese Funktion.
    @discardableResult
    static func save(item: DelightItem, photo: DelightPhotoAsset?, in directory: URL) throws -> URL {
        guard let image = render(item: item, photo: photo),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DelightExportError.renderFailed
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let stamp = formatter.string(from: Date())
        let destination = directory
            .appendingPathComponent("Kritz-Meme_\(stamp)")
            .appendingPathExtension("png")

        let representation = NSBitmapImageRep(cgImage: cgImage)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            throw DelightExportError.renderFailed
        }
        do {
            try data.write(to: destination, options: [.atomic])
        } catch {
            throw DelightExportError.writeFailed(error.localizedDescription)
        }
        return destination
    }

    static func copyImageToPasteboard(item: DelightItem, photo: DelightPhotoAsset?) {
        guard let image = render(item: item, photo: photo) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    static func copyTextToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
