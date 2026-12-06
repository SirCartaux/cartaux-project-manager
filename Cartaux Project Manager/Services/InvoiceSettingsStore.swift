import Foundation

/// NEU: Persistenz für die Rechnungssteller-Stammdaten, gespeicherten
/// Zahlungsmethoden und Rechnungsnummern-Zähler. Analog zu
/// `BookmarkService`: Singleton, synchron, KEIN eigener `actor` wie
/// `ProjectDatabaseStore` – Änderungen hier sind selten und klein (ein
/// Settings-Formular, kein laufend mutierter Datenbaum), ein Actor-Hop
/// samt Debouncing würde hier nur unnötige Komplexität hinzufügen.
final class InvoiceSettingsStore {
    static let shared = InvoiceSettingsStore()

    // NEU: Liegt bewusst im selben Ordner wie `manifest.json`
    // (`ProjectDatabaseStore`), siehe `AppStorageLocations`.
    private var fileURL: URL {
        AppStorageLocations.databaseRootURL
            .appendingPathComponent("invoice_settings.json")
    }

    private init() {}

    func load() -> InvoiceSettingsFile {
        guard let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(InvoiceSettingsFile.self, from: data)
        else { return InvoiceSettingsFile() }
        return file
    }

    func save(_ file: InvoiceSettingsFile) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(file)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            print("⚠️ Fehler beim Speichern der Rechnungs-Einstellungen: \(error)")
        }
    }
}
