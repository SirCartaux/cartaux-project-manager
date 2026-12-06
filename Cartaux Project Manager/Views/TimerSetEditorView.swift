//
//  TimerSetEditorView.swift
//  Cartaux Project Manager
//


import SwiftUI

/// NEU: Sheet zum nachträglichen Anpassen von Start-/Endzeit eines bereits
/// abgeschlossenen `ProjectTimerSet`s (siehe `TimerSetsListView`,
/// Kontextmenü "Bearbeiten..." bzw. Doppelklick auf eine Zeile). Gleiches
/// Prinzip wie `SoundFileMetadataEditorView`/`MediaFileMetadataEditorView`:
/// lokaler `@State`, Übernahme erst beim Tippen auf "Speichern" – ein
/// Abbrechen darf keine Zwischenstände hinterlassen.
struct TimerSetEditorView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    let client: Client
    let project: Project
    let set: ProjectTimerSet

    @State private var start: Date
    @State private var end: Date

    init(client: Client, project: Project, set: ProjectTimerSet) {
        self.client = client
        self.project = project
        self.set = set
        _start = State(initialValue: set.start)
        _end = State(initialValue: set.end)
    }

    // Speichern nur erlaubt, wenn die Zeitspanne weiterhin gültig ist –
    // gleiche Bedingung wie die Guard-Klausel in
    // `ProjectManager.updateTimerSet`, hier zusätzlich VOR dem Aufruf
    // geprüft, damit der Button dem Nutzer sichtbar anzeigt, wann etwas
    // nicht stimmt, statt die Änderung stillschweigend zu verwerfen.
    private var isValid: Bool { end > start }

    var body: some View {
        VStack(spacing: 0) {
            Text("Set bearbeiten")
                .font(.appFont(size: 15))
                .padding(.top, 16)
                .padding(.bottom, 12)

            Form {
                // GEÄNDERT (globales Datums-Menü): eigenes Rad statt des
                // System-`DatePicker` – siehe Design/WheelDatePicker.swift.
                // `.dateAndTime`, weil ein Set theoretisch über Mitternacht
                // laufen oder an einem falschen Tag liegen kann: der Nutzer
                // soll notfalls auch das Datum korrigieren können.
                DateField(label: "Start", date: $start, mode: .dateAndTime)
                DateField(label: "Ende", date: $end, mode: .dateAndTime)

                if !isValid {
                    Text("Die Endzeit muss nach der Startzeit liegen.")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 16)

            Divider()
                .padding(.top, 8)

            HStack {
                Button("Abbrechen", role: .cancel) { dismiss() }
                Spacer()
                Button("Speichern") {
                    projectManager.updateTimerSet(setID: set.id, in: project, client: client, newStart: start, newEnd: end)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding(16)
        }
        .frame(width: 360)
    }
}