import SwiftUI
import AppKit

/// NEU (Einstellungen-Ausbau): Das Einstellungsfenster.
///
/// AUFBAU: links eine feste Leiste mit allen Bereichen (samt Suchfeld),
/// rechts ausschließlich der ausgewählte Bereich. Vorher lagen ALLE
/// Einstellungen in einer einzigen, fortlaufend scrollenden Liste – bei
/// inzwischen fünfzehn Themen bedeutete das, zum Ändern einer einzelnen
/// Rechnungs-Vorgabe erst an Dateisystem, Epidemic Sound und Pinnwand
/// vorbeizuscrollen. Das ist jetzt vorbei, und weitere Einstellungen
/// lassen sich ergänzen, ohne dass das Fenster unübersichtlicher wird.
///
/// Der Zustand der Einstellungen selbst lebt in `AppSettingsStore.shared`
/// (siehe Models/AppSettings.swift) und wird hier nur gelesen/gebunden.
/// Diese Ansicht hält bewusst KEINE eigene Kopie der Werte – sonst gäbe es
/// zwei Wahrheiten, die auseinanderlaufen könnten.
struct SettingsView: View {

    @Environment(ProjectManager.self) private var projectManager
    @Environment(MediaLibraryManager.self) private var mediaLibraryManager

    /// NEU: `@State` auf die gemeinsam genutzte Instanz. Bei einem
    /// `@Observable`-Typ ist das der richtige Weg, um Änderungen
    /// mitzubekommen, ohne den Wert zu kopieren.
    @State private var settings = AppSettingsStore.shared

    @State private var selectedSection: SettingsSection? = .general
    @State private var searchText = ""
    /// NEU: Der zuletzt ohne aktive Suche gewählte Bereich. Wird gebraucht,
    /// damit das Leeren des Suchfelds zum vorherigen Bereich zurückführt,
    /// statt beim ersten Eintrag der Liste zu landen – beim Suchen springt die
    /// Auswahl ja zwangsläufig auf einen Treffer.
    @State private var lastChosenSection: SettingsSection = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedSection) {
                ForEach(visibleGroups, id: \.self) { group in
                    Section(group) {
                        ForEach(sections(in: group)) { section in
                            Label(section.title, systemImage: section.icon)
                                .tag(section)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                // NEU: Hinweis statt leerer Fläche, wenn die Suche nichts
                // findet – sonst bliebe links eine unerklärte leere Liste
                // stehen.
                if visibleGroups.isEmpty {
                    Text("Kein Bereich gefunden")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 225, max: 280)
        } detail: {
            Form {
                switch selectedSection ?? .general {
                case .general:
                    GeneralSettingsSection()
                case .appearance:
                    AppearanceSettingsSection()
                case .sidebar:
                    SidebarSettingsSection()
                case .lists:
                    ListSettingsSection()
                case .projects:
                    ProjectSettingsSection()
                case .timer:
                    TimerSettingsSection()
                case .invoices:
                    InvoiceDefaultSettingsSection()
                case .invoiceNumbering:
                    InvoiceNumberingSettingsSection()
                case .invoiceIdentity:
                    InvoiceIdentitySettingsSection()
                case .money:
                    MoneySettingsSection()
                case .library:
                    LibrarySettingsSection()
                case .pinboard:
                    PinboardSettingsSection()
                case .delight:
                    DelightSettingsSection()
                case .files:
                    FileSettingsSection()
                case .database:
                    DatabaseSettingsSection()
                case .advanced:
                    AdvancedSettingsSection()
                }
            }
            // `.grouped` ist derselbe abgerundete Karten-Look, den auch
            // macOS' eigene Systemeinstellungen verwenden – jede `Section`
            // bekommt dadurch automatisch ihre eigene Kartenfläche samt
            // sauberem Innenabstand.
            .formStyle(.grouped)
            .navigationTitle((selectedSection ?? .general).title)
        }
        .searchable(
            text: $searchText,
            placement: .sidebar,
            prompt: "Einstellungen durchsuchen"
        )
        // NEU: Fällt die aktuell gewählte Seite durch die Suche heraus,
        // springt die Auswahl automatisch auf den ersten Treffer. Ohne das
        // bliebe rechts ein Bereich stehen, der links gar nicht mehr
        // sichtbar ist – das wirkt wie ein Fehler.
        .onChange(of: searchText) { _, _ in
            keepSelectionInsideFilter()
        }
        // NEU: Jede Auswahl, die der Nutzer selbst trifft, wird gemerkt –
        // aber nur, solange keine Suche läuft (siehe `lastChosenSection`).
        .onChange(of: selectedSection) { _, newValue in
            guard let newValue, searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            lastChosenSection = newValue
        }
        // NEU: Beim Verlassen des Fensters die noch ausstehenden
        // (verzögerten) Schreibvorgänge sofort abschließen – sonst könnte
        // eine Änderung, die unmittelbar vor dem Schließen gemacht wurde,
        // im Verzögerungsfenster verloren gehen.
        .onDisappear {
            settings.flush()
        }
        .frame(minWidth: 820, minHeight: 620)
    }

    // MARK: - Bereichsauswahl

    private var visibleSections: [SettingsSection] {
        SettingsSection.allCases.filter { $0.matches(searchText) }
    }

    private var visibleGroups: [String] {
        // Reihenfolge der Bereiche beibehalten, keine alphabetische
        // Sortierung: Die inhaltliche Abfolge (erst Oberfläche, dann
        // Arbeitsweise, dann Buchhaltung, dann Daten) ist selbst eine
        // Orientierungshilfe.
        var result: [String] = []
        for section in visibleSections where !result.contains(section.group) {
            result.append(section.group)
        }
        return result
    }

    private func sections(in group: String) -> [SettingsSection] {
        visibleSections.filter { $0.group == group }
    }

    private func keepSelectionInsideFilter() {
        // Passt die aktuelle Auswahl noch zum Suchbegriff, bleibt alles, wie
        // es ist.
        if let current = selectedSection, current.matches(searchText) { return }

        // Sonst: zurück zum zuletzt selbst gewählten Bereich, wenn er noch
        // passt (das ist der Fall, sobald die Suche geleert wird) – andernfalls
        // der erste Treffer.
        if lastChosenSection.matches(searchText) {
            selectedSection = lastChosenSection
        } else {
            selectedSection = visibleSections.first
        }
    }
}
