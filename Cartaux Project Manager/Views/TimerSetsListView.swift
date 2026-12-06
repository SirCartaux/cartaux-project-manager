import SwiftUI

/// NEU: Sheet, das alle abgeschlossenen `ProjectTimerSet`s eines Projekts
/// auflistet (neuestes zuerst), einzeln löschbar macht und die
/// Gesamtdauer anzeigt. Geöffnet über das Kontextmenü von
/// `ProjectTimerView` ("Sets anzeigen").
struct TimerSetsListView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    let client: Client
    let project: Project

    // NEU: Welches Set gerade im Bearbeiten-Sheet angezeigt wird (siehe
    // `TimerSetEditorView`). `Optional<ProjectTimerSet>` statt `Bool`,
    // damit das Sheet über `.sheet(item:)` weiß, WELCHES Set bearbeitet
    // wird – `ProjectTimerSet` ist bereits `Identifiable`, daher ohne
    // weitere Anpassung nutzbar.
    @State private var editingSet: ProjectTimerSet? = nil

    // Gleiches Live-Nachlese-Muster wie in ProjectTimerView: der Timer
    // kann weiterlaufen, während dieses Sheet offen ist (Start/Pause
    // bleiben ja auch bei geöffnetem Sheet über das Kontextmenü der
    // dahinterliegenden ProjectTimerView erreichbar).
    private var currentProject: Project {
        projectManager.clients
            .first(where: { $0.id == client.id })?
            .projects.first(where: { $0.id == project.id })
            ?? project
    }

    // Neuestes Set zuerst.
    private var sortedSets: [ProjectTimerSet] {
        currentProject.timerSets.sorted { $0.start > $1.start }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sortedSets.isEmpty && !currentProject.isTimerRunning {
                    ContentUnavailableView(
                        "Keine Sets",
                        systemImage: "timer",
                        description: Text("Für dieses Projekt wurden noch keine Timer-Sets aufgezeichnet.")
                    )
                } else {
                    List {
                        // NEU: Läuft der Timer gerade, wird das noch offene
                        // (nicht abgeschlossene) Set als eigene, nicht
                        // löschbare Zeile ganz oben angezeigt – es gibt
                        // noch kein `ProjectTimerSet` dafür, `deleteTimerSet`
                        // hätte hier also nichts, worauf es zugreifen könnte.
                        if currentProject.isTimerRunning, let runningSince = currentProject.timerRunningSince {
                            Section {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Läuft gerade seit \(timeString(runningSince))")
                                            .font(.appFont(size: 13))
                                        Text("Noch nicht abgeschlossen")
                                            .font(.appFont(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 8, height: 8)
                                }
                            }
                        }

                        Section {
                            ForEach(sortedSets) { set in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(timeString(set.start)) – \(timeString(set.end))")
                                            .font(.appFont(size: 13))
                                        Text(dateString(set.start))
                                            .font(.appFont(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(formatted(set.duration))
                                        .font(.appFont(size: 13))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                .contextMenu {
                                    Button("Bearbeiten...") {
                                        editingSet = set
                                    }
                                    Divider()
                                    Button("Löschen", role: .destructive) {
                                        projectManager.deleteTimerSet(setID: set.id, from: currentProject, in: client)
                                    }
                                }
                                // NEU: Komfort-Zugriff analog zum
                                // Doppelklick-Muster in
                                // MediaFileRowView/SoundFileRowView –
                                // öffnet den Editor direkt, ohne Umweg
                                // über das Kontextmenü.
                                .onTapGesture(count: 2) {
                                    editingSet = set
                                }
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    let set = sortedSets[index]
                                    projectManager.deleteTimerSet(setID: set.id, from: currentProject, in: client)
                                }
                            }
                        } header: {
                            if !sortedSets.isEmpty {
                                Text("Abgeschlossene Sets")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Timer-Sets")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Gesamt: \(formatted(currentProject.timerTotalDuration))")
                        .font(.appFont(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .frame(minWidth: 380, minHeight: 420)
        // NEU: Sheet zum Bearbeiten von Start-/Endzeit – `.sheet(item:)`
        // statt `.sheet(isPresented:)`, weil das konkrete Set gebraucht
        // wird (siehe `editingSet` oben).
        .sheet(item: $editingSet) { set in
            TimerSetEditorView(client: client, project: currentProject, set: set)
        }
    }

    private func timeString(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func dateString(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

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
