import SwiftUI

/// NEU: Zeigt die Gesamtzeit des Projekt-Timers im Header von
/// `ProjectDetailView` an und bietet über ein Kontextmenü Start/Pause,
/// Automatik-Umschaltung, "Sets anzeigen" sowie Reset. Die eigentlichen
/// Mutationen laufen komplett über `ProjectManager` (siehe
/// `startTimer`/`pauseTimer`/`resetTimer`/`toggleTimerAutomatic` dort,
/// "MARK: - Projekt-Timer") – diese View liest nur.
struct ProjectTimerView: View {
    @Environment(ProjectManager.self) private var projectManager
    let client: Client
    let project: Project

    @State private var showingSetsSheet = false
    @State private var showingResetAlert = false

    // BUGFIX (gleiches Muster wie `getCurrentProject`/`currentClient` in
    // ProjectDetailView): `project`/`client` sind unveränderliche Structs,
    // die beim Erzeugen dieser View übergeben wurden. Läuft der Timer und
    // ändert sich währenddessen `projectManager.clients` (z.B. durch
    // `startTimer`/`pauseTimer` selbst, oder durch eine Umbenennung), bleibt
    // die lokale Kopie in `project` auf dem Stand von damals stehen. Alle
    // Anzeige- und Kontextmenü-Aktionen lesen deshalb live über
    // `currentProject` nach, statt den übergebenen Parameter direkt zu
    // verwenden.
    private var currentProject: Project {
        projectManager.clients
            .first(where: { $0.id == client.id })?
            .projects.first(where: { $0.id == project.id })
            ?? project
    }

    var body: some View {
        // PERF: EINMAL pro Render ermitteln und festhalten. `currentProject`
        // ist eine Computed Property mit ZWEI linearen Suchen (Kunde +
        // Projekt) – vorher wurde sie im Body mehrfach ausgewertet, u. a.
        // zusätzlich in der `if`-Bedingung UND im `TimelineView`-Body bei
        // jedem Sekundentick (Läuft ein Timer, sind das dauerhaft mehrere
        // überflüssige Suchen pro Sekunde).
        let liveProject = currentProject
        Group {
            if liveProject.isTimerRunning {
                // NEU: `TimelineView(.periodic(from:by:))` ist der SwiftUI-
                // idiomatische Weg, jede Sekunde neu zu rendern, solange der
                // Timer läuft – kein eigener `Timer`/`Task` nötig. Läuft der
                // Timer nicht, würde die periodische Aktualisierung nur
                // unnötig Energie kosten, deshalb hier bewusst nur im
                // laufenden Fall verwendet (siehe `else`-Zweig unten).
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    timerLabel(duration: liveProject.timerTotalDuration)
                }
            } else {
                timerLabel(duration: liveProject.timerTotalDuration)
            }
        }
        // NEU: Klick auf den Timer selbst schaltet Start/Pause um – erspart
        // im Alltag den Rechtsklick für den mit Abstand häufigsten Fall.
        // Das Kontextmenü (inkl. der dortigen Start/Pause-Einträge) bleibt
        // zusätzlich bestehen, für die selteneren Aktionen (Automatik,
        // Sets anzeigen, Zurücksetzen).
        .contentShape(Rectangle())
        .onTapGesture {
            if liveProject.isTimerRunning {
                // GEÄNDERT (Wunsch 2026-10-12): Der Klick auf den Timer ist ein
                // MANUELLES Anhalten und schaltet die Automatik mit ab.
                projectManager.pauseTimerManually(project: liveProject, in: client)
            } else {
                // … und ein manueller Start schaltet sie wieder an (siehe
                // `ProjectManager.startTimerManually`).
                projectManager.startTimerManually(project: liveProject, in: client)
            }
        }
        .contextMenu {
            Button("Start") {
                projectManager.startTimerManually(project: liveProject, in: client)
            }
            .disabled(liveProject.isTimerRunning)

            Button("Pause") {
                projectManager.pauseTimerManually(project: liveProject, in: client)
            }
            .disabled(!liveProject.isTimerRunning)

            Divider()

            Button(liveProject.effectiveTimerAutomaticEnabled ? "Automatik deaktivieren" : "Automatik aktivieren") {
                projectManager.toggleTimerAutomatic(project: liveProject, in: client)
            }

            Button("Sets anzeigen") {
                showingSetsSheet = true
            }

            Divider()

            Button("Zurücksetzen...", role: .destructive) {
                showingResetAlert = true
            }
        }
        .alert("Timer wirklich zurücksetzen?", isPresented: $showingResetAlert) {
            Button("Abbrechen", role: .cancel) {}
            Button("Zurücksetzen", role: .destructive) {
                projectManager.resetTimer(project: liveProject, in: client)
            }
        } message: {
            Text("Dadurch werden alle aufgezeichneten Sets dieses Projekts unwiderruflich gelöscht.")
        }
        .sheet(isPresented: $showingSetsSheet) {
            TimerSetsListView(client: client, project: project)
        }
    }

    // NEU: Radikal reduzierte Anzeige – kein Hintergrundkasten, kein Icon
    // mehr, nur noch die Zeit selbst in der (systemweit installierten)
    // Schriftart "Seven Segment", komplett in Rot. Läuft der Timer gerade
    // nicht, wird die Schrift leicht abgedunkelt (Opacity), damit man den
    // Pausiert-Zustand weiterhin auf einen Blick erkennt, ohne dass dafür
    // Kasten/Icon/Farbwechsel nötig wären.
    // GEÄNDERT: Statt EINES `Text` mit dem kompletten String wird jetzt
    // jedes einzelne Zeichen (Ziffer/":") in ein eigenes `Text` mit fester
    // Breite gepackt. Grund: "Seven Segment" ist KEINE echte Monospace-
    // Schrift – jede Ziffer hat eine leicht andere Glyphen-Breite, wodurch
    // sich bei einem einzigen `Text` die komplette Anzeige bei jedem
    // Sekundenwechsel minimal verschiebt ("springt"), weil sich die
    // Gesamtbreite des Strings laufend ändert. Mit fester Breite pro
    // Zeichen-SLOT bleibt jede Position exakt an Ort und Stelle – wie bei
    // einer echten Digitaluhr, deren Segmente sich auch nicht verschieben.
    //
    // Bringt außerdem "gratis" die vom Nutzer angesprochene Erweiterbarkeit:
    // Kommt später eine Stunden-Anzeige links dazu ("00:00:00" statt
    // "00:00"), wachsen einfach zwei weitere feste Slots links an – die
    // bestehenden Minuten-/Sekunden-Slots rechts davon bleiben unverändert
    // an ihrer Position, nichts "hüpft".
    //
    // ACHTUNG: `digitSlotWidth`/`colonSlotWidth` sind manuell abgeschätzte
    // Werte für Schriftgröße 55 – falls sie in "Seven Segment" nicht exakt
    // passen (Ziffern leicht abgeschnitten oder zu viel Luft im Slot),
    // bitte die beiden Konstanten unten anpassen.
    private let digitSlotWidth: CGFloat = 28    
    private let colonSlotWidth: CGFloat = 16

    @ViewBuilder
    private func timerLabel(duration: TimeInterval) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(formatted(duration).enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .frame(width: character == ":" ? colonSlotWidth : digitSlotWidth, alignment: .center)
            }
        }
        .font(.custom("Seven Segment", size: 55))
        .foregroundStyle(Color.red)
        .opacity(currentProject.isTimerRunning ? 1.0 : 0.5)
        .shadow(color: currentProject.isTimerRunning ? Color.red.opacity(0.5) : .clear, radius: 8)
        .shadow(color: currentProject.isTimerRunning ? Color.red.opacity(0.3) : .clear, radius: 16)
    }

    // NEU: Unter einer Stunde nur MM:SS, ab einer Stunde HH:MM:SS – hält
    // die Anzeige im Header kompakt, solange keine langen Sessions
    // laufen.
    private func formatted(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if total >= 3600 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
