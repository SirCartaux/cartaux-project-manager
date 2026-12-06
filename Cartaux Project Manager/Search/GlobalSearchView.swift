import SwiftUI

/// NEU (⌘F, Globale Suche): Spotlight-artiges Such-Sheet, das über
/// `ContentView` (unsichtbarer Button mit `.keyboardShortcut("f",
/// modifiers: [.command])`, exakt gleiches Muster wie die bereits
/// bestehenden ⌘C/⌘P/⌘R-Shortcuts dort) geöffnet wird. Durchsucht Kunden,
/// Projekte, Rechnungen und Assets (siehe `GlobalSearchEngine`) und meldet
/// eine getroffene Auswahl per Callback nach außen – diese View kennt
/// selbst weder `selectedClient` noch `selectedItem`/`appMode`, sondern
/// überlässt ContentView die Entscheidung, was ein Treffer konkret
/// bewirkt (siehe `ContentView.handleGlobalSearchSelection`).
struct GlobalSearchView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    var onSelect: (GlobalSearchResult) -> Void

    @State private var searchText = ""
    @FocusState private var isSearchFieldFocused: Bool
    @State private var highlightedResultID: String? = GlobalSearchEngine.quickAccessResults.first?.items.first?.id
    @State private var resultGroups = GlobalSearchEngine.quickAccessResults
    @State private var flatResults = GlobalSearchEngine.quickAccessResults.flatMap(\.items)
    @State private var isSearching = false
    @State private var selectWhenReady = false
    @State private var displayedRequest: SearchRequest?

    private struct SearchRequest: Equatable {
        let query: String
        let revision: UInt64
    }

    private var hasQuery: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func refreshResults(_ request: SearchRequest) async {
        // Quick access is available even while a large database is indexed.
        guard !request.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            publish(GlobalSearchEngine.quickAccessResults, for: request)
            return
        }
        isSearching = true
        do {
            let snapshot = try await projectManager.globalSearch.snapshot(
                clients: projectManager.clients, revision: request.revision)
            let start = Date()
            let matches = try await snapshot.index.search(request.query)
            try Task.checkCancellation()
            guard searchText == request.query, projectManager.dataRevision == request.revision else { return }
            RenderProbe.noteSearch(durationMs: Date().timeIntervalSince(start) * 1000)
            publish(matches.map { match in
                GlobalSearchResultGroup(title: match.title, items: match.ids.compactMap { snapshot.lookup[$0] })
            }, for: request)
        } catch {
            // A newer query/revision owns the UI. Never publish cancelled results.
        }
    }

    private func publish(_ groups: [GlobalSearchResultGroup], for request: SearchRequest) {
        resultGroups = groups
        flatResults = groups.flatMap(\.items)
        highlightedResultID = flatResults.first?.id
        displayedRequest = request
        isSearching = false
        if selectWhenReady {
            selectWhenReady = false
            selectHighlightedResult()
        }
    }

    private var resultsAreCurrent: Bool {
        guard !isSearching else { return false }
        guard let displayedRequest else { return !hasQuery }
        return displayedRequest.query == searchText
            && (!hasQuery || displayedRequest.revision == projectManager.dataRevision)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider()
            resultsList
        }
        .frame(width: 480, height: 420)
        .defaultFocus($isSearchFieldFocused, true)
        .onAppear {
            RenderProbe.noteSearchSheetAppeared()
            isSearchFieldFocused = true
        }
        .onChange(of: searchText) { _, _ in
            isSearching = true
            selectWhenReady = false
            highlightedResultID = nil
        }
        .task(id: SearchRequest(query: searchText, revision: projectManager.dataRevision)) {
            await refreshResults(SearchRequest(query: searchText, revision: projectManager.dataRevision))
        }
        // Escape schließt das Sheet, wie man es von einer
        // Spotlight-artigen Suche erwartet.
        .onExitCommand {
            dismiss()
        }
        // NEU: Pfeiltasten verschieben die Markierung, unabhängig davon,
        // dass das `TextField` den Tastatur-Fokus hält – `.onKeyPress`
        // bekommt unbehandelte Events von fokussierten Kind-Views nach
        // oben gereicht (ein einzeiliges `TextField` belegt Pfeil hoch/
        // runter nicht selbst), das Tippen im Suchfeld bleibt davon
        // unberührt.
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        // NEU: Tab/Shift+Tab als zusätzliche Navigation neben den
        // Pfeiltasten – gleiche Richtung (Tab = runter, Shift+Tab =
        // hoch), gleiche `moveHighlight`-Logik. WICHTIG: Tab löst
        // normalerweise den Standard-Fokuswechsel zum nächsten Steuerelement
        // aus (hier gäbe es ohnehin nichts, wohin man wechseln könnte,
        // außer evtl. dem "×"-Button im Suchfeld) – `.onKeyPress(keys:)`
        // fängt das ab, BEVOR der normale Fokuswechsel greift, und
        // verschiebt stattdessen die Markierung, ohne den Tastatur-Fokus
        // aus dem Suchfeld zu nehmen (man kann also weitertippen, während
        // man mit Tab durch die Ergebnisse blättert).
        .onKeyPress(keys: [.tab]) { press in
            moveHighlight(by: press.modifiers.contains(.shift) ? -1 : 1, wraps: true)
            return .handled
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Kunden, Projekte, Rechnungen, Dateien durchsuchen...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.appFont(size: 15))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    selectHighlightedResult()
                }
            if hasQuery {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var resultsList: some View {
        if isSearching && resultGroups.isEmpty {
            ProgressView("Suche …")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if resultGroups.isEmpty {
            // GEÄNDERT (Bibliothek-Schnellzugriff): Vorher stand hier bei
            // LEERER Suche ein Hinweistext. Da der Schnellzugriff auf
            // Musik/Soundeffekte/Medien jetzt auch ohne Suchtext Treffer
            // liefert (siehe `GlobalSearchEngine.search`), ist die Liste
            // bei leerer Suche nicht mehr leer – der Hinweis erscheint nur
            // noch, wenn eine Eingabe tatsächlich nichts findet.
            emptyState(text: "Keine Treffer für „\(searchText)“")
        } else {
            // NEU: `ScrollViewReader` statt einer reinen `List` – wandert
            // die Markierung per Pfeiltaste über den aktuell sichtbaren
            // Bereich hinaus, scrollt die Liste automatisch mit (siehe
            // `moveHighlight`), statt dass die Markierung unsichtbar
            // "hinter" dem sichtbaren Ausschnitt weiterspringt.
            ScrollViewReader { proxy in
                List {
                    ForEach(resultGroups) { group in
                        Section(group.title) {
                            ForEach(group.items) { item in
                                Button {
                                    select(item)
                                } label: {
                                    resultRow(item, isHighlighted: item.id == highlightedResultID)
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .disabled(!resultsAreCurrent)
                .onChange(of: highlightedResultID) { _, newID in
                    guard let newID else { return }
                    proxy.scrollTo(newID)
                }
            }
        }
    }

    private func select(_ item: GlobalSearchResult) {
        guard resultsAreCurrent else { return }
        onSelect(item)
        dismiss()
    }

    /// NEU: Wird von Enter im Suchfeld ausgelöst – öffnet die MARKIERTE
    /// Zeile (nicht zwingend die erste, falls per Pfeiltaste umgeschaltet
    /// wurde). Fällt auf den ersten Treffer zurück, falls aus irgendeinem
    /// Grund noch nichts markiert ist.
    private func selectHighlightedResult() {
        guard resultsAreCurrent else { selectWhenReady = true; return }
        let target = flatResults.first { $0.id == highlightedResultID } ?? flatResults.first
        guard let target else { return }
        select(target)
    }

    /// NEU: Verschiebt die Markierung um `offset` Positionen innerhalb von
    /// `flatResults`, gruppenübergreifend. `wraps` steuert, was am Rand
    /// der Liste passiert: `false` (Pfeiltasten) bleibt einfach am Rand
    /// stehen, `true` (Tab/Shift+Tab) springt stattdessen ans jeweils
    /// andere Ende – analog zu Tab-Reihenfolgen in klassischen macOS-
    /// Formularen, wo Tab am letzten Feld ebenfalls wieder vorne beginnt.
    private func moveHighlight(by offset: Int, wraps: Bool = false) {
        guard resultsAreCurrent, !flatResults.isEmpty else { return }
        guard let currentIndex = flatResults.firstIndex(where: { $0.id == highlightedResultID }) else {
            highlightedResultID = flatResults.first?.id
            return
        }
        let rawIndex = currentIndex + offset
        let newIndex: Int
        if wraps {
            newIndex = ((rawIndex % flatResults.count) + flatResults.count) % flatResults.count
        } else {
            newIndex = min(max(0, rawIndex), flatResults.count - 1)
        }
        highlightedResultID = flatResults[newIndex].id
    }

    @ViewBuilder
    private func emptyState(text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.appFont(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func resultRow(_ item: GlobalSearchResult, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.iconName)
                .foregroundStyle(item.iconColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.appFont(size: 13))
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // NEU: Dezenter Hinweis, dass diese Zeile per Enter geöffnet
            // wird – erscheint nur bei der markierten Zeile, analog zu
            // Spotlight/Finder-artigen Quick-Open-Listen.
            if isHighlighted {
                Image(systemName: "return")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        // NEU: Markierte Zeile bekommt einen dezenten, abgerundeten
        // Akzentfarb-Hintergrund – gleiches visuelles Muster wie die
        // Selection-Hervorhebung in `SidebarView`/`AssetRowView`
        // (`Color.accentColor.opacity(...)`), nur eben rein automatisch
        // statt durch einen Klick gesetzt.
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHighlighted ? Color.accentColor.opacity(0.15) : Color.clear)
        )
    }
}
