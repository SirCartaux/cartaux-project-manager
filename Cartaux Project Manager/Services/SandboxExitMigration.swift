//
//  SandboxExitMigration.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30: Einmalige Umstellung, weil die App-Sandbox abgeschaltet
//  wurde (siehe `FinderSidebarService` – ohne Sandbox darf die App in die
//  Favoriten der Finder-Seitenleiste schreiben, mit Sandbox nicht).
//

import Foundation

/// Holt die Daten der App aus dem Sandbox-Container in die normalen
/// Benutzerordner – EINMALIG, beim ersten Start nach dem Umbau.
///
/// ⚠️ WARUM DAS NÖTIG IST:
/// Die Sandbox hat zwei Dinge umgebogen, ohne dass es im Programm sichtbar
/// war:
///  * `Documents` und `Application Support` lagen im App-Container
///    (`~/Library/Containers/<Bundle-ID>/Data/...`) statt im echten
///    Benutzerordner.
///  * `UserDefaults` (und damit ALLE Einstellungen UND die gespeicherten
///    Zugriffsrechte auf Projekt- und Medienordner) lag in einer anderen
///    Datei.
/// Ohne diese Umstellung würde die App nach dem Umbau mit einer LEEREN
/// Datenbank starten und ohne Zugriff auf Projekt-/Medienordner – von außen
/// sähe das aus, als wären alle Kunden und Projekte verschwunden.
///
/// ⚠️ ES WIRD KOPIERT, NICHT VERSCHOBEN. Das Original bleibt im Container
/// liegen, als Sicherung. Wer aufräumen will, kann
/// `~/Library/Containers/Laise-Moat.Cartaux-Project-Manager` später löschen.
///
/// ⚠️ AUSGEFÜHRT WIRD DAS ÜBER `completed`: Der Wert wird beim ersten
/// Zugriff berechnet, und der erste Zugriff passiert in
/// `AppStorageLocations.databaseRootURL` bzw. in `BookmarkService.init` –
/// also VOR jedem Datenbank- oder Lesezeichen-Zugriff. Deshalb genügt es,
/// dort `_ = SandboxExitMigration.completed` zu lesen; im App-Start muss
/// nichts eingehängt werden.
enum SandboxExitMigration {

    /// Läuft genau einmal pro Programmstart, beim ersten Zugriff.
    static let completed: Bool = perform()

    private static let flagKey = "didMoveDataOutOfSandboxContainer"

    /// Die Ordner, die diese App im Application-Support-Verzeichnis führt.
    /// Bewusst eine feste Liste: Der Ordner enthält auch Systemkram
    /// (WebKit, CrashReporter, iCloud …), der hier nichts zu suchen hat.
    private static let appSupportFolderNames = [
        "ClientIcons",
        "PinboardAssets",
        "PinboardDefaultBackground",
        "AddressBook"
    ]

    /// Einzelne Dateien aus dem Documents-Ordner des Containers.
    private static let documentFileNames = [
        "clients_data.json",
        "clients_data.legacy-backup.json"
    ]

    @discardableResult
    private static func perform() -> Bool {
        let defaults = UserDefaults.standard

        // Schon erledigt (oder nie nötig gewesen)?
        guard !defaults.bool(forKey: flagKey) else { return true }

        // Läuft die App NOCH in der Sandbox, gibt es nichts zu tun – und
        // vor allem darf nichts angefasst werden. Das ist der Fall, wenn
        // jemand die Sandbox später wieder einschaltet.
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil else {
            return true
        }

        guard let bundleID = Bundle.main.bundleIdentifier,
              let realHome = realHomeDirectoryURL() else { return false }

        let containerData = realHome
            .appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)

        // Ohne Container (frische Installation ohne Sandbox-Vorgeschichte)
        // ist nichts zu holen.
        guard FileManager.default.fileExists(atPath: containerData.path) else {
            defaults.set(true, forKey: flagKey)
            return true
        }

        var report: [String] = []

        // 1) Die Datenbank samt Sicherungen.
        copyIfMissing(
            from: containerData.appendingPathComponent("Documents/CartauxDatabase", isDirectory: true),
            to: realHome.appendingPathComponent("Documents/CartauxDatabase", isDirectory: true),
            report: &report
        )

        // 2) Die einzelnen Dateien daneben (alte Einzeldatei-Datenbank).
        for name in documentFileNames {
            copyIfMissing(
                from: containerData.appendingPathComponent("Documents/\(name)"),
                to: realHome.appendingPathComponent("Documents/\(name)"),
                report: &report
            )
        }

        // 3) Die eigenen Ordner in Application Support (Kunden-Icons,
        //    Pinnwand-Bilder, Standardhintergrund, Adressbuch).
        for name in appSupportFolderNames {
            copyIfMissing(
                from: containerData
                    .appendingPathComponent("Library/Application Support", isDirectory: true)
                    .appendingPathComponent(name, isDirectory: true),
                to: realHome
                    .appendingPathComponent("Library/Application Support", isDirectory: true)
                    .appendingPathComponent(name, isDirectory: true),
                report: &report
            )
        }

        // 4) Die Einstellungen – hier stecken auch die Zugriffsrechte auf
        //    Projekt- und Medienordner. Absichtlich über `UserDefaults` und
        //    nicht per Dateikopie: Eine direkt geschriebene Datei würde von
        //    der Einstellungsverwaltung des Systems nicht bemerkt.
        let preferenceCount = importPreferences(
            from: containerData
                .appendingPathComponent("Library/Preferences", isDirectory: true)
                .appendingPathComponent("\(bundleID).plist"),
            into: defaults
        )
        if preferenceCount > 0 {
            report.append("Einstellungen: \(preferenceCount) Werte übernommen (inkl. Zugriffsrechte)")
        }

        defaults.set(true, forKey: flagKey)
        writeReport(report, to: realHome)
        return true
    }

    /// Kopiert einen Ordner oder eine Datei, sofern das Ziel noch nicht
    /// existiert. Vorhandenes wird NIE überschrieben – das Ziel ist der
    /// Arbeitsstand der App.
    private static func copyIfMissing(from source: URL, to destination: URL, report: inout [String]) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path) else { return }
        guard !fileManager.fileExists(atPath: destination.path) else {
            report.append("übersprungen (Ziel vorhanden): \(destination.lastPathComponent)")
            return
        }
        do {
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: source, to: destination)
            report.append("übernommen: \(source.lastPathComponent)")
        } catch {
            report.append("FEHLER bei \(source.lastPathComponent): \(error.localizedDescription)")
            print("SandboxExitMigration: \(source.lastPathComponent) ließ sich nicht kopieren – \(error)")
        }
    }

    /// Holt die Werte aus einer alten Einstellungsdatei in die aktuellen
    /// Einstellungen. Vorhandene Werte bleiben stehen (sie sind neuer).
    private static func importPreferences(from url: URL, into defaults: UserDefaults) -> Int {
        guard let raw = NSDictionary(contentsOf: url) as? [String: Any] else { return 0 }
        var imported = 0
        for (key, value) in raw where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            imported += 1
        }
        return imported
    }

    /// Der ECHTE Benutzerordner – auch aus einer sandboxed App heraus.
    /// `NSHomeDirectory()` würde in der Sandbox den Container liefern.
    private static func realHomeDirectoryURL() -> URL? {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    }

    /// Schreibt mit, was passiert ist. Absichtlich in `~/Library/Logs`, weil
    /// das Protokoll auch für den Nutzer auffindbar sein soll – es geht hier
    /// um seine Daten.
    private static func writeReport(_ lines: [String], to realHome: URL) {
        let folder = realHome.appendingPathComponent("Library/Logs", isDirectory: true)
        let file = folder.appendingPathComponent("CartauxDatenumzug.log")
        let text = """
        Datenumzug aus dem Sandbox-Container (einmalig)
        Datum: \(Date())
        Ziel: echte Benutzerordner (~/Documents, ~/Library/Application Support)
        Original bleibt erhalten in: ~/Library/Containers/\(Bundle.main.bundleIdentifier ?? "?")

        \(lines.isEmpty ? "Nichts zu tun." : lines.joined(separator: "\n"))
        """
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
        print("SandboxExitMigration: \(lines.count) Einträge – Protokoll unter \(file.path)")
    }
}
