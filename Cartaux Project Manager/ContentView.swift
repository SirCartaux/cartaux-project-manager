import SwiftUI
// NEU (Wunsch 2026-10-06): Für `NSEvent`/`NSApp` im ⌥P-Beobachter (siehe
// `installLastProjectMonitor`) – SwiftUI reicht AppKit nicht verlässlich durch.
import AppKit

struct ContentView: View {
    // NEU (⌘F, Globale Suche): Wurde bisher nicht direkt gebraucht (alle
    // darunterliegenden Views wie `SidebarView`/`ProjectListView` holen
    // sich `ProjectManager` selbst aus der Umgebung) – für das
    // `.environment(projectManager)` beim Such-Sheet weiter unten (siehe
    // dort, gleiches Muster wie in `ProjectListView`) wird die Referenz
    // jetzt auch hier benötigt.
    @Environment(ProjectManager.self) private var projectManager
    // NEU (transfer.it-Upload-Feature): Wird hier NUR für das fensterweite
    // Hover-Overlay ganz unten gebraucht – die Detail-Spalte holt sich den
    // Service selbst aus der Umgebung.
    @Environment(TransferUploadManager.self) private var transferUploadManager

    @State private var selectedClient: Client?
    // GEÄNDERT: War vorher `@State private var selectedProject: Project?`
    // – deckt jetzt Projekte UND Rechnungen ab (siehe ProjectListItem,
    // Feature-Plan Abschnitt 5.1/6).
    @State private var selectedItem: ProjectListItem?
    
    // NEU (Bibliothek-Feature, Phase 8): Schaltet die mittlere Spalte
    // zwischen dem bisherigen Kunden-/Projekt-Modus und der neuen
    // Bibliothek (Musik/Soundeffekte/Medien) um, siehe `AppMode.swift`.
    // Ausgelöst über den zusätzlichen "Bibliothek"-Eintrag ganz oben in
    // `SidebarView` (dorthin als Binding durchgereicht).
    @State private var appMode: AppMode = .projectManager
    // GEÄNDERT (Layout-Überarbeitung): War vorher lokaler `@State` INNERHALB
    // von `MediaLibraryRootView`, das damals noch Picker+Inhalt zusammen in
    // der mittleren Spalte zeigte. Jetzt lebt die Auswahl hier, weil sie
    // zwischen zwei SEPARATEN Spalten geteilt werden muss: `LibraryTabListView`
    // (mittlere Spalte, `content:`) schreibt hierauf, die Detail-Spalte
    // (`detail:`) liest daraus, welcher der drei Bereiche gerade angezeigt
    // werden soll.
    @State private var selectedLibraryTab: LibraryTab = AppSettingsStore.shared.data.library.defaultTab.libraryTab

    /// NEU (Wunsch 2026-10-04): Das im Medien-Tab gewählte Fach – liegt
    /// bewusst HIER, weil es von zwei Seiten gesetzt wird: der Fächer-Leiste
    /// im Tab selbst und der globalen Suche (⌘F → „Medien-Fächer“ → Memes,
    /// Overlays, …). Siehe `MediaAssetsView.categoryFilter` und
    /// `GlobalSearchResult.mediaCategory`.
    @State private var mediaCategoryFilter: MediaCategory?

    /// NEU (2026-09-30): Der Info-Modus (⌘I) lebt jetzt HIER statt in
    /// `ProjectDetailView`. Grund: Er soll nicht mehr nur die Dateien eines
    /// Projekts zeigen, sondern auch die Zahlen von Projekten, Rechnungen
    /// und KUNDEN – und die Kundenliste steht in einer ganz anderen Spalte.
    /// Von hier aus sieht ihn das ganze Fenster.
    @State private var assetInfoTooltipController = AssetInfoTooltipController()

    // NEU (Bugfix, Type-to-Search im Bibliothek-Modus): EIN gemeinsames
    // `@FocusState` für alle drei Bibliothek-Detail-Views
    // (`SoundLibraryView` zweimal, `MediaAssetsView` einmal – je nach
    // `selectedLibraryTab` ist immer nur eine davon sichtbar). Wird als
    // Binding an die jeweils aktive Detail-View durchgereicht (siehe
    // `detail:`-Closure unten) und von `focusLibrarySearchField()`
    // gesetzt, sobald in den Bibliothek-Modus gewechselt oder zwischen
    // Musik/Soundeffekte/Medien umgeschaltet wird – ohne das bliebe der
    // Tastatur-Fokus nach einem Sidebar-Klick in der Kunden-Liste
    // "hängen" und Tippen würde ins Leere laufen, statt sofort die Suche
    // der Detail-Spalte zu füllen.
    @FocusState private var isLibrarySearchFocused: Bool
    
    // NEU: Trigger-States für die Tastenkürzel ⌘C (neuer Kunde),
    // ⌘P (neues Projekt) und ⌘R (neue Rechnung). Werden als Binding an
    // SidebarView/ProjectListView weitergereicht, damit ein Tastendruck
    // exakt dasselbe Popup öffnet wie der jeweilige "+"-Button im Toolbar.
    @State private var showingAddClient = false
    @State private var showingAddProject = false
    @State private var showingAddInvoice = false

    // NEU (Feature „Überall mit ⌘⌫ löschen"): Verteiler für die beiden
    // Lösch-Tastenkürzel. Lebt hier, weil hier auch die unsichtbaren Knöpfe
    // mit den Kürzeln hängen und weil alle Bereiche (Kundenliste,
    // Projektliste, Detailbereich, Medien-Raster) unterhalb dieser View
    // liegen – siehe `KeyboardDeleteController` für den Grund, warum es
    // genau EINEN Besitzer des Kürzels geben muss.
    @State private var deleteController = KeyboardActionController()
    // NEU (⌘F, Globale Suche): Steuert das Such-Sheet (`GlobalSearchView`),
    // analog zu den bestehenden showingAdd*-Triggern oben – ein
    // unsichtbarer Button mit `.keyboardShortcut("f", ...)` setzt diesen
    // State, exakt gleiches Muster wie ⌘C/⌘P/⌘R weiter unten.
    @State private var showingGlobalSearch = false

    // NEU (⌘Z, 2026-10-02): Der app-weite Rückgängig-Stapel. `@State` auf die
    // geteilte Instanz – dasselbe Muster wie `appSettings` weiter unten
    // (bei einem `@Observable`-Typ der richtige Weg, um Änderungen
    // mitzubekommen). Der Hinweis unten rechts hängt direkt an
    // `undoService.feedback`.
    @State private var undoService = UndoService.shared

    /// NEU (Einstellungen-Ausbau): Die App-Voreinstellungen (Seitenleisten-
    /// breite, zuletzt geöffnete Auswahl, Fenster-Optik). `@State` auf die
    /// gemeinsam genutzte Instanz – bei einem `@Observable`-Typ der richtige
    /// Weg, um Änderungen mitzubekommen, ohne den Wert zu kopieren.
    @State private var appSettings = AppSettingsStore.shared
    /// NEU (Wunsch 2026-10-06): Verhindert, dass die gespeicherte Auswahl mehrfach (und damit
    /// gegen eine bereits getroffene neue Auswahl) wiederhergestellt wird.
    /// Nötig, weil `clients` erst asynchron geladen wird und der
    /// Wiederherstellungsversuch deshalb sowohl beim Erscheinen der Ansicht
    /// als auch bei jeder Änderung der Kundenzahl laufen muss.
    @State private var didRestoreSelection = false



    /// NEU (Performance, 2026-10-12): Der Auswahl-Spiegel – siehe
    /// `SelectionMirror` für den gemessenen Grund. Er wird weiter unten in den
    /// beiden `onChange`-Handlern nachgeführt (denselben, die schon die Auswahl
    /// speichern) und dann in die Umgebung gegeben, damit die ZEILEN ihn selbst
    /// lesen können, statt ihn im Body der Liste zu lesen. Genau das verhindert,
    /// dass die `List` bei jedem Klick alle Zeilen neu lädt.
    ///
    /// ⚠️ BEREITGESTELLT WIRD ER IN `Cartaux_ProjectManagerApp` (dort als
    /// `.environment(...)`) – nicht hier: Das `body` dieser Ansicht ist so groß,
    /// dass der Swift-Type-Checker bei jedem zusätzlichen Modifier darin
    /// aufgibt („unable to type-check this expression in reasonable time").
    /// Lesen und Schreiben ist davon unabhängig.
    @Environment(SelectionMirror.self) private var selectionMirror: SelectionMirror?

    /// NEU (Wunsch 2026-10-06): Der Beobachter für ⌥P („zum zuletzt geöffneten
    /// Projekt springen") – siehe `installLastProjectMonitor`.
    @State private var lastProjectMonitor: Any?

    /// Solange ein Sheet/Fenster der App offen ist, dürfen die globalen
    /// Lösch-Kürzel nichts auslösen – sonst würde z.B. während der globalen
    /// Suche ein Kunde gelöscht, den man dort nur noch ausgewählt hat.
    ///
    /// Die Bestätigungs-Alerts der einzelnen Bereiche brauchen diese Sperre
    /// nicht: Ein macOS-Alert läuft als eigenes Fenster und bekommt die
    /// Tastendrücke selbst.
    private var isAnyGlobalSheetPresented: Bool {
        showingGlobalSearch || showingAddClient || showingAddProject || showingAddInvoice
    }

    var body: some View {
        windowColumns
        // NEU (Bibliothek-Feature, Phase 8): Beim Wechsel IN den
        // Bibliothek-Modus (Klick auf "Bibliothek" in der Sidebar) wird die
        // aktuelle Kunden-/Projekt-Auswahl zurückgesetzt – sonst würde beim
        // Zurückwechseln auf `.projectManager` (Klick auf einen Kunden in
        // der Sidebar setzt das automatisch, siehe SidebarView) kurzzeitig
        // eine veraltete Detail-Ansicht "durchscheinen", bevor der Klick
        // selbst wieder eine neue, korrekte Auswahl setzt. Beim Wechsel
        // ZURÜCK auf `.projectManager` ist hier bewusst NICHTS zu tun: das
        // passiert immer zusammen mit einem Kundenklick, der `selectedClient`
        // ohnehin schon auf den richtigen Wert setzt.
        .onChange(of: appMode) { _, newMode in
            if newMode == .library {
                selectedClient = nil
                selectedItem = nil
                // NEU (Bugfix, Type-to-Search im Bibliothek-Modus): siehe
                // `focusLibrarySearchField()` unten.
                focusLibrarySearchField()
            }
        }
        // NEU (Bugfix, Type-to-Search im Bibliothek-Modus): Auch beim
        // Umschalten ZWISCHEN Musik/Soundeffekte/Medien (innerhalb des
        // bereits aktiven Bibliothek-Modus) wird jeweils eine KOMPLETT
        // andere Detail-View eingeblendet (siehe `detail:`-Closure oben) –
        // ohne erneutes Fokussieren würde der Fokus auch hier in der
        // vorherigen, jetzt nicht mehr sichtbaren View "hängen bleiben".
        // Der Guard verhindert nur, dass dieser Handler zusätzlich zum
        // obigen feuert, wenn `selectedLibraryTab` sich ändert, während
        // man sich noch GAR NICHT im Bibliothek-Modus befindet (z.B. weil
        // `LibraryTabListView` schon vor einem tatsächlichen Wechsel in
        // den Bibliothek-Modus eine Standardauswahl hätte, was aktuell
        // zwar nicht vorkommt, aber die Absicherung kostet nichts).
        .onChange(of: selectedLibraryTab) { _, _ in
            guard appMode == .library else { return }
            focusLibrarySearchField()
        }
        // NEU: Setzt `selectedProject` nur dann zurück, wenn das aktuell
        // ausgewählte Projekt NICHT (mehr) zum neu ausgewählten Kunden
        // gehört. Wichtig für den Weg über `ActiveProjectsView`: dort wird
        // beim Anklicken eines Projekts zuerst `selectedProject` und DANACH
        // (in ActiveProjectsView.onChange) `selectedClient` gesetzt – ohne
        // diese Prüfung würde dieser zweite Schritt die gerade erst
        // getroffene Projekt-Auswahl sofort wieder auf `nil` zurücksetzen.
        // Beim normalen Kundenwechsel per Sidebar-Klick (altes Projekt
        // gehört nicht zum neuen Kunden) bleibt das bisherige Verhalten
        // unverändert erhalten.
        // GEÄNDERT: Prüft jetzt, ob das aktuell ausgewählte Element
        // (Projekt ODER Rechnung) zum neu ausgewählten Kunden gehört,
        // bevor `selectedItem` zurückgesetzt wird (siehe Kommentar oben
        // zum ursprünglichen Zweck dieser Prüfung – unverändert, nur um
        // Rechnungen erweitert).
        .onChange(of: selectedClient?.id) { _, _ in
            if let item = selectedItem, let newClient = selectedClient,
               item.belongs(to: newClient) {
                return
            }
            selectedItem = nil
        }
        // NEU: Globale Tastenkürzel ⌘C (neuer Kunde), ⌘P (neues Projekt)
        // und ⌘R (neue Rechnung).
        //
        // WICHTIG: Vorher lief das über `.onKeyPress()` mit einem Guard auf
        // "keine Modifier-Tasten" – bewusst so, weil `.onKeyPress()` unter
        // macOS ⌘-Tastenkombinationen NICHT zuverlässig sieht: Die laufen
        // über `performKeyEquivalent()` auf Fenster-/Menü-Ebene, nicht über
        // den normalen keyDown-Pfad, den `.onKeyPress()` abhört (exakt
        // dasselbe Problem, das schon beim ⌘+Backspace-Shortcut in
        // ProjectDetailView aufgetreten ist – siehe dortiger Kommentar).
        // Für ⌘C/⌘P deshalb jetzt derselbe Ansatz wie dort: zwei
        // unsichtbare Buttons mit `.keyboardShortcut()`, die sich wie
        // Menüpunkte direkt beim Fenster registrieren und zuverlässig
        // auslösen, unabhängig davon, welche der drei Spalten (Kunden/
        // Projekte/Details) gerade den Eingabefokus hat.
        //
        // ACHTUNG: ⌘C ist systemweit als "Kopieren" belegt. Solange die App
        // selbst keine eigene Kopieren-Funktion hat, kollidiert das mit
        // nichts – falls später mal Kopieren (z.B. von Asset-Pfaden) dazukommt,
        // müsste dieser Shortcut noch mal überdacht werden.
        // NEU (Feature „Überall mit ⌘⌫ löschen"): Der Verteiler wird hier
        // bereitgestellt, damit ihn die Bereiche in der Seitenleiste, der
        // mittleren Spalte und dem Detailbereich von unten erreichen –
        // gleiches Muster wie die App-weiten Manager.
        .environment(deleteController)
        .background(
            Group {
                Button("Neuer Kunde") {
                    showingAddClient = true
                }
                .keyboardShortcut("c", modifiers: [.command])

                Button("Neues Projekt") {
                    showingAddProject = true
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(selectedClient == nil)

                // NEU: ⌘R öffnet dasselbe Sheet wie der "Neue Rechnung"-
                // Toolbar-Button in ProjectListView (siehe dort).
                Button("Neue Rechnung") {
                    showingAddInvoice = true
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(selectedClient == nil)

                // NEU (⌘F, Globale Suche): Bewusst OHNE `.disabled(...)` –
                // anders als ⌘P/⌘R soll die Suche IMMER auslösbar sein,
                // unabhängig davon, ob gerade ein Kunde ausgewählt ist
                // (man sucht ja i.d.R. genau deshalb, WEIL man noch nicht
                // weiß, bei welchem Kunden man landen muss).
                Button("Suchen") {
                    // ⚠️ TEMPORÄR (Performance-Messung 2026-10-12) – siehe `RenderProbe`.
                    RenderProbe.markSearchRequested()
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { showingGlobalSearch = true }
                }
                .keyboardShortcut("f", modifiers: [.command])

                // NEU (Feature „Überall mit ⌘⌫ löschen"): die beiden
                // Lösch-Kürzel – der eigentliche „was wird gelöscht"-Teil
                // steckt im Verteiler (siehe `KeyboardActionController`).
                // `.delete` ist die Backspace-Taste.
                Button("Löschen") {
                    deleteController.delete(withConfirmation: true)
                }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(!deleteController.canDelete || isAnyGlobalSheetPresented)

                Button("Ohne Rückfrage löschen") {
                    deleteController.delete(withConfirmation: false)
                }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!deleteController.canDelete || isAnyGlobalSheetPresented)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        )
        // NEU (⌘F, Globale Suche): Sheet mit dem eigentlichen Such-UI.
        // `.environment(projectManager)` explizit erneut gesetzt, gleiches
        // Muster wie bei anderen Sheets im Projekt (siehe z.B.
        // `ProjectListView`, Sheet für `InvoiceEditorView`).
        .sheet(isPresented: $showingGlobalSearch) {
            GlobalSearchView(onSelect: handleGlobalSearchSelection)
                .environment(projectManager)
        }
        // NEU (Startup-Warmup, Bugfix "Delay beim allerersten Play"):
        // Ganz oben (letzter Modifier) über der kompletten App eingehängt,
        // nicht nur über der Bibliothek – der Nutzer soll auch nicht in
        // der Kunden-/Projektliste herumklicken können, während im
        // Hintergrund noch initialisiert wird. Siehe
        // AppStartupOverlayView/AudioPlaybackService.warmUpAudioEngine()
        // für den Grund und die Umsetzung.
        // NEU (transfer.it-Upload-Feature): Muss über der GESAMTEN
        // NavigationSplitView liegen, nicht nur über der Detail-Spalte –
        // die aktive Drop-Zone bemisst sich an der Fensterbreite, nicht an
        // der Spaltenbreite (siehe MultiFileDragHelper). Bewusst UNTER dem
        // Startup-Overlay eingehängt, damit Letzteres oben bleibt.
        .overlay {
            TransferTopEdgeHintView(isVisible: transferUploadManager.isHoveringTopZone)
        }
        // NEU (transfer.it-Upload-Feature): Erfolgsmeldung nach
        // abgeschlossenem Upload, siehe TransferToastView. Ebenfalls
        // fensterweit statt an eine bestimmte Spalte gebunden – der Nutzer
        // kann beim Fertigwerden eines Uploads gerade in einem ganz
        // anderen Projekt/Kunden unterwegs sein.
        .overlay {
            TransferToastView(toast: transferUploadManager.toast)
        }
        // NEU (⌘Z, 2026-10-02): Der Rückgängig-Hinweis, gleiche Ecke wie der
        // Upload-Toast (dort steht die Begründung für das eigene Overlay).
        // Bewusst DANACH eingehängt: Ist gerade ein Upload fertig geworden,
        // bleibt dessen Meldung oben liegen – sie ist die seltenere und
        // flüchtigere Nachricht.
        .overlay {
            UndoHintToastView(feedback: undoService.feedback)
        }
        // NEU (2026-09-30): Das Info-Panel (⌘I) liegt jetzt fensterweit
        // über allem – nur so kann es auch etwas über die Kundenliste oder
        // eine Zeile der Projektliste sagen. Bewusst UNTER dem
        // Startbildschirm eingehängt, damit dieser oben bleibt.
        .overlay {
            AssetInfoOverlay()
        }
        .environment(assetInfoTooltipController)
        // NEU (Alltagsversüßer): Kritz liegt über der gesamten Arbeit,
        // aber UNTER dem Startbildschirm. Die Einblendungen fangen nur die
        // Fläche ihrer Karte ab; der Rest des Fensters bleibt bedienbar.
        .overlay {
            DelightOverlayHost()
        }
        .overlay {
            AppStartupOverlayView()
        }
        // NEU (Einstellungen-Ausbau): Erscheinungsbild und Akzentfarbe.
        // Ganz außen, damit wirklich jeder Inhalt des Fensters erfasst ist
        // – auch die Überlagerungen (Toast, Startbildschirm).
        .appAppearance()
        // NEU (Einstellungen-Ausbau): „Zuletzt geöffnete Auswahl
        // wiederherstellen“. Zwei Auslöser sind nötig, siehe
        // `didRestoreSelection`: `onAppear` greift, wenn die Daten schon
        // bereitstehen (z.B. beim Zurückkehren aus dem Bibliothek-Modus),
        // der `onChange` auf die Kundenzahl greift beim allerersten Start,
        // weil `clients` dort erst nach dem asynchronen Laden gefüllt wird.
        .onAppear { restoreLastSelectionIfPossible() }
        // NEU (⌘Z, 2026-10-02): Das Kürzel wird EINMAL beim Erscheinen der
        // Hauptansicht eingehängt (der Monitor prüft bei jedem Druck selbst,
        // wer die Taste haben will – siehe `UndoService.handleShortcut`).
        // Hier und nicht im `AppDelegate`, weil das Kürzel nur Sinn ergibt,
        // solange dieses Fenster lebt.
        .onAppear { undoService.installShortcutMonitor() }
        // NEU (Wunsch 2026-10-02): Die Eingabetaste startet das Umbenennen des
        // ausgewählten Objekts (wie im Finder). Ebenfalls genau einmal, hier –
        // die Taste gehört EINEM Besitzer, der Verteiler entscheidet dann,
        // welcher Bereich gemeint ist (siehe `KeyboardActionController`).
        .onAppear { deleteController.installReturnKeyMonitor() }
        // NEU (Wunsch 2026-10-06): ⌘C/⌘V/⌥⌘V für Assets – ebenfalls als
        // Monitor, damit das vorhandene ⌘C „Neuer Kunde“ nur dann weicht, wenn
        // wirklich Assets gemeint sind (siehe
        // `KeyboardActionController.installCopyPasteMonitor`).
        .onAppear { deleteController.installCopyPasteMonitor() }
        // NEU (Wunsch 2026-10-06): ⌥P springt zum zuletzt geöffneten Projekt.
        // Hier eingehängt und nicht als unsichtbarer Knopf wie die übrigen
        // globalen Kürzel – die Begründung steht bei
        // `installLastProjectMonitor`.
        .onAppear { installLastProjectMonitor() }
        .onDisappear { undoService.removeShortcutMonitor() }
        .onDisappear { removeLastProjectMonitor() }
        // NEU (Alltagsversüßer): Zeitplan starten/anhalten. Der App-weite
        // Regisseur prüft beim Feuern selbst, ob Cartaux gerade aktiv ist.
        .onAppear { DelightEngine.shared.start() }
        .onDisappear { DelightEngine.shared.stop() }
        .onChange(of: projectManager.clients.count) { _, _ in restoreLastSelectionIfPossible() }
        // NEU: Bei jeder Änderung der Auswahl den aktuellen Stand merken.
        // Bewusst mit Verzögerung gespeichert (siehe
        // `AppSettingsStore.scheduleSelectionSave`) – die Auswahl ändert
        // sich bei jedem Klick, ein sofortiges Schreiben wäre reine
        // Festplattenlast ohne Nutzen.
        .onChange(of: selectedClient?.id) { _, newValue in
            // NEU (Performance, 2026-10-12): Den Auswahl-Spiegel nachführen –
            // bewusst IN diesem Handler statt als eigener `.onChange`-Modifier:
            // Die `body`-Kette ist so lang, dass der Swift-Type-Checker bei
            // jedem ZUSÄTZLICHEN Modifier darin aufgibt („unable to type-check
            // this expression in reasonable time"). Die Zeilen lesen den
            // Spiegel später in ihrem eigenen Body (siehe `SelectionMirror`).
            selectionMirror?.clientID = newValue
            persistSelection()
            recordRecentVisit()
            recordLastOpenedProject()
        }
        .onChange(of: selectedItem?.id) { _, newValue in
            selectionMirror?.itemID = newValue
            persistSelection()
            recordRecentVisit()
            recordLastOpenedProject()
        }
        .onChange(of: appMode) { _, _ in persistSelection() }
        .onChange(of: selectedLibraryTab) { _, _ in persistSelection() }
    }

    private var windowColumns: some View {
        NavigationSplitView {
            SidebarView(selectedClient: $selectedClient, showingAddClient: $showingAddClient, appMode: $appMode)
                .background(SidebarWidthRecorder())
                .navigationSplitViewColumnWidth(min: 140, ideal: appSettings.data.sidebar.width, max: 440)
        } detail: {
            ProjectColumns(mode: appMode, projectWidth: $appSettings.data.list.projectColumnWidth) {
                if appMode == .library {
                    LibraryTabListView(selectedTab: $selectedLibraryTab)
                } else if let client = selectedClient {
                    ProjectListView(clientId: client.id, selectedItem: $selectedItem,
                                    showingAddProject: $showingAddProject, showingAddInvoice: $showingAddInvoice)
                } else {
                    ActiveProjectsView(selectedClient: $selectedClient, selectedItem: $selectedItem)
                }
            } detail: {
                workspaceDetail
            }
        }
    }

    private var workspaceDetail: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            // GEÄNDERT (Layout-Überarbeitung): Die Detail-Spalte zeigt jetzt
            // den eigentlichen Inhalt des in `LibraryTabListView` (mittlere
            // Spalte) ausgewählten Bereichs – exakt dasselbe Prinzip wie im
            // normalen Modus ("Kunde links ausgewählt -> Details rechts").
            if appMode == .library {
                switch selectedLibraryTab {
                case .music:
                    SoundLibraryView(category: .music, isSearchFieldFocused: $isLibrarySearchFocused)
                        .navigationTitle(LibraryTab.music.title)
                case .soundEffects:
                    SoundLibraryView(category: .soundEffect, isSearchFieldFocused: $isLibrarySearchFocused)
                        .navigationTitle(LibraryTab.soundEffects.title)
                case .media:
                    MediaAssetsView(
                        categoryFilter: $mediaCategoryFilter,
                        isSearchFieldFocused: $isLibrarySearchFocused
                    )
                        .navigationTitle(LibraryTab.media.title)
                }
            } else if let client = selectedClient, let item = selectedItem,
                      item.belongs(to: client) {
                switch item {
                case .project(let project):
                    // BUGFIX: Ohne `.id(project.id)` behandelt SwiftUI diese
                    // View beim direkten Wechsel zwischen zwei Projekten
                    // (z.B. über Sidebar/ProjectListView/ActiveProjectsView)
                    // als DIESELBE Instanz und aktualisiert nur die
                    // `client`/`project`-Parameter, statt eine neue
                    // ProjectDetailView zu erzeugen. Dadurch blieben u.a.
                    // `selectedAssetIDs`/`lastClickedAssetID`/`quickLookURL`
                    // (State in ProjectDetailView) vom VORHERIGEN Projekt
                    // stehen, und `onAppear`/`onDisappear` feuerten nicht
                    // erneut – sichtbar u.a. als: Pfeiltasten-Navigation und
                    // QuickLook funktionierten nach einem Projektwechsel nur
                    // noch, wenn man vorher zufällig schon ein Asset im NEUEN
                    // Projekt angeklickt hatte. `.id(project.id)` erzwingt
                    // eine echte Neuerzeugung der View bei jedem
                    // Projektwechsel und setzt damit zuverlässig deren
                    // gesamten @State zurück.
                    ProjectDetailView(client: client, project: project)
                        .id(project.id)
                case .invoice(let invoice):
                    InvoiceDetailView(client: client, invoice: invoice)
                        .id(invoice.id)
                case .moneyEntry(let entry):
                    // NEU (Geld-eintragen-Feature): Ein Betrag ohne
                    // Rechnung (Fiverr/Dollar bzw. Bar/Euro). Die
                    // Detail-Spalte zeigt ihn an und erlaubt Korrektur +
                    // Löschen – siehe MoneyEntryDetailView.
                    MoneyEntryDetailView(client: client, entry: entry)
                        .id(entry.id)
                }
            } else if let client = selectedClient {
                // NEU: Kunde ausgewählt, aber (noch) kein Projekt/keine
                // Rechnung – statt des reinen Platzhaltertexts (jetzt nur
                // noch für den Fall "gar kein Kunde ausgewählt" weiter
                // unten) zeigt die Detail-Spalte hier die digitale
                // Pinnwand dieses Kunden. Siehe ClientPinboardView.swift /
                // Feature-Plan "Digitale Pinnwand pro Kunde".
                ClientPinboardView(
                    client: client,
                    // NEU (Zonen-Feature, Feature-Plan Abschnitt 8, Schritt
                    // 6): Setzt `selectedItem` exakt so, wie es beim
                    // regulären Klick auf ein Projekt in `ProjectListView`
                    // bereits passiert (siehe dortiges
                    // `selectedItem = .project(project)`). `selectedClient`
                    // bleibt unverändert – die Pinnwand wird ja immer
                    // innerhalb des bereits ausgewählten Kunden gezeigt,
                    // ein Projekt-Link kann laut `PinboardZoneLink` (siehe
                    // Pinboard.swift) ohnehin nur auf ein Projekt DESSELBEN
                    // Kunden zeigen.
                    onNavigateToProject: { projectId in
                        guard let project = client.projects.first(where: { $0.id == projectId }) else { return }
                        selectedItem = .project(project)
                    }
                )
                .id(client.id)
            } else {
                // GEÄNDERT (Dashboard): Stand hier vorher nur der Satz
                // "Wähle einen Kunden aus", zeigt die Detail-Spalte jetzt
                // eine Übersicht über alles, was kundenübergreifend
                // interessant ist (Kennzahlen, Einnahmen getrennt nach
                // Währung, Monatsverlauf, letzte Rechnungen, aktive
                // Projekte). Siehe DashboardView.
                //
                // Die beiden Bindings werden durchgereicht, damit man aus
                // den Listen im Dashboard direkt in einen Kunden bzw. ein
                // Projekt springen kann.
                DashboardView(selectedClient: $selectedClient, selectedItem: $selectedItem)
            }
        }
    }

    // MARK: - Zuletzt geöffnete Auswahl

    /// Merkt sich die aktuelle Auswahl als IDs (siehe `LastSelectionState`).
    ///
    /// Bewusst nur IDs und nicht die Werte selbst: Nach einem Neustart sind
    /// die gespeicherten Optionals (Datentypen mit Datum, verschachtelten
    /// Listen …) bereits veraltet, während die ID immer noch eindeutig
    /// benennt, WAS gemeint war.
    private func persistSelection() {
        let store = AppSettingsStore.shared
        guard store.data.general.rememberLastSelection else { return }

        store.lastSelection.clientID = selectedClient?.id
        store.lastSelection.mode = appMode == .library ? "library" : "projectManager"
        switch selectedLibraryTab {
        case .music: store.lastSelection.libraryTab = "music"
        case .soundEffects: store.lastSelection.libraryTab = "soundEffects"
        case .media: store.lastSelection.libraryTab = "media"
        }

        // Immer zuerst alles leeren: Sonst bliebe z.B. eine früher geöffnete
        // Rechnung gemerkt, während längst ein Projekt offen ist – und beim
        // nächsten Start würde die Rechnung statt des Projekts erscheinen.
        store.lastSelection.projectID = nil
        store.lastSelection.invoiceID = nil
        store.lastSelection.moneyEntryID = nil
        switch selectedItem {
        case .project(let project): store.lastSelection.projectID = project.id
        case .invoice(let invoice): store.lastSelection.invoiceID = invoice.id
        case .moneyEntry(let entry): store.lastSelection.moneyEntryID = entry.id
        case nil: break
        }

        store.scheduleSelectionSave()
    }

    /// NEU (Startup-Preload, 2026-09-29): Merkt sich, welcher Kunde (und
    /// welches Projekt darin) zuletzt offen war. Daraus lädt
    /// `StartupPreloader` beim NÄCHSTEN Start die Pinnwand-Bilder und
    /// Projekt-Vorschaubilder vor.
    ///
    /// Bewusst UNABHÄNGIG von `general.rememberLastSelection`: Diese
    /// Einstellung steuert ausschließlich, ob die Auswahl beim Start
    /// WIEDERHERGESTELLT wird. Die Besuchsliste stellt nie etwas wieder her,
    /// sie dient allein dem Vorladen – hinge sie an der Einstellung, wäre
    /// „Zuletzt geöffnete Auswahl wiederherstellen“ ein verstecktes
    /// Leistungs-Opt-out.
    private func recordRecentVisit() {
        guard appMode == .projectManager, let client = selectedClient else { return }
        switch selectedItem {
        case .project(let project) where client.projects.contains(where: { $0.id == project.id }):
            AppSettingsStore.shared.recordNavigationVisit(clientID: client.id, projectID: project.id)
        case nil:
            AppSettingsStore.shared.recordNavigationVisit(clientID: client.id, projectID: nil)
        default:
            // Invoices, money entries and an outgoing customer's stale
            // selection are not visits to a pinboard or project.
            break
        }
    }

    /// NEU (Wunsch 2026-10-06): Merkt sich das zuletzt geöffnete Projekt – das
    /// Ziel von ⌥P (siehe `jumpToLastOpenedProject`).
    ///
    /// Bewusst UNABHÄNGIG von `general.rememberLastSelection`, genau wie
    /// `recordRecentVisit` daneben, aber aus einem anderen Grund: Die
    /// Einstellung steuert, ob die Auswahl beim START wiederhergestellt wird.
    /// ⌥P ist dagegen ein jederzeit verfügbares „bring mich zurück“ und muss
    /// auch dann funktionieren, wenn man das automatische Wiederherstellen
    /// abgeschaltet hat.
    ///
    /// Nur PROJEKTE: Der Name sagt „letztes offenes Projekt“, also bleiben
    /// Rechnungen und Geldeinträge ausdrücklich ohne Wirkung – der zuletzt
    /// gemerkte Projekteintrag bleibt dann einfach stehen. Wer eine Rechnung
    /// ansieht und ⌥P drückt, landet wieder in dem Projekt, das eben noch
    /// offen war; das ist genau das, was das Kürzel verspricht.
    private func recordLastOpenedProject() {
        guard let client = selectedClient,
              case .project(let project) = selectedItem else { return }
        AppSettingsStore.shared.recordLastOpenedProject(
            clientID: client.id,
            projectID: project.id,
            clientName: client.name,
            projectName: project.name)
    }

    // MARK: - ⌥P: zum zuletzt geöffneten Projekt springen

    /// Hängt den Beobachter für ⌥P ein.
    ///
    /// ⚠️ ALS MONITOR UND NICHT ALS UNSICHTBARER KNOPF – anders als die
    /// übrigen globalen Kürzel der App (⌘C/⌘P/⌘R/⌘F/⌘⌫, siehe die
    /// `Button`s weiter oben). Der Grund ist die TASTE: ⌥-Kombinationen sind
    /// auf dem Mac ZEICHEN (⌥P tippt „π“). Ein Knopf mit
    /// `.keyboardShortcut("p", modifiers: [.option])` gehört dem Fenster und
    /// würde damit einem Textfeld das „π“ wegnehmen – im Umbenennen-Feld, in
    /// der Suche, in den Metadaten-Feldern. Der Monitor kann VORHER fragen,
    /// wer die Taste eigentlich haben will (siehe `handleLastProjectShortcut`)
    /// und sie sonst unverändert weiterlaufen lassen. `UndoService` (⌘Z) und
    /// `KeyboardActionController` (↩, ⌘C/⌘V) machen es aus demselben Grund
    /// genauso.
    private func installLastProjectMonitor() {
        guard lastProjectMonitor == nil else { return }
        lastProjectMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleLastProjectShortcut(event)
        }
    }

    private func removeLastProjectMonitor() {
        if let lastProjectMonitor {
            NSEvent.removeMonitor(lastProjectMonitor)
        }
        lastProjectMonitor = nil
    }

    /// `nil` = Ereignis verbraucht (das Kürzel war gemeint), sonst das Ereignis
    /// unverändert zurück – dieselbe Vereinbarung wie in `UndoService`.
    private func handleLastProjectShortcut(_ event: NSEvent) -> NSEvent? {
        // `charactersIgnoringModifiers` und nicht `characters`: Mit ⌥ liefert
        // `characters` das getippte Sonderzeichen (bei ⌥P also „π“), erstere
        // die zugrunde liegende Taste („p“) – unabhängig vom Tastaturlayout.
        guard event.charactersIgnoringModifiers?.lowercased() == "p" else { return event }
        // NUR ⌥ allein: ⌘P ist „Neues Projekt“ und ⌥⇧P/⌥⌘P gehören niemandem.
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.option] else { return event }

        // Ein Textfeld hat den Fokus: Dort IST ⌥P das Zeichen „π“. Gleiche
        // Regel wie bei ⌘Z und der Eingabetaste an anderer Stelle.
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }
        // Bei offenem Blatt/Fenster (globale Suche, „Neuer Kunde“, …) NICHT
        // eingreifen: Der Sprung würde dahinter passieren und der Dialog
        // zeigte danach etwas anderes an, als er gleich speichert.
        if NSApp.keyWindow?.attachedSheet != nil || NSApp.modalWindow != nil { return event }

        jumpToLastOpenedProject()
        return nil
    }

    /// Springt zum zuletzt geöffneten Projekt – auch über einen Programm-
    /// Neustart hinweg, denn gemerkt wird in `last_selection.json` (siehe
    /// `AppSettingsStore.recordLastOpenedProject`).
    ///
    /// Gesucht wird IMMER frisch in den geladenen Kunden: Das Projekt kann
    /// inzwischen umbenannt, verschoben oder gelöscht worden sein. Ein
    /// gespeicherter Verweis auf das damalige Objekt wäre veraltet – die IDs
    /// benennen dagegen bis heute eindeutig, WAS gemeint war (dasselbe Prinzip
    /// wie bei `restoreLastSelectionIfPossible`).
    private func jumpToLastOpenedProject() {
        guard let remembered = AppSettingsStore.shared.lastSelection.lastOpenedProject else {
            UndoService.shared.noteHint("Noch kein Projekt geöffnet", detail: "⌥P merkt sich das zuletzt geöffnete Projekt")
            return
        }

        guard let target = locate(remembered) else {
            UndoService.shared.noteHint(
                "Projekt nicht mehr vorhanden",
                detail: "»\(remembered.projectName)« bei »\(remembered.clientName)«")
            return
        }

        // Reihenfolge wie in `restoreLastSelectionIfPossible`: erst das
        // Element, dann der Kunde – der `onChange(of: selectedClient)`-Handler
        // lässt ein Element stehen, das zum neuen Kunden gehört (siehe dort).
        selectedItem = .project(target.project)
        selectedClient = target.client
        // Der Sprung soll auch dann funktionieren, wenn man gerade in der
        // Bibliothek steht – dort gibt es keine Projektdetails zu sehen.
        appMode = .projectManager

        UndoService.shared.noteHint(
            "Zuletzt geöffnetes Projekt",
            detail: "\(target.client.name) · \(target.project.name)")
    }

    /// Sucht das gemerkte Projekt in den geladenen Daten.
    ///
    /// Zweiter Versuch über ALLE Kunden: Wandert ein Projekt in der Datenbank
    /// zu einem anderen Kunden (oder wurde der Kunde neu angelegt und das
    /// Projekt neu zugeordnet), ist die gemerkte Kunden-ID veraltet – die
    /// Projekt-ID trifft aber weiterhin genau ein Projekt.
    private func locate(_ remembered: LastOpenedProjectRecord) -> (client: Client, project: Project)? {
        if let client = projectManager.clients.first(where: { $0.id == remembered.clientID }),
           let project = client.projects.first(where: { $0.id == remembered.projectID }) {
            return (client, project)
        }
        for client in projectManager.clients {
            if let project = client.projects.first(where: { $0.id == remembered.projectID }) {
                return (client, project)
            }
        }
        return nil
    }

    /// Stellt die zuletzt geöffnete Auswahl wieder her – aber nur, wenn das
    /// in den Einstellungen eingeschaltet ist, die Daten geladen sind und
    /// der Nutzer nicht inzwischen selbst etwas angeklickt hat.
    private func restoreLastSelectionIfPossible() {
        guard !didRestoreSelection else { return }
        guard AppSettingsStore.shared.data.general.rememberLastSelection else {
            didRestoreSelection = true
            return
        }
        // Vor dem Laden der Daten gibt es nichts wiederherzustellen – der
        // nächste Aufruf (über `onChange` der Kundenzahl) erledigt es.
        guard projectManager.isDataReady else { return }
        // Hat der Nutzer in der Zwischenzeit bereits selbst etwas gewählt,
        // hat seine Auswahl Vorrang vor der gespeicherten.
        guard selectedClient == nil, selectedItem == nil else {
            didRestoreSelection = true
            return
        }
        didRestoreSelection = true

        let store = AppSettingsStore.shared

        if store.lastSelection.mode == "library" {
            switch store.lastSelection.libraryTab {
            case "soundEffects": selectedLibraryTab = .soundEffects
            case "media": selectedLibraryTab = .media
            default: selectedLibraryTab = .music
            }
            appMode = .library
            return
        }

        guard let clientID = store.lastSelection.clientID,
              let client = projectManager.clients.first(where: { $0.id == clientID }) else { return }

        // Reihenfolge: erst das Element, dann der Kunde. Grund ist der
        // `onChange(of: selectedClient)`-Handler weiter oben: Er setzt ein
        // Element zurück, das nicht zum neu gewählten Kunden gehört. Läuft
        // er, ist das Element bereits korrekt gesetzt und gehört zum Kunden
        // -> er greift nicht ein.
        if let projectID = store.lastSelection.projectID,
           let project = client.projects.first(where: { $0.id == projectID }) {
            selectedItem = .project(project)
        } else if let invoiceID = store.lastSelection.invoiceID,
                  let invoice = client.invoices.first(where: { $0.id == invoiceID }) {
            selectedItem = .invoice(invoice)
        } else if let entryID = store.lastSelection.moneyEntryID,
                  let entry = client.moneyEntries.first(where: { $0.id == entryID }) {
            selectedItem = .moneyEntry(entry)
        }
        selectedClient = client
    }

    // NEU (Bugfix, Type-to-Search im Bibliothek-Modus): Fokussiert das
    // Suchfeld der aktuell sichtbaren Bibliothek-Detail-View. `DispatchQueue
    // .main.async` statt einer direkten Zuweisung, da die Detail-Spalte
    // (bedingt in der `detail:`-Closure gerendert, siehe oben) zum
    // Zeitpunkt dieses Aufrufs unter Umständen noch gar nicht (neu)
    // aufgebaut ist – der Fokus wird dadurch erst im nächsten
    // Runloop-Durchlauf gesetzt, wenn die Ziel-View sicher existiert.
    // Gleiches Vorsichtsmuster wie das bewusste `DispatchQueue.main.async`
    // in `TypeToFocusSearchModifier` beim Anhängen des getippten Zeichens.
    private func focusLibrarySearchField() {
        DispatchQueue.main.async {
            isLibrarySearchFocused = true
        }
    }

    // NEU (⌘F, Globale Suche): Setzt einen Treffer aus `GlobalSearchView`
    // in die konkrete App-Navigation um. Verlässt dabei IMMER den
    // Bibliothek-Modus (falls gerade aktiv) – ein Suchtreffer ist per
    // Definition ein Kunden-/Projekt-/Rechnungs-Ergebnis, die Bibliothek
    // kennt `GlobalSearchEngine` bewusst nicht (siehe dort).
    private func handleGlobalSearchSelection(_ result: GlobalSearchResult) {
        // NEU (Wunsch 2026-10-04): Ein Medien-Fach ist ebenfalls ein reines
        // Navigationsziel – es öffnet den Medien-Tab MIT diesem Filter.
        // Steht bewusst VOR dem `libraryTab`-Fall (eigener Fall, beide sind
        // Navigationsziele, aber mit unterschiedlicher Wirkung).
        if case .mediaCategory(let category) = result {
            appMode = .library
            selectedLibraryTab = .media
            mediaCategoryFilter = category
            selectedClient = nil
            selectedItem = nil
            focusLibrarySearchField()
            return
        }

        // NEU: Die drei Bibliothek-Bereiche sind KEINE Daten-, sondern
        // Navigationsziele – sie schalten deshalb in den Bibliothek-Modus
        // und leeren die Kunden-/Projekt-Auswahl (dort gibt es beides
        // nicht). Danach ist der Weg über das lokale Suchfeld des
        // jeweiligen Bereichs frei.
        if case .libraryTab(let tab) = result {
            appMode = .library
            selectedLibraryTab = tab
            // NEU (2026-10-04): Ein Bereichswechsel zeigt IMMER alles – sonst
            // bliebe ein vorher gewähltes Medien-Fach unsichtbar stehen und
            // würde die Liste einschränken, ohne dass man weiß warum.
            mediaCategoryFilter = nil
            selectedClient = nil
            selectedItem = nil
            // Gleiches Vorsichtsmuster wie bei jedem Bibliothek-Wechsel
            // (siehe `.onChange(of: appMode)`) – ohne das bliebe der
            // Tastatur-Fokus in der vorherigen Ansicht hängen.
            focusLibrarySearchField()
            return
        }

        appMode = .projectManager
        switch result {
        case .client(let client):
            selectedClient = client
            selectedItem = nil
        case .project(let project, let client):
            selectedClient = client
            selectedItem = .project(project)
        case .invoice(let invoice, let client):
            selectedClient = client
            selectedItem = .invoice(invoice)
        case .asset(_, let project, let client):
            // NEU: Ein Asset selbst ist kein eigener `ProjectListItem`-Fall
            // (nur Projekte/Rechnungen sind das, siehe `ProjectListItem`)
            // – die Detail-Spalte springt deshalb zum UMGEBENDEN Projekt.
            // Das konkrete Asset dort selbst zu markieren/aufzuklappen
            // würde eine zusätzliche Selection-Schnittstelle in
            // `ProjectDetailView` voraussetzen, die aktuell nicht
            // existiert.
            selectedClient = client
            selectedItem = .project(project)
        case .libraryTab:
            // Wurde oben bereits behandelt – hier nur, damit der `switch`
            // vollständig bleibt.
            break
        case .mediaCategory:
            // Ebenfalls oben behandelt (eigener Fall gleich am Anfang).
            break
        }
    }
}
