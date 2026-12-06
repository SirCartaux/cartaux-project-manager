import SwiftUI
// NEU (Bugfix "Drag wird nicht mal gestartet" / "Drop passiert nichts"):
// Für `NSItemProvider`/`NSPasteboard.PasteboardType` im manuell gebauten
// Drag-Payload unten (`.onDrag`, siehe `projectRow`).
import AppKit
import UniformTypeIdentifiers

// MARK: - Card-Zeilen (Schritt 3a des Sidebar-/Projektlisten-Redesigns)

/// NEU (Schritt 3a): Card-Zeile für ein Projekt, im "Hover-Lift-Karte"-Look
/// (siehe `HoverLiftCardModifier`). Ersetzt die bisherige reine `Text` +
/// `listRowBackground(project.effectiveIsActive ? .green.opacity(0.15) : .clear)`-
/// Darstellung: Status wird jetzt über einen schmalen farbigen Streifen am
/// linken Rand kommuniziert statt über die komplette Flächenfärbung (die
/// sich bisher mit der Auswahl-Farbe unangenehm überlagert hat, siehe Plan
/// Abschnitt 4.1). GEÄNDERT: Das ursprünglich zusätzliche Icon-Badge vor
/// dem Namen wurde wieder entfernt – der Status-Streifen allein reicht.
///
/// Eigener `View`-Typ statt `@ViewBuilder`-Funktion in `ProjectListView`,
/// da für den lokalen Hover-Zustand `@State` benötigt wird (analog zum
/// Vorbild `AssetItemView` in `ProjectDetailView.swift`).
private struct ProjectCardRow: View {
    let project: Project
    // GEÄNDERT (Performance, 2026-10-12): `isSelected` kommt NICHT mehr von
    // außen, sondern wird hier aus dem Auswahl-Spiegel gelesen.
    //
    // ⚠️ WARUM: Vorher rechnete der Content-Closure der `List` den Wert aus
    // (`selectedItem?.id == project.id`) – damit hing die ganze Liste an der
    // Auswahl, und jeder Klick ließ alle Zeilen neu bauen und neu vermessen
    // (siehe `SelectionMirror` für die Messung). Jetzt liest die Zeile ihn in
    // IHREM Body: Es zeichnen nur die zwei betroffenen Zeilen neu.
    @Environment(SelectionMirror.self) private var selection: SelectionMirror?

    private var isSelected: Bool { selection?.itemRow(for: project.id).isSelected ?? false }

    /// NEU (Buchstaben-Welle): Der Puls gehört DIESER Zeile. Er wird
    /// ausschließlich hier gelesen und geschrieben – die Liste kennt weder
    /// die ID der zuletzt geklickten Zeile noch einen globalen Zähler.
    /// Dadurch löst ein Klick keine Neuauswertung von `ProjectListView`,
    /// `ForEach` oder `projectRow` aus.
    @State private var letterJumpPulse = 0

    /// Meldet den Klick an den zentralen Handler der Liste und liefert
    /// `true`, wenn dieser Klick akzeptiert wurde (dann pulsiert die Zeile).
    /// Der Handler bleibt in `ProjectListView`, weil er die Auswahl und den
    /// Arbeitsablauf steuert.
    let onActivate: () -> Bool
    // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben): Wird
    // aufgerufen, sobald ein Asset-Drag (siehe `DraggedAssetReference`) auf
    // DIESER Zeile losgelassen wurde. Das eigentliche Verschieben passiert
    // im Aufrufer (`ProjectListView.projectRow`), diese Zeile kennt weder
    // ProjectManager noch den Kunden.
    let onAssetDrop: (DraggedAssetReference) -> Void
    // NEU (Inline-Umbenennen): Der Kontextmenü-Eintrag schaltet nur noch den
    // Bearbeitungsmodus DIESER Zeile ein; `onRename` bekommt den getippten
    // Namen zum Speichern – vorher öffnete hier ein `.alert`.
    let isRenaming: Binding<Bool>
    let onRename: (String) -> Void
    /// NEU (2026-09-30): Für den Info-Modus (⌘I) – siehe
    /// `InfoSummaryBuilder`. Die Zeile bekommt die Zusammenfassung von aussen
    /// (der Kundenname wird gebraucht), gemeldet wird sie hier.
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController

    /// NEU (2026-09-30): Die Zusammenfassung für den Info-Modus (⌘I). Als
    /// Closure, weil der Kundennname hier nicht bekannt ist – er wird für
    /// die Datei-Größen gebraucht (siehe `InfoSummaryBuilder.project`).
    var infoSummary: (() -> InfoSummary)? = nil

    /// NEU (Wunsch 2026-10-12): Wird gerufen, sobald die Maus über dieser
    /// Zeile steht – der Aufrufer bereitet das Projekt dann im Hintergrund vor
    /// (Titelbreiten für die Zeilenpackung + die Foto-Thumbnails der
    /// Wurf-Animation), damit der Klick danach sofort steht. Die Zeile selbst
    /// weiß wie bei `infoSummary` nicht, welcher Kunde das ist.
    var onHoverStart: (() -> Void)? = nil

    @State private var isHovering: Bool = false
    // NEU: True, solange ein passender Asset-Drag über dieser Zeile
    // schwebt – rein visuell (siehe `borderColor`/`borderLineWidth`),
    // gesetzt vom AppKit-Drop-Ziel im `.background` unten.
    @State private var isDropTargeted: Bool = false

    /// NEU (Einstellungen-Ausbau): Die Zusatzangaben der Projektzeile sind
    /// einstellbar (siehe `ListSettings`). Bewusst HIER gelesen und nicht
    /// als Parameter hereingereicht – es sind reine Darstellungs-Schalter
    /// ohne Bezug zu einem einzelnen Projekt.
    private var listSettings: ListSettings { AppSettingsStore.shared.data.list }

    /// NEU: Kleine Zusatzangabe rechts in der Zeile (Zeit, Dateianzahl,
    /// Datum).
    private func infoBadge(systemImage: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: 9))
            Text(text)
                .font(.appFont(size: 10))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
    }

    /// NEU: Die Zeitangabe als „H:MM“. Eine reine Sekundenzahl wäre in einer
    /// Listenspalte unbrauchbar, und Sekunden interessieren bei einer
    /// Projektzeit niemanden.
    private static func timerText(_ duration: TimeInterval) -> String {
        let totalMinutes = Int(duration) / 60
        return "\(totalMinutes / 60):\(String(format: "%02d", totalMinutes % 60))"
    }

    /// NEU: Kurzes Datum („28.09.2026“).
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    /// Statusfarbe: Grün für aktive, gedimmtes Grau für inaktive Projekte.
    /// Wird für den Status-Streifen genutzt.
    private var statusColor: Color {
        project.effectiveIsActive ? .green : .secondary
    }

    /// Rahmenfarbe für Drop-Ziel > Auswahl > Hover > Normal.
    /// GEÄNDERT (Modernisierung): siehe `ClientCardRow.borderColor` –
    /// Haarstrich statt grauer Linie, Farbe nur noch für Auswahl/Drop.
    private var borderColor: Color {
        if isDropTargeted {
            return Color.green.opacity(0.8)
        } else if isSelected {
            return Color.accentColor.opacity(0.55)
        } else if isHovering {
            return Color.primary.opacity(0.14)
        } else {
            return Color.primary.opacity(0.06)
        }
    }

    private var borderLineWidth: CGFloat {
        if isDropTargeted { return 1.5 }
        return 1
    }

    var body: some View {
        HStack(spacing: 9) {
            // Status-Streifen: ersetzt die vorherige volle Flächenfärbung,
            // bleibt aber auf einen Blick lesbar (Kanban-Karten-Optik).
            // GEÄNDERT (Modernisierung): als Kapsel mit abgerundeten Enden
            // und weichem Schein bei aktiven Projekten – der frühere eckige
            // Balken wirkte wie ein Tabellen-Element.
            Capsule(style: .continuous)
                .fill(statusColor.opacity(project.effectiveIsActive ? 0.95 : 0.28))
                .frame(width: 3)
                .padding(.vertical, 3)
                .shadow(
                    color: statusColor.opacity(project.effectiveIsActive ? 0.5 : 0),
                    radius: 3
                )

            InlineRenameText(
                text: project.name,
                font: .appFont(size: 13, weight: .medium),
                isEditing: isRenaming,
                onCommit: onRename,
                // NEU: Die Buchstaben springen beim Klicken nacheinander
                // (siehe `LetterWaveText`).
                letterJumpPulse: letterJumpPulse
            )

            Spacer(minLength: 0)

            // NEU (Einstellungen-Ausbau): Zusatzangaben rechts in der Zeile.
            // Reihenfolge bewusst von „arbeitsspezifisch“ nach „metadaten-
            // artig“: die gestoppte Zeit ist die wichtigste Angabe, das
            // Datum die entbehrlichste (es steht ohnehin in der
            // Tagesüberschrift, wenn die Gruppierung eingeschaltet ist).
            if listSettings.showTimerBadge, project.timerTotalDuration >= 60 {
                infoBadge(systemImage: "timer", text: Self.timerText(project.timerTotalDuration))
            }
            if listSettings.showAssetCount, !project.assets.isEmpty {
                infoBadge(systemImage: "doc.on.doc", text: "\(project.assets.count)")
            }
            if listSettings.showProjectDate, project.projectDate != nil {
                infoBadge(systemImage: "calendar", text: Self.shortDateFormatter.string(from: project.effectiveDate))
            }
        }
        .padding(.vertical, 7 + AppSettingsStore.shared.data.appearance.rowDensity.extraVerticalPadding)
        .padding(.horizontal, 10)
        // NEU (Timer-Puls): Läuft in diesem Projekt gerade ein Timer, legt
        // sich ein roter Ring um die Zeile und pulsiert – siehe
        // `RunningTimerPulse.swift` für die ausführliche Begründung, warum
        // der Ring nach innen versetzt ist und wie er sich mit Rahmen,
        // Auswahl und Hover-Lift verträgt.
        //
        // WICHTIG – REIHENFOLGE: Der Puls liegt VOR `.hoverLiftCard(...)`,
        // also innerhalb des Modifiers. Nur so wird er vom Hover-Lift (dem
        // 0,8-%-Zoom) und vom Klick-Sprung der Karte mitbewegt. Andersherum
        // (nach dem Modifier) würde die Karte beim Überfahren minimal
        // wachsen, der Ring bliebe aber stehen und läge an den Rändern
        // sichtbar daneben.
        .runningTimerPulse(
            project.isTimerRunning,
            cornerRadius: AppSettingsStore.shared.data.appearance.cardCornerRadius
        )
        // Sehr blasse Zusatz-Tönung bei Auswahl (analog `selectionFillColor`
        // im Vorbild) – zusätzlich zum Rahmen, nicht als Ersatz dafür.
        .hoverLiftCard(
            isActive: isHovering,
            borderColor: borderColor,
            borderLineWidth: borderLineWidth,
            tintColor: isDropTargeted
                ? Color.green.opacity(0.12)
                : (isSelected ? Color.accentColor.opacity(0.10) : .clear),
            // NEU (Klick-Rückmeldung): löst den kurzen Zoom-Puls beim
            // Anklicken aus (siehe `HoverLiftCardModifier.isSelected`).
            isSelected: isSelected
        )
        // WICHTIG: `.scrollSafeHover` statt `.onHover` – diese Zeile liegt
        // in einer `List` (NSTableView dahinter), siehe Plan Abschnitt 1.
        .contentShape(Rectangle())
        .scrollSafeHover { hovering in
            isHovering = hovering
            // NEU (Wunsch 2026-10-12): Überfahren ist der Vorlauf für den
            // Klick – das Projekt wird vorbereitet, während man es ansieht.
            // Die Beruhigung („nicht bei jedem Vorbeifahren") steckt im
            // Vorlader selbst, siehe `StartupPreloader.scheduleHoverWarm`.
            if hovering { onHoverStart?() }
            // NEU (2026-09-30): Im Info-Modus zeigt das Panel die Zahlen
            // dieses Projekts, solange die Maus über der Zeile steht.
            // Ohne `infoSummary` (Aufrufer ohne Info) passiert hier nichts.
            if let infoSummary {
                assetInfoTooltipController.reportHover(hovering, makeSummary: infoSummary)
            }
        }
        // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben):
        // Unsichtbares AppKit-Drop-Ziel für den eigenen
        // `cartauxAssetReference`-Pasteboard-Typ (siehe
        // `DraggedAssetReference.swift` für die ausführliche Begründung,
        // warum hier AppKit statt `.dropDestination`/`.onDrop` zum Einsatz
        // kommt).
        //
        // WICHTIG: Als `.background`, NICHT als `.overlay` – so bleibt die
        // NSView für den Drag-Zielsuchlauf in der View-Hierarchie
        // auffindbar, liegt aber nicht sichtbar über dem Karteninhalt. Sie
        // überschreibt zudem bewusst keine Maus-Methoden, sodass
        // `.onTapGesture`, `.contextMenu` und `.onDrag` der Zeile (siehe
        // `projectRow`) unverändert weiterfunktionieren.
        .background(
            AssetMoveDropTarget(
                isTargeted: $isDropTargeted,
                onDrop: onAssetDrop
            )
        )
        .animation(.easeOut(duration: 0.12), value: isDropTargeted)
        // NEU (Klick-Puls lokal): Die Geste liegt bewusst IN der Zeile –
        // sie schreibt ausschließlich den lokalen `letterJumpPulse` und
        // hängt nicht an einem beobachteten Wert der Liste. `.onTapGesture`
        // statt `Button`, damit `.draggable` den `mouseDown` behält.
        .onTapGesture {
            if onActivate() { letterJumpPulse &+= 1 }
        }
    }
}

// GEÄNDERT (Design-Überarbeitung der Geld-Zeilen): Die Darstellung von
// Rechnungs- und Geldzeilen liegt jetzt gebündelt in `LedgerRow` (siehe
// Design/LedgerRow.swift). Der Grund steht dort ausführlich – kurz: drei
// konkurrierende Farbelemente (Streifen, Badge, Pille) und zwei
// unterschiedlich hohe Zeilenarten machten die Liste unharmonisch.

/// GEÄNDERT: War vorher ein `Capsule()`-Pill mit dezentem Hintergrund
/// (siehe Schritt 3b). Auf Nutzerwunsch jetzt schlichter Fließtext ohne
/// Hintergrundform – Großschreibung/Tracking/Sekundärfarbe bleiben, nur
/// `.background(Capsule()...)` und das dafür nötige Padding entfallen.
/// Schriftgröße minimal reduziert (10 -> 9), da der Text ohne umgebende
/// Pillenform sonst optisch etwas zu präsent wirkt.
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

struct ProjectListView: View {
    @Environment(ProjectManager.self) private var projectManager
    let clientId: UUID
    // GEÄNDERT: War vorher `@Binding var selectedProject: Project?` –
    // die Liste zeigt jetzt Projekte UND Rechnungen gemischt an (siehe
    // ProjectListItem), daher muss auch die Selection beide Typen abdecken
    // können. Wird von ContentView durchgereicht (siehe dort).
    @Binding var selectedItem: ProjectListItem?
    // NEU: Wird jetzt von ContentView gesteuert, damit das Tastenkürzel "p"
    // (siehe ContentView) dasselbe Popup öffnen kann wie der "+"-Button.
    @Binding var showingAddProject: Bool
    // NEU: Analog zu `showingAddProject`, für "Neue Rechnung" (Tastenkürzel
    // ⌘R, siehe ContentView).
    @Binding var showingAddInvoice: Bool
    
    @State private var newProjectName = ""
    
    // States für Umbenennen & Löschen (Projekte)
    // GEÄNDERT (Inline-Umbenennen): nur noch die ID des Projekts, dessen Name
    // gerade direkt in der Zeile bearbeitet wird.
    @State private var renamingProjectID: UUID?
    /// NEU (Wunsch 2026-10-03): Für die Erkennung des DOPPELklicks.
    ///
    /// ⚠️ WARUM VON HAND UND NICHT MIT `.onTapGesture(count: 2)`: Diese Zeile hat
    /// schon eine Einfach-Klick-Geste (Auswahl), und SwiftUI löst zwei Gesten
    /// auf derselben Fläche nicht zuverlässig nacheinander auf – der Einfachklick
    /// würde beim Doppelklick mitfeuern und die Auswahl wieder umschalten. Hier
    /// wird – wie in `MediaFileTileView` – selbst gemessen, mit GENAU der
    /// Doppelklick-Zeit des Systems (`NSEvent.doubleClickInterval`).
    ///
    /// ⚠️ BUGFIX (2026-10-03, „ein einfacher Klick startet den Arbeitsablauf"):
    /// Die Entscheidung liegt in `ClickSequenceDetector`. Die frühere reine
    /// Zeitmessung an dieser Stelle konnte den Fehler nicht verhindern – siehe
    /// die ausführliche Begründung in `ClickSequenceDetector`.
    ///
    /// Ziel der Erkennung ist die PROJEKT-ID: Zwei Klicks auf verschiedene
    /// Zeilen sind nie ein Doppelklick, auch wenn sie schnell hintereinander
    /// kommen. Der Detektor lebt deshalb im zentralen
    /// `ProjectListInteractionController` und NICHT in den Zeilen.
    
    @State private var projectToDelete: Project?
    @State private var showingDeleteAlert = false

    // NEU (Performance): Der Klick-Zustand liegt in einem NICHT
    // beobachtbaren Referenztyp. Vorher waren `clickedProjectID` und
    // `projectClickPulse` `@State` der Liste – jeder akzeptierte Klick
    // invalidierte damit den kompletten Listen-Body (inkl. Neuaufbau von
    // `ForEach`/`projectRow`). Den sichtbaren Puls besitzt jetzt die Zeile
    // selbst, siehe `ProjectCardRow.letterJumpPulse`.
    @State private var interaction = ProjectListInteractionController()
    
    // NEU: States für "Datum ändern..." (Kontextmenü-Eintrag, Projekte)
    @State private var projectToEditDate: Project?
    @State private var editDateInput: Date = Date()
    @State private var showingDateEditSheet = false

    // NEU: State für "Rechnung löschen..." (Kontextmenü-Eintrag, Rechnungen)
    @State private var invoiceToDelete: Invoice?
    @State private var showingInvoiceDeleteAlert = false

    // NEU (Geld-eintragen-Feature): Analog für einen Betrag ohne Rechnung.
    @State private var moneyEntryToDelete: MoneyEntry?
    @State private var showingMoneyEntryDeleteAlert = false

    // NEU (Feature „Überall mit ⌘⌫ löschen"): Der Verteiler für die beiden
    // Lösch-Tastenkürzel – siehe `KeyboardActionController`.
    @Environment(KeyboardActionController.self) private var deleteController
    
    /// NEU (2026-09-30): Für den Info-Modus (⌘I) – siehe
    /// `InfoSummaryBuilder` und `AssetInfoTooltipController`.
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController

    private var client: Client? {
        projectManager.clients.first(where: { $0.id == clientId })
    }
    
    // GEÄNDERT: Ersetzt das bisherige `groupedProjects` – gruppiert jetzt
    // Projekte UND Rechnungen des Kunden GEMEINSAM nach Kalendertag
    // (`ProjectListItem.sortDate`), gleiches Gruppierungs-/Sortiermuster
    // wie zuvor (`sortName` als Tiebreaker bei exakt gleichem Zeitstempel).
    // Wird bei jedem Render neu berechnet – dadurch sortiert sich die
    // Liste nach jeder Änderung automatisch neu ein.
    //
    // GEÄNDERT (Einstellungen-Ausbau): Sortierung, Gruppierung und das
    // Ausblenden inaktiver Projekte folgen jetzt den Einstellungen (siehe
    // `ListSettings`). Der Tag ist deshalb OPTIONAL: `nil` bedeutet
    // „keine Tagesüberschrift“ – das ist der Fall, wenn die Gruppierung
    // abgeschaltet ist. Bewusst derselbe Rückgabetyp statt eines zweiten
    // Listenaufbaus daneben: Eine parallele, flache Variante wäre eine
    // zweite Stelle, an der Sortierung und Filter gepflegt werden müssten.
    /// Vorberechnete, nach Kalendertag gruppierte Liste.
    ///
    /// GEÄNDERT (Performance): Die Berechnung liegt in einem begrenzten
    /// Snapshot-Cache (`ProjectListSnapshotStore`) und hängt an einem
    /// Schlüssel, der alle darstellungsrelevanten Eingaben enthält –
    /// insbesondere `ProjectManager.dataRevision`, damit Umbenennen,
    /// Datums- oder Statuswechsel auch bei GLEICHER Anzahl ungültig machen.
    /// Eine reine Auswahl-/Hover-/Puls-Änderung ändert keinen dieser Werte
    /// und liest damit nur noch den fertigen Snapshot.
    private var groupedItems: [ProjectListDayGroup] {
        guard let client = client else { return [] }
        let listSettings = AppSettingsStore.shared.data.list
        let calendar = Calendar.current
        let key = ProjectListSnapshotStore.Key.make(
            clientID: client.id,
            dataRevision: projectManager.dataRevision,
            settings: listSettings,
            calendar: calendar
        )
        return ProjectListSnapshotStore.shared.snapshot(for: key) {
            ProjectListSnapshotBuilder.build(client: client, settings: listSettings, calendar: calendar)
        }
    }
    
    // (Beschriftung der Section-Header kommt aus der gemeinsamen
    // Hilfsfunktion `formattedDayHeader(for:)` in DateGroupingHelpers.swift –
    // dieselbe wird auch von ActiveProjectsView genutzt.)

    // MARK: - Farb-Abstufung der Geldwerte

    /// NEU: Der Farbanteil eines Geldwerts vom übergebenen Datum – die Regel
    /// steht in `MoneyFreshness`. Kurzfassung: heute = volle Farbe, ein Jahr
    /// und älter = grau, dazwischen linear.
    ///
    /// GEÄNDERT: Vorher wurde hier ein kundenbezogener Stichtag ermittelt
    /// (die neueste Rechnung). Der Bezugspunkt ist jetzt für alle Kunden
    /// derselbe – der heutige Tag –, deshalb ist hier keine Vorarbeit mehr
    /// nötig.
    private func moneyFreshness(for date: Date) -> Double {
        MoneyFreshness.factor(for: date)
    }

    // ENTFERNT (Design-Überarbeitung): Der hier früher stehende
    // `currencyFormatter` wird nicht mehr gebraucht – die Beträge formatiert
    // jetzt `LedgerRow` selbst, und zwar bewusst über
    // `MoneyFormatting.amountOnly(_:currency:)` statt über einen fest auf
    // de_DE gesetzten Formatter. So kann in derselben Liste auch ein
    // Dollar-Betrag korrekt aussehen.

    var body: some View {
        Group {
            if let client = client {
                // GEÄNDERT: Statt `ForEach(group.projects)` jetzt
                // `ForEach(group.items)` über den gemeinsamen
                // `ProjectListItem`-Typ, mit einem `switch` pro Zeile
                // zwischen Projekt- und Rechnungs-Darstellung.
                // GEÄNDERT (Design-Angleichung an SidebarView): Bewusst
                // KEIN `List(selection: $selectedItem)` mehr. Mit
                // `List(selection:)` zeichnet AppKit zusätzlich zu unserer
                // eigenen `ProjectCardRow`/`InvoiceCardRow`-Umrandung noch
                // die systemeigene, satt-blaue "Bubble"-Selektionsfläche
                // hinter der Zeile – das war die vom Nutzer gemeinte
                // "Apple-Markierung". Die Auswahl läuft jetzt komplett
                // manuell über `selectedItem` (per `Button` in
                // `projectRow`/`invoiceRow` gesetzt) und wird rein über den
                // Rahmen/die Tönung der Card selbst angezeigt – exakt
                // dasselbe Muster wie `SidebarView.ClientCardRow`.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groupedItems) { group in
                            if let day = group.day {
                                DayHeaderPill(title: formattedDayHeader(for: day))
                                    .padding(.top, 3)
                                    .padding(.horizontal, 8)
                            }
                            ForEach(group.items) { item in
                                Group {
                                    switch item {
                                    case .project(let project):
                                        projectRow(project, client: client)
                                    case .invoice(let invoice):
                                        invoiceRow(invoice, client: client)
                                    case .moneyEntry(let entry):
                                        moneyEntryRow(entry, client: client)
                                    }
                                }
                                .padding(.vertical, 3)
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Projekte und Buchungen")
                }
                .scrollEdgeEffectHidden(true, for: .top)
                .navigationTitle(client.name)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: { showingAddProject = true }) {
                            Label("Neues Projekt", systemImage: "plus")
                        }
                        .help("Neues Projekt anlegen")
                    }
                    // NEU: Zweiter Toolbar-Button "Neue Rechnung" (siehe
                    // Feature-Plan, Abschnitt 6.1).
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: { showingAddInvoice = true }) {
                            Label("Neue Rechnung", systemImage: "eurosign.circle")
                        }
                        .help("Neue Rechnung erstellen")
                    }
                }
                .alert("Neues Projekt", isPresented: $showingAddProject) {
                    TextField("Name des Projekts", text: $newProjectName)
                    Button("Abbrechen", role: .cancel) { newProjectName = "" }
                    Button("Erstellen") {
                        if let newProject = projectManager.addProject(name: newProjectName, to: client) {
                            // NEU (Einstellungen-Ausbau): Ob direkt in das neue
                            // Projekt gesprungen wird, ist einstellbar (siehe
                            // `ProjectSettings.openNewProjectImmediately`).
                            if AppSettingsStore.shared.data.projects.openNewProjectImmediately {
                                selectedItem = .project(newProject)
                            }
                        }
                        newProjectName = ""
                    }
                } message: {
                    // NEU (Einstellungen-Ausbau): Der Hinweis richtet sich
                    // danach, was tatsächlich passiert (siehe
                    // `ProjectSettings.copyTemplateOnCreate`) – sonst
                    // verspricht er etwas, das gar nicht geschieht.
                    Text(AppSettingsStore.shared.data.projects.copyTemplateOnCreate
                        ? "Das Premiere-Pro-Template wird automatisch in den neuen Ordner kopiert."
                        : "Es wird ein leerer Projektordner angelegt (Vorlage kopieren ist in den Einstellungen abgeschaltet).")
                }
                // NEU: Sheet zum Erstellen einer neuen Rechnung.
                .sheet(isPresented: $showingAddInvoice) {
                    InvoiceEditorView(
                        client: client,
                        onCreate: { newInvoice in
                            selectedItem = .invoice(newInvoice)
                        },
                        // NEU (Geld-eintragen-Feature): Wurde im selben
                        // Fenster stattdessen ein Betrag ohne Rechnung
                        // erfasst, wird dieser Eintrag ausgewählt – exakt
                        // dasselbe Verhalten wie bei einer neuen Rechnung.
                        onMoneyEntryCreated: { newEntry in
                            selectedItem = .moneyEntry(newEntry)
                        }
                    )
                    .environment(projectManager)
                }
                // ENTFERNT (Inline-Umbenennen): Der frühere "Projekt
                // umbenennen"-Alert ist entfallen – der Name wird jetzt
                // direkt in der Zeile bearbeitet (siehe `ProjectCardRow`).
                // NEU: Warnung beim Löschen des Projekts
                .alert("Projekt wirklich löschen?", isPresented: $showingDeleteAlert) {
                    Button("Abbrechen", role: .cancel) { projectToDelete = nil }
                    Button("Löschen", role: .destructive) {
                        if let project = projectToDelete {
                            deleteProject(project)
                        }
                        projectToDelete = nil
                    }
                } message: {
                    Text("Dadurch werden alle zugehörigen Dateien und der Projektordner unwiderruflich gelöscht.")
                }
                // NEU: Warnung beim Löschen einer Rechnung
                .alert("Rechnung wirklich löschen?", isPresented: $showingInvoiceDeleteAlert) {
                    Button("Abbrechen", role: .cancel) { invoiceToDelete = nil }
                    Button("Löschen", role: .destructive) {
                        if let invoice = invoiceToDelete {
                            deleteInvoice(invoice)
                        }
                        invoiceToDelete = nil
                    }
                } message: {
                    Text("Dieser Vorgang kann nicht rückgängig gemacht werden.")
                }
                // NEU (Geld-eintragen-Feature): Warnung beim Löschen eines
                // Betrags ohne Rechnung – gleiches Muster wie bei Rechnungen.
                .alert("Eintrag wirklich löschen?", isPresented: $showingMoneyEntryDeleteAlert) {
                    Button("Abbrechen", role: .cancel) { moneyEntryToDelete = nil }
                    Button("Löschen", role: .destructive) {
                        if let entry = moneyEntryToDelete {
                            deleteMoneyEntry(entry)
                        }
                        moneyEntryToDelete = nil
                    }
                } message: {
                    Text("Der Betrag verschwindet damit aus allen Summen. Dieser Vorgang kann nicht rückgängig gemacht werden.")
                }
                // NEU: Sheet zum Ändern des Projekt-Datums. Bewusst als
                // `.sheet` statt `.alert` – ein Datums-Auswahlmenü ist in
                // einem `.alert` auf macOS nicht zuverlässig nutzbar.
                .sheet(isPresented: $showingDateEditSheet) {
                    NavigationStack {
                        // GEÄNDERT (globales Datums-Menü): Das eigene Rad
                        // steht hier direkt in der Ansicht statt in einer
                        // `Form` mit dem großen Monatsblock des Systems –
                        // siehe Design/WheelDatePicker.swift.
                        WheelDatePicker(date: $editDateInput)
                            .frame(minWidth: 340, minHeight: 320)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.top, 10)
                            .navigationTitle("Datum ändern")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Abbrechen") {
                                    projectToEditDate = nil
                                    showingDateEditSheet = false
                                }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Speichern") {
                                    if let project = projectToEditDate {
                                        projectManager.updateProjectDate(project: project, in: client, newDate: editDateInput)
                                    }
                                    projectToEditDate = nil
                                    showingDateEditSheet = false
                                }
                            }
                        }
                    }
                    .frame(minWidth: 320, minHeight: 380)
                }
                // NEU (Feature „Überall mit ⌘⌫ löschen"): Diesen Bereich beim
                // Verteiler an- und wieder abmelden – siehe
                // `syncDeleteTarget()`.
                .onAppear { syncDeleteTarget() }
                // GEÄNDERT (Performance, 2026-10-12): Vorher stand hier
                // `.onChange(of: selectedItem?.id)` – das las die Auswahl im
                // BODY dieser Liste und hing sie damit an jede
                // Auswahländerung. Der kleine Wächter liest den Spiegel
                // statt der Liste und meldet die Änderung nur (siehe
                // `SelectionChangeObserver`).
                .background { SelectionChangeObserver { syncDeleteTarget() } }
                .onDisappear { deleteController.remove(.list) }
            } else {
                Text("Kunde nicht gefunden")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Löschen

    /// NEU (Feature „Überall mit ⌘⌫ löschen"): Meldet dem Verteiler, ob hier
    /// gerade ein Eintrag ausgewählt ist und wie er zu löschen wäre.
    ///
    /// `withConfirmation` entscheidet nur über die RÜCKFRAGE (⌘⌫ = ja,
    /// ⇧⌘⌫ = nein) – die Bestätigungs-Alerts bleiben unverändert in dieser
    /// Datei. Das eigentliche Löschen steckt in den drei Funktionen darunter,
    /// die auch die Alerts benutzen: So können Rückfrage-Weg und
    /// Sofort-Weg nicht auseinanderlaufen.
    /// EIN Klick auf eine Projektzeile: auswählen bzw. abwählen – und beim
    /// ZWEITEN Klick innerhalb der System-Doppelklickzeit zusätzlich den
    /// Arbeitsablauf starten (siehe `startProjectWorkflow`).
    ///
    /// Die Frage „war das schon der zweite Klick?“ beantwortet
    /// `ClickSequenceDetector` (dort steht, warum die reine Zeitmessung dafür
    /// nicht gereicht hat). Hier steht nur, was aus den drei möglichen
    /// Auskünften folgt.
    /// - Returns: `true`, wenn der Klick akzeptiert wurde – nur dann spielt
    ///   die Zeile ihren lokalen Puls ab.
    private func handleProjectClick(_ project: Project, client: Client) -> Bool {
        let signpost = NavigationSignpost.begin("projectClick")
        defer { NavigationSignpost.end("projectClick", signpost) }

        // NEU (Inline-Umbenennen): Während der Name bearbeitet wird, darf
        // ein Klick nicht die Auswahl umschalten (siehe `ClientCardRow`).
        guard renamingProjectID != project.id else { return false }

        // Der Doppelklick-Detektor bleibt ZENTRAL (siehe
        // `ProjectListInteractionController`): Zwei Klicks auf verschiedene
        // Zeilen sind kein Doppelklick.
        let outcome = interaction.registerClick(target: project.id)

        // ⚠️ DERSELBE Klick, ein zweites Mal zugestellt: NICHTS tun. Genau hier
        // lag der gemeldete Fehler – die zweite Zustellung wurde als zweiter
        // Klick gedeutet und startete den ganzen Arbeitsablauf.
        guard outcome != .ignored else { return false }

        if outcome == .secondClick {
            // ⚠️ Das Projekt wird hier AUSDRÜCKLICH angezeigt: Der erste Klick
            // hat es ausgewählt – war es aber schon ausgewählt, hat er es
            // ABgewählt (siehe unten). Ein Doppelklick auf das gerade offene
            // Projekt würde es sonst schließen und gleichzeitig den
            // Arbeitsablauf starten.
            selectedItem = .project(project)
            deleteController.noteInteraction(in: .list)
            startProjectWorkflow(project, client: client)
            return true
        }

        // GEÄNDERT (Klick auf das bereits ausgewählte Projekt): Ein
        // erneuter Klick hebt die Auswahl wieder auf. Die Detailspalte
        // zeigt dann wieder die Pinnwand des Kunden (siehe `ContentView`:
        // ohne `selectedItem` folgt `ClientPinboardView`) – genau das
        // Verhalten, das die Kundenliste in der Seitenleiste schon hat.
        if selectedItem?.id == project.id {
            selectedItem = nil
        } else {
            selectedItem = .project(project)
        }
        // NEU (Feature „Überall mit ⌘⌫ löschen"): siehe `ProjectListView`.
        deleteController.noteInteraction(in: .list)
        NavigationSignpost.event("selectionMutated")
        return true
    }

    /// NEU (Wunsch 2026-10-03): EIN Doppelklick auf ein Projekt erledigt die
    /// vier Handgriffe, die man am Anfang einer Arbeitssitzung sonst
    /// nacheinander macht.
    ///
    /// Reihenfolge: ERST öffnen (der sichtbare Teil), DANN die Schalter – fällt
    /// einer davon aus (z. B. weil der Projektordner auf der Platte fehlt),
    /// steht der Grund als Meldung im Kopf der Detailansicht, und das bereits
    /// geöffnete Premiere-Projekt wird davon nicht wieder weggenommen.
    ///
    /// ⚠️ ALLES EINZELN NO-OP-SICHER: `startTimer` startet nicht neu, wenn der
    /// Timer schon läuft; `setTimerAutomatic(true, …)` schreibt nur bei einer
    /// echten Änderung; und die Wächter schalten ihrerseits erst aus, dann an,
    /// und melden einen Fehlschlag statt still nichts zu tun.
    /// ⚠️ `client` kommt als PARAMETER herein: Diese Ansicht hält ihn optional
    /// (`private var client: Client?`), weil die Liste auch ohne Kunde existiert.
    /// In der Zeile, aus der der Doppelklick kommt, ist er aber bereits
    /// ausgepackt – und nur dort gibt es den Doppelklick.
    private func startProjectWorkflow(_ project: Project, client: Client) {
        // 1. Premiere-Projekt öffnen – über `ExternalOpener`, damit der Start
        //    des Programms die Oberfläche nicht blockiert.
        if let premiereURL = FileSystemService.shared.premiereProjectURL(
            clientName: client.name,
            projectName: project.name
        ) {
            ExternalOpener.open(premiereURL)
        }

        // 2. Timer starten (No-Op, wenn er schon läuft).
        projectManager.startTimer(project: project, in: client)

        // 3. Timer-Automatik für dieses Projekt einschalten – damit der Timer
        //    beim Wechsel in andere Programme von selbst anhält und beim
        //    Zurückkommen von selbst weiterläuft.
        projectManager.setTimerAutomatic(true, project: project, in: client)

        // 4. Beide Wächter auf dieses Projekt richten: Fertige Downloads und
        //    neue Bilder wandern dann in diesen Projektordner.
        DownloadsWatchService.shared.activate(
            projectID: project.id,
            clientName: client.name,
            projectName: project.name
        )
        DownloadsWatchService.pictures.activate(
            projectID: project.id,
            clientName: client.name,
            projectName: project.name
        )
    }

    private func syncDeleteTarget() {
        // NEU (Einstellungen-Ausbau): Ob ⌘⌫ nachfragt, entscheiden die
        // Einstellungen – und zwar je Art des Eintrags verschieden (siehe
        // `GeneralSettings`). ⇧⌘⌫ löscht weiterhin in jedem Fall sofort.
        let general = AppSettingsStore.shared.data.general
        deleteController.update(
            .list,
            count: selectedItem == nil ? 0 : 1,
            // NEU (Wunsch 2026-10-02): Die Eingabetaste benennt den Eintrag
            // direkt in der Zeile um – aber nur ein PROJEKT. Rechnungen und
            // Geldeintragungen haben keinen Namen zum Umbenennen; ihre `rename`
            // bleibt `nil`, und genau daran erkennt der Verteiler, dass die
            // Taste hier nichts zu tun hat (er lässt sie dann durch).
            rename: {
                if case .project(let project) = selectedItem {
                    renamingProjectID = project.id
                }
            }
        ) { withConfirmation in
            switch selectedItem {
            case .project(let project):
                if withConfirmation, general.confirmsProjectDeletion {
                    projectToDelete = project
                    showingDeleteAlert = true
                } else {
                    deleteProject(project)
                }
            case .invoice(let invoice):
                if withConfirmation, general.confirmsInvoiceDeletion {
                    invoiceToDelete = invoice
                    showingInvoiceDeleteAlert = true
                } else {
                    deleteInvoice(invoice)
                }
            case .moneyEntry(let entry):
                if withConfirmation, general.confirmsInvoiceDeletion {
                    moneyEntryToDelete = entry
                    showingMoneyEntryDeleteAlert = true
                } else {
                    deleteMoneyEntry(entry)
                }
            case nil:
                break
            }
        }
    }

    /// Löscht das Projekt endgültig. War vorher direkt im Alert-Rumpf – jetzt
    /// hier, damit das Tastenkürzel denselben Weg nimmt (siehe
    /// `syncDeleteTarget`).
    private func deleteProject(_ project: Project) {
        guard let client else { return }
        if selectedItem?.id == project.id {
            selectedItem = nil
        }
        projectManager.deleteProject(project: project, in: client)
    }

    /// Siehe `deleteProject`.
    private func deleteInvoice(_ invoice: Invoice) {
        guard let client else { return }
        if selectedItem?.id == invoice.id {
            selectedItem = nil
        }
        projectManager.deleteInvoice(invoice: invoice, in: client)
    }

    /// Siehe `deleteProject`.
    private func deleteMoneyEntry(_ entry: MoneyEntry) {
        guard let client else { return }
        if selectedItem?.id == entry.id {
            selectedItem = nil
        }
        projectManager.deleteMoneyEntry(entry, in: client)
    }

    // MARK: - Zeilen

    @ViewBuilder
    private func projectRow(_ project: Project, client: Client) -> some View {
        // GEÄNDERT (Bugfix "Drag auf die Pinnwand geht nicht"): War vorher
        // ein einfacher `Button`, der `selectedItem` direkt selbst gesetzt
        // hat (siehe Git-Historie). Auf macOS gewinnt bei einem `Button`
        // aber zuverlässig dessen eigene Klick-Erkennung gegen die
        // `DragGesture`, die `.draggable(...)` intern verwendet – der
        // `mouseDown` wird bereits vom Button "verschluckt", bevor
        // `.draggable` überhaupt registriert, dass sich die Maus bewegt.
        // Ergebnis: Die Zeile lässt sich zwar weiterhin normal anklicken,
        // aber NIE aus der Liste herausziehen (kein Drag-Ghost, keine
        // Reaktion auf der Pinnwand-Seite trotz korrekt registriertem
        // `PinboardDropInteractionRepresentable`).
        //
        // Fix: Auswahl über `.onTapGesture` statt `Button` – das ist eine
        // reine `TapGesture`, die (anders als `Button`s interne Geste)
        // `.draggable`s eigener Geste nicht den `mouseDown` streitig macht.
        // `.contextMenu` (Rechtsklick) ist davon nicht betroffen, das läuft
        // über einen separaten Erkennungsweg.
        ProjectCardRow(
            project: project,
            // NEU (Klick-Puls lokal): Der Handler entscheidet, ob die Zeile
            // pulsiert; den Zähler hält und liest die Zeile selbst.
            onActivate: { handleProjectClick(project, client: client) },
            // NEU (Asset per Drag & Drop in ein anderes Projekt
            // verschieben): Ein auf dieser Zeile abgelegter Asset-Drag
            // wandert physisch UND im Modell in dieses Projekt (siehe
            // `ProjectManager.moveAssets(assetIDs:fromProject:toProject:client:)`).
            //
            // Zwei Absicherungen vorab:
            // - Der Payload muss zum AKTUELL angezeigten Kunden gehören.
            //   Kundenübergreifendes Verschieben ist bewusst nicht
            //   vorgesehen (`FileSystemService.moveAssetFile` kennt nur
            //   EINEN `clientName` für Quelle und Ziel), praktisch kann
            //   dieser Fall hier ohnehin nicht auftreten, da diese Liste
            //   immer nur die Projekte genau eines Kunden zeigt.
            // - Das Quellprojekt muss noch existieren. Drop auf das eigene
            //   Projekt fängt `moveAssets(...)` selbst als No-Op ab.
            onAssetDrop: { reference in
                guard reference.clientID == client.id,
                      let sourceProject = client.projects.first(where: { $0.id == reference.sourceProjectID })
                else { return }

                projectManager.moveAssets(
                    assetIDs: reference.assetIDs,
                    fromProject: sourceProject,
                    toProject: project,
                    client: client
                )
            },
            // NEU (Inline-Umbenennen): siehe `ProjectCardRow`.
            isRenaming: Binding(
                get: { renamingProjectID == project.id },
                set: { newValue in renamingProjectID = newValue ? project.id : nil }
            ),
            onRename: { newName in
                projectManager.renameProject(project: project, in: client, newName: newName)
            },
            // NEU (2026-09-30): Für den Info-Modus – der Kundenname wird für
            // die Datei-Größen gebraucht (siehe `InfoSummaryBuilder`).
            infoSummary: { InfoSummaryBuilder.project(project, clientName: client.name) },
            // NEU (Wunsch 2026-10-12): Vorladen beim Überfahren – siehe
            // `StartupPreloader.scheduleHoverWarm`.
            onHoverStart: { StartupPreloader.shared.scheduleHoverWarm(project: project, client: client) }
        )
        .contentShape(Rectangle())

        // BUGFIX (Status-Streifen aktualisiert sich nicht sofort): Solange
        // sich weder die ID noch die Position einer Zeile innerhalb von
        // `List(selection:)` + `NavigationLink(value:)` ändert, behandelt
        // SwiftUI/AppKit sie als "unverändert" und zeichnet sie nicht
        // zwangsläufig sofort neu – ein reiner Feldwechsel wie `isActive`
        // am selben Projekt reicht dafür nicht aus. Sichtbar wurde das als:
        // Der Status-Streifen links (grün/grau, siehe `ProjectCardRow.
        // statusColor`) blieb nach "Aktiv" toggeln im Kontextmenü auf dem
        // ALTEN Zustand stehen, bis man z.B. scrollte, die Auswahl
        // wechselte oder das Fenster resizte. Analoges Muster wie das
        // bestehende `.id(project.id)` in `ContentView.swift`, hier aber
        // zusätzlich an `effectiveIsActive` gekoppelt: Ändert sich der
        // Aktiv-Status, ist die `.id(...)` eine andere, SwiftUI erzeugt die
        // Zeile also garantiert frisch statt die alte weiterzuverwenden.
        .id("\(project.id)-\(project.effectiveIsActive)")
        // GEÄNDERT: Die Flächenfärbung übernimmt jetzt vollständig die
        // Card selbst (Status-Streifen + optionale Auswahl-Tönung) – die
        // `List` bekommt hier bewusst keinen eigenen Hintergrund mehr,
        // sonst würde das systemeigene Zeilen-Highlight die Karten-Optik
        // durchscheinen lassen.
        .contextMenu {
            // NEU ("Im Finder anzeigen"-Feature): Der Projektordner liegt
            // (wie der komplette "Overall Folder") außerhalb der Sandbox,
            // daher kurzzeitig den Security-Scope öffnen, bevor Finder den
            // Pfad auflöst – analog zum Kunden-Pendant in SidebarView.
            Button("Im Finder anzeigen") {
                guard let overallURL = BookmarkService.shared.overallFolderURL,
                      let projectURL = FileSystemService.shared.projectFolderURL(clientName: client.name, projectName: project.name) else { return }
                let access = overallURL.startAccessingSecurityScopedResource()
                defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
                FileSystemService.shared.revealInFinder(urls: [projectURL])
            }
            Divider()
            // GEÄNDERT (Inline-Umbenennen): Der Menüeintrag schaltet nur noch
            // den Bearbeitungsmodus DIESER Zeile ein (siehe `ProjectCardRow`)
            // – vorher öffnete hier ein Alert mit eigenem Textfeld.
            Button("Umbenennen...") {
                renamingProjectID = project.id
            }
            Button("Datum ändern...") {
                projectToEditDate = project
                editDateInput = project.projectDate ?? Date()
                showingDateEditSheet = true
            }
            Toggle("Aktiv", isOn: Binding(
                get: { project.effectiveIsActive },
                set: { _ in
                    projectManager.toggleProjectActive(project: project, in: client)
                }
            ))
            Divider()
            Button("Projekt löschen...", role: .destructive) {
                projectToDelete = project
                showingDeleteAlert = true
            }
        }
        // GEÄNDERT (Bugfix "Drag wird nicht mal gestartet", 2. Anlauf): War
        // vorher `.draggable(PinboardProjectReference(...))` – SwiftUIs
        // neuere `Transferable`/`.draggable`-Maschinerie startet innerhalb
        // einer macOS-`List` (AppKit-seitig ein `NSTableView`) in der Praxis
        // zuverlässig GAR KEINEN Drag: Die Liste beansprucht den `mouseDown`
        // offenbar schon für sich selbst (Zeilen-Tracking/Scrollen), bevor
        // `.draggable`s interne Erkennung überhaupt registriert, dass sich
        // die Maus bewegt – sichtbar als: kein Drag-Ghost am Cursor, absolut
        // keine Reaktion, auch nach Entfernen des zuvor verdächtigten
        // `Button`s (siehe vorherige Korrektur oben).
        //
        // Fix: Das ältere, deutlich länger etablierte `.onDrag(_:)` +
        // manuell gebauter `NSItemProvider` – diese API existiert bereits
        // seit vor `Transferable`/`.draggable` und wird von einer
        // AppKit-`List` auf macOS zuverlässig unterstützt (klassischer,
        // dokumentierter Weg für Drag-Export aus SwiftUI-Listen auf macOS).
        // Der `NSItemProvider` bekommt hier von Hand GENAU dieselben
        // JSON-Rohdaten unter GENAU demselben Pasteboard-Typ-Identifier
        // registriert, den `PinboardDropInteractionRepresentable.
        // projectReference(from:)` auf der Empfängerseite (Pinnwand) bereits
        // erwartet (`data(forType:)` + `JSONDecoder().decode(
        // PinboardProjectReference.self, from:)`) – die eigentliche
        // Kodierung von `PinboardProjectReference` bleibt dabei unverändert
        // (`Codable`), nur der Transportweg zum Pasteboard ändert sich.
        .onDrag {
            let payload = PinboardProjectReference(projectId: project.id, projectName: project.name)
            let provider = NSItemProvider()
            if let data = try? JSONEncoder().encode(payload) {
                // GEÄNDERT (Bugfix "Drop passiert nichts"): `.rawValue` des
                // literalen `NSPasteboard.PasteboardType.cartauxProjectReference`
                // (siehe `PinboardProjectReference.swift`) statt
                // `UTType.cartauxProjectReference.identifier` – letzterer
                // wird ohne Info.plist-Deklaration zur Laufzeit zu einem
                // automatisch generierten, NICHT vorhersagbaren "dynamischen"
                // Identifier, wodurch Zieh- und Dropp-Seite unterschiedliche
                // Werte verglichen haben.
                provider.registerDataRepresentation(
                    forTypeIdentifier: NSPasteboard.PasteboardType.cartauxProjectReference.rawValue,
                    visibility: .all
                ) { completion in
                    completion(data, nil)
                    return nil
                }
            }
            return provider
        }
    }

    // GEÄNDERT (Schritt 3a): Rechnungs-Zeile nutzt jetzt `InvoiceCardRow`
    // (Status-Streifen/Icon-Badge in Blau statt reiner Flächenfärbung).
    @ViewBuilder
    private func invoiceRow(_ invoice: Invoice, client: Client) -> some View {
        // GEÄNDERT (Bezahlt-Status, 2026-10-02): Der umschließende `Button` ist
        // WEG. Er hätte den „Bezahlt?"-Schalter mitgefangen: Alles, was in der
        // Beschriftung eines Knopfes liegt, gehört dessen Klick – der Schalter
        // hätte also zusätzlich die Rechnung ausgewählt. Die Auswahl erledigt
        // jetzt der Knopf INNERHALB von `InvoiceLedgerRow` (siehe dort).
        InvoiceLedgerRow(
            invoice: invoice,
            // NEU: Farbe nach Alter – heute voll, ein Jahr alt grau
            // (siehe `MoneyFreshness`). Greift auch für die rote Tönung der
            // offenen Rechnung.
            freshness: moneyFreshness(for: invoice.date),
            onSelect: {
                // A row click always opens the invoice, including an already
                // selected one. Only the separate checkbox changes payment.
                selectedItem = .invoice(invoice)
                // NEU (Feature „Überall mit ⌘⌫ löschen"): siehe
                // `ProjectListView`.
                deleteController.noteInteraction(in: .list)
            },
            // NEU (2026-09-30): Im Info-Modus (⌘I) zeigt das Panel die Zahlen
            // dieser Rechnung, solange die Maus darüber steht. Wird über den
            // schon vorhandenen Hover-Beobachter der Zeile gemeldet – es kommt
            // kein zusätzlicher dazu.
            onHoverChange: { hovering in
                assetInfoTooltipController.reportHover(hovering) {
                    InfoSummaryBuilder.invoice(invoice)
                }
            },
            onMarkPaid: {
                projectManager.setInvoicePaid(true, invoice: invoice, in: client)
            }
        )
        // NEU (2026-09-30): Auch aus der Liste heraus lässt sich die Rechnung
        // direkt als PDF ziehen (z. B. in Mail als Anhang) – ohne sie vorher
        // öffnen zu müssen.
        //
        // OHNE `claimsMousePress`: Diese Zeile beansprucht den Mausdruck schon
        // selbst. Eine zweite Geste würde sich mit ihr streiten und den Zug
        // verschwinden lassen (siehe `Services/FileDragArea.swift`).
        .invoicePDFDrag(invoice)
        .contextMenu {
            // NEU: Rechtsklick-Export als PDF, direkt aus der Projektliste
            // heraus – ohne die Rechnung vorher öffnen zu müssen. Nutzt
            // dieselbe `InvoicePDFExporter`-Logik (inkl. NSSavePanel) wie
            // das Kontextmenü in InvoiceDetailView, damit beide Wege exakt
            // dasselbe PDF erzeugen.
            Button("Als PDF exportieren...") {
                InvoicePDFExporter.exportWithSavePanel(invoice: invoice)
            }
            Divider()
            Button("Rechnung löschen...", role: .destructive) {
                invoiceToDelete = invoice
                showingInvoiceDeleteAlert = true
            }
        }
    }

    // NEU (Geld-eintragen-Feature): Zeile für einen Betrag ohne Rechnung.
    // Auswählbar wie Projekte und Rechnungen – die Detail-Spalte zeigt
    // dann `MoneyEntryDetailView`, wo der Eintrag korrigiert oder gelöscht
    // werden kann (praktisch für die Buchhaltung).
    @ViewBuilder
    private func moneyEntryRow(_ entry: MoneyEntry, client: Client) -> some View {
        Button {
            // GEÄNDERT (Klick auf den bereits ausgewählten Eintrag): Erneuter
            // Klick hebt die Auswahl auf – siehe die Begründung bei
            // `invoiceRow`/`projectRow`.
            if selectedItem?.id == entry.id {
                selectedItem = nil
            } else {
                selectedItem = .moneyEntry(entry)
            }
            // NEU (Feature „Überall mit ⌘⌫ löschen"): siehe `ProjectListView`.
            deleteController.noteInteraction(in: .list)
        } label: {
            // GEÄNDERT (Performance, 2026-10-12): `LedgerRow` wird hier über
            // einen eigenen kleinen Typ eingehängt, der die Auswahl SELBST
            // liest – `LedgerRow` ist eine geteilte Design-Komponente und
            // behält ihren `isSelected`-Parameter, aber der Vergleich darf
            // nicht im Body dieser Liste passieren (siehe `SelectionMirror`).
            MoneyEntryListRow(entry: entry, freshness: moneyFreshness(for: entry.date))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Eintrag löschen...", role: .destructive) {
                moneyEntryToDelete = entry
                showingMoneyEntryDeleteAlert = true
            }
        }
    }
}

/// NEU (Performance, 2026-10-12): Die Zeile eines Geldeintrags – eigener kleiner
/// Typ, damit der Auswahl-Vergleich NICHT im Body der Liste passiert.
///
/// ⚠️ WARUM NICHT DIREKT `LedgerRow`: Das ist eine geteilte Design-Komponente
/// (auch `InvoiceLedgerRow` benutzt sie), sie bekommt `isSelected` deshalb
/// weiterhin als Wert. Der Wert muss aber IN DIESEM View berechnet werden –
/// stünde er im Content-Closure der `List`, hinge die ganze Liste an der
/// Auswahl und würde bei jedem Klick komplett neu geladen (siehe
/// `SelectionMirror` für die Messung).
private struct MoneyEntryListRow: View {
    let entry: MoneyEntry
    /// Farb-Abstufung nach Alter (siehe `MoneyFreshness`) – vom Aufrufer, damit
    /// hier genau dieselbe Regel gilt wie bei den Rechnungen.
    let freshness: Double

    @Environment(SelectionMirror.self) private var selection: SelectionMirror?

    var body: some View {
        LedgerRow(
            marker: .source(entry.source),
            title: entry.source.displayName,
            // Notiz, sonst der Hinweis auf die fehlende Rechnung – siehe
            // `MoneyEntry.listSecondaryText`.
            secondary: entry.listSecondaryText,
            amount: entry.amount,
            currency: entry.currency,
            isSelected: selection?.itemRow(for: entry.id).isSelected ?? false,
            freshness: freshness
        )
    }
}
