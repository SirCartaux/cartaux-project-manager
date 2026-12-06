import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Card-Zeilen (Schritt 2 des Sidebar-/Projektlisten-Redesigns)

/// NEU (Schritt 2): Card-Zeile für einen Kunden, im selben "Hover-Lift-
/// Karte"-Look wie `ProjectCardRow`/`InvoiceCardRow` in `ProjectListView`.
/// Ersetzt die bisherige reine `HStack` + `Color.accentColor.opacity(0.2)`-
/// Flächenfärbung.
///
/// Eigener `View`-Typ statt Inline-Code, da für den lokalen Hover-Zustand
/// `@State` benötigt wird (analog zum Vorbild).
private struct ClientCardRow: View {
    let client: Client
    // GEÄNDERT (Performance, 2026-10-12): `isSelected` kommt NICHT mehr von
    // außen, sondern wird hier aus dem Auswahl-Spiegel gelesen.
    //
    // ⚠️ WARUM: Solange die Zeile den Wert als Parameter bekam, musste ihn der
    // Content-Closure der `List` ausrechnen (`selectedClient?.id == client.id`)
    // – und damit hing die ganze Liste an der Auswahl. Jeder Klick ließ so
    // alle Zeilen neu bauen und von der NSTableView neu vermessen (siehe
    // `SelectionMirror` für die Messung). Jetzt liest die Zeile ihn in IHREM
    // Body: Bei einem Klick zeichnen nur die zwei betroffenen Zeilen neu.
    @Environment(SelectionMirror.self) private var selection: SelectionMirror?

    private var isSelected: Bool { selection?.clientRow(for: client.id).isSelected ?? false }

    let onTap: () -> Void
    let onToggleTag: (ClientTagColor) -> Void
    let onSelectIcon: () -> Void
    let onRemoveIcon: () -> Void
    // GEÄNDERT (Inline-Umbenennen): Der Kontextmenü-Eintrag schaltet jetzt
    // NUR noch den Bearbeitungsmodus dieser Zeile ein (`isRenaming`), und
    // `onRename` bekommt den fertig getippten Namen zum Speichern – vorher
    // öffnete hier ein `.alert` mit eigenem Textfeld.
    let isRenaming: Binding<Bool>
    let onRename: (String) -> Void
    let onDelete: () -> Void
    // NEU ("Im Finder anzeigen"-Feature)
    let onShowInFinder: () -> Void

    @State private var isHovering: Bool = false
    /// NEU (Buchstaben-Welle): Zähler – jede Erhöhung lässt die Buchstaben
    /// des Namens nacheinander springen. Bewusst ein Zähler: So spielt die
    /// Welle auch beim zweiten Klick auf dieselbe Zeile wieder ab.
    @State private var jumpPulse = 0

    /// NEU (Einstellungen-Ausbau): Die Anzeige-Optionen der Kundenliste.
    /// Bewusst HIER gelesen (und nicht als Parameter hereingereicht): Es
    /// sind reine Darstellungs-Schalter ohne jeden Zusammenhang mit der
    /// Zeile selbst, die niemand von außen beeinflussen muss.
    private var sidebarSettings: SidebarSettings { AppSettingsStore.shared.data.sidebar }

    /// NEU: Kleine Zählung hinter dem Namen (Projekte/Rechnungen).
    private func countBadge(systemImage: String, value: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: 9))
            Text("\(value)")
                .font(.appFont(size: 10, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
    }

    /// Tönungsfarbe: die Farbe des ERSTEN Tags (falls vorhanden), sehr
    /// blass – analog zu `folderTintFillColor`/`statusColor.opacity(...)`
    /// im Vorbild. Kunden ohne Tag bleiben neutral (`.clear`).
    /// NEU (2026-09-30): Für den Info-Modus (⌘I) – siehe
    /// `InfoSummaryBuilder`. Der Kunde ist hier bekannt, deshalb braucht es
    /// keinen Umweg über den Aufrufer.
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController

    private var tintBaseColor: Color? {
        client.tags.first?.color
    }

    /// Rahmenfarbe für Auswahl > Hover > Normal.
    /// GEÄNDERT (Modernisierung): deutlich zurückhaltender als vorher. Ein
    /// moderner Rahmen ist ein Haarstrich, der sich an Hell/Dunkel anpasst
    /// (`Color.primary` mit sehr kleiner Deckkraft) – das alte
    /// `Color.gray.opacity(0.3)` wirkte wie eine Bleistiftlinie um jede
    /// einzelne Zeile. Die Auswahl trägt jetzt die Akzentfarbe selbst, weil
    /// Farbe mehr bedeutet als Strichstärke.
    private var borderColor: Color {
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

    /// NEU: Fallback-Avatar für Kunden ohne eigenes `iconPath` – ein
    /// kreisrunder Kreis mit dem ersten Buchstaben des Namens, damit die
    /// Liste auch ohne echtes Icon wie eine "echte" Kontaktliste wirkt
    /// statt einer reinen Textliste (siehe Plan Abschnitt 3.1).
    private var initialsLetter: String {
        String(client.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
    }

    private var avatarColor: Color {
        tintBaseColor?.opacity(0.7) ?? Color.secondary.opacity(0.5)
    }

    var body: some View {
        // GEÄNDERT: Der Tap lief vorher über
        // `.contentShape(Rectangle()).simultaneousGesture(TapGesture()...)`
        // auf der gesamten Zeile. Auf macOS gewinnt so ein
        // SwiftUI-Gesture-Recognizer das Mouse-Down aber gegen die interne
        // Drag-Erkennung von `List`/`.onMove` – dadurch ließ sich die Card
        // selbst nicht mehr zum Umsortieren draggen, sondern nur der
        // schmale, ungestylte Rand außerhalb davon. Ein `Button` mit
        // `.buttonStyle(.plain)` respektiert dagegen die eingebaute
        // Drag-Distance-Schwelle von AppKit: Bewegt sich die Maus vor dem
        // Loslassen über einen gewissen Schwellwert hinaus, wird der
        // Button-Tap verworfen und die Zeile stattdessen als Drag zum
        // Reordering erkannt – ein normaler Klick löst weiterhin `onTap`
        // aus.
        Button(action: {
            // NEU (Buchstaben-Welle): Der Klick selbst löst die Sprung-Welle
            // aus – genau hier, weil nur diese Zeile weiß, wann SIE
            // angeklickt wurde.
            jumpPulse += 1
            onTap()
        }) {
            HStack(spacing: 9) {
                // Avatar: echtes Icon falls vorhanden, sonst Initialen-Kreis.
                // GEÄNDERT (Modernisierung): etwas größer, mit sanftem
                // Verlauf und feiner heller Kante – wirkt dadurch eher wie
                // ein Avatar als wie ein flach gefüllter Kreis.
                //
                // GEÄNDERT (Einstellungen-Ausbau): Der komplette Avatar ist
                // abschaltbar (siehe `SidebarSettings.showClientIcons`) –
                // eine sehr schmale Seitenleiste gewinnt dadurch spürbar
                // Platz für den Namen.
                if sidebarSettings.showClientIcons {
                    // GEÄNDERT (2026-10-03): EIN Aufruf für beide Fälle. Die
                    // Initialen-Variante stand hier vorher zusätzlich – sie
                    // lebt jetzt in `ClientIconView`, denn dort wird sie auch
                    // dann gebraucht, wenn die Bilddatei nicht mehr ladbar ist
                    // (vorher zeichnete die View in dem Fall GAR NICHTS und die
                    // Zeile wurde um die Avatarbreite schmaler – genau die
                    // gemeldete Beobachtung „die Kunden mit Bild sind schmaler").
                    ClientIconView(
                        path: client.iconPath ?? "",
                        diameter: 28,
                        fallbackLetter: initialsLetter,
                        fallbackColor: avatarColor
                    )
                }

                InlineRenameText(
                    text: client.name,
                    font: .appFont(size: 14, weight: .medium),
                    isEditing: isRenaming,
                    onCommit: onRename,
                    // NEU: Die Buchstaben springen beim Klicken nacheinander
                    // (siehe `LetterWaveText`).
                    letterJumpPulse: jumpPulse
                )

                // NEU: Automatischer grüner "Aktiv"-Punkt – anders als die
                // manuellen `tags` unten wird dieser NICHT über das
                // Kontextmenü gesetzt, sondern rein aus
                // `client.hasActiveProject` abgeleitet (siehe dortiger
                // Kommentar in Client.swift). Erscheint, sobald irgendeines
                // der Projekte dieses Kunden aktiv ist, und verschwindet
                // automatisch wieder, sobald keines mehr aktiv ist – ganz
                // ohne eigene Toggle-Logik, da SwiftUI bei jeder Änderung
                // von `projects` neu rendert.
                if sidebarSettings.showActiveIndicator, client.hasActiveProject {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                        .shadow(color: Color.green.opacity(0.5), radius: 1.5, y: 0.5)
                        .help("Hat ein aktives Projekt")
                }

                // NEU: Tag-Punkte wandern von "vor dem Namen" nach "direkt
                // nach dem Namen" (trailing) und werden zu kleinen, leicht
                // erhabenen "Sticker"-Chips mit eigenem Mini-Schatten, damit
                // der Name selbst optisch führt (siehe Plan Abschnitt 3.1).
                // GEÄNDERT (Einstellungen-Ausbau): abschaltbar.
                if sidebarSettings.showClientTags, !client.tags.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(client.tags) { tag in
                            Circle()
                                .fill(tag.color)
                                .frame(width: 7, height: 7)
                                .shadow(color: tag.color.opacity(0.5), radius: 1.5, y: 0.5)
                        }
                    }
                }

                // NEU (Einstellungen-Ausbau): Anzahl der Projekte und
                // Rechnungen auf einen Blick. Bewusst mit Symbol statt reiner
                // Zahl: Im schmalen Format der Seitenleiste ist sonst nicht
                // erkennbar, worauf sich die Zahl bezieht.
                if sidebarSettings.showProjectCount, !client.projects.isEmpty {
                    countBadge(systemImage: "folder", value: client.projects.count)
                }
                if sidebarSettings.showInvoiceCount, !client.invoices.isEmpty {
                    countBadge(systemImage: "doc.text", value: client.invoices.count)
                }

                Spacer(minLength: 0)
            }
            .padding(
                .vertical,
                7 + AppSettingsStore.shared.data.appearance.rowDensity.extraVerticalPadding
            )
            .padding(.horizontal, 10)
            // NEU: sanfter Verlauf statt reiner Flächenfarbe bei Auswahl
            // (siehe Plan Abschnitt 3.1) – zusätzlich zur Tag-Tönung, nicht
            // als Ersatz dafür.
            // GEÄNDERT (Modernisierung): Der Verlauf läuft jetzt von oben
            // nach unten und ist gleichmäßiger – die frühere starke
            // Links-Rechts-Tönung (0.25 → 0.08) ließ die Zeile wie eine
            // Schaltfläche aussehen.
            .background(
                Group {
                    if isSelected {
                        // GEÄNDERT (Feinabstimmung 2026-09-29, „der blaue
                        // Selection-Rand ist rechteckig"): Hier lag der
                        // Verlauf bisher als NACKTER `LinearGradient` im
                        // Hintergrund – und ein Farbverlauf füllt sein
                        // RECHTECK. Die Auswahlfläche des Kunden hatte damit
                        // vier eckige Ecken, während Rahmen, Glanz und
                        // Schatten DERSELBEN Karte (`HoverLiftCardModifier`)
                        // längst abgerundet waren. Je runder die Ecken
                        // eingestellt sind, desto deutlicher schaute die
                        // blaue Fläche an allen vier Ecken über den runden
                        // Rahmen hinaus – genau das war als „rechteckiger
                        // Rand" zu sehen. Es traf auch nur den Kunden: Die
                        // Projekt- und Aktiv-Zeilen legen ihre Auswahl
                        // stattdessen über `tintColor` in den Karten-
                        // Modifier und waren dort schon rund.
                        //
                        // Jetzt wird derselbe Verlauf in eine abgerundete
                        // Form gefüllt, mit genau dem Radius, den auch der
                        // Karten-Modifier benutzt (Einstellungen →
                        // Darstellung → „Ecken der Karten"). Fläche und
                        // Rahmen sind damit deckungsgleich.
                        //
                        // sonst wurde hier NICHTS geändert: gleiche Farben,
                        // gleiche Deckkraft, gleiche Richtung, gleiche
                        // Ebene (weiterhin `.background`, also HINTER dem
                        // Inhalt und unter dem Rahmen).
                        RoundedRectangle(
                            cornerRadius: AppSettingsStore.shared.data.appearance.cardCornerRadius,
                            style: .continuous
                        )
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.20), Color.accentColor.opacity(0.11)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
            )
            // NEU (Timer-Puls des Kunden): Läuft in IRGENDEINEM Projekt
            // dieses Kunden ein Timer, pulsiert auch hier ein roter Ring.
            //
            // WICHTIG – REIHENFOLGE: Der Puls liegt VOR `.hoverLiftCard(...)`,
            // also innerhalb des Modifiers. Nur so wird er vom Hover-Lift
            // (dem 0,8-%-Zoom) und vom Klick-Sprung der Karte mitbewegt.
            // Andersherum (nach dem Modifier) würde die Karte beim Überfahren
            // minimal wachsen, der Ring bliebe aber stehen und läge an den
            // Rändern sichtbar daneben.
            .runningTimerPulse(
                client.projects.contains { $0.isTimerRunning },
                cornerRadius: AppSettingsStore.shared.data.appearance.cardCornerRadius
            )
            .hoverLiftCard(
                isActive: isHovering,
                borderColor: borderColor,
                borderLineWidth: borderLineWidth,
                tintColor: (tintBaseColor?.opacity(0.10)) ?? .clear,
                // NEU (Klick-Rückmeldung): kurzer Zoom-Puls beim Anklicken
                // des Kunden (siehe `HoverLiftCardModifier.isSelected`).
                isSelected: isSelected
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // WICHTIG: `.scrollSafeHover` statt `.onHover` – diese Zeile liegt
        // in einer `List` (NSTableView dahinter), siehe Plan Abschnitt 1.
        .scrollSafeHover { hovering in
            isHovering = hovering
            // NEU (2026-09-30): Im Info-Modus (⌘I) zeigt das Panel die
            // Zahlen dieses Kunden: verdientes Geld (nach Währung getrennt),
            // erstes Projekt, Anzahl Projekte/Rechnungen, Dateigröße …
            assetInfoTooltipController.reportHover(hovering) {
                InfoSummaryBuilder.client(client)
            }
        }
        .contextMenu {
            Button("Icon hinzufügen...") {
                onSelectIcon()
            }
            if client.iconPath != nil {
                Button("Icon entfernen") {
                    onRemoveIcon()
                }
            }
            Divider()
            // NEU ("Im Finder anzeigen"-Feature)
            Button("Im Finder anzeigen") {
                onShowInFinder()
            }
            Divider()
            Button("Umbenennen...") {
                isRenaming.wrappedValue = true
            }
            Menu("Tags ändern") {
                TagPickerMenuContent(currentTags: client.tags, onToggle: onToggleTag)
            }
            Divider()
            Button("Kunde löschen...", role: .destructive) {
                onDelete()
            }
        }
    }
}

/// NEU (Schritt 2): Eigenständige "Bibliothek"-Kachel statt reiner
/// Textzeile – etwas höher, im selben Card-Look wie die Kunden-Zeilen,
/// mit einem Icon in einem farbigen Kreis-Badge (bewusst Lila statt
/// `accentColor`, damit sie sich klar von "normalen" Kunden abhebt) sowie
/// einer kleinen Sekundärzeile, die auf einen Blick erklärt, was
/// "Bibliothek" enthält (siehe Plan Abschnitt 3.2).
private struct LibraryTile: View {
    let isSelected: Bool
    let onTap: () -> Void

    @State private var isHovering: Bool = false

    private let badgeColor: Color = .purple

    private var borderColor: Color {
        if isSelected {
            return Color.accentColor
        } else if isHovering {
            return Color.accentColor.opacity(0.55)
        } else {
            return Color.gray.opacity(0.3)
        }
    }

    private var borderLineWidth: CGFloat {
        (isSelected || isHovering) ? 1.5 : 1
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(badgeColor)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("Bibliothek")
                    .font(.appFont(size: 15))
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .hoverLiftCard(
            isActive: isHovering,
            borderColor: borderColor,
            borderLineWidth: borderLineWidth,
            tintColor: isSelected ? badgeColor.opacity(0.10) : .clear
        )
        .scrollSafeHover { hovering in
            isHovering = hovering
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded(onTap)
        )
    }
}

struct SidebarView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Binding var selectedClient: Client?
    // NEU: Wird jetzt von ContentView gesteuert, damit das Tastenkürzel "c"
    // (siehe ContentView) dasselbe Popup öffnen kann wie der "+"-Button.
    @Binding var showingAddClient: Bool
    // NEU (Bibliothek-Feature, Phase 8): Steuert die App-weite Umschaltung
    // zwischen Kunden-/Projekt-Modus und Bibliothek-Modus (siehe
    // `AppMode.swift`/`ContentView.swift`). Der zusätzliche "Bibliothek"-
    // Eintrag ganz oben in der Liste unten schreibt hierauf.
    @Binding var appMode: AppMode
    
    @State private var newClientName = ""
    
    // States für Umbenennen & Löschen
    // GEÄNDERT (Inline-Umbenennen): Für das Umbenennen gibt es kein eigenes
    // Textfeld und keinen Alert mehr – nur noch die ID des Kunden, dessen
    // Name gerade an Ort und Stelle bearbeitet wird.
    @State private var renamingClientID: UUID?
    
    @State private var clientToDelete: Client?
    @State private var showingDeleteAlert = false

    // NEU (Feature „Überall mit ⌘⌫ löschen"): Der Verteiler für die beiden
    // Lösch-Tastenkürzel – siehe `KeyboardActionController`.
    @Environment(KeyboardActionController.self) private var deleteController

    /// NEU (Einstellungen-Ausbau): Anzeige, Reihenfolge und Zeilenhöhe der
    /// Kundenliste sind einstellbar (siehe `SidebarSettings`).
    @State private var appSettings = AppSettingsStore.shared

    /// NEU: Die Kundenliste in der eingestellten Reihenfolge.
    ///
    /// Bei „Eigene Reihenfolge" wird die Liste unverändert
    /// durchgereicht – das ist die im Modell gespeicherte, per Drag & Drop
    /// hergestellte Ordnung.
    private var sortedClients: [Client] {
        let clients = projectManager.clients
        // ⚠️ TEMPORÄR (Performance-Messung 2026-10-11) – siehe `RenderProbe`.
        let _ = RenderProbe.bodyEvaluated("SidebarView.sortedClients")
        switch appSettings.data.sidebar.sortOrder {
        case .manual:
            return clients
        case .nameAscending:
            return clients.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameDescending:
            return clients.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .mostProjects:
            // Bei gleicher Anzahl bleibt die bisherige Reihenfolge erhalten
            // (SwiftUI/Swift ist `sorted` stabil), damit die Liste beim
            // Bearbeiten nicht unnötig umspringt.
            return clients.sorted { $0.projects.count > $1.projects.count }
        }
    }
    
    var body: some View {
        // NEU: `List(selection:)` (bzw. das dahinterliegende AppKit-
        // NSTableView) feuert die Selection-Binding auf macOS NICHT neu,
        // wenn die bereits ausgewählte Zeile erneut angeklickt wird – der
        // Klick wird auf AppKit-Ebene schon als "keine Änderung" verworfen,
        // BEVOR unsere Binding-Logik überhaupt zum Zug käme. Ein Ausweg über
        // eine eigene Vergleichs-Binding (früherer Versuch) funktioniert
        // deshalb nicht zuverlässig.
        //
        // Daher hier – analog zum bestehenden manuellen Selection-Muster in
        // AssetRowView/ProjectDetailView (dort über `isSelected`/`onSelect`
        // statt `List(selection:)`) – die Selection komplett selbst
        // verwaltet: kein `selection:`-Parameter mehr an der `List`, jede
        // Zeile erkennt ihren Auswahlzustand selbst (`selectedClient?.id ==
        // client.id`) und schaltet per `.onTapGesture` um bzw. deselektiert
        // bei erneutem Klick auf die bereits ausgewählte Zeile.
        List {
            // NEU (Bibliothek-Feature, Phase 8): Zusätzlicher, NICHT per
            // Drag verschiebbarer Eintrag ganz oben, der in den
            // Bibliothek-Modus umschaltet (siehe `AppMode.swift`). Bewusst
            // als EIGENE `Section` (ohne Header) VOR der Kunden-`Section`
            // platziert statt einfach mit in die `ForEach` unten – so
            // bleibt `.onMove` weiter exklusiv auf die Kunden beschränkt,
            // ohne dass dieser Eintrag versehentlich mit hineinsortiert
            // werden könnte.
            //
            // GEÄNDERT (Schritt 2): Statt reiner Textzeile + schwarzer
            // Trennlinie jetzt die eigenständige `LibraryTile` (Card-Look,
            // farbiges Icon-Badge, Sekundärzeile) plus ein weicher
            // Vignetten-Verlauf statt der harten schwarzen Linie darunter
            // (siehe Plan Abschnitt 3.2).
            Section {
                if appSettings.data.sidebar.showLibraryEntry {
                VStack(alignment: .leading, spacing: 0) {
                    LibraryTile(
                        isSelected: appMode == .library,
                        onTap: {
                            appMode = .library
                            selectedClient = nil
                        }
                    )

                    // NEU: Vignetten-Trenner – waagerechter Verlauf von
                    // `Color.secondary.opacity(0.3)` in der Mitte nach
                    // transparent an beiden Enden, statt der bisherigen
                    // durchgezogenen schwarzen Linie. Wirkt weicher, trennt
                    // aber weiterhin optisch klar (siehe Plan Abschnitt 3.2).
                    LinearGradient(
                        colors: [
                            Color.clear,
                            Color.secondary.opacity(0.3),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 1)
                    .padding(.top, 8)
                    .padding(.horizontal, 4)
                }
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))

            Section {
            ForEach(sortedClients) { client in
                // GEÄNDERT (Performance, 2026-10-12): Hier stand
                // `let isSelected = selectedClient?.id == client.id` – der
                // Grund, warum die Liste bei jedem Klick komplett neu geladen
                // wurde. Die Zeile liest ihren Auswahlzustand jetzt selbst
                // (siehe `ClientCardRow` / `SelectionMirror`).

                // GEÄNDERT (Schritt 2): Statt reiner `HStack` mit
                // Flächenfärbung jetzt die `ClientCardRow` im selben
                // Hover-Lift-Karten-Look wie `ProjectCardRow`/
                // `InvoiceCardRow` (siehe Plan Abschnitt 3.1) – inklusive
                // Avatar-Fallback (Initialen-Kreis) und Tag-Chips nach dem
                // Namen statt Tag-Punkten davor.
                ClientCardRow(
                    client: client,
                    onTap: {
                        // NEU (Inline-Umbenennen): Während der Name bearbeitet
                        // wird, darf ein Klick (z.B. mitten ins Eingabefeld)
                        // nicht die Zeile an-/abwählen – das würde die
                        // Detailspalte umschalten und den Nutzer aus dem
                        // Bearbeiten herausreißen.
                        guard renamingClientID != client.id else { return }
                        // NEU (Bibliothek-Feature): Ein Klick auf einen
                        // Kunden verlässt IMMER den Bibliothek-Modus
                        // wieder, auch wenn man dabei die schon
                        // ausgewählte Zeile erneut anklickt (also
                        // deselektiert) – man landet dann konsistent bei
                        // der kundenübergreifenden `ActiveProjectsView`
                        // statt weiterhin in der Bibliothek.
                        appMode = .projectManager
                        // GEÄNDERT (Performance, 2026-10-12): Die Auswahl wird
                        // hier direkt verglichen statt über das früher im
                        // List-Inhalt vorberechnete `isSelected` – dieser
                        // Vergleich läuft erst beim KLICK (nicht beim Aufbau
                        // der Liste) und bindet den List-Inhalt damit nicht an
                        // die Auswahl.
                        if selectedClient?.id == client.id {
                            selectedClient = nil
                        } else {
                            selectedClient = client
                        }
                        // NEU (Feature „Überall mit ⌘⌫ löschen"): Merken,
                        // dass gerade HIER gearbeitet wurde – daran erkennt
                        // der Verteiler, wen das Kürzel treffen soll.
                        deleteController.noteInteraction(in: .sidebar)
                    },
                    onToggleTag: { tag in
                        projectManager.toggleClientTag(client: client, tag: tag)
                    },
                    onSelectIcon: {
                        selectClientIcon(for: client)
                    },
                    onRemoveIcon: {
                        projectManager.removeClientIcon(client: client)
                    },
                    // GEÄNDERT (Inline-Umbenennen): siehe `ClientCardRow`.
                    isRenaming: Binding(
                        get: { renamingClientID == client.id },
                        set: { newValue in renamingClientID = newValue ? client.id : nil }
                    ),
                    onRename: { newName in
                        projectManager.renameClient(client: client, newName: newName)
                    },
                    onDelete: {
                        clientToDelete = client
                        showingDeleteAlert = true
                    },
                    // NEU ("Im Finder anzeigen"-Feature): Der Kundenordner
                    // liegt (wie der komplette "Overall Folder") außerhalb
                    // der Sandbox, daher – analog zu allen anderen Zugriffen
                    // darauf (siehe FileSystemService) – kurzzeitig den
                    // Security-Scope öffnen, bevor Finder den Pfad auflöst.
                    onShowInFinder: {
                        guard let overallURL = BookmarkService.shared.overallFolderURL,
                              let clientURL = FileSystemService.shared.clientFolderURL(clientName: client.name) else { return }
                        let access = overallURL.startAccessingSecurityScopedResource()
                        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
                        FileSystemService.shared.revealInFinder(urls: [clientURL])
                    }
                )
                // GEÄNDERT: Die Flächenfärbung übernimmt jetzt vollständig
                // die Card selbst (Auswahl-Verlauf + optionale Tag-Tönung)
                // – die `List` bekommt hier bewusst keinen eigenen
                // Hintergrund mehr, sonst würde das systemeigene
                // Zeilen-Highlight die Karten-Optik durchscheinen lassen
                // (analog `ProjectListView.projectRow`).
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
            }
            // NEU: Kunden per Drag & Drop umsortieren. `.onMove` funktioniert
            // unabhängig von `List(selection:)` weiterhin genauso wie vorher.
            //
            // GEÄNDERT (Einstellungen-Ausbau): Nur noch bei der Reihenfolge
            // „Eigene Reihenfolge". Bei einer der drei automatischen
            // Sortierungen würde ein Verschieben sofort wieder überschrieben
            // – die Zeile ließe sich ziehen, ohne dass sich etwas ändert.
            // Besser: gar kein Ziehen anbieten, solange die Reihenfolge
            // nicht selbst bestimmt wird.
            .onMove { indices, newOffset in
                guard appSettings.data.sidebar.sortOrder == .manual else { return }
                projectManager.moveClients(fromOffsets: indices, toOffset: newOffset)
            }
            } // Ende der Kunden-Section (siehe Bibliothek-Section oben)
        }
        // NEU: Als erste Spalte eines NavigationSplitView bekommt diese
        // List automatisch den macOS-"Sidebar"-Listenstil, der die
        // Zeilenhöhe intern über AppKit (NSOutlineView-rowSizeStyle)
        // bestimmt statt aus dem tatsächlichen SwiftUI-Inhalt der Zeile.
        // Größere Schrift/Icons allein reichen deshalb nicht, um die Zeile
        // sichtbar zu vergrößern – die Mindesthöhe muss explizit
        // vorgegeben werden.
        // NEU: Bewusst `.plain` statt des automatischen macOS-"Sidebar"-
        // Stils: Der Sidebar-Stil erzwingt intern eine eigene Mindesthöhe
        // für die Auswahl-"Bubble" (ca. 28–34pt), gegen die auch
        // `.environment(\.defaultMinListRowHeight, ...)` nicht ankommt,
        // wenn man UNTER diese Höhe will. Da die Auswahl-Hervorhebung hier
        // ohnehin manuell über `isSelected`/`.background(...)` läuft (kein
        // `List(selection:)`), geht dadurch nichts an Optik verloren.
        .listStyle(.plain)
        // GEÄNDERT (Einstellungen-Ausbau): Die Mindesthöhe folgt der
        // eingestellten Zeilendichte. Sie muss hier explizit gesetzt werden,
        // weil AppKit die Zeilenhöhe sonst selbst bestimmt und größere
        // Inhalte (Zählungen, größere Schrift) sonst abgeschnitten würden.
        .environment(
            \.defaultMinListRowHeight,
            34 + appSettings.data.appearance.rowDensity.extraVerticalPadding
        )
        .navigationTitle("Kunden")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: { showingAddClient = true }) {
                    Label("Neuer Kunde", systemImage: "plus")
                }
                .help("Neuen Kunden anlegen")
            }
        }
        .alert("Neuen Kunden anlegen", isPresented: $showingAddClient) {
            TextField("Name des Kunden", text: $newClientName)
            Button("Abbrechen", role: .cancel) { newClientName = "" }
            Button("Erstellen") {
                if let newClient = projectManager.addClient(name: newClientName) {
                    selectedClient = newClient
                }
                newClientName = ""
            }
        }
        // ENTFERNT (Inline-Umbenennen): Der frühere "Kunden umbenennen"-Alert
        // ist entfallen – der Name wird jetzt direkt in der Zeile bearbeitet
        // (siehe `ClientCardRow`/`InlineRenameText`).
        // NEU: Warnung beim Löschen des Kunden
        .alert("Kunden wirklich löschen?", isPresented: $showingDeleteAlert) {
            Button("Abbrechen", role: .cancel) { clientToDelete = nil }
            Button("Löschen", role: .destructive) {
                if let client = clientToDelete {
                    deleteClient(client)
                }
                clientToDelete = nil
            }
        } message: {
            Text("Dadurch werden alle Projekte und Daten dieses Kunden unwiderruflich von der Festplatte gelöscht.")
        }
        // NEU (Feature „Überall mit ⌘⌫ löschen"): Diesen Bereich beim
        // Verteiler an- und wieder abmelden – siehe `syncDeleteTarget()`.
        .onAppear { syncDeleteTarget() }
        // GEÄNDERT (Performance, 2026-10-12): Hier stand
        // `.onChange(of: selectedClient?.id)` – das las die Auswahl im BODY
        // dieser Ansicht und hing die ganze Kundenliste an jede
        // Auswahländerung. Der kleine Wächter liest den Spiegel und meldet
        // die Änderung nur (siehe `SelectionChangeObserver`).
        .background { SelectionChangeObserver { syncDeleteTarget() } }
        .onChange(of: appMode) { _, _ in syncDeleteTarget() }
        .onDisappear { deleteController.remove(.sidebar) }
    }

    // MARK: - Löschen per Tastenkürzel

    /// Meldet dem Verteiler, ob und wie hier gelöscht werden kann.
    ///
    /// Die Seitenleiste ist IMMER sichtbar – auch im Bibliothek-Modus, wo die
    /// Kundenliste nur noch Beiwerk ist. Deshalb wird hier ausdrücklich auf
    /// `appMode` geprüft: Im Bibliothek-Modus darf ⌘⌫ niemals einen Kunden
    /// treffen, den man dort nur zufällig noch ausgewählt hat.
    ///
    /// Der Rumpf entscheidet erst BEIM AUFRUF, was zu tun ist (`perform`),
    /// und liest den aktuellen Kunden dann live aus `selectedClient` – eine
    /// veraltete Kopie des View-Zustands kann es dadurch nicht geben.
    private func syncDeleteTarget() {
        let count = (appMode == .projectManager && selectedClient != nil) ? 1 : 0
        deleteController.update(
            .sidebar,
            count: count,
            // NEU (Wunsch 2026-10-02): Die Eingabetaste benennt den Kunden
            // direkt in der Zeile um (wie das „Umbenennen…“ im Kontextmenü).
            rename: { renamingClientID = selectedClient?.id }
        ) { withConfirmation in
            guard let client = selectedClient else { return }
            // NEU (Einstellungen-Ausbau): Ob ⌘⌫ nachfragt, entscheiden die
            // Einstellungen (siehe `GeneralSettings.confirmsClientDeletion`).
            // ⇧⌘⌫ löscht weiterhin in jedem Fall sofort. Der Weg über das
            // Kontextmenü („Kunde löschen…“) fragt unabhängig davon immer
            // nach – eine bewusst gewählte Menüaktion ohne Rückfrage zu
            // ausführen wäre eine böse Überraschung.
            if withConfirmation, AppSettingsStore.shared.data.general.confirmsClientDeletion {
                clientToDelete = client
                showingDeleteAlert = true
            } else {
                deleteClient(client)
            }
        }
    }

    /// Der gemeinsame Kern von Rückfrage und Tastenkürzel: entfernt den Kunden
    /// samt seiner Auswahl. Der Bestätigungs-Alert oben ruft dieselbe
    /// Funktion – so können die beiden Wege nicht auseinanderlaufen.
    private func deleteClient(_ client: Client) {
        if selectedClient?.id == client.id {
            selectedClient = nil
        }
        projectManager.deleteClient(client: client)
    }
    
    // NEU: Öffnet ein Dateiauswahlfenster, beschränkt auf PNG-Dateien, und
    // übergibt die Auswahl an ProjectManager.setClientIcon, das die Datei
    // kopiert und den Pfad im Kundenmodell hinterlegt.
    private func selectClientIcon(for client: Client) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png]
        panel.message = "Wähle ein PNG-Icon für \(client.name)"
        
        if panel.runModal() == .OK, let url = panel.url {
            projectManager.setClientIcon(client: client, sourceURL: url)
        }
    }
}
