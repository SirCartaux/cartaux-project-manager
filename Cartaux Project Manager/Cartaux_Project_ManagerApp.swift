import SwiftUI

@main
struct CartauxProjectManagerApp: App {
    @State private var projectManager = ProjectManager()
    // NEU (Bibliothek-Feature): Eigener, von `projectManager` unabhängiger
    // Manager für die Audio-/Media-Bibliothek (siehe MediaLibraryManager.swift).
    @State private var mediaLibraryManager = MediaLibraryManager()
    // NEU (transfer.it-Upload-Feature): App-weiter Service, der laufende
    // Uploads pro Projekt am Leben hält – MUSS hier oben leben und nicht in
    // ProjectDetailView, weil Letztere bei jedem Projektwechsel komplett
    // neu gebaut wird (`.id(project.id)` in ContentView) und dabei ihren
    // gesamten @State verliert. Siehe TransferUploadManager.swift.
    @State private var transferUploadManager = TransferUploadManager()

    /// NEU (Performance, 2026-10-12): Der Auswahl-Spiegel für die Listenzeilen
    /// (siehe `SelectionMirror`). Er lebt hier oben – wie die Manager – und
    /// wird unten in die Umgebung gegeben; `ContentView` führt ihn nach, die
    /// Zeilen lesen ihn.
    @State private var selectionMirror = SelectionMirror()

    // NEU: Stellt sicher, dass beim Beenden der App ein eventuell noch
    // ausstehender (debounced) Speichervorgang abgeschlossen wird, siehe
    // AppDelegate.applicationShouldTerminate.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            // Unit tests exercise services with temporary fixtures; do not
            // start watchers or load/save the user's database in the host.
            if NSClassFromString("XCTestCase") == nil {
                ContentView()
                    .environment(projectManager)
                    // NEU (Performance, 2026-10-12): siehe `selectionMirror` oben.
                    .environment(selectionMirror)
                    // NEU (Bibliothek-Feature)
                    .environment(mediaLibraryManager)
                    // NEU (transfer.it-Upload-Feature)
                    .environment(transferUploadManager)
                    .font(.appFont(size: 13))
                    // NEU (Einstellungen-Ausbau): Erscheinungsbild und
                    // Akzentfarbe aus den Einstellungen anwenden. Die
                    // Schriftgröße braucht hier keine Zeile – sie steckt
                    // bereits in `Font.appFont` selbst (siehe AppFont.swift)
                    // und gilt damit unabhängig von dieser Stelle.
                    .appAppearance()
                    // NEU (Fenstergröße): Stabiler AppKit-Anker, der Größe
                    // und Position des Hauptfensters unabhängig von der
                    // SwiftUI-Typ-Signatur merkt. Siehe
                    // `MainWindowFrameStore`.
                    .background(MainWindowFrameProbe())
                    .onAppear {
                        // NEU: `@State`-Werte aus dieser Struct lassen sich nicht
                        // zuverlässig direkt im Adaptor/init zuweisen (Property-
                        // Wrapper sind zu diesem Zeitpunkt noch nicht "installiert").
                        // `.onAppear` ist der empfohlene, zuverlässige Zeitpunkt dafür.
                        appDelegate.projectManager = projectManager
                        // NEU (Bibliothek-Feature)
                        appDelegate.mediaLibraryManager = mediaLibraryManager

                        // NEU (Menüleisten-Timer, 2026-10-02): Der rote Punkt oben
                        // rechts. Bewusst HIER und nicht im `init` des AppDelegates
                        // – er braucht den fertigen `projectManager` (siehe die
                        // Begründung oben).
                        appDelegate.startMenuBarTimer()

                        // NEU (Wunsch 2026-10-06): Die GLOBALEN Auslöser für
                        // „neueste Datei in die Hand nehmen" (⌃⌥⌘S bzw.
                        // `notifyutil -p com.cartaux.quickdrag`) und für die
                        // Zwischenablage-Variante. Sie müssen unabhängig davon
                        // funktionieren, ob dieses Programm vorn ist – sonst müsste
                        // man für einen Export aus Premiere Pro hierher wechseln
                        // (siehe `QuickTriggerCenter`).
                        QuickTriggerCenter.shared.start()

                        // ⚠️ TEMPORÄR (Performance-Messung 2026-10-11): startet die
                        // Messhilfe, die in `$TMPDIR/cartaux-render.log` schreibt,
                        // wie oft welcher Teil der Oberfläche neu aufgebaut wird und
                        // wie lange der Main-Thread dabei hängt. NACH DER MESSUNG
                        // ENTFERNEN (siehe `RenderProbe`).
                        RenderProbe.start()

                        // NEU (Performance, Schriftarten-Menü der Pinnwand):
                        // Baut die Liste aller installierten Schriftfamilien
                        // samt Vorschau-Fonts schon jetzt im HINTERGRUND auf
                        // (siehe PinboardFontMenuCache.swift). Ohne das würde
                        // diese Arbeit beim allerersten Rechtsklick auf einen
                        // Pinnwand-Text anfallen – genau in dem Moment, in dem
                        // der Nutzer auf das Kontextmenü wartet. Hier fällt
                        // sie dagegen in die Zeit, in der ohnehin der
                        // Startbildschirm liegt (siehe AppStartupOverlayView),
                        // und blockiert dabei nichts.
                        PinboardFontMenuCache.shared.warmUp()
                    }
            }
        }
        // NEU (Fenstergröße): Eine großzügige Startgröße. Der stabile
        // Frame-Store unten überschreibt sie, sobald der Nutzer das Fenster
        // einmal selbst angepasst hat.
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified)
        // NEU (Alltagsversüßer): Ein eigenes Menü für Kritz. Damit lässt
        // sich ein Versüßer jederzeit von Hand herbeirufen – ohne erst in
        // die Einstellungen zu gehen – und jeder der 19 Typen einzeln
        // ansehen. Die Tastenkombination ist bewusst nicht mit den
        // bestehenden Kürzeln (⌘C, ⌘P, ⌘R, ⌘F, ⌘Z, ⌥P) belegt.
        .commands {
            CommandMenu("Kritz") {
                Button("Jetzt einen Versüßer zeigen") {
                    DelightEngine.shared.triggerNow()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Button("Neue Portion von DeepSeek holen") {
                    Task { await DelightEngine.shared.generateIfUseful(force: true) }
                }

                Menu("Vorschau") {
                    ForEach(DelightKind.allCases) { kind in
                        Button(kind.title) {
                            DelightEngine.shared.preview(kind: kind)
                        }
                    }
                }

            }
        }

        // NEU (Bild-Werkstatt): Ein eigenes Fenster für den Bildeditor.
        //
        // ⚠️ WARUM EIGENE WINDOWGROUP MIT KENNUNG:
        // Die Hauptgruppe hat keine Kennung und zeigt ContentView – sie ist
        // das Projektfenster, von dem es mehrere geben darf. Der Editor ist
        // dagegen ein Werkzeugfenster: Es soll sich unabhängig öffnen lassen,
        // mehrfach offen sein dürfen (zwei Bilder nebeneinander) und beim
        // Anklicken einer Datei NICHT das Projektfenster ersetzen.
        //
        // `for: ImageEditorLaunch.self` sorgt dafür, dass jeder Aufruf von
        // `openWindow(id:value:)` mit anderen Werten ein EIGENES Fenster
        // bekommt – bei gleichen Werten wird das bestehende nach vorn geholt.
        WindowGroup(id: ImageEditorWindow.sceneID, for: ImageEditorLaunch.self) { $launch in
            if let launch {
                ImageEditorWindowView(launch: launch)
                    .environment(projectManager)
                    .environment(mediaLibraryManager)
            } else {
                Text("Kein Bild ausgewählt")
                    .font(.appFont(size: 13))
                    .padding(40)
            }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 800)
        
        // NEU: Das Einstellungsfenster (Erreichbar über Menüleiste -> Settings oder Cmd + ,)
        // WICHTIG: `.environment(projectManager)` jetzt auch hier gesetzt –
        // SettingsView braucht ab jetzt Zugriff auf ProjectManager für den
        // neuen Datenbank-Export/Import (siehe SettingsView.swift). Vorher
        // fehlte das hier komplett, weil SettingsView bislang keinen
        // Environment-Zugriff brauchte.
        Settings {
            SettingsView()
                .environment(projectManager)
                // NEU (Bibliothek-Feature): SettingsView bekommt in Phase 14
                // (Media-Ordner-Auswahl) ebenfalls Bedarf an Environment-
                // Zugriff auf die Bibliothek (z.B. um beim Ändern des Media
                // Ordners künftig zu warnen, falls bereits Dateien importiert
                // wurden) – hier schon vorsorglich mit injiziert.
                .environment(mediaLibraryManager)
                // NEU (Einstellungen-Ausbau): Auch das Einstellungsfenster
                // selbst muss die Darstellungs-Einstellungen anwenden –
                // sonst ließe sich ein Umschalten auf „Dunkel“ nicht
                // beurteilen, weil das Fenster, in dem man es umstellt,
                // hell bliebe.
                .appAppearance()
        }
    }
}
