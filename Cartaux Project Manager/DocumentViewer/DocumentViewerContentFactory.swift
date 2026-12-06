import AppKit
import UniformTypeIdentifiers

// MARK: - Dateityp-Erkennung

nonisolated enum DocumentViewerContentKind: Equatable {
    case image
    case pdf
    case text(DocumentViewerTextFormat)
    case table
    case audio
    case video
    case quickLook
    case unavailable(String)
}

/// Entscheidet, welcher native Renderer zu einer Datei passt.
///
/// Die Erkennung ist bewusst konservativ: Was nicht sicher als Bild, PDF,
/// Text, Tabelle oder Medium erkannt wird, landet in der eingebetteten
/// Quick-Look-Vorschau. Damit funktionieren auch Formate, für die macOS
/// selbst einen Renderer mitbringt, ohne dass hier jeder Typ aufgezählt
/// werden muss.
enum DocumentViewerContentFactory {

    static func kind(for url: URL) -> DocumentViewerContentKind {
        let fileExtension = url.pathExtension.lowercased()

        // Tabellen: eigener Renderer für die beiden verbreiteten
        // Textformate; Excel/Numbers übernimmt Quick Look.
        if fileExtension == "csv" || fileExtension == "tsv" {
            return .table
        }

        if let type = UTType(filenameExtension: fileExtension) {
            if type.conforms(to: .pdf) {
                return .pdf
            }
            // SVG ist zwar ein Bildtyp, wird von ImageIO aber nicht
            // zuverlässig gerastert – Quick Look kann es.
            if fileExtension == "svg" {
                return .quickLook
            }
            if type.conforms(to: .image) {
                return .image
            }
            if type.conforms(to: .audio) {
                return .audio
            }
            if type.conforms(to: .movie) || type.conforms(to: .video) {
                return .video
            }
        }

        if let format = DocumentViewerTextFormat(fileExtension: fileExtension) {
            return .text(format)
        }

        // Alles andere (Excel, Pages, Keynote, ZIP, …) versucht Quick Look.
        return .quickLook
    }

    // MARK: Adapter bauen

    @MainActor
    static func makeAdapter(
        for url: URL,
        access: DocumentViewerFileAccess
    ) -> DocumentViewerContentAdapter {
        guard access.isReadable else {
            return DocumentViewerHintContentView(
                title: "Datei nicht erreichbar",
                detail: url.lastPathComponent
            )
        }

        switch kind(for: url) {
        case .image:
            return DocumentViewerImageContentView(url: url)
        case .pdf:
            return DocumentViewerPDFContentView(url: url)
        case .text(let format):
            return DocumentViewerTextContentView(url: url, format: format)
        case .table:
            return DocumentViewerTableContentView(url: url)
        case .audio:
            return DocumentViewerMediaContentView(url: url, isVideo: false)
        case .video:
            return DocumentViewerMediaContentView(url: url, isVideo: true)
        case .quickLook:
            return DocumentViewerQuickLookContentView(url: url)
        case .unavailable(let message):
            return DocumentViewerHintContentView(title: message, detail: url.lastPathComponent)
        }
    }
}
