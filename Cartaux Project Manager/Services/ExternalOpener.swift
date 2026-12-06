import AppKit

/// Öffnet Dateien, Ordner und Programme mit anderen Programmen – **ohne den
/// MainActor zu blockieren**.
///
/// ⚠️ WARUM ES DIESEN DIENST GIBT (2026-10-02): `NSWorkspace.shared.open(_:)`
/// ist SYNCHRON. Der Aufruf kehrt erst zurück, wenn LaunchServices das
/// Zielprogramm gestartet hat – bei Premiere Pro, After Effects oder einem
/// frisch startenden Player sind das Sekunden. Aus einem MainActor-Kontext
/// heraus stand die Oberfläche so lange still (Klicks, Mausrad, Animationen):
/// genau das gemeldete „es ruckelt, bis das andere Programm offen ist".
///
/// Die asynchronen Varianten mit `NSWorkspace.OpenConfiguration` erledigen den
/// Start außerhalb des Hauptthreads und melden erst hinterher zurück.
///
/// Bewusst ein reiner Namensraum (`enum`, analog zu `WaveformGenerator`) – die
/// Rufe kommen aus Ansichten, Diensten und Managern, und keiner davon soll
/// wissen müssen, wie ein Programm gestartet wird.
enum ExternalOpener {

    /// Öffnet `url` mit dem Standardprogramm (bzw. mit dem Programm, dem das
    /// Dokument gehört) und holt es nach vorn.
    ///
    /// Ein Fehlschlag wird NICHT still verschluckt: Er meldet sich über den
    /// Signalton – dieselbe Rückmeldung wie überall sonst in der App,
    /// abschaltbar über die Einstellungen (siehe `AppFeedback.errorBeep`).
    ///
    /// - `scopeURL`: Läuft die Datei über ein Security-Scoped-Bookmark (z.B.
    ///   der Media-Ordner), muss dessen Scope SO LANGE offen bleiben, bis der
    ///   Auftrag erledigt ist. Beim synchronen `open(_:)` fiel das mit dem
    ///   Aufruf zusammen – jetzt wird er hier gehalten und im Rückruf wieder
    ///   abgegeben. Die App läuft zwar ohne Sandbox (siehe
    ///   `SandboxExitMigration`), aber eine wieder eingeschaltete Sandbox würde
    ///   sonst genau hier auf eine geschlossene Tür treffen.
    static func open(_ url: URL, holdingScopeOf scopeURL: URL? = nil) {
        let configuration = NSWorkspace.OpenConfiguration()
        // Wie beim synchronen `open(_:)`: Das Zielprogramm kommt nach vorn.
        configuration.activates = true
        // ⚠️ `false`: Eine Datei aus diesem Programm heraus zu öffnen ist keine
        // „zuletzt verwendet“-Angabe für die System-Menüs. Dafür passiert es hier
        // zu oft (jedes Kontextmenü, jede Vorschau) – die Liste wäre binnen
        // Minuten unbrauchbar.
        configuration.addsToRecentItems = false

        // ⚠️ Der Rückruf kann auf einem beliebigen Thread eintreffen – deshalb
        // der Sprung auf den MainActor für die Rückmeldung.
        let scopeAccess = scopeURL?.startAccessingSecurityScopedResource() ?? false
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            Task { @MainActor in
                if let scopeURL, scopeAccess { scopeURL.stopAccessingSecurityScopedResource() }
                guard let error else { return }
                print("Öffnen fehlgeschlagen (\(url.lastPathComponent)): \(error.localizedDescription)")
                AppFeedback.errorBeep()
            }
        }
    }

    /// „Im Finder zeigen“ – ebenfalls außerhalb des Hauptthreads.
    ///
    /// ⚠️ HIER GIBT ES KEINE ASYNCHRONE ENTSPRECHUNG: `activateFileViewerSelecting`
    /// ist der einzige Weg zu „zeigen UND die Datei markieren“, und er ist
    /// synchron – er kehrt erst zurück, wenn der Finder das Fenster geöffnet hat
    /// (und der Finder wird dabei gestartet, wenn er noch nicht läuft). Der
    /// Aufruf selbst schickt lediglich ein Apple-Ereignis an den Finder, deshalb
    /// wird er hier aus dem Hauptthread herausgegeben.
    ///
    /// Die Alternative wäre ein sichtbarer Hänger von mehreren Sekunden beim
    /// ersten „Im Finder zeigen“ nach einem Neustart – das ist der schlechtere
    /// Tausch.
    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}
