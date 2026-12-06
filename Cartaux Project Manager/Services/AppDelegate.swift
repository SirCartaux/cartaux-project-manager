import AppKit

/// NEU: Sorgt dafür, dass beim Beenden der App ein eventuell noch
/// ausstehender (debounced) Speichervorgang IMMER abgeschlossen wird,
/// bevor der Prozess tatsächlich terminiert.
///
/// Hintergrund: Seit der Umstellung auf debounced/im-Hintergrund
/// speichern (siehe ProjectDatabaseStore.swift) liegt zwischen einer
/// Änderung und dem tatsächlichen Schreiben auf die Platte ein kurzes
/// Zeitfenster (0.5s). Beendet man die App genau in diesem Fenster
/// (z.B. ⌘Q direkt nach einer Umbenennung), würde ohne diese
/// Absicherung die letzte Änderung verloren gehen. `applicationShouldTerminate`
/// wird von macOS VOR dem eigentlichen Beenden aufgerufen und kann das
/// Beenden aktiv verzögern (`.terminateLater`), bis wir per
/// `NSApp.reply(toApplicationShouldTerminate:)` grünes Licht geben.
///
/// GEÄNDERT (Einstellungen-Ausbau): Beim Beenden passiert jetzt mehr als nur
/// das Speichern – es kommen die Dinge dazu, die ausdrücklich ans
/// Programmende gebunden sind: das Anhalten laufender Timer (siehe
/// `TimerSettings.pauseRunningTimersOnQuit`), die automatische Sicherung
/// (siehe `DatabaseSettings.autoBackupOnQuit`) und das sichere Ablegen der
/// Einstellungen selbst. Die REIHENFOLGE ist dabei entscheidend und unten
/// ausführlich begründet.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Wird von `CartauxProjectManagerApp` unmittelbar nach dem Start
    /// gesetzt (siehe `.onAppear` in dessen `body`), da sich `@State`-Werte
    /// aus der App-Struct nicht zuverlässig direkt im Adaptor-Init
    /// zuweisen lassen.
    var projectManager: ProjectManager?
    // NEU (Bibliothek-Feature): Analog zu `projectManager` oben – auch die
    // Bibliothek (Musik/Soundeffekte/Medien) speichert debounced und muss
    // beim Beenden genauso zwangsweise geflusht werden, sonst könnte ein
    // Import oder eine Metadaten-Änderung kurz vor ⌘Q verloren gehen.
    var mediaLibraryManager: MediaLibraryManager?

    /// NEU (Menüleisten-Timer, 2026-10-02): Der rote Punkt oben rechts samt
    /// Menü. Lebt hier, weil der AppDelegate die App überdauert und weil der
    /// `projectManager` hier ohnehin schon bekannt ist.
    private var menuBarTimer: MenuBarTimerController?

    /// Hängt den Menüleisten-Punkt an. Wird von `CartauxProjectManagerApp`
    /// gerufen, sobald der `projectManager` bereitsteht.
    func startMenuBarTimer() {
        guard menuBarTimer == nil, let projectManager else { return }
        let controller = MenuBarTimerController()
        controller.start(with: projectManager)
        menuBarTimer = controller
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // GEÄNDERT: Vorher `guard let projectManager else { return .terminateNow }`.
        // Jetzt genügt es, wenn IRGENDEINER der beiden Manager gesetzt ist –
        // ansonsten würde ein fehlender `projectManager` (sollte praktisch
        // nie vorkommen) den Flush der Bibliothek fälschlich komplett
        // überspringen.
        guard projectManager != nil || mediaLibraryManager != nil else {
            // Selbst ohne Manager gibt es noch die Einstellungen
            // abzuschließen – deshalb hier nicht einfach sofort beenden.
            AppSettingsStore.shared.flush()
            return .terminateNow
        }

        Task {
            await MainActor.run {
                self.pauseRunningTimersOnQuit()
                self.createAutomaticBackupOnQuit()
            }
            // Der eigentliche Abschluss der (verzögerten) Speichervorgänge –
            // unverändert gegenüber vorher, nur eben NACH den beiden
            // Schritten oben: Das Anhalten der Timer verändert das Modell
            // noch, und die Sicherung soll den vollständigen Endzustand
            // enthalten.
            if let projectManager {
                await projectManager.flushPendingChangesBeforeQuit()
            }
            if let mediaLibraryManager {
                await mediaLibraryManager.flushPendingChangesBeforeQuit()
            }
            // NEU: Auch die Einstellungen (und die zuletzt geöffnete
            // Auswahl) sofort schreiben – sie werden verzögert gespeichert,
            // und ein Fenster, das unmittelbar vor ⌘Q noch verstellt wurde,
            // würde sonst auf den alten Stand zurückfallen.
            AppSettingsStore.shared.flush()
            await MainActor.run {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }

        return .terminateLater
    }

    /// NEU (Einstellungen-Ausbau): Beim Beenden laufende Timer anhalten
    /// (siehe `TimerSettings.pauseRunningTimersOnQuit`).
    ///
    /// WARUM ÜBERHAUPT: Ein laufender Timer rechnet über `timerRunningSince`
    /// bis "jetzt" – nach einem Neustart würde er also die komplette
    /// Zwischenzeit mitzählen, in der die App gar nicht lief (Nacht, Urlaub,
    /// eine Woche). Das entstehende Set wäre unbrauchbar groß, und der
    /// Fehler fiele erst nach dem nächsten Start auf.
    @MainActor
    private func pauseRunningTimersOnQuit() {
        guard AppSettingsStore.shared.data.timer.pauseRunningTimersOnQuit,
              let projectManager else { return }
        projectManager.pauseAllRunningTimers()
    }

    /// NEU (Einstellungen-Ausbau): Automatische Sicherung beim Beenden
    /// (siehe `DatabaseSettings.autoBackupOnQuit`).
    ///
    /// Bewusst in einem `do`/`catch`: Ein Fehler dabei (z.B. eine volle
    /// Festplatte) darf das Beenden NICHT verhindern. Die eigentlichen Daten
    /// werden ohnehin gleich gespeichert.
    @MainActor
    private func createAutomaticBackupOnQuit() {
        let settings = AppSettingsStore.shared
        guard settings.data.database.autoBackupOnQuit, let projectManager,
              projectManager.isDataReady, mediaLibraryManager?.isDataReady == true else { return }
        do {
            try DatabaseBackupService.createBackup(
                projectManager: projectManager,
                mediaLibrary: settings.data.database.includeLibraryInExport ? mediaLibraryManager?.library : nil
            )
            settings.data.database.lastAutoBackupDate = Date()
            DatabaseBackupService.pruneBackups(keeping: settings.data.database.autoBackupKeepCount)
        } catch {
            print("⚠️ Automatische Sicherung beim Beenden fehlgeschlagen: \(error)")
        }
    }
}
