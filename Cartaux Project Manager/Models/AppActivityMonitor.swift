import AppKit
import CoreGraphics
import Foundation

/// NEU (Phase 5): Automatik-Erkennung für den Projekt-Timer. Startet den
/// Timer automatisch, sobald eine der beobachteten Kreativ-/Browser-Apps
/// aktiv wird, und pausiert ihn wieder, sobald entweder eine
/// Nicht-Whitelist-App aktiv wird ODER das System für längere Zeit
/// (`idlePauseThreshold`) keine Maus-/Tastatureingabe registriert – aber
/// jeweils nur, solange `Project.effectiveTimerAutomaticEnabled == true`
/// ist (siehe Kontextmenü-Schalter in `ProjectTimerView`).
///
/// SCOPE: Läuft bewusst NUR, solange die zugehörige `ProjectDetailView`
/// tatsächlich sichtbar ist (`start()`/`stop()` in deren
/// `.onAppear`/`.onDisappear`, siehe dort). Die App zeigt ohnehin immer nur
/// eine Detailansicht gleichzeitig an – dadurch ist zu jedem Zeitpunkt
/// eindeutig, für welches Projekt die Automatik gerade aktiv ist, ganz ohne
/// zusätzliche Verwaltung mehrerer gleichzeitig laufender Monitore.
///
/// Hält bewusst nur die IDs von Kunde/Projekt (nicht die beim Erzeugen
/// übergebenen Struct-Werte selbst) und liest bei JEDER Aktion den
/// aktuellen Stand live aus `ProjectManager.clients` nach (siehe
/// `currentClientAndProject`) – exakt dasselbe Bugfix-Muster wie
/// `getCurrentProject()`/`currentClient` in `ProjectDetailView`: Läuft die
/// Automatik z.B. seit Minuten und wird der Timer währenddessen manuell
/// pausiert/der Automatik-Schalter umgestellt, soll der nächste
/// App-Wechsel/Idle-Check den WIRKLICH aktuellen Stand sehen, nicht eine
/// veraltete Kopie von damals.
@MainActor
final class AppActivityMonitor {

    // NEU: Bundle-IDs der Apps, deren Aktivwerden automatisch den Timer
    // startet. Vor dem produktiven Einsatz einmal live verifizieren (z.B.
    // `NSWorkspace.shared.frontmostApplication?.bundleIdentifier` in der
    // Konsole, während die jeweilige App aktiv ist) – Adobe ändert
    // Bundle-IDs gelegentlich zwischen Versionen.
    //
    // GEÄNDERT (Einstellungen-Ausbau): Die Liste steht nicht mehr hier im
    // Quelltext, sondern in den Einstellungen (siehe
    // `TimerSettings.watchedApps`) – inklusive einzeln abschaltbarer
    // Einträge. Grund: Genau die oben genannte Änderung der Bundle-IDs
    // durch Adobe war bisher eine Änderung, für die man auf ein
    // Programm-Update warten musste.
    private static var whitelistBundleIDs: Set<String> {
        AppSettingsStore.shared.enabledWatchedBundleIDs
    }

    /// Steht die aktive App auf der Liste der beobachteten Programme?
    ///
    /// ⚠️ BUGFIX (2026-10-02): Vorher wurde EXAKT verglichen (`whitelistBundleIDs.
    /// contains(bundleID)`). Adobe hängt an die Bundle-ID aber die
    /// Jahresversion an – installiert ist z.B. `com.adobe.PremierePro.26`
    /// (Premiere Pro 2026), in der Liste steht `com.adobe.PremierePro`. Der
    /// Vergleich traf damit NICHTS, und die Automatik startete nie – ohne dass
    /// irgendwo sichtbar war, worauf gewartet wird. Dasselbe bei After Effects
    /// 2026: `com.adobe.AfterEffects.application`.
    ///
    /// Verglichen wird deshalb: gleich ODER mit einem Punkt dahinter
    /// fortgesetzt (`com.adobe.PremierePro` → `com.adobe.PremierePro.26` ✓).
    /// Groß-/Kleinschreibung spielt dabei keine Rolle – Bundle-IDs sind laut
    /// Apple case-insensitive.
    ///
    /// `internal` und nicht `private`, damit die Einstellungen dieselbe Regel
    /// benutzen können (siehe `TimerSettingsSection`): Es soll NUR EINE Stelle
    /// geben, die entscheidet, was als „beobachtet“ gilt.
    ///
    /// ⚠️ GEÄNDERT (2026-10-03): Diese Funktion beantwortet NUR noch „steht das
    /// Programm auf der Liste?“ Ob daraus ein START werden darf, ist eine
    /// ZWEITE Frage – siehe `startsTimer(_:)` und `keepsTimerRunning(_:)`.
    ///
    /// Vorher stand hier ein Verbot für das eigene Programm (samt Aufräumen der
    /// Liste). Das war zu grob: Der Nutzer hat den Projektverwalter ABSICHTLICH
    /// in die Liste aufgenommen, damit ein laufender Timer NICHT anhält, wenn er
    /// zwischen Premiere Pro und dem Verwalter hin und her wechselt (gemeldet
    /// 2026-10-03). Das ANHALTEN war also die falsche Reaktion – das STARTEN
    /// bleibt verboten.
    static func matchesWatchedApp(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        let active = bundleID.lowercased()
        return whitelistBundleIDs.contains { entry in
            let wanted = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !wanted.isEmpty else { return false }
            return active == wanted || active.hasPrefix(wanted + ".")
        }
    }

    /// Ist das die App selbst (der Projektverwalter)?
    static func isOwnApp(_ bundleID: String?) -> Bool {
        guard let bundleID, let own = Bundle.main.bundleIdentifier else { return false }
        return own.caseInsensitiveCompare(bundleID) == .orderedSame
    }

    /// Darf dieses Programm den Timer STARTEN?
    ///
    /// ⚠️ NEIN für das EIGENE Programm – das war der gemeldete Fehler vom
    /// 2026-10-03: Beim Öffnen eines Projekts (und beim Programmstart, wo das
    /// zuletzt offene Projekt wiederhergestellt wird) ist der Projektverwalter
    /// selbst im Vordergrund, und die Automatik hat daraus „ein beobachtetes
    /// Programm arbeitet“ und einen frisch gestarteten Timer gemacht.
    static func startsTimer(_ bundleID: String?) -> Bool {
        !isOwnApp(bundleID) && matchesWatchedApp(bundleID)
    }

    /// Hält dieses Programm einen LAUFENDEN Timer am Laufen (verhindert also
    /// die Karenz-Pause)?
    ///
    /// Hier zählt der Projektverwalter SEHR WOHL mit: Wer hier Assets
    /// einsortiert, Zeiten prüft oder Rechnungen schreibt, arbeitet am Projekt.
    /// Genau das war der Grund, aus dem er in der Beobachtungsliste stand – die
    /// Regel gilt jetzt eingebaut, ohne dass es dafür einen Listeneintrag
    /// braucht (und ohne dass man ihn versehentlich entfernen kann).
    ///
    /// ⚠️ Das ist der Unterschied, der die beiden gemeldeten Fehler voneinander
    /// trennt: STARten darf den Timer nur ein FREMDES beobachtetes Programm,
    /// LAUFEN LASSEN darf ihn auch der Verwalter selbst.
    static func keepsTimerRunning(_ bundleID: String?) -> Bool {
        isOwnApp(bundleID) || matchesWatchedApp(bundleID)
    }

    /// Ob die Automatik überhaupt arbeiten soll (globaler Hauptschalter,
    /// siehe `TimerSettings.automaticTimersEnabled`). Bewusst NICHT gecacht:
    /// Er wird bei jedem App-Wechsel und jedem Leerlauf-Check frisch
    /// gelesen, damit ein Umschalten sofort wirkt.
    private static var isAutomaticTimerEnabled: Bool {
        AppSettingsStore.shared.data.timer.automaticTimersEnabled
    }

    // GEÄNDERT (Einstellungen-Ausbau): Schwelle und Prüfabstand sind jetzt
    // einstellbar (siehe `TimerSettings.idlePauseMinutes`/
    // `.idleCheckSeconds`) und werden deshalb bei JEDEM Durchlauf frisch
    // gelesen statt einmalig in einer Konstanten festgehalten.
    //
    // NEU (2026-10-03): `0` schaltet die Leerlauf-Erkennung AB. Gemeldeter
    // Anlass: Während einer 26-minütigen Render-/Sichtpause vor Premiere Pro
    // (nur zugeschaut, nichts angefasst) hat sie den Timer angehalten, und das
    // wirkt wie ein Fehler, wenn man die Regel nicht kennt. Praktisch wird
    // dafür `infinite` zurückgegeben – dann wird „mindestens so lange untätig“
    // nie wahr, und die Wiederaufnahme unten greift weiterhin.
    private static var idlePauseThreshold: TimeInterval {
        let minutes = AppSettingsStore.shared.data.timer.idlePauseMinutes
        return minutes <= 0 ? .infinity : TimeInterval(minutes) * 60
    }

    // Intervall zwischen zwei Leerlaufzeit-Prüfungen (Sekunden).
    private static var idleCheckIntervalSeconds: UInt64 {
        UInt64(max(5, AppSettingsStore.shared.data.timer.idleCheckSeconds))
    }

    /// NEU (Wunsch 2026-10-02): Wie lange ein Wechsel auf ein NICHT beobachtetes
    /// Programm den Timer noch NICHT anhält (Sekunden).
    ///
    /// ⚠️ WOFÜR (gemeldetes Problem): Ein Blick in den Finder, eine kurze
    /// Nachricht, der Griff zum Browser – jedes Mal endete die Sitzung und
    /// begann gleich darauf eine neue. Die Zeiterfassung zerfiel dadurch in
    /// lauter Bruchstücke. Mit dieser Karenz läuft der Timer weiter, wenn man
    /// innerhalb der Zeit zurückkommt, und das ohne Lücke.
    ///
    /// Bewusst NICHT gecacht – wie die anderen Werte hier wird sie bei jedem
    /// Wechsel frisch gelesen, damit ein Umschalten sofort wirkt.
    private static var pauseGraceSeconds: TimeInterval {
        TimeInterval(max(0, AppSettingsStore.shared.data.timer.pauseGraceSeconds))
    }

    private let clientID: UUID
    private let projectID: UUID
    private weak var projectManager: ProjectManager?

    private var activationObserver: NSObjectProtocol?
    private var idleCheckTask: Task<Void, Never>?

    /// NEU (Wunsch 2026-10-02): Die geplante Pause nach der Karenzzeit.
    ///
    /// ⚠️ SIE IST DER GANZE TRICK: Statt beim Verlassen eines beobachteten
    /// Programms sofort zu pausieren, wird die Pause nur VORGEMERKT. Kommt
    /// innerhalb der Karenz ein beobachtetes Programm (auch ein anderes) nach
    /// vorn, wird der Auftrag verworfen – die Sitzung läuft durch, statt in
    /// zwei Bruchstücke zu zerfallen.
    private var pendingPauseTask: Task<Void, Never>?

    init(client: Client, project: Project, projectManager: ProjectManager) {
        self.clientID = client.id
        self.projectID = project.id
        self.projectManager = projectManager
    }

    /// Startet die Beobachtung. Aufgerufen aus `ProjectDetailView.onAppear`.
    func start() {
        guard activationObserver == nil else { return } // bereits gestartet

        // Direkt beim Start einmal den aktuellen Zustand prüfen – befindet
        // sich bereits jetzt eine Whitelist-App im Vordergrund (z.B. weil
        // der Nutzer aus Premiere Pro heraus zurück in die App gewechselt
        // ist, um kurz etwas nachzusehen), soll der Timer nicht erst auf
        // den NÄCHSTEN App-Wechsel warten müssen.
        //
        // ⚠️ ABER NUR IN DIE RICHTUNG „PAUSIEREN" (`allowStart: false`, siehe
        // `handleActiveAppChanged`). Beim Erscheinen der Ansicht darf NICHTS
        // starten: Genau dieser Ruf hat zusammen mit dem eigenen Programm auf
        // der Beobachtungsliste dafür gesorgt, dass beim Öffnen eines Projekts
        // (und beim Programmstart, wo das zuletzt offene Projekt
        // wiederhergestellt wird) sofort ein Timer lief (gemeldet 2026-10-03).
        //
        // Verloren geht dabei nichts: Wechselt der Nutzer danach in ein
        // beobachtetes Programm, kommt dafür die Zustellungsmeldung
        // (`didActivateApplicationNotification` unten) und startet den Timer.
        handleActiveAppChanged(
            bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            allowStart: false
        )

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                self?.handleActiveAppChanged(bundleID: app?.bundleIdentifier)
            }
        }

        idleCheckTask?.cancel()
        idleCheckTask = Task { [weak self] in
            while !Task.isCancelled {
                // Das Intervall wird in JEDER Runde neu gelesen (siehe
                // `idleCheckIntervalSeconds`) – so wirkt eine Änderung in
                // den Einstellungen beim nächsten Durchlauf, ohne dass der
                // laufende Monitor neu aufgesetzt werden muss.
                try? await Task.sleep(nanoseconds: Self.idleCheckIntervalSeconds * 1_000_000_000)
                guard !Task.isCancelled else { return }
                self?.checkIdleTime()
            }
        }
    }

    /// Beendet die Beobachtung. Aufgerufen aus `ProjectDetailView.onDisappear`.
    ///
    /// WICHTIG: Pausiert bewusst NICHT automatisch den Timer beim Stoppen –
    /// verlässt der Nutzer die Detailansicht nur kurz (z.B. um in der
    /// Sidebar kurz einen anderen Kunden anzuschauen), soll ein gerade
    /// laufender Timer weiterlaufen, bis entweder manuell pausiert wird
    /// oder die Automatik das selbst erkennt (App-Wechsel/Leerlauf) –
    /// genau dafür läuft der Idle-/App-Check ja bei erneutem `start()`
    /// auch sofort wieder an.
    func stop() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        idleCheckTask?.cancel()
        idleCheckTask = nil
        // ⚠️ Eine vorgemerkte Pause gehört ebenfalls beendet: Ohne das würde
        // sie in einem Projekt nachfeuern, das gar nicht mehr angezeigt wird.
        cancelPendingPause()
    }

    // MARK: - Interne Logik

    /// - Parameter allowStart: Ob dieser Aufruf den Timer überhaupt STARTEN
    ///   darf. Der Ruf aus `start()` (Ansicht erscheint gerade) darf das nicht
    ///   – siehe die Begründung dort.
    private func handleActiveAppChanged(bundleID: String?, allowStart: Bool = true) {
        Self.trace("Wechsel zu \(Self.describe(bundleID))")
        guard Self.isAutomaticTimerEnabled else { return }
        guard let projectManager,
              let (client, project) = currentClientAndProject(in: projectManager),
              project.effectiveTimerAutomaticEnabled else { return }

        if Self.keepsTimerRunning(bundleID) {
            // GEÄNDERT (Wunsch 2026-10-02): Ein Programm, für das gezählt wird
            // – damit ist eine eventuell vorgemerkte Pause ERLEDIGT. Auch wenn
            // es ein anderes solches Programm ist als vorher: Der Timer läuft
            // ohne Unterbrechung weiter, die Sitzung bleibt eine.
            cancelPendingPause()
            // ⚠️ Erst NACH dem Aufräumen der vorgemerkten Pause: Sie muss
            // unabhängig davon verschwinden, ob hier gestartet werden darf.
            guard allowStart else { return }
            // NEU (2026-10-03): Der Projektverwalter selbst hält einen Timer
            // am Laufen, STARTET aber keinen – siehe `startsTimer(_:)`.
            guard Self.startsTimer(bundleID) else { return }
            guard !project.isTimerRunning else { return }
            Self.trace("→ Start (Grund: \(Self.describe(bundleID)))")
            projectManager.startTimer(project: project, in: client)
        } else {
            // GEÄNDERT (Wunsch 2026-10-02): Vorher wurde hier SOFORT pausiert.
            // Jetzt zählt der Wechsel erst nach der Karenzzeit – kurz
            // dazwischengefunkt (Finder, Browser, Nachricht) unterbricht die
            // Sitzung damit nicht mehr.
            guard project.isTimerRunning else { return }
            schedulePause(client: client, project: project)
        }
    }

    /// Merkt die Pause vor – ausgeführt wird sie erst nach der Karenzzeit
    /// (siehe `performScheduledPause`).
    ///
    /// ⚠️ `pendingPauseTask == nil` als Bedingung: Wechselt man durch mehrere
    /// nicht beobachtete Programme, bleibt es bei EINER vorgemerkten Pause –
    /// die Karenz beginnt mit dem ersten Wechsel und wird nicht immer wieder
    /// von vorn gestartet. Sonst würde ein Herumklicken in anderen Programmen
    /// den Timer beliebig lange weiterlaufen lassen.
    private func schedulePause(client: Client, project: Project) {
        let grace = Self.pauseGraceSeconds
        if grace <= 0 {
            // Karenz abgeschaltet → wie früher sofort pausieren.
            guard let projectManager else { return }
            Self.trace("→ Pause sofort (keine Karenz eingestellt)")
            projectManager.pauseTimer(project: project, in: client, byAutomation: true)
            return
        }

        guard pendingPauseTask == nil else { return }
        Self.trace("→ Pause vorgemerkt (\(Int(grace)) s Karenz)")
        pendingPauseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.performScheduledPause()
        }
    }

    /// Führt die vorgemerkte Pause aus – aber nur, wenn die Lage noch stimmt.
    private func performScheduledPause() {
        pendingPauseTask = nil
        guard Self.isAutomaticTimerEnabled else { return }
        guard let projectManager,
              let (client, project) = currentClientAndProject(in: projectManager),
              project.effectiveTimerAutomaticEnabled,
              project.isTimerRunning else { return }

        // ⚠️ NOCH EINMAL FRISCH NACHSEHEN, was JETZT im Vordergrund ist. Der
        // Rückweg zu einem beobachteten Programm kommt nicht zwangsläufig als
        // Ereignis an (z.B. wenn innerhalb derselben App nur ein anderes Fenster
        // in den Vordergrund kommt). Ohne diese Prüfung würde der Timer in genau
        // diesem Fall mitten in der Arbeit anhalten.
        guard !Self.keepsTimerRunning(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) else { return }

        Self.trace("→ Pause ausgeführt")
        projectManager.pauseTimer(project: project, in: client, byAutomation: true)
    }

    private func cancelPendingPause() {
        pendingPauseTask?.cancel()
        pendingPauseTask = nil
    }

    /// Läuft im `idleCheckTask` regelmäßig (siehe `start()`) und arbeitet in
    /// ZWEI Richtungen:
    ///
    ///  * Zu lange untätig → anhalten.
    ///  * Wieder aktiv → eine von der AUTOMATIK angehaltene Sitzung fortsetzen.
    ///
    /// ⚠️ BUGFIX (2026-10-03, gemeldet als „der Timer stoppt alle paar Minuten
    /// von selbst, obwohl ich die ganze Zeit in Premiere Pro bin"): Die zweite
    /// Richtung fehlte komplett. Nach einer Leerlauf-Pause blieb der Timer
    /// stehen, bis man das Programm wechselte – und hörte nach der nächsten
    /// Ruhepause erneut auf. Jetzt nimmt er die Arbeit wieder auf, sobald
    /// Maus/Tastatur wieder bewegt werden.
    ///
    /// Fortgesetzt wird NUR, wenn die Automatik selbst angehalten hat
    /// (`Project.timerPausedByAutomation`) – ein absichtlich pausierter Timer
    /// bleibt pausiert.
    private func checkIdleTime() {
        guard Self.isAutomaticTimerEnabled else { return }
        guard let projectManager,
              let (client, project) = currentClientAndProject(in: projectManager),
              project.effectiveTimerAutomaticEnabled else { return }

        // `.hidSystemState` liefert die Sekunden seit der letzten
        // systemweiten Maus-/Tastatureingabe, ganz ohne
        // Accessibility-Sonderrechte.
        let idleSeconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .null)

        if idleSeconds >= Self.idlePauseThreshold {
            guard project.isTimerRunning else { return }
            Self.trace("Leerlauf \(Int(idleSeconds)) s → Pause")
            projectManager.pauseTimer(project: project, in: client, byAutomation: true)
            return
        }

        // Wieder aktiv. Nur fortsetzen, wenn die AUTOMATIK angehalten hat und
        // immer noch ein Programm im Vordergrund ist, für das gezählt wird
        // (das kann auch der Projektverwalter selbst sein).
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard !project.isTimerRunning,
              project.timerPausedByAutomation == true,
              Self.keepsTimerRunning(frontmost) else { return }

        Self.trace("wieder aktiv (Leerlauf \(Int(idleSeconds)) s) → weiter")
        projectManager.startTimer(project: project, in: client)
    }

    /// Kurzbeschreibung eines Programms für das Protokoll.
    private static func describe(_ bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return "kein Programm" }
        if isOwnApp(bundleID) { return "\(bundleID) (eigenes Programm)" }
        return "\(bundleID)\(matchesWatchedApp(bundleID) ? " (beobachtet)" : "")"
    }

    /// ⚠️ TEMPORÄR (Diagnose 2026-10-03, „Automatik startet/stoppt alle paar
    /// Minuten"): schreibt jede Entscheidung in dieselbe Protokolldatei wie
    /// `FileDragTrace` (`$TMPDIR/cartaux-debug.log`, bei jedem Programmstart
    /// neu angefangen).
    ///
    /// ENTFERNEN, sobald die Automatik bestätigt rund läuft – dann auch die
    /// `Self.trace`-Aufrufe in dieser Datei.
    private static func trace(_ line: String) {
        FileDragTrace.write("[timer] \(line)")
    }

    private func currentClientAndProject(in projectManager: ProjectManager) -> (Client, Project)? {
        guard let client = projectManager.clients.first(where: { $0.id == clientID }),
              let project = client.projects.first(where: { $0.id == projectID }) else {
            return nil
        }
        return (client, project)
    }
}
