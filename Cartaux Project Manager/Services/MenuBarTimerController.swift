//
//  MenuBarTimerController.swift
//  Cartaux Project Manager
//
//  NEU (Menüleisten-Timer, 2026-10-02): Ein roter Punkt oben rechts in der
//  Menüleiste, solange ein Projekt-Timer läuft – mit einem Menü, aus dem
//  heraus er sich stoppen lässt.
//

import AppKit

/// Der Menüleisten-Punkt und sein Menü.
///
/// ⚠️ WARUM `NSStatusItem` UND NICHT `MenuBarExtra`: Der Punkt soll ROT sein.
/// `MenuBarExtra` behandelt seine Beschriftung wie eine Schablone
/// („Template") – ein selbst gezeichneter roter Kreis erscheint dort je nach
/// Systemversion schwarz oder einfarbig, weil die Menüleiste eigene Farben
/// vorgibt. Mit einem eigenen Status-Item lässt sich das Symbol als Schablone
/// einfärben (`contentTintColor`), und das Menü wird von Hand aufgebaut. Für
/// genau eine Farbe ist das der verlässliche Weg.
///
/// ⚠️ WARUM ZWEI ZUSTÄNDE UND NICHT „NUR WENN ER LÄUFT": Ein Element, das
/// auftaucht und wieder verschwindet, lässt sich nicht wiederfinden, wenn man
/// es einmal gesehen hat. Der Ruhezustand ist deshalb ein blasser, leerer
/// Kreis – ruhig, aber auffindbar.
@MainActor
final class MenuBarTimerController: NSObject, @preconcurrency NSMenuDelegate {

    private var statusItem: NSStatusItem?
    private var tickTimer: Timer?
    /// Schwache Referenz: Der Manager gehört der App, nicht diesem Dienst.
    private weak var projectManager: ProjectManager?

    /// Der zuletzt ANGEZEIGTE Zustand – damit die Anzeige nur bei echter
    /// Änderung angefasst wird (siehe `refresh`).
    private var lastKnownRunning = false

    /// Für das Menü: welcher Eintrag zu welchem Projekt gehört.
    private final class TimerTarget: NSObject {
        let clientID: UUID
        let projectID: UUID

        init(clientID: UUID, projectID: UUID) {
            self.clientID = clientID
            self.projectID = projectID
        }
    }

    // MARK: - Aufbau

    func start(with projectManager: ProjectManager) {
        guard statusItem == nil else { return }
        self.projectManager = projectManager

        // GEÄNDERT: `variableLength` statt `squareLength` – die Länge folgt
        // jetzt der Breite des Bildes. Mit der festen Quadratlänge würde der
        // doppelt so große Punkt seitlich beschnitten.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.behavior = .removalAllowed

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        statusItem = item

        // ⚠️ EIN TAKT IST NÖTIG, WEIL EIN LAUFENDER TIMER SICH NICHT MELDET: Er
        // speichert nur seinen Startzeitpunkt; ob überhaupt einer läuft, kann
        // sich aber jederzeit ändern (Start im Projekt, Automatik, Anhalten
        // beim Beenden). Verglichen wird im Sekundentakt genau EIN Bool – die
        // Anzeige wird nur bei Änderung angefasst, die Kurzinfo höchstens
        // einmal je Sekunde neu gesetzt.
        //
        // `.common`-Mode, damit der Takt auch läuft, während das Menü offen ist
        // (ein Menü läuft in einer eigenen Ereignisschleife).
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer

        lastKnownRunning = true   // erzwingt beim ersten Lauf das Setzen des Bildes
        refresh()
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    // MARK: - Anzeige

    /// Alle gerade laufenden Timer, mit ihrem Kunden (der Manager braucht für
    /// jede Änderung BEIDE Werte – siehe `pauseTimer(project:in:)`).
    private var runningTimers: [(client: Client, project: Project)] {
        guard let manager = projectManager else { return [] }
        return manager.clients.flatMap { client in
            client.projects
                .filter(\.isTimerRunning)
                .map { (client: client, project: $0) }
        }
    }

    private func refresh() {
        guard let button = statusItem?.button else { return }

        let running = runningTimers
        let isRunning = !running.isEmpty

        if isRunning != lastKnownRunning {
            lastKnownRunning = isRunning
            button.image = isRunning ? Self.runningDotImage() : Self.idleCircleImage()
        }

        guard !running.isEmpty else {
            button.toolTip = "Kein Timer läuft"
            return
        }
        button.toolTip = running.map { entry in
            "\(entry.client.name) · \(entry.project.name): \(Self.durationString(elapsed(of: entry.project)))"
        }.joined(separator: "\n")
    }

    private func elapsed(of project: Project) -> TimeInterval {
        guard let start = project.timerRunningSince else { return 0 }
        return Date().timeIntervalSince(start)
    }

    // MARK: - Die Bilder der Menüleiste

    /// Der laufende Punkt: ein ROT GEFÜLLTER Kreis.
    ///
    /// ⚠️ WARUM SELBST GEZEICHNET UND NICHT ALS EINGEFÄRBTES SYMBOL: Ein
    /// SF-Symbol kommt als Schablone („Template"), und eine Schablone färbt
    /// die Menüleiste SELBST ein – `contentTintColor` wird bei einem
    /// Status-Item nicht zuverlässig beachtet. Genau daran ist der erste
    /// Versuch gescheitert: Der Kreis kam komplett schwarz an.
    ///
    /// Die Farbe wird deshalb INS BILD gezeichnet (`isTemplate = false`). Ein
    /// solches Bild kann die Menüleiste nicht mehr umfärben – Rot bleibt Rot,
    /// hell wie dunkel. Beim Anklicken invertiert das System die Symbole
    /// ebenfalls nicht mehr; ein roter Punkt bleibt dabei sichtbar, was hier
    /// gerade richtig ist (so wie die Aufnahme-Anzeige in anderen Programmen).
    private static func runningDotImage() -> NSImage {
        // GEÄNDERT (2026-10-02, Wunsch): doppelt so groß wie zuvor (11 → 22 pt).
        // Der Rand wächst mit, sonst wäre die Fläche im Verhältnis dicker.
        let diameter: CGFloat = 22
        let size = NSSize(width: diameter, height: diameter)
        let image = NSImage(size: size, flipped: false) { rect in
            // Etwas kleiner als die Fläche: Ein Kreis, der die Kachel
            // vollständig ausfüllt, wirkt in der Menüleiste wie ein Klotz.
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Timer läuft"
        return image
    }

    /// Der Ruhezustand: ein leerer Kreis.
    ///
    /// ⚠️ HIER BLEIBT ES EINE SCHABLONE – und das ist Absicht: Ein leerer
    /// Umriss soll sich wie die übrigen Menüleistensymbole verhalten (hell auf
    /// dunkler Leiste, dunkel auf heller). Nur der laufende Zustand trägt eine
    /// eigene Bedeutung und braucht deshalb eine eigene Farbe.
    private static func idleCircleImage() -> NSImage? {
        // GEÄNDERT: doppelt so groß wie zuvor (10 → 20 pt) – gleiches Maß wie
        // der laufende Punkt, sonst würde die Anzeige beim Start eines Timers
        // ihre Größe wechseln.
        let configuration = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        let image = NSImage(systemSymbolName: "circle", accessibilityDescription: "Kein Timer läuft")?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }

    /// „1:04:33" bzw. „4:33" – dieselbe Schreibweise wie im Timer-Fenster.
    private static func durationString(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    // MARK: - Menü

    /// Das Menü wird bei JEDEM Öffnen neu gebaut – so stehen dort immer die
    /// gerade laufenden Timer mit ihrer aktuellen Zeit, ohne dass irgendetwas
    /// mitlaufen muss, solange das Menü geschlossen ist.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        refresh()

        let running = runningTimers
        guard !running.isEmpty else {
            let item = NSMenuItem(title: "Kein Timer läuft", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
            let hint = NSMenuItem(title: "Start im Projekt unter „Zeit“", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
            return
        }

        for entry in running {
            // Die Zeile nennt Kunde, Projekt und die laufende Zeit. Bewusst
            // NICHT anklickbar: Sie informiert nur – angeklickt würde sie
            // nichts tun, und ein Menüeintrag, der nichts tut, ist eine
            // Enttäuschung.
            let info = NSMenuItem(
                title: "\(entry.client.name) · \(entry.project.name) — \(Self.durationString(elapsed(of: entry.project)))",
                action: nil,
                keyEquivalent: ""
            )
            info.isEnabled = false
            menu.addItem(info)

            let stop = NSMenuItem(title: "Timer stoppen", action: #selector(stopTimer(_:)), keyEquivalent: "")
            stop.target = self
            stop.representedObject = TimerTarget(clientID: entry.client.id, projectID: entry.project.id)
            // Hervorgehoben: Das ist der Grund, warum man hier oben klickt.
            stop.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
            menu.addItem(stop)
        }

        if running.count > 1 {
            menu.addItem(.separator())
            let stopAll = NSMenuItem(title: "Alle Timer stoppen", action: #selector(stopAllTimers), keyEquivalent: "")
            stopAll.target = self
            menu.addItem(stopAll)
        }
    }

    // MARK: - Aktionen

    /// „Stoppen" heißt hier dasselbe wie im Projekt: Der laufende Abschnitt
    /// wird als fertiges Zeitfenster gespeichert und der Timer angehalten
    /// (siehe `ProjectManager.pauseTimer`). Die Zeit geht also NICHT verloren.
    @objc private func stopTimer(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? TimerTarget,
              let manager = projectManager,
              let client = manager.clients.first(where: { $0.id == target.clientID }),
              let project = client.projects.first(where: { $0.id == target.projectID }) else {
            return
        }
        // GEÄNDERT (Wunsch 2026-10-12): „Timer stoppen" im Menüleisten-Symbol
        // ist ein MANUELLES Anhalten und schaltet die Automatik mit ab – sonst
        // würde sie den Timer beim nächsten Programmwechsel sofort wieder
        // starten (siehe `ProjectManager.pauseTimerManually`).
        manager.pauseTimerManually(project: project, in: client)
        refresh()
    }

    @objc private func stopAllTimers() {
        projectManager?.pauseAllRunningTimers()
        refresh()
    }
}
