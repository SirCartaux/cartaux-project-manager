import AppKit
import Foundation

// MARK: - Drop-Inhalt auflösen

/// Liest aus einer laufenden Drag-Session die tatsächlichen Datei-URLs.
///
/// Zwei Quellen werden unterstützt:
///  1. Finder und die nativen CPM-Drags legen `public.file-url` auf die
///     Pasteboard (siehe `NativeDragPayload`).
///  2. Zusätzlich kann ein `DraggedAssetReference` vorhanden sein. Er wird
///     über `ProjectManager` in echte Datei-URLs aufgelöst – als Fallback
///     für Quellen, die nur den internen Payload anbieten.
///
/// Verzeichnisse werden IMMER verworfen. Der Viewer öffnet nur Dateien;
/// ein Ordner-Drop soll weder einen Viewer erzeugen noch einen bestehenden
/// Import auslösen.
@MainActor
enum DocumentViewerDropResolver {

    /// Zwischenspeicher für die reine Kompatibilitätsprüfung. AppKit ruft
    /// `draggingUpdated` in Mausbewegungsrate auf; ohne Cache würde dabei
    /// jedes Mal die Pasteboard neu ausgelesen.
    private static var cachedInspection: (
        pasteboard: ObjectIdentifier,
        name: String,
        changeCount: Int,
        urls: [URL],
        hasDocuments: Bool,
        reference: DraggedAssetReference?
    )?

    // MARK: Öffentliche API

    /// Alle Datei-URLs eines Drops – in stabiler Reihenfolge, ohne
    /// Duplikate, ohne Verzeichnisse.
    static func documentURLs(
        from pasteboard: NSPasteboard,
        resolveReference: ((DraggedAssetReference) -> [URL])? = nil
    ) -> [URL] {
        let inspection = inspect(pasteboard)
        var result = sanitize(inspection.urls)

        if let reference = inspection.reference, let resolveReference {
            result.append(contentsOf: sanitize(resolveReference(reference)))
        }
        return deduplicated(result)
    }

    /// Kann dieser Drag überhaupt Dokumente öffnen? Für den Hinweis während
    /// des Ziehens; es wird noch nichts geladen.
    static func hasCompatibleContent(in pasteboard: NSPasteboard) -> Bool {
        let inspection = inspect(pasteboard)
        if inspection.reference != nil { return true }
        return inspection.hasDocuments
    }

    // MARK: Pasteboard lesen

    private static func inspect(_ pasteboard: NSPasteboard) -> (
        urls: [URL],
        hasDocuments: Bool,
        reference: DraggedAssetReference?
    ) {
        let identifier = ObjectIdentifier(pasteboard)
        let name = pasteboard.name.rawValue
        let changeCount = pasteboard.changeCount
        // Der Name ist nötig, weil eine frisch erzeugte Pasteboard nach
        // dem Freigeben dieselbe Objektadresse bekommen kann. Nur
        // Objektidentität + changeCount würde dann veraltete Inhalte
        // liefern (in den Tests reproduzierbar).
        if let cached = cachedInspection,
           cached.pasteboard == identifier,
           cached.name == name,
           cached.changeCount == changeCount {
            return (cached.urls, cached.hasDocuments, cached.reference)
        }

        let urls = rawFileURLs(from: pasteboard)
        let reference: DraggedAssetReference?
        if let data = pasteboard.data(forType: .cartauxAssetReference) {
            reference = try? JSONDecoder().decode(DraggedAssetReference.self, from: data)
        } else {
            reference = nil
        }

        let hasDocuments = !sanitize(urls).isEmpty
        cachedInspection = (identifier, name, changeCount, urls, hasDocuments, reference)
        return (urls, hasDocuments, reference)
    }

    private static func rawFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []

        if let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            urls.append(contentsOf: objects)
        }

        // Fallback für Quellen, die nur den String-Typ schreiben.
        for item in pasteboard.pasteboardItems ?? [] {
            if let value = item.string(forType: .fileURL),
               let url = URL(string: value) {
                urls.append(url)
            } else if let value = item.string(forType: .URL),
                      let url = URL(string: value),
                      url.isFileURL {
                urls.append(url)
            }
        }
        return urls
    }

    // MARK: Filtern

    /// Behält nur vorhandene bzw. plausible DATEI-URLs. Eine nicht mehr
    /// erreichbare Datei bleibt absichtlich erhalten: Der Viewer zeigt dann
    /// einen verständlichen Hinweis, statt den Drop still zu schlucken.
    static func sanitize(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL else { return false }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // These document packages are folders on disk but documents to
            // the user. Ordinary directories and application bundles stay out.
            let documentPackages: Set<String> = ["rtfd", "pages", "numbers", "key"]
            guard !isDirectory(url) || documentPackages.contains(url.pathExtension.lowercased()) else { return false }
            return true
        }
    }

    static func isDirectory(_ url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
           let isDirectory = values.isDirectory {
            return isDirectory
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            return isDir.boolValue
        }
        // Existiert nicht (mehr): `hasDirectoryPath` ist der letzte Hinweis
        // einer URL, die als Ordner gedacht war.
        return url.hasDirectoryPath
    }

    private static func deduplicated(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let key = url.standardizedFileURL.path
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }
}
