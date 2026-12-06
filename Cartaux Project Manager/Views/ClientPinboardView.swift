import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// NEU: Wird in der Detail-Spalte von `ContentView` angezeigt, wenn ein
/// Kunde ausgewählt ist, aber (noch) kein Projekt – siehe
/// `ContentView.body` (`detail:`-Closure) sowie den Feature-Plan
/// "Digitale Pinnwand pro Kunde". Zeigt eine frei gestaltbare Pinnwand:
/// anpassbare Hintergrundtextur + frei verschiebbare Bilder, alles
/// persistiert über `Client.pinboard` (siehe `Pinboard.swift`).
struct ClientPinboardView: View {
    @Environment(ProjectManager.self) private var projectManager
    let client: Client
    // NEU (Zonen-Feature, Feature-Plan Abschnitt 8, Schritt 6): Navigation
    // zu einem per Zone verknüpften Projekt – `ClientPinboardView` selbst
    // kennt weder `selectedClient` noch `selectedItem` (die leben in
    // `ContentView`), deshalb diese von außen durchgereichte Closure,
    // exakt analog zum bereits bestehenden Klick-Verhalten in
    // `ProjectListView`/`ActiveProjectsView` (siehe dortiges Setzen von
    // `selectedItem = .project(...)`, hier von `ContentView` 1:1
    // wiederverwendet). Wird aus `openPinboardZone` unten aufgerufen.
    let onNavigateToProject: (UUID) -> Void
    
    @State private var isTargetedForDrop = false
    // NEU (Bugfix "kein Rechtsklick-Kontextmenü mehr auf dem Hintergrund"):
    // Ersetzt den bisherigen Ansatz über eine eigene, per `.background(...)`
    // eingehängte NSView (`PinboardCanvasInteractionView.swift`), die
    // `rightMouseDown` selbst abgefangen hat. Seit `.dropDestination(...)`
    // auf derselben Fläche liegt, bekam diese eigene NSView Rechtsklicks
    // nicht mehr zuverlässig (AppKit/SwiftUI behandeln eine eigene
    // NSViewRepresentable-View und die von `.dropDestination` intern
    // benötigte Tracking-View offenbar als konkurrierende Kandidaten für
    // denselben Punkt – WELCHE davon den Klick bekommt, ist dabei nicht
    // stabil/dokumentiert, und weder eine andere Modifier-Reihenfolge noch
    // `.overlay(...)` statt `.background(...)` behob das zuverlässig).
    // Der robuste Ausweg: das native SwiftUI-`.contextMenu(...)` verwenden
    // (siehe unten) – das ist genau für die Koexistenz mit
    // `.dropDestination(...)` vorgesehen und funktioniert zuverlässig.
    // Einziger Haken: `.contextMenu`s Button-Actions bekommen KEINE
    // Klick-Koordinate (das war ursprünglich der Grund für die eigene
    // NSView). Lösung: Position laufend über `.onContinuousHover(...)`
    // mitschreiben – da sich die Maus zwischen Rechtsklick und Auswahl von
    // "Text einfügen" im Kontextmenü nicht mehr bewegt, ist der zuletzt
    // gemerkte Hover-Punkt exakt die Rechtsklick-Position.
    // GEÄNDERT (Performance-Bugfix): Der Punkt liegt in einem eigenen,
    // NICHT beobachteten Referenz-Objekt (siehe `PinboardPointerState`
    // unten).
    //
    // Warum: `.onContinuousHover` feuert bei JEDER Mausbewegung über der
    // Leinwand. Als `@State` löste jeder dieser Aufrufe eine komplette
    // Neuauswertung von `ClientPinboardView.body` aus – also den Aufbau der
    // gesamten Pinnwand inklusive ALLER `PinboardImageView`/
    // `PinboardTextView`. Da dieser Wert aber an keiner Stelle im View-Baum
    // gelesen wird (er wird ausschließlich SPÄTER in der Menü-Aktion
    // gebraucht), war das reine Verschwendung. Eine Änderung an einer
    // Property eines Nicht-`@Observable`-Objekts invalidiert die View
    // nicht – der `@State` hält es nur am Leben.
    @State private var pointerState = PinboardPointerState()
    // NEU: Welcher Pinnwand-Text sich gerade im Bearbeitungsmodus befindet
    // (nil = keiner). Nur EIN Text kann gleichzeitig bearbeitet werden.
    // Wird an `PinboardTextView.isEditing` durchgereicht – siehe dortiger
    // Kommentar zu `.pinboardTextInteraction(isEditing:)`, warum der
    // komplette AppKit-Interaktions-Layer während der Bearbeitung entfernt
    // werden muss.
    @State private var editingTextID: UUID? = nil
    
    // NEU (gleiches Muster wie ProjectDetailView.currentClient): `client`
    // ist eine unveränderliche Kopie, die ContentView beim Erzeugen dieser
    // View übergeben hat. Wird der Kunde währenddessen umbenannt, bleibt
    // diese Kopie mit dem alten Namen stehen – für die Pinnwand-DATEN
    // selbst ist das unkritisch (UUID-basierte Pfade in Application
    // Support, kein Bezug zum Kundennamen), aber der angezeigte Titel und
    // der aktuellste `pinboard`-Stand sollen trotzdem immer live aus dem
    // ProjectManager kommen, nicht aus dieser ggf. veralteten Kopie.
    private var currentClient: Client {
        projectManager.clients.first(where: { $0.id == client.id }) ?? client
    }
    
    private var pinboard: Pinboard {
        currentClient.pinboard ?? Pinboard()
    }

    // GEÄNDERT (Bugfix "Signalton beim Halten von Z" + "Kontextmenü
    // 'Zone löschen' spinnt rum"): War vorher `isZKeyHeld`, gesteuert über
    // `keyDown`/`keyUp` (= Übersicht nur sichtbar, SOLANGE "Z" gehalten
    // wird). Zwei Probleme damit:
    // 1. Ein `keyDown`, das von unserem lokalen Event-Monitor zwar
    //    ausgewertet, aber NICHT konsumiert wurde (`return event` statt
    //    `return nil`), lief anschließend weiter durch die normale
    //    Responder-Chain – landete dort aber bei NICHTS, das "Z" als
    //    Texteingabe/Tastaturkürzel verarbeitet hätte. macOS quittiert
    //    genau das mit dem bekannten Systemton ("Funk") – bei gehaltener
    //    Taste wiederholt sich das durch Key-Repeat ständig.
    // 2. Rechtsklick auf eine Zone ("Zone löschen" im Kontextmenü, siehe
    //    `PinboardZoneResizeHandle.swift`) während "Z" noch gehalten
    //    wurde: Weitere, durch Key-Repeat erzeugte "Z"-`keyDown`-Events
    //    kamen an, WÄHREND das `NSMenu` bereits eingeblendet war – `NSMenu`
    //    interpretiert Tastatureingaben während der Anzeige als
    //    Typeahead-Sprungnavigation (springt zum nächsten Eintrag, der mit
    //    dem gedrückten Buchstaben beginnt – hier "Zone löschen") und
    //    "kämpfte" dabei mit unserem eigenen Monitor um dieselben Events.
    //
    // Jetzt: Ein EINZELNER Tastendruck TOGGELT die Übersicht (an/aus) –
    // der Nutzer muss "Z" danach nicht mehr gedrückt HALTEN, um in Ruhe
    // rechtsklicken zu können (siehe `zKeyMonitor`-Setup unten, behebt
    // damit Problem 2 strukturell). Name entsprechend angepasst.
    @State private var isZoneOverviewVisible = false
    @State private var zKeyMonitor: Any? = nil

    // MARK: - Zonen-Erstellungsmodus (Feature-Plan Abschnitt 5/5b, Schritt 5)

    /// NEU: Welcher Link gerade "in Arbeit" ist, nachdem ein Web-Link oder
    /// eine Projekt-Referenz auf die Leinwand fallengelassen wurde (siehe
    /// `PinboardDropInteractionRepresentable.onBeginZoneCreation`), bis
    /// entweder das Rechteck fertig gezogen (`finishZoneCreation`) oder
    /// der Vorgang abgebrochen wird (Escape, siehe `escapeKeyMonitor`
    /// unten). `nil` = kein Erstellungsmodus aktiv.
    private struct ZoneCreationState {
        let link: PinboardZoneLink
        let hintText: String
    }
    @State private var zoneCreationState: ZoneCreationState? = nil
    // NEU: Hinweistext, der bereits WÄHREND eines noch laufenden,
    // EXTERNEN Drags (vor dem eigentlichen Loslassen) angezeigt wird
    // (Nutzerfluss A, Feature-Plan Abschnitt 1, Schritt 2 – "nicht erst
    // beim Loslassen"). Getrennt von `zoneCreationState`, weil hier noch
    // NICHTS "committet" ist – verlässt der Drag das Fenster wieder ohne
    // Drop, verschwindet nur dieser Wert (siehe
    // `onZoneCreationHintChanged` unten), nicht `zoneCreationState`.
    @State private var pendingZoneCreationHintText: String? = nil
    // NEU: Live-Vorschau-Rechteck (Canvas-Koordinatenraum) während der
    // Nutzer die neue Zone auszieht – siehe
    // `PinboardZoneCreationInteractionView.onRectChanged`.
    // GEÄNDERT (Performance-Bugfix): Das Vorschau-Rechteck liegt jetzt in
    // einem `@Observable`-Objekt statt direkt in `@State`. Grund: Die
    // Zieh-Geste schreibt bei JEDEM Mausereignis ein neues Rechteck. Als
    // `@State` wertete das jedes Mal den GESAMTEN `ClientPinboardView`-Body
    // neu aus (alle Bilder/Texte/Zonen), obwohl sich nur das Overlay
    // ändert. Das beobachtete Objekt wird nur an eine winzige Wrapper-View
    // (`ZoneCreationPreview` unten) gereicht, die als EINZIGE `.rect`
    // liest – dadurch rendert beim Ziehen nur noch dieses Overlay neu.
    @State private var zoneDraft = PinboardZoneDraft()
    // NEU: Ermöglicht das Abbrechen des Erstellungsmodus per Escape
    // (Feature-Plan Abschnitt 1, Nutzerfluss A Schritt 5), gleiches
    // Lifecycle-Muster wie `zKeyMonitor` oben.
    @State private var escapeKeyMonitor: Any? = nil

    /// NEU: Der aktuell anzuzeigende Hinweistext fürs Erstellungs-Overlay –
    /// entweder aus dem bereits committeten `zoneCreationState` (Nutzer hat
    /// gedroppt, zieht jetzt evtl. schon das Rechteck) oder, falls noch
    /// kein Drop stattgefunden hat, aus der reinen Drag-Vorschau
    /// (`pendingZoneCreationHintText`). `nil` = Erstellungs-Overlay wird
    /// nicht angezeigt.
    private var currentZoneCreationHintText: String? {
        zoneCreationState?.hintText ?? pendingZoneCreationHintText
    }

    // MARK: - Asynchrones Laden (Bugfix "Ruckler beim Anklicken eines Kunden")

    /// GEÄNDERT (Performance): Das Hintergrundbild kommt aus dem Cache bzw.
    /// wird asynchron nachgeladen. Im `body` steht nur noch ein
    /// Speicher-Lookup – kein `Data(contentsOf:)` und keine Dekodierung.
    ///
    /// Der geladene Wert trägt die Invalidierungs-Generation, für die er
    /// geladen wurde: Wird dieselbe Datei (fester Name wie „background.jpg“)
    /// ersetzt, ist der alte lokale Wert NICHT mehr gültig.
    @State private var loadedBackground: LoadedBackgroundImage? = nil

    private struct LoadedBackgroundImage {
        let url: URL
        let invalidations: Int
        let image: NSImage
    }

    private var backgroundInvalidations: Int {
        PinboardImageCache.shared.invalidationCount
    }

    // Render the interactive canvas immediately. Each image and the background
    // already load asynchronously; a slow/missing file must not gate the board.
    private var pinboardCanvas: some View {
        // ⚠️ TEMPORÄR (Performance-Messung 2026-10-12) – siehe `RenderProbe`:
        // Wie oft wird die Leinwand gebaut? Beim Kundenwechsel ist genau das
        // die verdächtige Arbeit.
        let _ = RenderProbe.bodyEvaluated("ClientPinboardView.canvas")
        // `return` nötig: Mit der zusätzlichen Zeile oben ist der Body nicht
        // mehr ein einzelner Ausdruck (siehe Typ `some View`).
        return GeometryReader { proxy in
            // NEU (Performance): `currentClient`/`pinboard` sind BERECHNETE
            // Properties – jeder Zugriff sucht den Kunden linear in
            // `projectManager.clients` und legt im `nil`-Fall zusätzlich ein
            // frisches `Pinboard()` an. Im bisherigen Code passierte das
            // mehrfach pro Auswertung dieses `body` (Hintergrund, Bilder,
            // Zonen, Texte, Bild-URLs). Hier einmal pro Durchlauf in lokale
            // Konstanten gezogen. Die Closures weiter unten (Verschieben,
            // Löschen, ...) verwenden bewusst WEITERHIN `currentClient` –
            // die laufen erst später, zum Zeitpunkt der Nutzeraktion, und
            // brauchen dann den dann aktuellen Stand.
            let liveClient = currentClient
            let board = liveClient.pinboard ?? Pinboard()
            // Skalierungsfaktor, um den festen Referenz-Koordinatenraum
            // (Pinboard.canvasSize) auf die tatsächlich verfügbare Fläche
            // abzubilden – `min(...)`, damit die komplette Leinwand sichtbar
            // bleibt (Letterboxing/Pillarboxing je nach Seitenverhältnis
            // des Fensters), statt sie zu verzerren oder abzuschneiden.
            let scale = min(
                proxy.size.width / Pinboard.canvasSize.width,
                proxy.size.height / Pinboard.canvasSize.height
            )
            
            ZStack(alignment: .topLeading) {
                backgroundView
                    // NEU (Wunsch: Hintergrund-Klick beendet Text-Bearbeitung):
                    // `.contentShape(Rectangle())` macht die komplette
                    // Hintergrund-Fläche tappbar, nicht nur die tatsächlich
                    // undurchsichtig gezeichneten Pixel (relevant z.B. für
                    // `defaultBackgroundTexture`). Bilder/Texte liegen im
                    // ZStack darüber und haben ihre eigene, per NSView
                    // realisierte Interaktion (siehe
                    // PinboardImageInteractionView/PinboardTextInteractionView)
                    // – ein Klick DORT trifft zuerst diese Views und niemals
                    // diese Tap-Geste hier, ein Klick auf freie
                    // Hintergrundfläche dagegen schon.
                    .contentShape(Rectangle())
                    .onTapGesture {
                        endTextEditingIfNeeded()
                    }

                ForEach(board.images) { image in
                    PinboardImageView(
                        image: image,
                        imageURL: FileSystemService.shared.pinboardImageURL(
                            clientId: liveClient.id,
                            fileName: image.fileName
                        ),
                        scale: scale,
                        onMove: { newPosition in
                            projectManager.movePinboardImage(imageID: image.id, to: newPosition, in: currentClient)
                        },
                        onRotate: { delta in
                            projectManager.adjustPinboardImageRotation(imageID: image.id, delta: delta, in: currentClient)
                        },
                        onScaleChange: { factor in
                            projectManager.adjustPinboardImageScale(imageID: image.id, factor: factor, in: currentClient)
                        },
                        onBringToFront: {
                            projectManager.bringPinboardImageToFront(imageID: image.id, in: currentClient)
                        },
                        onDelete: {
                            projectManager.deletePinboardImage(imageID: image.id, from: currentClient)
                        }
                    )
                }

                // NEU: Texte werden bewusst NACH den Bildern gerendert (siehe
                // Kommentar zu `Pinboard.texts` in Pinboard.swift) – im ZStack
                // liegen sie dadurch immer sichtbar oben drauf.
                // Zonen werden NACH den Texten gerendert (gleiches Prinzip
                // wie `Pinboard.texts` nach `Pinboard.images` – siehe
                // dortiger Kommentar in Pinboard.swift), damit sie im
                // ZStack bei Überlappung "oben" liegen. Das bestimmt
                // zugleich die Treffer-Priorität beim Klick: die zuletzt
                // im Array stehende (= zuletzt erstellte) Zone gewinnt bei
                // Überlappung, siehe Feature-Plan Abschnitt 7
                // ("Überlappende Zonen").
                //
                // GEÄNDERT (Schritt 5): `pinboard.zones` statt der
                // temporären `debugTestZones` (Abschnitt 10, Schritt 2/3)
                // – echte, persistierte Zonen, angelegt über
                // `finishZoneCreation` unten.
                ForEach(board.zones) { zone in
                    PinboardZoneView(zone: zone) {
                        openPinboardZone(zone)
                    }
                }

                ForEach(board.texts) { text in
                    PinboardTextView(
                        text: text,
                        scale: scale,
                        isEditing: editingTextID == text.id,
                        onStartEdit: {
                            editingTextID = text.id
                        },
                        onCommitEdit: { newContent in
                            projectManager.updatePinboardTextContent(textID: text.id, newContent: newContent, in: currentClient)
                            editingTextID = nil
                        },
                        onMove: { newPosition in
                            projectManager.movePinboardText(textID: text.id, to: newPosition, in: currentClient)
                        },
                        onRotate: { delta in
                            projectManager.adjustPinboardTextRotation(textID: text.id, delta: delta, in: currentClient)
                        },
                        onFontSizeDelta: { delta in
                            projectManager.adjustPinboardTextFontSize(textID: text.id, delta: delta, in: currentClient)
                        },
                        onSetFont: { font in
                            projectManager.setPinboardTextFont(textID: text.id, font: font, in: currentClient)
                        },
                        onSetColor: { color in
                            projectManager.setPinboardTextColor(textID: text.id, color: color, in: currentClient)
                        },
                        onToggleShadow: {
                            projectManager.togglePinboardTextDropShadow(textID: text.id, in: currentClient)
                        },
                        onDelete: {
                            if editingTextID == text.id { editingTextID = nil }
                            projectManager.deletePinboardText(textID: text.id, from: currentClient)
                        }
                    )
                }

                // NEU (Zonen-Feature – Feature-Plan Abschnitt 5b/5e/10
                // Schritt 3+5): Overlay liegt bewusst GANZ OBEN im ZStack
                // (nach Bildern/Texten/Zonen). Innerhalb DESSELBEN ZStacks
                // (nicht als separater Layer außerhalb von
                // `.scaleEffect(scale)`), damit es exakt denselben
                // Canvas-Koordinatenraum und dieselbe Skalierung teilt wie
                // Bilder/Texte/Zonen – keine zweite, unabhängig zu
                // pflegende Umrechnung nötig.
                //
                // GEÄNDERT (Schritt 5): Der Erstellungsmodus
                // (`currentZoneCreationHintText != nil`, siehe oben) hat
                // Vorrang vor dem Übersichtsmodus (einmal "Z" gedrückt =
                // toggelt die Sichtbarkeit) – beide gleichzeitig anzuzeigen
                // ergäbe keinen Sinn (der
                // Erstellungsmodus zeigt ohnehin schon eine Verdunkelung +
                // Raster + Vorschau); in der Praxis dürfte dieser
                // Überschneidungsfall kaum vorkommen, das explizite
                // `else` macht das Verhalten aber eindeutig.
                if currentZoneCreationHintText != nil {
                    zoneCreationOverlay(scale: scale)
                } else if isZoneOverviewVisible {
                    zoneOverviewOverlay(scale: scale)
                }
            }
            .frame(width: Pinboard.canvasSize.width, height: Pinboard.canvasSize.height)
            .scaleEffect(scale)
            // Zentriert die skalierte Leinwand innerhalb der tatsächlich
            // verfügbaren Fläche (siehe canvasPoint(fromViewPoint:) unten,
            // das genau diese Zentrierung beim Umrechnen von Drop-Positionen
            // wieder herausrechnet).
            .frame(width: proxy.size.width, height: proxy.size.height)
            // NEU (Bugfix, siehe Kommentar an `lastHoverPoint` oben):
            // Mitschreiben der aktuellen Mausposition in genau demselben
            // View-lokalen Koordinatenraum wie `location` bei
            // `.dropDestination` unten – dieselbe Umrechnung
            // (`canvasPoint(fromViewPoint:)`) wird gleich für "Text
            // einfügen" wiederverwendet.
            .onContinuousHover { phase in
                if case .active(let location) = phase {
                    pointerState.location = location
                }
            }
            // GEÄNDERT (Zonen-Feature, Feature-Plan Abschnitt 5 + 10
            // Schritt 4+5): Ersetzt das bisherige SwiftUI-
            // `.dropDestination(for: URL.self)` durch die neue, native
            // AppKit-`NSViewRepresentable` `PinboardDropInteractionRepresentable.swift`
            // – siehe dortiger ausführlicher Kommentar zur Begründung
            // (SwiftUIs `isTargeted`-Closure liefert nur `Bool`, für das
            // Zonen-Overlay wird aber schon WÄHREND des Drags der
            // tatsächliche Inhalt gebraucht). Deckt Bilder (1:1-Ersatz des
            // bisherigen Verhaltens, inklusive `isTargetedForDrop`-
            // Highlighting und `handleDroppedItems`-Koordinatenumrechnung/
            // Kaskadierung) UND (seit Schritt 5) Web-Links/Projekt-
            // Referenzen ab.
            .pinboardDropInteraction(
                isTargetedForDrop: $isTargetedForDrop,
                onDroppedImageURLs: { urls, location in
                    handleDroppedItems(urls, at: location, scale: scale, viewportSize: proxy.size)
                },
                onZoneCreationHintChanged: { hintText in
                    pendingZoneCreationHintText = hintText
                },
                onBeginZoneCreation: { link, hintText in
                    zoneCreationState = ZoneCreationState(link: link, hintText: hintText)
                    pendingZoneCreationHintText = nil
                    zoneDraft.rect = nil
                }
            )
            // NEU (Schritt 5): Die "zweite Hälfte" des Erstellungsflusses
            // – solange `zoneCreationState != nil`, definiert der Nutzer
            // das Rechteck der neuen Zone über eine ganz normale, separate
            // Maus-Geste (drücken/ziehen/loslassen), siehe
            // `PinboardZoneCreationInteractionView.swift`. Außerhalb des
            // Erstellungsmodus ist dieser Modifier ein reines No-Op
            // (`isActive: false` -> `self` unverändert, siehe dortiger
            // `@ViewBuilder`).
            //
            // BUGFIX ("Rechteck ziehen tut nichts, Overlay bleibt bis
            // Escape hängen"): Die eigentliche Ursache lag NICHT in der
            // Reihenfolge zu `pinboardDropInteraction` oben (beide
            // `.background`-NSViews hätten so oder so hinter dem
            // gesamten SwiftUI-Canvas-Inhalt gelegen), sondern darin, dass
            // `pinboardZoneCreationInteraction` seine Interaktions-NSView
            // ursprünglich per `.background(...)` einhängte. `.background`
            // liegt HINTER dem kompletten SwiftUI-Inhalt DIESES ZStacks –
            // insbesondere hinter `backgroundView`, das per
            // `.contentShape(Rectangle()).onTapGesture { ... }` die
            // gesamte Canvas-Fläche als eigenes SwiftUI-Klickziel
            // beansprucht. SwiftUIs Hit-Testing bevorzugt dabei
            // grundsätzlich den eigenen View-Baum vor einer per
            // `.background` angehängten AppKit-NSView, wodurch der
            // `mouseDown` nie bei `PinboardZoneCreationInteractionNSView`
            // ankam (siehe ausführlicher Kommentar in
            // `PinboardZoneCreationInteractionRepresentable.swift`, wo der
            // Fix – `.overlay(...)` statt `.background(...)` – tatsächlich
            // sitzt). Die Reihenfolge relativ zu `pinboardDropInteraction`
            // hier ist seitdem irrelevant (ein `.overlay` liegt unabhängig
            // von der Aufrufreihenfolge immer VOR allen `.background`s
            // desselben Views).
            .pinboardZoneCreationInteraction(
                isActive: zoneCreationState != nil,
                canvasPointConverter: { viewPoint in
                    canvasPoint(fromViewPoint: viewPoint, scale: scale, viewportSize: proxy.size)
                },
                onRectChanged: { rect in
                    zoneDraft.rect = rect
                },
                onRectCommitted: { rect in
                    finishZoneCreation(with: rect)
                }
            )
            // GEÄNDERT (Bugfix "kein Rechtsklick-Kontextmenü mehr auf dem
            // Hintergrund"): natives `.contextMenu(...)` statt der eigenen,
            // per `.background(...)` eingehängten NSView – siehe
            // ausführlicher Kommentar an `lastHoverPoint` oben, warum die
            // eigene NSView zusammen mit `.dropDestination(...)` nicht mehr
            // zuverlässig funktionierte.
            .contextMenu {
                Button("Hintergrund ändern...") {
                    changeBackground()
                }
                if board.backgroundFileName != nil {
                    Button("Hintergrund zurücksetzen") {
                        projectManager.resetPinboardBackground(for: currentClient)
                    }
                    Button("Als Standardhintergrund für alle Kunden festlegen") {
                        projectManager.setPinboardBackgroundAsDefault(for: currentClient)
                    }
                }
                Divider()
                Button("Text einfügen") {
                    let insertPosition = canvasPoint(fromViewPoint: pointerState.location, scale: scale, viewportSize: proxy.size)
                    if let newText = projectManager.addPinboardText(at: insertPosition, to: currentClient) {
                        editingTextID = newText.id
                    }
                }
            }
            .overlay(
                Rectangle()
                    .stroke(isTargetedForDrop ? Color.accentColor : Color.clear, lineWidth: 3)
                    // NEU (Bugfix, gleicher Anlass wie oben): rein
                    // dekorativer Rahmen für das Drop-Highlighting – soll
                    // niemals selbst Ziel von Klicks/Rechtsklicks sein.
                    // Ohne dieses Flag würde diese oberste Ebene der
                    // gesamten Leinwand grundsätzlich als Trefferfläche
                    // zählen (SwiftUI hittest bezieht sich auf den
                    // Layout-Rahmen, nicht nur auf die tatsächlich
                    // gezeichnete Linie), unabhängig davon, ob gerade ein
                    // Rand sichtbar ist oder nicht.
                    .allowsHitTesting(false)
            )
            // Die Hintergrund-Task hängt am DAUERHAFTEN ZStack, nicht am
            // Platzhalter-Zweig: Sonst könnte ein bereits geladenes Bild
            // (oder ein gecachter Fallback) den Ladezweig dauerhaft
            // verhindern, und eine Ersetzung unter gleichem Dateinamen
            // bliebe unsichtbar.
            .task(id: backgroundLoadID) {
                await loadBackgroundIfNeeded()
            }
        }
    }

    var body: some View {
        pinboardCanvas
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // GEÄNDERT (Bugfix "Signalton" + "Kontextmenü spinnt rum" + Wunsch
        // "einmal Z = toggeln statt halten"): War vorher ein Monitor für
        // `[.keyDown, .keyUp]`, der `isZKeyHeld` an den reinen
        // Tastendruckzustand koppelte UND das Event immer per `return
        // event` unangetastet weiterreichte (siehe Kommentar an
        // `isZoneOverviewVisible` oben für die ausführliche Herleitung
        // der beiden dadurch verursachten Bugs).
        //
        // Jetzt: Nur noch `[.keyDown]`. Genau EIN tatsächlicher Tastendruck
        // (kein Key-Repeat, siehe `event.isARepeat` unten) togglet
        // `isZoneOverviewVisible`. WICHTIG (Nutzerhinweis: "viele
        // Suchfunktionen im Rest vom Programm, die Tastatureingaben
        // abfragen"): Ein lokaler Monitor wie dieser feuert für JEDES
        // "Z" im gesamten Fenster, UNABHÄNGIG davon, ob z.B. gerade ein
        // Such-/Textfeld irgendwo im selben Fenster fokussiert ist. Bevor
        // überhaupt reagiert wird, deshalb zuerst prüfen, ob der aktuelle
        // First Responder ein Text-Eingabefeld ist (`NSText`, die
        // gemeinsame Basis von `NSTextView`/dem Field-Editor jedes
        // `NSTextField`/`NSSearchField`) – falls ja, Event unangetastet
        // durchreichen (`return event`), damit ein dort getipptes "z"
        // ganz normal als Buchstabe ankommt, statt die Pinnwand-Übersicht
        // umzuschalten. Zusätzlich nur ohne gehaltene
        // Befehlstasten (⌘/⌥/⌃) reagieren, damit z.B. ein potenzielles
        // künftiges "⌘Z" (Rückgängig) nicht versehentlich mit-abgefangen
        // wird.
        //
        // `return nil` NUR in dem Fall, dass tatsächlich getoggelt wurde
        // (bzw. ein Key-Repeat bewusst ignoriert wird) – das konsumiert
        // das Event und behebt damit den Signalton (vorher lief das
        // ungenutzte "Z" ins Leere und macOS quittierte das mit dem
        // bekannten "Funk"-Systemton). Da nicht mehr auf `keyUp` reagiert
        // wird und die Übersicht nach dem Umschalten nicht mehr an ein
        // GEHALTENES "Z" gebunden ist, kann der Nutzer die Taste sofort
        // loslassen und in Ruhe (ohne weitere, durch Key-Repeat erzeugte
        // "Z"-Events) auf einer Zone rechtsklicken – das behebt strukturell
        // auch das "Kontextmenü 'Zone löschen' spinnt rum"-Problem (kam
        // von genau solchen, während geöffnetem `NSMenu` weiterhin
        // eintreffenden Key-Repeat-Events, die `NSMenu`s eigene
        // Typeahead-Sprungnavigation zu "Zone löschen" ausgelöst haben).
        .onAppear {
            // BUGFIX (Leck): Nur anlegen, wenn nicht schon vorhanden –
            // exakt dasselbe Muster wie in `ProjectDetailView`
            // (`guard assetSearchKeyMonitor == nil`). Ein zweites
            // `onAppear` ohne zwischenzeitliches `onDisappear` (z. B. bei
            // Wiederverwendung derselben View-Instanz) würde den ersten
            // Monitor sonst kommentarlos überschreiben: Er ließe sich nie
            // mehr entfernen, bliebe für die gesamte App-Laufzeit im
            // Fenster registriert und konsumierte weiterhin jedes "z".
            guard zKeyMonitor == nil else { return }
            zKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
                guard event.charactersIgnoringModifiers?.lowercased() == "z",
                      event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else {
                    return event
                }
                // Text-Eingabefeld (z.B. eine der Such-Funktionen anderswo
                // im Fenster) hat gerade den Fokus -> "z" soll dort ganz
                // normal als Buchstabe ankommen, nicht die Übersicht
                // toggeln.
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSText {
                    return event
                }
                // Key-Repeat (Taste wird gehalten) soll NICHT bei jedem
                // wiederholten Event erneut toggeln – trotzdem konsumieren
                // (`nil`), sonst käme für die Wiederholungs-Events erneut
                // der Signalton zustande.
                guard !event.isARepeat else { return nil }
                isZoneOverviewVisible.toggle()
                return nil
            }
            // NEU (Schritt 5): Escape bricht einen laufenden Zonen-
            // Erstellungsmodus ab (Nutzerfluss A, Feature-Plan Abschnitt 1,
            // Schritt 5), ohne etwas zu speichern. `return nil` (statt
            // `event`) verschluckt das Escape-Event dabei bewusst, sobald
            // es tatsächlich zum Abbrechen geführt hat – sonst würde
            // Escape zusätzlich noch systemweit als "Abbrechen" o.ä.
            // weitergereicht, z.B. ein versehentliches Verlassen des
            // Vollbildmodus auslösen.
            guard escapeKeyMonitor == nil else { return }
            escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
                guard event.keyCode == 53, zoneCreationState != nil else { return event }
                cancelZoneCreation()
                return nil
            }
        }
        .onDisappear {
            if let zKeyMonitor {
                NSEvent.removeMonitor(zKeyMonitor)
            }
            zKeyMonitor = nil
            // Sicherheitsnetz: falls die View verschwindet, während die
            // Übersicht gerade eingeblendet ist (z.B. Kundenwechsel mitten
            // in der Anzeige), soll das Overlay nicht "hängen" bleiben,
            // sollte dieselbe View-Instanz doch wiederverwendet werden.
            isZoneOverviewVisible = false
            if let escapeKeyMonitor {
                NSEvent.removeMonitor(escapeKeyMonitor)
            }
            escapeKeyMonitor = nil
            // Gleiches Sicherheitsnetz wie oben bei `isZoneOverviewVisible`,
            // für den Fall, dass die View mitten im Erstellungsmodus
            // verschwindet.
            cancelZoneCreation()
        }
        .navigationTitle("\(currentClient.name) – Pinnwand")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: { openImagePicker() }) {
                    Label("Bild hinzufügen", systemImage: "plus")
                }
                .help("Bilder zur Pinnwand hinzufügen")
            }
        }
    }
    
    // NEU (Wunsch: Hintergrund-Klick beendet Text-Bearbeitung): Entzieht dem
    // Fenster den First Responder, FALLS gerade ein Text bearbeitet wird.
    // Bewusst NICHT direkt `editingTextID = nil` setzen – das würde das
    // `TextField` zwar sofort verschwinden lassen, aber OHNE den
    // Entwurfsinhalt (`PinboardTextView.draftContent`) noch zu committen
    // (der liegt lokal in der jeweiligen `PinboardTextView`, ist von hier
    // aus also gar nicht erreichbar). `makeFirstResponder(nil)` lässt
    // stattdessen das `TextField` selbst den Fokus verlieren – exakt
    // derselbe Weg wie ein normaler Fokuswechsel (siehe `PinboardTextView`,
    // `.onChange(of: isFocused)`), wodurch der bereits vorhandene
    // Commit-Mechanismus (`commitIfNeeded()` -> `onCommitEdit`) ganz normal
    // greift und `editingTextID` danach wie gewohnt zurückgesetzt wird.
    private func endTextEditingIfNeeded() {
        guard editingTextID != nil else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    // MARK: - Zonen (Klick-Ziel öffnen)

    /// NEU (Zonen-Feature): Löst `zone.link` beim Klick auf, siehe
    /// Feature-Plan Abschnitt 5d ("onOpen").
    private func openPinboardZone(_ zone: PinboardZone) {
        switch zone.link {
        case .url(let url):
            // ⚠️ GEÄNDERT (2026-10-02): asynchron (siehe `ExternalOpener`).
            ExternalOpener.open(url)
        case .project(let projectId):
            // GEÄNDERT (Schritt 6/8): Navigation über den von `ContentView`
            // durchgereichten Callback. Live-Check GEGEN `currentClient`
            // (nicht die ggf. veraltete `client`-Kopie, siehe Kommentar an
            // `currentClient` oben) – existiert das Projekt nicht mehr
            // (gelöscht?), bewusst No-Op statt eines Crashes/falschen
            // Sprungs (Feature-Plan Abschnitt 7, "Projekt-Link zeigt auf
            // gelöschtes Projekt"). Die Zone selbst bleibt dabei
            // unangetastet – ein späteres Wiederherstellen/erneutes
            // Anlegen des Projekts unter derselben ID würde den Link
            // automatisch wieder funktionsfähig machen.
            guard currentClient.projects.contains(where: { $0.id == projectId }) else { return }
            onNavigateToProject(projectId)
        }
    }

    // MARK: - Zonen (Erstellungsmodus, Schritt 5)

    /// NEU: Rendert Verdunkelung + Raster + Hinweistext/Live-Vorschau
    /// während des Erstellungsmodus (siehe `zoneCreationState`/
    /// `pendingZoneCreationHintText` oben). Gleiches `scale`-Prinzip wie
    /// `zoneOverviewOverlay` unten.
    private func zoneCreationOverlay(scale: CGFloat) -> some View {
        ZoneCreationPreview(
            draft: zoneDraft,
            hintText: currentZoneCreationHintText ?? "",
            scale: scale
        )
    }

    /// NEU: Wird aufgerufen, sobald der Nutzer das Rechteck der neuen Zone
    /// fertig gezogen hat (`PinboardZoneCreationInteractionView.
    /// onRectCommitted`). `rect` liegt bereits normalisiert im Canvas-
    /// Koordinatenraum vor (siehe dortige `rect(from:to:)`-Hilfsfunktion),
    /// `projectManager.addPinboardZone` normalisiert zur Sicherheit aber
    /// ohnehin noch einmal (siehe dortiger Kommentar).
    private func finishZoneCreation(with rect: CGRect) {
        guard let state = zoneCreationState else { return }
        projectManager.addPinboardZone(rect: rect, link: state.link, to: currentClient)
        zoneCreationState = nil
        zoneDraft.rect = nil
    }

    /// NEU: Bricht einen laufenden Erstellungsmodus ab (Escape-Taste oder
    /// View verschwindet mittendrin, siehe `.onAppear`/`.onDisappear`
    /// oben), OHNE etwas zu speichern.
    private func cancelZoneCreation() {
        zoneCreationState = nil
        zoneDraft.rect = nil
    }

    // MARK: - Zonen (Übersichtsmodus, einmal Taste "Z" gedrückt = Toggle)

    /// NEU (Zonen-Feature, Feature-Plan Abschnitt 5e/10 Schritt 3):
    /// Verdunkelung + Raster + alle bestehenden Zonen mit vollem Rand,
    /// Resize-Handles und Hover-Label. Siehe `PinboardZoneOverlayView.swift`.
    ///
    /// `scale` wird als Parameter durchgereicht (statt hier erneut
    /// berechnet) – es ist derselbe Skalierungsfaktor, den `body` bereits
    /// aus `GeometryReader`/`Pinboard.canvasSize` ermittelt und an
    /// `PinboardImageView`/`PinboardTextView` weitergibt (siehe
    /// Einbindungsstelle in `body`), NICHT `1`: Die AppKit-Interaktions-
    /// View in `PinboardZoneInteractionView` rechnet rohe Fenster-Pixel-
    /// Deltas per `/ scale` zurück in den unskalierten Canvas-
    /// Koordinatenraum um, exakt wie bei Bildern/Texten.
    private func zoneOverviewOverlay(scale: CGFloat) -> some View {
        PinboardZoneOverlayView(
            mode: .overview,
            // GEÄNDERT (Schritt 5): `pinboard.zones` statt der temporären
            // `debugTestZones` (Abschnitt 10, Schritt 2/3).
            allZones: pinboard.zones,
            resolveProjectName: { projectId in
                // NEU: Live aus `currentClient.projects` nachschlagen –
                // NICHT gecacht (siehe Feature-Plan Abschnitt 7,
                // "Projekt-Link zeigt auf gelöschtes Projekt", sowie
                // `PinboardZoneLink`-Kommentar in Pinboard.swift, warum
                // `clientId` bewusst nicht mitgespeichert wird: das Projekt
                // muss unter genau DIESEM Kunden gesucht werden).
                currentClient.projects.first(where: { $0.id == projectId })?.name
            },
            scale: scale,
            // GEÄNDERT (Schritt 5): Direkte, persistierende Aufrufe an
            // `ProjectManager` statt der bisherigen lokalen
            // `debugTestZones`-Mutation – `clients`s `didSet` (siehe
            // `ProjectManager`) löst dabei automatisch den debounced Save
            // aus, hier ist nichts zusätzlich nötig.
            onZoneMoved: { zoneID, newOrigin in
                projectManager.movePinboardZone(zoneID: zoneID, to: newOrigin, in: currentClient)
            },
            onZoneResized: { zoneID, newRect in
                projectManager.resizePinboardZone(zoneID: zoneID, to: newRect, in: currentClient)
            },
            onZoneDeleted: { zoneID in
                projectManager.deletePinboardZone(zoneID: zoneID, from: currentClient)
            }
        )
    }

    // MARK: - Hintergrund

    /// Alle Dateien, die als Hintergrund in Frage kommen – in derselben
    /// Reihenfolge wie zuvor: kundeneigener Hintergrund, sonst der
    /// app-weite Standard. Die Auswahl hängt am VORHANDENSEIN des
    /// Dateinamens (nicht am Ladeerfolg), damit während des asynchronen
    /// Ladens kein falscher Hintergrund aufblitzt; schlägt die erste Datei
    /// wirklich fehl, wird die nächste probiert.
    private var backgroundCandidates: [URL] {
        var urls: [URL] = []
        if let fileName = pinboard.backgroundFileName {
            urls.append(FileSystemService.shared.pinboardImageURL(
                clientId: currentClient.id, fileName: fileName))
        }
        if let defaultFileName = projectManager.defaultPinboardBackgroundFileName {
            urls.append(FileSystemService.shared.defaultPinboardBackgroundURL(fileName: defaultFileName))
        }
        return urls
    }

    /// Das aktuell gültige Hintergrundbild.
    ///
    /// Die Kandidaten haben eine feste Priorität (eigener Hintergrund vor
    /// app-weitem Standard). Ein bloß vorhandener FALLBACK darf das Laden
    /// eines vorrangigen Bildes nicht verhindern – deshalb wird nur der
    /// erste Kandidat akzeptiert, der entweder geladen oder bereits als
    /// nicht ladbar bekannt ist.
    private var activeBackgroundImage: NSImage? {
        PinboardBackgroundResolver.image(
            candidates: backgroundCandidates,
            loaded: loadedBackground.map {
                PinboardBackgroundResolver.LoadedBackground(
                    url: $0.url, invalidations: $0.invalidations, image: $0.image)
            },
            invalidations: backgroundInvalidations,
            cached: { PinboardImageCache.shared.cachedImage(at: $0) },
            isKnownFailure: { PinboardImageCache.shared.isKnownFailure(at: $0) }
        )
    }

    /// Lädt den Hintergrund in Prioritätsreihenfolge. Wird von einer Task
    /// am DAUERHAFTEN Leinwand-Host aufgerufen (nicht mehr nur im
    /// Platzhalter-Zweig) – sonst könnte ein einmal geladenes Bild die
    /// Task dauerhaft verhindern und eine Ersetzung unter gleichem Namen
    /// bliebe unsichtbar.
    private func loadBackgroundIfNeeded() async {
        let invalidations = backgroundInvalidations
        let candidates = backgroundCandidates
        for url in candidates {
            guard !Task.isCancelled else { return }
            var image = PinboardImageCache.shared.cachedImage(at: url)
            if image == nil {
                image = await PinboardImageCache.shared.loadImage(at: url)
            }
            guard let image else { continue }
            guard !Task.isCancelled else { return }
            // Während des Ladens kann sich die Auswahl/Datei geändert haben.
            guard backgroundInvalidations == invalidations,
                  backgroundCandidates.contains(url) else { return }
            loadedBackground = LoadedBackgroundImage(
                url: url, invalidations: invalidations, image: image)
            return
        }
    }

    /// Identität des Hintergrund-Ladeversuchs: Dateikandidaten plus
    /// Invalidierungszähler (siehe `PinboardImageCache.invalidate`).
    private var backgroundLoadID: BackgroundLoadID {
        BackgroundLoadID(candidates: backgroundCandidates,
                         invalidations: backgroundInvalidations)
    }

    private struct BackgroundLoadID: Equatable {
        let candidates: [URL]
        let invalidations: Int
    }

    @ViewBuilder
    private var backgroundView: some View {
        if let nsImage = activeBackgroundImage {
            Image(nsImage: nsImage)
                .smoothlyScaled()
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: Pinboard.canvasSize.width, height: Pinboard.canvasSize.height)
                .clipped()
        } else {
            defaultBackgroundTexture
        }
    }
    
    // All boards share the same reference canvas. Submit the dot pattern as
    // one drawing operation when a board opens or its background is loading.
    private static let corkDots = Path { path in
        for x in stride(from: CGFloat.zero, to: Pinboard.canvasSize.width, by: 22) {
            for y in stride(from: CGFloat.zero, to: Pinboard.canvasSize.height, by: 22) {
                path.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
    }

    /// NEU: Eingebaute Standard-Textur, rein programmatisch mit `Canvas`
    /// gezeichnet (kein Asset-Katalog-Bild nötig) – ein dezentes,
    /// kork-artiges Punktmuster über einem warmen Farbverlauf.
    private var defaultBackgroundTexture: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.76, green: 0.63, blue: 0.46),
                    Color(red: 0.63, green: 0.50, blue: 0.35)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Canvas { context, _ in
                context.fill(Self.corkDots, with: .color(.black.opacity(0.08)))
            }
        }
        .frame(width: Pinboard.canvasSize.width, height: Pinboard.canvasSize.height)
    }
    
    // MARK: - Bilder hinzufügen (Dateidialog & Drag & Drop)
    
    private func openImagePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = "Wähle Bilder für die Pinnwand aus"
        
        if panel.runModal() == .OK {
            for url in panel.urls {
                projectManager.addPinboardImage(sourceURL: url, to: currentClient, at: nil)
            }
        }
    }
    
    private func changeBackground() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = "Wähle ein Hintergrundbild für die Pinnwand"
        
        if panel.runModal() == .OK, let url = panel.url {
            projectManager.setPinboardBackground(sourceURL: url, for: currentClient)
        }
    }
    
    /// Verarbeitet per Finder-Drag&Drop auf die Leinwand fallengelassene
    /// URLs. Nicht-Bild-Dateien und Web-Links werden ignoriert – die
    /// Pinnwand ist bewusst nur für Bilder da, anders als die allgemeine
    /// Asset-Liste in ProjectDetailView.
    private func handleDroppedItems(_ urls: [URL], at location: CGPoint, scale: CGFloat, viewportSize: CGSize) {
        let canvasOrigin = canvasPoint(fromViewPoint: location, scale: scale, viewportSize: viewportSize)
        
        var offset = 0
        for url in urls where url.isFileURL && isImageFile(url) {
            // Bei mehreren gleichzeitig gedroppten Bildern werden die
            // weiteren leicht kaskadiert versetzt platziert, damit sie
            // nicht exakt übereinanderliegen.
            let cascade = CGFloat(offset) * 28
            let position = CGPoint(x: canvasOrigin.x + cascade, y: canvasOrigin.y + cascade)
            projectManager.addPinboardImage(sourceURL: url, to: currentClient, at: position)
            offset += 1
        }
    }
    
    private func isImageFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
    
    /// Rechnet einen Punkt aus dem sichtbaren Fenster (z.B. die Drop-
    /// Position von `.dropDestination`) in den festen Pinnwand-
    /// Koordinatenraum (`Pinboard.canvasSize`) um – muss dabei sowohl den
    /// Skalierungsfaktor als auch die durch `.scaleEffect`s Standard-
    /// Zentrierung entstehenden Rand ("Letterboxing") herausrechnen, sonst
    /// würden gedroppte Bilder an der falschen Stelle landen, sobald das
    /// Fenster ein anderes Seitenverhältnis als die Leinwand hat.
    private func canvasPoint(fromViewPoint point: CGPoint, scale: CGFloat, viewportSize: CGSize) -> CGPoint {
        let scaledWidth = Pinboard.canvasSize.width * scale
        let scaledHeight = Pinboard.canvasSize.height * scale
        let marginX = (viewportSize.width - scaledWidth) / 2
        let marginY = (viewportSize.height - scaledHeight) / 2
        return CGPoint(x: (point.x - marginX) / scale, y: (point.y - marginY) / scale)
    }
}

// MARK: - Einzelnes Pinnwand-Bild

/// NEU: Ein einzelnes, frei verschiebbares Bild auf der Pinnwand. Analog zu
/// `AssetItemView` in `ProjectDetailView.swift` als eigene Subview
/// ausgelagert, damit der Drag-Zustand (`dragTranslation`) sauber lokal pro
/// Bild bleibt, statt ihn zentral in `ClientPinboardView` für alle Bilder
/// gemeinsam verwalten zu müssen.
private struct PinboardImageView: View {
    let image: PinboardImage
    let imageURL: URL
    // Aktueller Skalierungsfaktor der Leinwand (siehe
    // ClientPinboardView.body) – wird gebraucht, um die in Bildschirm-
    // punkten gemeldete Drag-Bewegung zurück in den unskalierten
    // Pinnwand-Koordinatenraum umzurechnen.
    let scale: CGFloat
    let onMove: (CGPoint) -> Void
    let onRotate: (Double) -> Void
    let onScaleChange: (Double) -> Void
    let onBringToFront: () -> Void
    let onDelete: () -> Void
    
    @State private var dragTranslation: CGSize = .zero
    /// GEÄNDERT (Performance): Das dekodierte Bild wird NUR aus dem
    /// Speicher gelesen; fehlt es, lädt `.task` es gezielt nach. Vorher
    /// konnte `PinboardImageCache.image(at:)` mitten im Body synchron
    /// dekodieren (Cache-Verdrängung, neue Datei, ungültige Datei).
    @State private var loadedImage: NSImage? = nil
    // NEU (Bugfix "Ruckeln beim Loslassen"): Ob GERADE eine Verschiebe-
    // Geste aktiv ist. Die Positions-Animation weiter unten
    // (`.animation(...)`, letzte Zeile) wird NUR angewendet, solange
    // `isDragging == true` – beim Commit in `onMoveEnded` wird sie im
    // GLEICHEN Schritt wie das Modell-Update wieder auf `false` gesetzt.
    // Grund: Ein bloßes `withTransaction(Transaction(animation: nil))` um
    // den Commit herum reichte nicht zuverlässig aus, wenn zu diesem
    // Zeitpunkt noch eine vorherige Ease-Out-Animation (ausgelöst vom
    // letzten `mouseDragged`-Event kurz vor dem Loslassen) mitten im Flug
    // war – diese lief dann einfach zu ihrem (u.U. leicht veralteten) Ziel
    // weiter, sichtbar als kurzes Nachruckeln in Zugrichtung. Mit
    // `isDragging == false` greift die `.animation(...)`-Zeile beim
    // Commit gar nicht erst – der Sprung auf die finale Position passiert
    // dadurch garantiert unanimiert (sofort), unabhängig davon, ob gerade
    // noch etwas "im Flug" war.
    @State private var isDragging = false

    // NEU (Bugfix "Bild wird kurz vorm Maximum plötzlich sichtbar
    // kleiner und bleibt hängen"): Debug-Logging (siehe Chat-Verlauf)
    // zeigte, dass der GESPEICHERTE `image.effectiveScale`-Wert beim
    // Auftreten dieses Bugs durchgehend korrekt und monoton weiter
    // wächst – der Bug ist also rein visuell, kein Modell-/Event-Problem.
    // Ursache: `.drawingGroup()` (siehe unten) rastert Bild + Padding +
    // Schatten GEMEINSAM in eine einzelne Bitmap/Layer. Padding und vor
    // allem der Schatten-RADIUS skalierten bisher UNGEDECKELT linear mit
    // `image.effectiveScale` (bis 30x, siehe
    // ProjectManager.adjustPinboardImageScale) – bei z.B. Scale ≈ 28
    // ergibt das zusammen mit dem Blur-Bereich, den ein Schatten-Radius
    // zusätzlich beansprucht, eine geschätzte Rasterisierungsbreite von
    // >19.000 physischen Pixeln (Retina) für eine EINZELNE Layer. Das
    // überschreitet das maximale Textur-Limit vieler GPUs (üblich
    // 16384px) – Core Animation skaliert die fertige Bitmap in diesem
    // Fall intern automatisch (und ohne Fehlermeldung) herunter, damit
    // sie ins Limit passt. Sichtbar wird dadurch GENAU das gemeldete
    // Verhalten: weiteres Scrollen lässt den Wert zwar weiter wachsen,
    // die Darstellung "springt" beim Überschreiten der Grenze aber
    // plötzlich kleiner und bleibt dort optisch hängen, obwohl der Wert
    // selbst korrekt weiterwächst.
    //
    // Fix: Padding und Schatten-Radius verwenden ab jetzt NICHT mehr
    // direkt `image.effectiveScale`, sondern diesen separat gedeckelten
    // `decorativeScale` – die eigentliche BILDGRÖSSE (`.frame(...)`
    // unten) bleibt davon unberührt und kann weiterhin ungedeckelt bis
    // 30x wachsen. Ein Schatten, der bei 30x Vergrößerung ohnehin nur
    // noch als riesiger, größtenteils unsichtbarer Weichzeichner-Fleck
    // weit außerhalb der sichtbaren Bildkante erscheinen würde, muss
    // nicht linear mitwachsen, um weiterhin plausibel auszusehen.
    private var decorativeScale: Double {
        min(image.effectiveScale, 6)
    }
    
    var body: some View {
        Group {
            // GEÄNDERT (Performance-Bugfix): Vorher stand hier
            // `NSImage(contentsOfFile: imageURL.path)` direkt in `body`.
            // Da `dragTranslation` (siehe unten) bei JEDEM Mausbewegungs-
            // Event während einer laufenden Verschiebe-Geste geändert wird
            // (siehe PinboardImageInteractionNSView.mouseDragged), wertete
            // das `body` entsprechend oft neu aus – und hat damit die
            // Bilddatei bei JEDER einzelnen Mausbewegung erneut synchron
            // von der Platte gelesen und dekodiert. Bei normal großen
            // Fotos war das der Hauptgrund für das spürbare Ruckeln
            // (~8fps) beim Verschieben. `PinboardImageCache` lädt die
            // Datei jetzt nur noch einmal und liefert bei allen weiteren
            // Aufrufen einen simplen Dictionary-Lookup zurück.
            //
            // GEÄNDERT (Bugfix Skalierung): Die Basisgröße wird jetzt
            // direkt mit `image.effectiveScale` multipliziert, STATT sie
            // per `.scaleEffect(...)` weiter unten nur optisch
            // aufzublasen. Grund: `.scaleEffect()` ändert NICHT die
            // tatsächliche Layout-Größe der View – nur wie sie gezeichnet
            // wird. Die klickbare Fläche von `.pinboardImageInteraction`
            // (siehe unten) richtet sich aber nach genau dieser
            // Layout-Größe. Bei starker Skalierung (bis 30x, siehe
            // ProjectManager.adjustPinboardImageScale) blieb die
            // Klickfläche bei der UNSKALIERTEN, winzigen Größe stehen,
            // während das Bild optisch riesig wurde – man klickte also
            // fast immer daneben, das Bild ließ sich nicht mehr bewegen
            // oder skalieren. Mit echter Frame-Skalierung wachsen Bild
            // UND Klickfläche zusammen.
            if let nsImage = loadedImage ?? PinboardImageCache.shared.cachedImage(at: imageURL) {
                Image(nsImage: nsImage)
                    .smoothlyScaled()
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 220 * image.effectiveScale, maxHeight: 220 * image.effectiveScale)
            } else {
                // Datei nicht (mehr) auffindbar (z.B. manuell in
                // Application Support gelöscht) – Platzhalter statt
                // stillschweigend leerer Fläche. Der Platzhalter lädt das
                // Bild gezielt nach, statt im Body zu dekodieren.
                RoundedRectangle(cornerRadius: 4 * decorativeScale)
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 160 * image.effectiveScale, height: 160 * image.effectiveScale)
                    .overlay(
                        Image(systemName: "photo")
                            .font(.system(size: 24 * decorativeScale))
                            .foregroundStyle(.secondary)
                    )
                    .task(id: imageURL) {
                        guard loadedImage == nil else { return }
                        guard let image = await PinboardImageCache.shared.loadImage(at: imageURL) else { return }
                        guard !Task.isCancelled else { return }
                        loadedImage = image
                    }
            }
        }
        // GEÄNDERT: Padding und Schatten skalieren jetzt bewusst mit, damit
        // sie bei großen Bildern optisch weiterhin dasselbe Verhältnis wie
        // vorher (als noch `.scaleEffect()` die ganze Ansicht inkl.
        // Padding/Schatten mit aufgebläht hat) zum Bild haben.
        //
        // GEÄNDERT (Bugfix, siehe `decorativeScale`-Kommentar oben):
        // Verwendet jetzt `decorativeScale` statt `image.effectiveScale`,
        // damit Padding/Schatten NICHT mehr unbegrenzt mitwachsen und die
        // `.drawingGroup()`-Rasterisierung (siehe unten) bei sehr großen
        // Bildern nicht über das GPU-Textur-Limit hinausschießt.
        .padding(8 * decorativeScale)
        //.background(Color.white)
        .shadow(color: .black.opacity(0.3), radius: 20 * decorativeScale, x: 0, y: 19 * decorativeScale)
        // NEU (Performance): Rastert Bild+Schatten zu einer fertigen
        // Bitmap. Wichtig: Das passiert jetzt NACH der echten
        // Frame-Skalierung oben (nicht mehr vor einem nachträglichen
        // `.scaleEffect()`) – `.drawingGroup()` rastert also direkt in
        // der finalen, bereits korrekt großen Auflösung, statt eine
        // kleine Bitmap nachträglich optisch zu verzerren (das war die
        // Ursache der Verpixelung bei stark skalierten Bildern).
        .drawingGroup()
        // NEU: Rotation kommt weiterhin aus dem Modell
        // (`PinboardImage.effectiveRotationDegrees`, per Scrollrad
        // verstellbar – siehe PinboardImageInteractionView). Rotation
        // ändert (anders als die Skalierung oben) bewusst weiterhin nur
        // die optische Darstellung, nicht die Layout-Größe – das
        // begrenzende Rechteck der Klickfläche bleibt dadurch nur
        // geringfügig kleiner als die sichtbare gedrehte Fläche (die
        // Ecken ragen etwas heraus), was in der Praxis nicht spürbar
        // stört, anders als der 30-fache Größenunterschied bei der
        // Skalierung oben.
        .rotationEffect(.degrees(image.effectiveRotationDegrees))
        // WICHTIG: `.pinboardImageInteraction(...)` MUSS vor `.position(...)`
        // stehen, nicht danach. `.position(x:y:)` hat einen SwiftUI-typischen
        // Nebeneffekt: Die View, auf die es angewendet wird, wächst danach auf
        // die komplette verfügbare Fläche des Elternelements (hier die ganze
        // 1800×1200-Leinwand) – der eigentliche Inhalt wird nur noch innerhalb
        // dieser riesigen Fläche an die richtige Stelle gerückt. Käme die
        // Interaktions-Overlay-NSView NACH `.position(...)`, würde sie genau
        // diese aufgeblähte Fläche erben und dadurch auf der GESAMTEN Leinwand
        // (statt nur über dem sichtbaren Bild) auf Mausrad/Klick reagieren.
        // Hier VOR `.position(...)` bekommt sie noch die tatsächliche,
        // begrenzte Bildgröße; `.position(...)` schiebt danach das fertige
        // Bild+Interaktion-Paket als Ganzes an die richtige Stelle.
        .pinboardImageInteraction(
            scale: scale,
            onMoveChanged: { translation in
                isDragging = true
                dragTranslation = translation
            },
            onMoveEnded: { translation in
                let finalPosition = CGPoint(
                    x: image.x + translation.width,
                    y: image.y + translation.height
                )
                // NEU (Bugfix "Ruckeln beim Loslassen"): `isDragging = false`
                // schaltet die Positions-Animation für DIESEN Commit-Schritt
                // komplett ab (siehe Kommentar an `isDragging` oben).
                // `movePinboardImage` aktualisiert `image.x`/`image.y` im
                // ProjectManager komplett synchron (kein Task, kein
                // Debounce für die In-Memory-Daten – nur das Schreiben auf
                // die Platte ist debounced), das Modell hinkt hier also
                // KEINEN Frame hinterher; `dragTranslation` kann deshalb
                // einfach direkt zurückgesetzt werden, ohne auf ein
                // nachziehendes Modell zu warten.
                //
                // `disablesAnimations = true` statt `animation: nil`: Ein
                // bloßes `Transaction(animation: nil)` bedeutet nur "für
                // diese Änderung keine NEUE Animation anstoßen" – es
                // erzwingt aber nicht zuverlässig den sofortigen Abbruch
                // einer bereits laufenden Ease-Out-Interpolation vom
                // letzten `mouseDragged`-Event kurz vor dem Loslassen
                // (sichtbar als kurzes Nachruckeln in Zugrichtung).
                // `disablesAnimations = true` unterdrückt Animationen für
                // diesen Commit robust und vollständig.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isDragging = false
                    dragTranslation = .zero
                    onMove(finalPosition)
                }
            },
            onRotate: onRotate,
            onScale: onScaleChange,
            onBringToFront: onBringToFront,
            onDelete: onDelete
        )
        .position(
            x: image.x + dragTranslation.width,
            y: image.y + dragTranslation.height
        )
        // NEU (auf Wunsch): Weiche, leicht verzögerte Bewegung/Skalierung
        // statt bisher abrupter, sofortiger Sprünge. `.animation(_:value:)`
        // wird bewusst HIER, NACH allen betroffenen Modifiern (Frame/
        // Padding/Schatten für die Größe, `.rotationEffect` für die
        // Drehung, `.position` für die Bewegung) angehängt – so animiert
        // SwiftUI die GESAMTE, bereits zusammengesetzte View inkl. der vor
        // `.position(...)` sitzenden Interaktions-Overlay-NSView
        // (`.pinboardImageInteraction`) mit, statt nur einen Teilbereich.
        // Die NSView bleibt dadurch während der Animation exakt
        // deckungsgleich mit dem sichtbaren Bild – Maus-/Scrollrad-Treffer
        // landen also weiterhin an der richtigen Stelle, auch mitten in
        // einer laufenden Animation.
        //
        // Bewusst DREI separate, unabhängig ausgelöste `.animation(_:value:)`-
        // Aufrufe statt eines einzelnen: Skalierung/Rotation/Position
        // ändern sich durch unterschiedliche Nutzer-Aktionen zu
        // unterschiedlichen Zeitpunkten (Scrollrad ohne/mit Shift bzw.
        // Ziehen) – jeder Aufruf löst nur dann eine neue Animation aus,
        // wenn sich GENAU sein eigener Wert ändert, statt bei JEDER
        // beliebigen Änderung (auch einer anderen Eigenschaft) neu zu
        // starten und dadurch z.B. eine laufende Skalierungs-Animation
        // durch eine unabhängige Positionsänderung zu unterbrechen.
        //
        // `.easeOut` statt `.spring(...)`: Ein Spring würde bei JEDEM
        // einzelnen Scrollrad-Tick (bzw. bei JEDEM `mouseDragged`-Event
        // während des Ziehens) erneut angestoßen – bei so einer hohen
        // Auslösefrequenz kann sich das leicht zu einem sichtbaren
        // Überschwingen aufschaukeln (siehe die Diagnose weiter oben im
        // Chat-Verlauf zum "wächst-dann-schrumpft"-Bug, auch wenn jene
        // konkrete Ursache am Ende woanders lag – ein Spring hier wäre
        // trotzdem ein unnötiges Restrisiko für einen ähnlich aussehenden
        // Effekt). `.easeOut` überschwingt grundsätzlich nie, unabhängig
        // davon, wie oft es neu getriggert wird.
        //
        // Skalierung/Rotation: 0.15s – spürbar weicher als vorher, aber
        // immer noch knackig genug, um bei zügigem Scrollen nicht
        // "hinterherzuhängen". Position: kürzer (0.1s), damit das Bild dem
        // Mauszeiger beim Ziehen nur LEICHT verzögert folgt (wie
        // gewünscht), statt spürbar nachzuschleifen.
        .animation(.easeOut(duration: 0.15), value: image.effectiveScale)
        .animation(.easeOut(duration: 0.15), value: image.effectiveRotationDegrees)
        // GEÄNDERT (Bugfix "Ruckeln beim Loslassen"): Animation nur noch
        // während `isDragging == true` – siehe ausführlicher Kommentar an
        // der `isDragging`-Deklaration oben.
        .animation(isDragging ? .easeOut(duration: 0.1) : nil, value: CGPoint(x: image.x + dragTranslation.width, y: image.y + dragTranslation.height))
    }
}

// MARK: - Einzelner Pinnwand-Text

/// NEU: Ein einzelner, frei verschiebbarer Text auf der Pinnwand – analog zu
/// `PinboardImageView` oben. BEWUSST als eigene, separate Subview statt
/// beide Fälle in einer gemeinsamen View zu verallgemeinern (gleiches
/// "geringeres Risiko"-Argument wie beim Duplizieren von
/// `PinboardTextInteractionView` gegenüber `PinboardImageInteractionView`,
/// siehe dortiger Kommentar).
private struct PinboardTextView: View {
    let text: PinboardText
    // Aktueller Skalierungsfaktor der Leinwand (siehe ClientPinboardView.body).
    let scale: CGFloat
    // Ob DIESER Text sich gerade im Bearbeitungsmodus befindet (siehe
    // ClientPinboardView.editingTextID – nur ein Text kann gleichzeitig
    // bearbeitet werden).
    let isEditing: Bool
    let onStartEdit: () -> Void
    // Wird beim Verlassen des Bearbeitungsmodus (Return ODER Fokusverlust)
    // mit dem aktuellen Entwurfsinhalt aufgerufen – siehe `commitIfNeeded()`
    // unten sowie der Kommentar an `ProjectManager.updatePinboardTextContent`
    // (leerer Inhalt löscht den Text dort automatisch wieder).
    let onCommitEdit: (String) -> Void
    let onMove: (CGPoint) -> Void
    let onRotate: (Double) -> Void
    let onFontSizeDelta: (Double) -> Void
    let onSetFont: (PinboardFontChoice) -> Void
    let onSetColor: (PinboardTextColor) -> Void
    let onToggleShadow: () -> Void
    let onDelete: () -> Void

    // Rein lokaler Zustand während einer laufenden Verschiebe-Geste,
    // gleiches Prinzip wie `PinboardImageView.dragTranslation`.
    @State private var dragTranslation: CGSize = .zero
    // NEU (Bugfix "Ruckeln beim Loslassen"): identisches Prinzip wie
    // `PinboardImageView.isDragging` – siehe dortiger ausführlicher
    // Kommentar.
    @State private var isDragging = false
    // Lokaler Entwurfsinhalt während der Bearbeitung. Bewusst NICHT direkt
    // an `text.content` gebunden (das würde bei JEDEM Tastendruck einen
    // eigenen Debounced-Save anstoßen) – erst `commitIfNeeded()` schreibt
    // das Ergebnis zurück in den ProjectManager.
    @State private var draftContent: String = ""
    @FocusState private var isFocused: Bool
    // NEU (Bugfix doppeltes Commit): Sowohl Return (`onSubmit`) als auch
    // ein anschließender Fokusverlust würden ohne dieses Flag beide je ein
    // Commit auslösen. `onSubmit` setzt deshalb nur noch `isFocused = false`
    // – das alleinige Auslösen von `commitIfNeeded()` passiert zentral im
    // `onChange(of: isFocused)`-Handler unten.
    @State private var hasCommitted = false

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $draftContent)
                    .textFieldStyle(.plain)
                    .font(text.fontChoice.font(size: text.fontSize))
                    .foregroundStyle(text.color.color)
                    .fixedSize()
                    .focused($isFocused)
                    .onAppear {
                        draftContent = text.content
                        hasCommitted = false
                        isFocused = true
                    }
                    .onSubmit {
                        isFocused = false
                    }
                    .onChange(of: isFocused) { _, focused in
                        if !focused {
                            commitIfNeeded()
                        }
                    }
            } else {
                Text(text.content)
                    .font(text.fontChoice.font(size: text.fontSize))
                    .foregroundStyle(text.color.color)
                    .fixedSize()
                    .shadow(
                        color: text.hasDropShadow ? .black.opacity(0.5) : .clear,
                        radius: text.hasDropShadow ? 4 : 0,
                        x: 0,
                        y: text.hasDropShadow ? 3 : 0
                    )
            }
        }
        // NEU: Rotation kommt aus dem Modell (`PinboardText.effectiveRotationDegrees`,
        // per Scrollrad ohne Shift verstellbar, siehe
        // PinboardTextInteractionView) – bewusst NUR angewendet, wenn der
        // Text gerade NICHT bearbeitet wird. Während der Bearbeitung soll
        // der Text gerade stehen, sonst tippt man auf schräg gekipptem
        // Text weiter (schlecht lesbar, Cursor-Position schwer
        // einzuschätzen); die zuletzt gesetzte Drehung bleibt dabei
        // unverändert im Modell erhalten und greift wieder, sobald die
        // Bearbeitung endet.
        .rotationEffect(.degrees(isEditing ? 0 : text.effectiveRotationDegrees))
        // Gleiches Prinzip wie bei `PinboardImageView.pinboardImageInteraction`:
        // MUSS vor `.position(...)` stehen, siehe dortiger ausführlicher
        // Kommentar.
        .pinboardTextInteraction(
            isEditing: isEditing,
            scale: scale,
            onMoveChanged: { translation in
                isDragging = true
                dragTranslation = translation
            },
            onMoveEnded: { translation in
                let finalPosition = CGPoint(
                    x: text.x + translation.width,
                    y: text.y + translation.height
                )
                // GEÄNDERT (Bugfix "Ruckeln beim Loslassen"): identisches
                // Problem und identischer Fix wie bei
                // `PinboardImageView.onMoveEnded` oben – siehe dortiger
                // ausführlicher Kommentar. `movePinboardText` (ProjectManager)
                // aktualisiert `text.x`/`text.y` ebenfalls komplett synchron,
                // `dragTranslation` kann also direkt zurückgesetzt werden.
                // `disablesAnimations = true` stoppt eine eventuell noch im
                // Flug befindliche Ease-Out-Animation robuster als ein
                // bloßes `animation: nil`.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isDragging = false
                    dragTranslation = .zero
                    onMove(finalPosition)
                }
            },
            onRotate: onRotate,
            onFontSizeDelta: onFontSizeDelta,
            onEdit: onStartEdit,
            onSetFont: onSetFont,
            currentFont: text.fontChoice,
            onSetColor: onSetColor,
            currentColor: text.color,
            onToggleShadow: onToggleShadow,
            hasDropShadow: text.hasDropShadow,
            onDelete: onDelete
        )
        .position(
            x: text.x + dragTranslation.width,
            y: text.y + dragTranslation.height
        )
        .animation(.easeOut(duration: 0.15), value: text.effectiveRotationDegrees)
        // GEÄNDERT (Bugfix "Ruckeln beim Loslassen"): Animation nur noch
        // während `isDragging == true` – siehe Kommentar an
        // `PinboardImageView.isDragging`.
        .animation(isDragging ? .easeOut(duration: 0.1) : nil, value: CGPoint(x: text.x + dragTranslation.width, y: text.y + dragTranslation.height))
    }

    private func commitIfNeeded() {
        guard !hasCommitted else { return }
        hasCommitted = true
        onCommitEdit(draftContent)
    }
}

// MARK: - Marching-Ants-Rechteck (Zonen-Feature)

/// NEU (Zonen-Feature): Gestrichelter, "wandernder" Rahmen für Pinnwand-
/// Zonen (Feature-Plan Abschnitt 5c) – kein Fill, leicht abgerundete
/// Ecken, farbig leuchtender Rand, Strich läuft kontinuierlich am Rand
/// entlang. Wird an mehreren Stellen verwendet: (1) Hover über eine
/// einzelne Zone im Normalmodus (siehe `PinboardZoneView` unten, sehr
/// geringe Opazität), (2) spätere Live-Vorschau beim Ziehen einer neuen
/// Zone und (3) spätere volle Darstellung aller Zonen im Übersichtsmodus
/// (Taste "Z" gehalten) – (2) und (3) kommen erst mit dem Übersichts-/
/// Erstellungs-Overlay in einem späteren Schritt dazu (siehe Feature-Plan,
/// Abschnitte 5b/5e, noch nicht Teil dieses Schritts).
///
/// BEWUSST kein `private`: Wird hier schon von `PinboardZoneView`
/// verwendet, laut Feature-Plan (Abschnitt 9) aber später zusätzlich von
/// `PinboardZoneOverlayView.swift` gebraucht – über die Dateigrenze hinweg
/// nicht mehr erreichbar, wenn hier `private`.
///
/// `TimelineView(.animation)` sorgt für kontinuierliche Neuzeichnung,
/// `dashPhase` wandert dadurch "von selbst" – kein eigener Timer/
/// Animationsblock nötig.
struct MarchingAntsRect: View {
    let color: Color
    // 1.0 beim Zeichnen/in der vollen Übersicht, sehr niedrig (~0.15–0.25)
    // beim reinen Hover im Normalmodus (siehe Feature-Plan, Nutzerfluss C).
    var opacity: Double = 1.0

    var body: some View {
        // PERF: Die wandernde `TimelineView(.animation)` wird NUR
        // aufgehängt, solange der Rahmen überhaupt sichtbar ist
        // (`opacity > 0`). Vorher lief sie auch bei `opacity == 0` mit
        // 60–120 fps weiter (pro Frame 2 Strokes + `blur` + `shadow`) –
        // z. B. für JEDE nicht gehoverte Pinnwand-Zone (siehe
        // `PinboardZoneView`, das diesen Rahmen dauerhaft einhängt und nur
        // die Opazität auf 0 setzt). Das kostete permanent CPU/Energie,
        // obwohl nichts zu sehen war.
        //
        // Bei `opacity == 0` wird derselbe Rahmen statisch gezeichnet
        // (identische Geometrie, nur ohne Phasen-Bewegung), damit die
        // Fade-Animation der Aufrufer (die `.animation(..., value:)` über
        // die Opazität laufen lassen) unverändert weich bleibt – die
        // statische Variante kostet praktisch nichts.
        ZStack {
            if opacity > 0 {
                TimelineView(.animation) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1) * -20 // Geschwindigkeit der Wanderung
                    ants(phase: phase)
                }
            } else {
                ants(phase: 0)
            }
        }
        .opacity(opacity)
    }

    /// Die eigentlichen beiden Striche (weicher Glow + scharfer Rand) –
    /// ausgelagert, damit die animierte und die statische Variante exakt
    /// dieselbe Geometrie teilen.
    private func ants(phase: CGFloat) -> some View {
        ZStack {
            // Breiterer, weicherer Strich darunter für einen
            // zusätzlichen Glow-Effekt, falls der reine `.shadow(...)`-
            // Blur unten allein zu schwach wirkt (siehe Feature-Plan,
            // Abschnitt 5c).
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: 5, dash: [6, 5], dashPhase: phase))
                .blur(radius: 3)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: [6, 5], dashPhase: phase))
                .shadow(color: color.opacity(0.8), radius: 4)
        }
    }
}

// MARK: - Einzelne Pinnwand-Zone

/// NEU (Zonen-Feature): Ein unsichtbarer, rechteckiger Hotspot auf der
/// Pinnwand (siehe `PinboardZone`/`PinboardZoneLink` in Pinboard.swift) –
/// analog zu `PinboardImageView`/`PinboardTextView` oben als eigene
/// Subview ausgelagert.
///
/// Im Normalzustand unsichtbar (Feature-Plan, Nutzerfluss C) – nur beim
/// Hover blendet sich der `MarchingAntsRect`-Rand mit sehr geringer
/// Opazität ein, als dezenter Hinweis, dass hier etwas ist. Klick löst
/// `onOpen` aus (siehe `ClientPinboardView.openPinboardZone`).
///
/// NEU (Zwischenschritt, Feature-Plan Abschnitt 10, Schritt 2): Diese View
/// deckt bewusst NUR Hover+Klick im Normalmodus ab. Verschieben/Resizen im
/// Übersichtsmodus (Taste "Z" gehalten) sowie das Erstellungs-Overlay
/// selbst kommen erst in einem späteren Schritt dazu (siehe
/// `PinboardZoneOverlayView`/`PinboardZoneInteractionView`, noch nicht
/// vorhanden).
private struct PinboardZoneView: View {
    let zone: PinboardZone
    let onOpen: () -> Void

    @State private var isHovering = false

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            // Ganze Fläche klickbar/hoverbar machen, nicht nur der (im
            // Normalzustand unsichtbare) Rand.
            .contentShape(Rectangle())
            .overlay(
                MarchingAntsRect(
                    color: PinboardZoneColor.color(for: zone.colorIndex),
                    opacity: isHovering ? 0.25 : 0
                )
            )
            // WICHTIG (siehe Feature-Plan Abschnitt 5d): unskalierte
            // Canvas-Einheiten, KEIN manuelles Multiplizieren mit `scale` –
            // die äußere `.scaleEffect(scale)` auf dem gesamten ZStack
            // (siehe `ClientPinboardView.body`) übernimmt das automatisch,
            // exakt im selben Koordinatenraum wie `PinboardImageView`/
            // `PinboardTextView` oben. `x`/`y` sind bei `PinboardZone`
            // (anders als bei Bild/Text) die OBERE LINKE Ecke, siehe
            // Kommentar dort – deshalb hier `+ width/2`/`+ height/2` für
            // den von `.position(...)` erwarteten Mittelpunkt.
            .frame(width: zone.width, height: zone.height)
            .position(x: zone.x + zone.width / 2, y: zone.y + zone.height / 2)
            .onHover { hovering in
                isHovering = hovering
            }
            .onTapGesture {
                onOpen()
            }
            .animation(.easeInOut(duration: 0.15), value: isHovering)
    }
}

// MARK: - Nicht beobachtete Hilfs-Zustände (Performance)

/// GEÄNDERT (Performance-Bugfix): Reiner Halter für den zuletzt gehoverten
/// Punkt über der Pinnwand-Leinwand.
///
/// Bewusst NICHT `@Observable` und ohne Bezug zum View-Baum: Der Wert wird
/// nirgends gezeichnet, sondern ausschließlich SPÄTER in der Kontextmenü-
/// Aktion "Text einfügen" gelesen (siehe `ClientPinboardView`). Als
/// beobachteter `@State` löste er bei JEDER Mausbewegung eine komplette
/// Neuauswertung der gesamten Pinnwand aus.
private final class PinboardPointerState {
    var location: CGPoint = .zero
}

/// GEÄNDERT (Performance-Bugfix): Beobachteter Halter für das Live-Rechteck
/// während des Zonen-Erstellungsmodus.
///
/// Absichtlich getrennt von `ClientPinboardView`: Die Zieh-Geste schreibt
/// hier bei JEDEM Mausereignis hinein. Weil nur `ZoneCreationPreview` (siehe
/// unten) diese Property im `body` liest, rendert beim Ziehen auch nur
/// dieses Overlay neu – nicht die komplette Pinnwand mit allen Bildern.
@Observable
private final class PinboardZoneDraft {
    var rect: CGRect?
}

/// GEÄNDERT (Performance-Bugfix): Die einzige View, die `PinboardZoneDraft`
/// beobachtet. Bewusst auf das Nötigste reduziert (Hinweistext + Skalierung
/// kommen als Werte herein, die sich während der Geste nicht ändern).
private struct ZoneCreationPreview: View {
    let draft: PinboardZoneDraft
    let hintText: String
    let scale: CGFloat

    var body: some View {
        PinboardZoneOverlayView(
            mode: .creating(hintText: hintText),
            allZones: [],
            resolveProjectName: { _ in nil },
            scale: scale,
            previewRect: draft.rect,
            onZoneMoved: { _, _ in },
            onZoneResized: { _, _ in },
            onZoneDeleted: { _ in }
        )
    }
}
