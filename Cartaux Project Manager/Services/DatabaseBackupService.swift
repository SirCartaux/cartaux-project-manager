import Foundation

/// NEU (Einstellungen-Ausbau): Verwaltung der automatischen Sicherungen.
///
/// WARUM ÜBERHAUPT: Die Datenbank besteht aus reinem JSON – alle Kunden,
/// Projekte, Assets, Rechnungen und die Bibliothek sind Text, keine
/// Bild- oder Videodateien (die liegen weiterhin in ihren Ordnern). Eine
/// Sicherung ist deshalb nur wenige Kilobyte groß und in Millisekunden
/// geschrieben. Gemessen an diesem Aufwand ist der Nutzen groß: Der
/// gefährlichste Vorgang in dieser App ist der Import einer Sicherung, denn
/// er ERSETZT die komplette Datenbank. Ohne eine automatische Sicherung
/// wäre ein versehentlicher Import unwiederbringlich.
///
/// WO: `CartauxDatabase/Backups/` – also im selben Ordner wie die Datenbank
/// selbst. Das hat einen bewussten Nachteil (eine gelöschte Datenbank
/// nimmt die Sicherungen mit) und einen ebenso bewussten Vorteil: Die
/// Sicherungen liegen in der Sandbox der App und geraten nicht mit
/// iCloud-Synchronisation oder einem anderen Sicherungsprogramm in
/// Konflikt. Für die Sicherung gegen einen Festplattenausfall ist weiterhin
/// „Datenbank exportieren" an einen selbst gewählten Ort gedacht.
enum DatabaseBackupService {

    static var backupsFolderURL: URL {
        AppStorageLocations.databaseRootURL.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Legt eine vollständige Sicherung an und gibt deren Pfad zurück.
    ///
    /// Läuft bewusst synchron: Der Aufruf passiert beim Beenden der App
    /// (siehe `AppDelegate`) und in einem Knopfdruck. Ein asynchroner
    /// Schreibvorgang könnte beim Beenden schlicht nicht mehr fertig
    /// werden – genau der Moment, in dem die Sicherung aber stattfinden
    /// soll. Dass das vertretbar ist, liegt an der Größe: Die Datenbank
    /// ist reines JSON ohne Dateiinhalte, also wenige Kilobyte.
    @discardableResult
    static func createBackup(projectManager: ProjectManager, mediaLibrary: MediaLibrary?) throws -> URL {
        try FileManager.default.createDirectory(at: backupsFolderURL, withIntermediateDirectories: true)
        let url = backupsFolderURL.appendingPathComponent(backupFileName())
        try projectManager.exportDatabase(mediaLibrary: mediaLibrary, to: url)
        return url
    }

    /// Vorhandene Sicherungen, neueste zuerst. Sortiert wird über den
    /// Dateinamen, der mit einem Zeitstempel beginnt (siehe
    /// `backupFileName(for:)`) – das ist robust gegen ein versehentlich
    /// verändertes Änderungsdatum der Datei.
    static func existingBackups() -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: backupsFolderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Dateiname mit Zeitstempel: `cartaux-2026-09-28-1834.json`.
    ///
    /// Bewusst kein Datum mit Doppelpunkten oder Leerzeichen – der Name
    /// soll in jedem Finder, Terminal und jeder Backup-Software
    /// funktionieren.
    static func backupFileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "cartaux-\(formatter.string(from: date)).json"
    }

    /// Löscht alles, was über `keeping` Sicherungen hinausgeht. Wird nach
    /// jeder neuen Sicherung aufgerufen.
    ///
    /// `keeping` wird nach unten auf 1 begrenzt: Eine Obergrenze von 0
    /// würde jede Sicherung sofort wieder löschen – die Funktion wäre dann
    /// nicht nur nutzlos, sondern würde auch noch Zeit kosten.
    static func pruneBackups(keeping: Int) {
        let limit = max(1, keeping)
        let backups = existingBackups()
        guard backups.count > limit else { return }
        for url in backups.dropFirst(limit) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func deleteBackup(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Gesamtgröße des Datenbank-Ordners OHNE die Sicherungen – die
    /// Sicherungen sind eine Folge der Datenbank, nicht ihr Inhalt, und
    /// würden die Anzeige mit jeder Sicherung größer werden lassen.
    static func databaseSizeBytes() -> Int64 {
        let root = AppStorageLocations.databaseRootURL
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            // Der Backups-Ordner wird beim Durchlaufen übersprungen.
            if url.lastPathComponent == backupsFolderURL.lastPathComponent,
               url.deletingLastPathComponent() == root {
                enumerator.skipDescendants()
                continue
            }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard !isDirectory else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }

    static func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter.string(fromByteCount: bytes)
    }

    static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
