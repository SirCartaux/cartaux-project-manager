import SwiftUI

// NEU: Kleiner Wrapper, um ein Projekt zusammen mit seinem Kunden in einer
// flachen, `Identifiable`-fähigen Liste zu halten (ein Tupel wäre nicht
// direkt für `ForEach`/`List` nutzbar). `id` kommt vom Projekt selbst, da
// Projekt-IDs app-weit eindeutig sind.
private struct ClientProject: Identifiable {
    let client: Client
    let project: Project
    var id: UUID { project.id }
}

// MARK: - Card-Zeile (übernommen aus ProjectListView.ProjectCardRow)

/// NEU: Card-Zeile im selben "Hover-Lift-Karte"-Look wie
/// `ProjectListView.ProjectCardRow` (Status-Streifen am linken Rand,
/// Rahmen mit Auswahl-/Hover-Zustand, dezente Tönung bei Auswahl). Bewusst
/// eine eigene, lokale Kopie statt Wiederverwendung des Typs aus
/// `ProjectListView.swift`, da dieser dort `private` ist.
///
/// Zwei Unterschiede zum Vorbild:
/// - KEIN Icon-Badge vor dem Projektnamen (auf Wunsch entfernt).
/// - Zeigt zusätzlich den Kundennamen als zweite Zeile, da diese Liste
///   kundenübergreifend ist (der Status-Streifen ist hier immer grün, da
///   `ActiveProjectsView` per Definition nur aktive Projekte zeigt).
private struct ActiveProjectCardRow: View {
    let project: Project
    let clientName: String
    let isSelected: Bool
    /// NEU (Buchstaben-Welle): siehe `ProjectCardRow` – kommt von außen, weil
    /// der Klick auf die Zeile in `ActiveProjectsView` ausgewertet wird.
    /// `0` heißt „diese Zeile war nicht die letzte angeklickte".
    let letterJumpPulse: Int

    @State private var isHovering: Bool = false

    private var borderColor: Color {
        // GEÄNDERT (Modernisierung): Haarstrich statt grauer Linie, Farbe für
        // Auswahl – gleiche Logik wie in `ClientCardRow`/`ProjectCardRow`.
        if isSelected {
            return Color.accentColor.opacity(0.55)
        } else if isHovering {
            return Color.primary.opacity(0.14)
        } else {
            return Color.primary.opacity(0.06)
        }
    }

    private var borderLineWidth: CGFloat {
        1
    }

    var body: some View {
        HStack(spacing: 9) {
            // Status-Streifen wie in ProjectCardRow – hier immer voll
            // grün, da jede Zeile per Filter aktiv ist.
            Capsule(style: .continuous)
                .fill(Color.green.opacity(0.95))
                .frame(width: 3)
                .padding(.vertical, 3)

            VStack(alignment: .leading, spacing: 2) {
                // NEU (Buchstaben-Welle): Projektname mit beweglichen
                // Buchstaben – hier OHNE Inline-Umbenennen, weil diese
                // Übersicht bewusst nichts umbenennt (dafür ist die
                // Projektliste des Kunden zuständig).
                LetterWaveText(
                    text: project.name,
                    font: .appFont(size: 13, weight: .medium),
                    jumpPulse: letterJumpPulse
                )
                Text(clientName)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .hoverLiftCard(
            isActive: isHovering,
            borderColor: borderColor,
            borderLineWidth: borderLineWidth,
            tintColor: isSelected ? Color.accentColor.opacity(0.10) : .clear,
            // NEU (Klick-Rückmeldung): kurzer Zoom-Puls beim Anklicken.
            isSelected: isSelected
        )
        .contentShape(Rectangle())
        // WICHTIG: `.scrollSafeHover` statt `.onHover`, analog zu
        // ProjectCardRow – diese Zeile liegt in einer `List`.
        .scrollSafeHover { hovering in
            isHovering = hovering
        }
    }
}

/// GEÄNDERT: Auf dasselbe Design wie `ProjectListView.DayHeaderPill`
/// gebracht (dort ebenfalls lokal `private`, daher hier weiterhin eine
/// eigene Kopie nötig) – schlichter Fließtext ohne Hintergrundform statt
/// des vorherigen `Capsule()`-Pills, Schriftgröße 9 statt 10, damit beide
/// Ansichten optisch identisch wirken.
private struct DayHeaderPill: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.appFont(size: 9, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(.secondary)
            .padding(.vertical, 3)
    }
}

/// NEU: Wird anstelle von `ProjectListView` in der mittleren Spalte
/// angezeigt, sobald KEIN Kunde ausgewählt ist (Start des Programms, oder
/// nachdem der zuletzt ausgewählte Kunde in der Sidebar erneut angeklickt
/// und damit abgewählt wurde – siehe SidebarView.deselectableSelection).
/// Zeigt alle als "aktiv" markierten Projekte AUS ALLEN Kunden, ebenfalls
/// nach Kalendertag gruppiert (gleiches Gruppierungs-/Sortiermuster wie
/// `ProjectListView.groupedProjects`, nur kundenübergreifend).
struct ActiveProjectsView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Binding var selectedClient: Client?
    // GEÄNDERT: War vorher `@Binding var selectedProject: Project?` –
    // muss jetzt zur gemeinsamen `ProjectListItem`-Selection passen (siehe
    // ProjectListView/ContentView). Diese Ansicht zeigt selbst weiterhin
    // NUR Projekte (Rechnungen haben kein "aktiv"-Flag) – erzeugt beim
    // Auswählen aber trotzdem `.project(...)`-Werte, damit die Bindung
    // durchgängig denselben Typ trägt.
    @Binding var selectedItem: ProjectListItem?

    // NEU (Buchstaben-Welle): Wurde zuletzt DIESES Projekt angeklickt, spielt
    // seine Zeile die Sprung-Welle ab – siehe `ProjectListView`.
    @State private var clickedProjectID: UUID?
    @State private var projectClickPulse = 0
    
    // NEU: Sammelt alle aktiven Projekte über sämtliche Kunden hinweg und
    // gruppiert/sortiert sie exakt wie `ProjectListView.groupedProjects` –
    // nur eben über `client.projects` ALLER Kunden statt nur eines
    // einzelnen. Wird bei jedem Render neu berechnet, reagiert also
    // automatisch auf Aktiv-Toggle, Datumsänderungen, neue/gelöschte
    // Projekte usw.
    private var groupedActiveProjects: [(day: Date, items: [ClientProject])] {
        let calendar = Calendar.current
        
        let allActive = projectManager.clients.flatMap { client in
            client.projects
                .filter { $0.effectiveIsActive }
                .map { ClientProject(client: client, project: $0) }
        }
        
        let grouped = Dictionary(grouping: allActive) { item in
            calendar.startOfDay(for: item.project.effectiveDate)
        }
        
        return grouped
            .map { day, items in
                let sortedItems = items.sorted { lhs, rhs in
                    if lhs.project.effectiveDate != rhs.project.effectiveDate {
                        return lhs.project.effectiveDate > rhs.project.effectiveDate
                    }
                    return lhs.project.name < rhs.project.name
                }
                return (day: day, items: sortedItems)
            }
            .sorted { $0.day > $1.day }
    }
    
    var body: some View {
        // PERF: EINMAL pro Render berechnen und wiederverwenden – vorher
        // lief die komplette flatMap + filter + Dictionary(grouping:) +
        // zweifache Sortier-Kette zweimal pro Render (einmal für den
        // `isEmpty`-Check, einmal für die `ForEach`).
        let groups = groupedActiveProjects
        Group {
            if groups.isEmpty {
                Text("Keine aktiven Projekte")
                    .foregroundStyle(.secondary)
            } else {
                // GEÄNDERT (Design-Angleichung an SidebarView): Bewusst
                // KEIN `List(selection: $selectedItem)` mehr – siehe
                // ausführlicher Kommentar dazu in `ProjectListView.swift`.
                // Die Auswahl läuft jetzt komplett manuell über
                // `selectedItem` (per `Button` unten gesetzt), die
                // native blaue Apple-Auswahlfläche fällt damit weg, es
                // bleibt nur noch der Rahmen der `ActiveProjectCardRow`.
                List {
                    // BUGFIX (graue Kante zwischen Tages-Header und erster
                    // Karte): `listSectionSeparator` hat auf macOS gar
                    // keine Wirkung (bekannter Apple-Bug, siehe
                    // ausführliche Begründung in `ProjectListView.swift`).
                    // Fix: `Section { } header: { }` weggelassen, Header
                    // als normale List-Zeile gerendert – dort wirkt
                    // `.listRowSeparator(.hidden)` auch auf macOS.
                    ForEach(groups, id: \.day) { group in
                        DayHeaderPill(title: formattedDayHeader(for: group.day))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 0, trailing: 8))

                        ForEach(group.items) { item in
                            // GEÄNDERT (Design-Angleichung an SidebarView):
                            // War vorher ein `NavigationLink(value:)` –
                            // siehe Kommentar in `ProjectListView.swift`
                            // (`projectRow`), gleicher Wechsel auf einen
                            // manuell `selectedItem` setzenden `Button`.
                            Button {
                                // NEU (Buchstaben-Welle): Diesen Klick der
                                // Zeile zuordnen – nur sie spielt daraufhin
                                // die Sprung-Welle ab.
                                clickedProjectID = item.project.id
                                projectClickPulse += 1
                                // GEÄNDERT (Klick auf das bereits ausgewählte
                                // Projekt): Erneuter Klick hebt die Auswahl
                                // auf – dann zeigt die Detailspalte wieder die
                                // Pinnwand des Kunden. Gleiches Verhalten wie
                                // in `ProjectListView` und in der
                                // Kundenliste.
                                if selectedItem?.id == item.project.id {
                                    selectedItem = nil
                                } else {
                                    selectedItem = .project(item.project)
                                }
                            } label: {
                                // GEÄNDERT: Statt reinem Text + grüner
                                // `listRowBackground`-Fläche jetzt
                                // dieselbe Card-Optik wie in
                                // ProjectListView (Status-Streifen +
                                // Rahmen bei Hover/Auswahl), nur ohne
                                // Icon-Badge und mit Kundenname als
                                // zweiter Zeile (siehe
                                // ActiveProjectCardRow oben).
                                ActiveProjectCardRow(
                                    project: item.project,
                                    clientName: item.client.name,
                                    isSelected: selectedItem?.id == item.project.id,
                                    letterJumpPulse: clickedProjectID == item.project.id ? projectClickPulse : 0
                                )
                            }
                            .buttonStyle(.plain)
                            // GEÄNDERT: Die Flächenfärbung übernimmt
                            // jetzt vollständig die Card selbst
                            // (Status-Streifen + optionale
                            // Auswahl-Tönung) – kein eigenes
                            // `listRowBackground` mehr, sonst würde das
                            // systemeigene Zeilen-Highlight die
                            // Karten-Optik durchscheinen lassen.
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                        }
                    }
                }
                .listStyle(.plain)
                // NEU: Fixer Abstand zwischen oberer Fensterkante und dem
                // allerersten Tages-Header, analog zu ProjectListView.swift
                // (siehe dortiger ausführlicher Kommentar zu
                // `.safeAreaInset` vs. `.listRowInsets`).
                //.safeAreaInset(edge: .top, spacing: 0) {
                //    Color.clear.frame(height: 6)
                //}
                // BUGFIX (weiterhin sichtbare graue Kante am oberen Rand):
                // Analog zu `ProjectListView.swift` – die Kante stammt
                // nicht von den Section-/Row-Trennlinien, sondern von
                // macOS Tahoes automatischem "Scroll Edge Effect", der
                // seit iOS/macOS 26 für jede scrollende List/Form neben
                // einem Toolbar standardmäßig aktiv ist. WICHTIG: Muss
                // NACH `.safeAreaInset` stehen (siehe ausführlicher
                // Kommentar in ProjectListView.swift, warum die Kante
                // sonst am 6px-Platzhalter erneut auftaucht statt
                // verschwindet).
                .scrollEdgeEffectHidden(true, for: .top)
            }
        }
        .navigationTitle("Aktive Projekte")
        // NEU: Wählt der Nutzer hier ein Projekt aus, muss auch der
        // zugehörige Kunde gesetzt werden, damit die Detail-Spalte (die
        // `client` UND `project` braucht) etwas anzeigen kann – und damit
        // ContentView automatisch von dieser Übersicht zurück auf die
        // normale `ProjectListView` des jeweiligen Kunden wechselt.
        .onChange(of: selectedItem) { _, newValue in
            guard let newValue else { return }
            if let owningClient = projectManager.clients.first(where: { client in
                client.projects.contains(where: { $0.id == newValue.id })
            }) {
                selectedClient = owningClient
            }
        }
    }
}
