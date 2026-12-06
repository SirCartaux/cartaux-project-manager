import Foundation

/// NEU: Zentrale Konstante für den Wurzelordner der aufgeteilten Datenbank
/// (`clients/<uuid>.json` + `manifest.json`, siehe `ProjectDatabaseStore`).
/// `InvoiceSettingsStore` legt seine `invoice_settings.json` bewusst im
/// SELBEN Ordner ab (siehe Feature-Plan, Abschnitt 3.3) – vorher stand der
/// Pfad an zwei Stellen unabhängig voneinander hardcodiert, was leicht
/// hätte auseinanderlaufen können (z.B. wenn nur einer der beiden Orte bei
/// einem künftigen Refactor angepasst wird).
enum AppStorageLocations {
    static var databaseRootURL: URL {
        // WICHTIG (2026-09-30): Diese Zeile ist auch der Auslöser des
        // einmaligen Datenumzugs. Sie wird VOR dem ersten Datenbankzugriff
        // gelesen, und `SandboxExitMigration.completed` macht dabei aus dem
        // App-Container das, was der Nutzer erwartet. Siehe dort.
        _ = SandboxExitMigration.completed
        return FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CartauxDatabase", isDirectory: true)
    }
}
