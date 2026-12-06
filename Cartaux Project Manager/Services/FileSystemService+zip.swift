import Foundation

// MARK: - ZIP-Feature: Packen/Entpacken im Projektordner

/// NEU (ZIP-Feature): Bewusst als eigene Datei-Extension statt mitten in
/// die (schon 43 KB große) `FileSystemService.swift` hinein – beide
/// Funktionen hier sind das einzige, was das ZIP-Feature vom Dateisystem
/// braucht, und sie folgen exakt dem Security-Scope-Muster von
/// `moveAssetFile`/`copyAssetFile` (siehe dort): `startAccessing...` auf
/// dem Overall Folder, Freigabe per `defer`.
extension FileSystemService {

    /// Packt `entries` in `fileName` (inkl. ".zip") IM Projektordner von
    /// `clientName`/`projectName`.
    ///
    /// Läuft SYNCHRON und potenziell minutenlang – der Aufrufer MUSS das
    /// auf einem Hintergrund-Thread tun (siehe
    /// `ProjectManager.createZipAsset`). Bei jedem Fehler räumt
    /// `ZipArchiveWriter` die halbfertige Datei selbst weg.
    ///
    /// GEÄNDERT: Wirft jetzt den konkreten `ZipArchiveError`, statt nur
    /// `false` zu melden – nur so kann die Oberfläche dem Nutzer sagen, WAS
    /// schiefgelaufen ist (siehe `ProjectManager.zipFailureMessage`).
    func createZipArchive(
        clientName: String,
        projectName: String,
        fileName: String,
        entries: [ZipEntrySource],
        progress: (Double) -> Void,
        isCancelled: () -> Bool = { false }
    ) throws {
        guard let overallURL = BookmarkService.shared.overallFolderURL else {
            throw ZipArchiveError.folderUnavailable
        }
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }

        guard let folderURL = projectFolderURL(clientName: clientName, projectName: projectName) else {
            throw ZipArchiveError.folderUnavailable
        }

        let destinationURL = folderURL.appendingPathComponent(fileName)

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        } catch {
            throw ZipArchiveError.writeFailed(underlying: error)
        }

        try ZipArchiveWriter.write(
            entries: entries,
            to: destinationURL,
            progress: progress,
            isCancelled: isCancelled
        )
    }

    /// Entpackt `fileName` aus dem Projektordner.
    ///
    /// Die entpackten Dateien landen – wie ALLE Assets dieser App – FLACH
    /// im Projektordner; die Ordnerstruktur der App ist rein virtuell
    /// (siehe die Kommentare bei `allFilePathOrURLsRecursively` in
    /// ProjectManager.swift). Namenskollisionen löst `uniqueFileName(...)`
    /// nach Finder-Muster (" (2)", " (3)", …).
    ///
    /// Rückgabe: pro Archiv-Eintrag ein Paar aus dem (gehärteten)
    /// Archivpfad und dem tatsächlich geschriebenen, flachen Dateinamen.
    /// Ein leerer `physicalFileName` bedeutet "reiner Ordner-Eintrag" –
    /// daraus baut `ProjectManager.unzipAsset` die virtuellen Ordner.
    ///
    /// GEÄNDERT: Wirft jetzt den konkreten `ZipArchiveError` (statt `nil`),
    /// damit die Oberfläche eine aussagekräftige Warnung anzeigen kann.
    /// Bereits geschriebene Dateien wurden im Fehlerfall wieder entfernt.
    func extractZipArchive(
        clientName: String,
        projectName: String,
        fileName: String,
        progress: (Double) -> Void,
        isCancelled: () -> Bool = { false }
    ) throws -> [(archivePath: String, physicalFileName: String)] {
        guard let overallURL = BookmarkService.shared.overallFolderURL else {
            throw ZipArchiveError.folderUnavailable
        }
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }

        guard let folderURL = projectFolderURL(clientName: clientName, projectName: projectName) else {
            throw ZipArchiveError.folderUnavailable
        }

        let archiveURL = folderURL.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: archiveURL.path) else {
            throw ZipArchiveError.unreadableSource(archiveURL)
        }

        var results: [(archivePath: String, physicalFileName: String)] = []
        var writtenURLs: [URL] = []
        // Innerhalb EINES Entpackvorgangs reicht `uniqueFileName` (prüft nur
        // die Platte) nicht aus: Die zweite "Logo.png" desselben Archivs
        // würde denselben freien Namen bekommen, weil die erste zu diesem
        // Zeitpunkt zwar schon existiert – aber nur, wenn sie bereits
        // geschrieben wurde. Da wir streamend schreiben, ist sie das
        // tatsächlich; dieses Set ist die zusätzliche Absicherung gegen
        // Race-Effekte und leere Dateien.
        var reservedNames = Set<String>()

        do {
            try ZipArchiveReader.extract(
                at: archiveURL,
                progress: progress,
                isCancelled: isCancelled,
                destinationForEntry: { [weak self] entryPath, isDirectory in
                    guard let self, !isDirectory else { return nil }

                    var candidate = self.uniqueFileName(
                        (entryPath as NSString).lastPathComponent,
                        inProjectFolder: clientName,
                        projectName: projectName
                    )
                    if reservedNames.contains(candidate) {
                        let base = (candidate as NSString).deletingPathExtension
                        let ext = (candidate as NSString).pathExtension
                        var counter = 2
                        var next = candidate
                        while reservedNames.contains(next)
                            || FileManager.default.fileExists(atPath: folderURL.appendingPathComponent(next).path) {
                            next = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                            counter += 1
                        }
                        candidate = next
                    }
                    reservedNames.insert(candidate)
                    return folderURL.appendingPathComponent(candidate)
                },
                didExtract: { entryPath, _, destination in
                    if let destination { writtenURLs.append(destination) }
                    results.append((entryPath, destination?.lastPathComponent ?? ""))
                }
            )
            return results
        } catch {
            // Nichts Halbfertiges zurücklassen: alle bereits geschriebenen
            // Dateien wieder entfernen, dann den ORIGINAL-Fehler weiterreichen
            // (nicht in einen generischen umwandeln), damit die Oberfläche
            // eine präzise Meldung zeigen kann.
            for url in writtenURLs {
                try? FileManager.default.removeItem(at: url)
            }
            throw (error as? ZipArchiveError) ?? ZipArchiveError.unreadableSource(archiveURL)
        }
    }
}
