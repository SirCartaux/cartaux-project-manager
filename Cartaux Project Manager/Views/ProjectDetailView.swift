import SwiftUI
import AppKit
import QuickLook
import Quartz // NEU: für QLPreviewPanel (liegt in QuickLookUI, das über Quartz importiert wird) – siehe toggleQuickLook()
import UniformTypeIdentifiers // NEU (Bild-Werkstatt): `UTType(filenameExtension:)` für „ist das ein Bild?"

// MARK: - ZIP-Fehler-Alert (eigener Modifier)

/// Der `body` von `ProjectDetailView` ist eine weit über tausend Zeilen lange,
/// einzige verkettete Expression. Diesen einen Alert darin zu belassen brachte
/// den Typprüfer an seine Grenze:
///
///     error: the compiler is unable to type-check this expression in
///     reasonable time; try breaking up the expression into distinct
///     sub-expressions
///
/// Auffällig (und der Grund für diese Auslagerung): Die gemeldete Zeile
/// wanderte bei jeder Änderung INNERHALB des Alerts exakt mit – der Alert war
/// also der Brennpunkt, nicht die gemeldete Zeile. Als eigener `ViewModifier`
/// hat er seinen eigenen Typprüfungs-Kontext.
private struct ZipErrorAlertModifier: ViewModifier {

    let message: String?
    let clear: () -> Void

    func body(content: Content) -> some View {
        content.alert(
            "ZIP-Vorgang fehlgeschlagen",
            isPresented: Binding<Bool>(
                get: { message != nil },
                set: { isPresented in
                    if !isPresented { clear() }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                clear()
            }
        } message: {
            Text(message ?? "")
        }
    }
}

// MARK: - Scroll-Offset-Messung (Foto-Wurf-Feature, Phase 4)

/// NEU (Foto-Wurf-Feature, Phase 4 – "verdeckt Assets" erkennen): Meldet
/// die Y-Position des Asset-Inhalts relativ zum sichtbaren Ausschnitt der
/// ScrollView (`.coordinateSpace(name: "assetScrollView")` weiter unten).
/// `0`, solange ganz nach oben gescrollt ist, zunehmend NEGATIV, sobald der
/// Nutzer nach unten scrollt. Wird ausschließlich dafür gebraucht,
/// zuverlässig zu erkennen, WANN echte Asset-Kacheln unter die (am unteren
/// Rand der SICHTBAREN Ansicht fixierten, siehe `.overlay` an der
/// ScrollView) geworfenen Foto-Kacheln geraten könnten – siehe
/// `PhotoTossOverlay.coversRealContent`.
private struct AssetScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - Klick-Fänger für freie Fläche

/// Reine AppKit-NSView mit `mouseDown`-Override statt eines SwiftUI
/// `onTapGesture`. Grund: SwiftUI-Gesture-Recognizer werden anhand ihres
/// Bounds-Rechtecks ausgelöst – unabhängig davon, ob eine andere View
/// (z.B. die per `multiFileDrag()` eingeblendete AppKit-Overlay-NSView der
/// Assets) an derselben Stelle "davor" liegt. Ein `onTapGesture` auf einer
/// Hintergrundfläche feuert deshalb selbst dann, wenn man exakt auf ein
/// Asset klickt, das optisch darüber liegt (ZStack-Reihenfolge ändert daran
/// nichts). Eine echte `NSView` hingegen bekommt `mouseDown` nur, wenn sie
/// laut normalem AppKit-Hit-Test tatsächlich die oberste View an diesem
/// Punkt ist – klickt man auf ein Asset, fängt dessen eigene Overlay-NSView
/// den Klick zuerst ab, und diese Fläche hier bleibt stumm.
private struct ClickCatcherView: NSViewRepresentable {
    let onClick: () -> Void

    func makeNSView(context: Context) -> ClickCatcherNSView {
        let view = ClickCatcherNSView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: ClickCatcherNSView, context: Context) {
        nsView.onClick = onClick
    }
}

private final class ClickCatcherNSView: NSView {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

struct ProjectDetailView: View {
    @Environment(ProjectManager.self) private var projectManager
    // NEU (transfer.it-Upload-Feature): App-weiter Service, der laufende
    // Uploads pro Projekt am Leben hält – bewusst NICHT als @State hier,
    // weil diese View bei jedem Projektwechsel komplett neu gebaut wird
    // (`.id(project.id)` in ContentView) und ihren @State dabei verliert.
    // Siehe TransferUploadManager.swift.
    @Environment(TransferUploadManager.self) private var transferUploadManager
    // NEU (Bild-Werkstatt): Zum Öffnen des Editorfensters.
    @Environment(\.openWindow) private var openWindow
    let client: Client
    let project: Project
    
    // States für Popover und Drop
    @State private var showingAddPopover = false
    // NEU (Bild-Werkstatt): Der Größen-Dialog für ein neues, leeres Bild.
    @State private var showingNewImageDialog = false
    @State private var newImageWidth = 1920
    @State private var newImageHeight = 1080
    @State private var showingLinkAlert = false
    @State private var linkURLInput = ""
    @State private var linkTitleInput = ""
    @State private var isTargetedForDrop = false
    // NEU (externes Drag & Drop, Schritt 3): Analog zu `isTargetedForDrop`
    // (welches sich nur auf den Plus-Button bezieht), aber für die GESAMTE
    // freie Fläche des Asset-Bereichs – siehe `.dropDestination(...)` auf
    // dem ZStack unten. Steuert den umlaufenden Rahmen um die ScrollView,
    // der signalisiert, dass ein Finder-Drag hier überall (nicht mehr nur
    // exakt auf dem Plus-Symbol) fallengelassen werden kann.
    @State private var isTargetedForFullAreaDrop = false
    // NEU (Stammdateien-Feature, Drag & Drop "rein" aus den normalen
    // Assets): Analog zu `isTargetedForFullAreaDrop` oben, nur für den
    // Stammasset-Bereich (`masterAssetSection`) statt für die normale
    // ScrollView – steuert dort denselben Rahmen-Hinweis, sobald eine
    // Datei-Kachel darüber gezogen wird.
    @State private var isTargetedForMasterSectionDrop = false
    
    // GEÄNDERT (Inline-Umbenennen): Für das Umbenennen eines Assets gibt es
    // keinen eigenen Dialog mehr – nur noch die ID des Assets, dessen Titel
    // gerade direkt in seiner Kachel bearbeitet wird (siehe
    // `InlineRenameText`/`AssetItemView`). Das gilt für Assets des geöffneten
    // Projekts UND für Kinder eines im Stammasset-Bereich referenzierten
    // Ordners (deren Ursprungsprojekt kennt jeweils die Kachel selbst, siehe
    // `commitAssetRename(_:newTitle:originProject:)`).
    @State private var renamingAssetID: UUID?

    // NEU (ZIP-Feature): States für den Namens-Alert beim Packen, siehe
    // `zipMenuItems(for:...)` unten. `pendingZipAssetIDs` sind die Assets,
    // die tatsächlich gepackt werden (entweder die gesamte Auswahl oder nur
    // das rechtsgeklickte Asset, falls es nicht Teil der Auswahl ist – siehe
    // dort), `pendingZipInsertAfterAssetID` bestimmt, direkt hinter welchem
    // Asset das neue ZIP-Archiv einsortiert wird (das rechtsgeklickte Asset).
    @State private var showingCreateZipAlert = false
    @State private var zipNameInput = ""
    @State private var pendingZipAssetIDs: Set<UUID> = []
    @State private var pendingZipInsertAfterAssetID: UUID?
    // true, wenn genau EIN Ordner gepackt wird (siehe Doku von
    // `stripSingleFolderPrefix` in ProjectManager_zip.swift) – wird beim
    // Klick auf "Als ZIP packen..." gesetzt, siehe `zipMenuItems(for:...)`.
    @State private var pendingZipStripSingleFolderPrefix = false
    
    // NEU (Stammdateien-Feature, Abschnitt 5.4c/d): States für die beiden
    // verbliebenen Dialoge des Stammasset-Bereichs – die Lösch-Bestätigung,
    // die explizit klarstellen MUSS, dass nur die Referenzen entfernt werden
    // (siehe Feature-Plan Abschnitt 5.4c) – sowie die ID des Stammordners,
    // dessen Name gerade direkt in seiner Kachel bearbeitet wird.
    @State private var renamingMasterFolderID: UUID?
    @State private var masterFolderToDelete: MasterAssetFolder?
    @State private var showingDeleteMasterFolderConfirm = false
    /// NEU (Einstellungen-Ausbau): Steuert die Rückfrage vor dem Löschen der
    /// Asset-Auswahl per ⌘⌫. Wird nur dann gesetzt, wenn die Rückfrage in
    /// den Einstellungen eingeschaltet ist (siehe `syncDeleteTarget`) – sonst
    /// wird sofort gelöscht.
    @State private var assetDeletionPendingConfirmation = false

    // NEU: States für das Umbenennen des PROJEKTS selbst, ausgelöst durch
    // Klick auf den Projektnamen im Header (siehe `body` oben sowie
    // `projectManager.renameProject`).
    // GEÄNDERT (Inline-Umbenennen): Für das Umbenennen des PROJEKTS gibt es
    // keinen eigenen Dialog mehr – nur noch den Schalter, der den Namen in
    // der Kopfzeile zum Eingabefeld macht.
    @State private var isRenamingProjectTitle = false
    
    // Set von IDs für Mehrfachauswahl und Verfolgung des Anker-Elements für Shift-Klicks
    /// GEÄNDERT (Mehrfachauswahl, 2026-09-30): `OrderedSelection` statt
    /// `Set<UUID>` – dieselben Aufrufe wie vorher, aber die Auswahl merkt sich
    /// jetzt die REIHENFOLGE des Markierens (nötig für „Name [1], Name [2] …").
    /// Vorlage ist ein Set: Es war ausdrücklich ungeordnet.
    @State private var selectedAssetIDs = OrderedSelection<UUID>()
    @State private var lastClickedAssetID: UUID? = nil
    
    // NEU: IDs der Assets, die gerade aktiv per Drag & Drop gezogen werden.
    // Wird befüllt, sobald eine AssetItemView eine native Drag-Session startet,
    // und wieder geleert, sobald die Session endet (siehe onDragStateChanged unten).
    @State private var draggingAssetIDs: Set<UUID> = []

    // NEU (Punkt 4, Umsetzungsplan): Exakt dasselbe Mehrfachauswahl-/Drag-
    // Zustands-Trio wie oben (`selectedAssetIDs`/`lastClickedAssetID`/
    // `draggingAssetIDs`), nur für den clientweiten Stammasset-Baum statt
    // für die normalen Assets DIESES Projekts. Bewusst ein komplett
    // eigenes Set – siehe `handleMasterItemClick`/`handleAssetClick` für
    // die wechselseitige Aufhebung der jeweils anderen Auswahl (immer nur
    // EIN Auswahl-Bereich gleichzeitig aktiv, wie in einem Finder).
    /// GEÄNDERT (Mehrfachauswahl, 2026-09-30): Auch diese beiden Auswahlen
    /// merken sich jetzt die Reihenfolge des Markierens – dieselbe Struktur wie
    /// `selectedAssetIDs`, damit Umbenennen („Name [1], Name [2] …") in allen
    /// drei Bereichen nach derselben Regel läuft. Die Aufrufe bleiben gleich
    /// (`contains`, `count`, `insert`, `remove`, `removeAll`, `= [id]`).
    @State private var selectedMasterItemIDs = OrderedSelection<UUID>()
    @State private var lastClickedMasterItemID: UUID? = nil
    @State private var draggingMasterItemIDs: Set<UUID> = []

    // NEU (Bugfix: Ordner-Stammassets zeigen jetzt ihren Inhalt "genau wie
    // ein normales Asset"): DRITTES, wiederum eigenes Mehrfachauswahl-/
    // Drag-Trio, exakt nach demselben Muster wie oben – diesmal für Dateien
    // UND Unterordner INNERHALB eines im Stammasset-Bereich referenzierten,
    // ECHTEN Ordners. Eigenes Set, weil diese Kinder aus einem beliebigen
    // (nicht zwangsläufig dem gerade geöffneten) Projekt stammen können und
    // daher weder in `selectedAssetIDs` (nur `project.assets`) noch in
    // `selectedMasterItemIDs` (nur Top-Level-`MasterAssetItem`s) sauber
    // hineinpassen. Wechselseitige Aufhebung mit den beiden anderen siehe
    // `handleNestedMasterAssetClick`/`handleAssetClick`/`handleMasterItemClick`.
    /// GEÄNDERT (Mehrfachauswahl, 2026-09-30): Wie die beiden anderen
    /// Auswahlen jetzt geordnet (siehe `selectedAssetIDs`).
    @State private var selectedNestedMasterAssetIDs = OrderedSelection<UUID>()
    @State private var lastClickedNestedMasterAssetID: UUID? = nil
    @State private var draggingNestedMasterAssetIDs: Set<UUID> = []

    // NEU (Feature „Überall mit ⌘⌫ löschen"): Der Verteiler für die beiden
    // Lösch-Tastenkürzel – siehe `KeyboardActionController`. Der eigene
    // unsichtbare ⌘⌫-Knopf unten in `keyboardShortcutButtons` ist dafür
    // ENTFALLEN: zwei Knöpfe mit demselben Kürzel im selben Fenster (hier
    // und in der Projektliste) würden sich gegenseitig den Rang streitig
    // machen – welcher gewinnt, wäre dem Zufall überlassen.
    @Environment(KeyboardActionController.self) private var deleteController

    // GEÄNDERT (Inline-Umbenennen): Der frühere `assetToRenameOriginProject`
    // ist entfallen. Er war nötig, weil der Rename-Commit fest gegen `project`
    // (das aktuell GEÖFFNETE Projekt) lief – ein Stammasset-Ordnerkind aus
    // einem ANDEREN Ursprungsprojekt wäre sonst lautlos ins Leere gelaufen.
    // Beim Inline-Umbenennen kennt die Kachel selbst ihren Ursprungsordner:
    // Die Commit-Closure am jeweiligen Aufrufort übergibt ihn direkt an
    // `commitAssetRename(_:newTitle:originProject:)`.

    // QuickLook & Fokus
    @State private var quickLookURL: URL? = nil

    /// NEU (Vorschau wächst aus der Datei): Welche Kachel die Vorschau gerade
    /// zeigt – daraus wird beim Öffnen ihr Rechteck nachgeschlagen.
    @State private var quickLookSourceID: UUID? = nil

    /// Die gemeldeten Kachel-Rechtecke (siehe `assetTile`).
    ///
    /// ⚠️ Bewusst ein NICHT beobachtetes Objekt (`TileFrameStore`) und kein
    /// `@State`-Wörterbuch: Die Kacheln melden bei jedem Erscheinen und bei
    /// jeder Größenänderung, ein beobachtetes Wörterbuch würde damit bei jedem
    /// Scrollen die gesamte Ansicht neu zeichnen.
    @State private var tileFrames = TileFrameStore()

    /// NEU (Löschregel, 2026-09-30): Dateien, die über der Grenze von 10 GB
    /// liegen. Sie werden nicht sofort gelöscht, sondern erst nach einer
    /// Vorwarnung – solange sie hier stehen, ist diese Warnung zu sehen.
    @State private var pendingPermanentDeletion: PendingPermanentDeletion?

    /// NEU (Mehrfach-Umbenennen, 2026-09-30): Ist gesetzt, solange das Blatt
    /// für den gemeinsamen neuen Namen offen ist.
    @State private var multiRenameRequest: MultiRenameRequest?

    /// Ein Eintrag, der umbenannt werden soll – mit dem Projekt, in dem er als
    /// Asset liegt.
    ///
    /// ⚠️ WARUM MIT PROJEKT: Die Auswahl reicht über mehrere Ursprungsprojekte.
    /// Im Stammasset-Bereich stehen Dateien aus ANDEREN Projekten; „alle im
    /// gerade geöffneten Projekt umbenennen“ würde dort die falschen Dateien
    /// treffen – oder gar keine.
    struct MultiRenameEntry {
        let assetID: UUID
        let currentName: String
        /// Projekt, in dem der Eintrag als `ProjectAsset` liegt. `nil` bei
        /// einem Stammasset-ORDNER: der ist nur eine Bezeichnung im Programm,
        /// zu ihm gehört keine Datei (siehe `renameMasterAssetFolder`).
        let projectID: UUID?
    }

    /// Die Einträge, die gerade umbenannt werden – in MARKIERUNGSREIHENFOLGE.
    struct MultiRenameRequest: Identifiable {
        let id = UUID()
        let entries: [MultiRenameEntry]
    }

    /// Beschreibt, was nach einer bestätigten Vorwarnung noch zu tun ist.
    struct PendingPermanentDeletion: Identifiable {
        let id = UUID()
        let files: [(url: URL, bytes: Int64)]

        /// Welcher Auswahl-Bereich gelöscht wird – daraus ergibt sich, welcher
        /// Eintrag danach aus dem Modell verschwinden muss.
        enum Scope { case assets, nestedAssets }
        let scope: Scope

        /// Welche EINTRÄGE danach aus dem Modell verschwinden müssen.
        ///
        /// ⚠️ WARUM ALS DATEN UND NICHT „die aktuelle Auswahl“: Nach der
        /// Bestätigung darf NICHT erneut geprüft werden. Vorher lief die
        /// Prüfung ein zweites Mal über dieselben, immer noch zu großen
        /// Dateien – die Vorwarnung erschien also wieder, und der Nutzer kam
        /// nie zum Löschen. Außerdem trifft der Löschen-Knopf an einer
        /// einzelnen Kachel nicht zwangsläufig die ganze Auswahl.
        let assetIDs: [UUID]
        let nestedAssetIDs: [UUID]

        /// Die übrigen Dateien derselben Auswahl (kleiner als die Grenze,
        /// oder ihre Größe ließ sich nicht lesen).
        ///
        /// ⚠️ WARUM SIE MIT MÜSSEN: Der Nutzer bestätigt EINMAL für die ganze
        /// Auswahl. Ohne dieses Feld blieben die kleinen Dateien nach der
        /// Bestätigung liegen, während ihre Einträge aus der Liste
        /// verschwanden – genau der stille Verlust, den diese Regel
        /// verhindern soll.
        let smallFiles: [URL]
    }

    // NEU (Asset-Info-Tooltip, Phase 1): Zustandsautomat/Timer des
    // Tooltips. BEWUSST hier und nicht app-weit in
    // `Cartaux_Project_ManagerApp.swift` (wie `transferUploadManager`) –
    // `WindowGroup` erlaubt mehrere Fenster, und jedes braucht seinen
    // eigenen Tooltip-Zustand. Wird weiter unten per `.environment(...)`
    // am Wurzel-Stack von `body` durchgereicht, damit ihn sowohl
    // `AssetItemView` (normale Assets) als auch `MasterAssetItemView`
    // (Stammassets, liegt in `masterAssetSection` und damit AUSSERHALB
    // von `assetScrollSection`) erreichen.
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController
    @FocusState private var focusedAssetID: UUID?
    
    // NEU: Type-to-Search innerhalb der Assets. Sobald in dieser View
    // (ohne offenen Alert/Popover) auf der Tastatur getippt wird, sammelt
    // sich der Text hier. Assets, deren Titel den Text NICHT enthalten,
    // werden beim Rendern ausgeblendet; Ordner, die einen Treffer
    // enthalten, werden nur FÜR DIE ANZEIGE aufgeklappt (siehe
    // `filteredAssets(_:query:)`) – der echte, gespeicherte
    // `isExpanded`-Zustand bleibt dabei unangetastet.
    @State private var assetSearchQuery: String = ""
    // NEU: Token des lokalen NSEvent-Monitors, der die Tastatureingaben für
    // die Suche abfängt (siehe `startAssetSearchKeyMonitor`/
    // `stopAssetSearchKeyMonitor` weiter unten). GRUND für diesen Ansatz
    // statt SwiftUIs `.onKeyPress()`: Sobald ein Asset (oder sogar die
    // freie Fläche über `ClickCatcherView`) angeklickt wird, übernimmt eine
    // rohe AppKit-NSView die First-Responder-Rolle des Fensters –
    // `.onKeyPress()` bekommt Tasteneingaben aber nur, solange die
    // jeweilige SwiftUI-View (oder ein Nachfahre) tatsächlich fokussiert
    // ist, und verpasst sie danach komplett. Exakt dasselbe Problem wurde
    // in dieser View schon einmal bei ⌘+Backspace/⌘C/⌘P gelöst (siehe
    // Kommentare dort) – dort über `.keyboardShortcut()`, was aber für
    // freien Text (Buchstaben/Ziffern/Umlaute) ungeeignet ist. Ein lokaler
    // `NSEvent`-Monitor auf `.keyDown` bekommt dagegen JEDEN Tastendruck im
    // Fenster, unabhängig vom First Responder.
    @State private var assetSearchKeyMonitor: Any?
    @State private var assetSearchInputScope = ProjectSearchInputScope()
    // NEU: Wird true, sobald während einer aktiven Suche eines der übrig
    // gebliebenen (gefilterten) Assets per MAUSKLICK ausgewählt wird. Ab
    // diesem Zeitpunkt gilt ein "halber" Type-to-Search-Modus: Leertaste
    // öffnet wieder QuickLook (statt an den Suchtext angehängt zu werden),
    // während alle anderen Tasten (Buchstaben, Backspace, …) weiterhin ganz
    // normal den Suchtext verändern – siehe `handleAssetSearchKeyEvent`
    // Case 49. Wird zurückgesetzt, sobald die Suche komplett geleert wird
    // oder die Auswahl über die freie Fläche aufgehoben wird.
    @State private var searchSelectionActive: Bool = false
    // NEU: Wird true durch ⌘+A während einer aktiven Suche – markiert den
    // gesamten Suchtext als "ausgewählt" (analog zu einem normalen
    // Textfeld). Ein direkt danach folgendes Backspace löscht dann den
    // kompletten Suchtext auf einen Schlag statt nur das letzte Zeichen.
    // Wird zurückgesetzt, sobald irgendetwas anderes als Backspace den
    // Suchtext verändert (Tippen ersetzt die "Auswahl" komplett, analog
    // zu einem echten Textfeld) – siehe `handleAssetSearchKeyEvent`.
    @State private var searchQueryAllSelected: Bool = false
    
    // NEU (Phase 5): Automatik-Erkennung für den Projekt-Timer (App-Wechsel
    // + System-Leerlaufzeit, siehe AppActivityMonitor.swift). Läuft nur,
    // solange diese View sichtbar ist (siehe .onAppear/.onDisappear unten) –
    // als @State gehalten (statt z.B. lokal in .onAppear erzeugt), damit
    // dieselbe Instanz beim .onDisappear wieder zuverlässig gestoppt werden
    // kann.
    @State private var activityMonitor: AppActivityMonitor?

    // NEU (Performance beim Öffnen eines Projekts): Ob diese View gerade
    // tatsächlich sichtbar ist. Gebraucht, weil das schwere Setup in
    // `.onAppear` jetzt verzögert läuft (siehe dort) – klickt der Nutzer
    // in der Zwischenzeit bereits weiter, darf nichts mehr gestartet
    // werden, was `.onDisappear` nicht mehr mitbekommt.
    @State private var isViewVisible = false
    /// GEÄNDERT (2026-10-31): Die verzögerte Nachbereitung ist ein
    /// EXPLIZIT verwalteter Task statt einer unbeobachteten
    /// `Task { @MainActor in … }`-Instanz. `.onDisappear` bricht ihn
    /// gezielt ab; ein verspäteter `reconcileProjectFolder` kann damit
    /// nicht mehr in eine bereits verlassene Ansicht hineinlaufen.
    @State private var deferredSetupTask: Task<Void, Never>?
    
    // NEU: Höhe der sichtbaren ScrollView (Viewport), damit die
    // "Klick zum Entmarkieren"-Fläche auch dann bis ganz nach unten reicht,
    // wenn wenige Assets vorhanden sind und der Inhalt kürzer ist als der
    // sichtbare Bereich.
    @State private var scrollViewportHeight: CGFloat = 0

    // NEU (Dokumenten- und Medien-Viewer): Geöffnete Viewer dieses Projekts.
    //
    // Der Workspace ist NICHT beobachtet, was die Viewer-Geometrie angeht:
    // Ziehen/Zoomen laufen direkt in den nativen Views, nur committete
    // Werte landen hier. Beobachtet ist ausschließlich `contentHeight`, und
    // die wird nur von `DocumentViewerCanvasHost` gelesen (siehe dort).
    // `.id(project.id)` in ContentView sorgt dafür, dass beim Projektwechsel
    // eine neue Instanz entsteht und keine Viewer des alten Projekts bleiben.
    @State private var documentViewers = DocumentViewerWorkspace()

    // NEU (BUGFIX Stammordner-Chevron): Tatsächlich vom `FlowLayout` in
    // `masterAssetSection` belegte Größe – wird per `GeometryReader`
    // gemessen (siehe dort) und `ClickCatcherView` darüber exakt in
    // dieser Größe als GESCHWISTER (nicht als `.background()`) gegeben.
    // Reiner `.background()` auf dem `FlowLayout` funktioniert zwar für
    // die Höhenbegrenzung genauso, führt aber (siehe Kommentar in
    // `masterAssetSection`) dazu, dass die NSView der `ClickCatcherView`
    // exakt deckungsgleich mit dem freistehenden Ordner-Chevron liegt und
    // dessen Klicks abfängt. Mit expliziter, gemessener Größe bleibt die
    // Höhenbegrenzung erhalten, ohne dass sich an der grundsätzlichen
    // Geschwister-Anordnung (Klickfläche hinter dem Inhalt) etwas ändert.
    @State private var masterFlowLayoutSize: CGSize = .zero

    // GEÄNDERT (Performance, 2026-10-12): Der Zustand des Foto-Stapels liegt
    // jetzt in einem eigenen, beobachteten OBJEKT (`PhotoTossModel`) statt in
    // zwei `@State`-WERTEN dieser View.
    //
    // ⚠️ WARUM: `photoToss.images` wird beim Öffnen eines Projekts 5–8 mal
    // befüllt (ein Eintrag je fertigem Thumbnail, siehe
    // `loadTossThumbnails`). Als `@State`-Array, das hier im `body` gelesen und
    // an `PhotoTossOverlay` gereicht wurde, löste JEDER dieser Eingänge einen
    // kompletten Neuaufbau DIESER View aus – inklusive Zeilen-Packung und
    // aller sichtbaren Kacheln. Im Messprotokoll waren das bis zu 10
    // Kachel-Aufbauten pro Sekunde direkt nach dem Öffnen eines Projekts:
    // genau die Ruckler, bei denen die Buchstaben-Sprunganimation der
    // Projektliste stehen bleibt (siehe `PhotoTossModel`).
    //
    // Gelesen/gezeichnet wird das Objekt ausschließlich IN `PhotoTossOverlay`
    // (und den Kacheln darin) – hier steht nur die Referenz, hier hängt kein
    // Wert dran.
    @State private var photoToss = PhotoTossModel()

    /// NEU (Rolloff oben): Deckkraft des weichen Verlaufs über den obersten
    /// Kachel-Reihen. `0` = ganz oben (kein Verlauf sichtbar), `1` = voll
    /// eingeblendet (mindestens eine Rolloff-Höhe gescrollt).
    ///
    /// GEÄNDERT (Performance, 3. Runde): Der Wert liegt NICHT mehr in einem
    /// `@State` dieser View, sondern in einem eigenen beobachteten Objekt.
    ///
    /// Warum: Er ändert sich während des Scrollens (in Stufen, siehe
    /// `onScrollGeometryChange`). Jede Änderung eines `@State`, das im Body
    /// gelesen wird, wertet den KOMPLETTEN Body dieser sehr großen View neu
    /// aus – also alle sichtbaren Kacheln, ihre AppKit-Interaktions-
    /// Ansichten und die komplette Zeilen-Packung. Bei einem vollen
    /// Bildschirm war jeder dieser Schritte spürbar.
    ///
    /// Jetzt liest NUR noch `AssetTopFadeBand` (siehe unten) dieses Objekt;
    /// `ProjectDetailView` reicht es lediglich durch, ohne seine Werte
    /// anzufassen. Eine Änderung rendert damit nur noch das Verlaufsband.
    @State private var assetTopFade = AssetScrollFade()

    /// NEU (Lazye Asset-Fläche, Option B): Gemessene Breite der Asset-Fläche.
    /// Wird gebraucht, um daraus die Zeilenumbrüche zu berechnen – und ist
    /// `0`, solange noch nicht gemessen wurde (dann wird noch nichts
    /// gerendert, siehe `assetFlowRows`).
    ///
    /// GEÄNDERT (Performance, 2026-10-12): Der Startwert kommt aus dem
    /// GEMERKTEN Wert des vorigen Projekts (siehe
    /// `ProjectDetailView.rememberedAssetFlowWidth`).
    ///
    /// ⚠️ WARUM DAS WICHTIG IST: Diese View wird bei jedem Projektwechsel neu
    /// erzeugt (`.id(project.id)` in `ContentView`), also begann die Messung
    /// jedes Mal wieder bei 0. `assetFlowRows` liefert bei Breite 0 aber eine
    /// LEERE Zeilenliste – der erste Durchlauf malte also gar keine Kacheln,
    /// erst der zweite (nach der Messung) baute das komplette Raster. Das sind
    /// zwei volle Aufbauten à 40–137 ms (siehe Messprotokoll) PLUS ein
    /// sichtbares „erst leer, dann voll" bei jedem Projektklick. Die Spalte ist
    /// dabei immer gleich breit – der Wert des vorigen Projekts ist also	
    /// bereits richtig.
    @State private var assetFlowWidth: CGFloat = ProjectDetailView.rememberedAssetFlowWidth

    /// NEU (Lazye Asset-Fläche): Gemessene Breite des "+"-Buttons. Der ist
    /// ein `.bordered`-Button und bringt plattformabhängige Innenabstände
    /// mit – statt sie zu raten, wird er einmal unsichtbar vermessen (siehe
    /// `assetFlowSizeProbe`).
    ///
    /// GEÄNDERT (Performance, 2026-10-12): ebenfalls aus dem gemerkten Wert
    /// (siehe `rememberedAssetFlowWidth`) – derselbe Grund.
    @State private var addButtonWidth: CGFloat = ProjectDetailView.rememberedAddButtonWidth

    // NEU (Foto-Wurf-Feature – "hinter Assets wandern"): Wird `true`,
    // sobald `PhotoTossOverlay` selbst erkannt hat, dass der Stapel jetzt
    // dauerhaft hinter die echten Asset-Kacheln gehört (nach 3s Ruhe ODER
    // sofort bei Hover über dem Stapel, siehe `onSinkBehindAssets` unten).
    // Steuert hier NUR den `.zIndex(...)` von `PhotoTossOverlay` – die
    // eigentliche Entscheidung/Choreografie (inkl. Fade-Übergang) läuft
    // komplett in `PhotoTossOverlay` selbst, diese View bekommt nur das
    // fertige Ergebnis gemeldet. Bewusst ein Einweg-Schalter (kein
    // `false` irgendwo außer beim Projektwechsel) – einmal hinter den
    // Assets, bleibt der Stapel dort liegen.
    //
    // GEÄNDERT (Performance, 3. Runde): Bewusst KEIN `@State` mehr. Der
    // Wert wird nirgends im View-Baum GELESEN (nur gesetzt) – eine
    // `@State`-Zuweisung würde aber trotzdem den kompletten Body dieser
    // View neu auswerten, also die ganze Asset-Liste. Als Feld eines
    // nicht-beobachteten Objekts kostet das Setzen gar nichts.
    @State private var photoPileState = PhotoPileState()
    
    // NEU: Puffer links/rechts, damit der Hover-Zoom (Scale + 3D-Tilt +
    // Schatten) eines Assets nicht an der ScrollView-Kante abgeschnitten
    // wird, wenn das Asset am Fensterrand bzw. nahe der linken Seitenleiste
    // liegt. Die ScrollView bekommt dadurch etwas mehr Breite als vorher,
    // während Header/Divider/Inhalt per Gegen-Padding optisch exakt an
    // derselben Stelle bleiben wie zuvor (siehe .padding-Aufrufe unten).
    private let assetHoverInset: CGFloat = 14

    // NEU: Analog zu `assetHoverInset`, nur für die OBERE Kante statt
    // links/rechts – ohne diesen Puffer wird die oberste Reihe der
    // Asset-Kacheln (allen voran der Premiere-Pro-Button) beim Hover-Zoom
    // (Scale + 3D-Tilt + Schatten) direkt an der ScrollView-Kante
    // abgeschnitten, weil dort oberhalb des Inhalts kein Platz mehr ist.
    // Wird bei `assetScrollSection` per Gegen-Padding wieder ausgeglichen
    // (siehe dort), damit sich die Kacheln optisch NICHT nach unten
    // verschieben – nur die ScrollView selbst wächst um diesen Betrag
    // nach oben.
    private let assetHoverTopInset: CGFloat = 8

    // MARK: - Scroll-Rand & Rolloff oben (NEU)

    /// Ungefähre Höhe EINER Asset-Kachel in der Liste. Bewusst als Konstante
    /// gepflegt (statt zur Laufzeit gemessen): Das `FlowLayout` bestimmt die
    /// Kachelgröße aus dem Inhalt, für den Scroll-Rand und den Rolloff genügt
    /// jedoch ein guter Näherungswert. Ergibt sich aus Icon (18pt) plus
    /// vertikalem Innenabstand (2 × 8pt) der Kachel.
    private let assetRowHeight: CGFloat = 36

    /// Zeilenabstand des `FlowLayout(spacing: 12)` – nur für die Berechnung
    /// der Rolloff-Höhe nötig, damit die beiden obersten Kachel-Reihen genau
    /// abgedeckt sind.
    private let assetRowSpacing: CGFloat = 12

    /// Zusätzlicher Scroll-Platz UNTERHALB der letzten Kachel (ca. 4/5 einer
    /// Kachel-Reihe), damit man immer etwas weiter nach unten scrollen kann
    /// und die letzte Datei nicht am unteren Rand "klebt". Zum Anpassen
    /// genügt es, den Faktor unten zu ändern.
    private var assetListBottomPadding: CGFloat { assetRowHeight * 6 }

    /// Höhe des weichen Rolloffs am oberen Rand – deckt die obersten
    /// Kachel-Reihen inkl. deren Zwischenabständen ab (aktuell vier Reihen,
    /// siehe Faktor unten).
    private var assetTopFadeHeight: CGFloat { assetRowHeight * 4 + assetRowSpacing }

    // HINWEIS (Performance-Bugfix): Das frühere `assetTopFadeStop` (die
    // Endposition des Masken-Verlaufs, relativ zur Viewport-Höhe) ist
    // entfallen. Der Rolloff ist jetzt ein Verlaufsband FESTER Höhe
    // (`assetTopFadeHeight`) – siehe `assetScrollSection`. Damit braucht es
    // weder die Messung von `scrollViewportHeight` noch eine Umrechnung in
    // einen relativen Wert.

    // NEU (Fix "unable to type-check in reasonable time"): Ausgelagert aus
    // dem sehr langen `FlowLayout`-Closure weiter unten in `body` – ein
    // eigener, explizit typisierter computed property nimmt dem Compiler
    // einen großen Teil der Typ-Inferenz für diesen einen, in sich
    // geschlossenen Baustein ab (Button + Popover + externes Drop-Ziel).
    // Gleiches Prinzip wie `keyboardShortcutButtons` unten – rein
    // organisatorisch, ohne Verhaltensänderung.
    @ViewBuilder
    private var addAssetButton: some View {
        Button(action: { showingAddPopover.toggle() }) {
            Image(systemName: "plus")
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.bordered)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isTargetedForDrop ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .popover(isPresented: $showingAddPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Button("Link hinzufügen...") {
                    showingAddPopover = false
                    showingLinkAlert = true
                }
                .buttonStyle(.plain)

                Divider()

                Button("Dateien hinzufügen...") {
                    showingAddPopover = false
                    openFilePicker()
                }
                .buttonStyle(.plain)

                Divider()

                // NEU (Bild-Werkstatt): Ein leeres Bild anlegen. Genau der
                // Weg, den man beim Bauen eines neuen Overlays geht – man
                // beginnt nicht mit einem Foto, sondern mit einer leeren
                // Fläche in der richtigen Größe.
                Button("Neues Bild erstellen...") {
                    showingAddPopover = false
                    newImageWidth = 1920
                    newImageHeight = 1080
                    showingNewImageDialog = true
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .frame(width: 160)
        }
        .dropDestination(for: URL.self) { items, location in
            handleDroppedItems(items)
            return true
        } isTargeted: { targeted in
            isTargetedForDrop = targeted
        }
    }

    // NEU (Fix "unable to type-check in reasonable time"): Ausgelagert aus
    // einem `.background(Group { ... })` direkt in `body`. Genau wie bei
    // den weiter unten in `AssetItemView` ausgelagerten Ternary-Ausdrücken
    // (siehe Kommentar dort) hilft ein eigener, explizit typisierter
    // computed property dem Swift-Type-Checker: Drei unsichtbare Buttons
    // für ⌘+Backspace/⌘+A/⌘+O direkt inline in der ohnehin schon sehr
    // langen `body`-Kette ließen die Gesamtausdruck-Komplexität zuletzt so
    // weit anwachsen, dass der Compiler die Typprüfung nicht mehr in
    // vertretbarer Zeit abschließen konnte – rein organisatorisch, ohne
    // jede Verhaltensänderung.
    @ViewBuilder
    private var keyboardShortcutButtons: some View {
        Group {
            // GEÄNDERT (Feature „Überall mit ⌘⌫ löschen"): Der frühere
            // ⌘+Backspace-Knopf für die Asset-Auswahl steht hier NICHT mehr.
            // Es gibt jetzt genau einen Besitzer des Kürzels (`ContentView`),
            // und der Verteiler leitet es an diesen Bereich weiter, sobald
            // hier etwas ausgewählt ist – siehe `syncDeleteTarget()` und die
            // `onChange`-Einhängepunkte weiter unten.

            // NEU: ⌘+A während einer aktiven Suche markiert den
            // gesamten Suchtext als "ausgewählt" (siehe
            // `searchQueryAllSelected` sowie `handleAssetSearchKeyEvent`,
            // wo ein direkt danach folgendes Backspace bzw. ein
            // getipptes Zeichen den Suchtext dann komplett löscht bzw.
            // ersetzt). Exakt nach demselben, bereits bewährten Muster
            // wie ⌘+Backspace oben implementiert.
            Button("Suchtext auswählen") {
                if !assetSearchQuery.isEmpty {
                    searchQueryAllSelected = true
                }
            }
            .keyboardShortcut("a", modifiers: [.command])
            .disabled(assetSearchQuery.isEmpty)

            // NEU: ⌘+O öffnet das Premiere-Projekt (.prproj) des
            // aktuell angezeigten Projekts – exakt dieselbe Aktion wie
            // ein Klick auf das Premiere-Pro-Logo (`PremiereProLogoButton`
            // oben), nur zusätzlich per Tastenkombination erreichbar.
            // Gleiches bewährtes Muster wie ⌘+Backspace/⌘+A oben.
            Button("Premiere-Projekt öffnen") {
                openPremiereProject()
            }
            .keyboardShortcut("o", modifiers: [.command])

            // NEU (Wunsch 2026-10-06): ⌘S nimmt die zuletzt hinzugekommene
            // Datei des Projekts „in die Hand" – sofort, wenn sie in den
            // letzten 10 Sekunden dazukam, sonst sobald innerhalb der
            // nächsten 5 Sekunden eine neue fertig hinzugefügt wird. Danach
            // genügt es, den Zeiger zum Ziel zu bewegen und einmal zu klicken.
            // Die gesamte Logik (inklusive der Begründung, warum eine App
            // überhaupt selbst einen Drag starten darf) steht in
            // `QuickDragService`.
            Button("Neueste Datei in die Hand nehmen") {
                QuickDragService.shared.arm(
                    client: client,
                    project: project,
                    projectManager: projectManager
                )
            }
            .keyboardShortcut("s", modifiers: [.command])

            // NEU (Wunsch 2026-10-06): Kopieren/Einfügen nach den
            // Finder-Regeln – ⌘C merkt die Auswahl, ⌘V fügt als KOPIE ein,
            // ⌥⌘V fügt VERSCHIEBEND ein (das ist bei macOS das „Ausschneiden“
            // für Dateien). Alles zusammen in `AssetClipboard` erklärt.
            //
            // ⚠️ HIER STEHT BEWUSST KEIN KNOPF MEHR: Genau das war der Fehler
            // (zwei Knöpfe mit ⌘C in einem Fenster – der Kunden-Dialog gewann
            // beim ersten Druck). Die drei Kürzel verteilt jetzt der zentrale
            // Verteiler im Moment des Tastendrucks, siehe
            // `KeyboardActionController.installCopyPasteMonitor`.

            // NEU (Wunsch 2026-10-06): Der unsichtbare Anker, den die
            // erzeugte Drag-Session braucht (sie kann nur von einer View aus
            // starten, die in einem Fenster hängt). Null-groß, damit er
            // keinen Klick abfängt – und er meldet zugleich, WELCHES Projekt
            // offen ist, denn die globalen Auslöser (⌃⌥⌘S bzw. `notifyutil`,
            // siehe `QuickTriggerCenter`) feuern auch, während ein anderes
            // Programm vorn ist.
            QuickDragAnchor(client: client, project: project, projectManager: projectManager)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // AUSGELAGERT (Fix für "unable to type-check this expression in
    // reasonable time"): Der Compiler musste vorher `body` als EINEN
    // riesigen, tief verschachtelten Ausdruck (VStack -> HStack -> if ->
    // HStack -> ... mit sehr vielen Modifiern) auf einmal auflösen. Eine
    // eigene Computed Property mit explizitem `some View`-Rückgabetyp gibt
    // dem Type-Checker eine feste Grenze, an der er die Inferenz abschließen
    // kann, statt sie über den kompletten Body hinweg offen zu halten.
    @ViewBuilder
    private var headerSection: some View {
        HStack {
            // NEU: Projektname ist klickbar und öffnet direkt den
            // "Umbenennen..."-Dialog (gleicher Mechanismus wie das
            // Kontextmenü in ProjectListView, siehe
            // `projectManager.renameProject` – kümmert sich sowohl um
            // den DB-Eintrag als auch um den Ordner-/Dateinamen auf der
            // Festplatte inkl. der Premiere-Pro-Projektdatei).
            // GEÄNDERT (Inline-Umbenennen): Der Projektname wird jetzt DIREKT
            // hier bearbeitet statt in einem eigenen Dialog – ein Klick
            // darauf schaltet die Bearbeitung ein (siehe `InlineRenameText`).
            InlineRenameText(
                text: currentProjectName,
                font: .appFont(size: 26, weight: .bold),
                isTapToEdit: true,
                isEditing: $isRenamingProjectTitle,
                onCommit: { newName in
                    projectManager.renameProject(project: project, in: client, newName: newName)
                }
            )
            .onHover { hovering in
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
                // NEU (2026-09-30): Im Info-Modus (⌘I) zeigt das Panel die
                // Zahlen dieses Projekts, solange die Maus über dem Titel
                // steht. `getCurrentProject()` statt `project`, damit auch
                // frisch umbenannte/geänderte Werte stimmen.
                assetInfoTooltipController.reportHover(hovering) {
                    InfoSummaryBuilder.project(
                        getCurrentProject() ?? project,
                        clientName: currentClient.name
                    )
                }
            }
            // NEU (Download-Wächter, 2026-09-30): Der Schalter für die
            // automatische Übernahme fertig geladener Dateien aus dem
            // Download-Ordner.
            //
            // REIHENFOLGE und ABSTAND sind kein Zufall: Der Knopf steht
            // IMMER direkt am Projekttitel, das transfer.it-Symbol danach –
            // und beide benutzen dieselbe Symbolgröße (15 pt, halbfett) und
            // denselben Abstand nach links (10 pt). Dadurch wirkt die
            // Zeile wie eine Reihe zusammengehöriger Zeichen und die
            // Anordnung bleibt gleich, egal ob gerade ein Upload läuft.
            //
            // Auf die Reihenfolge kommt es an: Läge der neue Knopf
            // hinter dem transfer.it-Symbol, würde er bei jedem Upload
            // sichtbar zur Seite rutschen. So bleibt er stehen.
            DownloadsWatchButton(
                watch: .shared,
                projectID: project.id,
                // `currentClient.name`/`currentProjectName` und nicht
                // `client.name`/`project.name`: Nur so stimmt der Ordnername
                // auch, wenn Kunde oder Projekt während dieser Ansicht
                // umbenannt wurden – siehe die Erklärung bei `currentClient`.
                clientName: currentClient.name,
                projectName: currentProjectName,
                addLatest: { await DownloadsWatchService.shared.addLatestFile(to: project, in: client, using: projectManager) }
            )
            // NEU (Wunsch 2026-10-03): Derselbe Schalter für den BILDER-Ordner,
            // direkt daneben – gleiche Form, gleiche Farbe, gleiche Bedienung.
            // AN heißt: Alles, was ab jetzt im Bilder-Ordner auftaucht, wandert
            // in DIESEN Projektordner (verschoben, nicht kopiert).
            //
            // ⚠️ REIHENFOLGE wie beim Download-Knopf: VOR dem transfer.it-Symbol.
            // Läge er dahinter, würde er bei jedem Upload zur Seite rutschen.
            DownloadsWatchButton(
                watch: .pictures,
                projectID: project.id,
                clientName: currentClient.name,
                projectName: currentProjectName,
                addLatest: { await DownloadsWatchService.pictures.addLatestFile(to: project, in: client, using: projectManager) },
                // Enger als der Download-Knopf: Neben einem Symbol (statt neben
                // einer Schrift) gehören 10 pt nicht hin – die beiden sollen als
                // Paar gelesen werden.
                leadingPadding: 4
            )
            // Neue Dateien im Projektordner tauchen von selbst als Assets
            // auf – dafür sorgt der bestehende Ordner-Watcher –, aber der
            // FORTSCHRITT des Downloads ist sonst nirgends zu sehen.
            // Diese kleine Anzeige nennt Datei und geladene Menge.
            DownloadsWatchStatusView(projectID: project.id, watch: .shared)
            DownloadsWatchStatusView(projectID: project.id, watch: .pictures)
            // NEU (transfer.it-Upload-Feature): Sichtbar, sobald für
            // dieses Projekt eine Upload-Session existiert – UNABHÄNGIG
            // davon, ob das Panel gerade offen ist. Ein Klick blendet die
            // rechte Hälfte nur ein/aus, der Upload läuft unsichtbar
            // weiter; beendet wird er ausschließlich über das X in der
            // rechten Hälfte (siehe TransferUploadPaneView).
            if let session = transferUploadManager.session(for: project.id) {
                Image(systemName: session.isPanelOpen ? "arrow.up.doc.on.clipboard" : "arrow.up.doc")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(session.isPanelOpen ? Color.accentColor : Color.secondary)
                    .padding(.leading, 10)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        transferUploadManager.togglePanel(for: project.id)
                        // `togglePanel` hat den Wert bereits umgeschaltet –
                        // hier wird der NEUE Stand persistiert.
                        projectManager.setTransferPanelOpen(session.isPanelOpen, project: project, in: client)
                    }
                    .onHover { hovering in
                        if hovering {
                            NSCursor.pointingHand.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .help(session.isPanelOpen ? "Upload-Bereich ausblenden" : "Upload-Bereich einblenden")
            }
            Spacer()
            // NEU: Sichtbares Feedback für die Type-to-Search-Funktion
            // (siehe `assetSearchQuery`). Erscheint nur während einer
            // aktiven Suche, direkt neben dem Timer. Klick auf Icon
            // oder Text bricht die Suche sofort komplett ab (identisch
            // zum vorherigen X-Button, nur jetzt über die ganze Fläche
            // auslösbar).
            if !assetSearchQuery.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                    Text(assetSearchQuery)
                }
                .font(.appFont(size: 12))
                .foregroundStyle(.white)
                .padding(.trailing, 16)
                .contentShape(Rectangle())
                .onTapGesture {
                    assetSearchQuery = ""
                    searchSelectionActive = false
                    searchQueryAllSelected = false
                }
                .onHover { hovering in
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            }
            // NEU: Projekt-Timer (Start/Pause/Sets/Reset über
            // Kontextmenü, siehe ProjectTimerView.swift).
            ProjectTimerView(client: client, project: project)
        }
        .padding(.horizontal, assetHoverInset)
    }

    // MARK: - Lazye Asset-Fläche (Option B)
    //
    // GEÄNDERT: Statt eines `FlowLayout`, das ALLE Kacheln als echte Views
    // erzeugt (und damit bei vielen Assets das Scrollen bremst), werden die
    // Zeilenumbrüche hier VORAB berechnet und in einem `LazyVStack`
    // gerendert. Dadurch existieren nur die Views der tatsächlich sichtbaren
    // Zeilen (plus etwas Vorlauf).
    //
    // Die Kachelbreiten kommen aus `assetTileWidth(...)` (gemessener Titel +
    // Icon + Chevron) – die Kacheln behalten also ihre inhaltsabhängige
    // Breite, das Raster sieht unverändert aus.
    @ViewBuilder
    private var assetFlow: some View {
        if let currentProject = getCurrentProject() {
            // GEÄNDERT (Performance): Einträge und Zeilen kommen aus einem
            // begrenzten, projektbezogenen Snapshot. Eine reine Auswahl-,
            // Hover- oder QuickLook-Änderung liest damit nur noch den
            // fertigen Stand, statt Filter/Flattening/Breiten/Packen erneut
            // über ALLE Assets laufen zu lassen.
            let entriesKey = assetFlowEntriesKey(currentProject: currentProject)
            let prepared = AssetLayoutSnapshotStore.shared.entries(for: entriesKey) {
                let entries = assetFlowEntries(currentProject: currentProject)
                // Breiten gehören zur Eintrags-Vorbereitung: Sie ändern
                // sich nur mit Inhalt/Suche/Exporten, nicht mit der
                // Fensterbreite.
                let widths = entries.map { entry -> CGFloat in
                    if case .addButton = entry { return 0 }
                    return Self.assetFlowEntryWidth(entry, addButtonWidth: 0)
                }
                return AssetLayoutSnapshotStore.PreparedEntries(entries: entries, widths: widths)
            }
            let rows = assetFlowRows(entriesKey: entriesKey, prepared: prepared)
            // PERF (2026-10-11): Einmal pro Durchlauf bestimmt (siehe
            // `quickLookProbeIDs`) – NICHT pro Kachel, sonst wäre der Gewinn
            // sofort wieder weg.
            let probeIDs = quickLookProbeIDs(currentProject: currentProject)
            // ⚠️ TEMPORÄR (Performance-Messung 2026-10-11) – siehe `RenderProbe`.
            // Genau die Stelle, deren Häufigkeit der Kern der Analyse war: Hier
            // wird die komplette Kachel-Fläche neu aufgebaut.
            let _ = RenderProbe.bodyEvaluated("ProjectDetailView.assetFlow")

            LazyVStack(alignment: .leading, spacing: assetRowSpacing) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: assetRowSpacing) {
                        ForEach(row.entries) { entry in
                            assetFlowEntryView(entry, currentProject: currentProject, quickLookProbeIDs: probeIDs)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(assetFlowSizeProbe)
        }
    }

    @ViewBuilder
    private func assetFlowEntryView(_ entry: AssetFlowEntry, currentProject: Project, quickLookProbeIDs: Set<UUID>) -> some View {
        switch entry {
        case .premiere:
            PremiereProLogoButton(action: { openPremiereProject() })
        case .addButton:
            addAssetButton
        case .pending(let placeholder):
            PendingAssetTileView(placeholder: placeholder)
        case .asset(let asset, let inheritedTint, let siblings):
                assetTile(
                    asset: asset,
                    currentProject: currentProject,
                    siblings: siblings,
                    inheritedFolderColor: inheritedTint
                )
                // GEÄNDERT (Performance, 2026-10-11): Die Meldung des
                // Bildschirm-Rechtecks hängt NICHT mehr an jeder sichtbaren
                // Kachel – nur noch an der, aus der die Vorschau tatsächlich
                // aufwächst (plus ihre beiden Nachbarn, für das Weiterblättern
                // mit den Pfeiltasten). Aus bis zu vierzig `NSView`s werden so
                // drei; die Begründung steht bei `quickLookProbeIDs`.
                .screenFrameProbe(active: quickLookProbeIDs.contains(asset.id)) {
                    tileFrames.set($0, for: asset.id)
                }
        }
    }

    /// Unsichtbare Messhilfe für die Breite der Fläche UND des "+"-Buttons.
    private var assetFlowSizeProbe: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { updateAssetFlowWidth(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, newValue in
                        updateAssetFlowWidth(newValue)
                    }
            }

            // Unsichtbare Kopie NUR des Button-Aussehens (ohne Popover und
            // ohne Drop-Ziel): `.bordered` bringt plattformabhängige
            // Innenabstände mit, die nicht geraten werden sollen. Inert und
            // unsichtbar, damit sie nie Events annimmt.
            Button(action: {}) {
                Image(systemName: "plus")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { updateAddButtonWidth(proxy.size.width) }
                        .onChange(of: proxy.size.width) { _, newValue in
                            updateAddButtonWidth(newValue)
                        }
                }
            )
        }
    }

    /// PERF (2026-10-12): Die zuletzt gemessenen Breiten – bewusst NICHT als
    /// `@State`, sondern als prozessweiter Wert.
    ///
    /// ⚠️ GRUND (gemessen): `ProjectDetailView` wird bei jedem Projektwechsel
    /// neu erzeugt, `@State` beginnt also jedes Mal bei 0. Solange die Breite 0
    /// ist, liefert `assetFlowRows` eine LEERE Zeilenliste: Der erste Durchlauf
    /// baute gar keine Kacheln, der zweite (nach der Messung) das komplette
    /// Raster – zwei volle Aufbauten (je 40–137 ms laut Messprotokoll) und ein
    /// sichtbares „erst leer, dann voll" pro Projektklick. Die Spaltenbreite
    /// ändert sich zwischen zwei Projekten aber nicht, der gemerkte Wert ist
    /// beim nächsten Projekt also bereits richtig.
    ///
    /// Das ändert NICHTS am Verhalten: Die Messung in `assetFlowSizeProbe`
    /// läuft unverändert weiter und korrigiert den Wert, sobald sich das
    /// Fenster (oder die Spalte) tatsächlich anders bemisst.
    private static var rememberedAssetFlowWidth: CGFloat = 0
    private static var rememberedAddButtonWidth: CGFloat = 0

    private func updateAssetFlowWidth(_ newValue: CGFloat) {
        if abs(newValue - assetFlowWidth) > 0.5 {
            assetFlowWidth = newValue
            Self.rememberedAssetFlowWidth = newValue
        }
    }

    private func updateAddButtonWidth(_ newValue: CGFloat) {
        if abs(newValue - addButtonWidth) > 0.5 {
            addButtonWidth = newValue
            Self.rememberedAddButtonWidth = newValue
        }
    }


    var body: some View {
        let session = transferUploadManager.session(for: project.id)
        InfoModeBlur {
            ProjectUploadSplit(isPresented: session?.isPanelOpen == true) {
                mainContentColumn
            } panel: {
                if let session {
                    TransferUploadPaneView(session: session) {
                        transferUploadManager.endSession(for: project.id)
                        projectManager.setTransferPanelOpen(false, project: project, in: client)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(assetInfoTooltipController)
        .onDisappear { transferUploadManager.setHoveringTopZone(false) }
    }

    /// Nur der INHALT (der Stack) – die Modifier-Kette hängt in
    /// `mainContentColumn` darunter.
    ///
    /// Ausgelagert, weil der Typprüfer an der ursprünglich einen,
    /// durchgehend verketteten Expression ausgestiegen ist:
    ///
    ///     error: the compiler is unable to type-check this expression in
    ///     reasonable time; try breaking up the expression into distinct
    ///     sub-expressions
    ///
    /// Auffällig war, dass die gemeldete Zeile bei jeder Änderung INNERHALB
    /// dieses Bereichs mitwanderte (1172 → 1177 → 933) – der Brennpunkt war
    /// also der Umfang, nicht die Zeile. Zwei Properties = zwei getrennte
    /// Typprüfungs-Kontexte.
    @ViewBuilder
    private var mainContentColumnContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            headerSection

            Divider()
                .padding(.horizontal, assetHoverInset)

            // NEU (Stammdateien-Feature, Abschnitt 5.1): Direkt unter der
            // Trennlinie unter dem Projekttitel, danach eine zweite
            // Trennlinie, dann erst der normale Asset-Bereich (inkl.
            // Premiere-Pro-Knopf) darunter – bewusst NICHT in die bereits
            // sehr verschachtelte `assetScrollSection` eingegriffen (siehe
            // Kommentar dort und im Feature-Plan Abschnitt 5.1). Nur
            // sichtbar, solange der Kunde überhaupt Stammassets hat.
            if !displayedMasterAssetItems.isEmpty {
                masterAssetSection
                Divider()
                    .padding(.horizontal, assetHoverInset)
            }

            // NEU (Foto-Wurf-Feature – "hinter Assets wandern"): Vorher
            // war `PhotoTossOverlay` als `.overlay(alignment:)` an die
            // ScrollView gehängt – das positioniert IMMER darüber, es gibt
            // keinen Weg, darüber allein einen Z-Index zu steuern. Ein
            // expliziter `ZStack` als gemeinsamer Elternknoten von
            // ScrollView und `PhotoTossOverlay` erlaubt stattdessen einen
            // pro-Kind gesetzten `.zIndex(...)`, der sich jederzeit ändern
            // lässt – negativ, sobald `isPhotoPileSunkBehindAssets` true
            // ist, schiebt den Stapel dann hinter die ScrollView (deren
            // Hintergrund transparent ist, der Stapel bleibt also in
            // freien Flächen weiterhin sichtbar, nur eben nicht mehr VOR
            // echten Asset-Kacheln).
            // NEU: Negatives Top-Padding vergrößert die ScrollView optisch
            // nach oben (siehe `assetHoverTopInset`) – das positive
            // Gegenstück dazu steckt direkt im Inhalt der ScrollView (siehe
            // `assetScrollSection`). In Summe bleibt die sichtbare Position
            // der Kacheln unverändert, nur der Platz für den Hover-Zoom der
            // obersten Reihe wächst nach oben.
            assetScrollSection
                .padding(.top, -assetHoverTopInset)

            Spacer()
        }
    }

    @ViewBuilder
    private var mainContentColumn: some View {
        applyMainColumnTail(
            to: applyMainColumnMiddle(
                to: applyMainColumnHead(to: mainContentColumnContent)
            )
        )
    }

    /// Kopf der Modifier-Kette (bis vor den ZIP-Alert).
    ///
    /// ⚠️ WARUM DIE KETTE IN DREI FUNKTIONEN STEHT: Als eine einzige
    /// Expression brach der Typprüfer ab –
    ///
    ///     error: the compiler is unable to type-check this expression in
    ///     reasonable time; try breaking up the expression into distinct
    ///     sub-expressions
    ///
    /// – und die gemeldete Zeile wanderte bei jeder Änderung INNERHALB des
    /// Bereichs mit. Jede Funktion ist ein eigener Typprüfungs-Kontext, und
    /// weil es Methoden der View sind, brauchen sie keine Parameterliste:
    /// sie sehen denselben State wie die Kette selbst.
    private func applyMainColumnHead<V: View>(to view: V) -> some View {
        view
        .padding(.vertical, 24)
        .padding(.horizontal, 24 - assetHoverInset)
        .navigationTitle(currentProjectName)
        // NEU (Asset-Info-Tooltip, Phase 1): Muss am WURZEL-Stack hängen,
        // nicht an `assetScrollSection` – `masterAssetSection` (Zeile 605)
        // ist ein Geschwister davon, und die Stammasset-Kacheln brauchen
        // denselben Controller.
        .environment(assetInfoTooltipController)
        // NEU: ⌘+Backspace löscht die aktuell ausgewählten Assets – über
        // einen unsichtbaren Button mit .keyboardShortcut() statt über
        // .onKeyPress(). Grund: Sobald ein Asset angeklickt wird, wird
        // dessen eigenes AppKit-Overlay (AssetInteractionNSView, siehe
        // MultiFileDragHelper) zum First Responder des Fensters. ⌘-Tasten-
        // kombinationen laufen unter macOS über performKeyEquivalent() der
        // Fenster-/Menü-Ebene, NICHT über den normalen keyDown-Pfad, den
        // SwiftUIs .onKeyPress() abhört – deshalb kam ⌘+Backspace dort nie
        // an. .keyboardShortcut() registriert sich dagegen wie ein
        // Menüpunkt direkt beim Fenster und wird zuverlässig ausgelöst,
        // unabhängig davon, welche View gerade First Responder ist.
        .background(keyboardShortcutButtons)
        .background(ProjectSearchInputProbe(scope: assetSearchInputScope))
        .onAppear {
            isViewVisible = true

            // Zugriff für die gesamte Lebensdauer dieser View halten,
            // statt in jeder Hilfsfunktion einzeln zu starten/stoppen.
            // Das war vorher unbalanciert (start ohne passendes stop in
            // getURLForAsset) und ist genau der Bereich, der für
            // zuverlässiges Drag & Drop kritisch ist (canDrag()/Icon-Laden
            // beim mouseDown brauchen bereits aktiven Zugriff).
            //
            // BLEIBT BEWUSST SYNCHRON (anders als der Rest unten): Der
            // Bookmark ist zu diesem Zeitpunkt längst aufgelöst (siehe
            // `ProjectManager.loadClientsFromDisk`), `startAccessing...`
            // ist damit ein billiger Aufruf – und sein Gegenstück in
            // `.onDisappear` muss garantiert dazu passen, was bei einer
            // verzögerten Ausführung nicht mehr sicher wäre.
            _ = BookmarkService.shared.overallFolderURL?.startAccessingSecurityScopedResource()
            documentViewers.restoreSession(clientID: client.id, projectID: project.id)

            // GEÄNDERT (Performance beim Öffnen eines Projekts): Der Rest
            // des Setups lief bisher ebenfalls synchron hier – also exakt
            // in dem Moment, in dem SwiftUI gerade die komplette
            // Asset-Fläche (inkl. je zwei NSViews pro Kachel, siehe
            // `multiFileDrag`/`scrollSafeHover`) aufbaut. Das war genau
            // der spürbare Ruckler beim Projektwechsel.
            //
            // Keiner der drei Punkte ist für das ERSTE Frame nötig:
            // - `AppActivityMonitor` beobachtet App-Wechsel/Leerlauf, sein
            //   erster Check darf problemlos einen Frame später laufen.
            // - Der Type-to-Search-Key-Monitor greift erst beim ersten
            //   Tastendruck.
            // - `reconcileProjectFolder` schreibt im Erfolgsfall neue
            //   Assets ins Modell und löst damit ein erneutes Rendern aus –
            //   das soll gerade NICHT mitten in den Aufbau hineinplatzen.
            //
            // `Task { ... }` ohne eigenes Sleep für Monitor/Key-Monitor
            // (ein Runloop-Durchlauf reicht), der Reconcile-Aufruf wartet
            // zusätzlich kurz, damit der erste Layout-Durchlauf Vorrang hat.
            deferredSetupTask?.cancel()
            deferredSetupTask = Task { @MainActor in
                // Die View kann in der Zwischenzeit längst wieder
                // verschwunden sein (schnelles Durchklicken durch die
                // Projektliste) – dann darf hier nichts mehr gestartet
                // werden, sonst bliebe ein Monitor ohne passendes `stop()`
                // zurück.
                guard isViewVisible else { return }

                // NEU (Phase 5): Automatik-Erkennung für den Projekt-Timer
                // startet zusammen mit dieser View. Neu erzeugt (statt einer
                // app-weit einzigen, wiederverwendeten Instanz), damit sie
                // exakt auf DIESES Kunde/Projekt-Paar festgelegt ist – wechselt
                // der Nutzer zu einem anderen Projekt, erzeugt ContentView eine
                // neue ProjectDetailView und damit automatisch einen neuen,
                // passenden Monitor.
                let monitor = AppActivityMonitor(client: client, project: project, projectManager: projectManager)
                monitor.start()
                activityMonitor = monitor

                // NEU: Type-to-Search-Tastaturerfassung, siehe
                // `startAssetSearchKeyMonitor` für die ausführliche Begründung.
                startAssetSearchKeyMonitor()

                // NEU (Teil 2 – Ladebalken/Platzhalter während ein Export
                // reinläuft): Fängt Exports ab, die zwischen dem letzten
                // vollständigen Reconcile (App-Start) und dem jetzigen Öffnen
                // DIESES Projekts fertig wurden, aber aus irgendeinem Grund
                // kein FSEvent ausgelöst haben.
                try? await Task.sleep(for: .milliseconds(400))
                guard isViewVisible else { return }
                projectManager.reconcileProjectFolder(client: client, project: project)
            }
        }
        .onDisappear {
            isViewVisible = false
            deferredSetupTask?.cancel()
            deferredSetupTask = nil

            BookmarkService.shared.overallFolderURL?.stopAccessingSecurityScopedResource()

            // NEU (Phase 5): Beendet NUR die Beobachtung selbst (App-
            // Wechsel-Notification + Idle-Timer) – pausiert bewusst NICHT
            // automatisch einen eventuell laufenden Timer, siehe
            // Kommentar bei AppActivityMonitor.stop().
            activityMonitor?.stop()
            activityMonitor = nil

            // NEU: Type-to-Search-Monitor beenden, sonst würde er über den
            // Lebenszyklus dieser View hinaus weiterlaufen (z.B. während
            // ein anderes Projekt/kein Projekt mehr angezeigt wird) und
            // Tastatureingaben abfangen, die gar nicht mehr für diese
            // Assets gedacht sind.
            stopAssetSearchKeyMonitor()

            // Save before releasing previews. A project switch is not an
            // explicit close: its documents reopen with their saved layout.
            documentViewers.suspendSession()
        }
        // NEU: Bleibt während einer aktiven Suche nur noch genau EIN
        // Asset übrig, wird es automatisch ausgewählt und in denselben
        // "halben" Modus versetzt wie ein manueller Mausklick (siehe
        // `searchSelectionActive`) – die Leertaste öffnet dafür dann
        // sofort QuickLook, ohne dass man das letzte Ergebnis erst noch
        // anklicken muss. Läuft über `.onChange` statt direkt im Body,
        // damit die Auswahl unabhängig davon aktualisiert wird, WIE sich
        // `assetSearchQuery` gerade ändert (Tippen, Backspace, Escape,
        // "x"-Button, …).
        .onChange(of: assetSearchQuery) { _, newQuery in
            updateAutoSelectionForSoleSearchMatch(query: newQuery)
            // NEU (Stammdateien-Feature, Suche, Punkt 4): Läuft die Suche
            // gerade und ein bereits ausgewähltes Stammasset fällt durchs
            // neue Filtern raus (der Nutzer tippt weiter), bliebe
            // `selectedMasterItemIDs` sonst auf eine unsichtbare Kachel
            // stehen – ⌘+Backspace/Leertaste würden dann auf etwas Nicht-
            // Sichtbares wirken. Enthält `displayedMasterAssetItems` die
            // aktuell ausgewählten IDs nicht mehr vollständig, wird die
            // Auswahl komplett geleert.
            if !selectedMasterItemIDs.isEmpty {
                let visibleIDs = Set(displayedMasterAssetItems.map(\.id))
                if !selectedMasterItemIDs.asSet.isSubset(of: visibleIDs) {
                    selectedMasterItemIDs.removeAll()
                }
            }
        }
        // NEU (Asset-Info-Tooltip, Phase 1): Unterdrückung bei Umbenennen
        // und QuickLook.
        //
        // BEWUSST hier über `.onChange` auf die drei bereits vorhandenen
        // States statt an JEDER einzelnen Stelle, die sie setzt (das wären
        // allein für `quickLookURL` sechs Zuweisungen, siehe z.B. Zeilen
        // um `openQuickLook…`). Ein einziger Einhängepunkt hält den Diff
        // in dieser ohnehin 270 KB großen Datei klein und kann keine
        // Stelle übersehen.
        // GEÄNDERT (Inline-Umbenennen): Statt auf einen offenen Alert zu
        // prüfen, wird jetzt das Starten der Inline-Bearbeitung erkannt –
        // der Tooltip würde sonst genau über dem Eingabefeld stehen.
        .onChange(of: renamingAssetID) { _, newValue in
            if newValue != nil { assetInfoTooltipController.forceHide() }
        }
        .onChange(of: renamingMasterFolderID) { _, newValue in
            if newValue != nil { assetInfoTooltipController.forceHide() }
        }
        .onChange(of: quickLookURL) { _, newValue in
            if newValue != nil { assetInfoTooltipController.forceHide() }

            // NEU (Vorschau wächst aus der Datei): Das Vorschaufenster wird an
            // genau dieser Stelle geöffnet und geschlossen.
            //
            // ⚠️ WARUM NICHT MEHR `.quickLookPreview($quickLookURL)`:
            // Swifts eigener Modifier lässt keine Auskunft darüber zu, VON WO
            // das Fenster aufwachsen soll – ohne diese Auskunft erscheint es
            // wie ein Fremdfenster, und genau das war der Unterschied zum
            // Finder. `quickLookURL` bleibt trotzdem die einzige Schaltstelle:
            // Die gesamte Öffnen/Schließen-Logik (Leertaste, Pfeiltasten,
            // „ist das Panel wirklich sichtbar") bleibt damit unangetastet.
            if let url = newValue {
                QuickLookController.shared.show(
                    url,
                    sourceFrameOnScreen: quickLookSourceRect,
                    scopeURL: BookmarkService.shared.overallFolderURL
                )
            } else {
                QuickLookController.shared.close()
            }
        }
        // NEU (Feature „Überall mit ⌘⌫ löschen"): Diesen Bereich beim
        // Verteiler an- und wieder abmelden. Nur EIN `onChange` für die
        // Gesamtzahl (statt drei Einzelner): Der Rumpf oben entscheidet
        // ohnehin erst beim Aufruf, welche der drei Auswahlen dran ist.
        .onAppear { syncDeleteTarget() }
        .onChange(of: selectedAssetCountTotal) { _, _ in syncDeleteTarget() }
        .onDisappear { deleteController.remove(.detail) }
        // NEU (Löschregel): Die Vorwarnung vor dem endgültigen Löschen.
        .sheet(item: $pendingPermanentDeletion) { pending in
            PermanentDeletionWarningView(
                files: pending.files,
                onCancel: { pendingPermanentDeletion = nil },
                onConfirm: { skipInFuture in
                    pendingPermanentDeletion = nil
                    confirmPermanentDeletion(pending, skipFutureWarnings: skipInFuture)
                }
            )
        }
        // NEU (Mehrfach-Umbenennen): Der gemeinsame neue Name für die Auswahl.
        .sheet(item: $multiRenameRequest) { request in
            MultiRenameSheet(
                existing: request.entries.map(\.currentName),
                onCancel: { multiRenameRequest = nil },
                onConfirm: { baseName in
                    multiRenameRequest = nil
                    applyMultiRename(baseName: baseName, request: request)
                }
            )
        }
        .alert("Link hinzufügen", isPresented: $showingLinkAlert) {
            TextField("URL (z.B. https://youtube.com)", text: $linkURLInput)
            TextField("Titel (optional)", text: $linkTitleInput)
            Button("Abbrechen", role: .cancel) {
                linkURLInput = ""
                linkTitleInput = ""
            }
            Button("Hinzufügen") {
                projectManager.addLinkAsset(url: linkURLInput, title: linkTitleInput, to: project, in: client)
                linkURLInput = ""
                linkTitleInput = ""
            }
        }
        // ENTFERNT (Inline-Umbenennen): Der frühere "Asset umbenennen"-Alert
        // ist entfallen – der Titel wird jetzt direkt in der Kachel bearbeitet.
        // Die Model-Funktion (`updateAssetTitle`) bleibt dieselbe, sie steckt
        // jetzt in `commitAssetRename(_:newTitle:originProject:)`.
        // NEU (ZIP-Feature): Alert zum Benennen eines neuen ZIP-Archivs,
        // ausgelöst über "Als ZIP packen..." im Kontextmenü (siehe
        // `zipMenuItems(for:...)` unten). Der eigentliche Ladebalken läuft
        // danach asynchron über `projectManager.zipOperations`, dieser
        // Alert selbst blockiert also nichts.
    }

    /// Mittelteil der Modifier-Kette (bis vor die Lösch-Rückfrage).
    private func applyMainColumnMiddle<V: View>(to view: V) -> some View {
        view
        // NEU (Bild-Werkstatt): Die Größe für ein neues, leeres Bild.
        // Hier in der Modifier-Kette und nicht im großen `body`, damit der
        // Typ-Prüfer des ohnehin sehr langen Ausdrucks nicht zusätzlich
        // belastet wird (siehe die ZIP-Auslagerung direkt darunter – genau
        // dieselbe Begründung).
        .alert("Neues Bild erstellen", isPresented: $showingNewImageDialog) {
            TextField("Breite", value: $newImageWidth, format: .number)
            TextField("Höhe", value: $newImageHeight, format: .number)
            Button("Abbrechen", role: .cancel) {}
            Button("Erstellen") {
                openWindow(
                    id: ImageEditorWindow.sceneID,
                    value: ImageEditorLaunch.emptyCanvas(
                        width: max(16, newImageWidth),
                        height: max(16, newImageHeight),
                        clientID: client.id,
                        projectID: project.id,
                        clientName: client.name,
                        projectName: project.name
                    )
                )
            }
        } message: {
            Text("Breite und Höhe in Pixeln – 1920 × 1080 für ein Overlay quer, 1080 × 1920 für Hochformat.")
        }
        .modifier(
            CreateZipAlertModifier(
                isPresented: $showingCreateZipAlert,
                name: $zipNameInput,
                onCancel: {
                    pendingZipAssetIDs.removeAll()
                    pendingZipInsertAfterAssetID = nil
                    pendingZipStripSingleFolderPrefix = false
                },
                onCreate: { name in
                    defer {
                        pendingZipAssetIDs.removeAll()
                        pendingZipInsertAfterAssetID = nil
                        pendingZipStripSingleFolderPrefix = false
                    }
                    guard let currentProject = getCurrentProject() else { return }
                    projectManager.createZipAsset(
                        named: name,
                        fromAssetIDs: pendingZipAssetIDs,
                        insertAfterAssetID: pendingZipInsertAfterAssetID,
                        stripSingleFolderPrefix: pendingZipStripSingleFolderPrefix,
                        in: currentProject,
                        in: client
                    )
                }
            )
        )
        // NEU (Wunsch: aussagekräftige Warnung statt bloßem Fehlerton):
        // Zeigt den konkreten Grund an, wenn ein Pack-/Entpackvorgang
        // fehlschlägt (siehe `ProjectManager.zipErrorMessage`). Der Text
        // kommt fertig formatiert aus `ZipArchiveError` – also inkl.
        // Unterscheidung zwischen "beschädigt", "verschlüsselt" und
        // "nicht unterstütztes Kompressionsverfahren" sowie einer
        // Handlungsempfehlung.
        .modifier(AssetImportFeedbackModifier(projectID: project.id))
        .modifier(
            ZipErrorAlertModifier(
                message: projectManager.zipErrorMessage,
                clear: { projectManager.zipErrorMessage = nil }
            )
        )
        // ENTFERNT (Inline-Umbenennen): Der frühere "Projekt umbenennen"-Alert
        // ist entfallen – der Name in der Kopfzeile wird jetzt direkt
        // bearbeitet (siehe `InlineRenameText` dort). Die dahinterliegende
        // `projectManager.renameProject`-Funktion bleibt dieselbe und benennt
        // weiterhin sowohl den DB-Eintrag als auch den Projektordner (inkl.
        // der darin liegenden Premiere-Pro-Projektdatei) konsistent um.
        // NEU (Stammdateien-Feature, Abschnitt 5.4c): Ordner entstehen jetzt
        // ausschließlich über "Gruppieren" (Mehrfachauswahl per Shift/Cmd +
        // Kontextmenü, siehe `groupSelectedMasterItems`), der separate
        // "Neuer Stammordner"-Button/Alert entfällt daher (Abschnitt 5 des
        // Umsetzungsplans, Punkt 5) – exakt dasselbe Prinzip wie bei
        // normalen Assets, die ebenfalls keinen eigenen "Ordner erstellen"-
        // Knopf haben.
        // ENTFERNT (Inline-Umbenennen): Der frühere "Ordner umbenennen"-Alert
        // ist entfallen – der Ordnername wird jetzt direkt in der Kachel
        // bearbeitet (siehe `MasterAssetItemView.folderTileContent`).
        // NEU (Stammdateien-Feature, Abschnitt 5.4c): Muss EXPLIZIT
        // klarstellen, dass nur die Referenzen entfernt werden – sonst
        // Verwechslungsgefahr mit "Ordner löschen" bei normalen Assets
        // (dort werden echte Dateien gelöscht).
        .modifier(
            DestructiveConfirmationModifier(
                title: "Stammordner löschen?",
                message: "Es werden nur die Verknüpfungen in diesem Stammordner entfernt. Die Originaldateien bleiben unverändert in ihren jeweiligen Projekten erhalten.",
                confirmTitle: "Löschen",
                isPresented: $showingDeleteMasterFolderConfirm,
                onCancel: {
                    masterFolderToDelete = nil
                },
                onConfirm: {
                    if let folder = masterFolderToDelete {
                        projectManager.deleteMasterAssetFolder(folderID: folder.id, client: client)
                    }
                    masterFolderToDelete = nil
                }
            )
        )
        // NEU (Einstellungen-Ausbau): Rückfrage vor dem Löschen der
        // Asset-Auswahl per ⌘⌫ – nur aktiv, wenn sie in den Einstellungen
        // eingeschaltet wurde (siehe `GeneralSettings.warnBeforeDeletingAssets`).
        // Standardmäßig aus, weil eine Datei jederzeit wieder in den
        // Projektordner gezogen werden kann.
        //
        // WICHTIG: Der Hinweis bleibt bewusst allgemein („aus der Liste
        // entfernt") und verspricht nicht, dass die Datei auf der Festplatte
        // erhalten bleibt. Grund: Löscht man eine Datei, die nur noch hier
        // bekannt war, ist sie beim nächsten Ordnerabgleich tatsächlich
        // weg – eine Zusage in die eine oder andere Richtung wäre je nach
        // Fall falsch.
    }

    /// Schluss der Modifier-Kette.
    private func applyMainColumnTail<V: View>(to view: V) -> some View {
        view
        .modifier(
            DestructiveConfirmationModifier(
                title: "Auswahl entfernen?",
                message: "Die ausgewählten Einträge werden aus der Projektliste entfernt. Dieser Schritt lässt sich nicht rückgängig machen.",
                confirmTitle: "Entfernen",
                isPresented: $assetDeletionPendingConfirmation,
                onCancel: {},
                onConfirm: {
                    deleteCurrentAssetSelection()
                }
            )
        )
    }

    // MARK: - Stammdateien-Bereich (Abschnitt 5 des Feature-Plans)

    /// NEU (Abschnitt 5.1): Zeigt den kompletten, clientweiten Stammasset-
    /// Baum (`currentClient.masterAssetItems`) UNVERÄNDERT in jedem Projekt
    /// dieses Kunden an – nur die Frage "ist dieses Asset schon Teil VON
    /// DIESEM Projekt" (siehe `MasterAssetItemView.originProjectID`) hängt
    /// vom aktuell geöffneten Projekt ab.
    ///
    /// GEÄNDERT (Umsetzungsplan Punkt 5): Die vorher umschließende
    /// `ScrollView` mit `frame(maxHeight: 180)` entfällt komplett – das
    /// `FlowLayout` wird jetzt direkt (ohne eigene Höhenbegrenzung) im
    /// VStack platziert und nimmt automatisch genau so viele Zeilen/Höhe
    /// ein wie nötig; darunter folgen weiterhin `Divider()` und
    /// `assetScrollSection` (siehe `body` oben), die den Rest füllt und
    /// eigenständig scrollt. Der "+"-Knopf samt zugehörigem Alert
    /// entfällt ebenfalls (Punkt 5) – Stammordner entstehen jetzt
    /// ausschließlich über "Gruppieren", exakt wie bei normalen Assets.
    @ViewBuilder
    private var masterAssetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                //Image(systemName: "diamond.fill")
                //    .font(.system(size: 11))
                //    .foregroundStyle(Color.masterAssetTurquoise)
                //Text("Stammdateien")
                //    .font(.appFont(size: 13, weight: .semibold))
                //    .foregroundStyle(.secondary)
                //Spacer()
            }

            // BUGFIX (Sektion füllte greedy die halbe Fensterhöhe): War
            // vorher ein ZStack, in dem `ClickCatcherView` als GLEICH-
            // BERECHTIGTES Geschwister neben dem FlowLayout lag (Begründung
            // fürs "hinter dem FlowLayout liegen" siehe weiterhin
            // `assetScrollSection`). Das Problem dabei: `ClickCatcherView`
            // ist ein reines `NSViewRepresentable` OHNE eigene
            // `intrinsicContentSize` – ohne eine von außen gemessene/
            // gedeckelte Höhe (wie bei `assetScrollSection` über das per
            // `GeometryReader` ermittelte `scrollViewportHeight`, siehe
            // dort) nimmt es sich einfach JEDE Höhe, die das umgebende
            // `VStack` anbietet. Der ZStack sized sich am größten Kind –
            // dadurch wurde plötzlich NICHT mehr das FlowLayout, sondern
            // die Klickfläche höhenbestimmend, und `masterAssetSection`
            // wuchs unkontrolliert (geteilt mit der ebenfalls greedy
            // `ScrollView` aus `assetScrollSection` ca. 50/50 auf,
            // unabhängig von der Anzahl der Stammassets).
            //
            // FIX: `ClickCatcherView` liegt als `.background(...)` AUF dem
            // FlowLayout statt als frei bemessenes Geschwister daneben –
            // als Hintergrund übernimmt es automatisch exakt die vom
            // FlowLayout tatsächlich berechnete Größe (siehe
            // `FlowLayout.sizeThatFits`), kann sie also nicht mehr selbst
            // aufblähen.
            //
            // BUGFIX (Stammordner-Chevron reagierte nicht auf Klicks):
            // Genau diese exakte Deckungsgleichheit war das Problem – der
            // freistehende Chevron eines Ordners (siehe `folderTile`) liegt
            // bewusst AUSSERHALB der per `.multiFileDrag(...)` überlagerten
            // Fläche jeder einzelnen Kachel, damit sein eigener Klick
            // erkannt wird. Weil `ClickCatcherView` als `.background()`
            // aber GENAU dieselbe Fläche wie das gesamte FlowLayout (inkl.
            // aller Chevrons) einnahm, gewann dort mangels einer
            // konkurrierenden NSView die `ClickCatcherView` jeden Hit-Test
            // und fing den Klick ab, bevor er den Chevron erreichte.
            //
            // Lösung: `ClickCatcherView` bleibt als GESCHWISTER hinter dem
            // FlowLayout (wie ursprünglich, wie auch in
            // `assetScrollSection`), bekommt ihre Größe aber jetzt explizit
            // über einen `GeometryReader` auf dem FlowLayout selbst
            // gemessen (`masterFlowLayoutSize`) statt implizit über
            // `.background()` übernommen. Das Ergebnis ist bis auf einen
            // entscheidenden Unterschied identisch: Beide liegen als echte,
            // separate Geschwister in derselben ZStack – wodurch AppKit
            // sie bei sich exakt überlappenden Chevron-Bereichen wieder
            // korrekt gegeneinander hit-testen kann, statt dass die
            // Hintergrund-Zuordnung sie künstlich verschmilzt.
            ZStack(alignment: .topLeading) {
                ClickCatcherView {
                    selectedMasterItemIDs.removeAll()
                }
                .frame(width: masterFlowLayoutSize.width, height: masterFlowLayoutSize.height)

                FlowLayout(spacing: 12) {
                    renderMasterAssetViews(items: displayedMasterAssetItems)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { masterFlowLayoutSize = proxy.size }
                            .onChange(of: proxy.size) { _, newSize in
                                masterFlowLayoutSize = newSize
                            }
                    }
                )
            }
        }
        .padding(.horizontal, assetHoverInset)
        // NEU (Stammdateien-Feature, Drag & Drop "rein" aus den normalen
        // Assets): Läuft über denselben `.dropDestination(for: URL.self)`-
        // Mechanismus wie der bereits bestehende externe Finder-Drop auf
        // `assetScrollSection` (siehe dort) – funktioniert dafür genauso
        // für einen INTERNEN Drag innerhalb der App, weil `.multiFileDrag(
        // ...)` (siehe MultiFileDragHelper.swift) echte Datei-URLs auf die
        // Drag-Session legt (nötig, damit sich Assets auch in den Finder
        // ziehen lassen) – ein SwiftUI-`dropDestination` unterscheidet
        // dabei nicht, ob die Drag-Session inner- oder außerhalb der App
        // gestartet wurde. Bewusst auf der GESAMTEN Sektion (inkl. Header-
        // Zeile) statt nur auf dem `FlowLayout`, damit die Zielfläche auch
        // bei nur einem einzigen (kleinen) Stammasset großzügig genug zum
        // Treffen bleibt.
        .dropDestination(for: URL.self) { urls, _ in
            handleAssetsDroppedOntoMasterSection(urls)
            return true
        } isTargeted: { targeted in
            isTargetedForMasterSectionDrop = targeted
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isTargetedForMasterSectionDrop ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .animation(.easeOut(duration: 0.12), value: isTargetedForMasterSectionDrop)
    }

    /// NEU (Ein-/Ausklappen von Stammordnern): Rekursives Gegenstück zu
    /// `renderAssetViews(assets:currentProject:...)`, aber für den
    /// Stammasset-Baum. Aus der vorher flachen `ForEach` direkt in
    /// `masterAssetSection` ausgelagert, damit ein aufgeklappter Ordner
    /// (`folder.isExpanded ?? true`) seine Kinder rekursiv direkt im
    /// selben `FlowLayout` anhängen kann – exakt dasselbe "flach ins
    /// FlowLayout einfügen statt eingerückt" Prinzip wie bei normalen
    /// Assets (siehe dort).
    ///
    /// `items` ist bewusst ein Parameter (nicht global `displayedMasterAssetItems`):
    /// Auf oberster Ebene ist das die gefilterte Top-Level-Liste, bei
    /// rekursiven Aufrufen für die Kinder eines Ordners dagegen
    /// `folder.items` – Mehrfachauswahl/Umsortieren (`getURLsForSelectedMasterItems`/
    /// `handleMasterItemClick`) sollen dabei wie bei normalen Assets immer
    /// nur innerhalb derselben Geschwister-Ebene wirken, nicht über den
    /// gesamten (evtl. verschachtelten) Baum hinweg.
    @ViewBuilder
    private func renderMasterAssetViews(items: [MasterAssetItem]) -> some View {
        ForEach(items) { item in
            Group {
                MasterAssetItemView(
                    item: item,
                    client: currentClient,
                    originProjectID: project.id,
                    // Über die bereits vorhandenen
                    // `urlsForMasterItem`/`getURLsForSelectedMasterItems`-
                    // Helfer aufgelöst – analog zu
                    // `resolvedAssetURL(for:)`/`dragURLs` bei normalen
                    // Assets fällt `currentURL` bei einem (leeren
                    // Ordner-)Item ohne jede aufgelöste URL auf einen
                    // Platzhalter-Pfad zurück, damit
                    // `MasterAssetItemView.currentURL` (NICHT optional)
                    // immer einen Wert bekommt.
                    currentURL: urlsForMasterItem(item).first
                        ?? URL(fileURLWithPath: "/__leerer_stammordner__"),
                    selectedURLs: {
                        getURLsForSelectedMasterItems(
                            clicked: item,
                            allItems: items
                        )
                    },
                    isSelected: selectedMasterItemIDs.contains(item.id),
                    selectedCount: selectedMasterItemIDs.count,
                    isDragging: draggingMasterItemIDs.contains(item.id),
                    // NEU (Mehrfach-Umbenennen): Anzahl der markierten
                    // Stammasset-Kacheln (der Eintrag selbst prüft zusätzlich,
                    // ob DIESE Kachel Teil der Auswahl ist).
                    multiRenameCount: selectedMasterItemIDs.count,
                    onMultiRename: {
                        startMultiRename(entries: masterItemRenameEntries())
                    },
                    onClick: {
                        handleMasterItemClick(item: item, allItems: items)
                        // NEU (Ein-/Ausklappen von Stammordnern): Ein Klick
                        // auf die Ordner-Kachel selbst (nicht nur auf das
                        // Chevron) klappt sie jetzt genauso ein/aus – 1:1
                        // dasselbe Muster wie bei normalen `ProjectAsset`-
                        // Ordnern (siehe `renderAssetViews`). Während einer
                        // aktiven Type-to-Search wird das unterdrückt, damit
                        // ein Klick auf ein Suchergebnis nicht versehentlich
                        // den echten, gespeicherten Zustand verändert.
                        //
                        // BUGFIX (Ordner-Stammassets nicht aufklappbar):
                        // Vorher galt das nur für virtuelle `.folder`-Items.
                        // Eine `.reference`, die auf ein echtes `ProjectAsset`
                        // mit `type == .folder` zeigt, brauchte dieselbe
                        // Klapp-Logik – siehe `toggleExpandIfApplicable`.
                        toggleExpandIfApplicable(for: item)
                    },
                    onOpenReference: { asset, originProjectName in
                        openMasterAssetReference(asset, originProjectName: originProjectName)
                    },
                    onMoveReferenceIntoProject: { assetID in
                        projectManager.moveMasterAssetIntoProject(assetID: assetID, targetProject: project, client: client)
                    },
                    onCopyReferenceIntoProject: { assetID in
                        projectManager.copyMasterAssetIntoProject(assetID: assetID, targetProject: project, client: client)
                    },
                    // Einheitlich über `handleMasterItemDelete` statt
                    // direkt `removeAssetFromMasterAssets` – berücksichtigt
                    // dadurch automatisch eine eventuell aktive
                    // Mehrfachauswahl (löscht dann die GESAMTE Auswahl statt
                    // nur dieser einen Referenz). Der übergebene
                    // `assetID`-Parameter ist hier redundant (bereits in
                    // `item` enthalten) und wird bewusst ignoriert.
                    onRemoveReference: { _ in
                        handleMasterItemDelete(item)
                    },
                    // NEU (Inline-Umbenennen): siehe `folderTileContent`.
                    renamingFolderID: $renamingMasterFolderID,
                    onRenameFolder: { folder, newName in
                        commitMasterFolderRename(folder, newName: newName)
                    },
                    onMoveFolderIntoProject: { folderID in
                        projectManager.moveMasterAssetFolderIntoProject(folderID: folderID, targetProject: project, client: client)
                    },
                    onCopyFolderIntoProject: { folderID in
                        projectManager.copyMasterAssetFolderIntoProject(folderID: folderID, targetProject: project, client: client)
                    },
                    // Gleiches Prinzip wie `onRemoveReference` oben – bei
                    // aktiver Mehrfachauswahl wird die gesamte Auswahl ohne
                    // Bestätigung gelöscht, bei einer einzelnen
                    // Ordner-Kachel setzt `handleMasterItemDelete`
                    // stattdessen weiterhin nur `masterFolderToDelete`/
                    // `showingDeleteMasterFolderConfirm` (bestehender
                    // Bestätigungsdialog bleibt für den Einzelfall
                    // erhalten).
                    onDeleteFolder: { _ in
                        handleMasterItemDelete(item)
                    },
                    // NEU (Ein-/Ausklappen von Stammordnern): Vom Chevron
                    // UND (siehe `onClick` oben) von einem Klick auf die
                    // gesamte Kachel ausgelöst. Während einer aktiven
                    // Type-to-Search wird das unterdrückt – gleicher Grund
                    // wie bei `onClick` oben.
                    onToggleExpand: {
                        toggleExpandIfApplicable(for: item)
                    },
                    // Immer gesetzt – "Gruppieren" erscheint im Kontextmenü
                    // ohnehin automatisch nur bei `selectedCount > 1` (siehe
                    // `MultiFileDragHelper`/`MasterAssetItemView`-
                    // Kommentar), exakt gleiches Muster wie `onGroup` bei
                    // normalen Assets.
                    onGroup: {
                        groupSelectedMasterItems()
                    },
                    // Nur für Ordner-Kacheln tatsächlich wirksam –
                    // `referenceTile` reicht `onUngroup` ohnehin nicht
                    // weiter (siehe dort).
                    onUngroup: {
                        if case .folder(let folder) = item {
                            ungroupMasterFolder(folder)
                        }
                    },
                    // Exakt dasselbe Muster wie `draggingAssetIDs` bei
                    // normalen Assets (siehe `renderAssetViews`).
                    onDragStateChanged: { isDragging in
                        if isDragging {
                            if selectedMasterItemIDs.contains(item.id) {
                                draggingMasterItemIDs = selectedMasterItemIDs.asSet
                            } else {
                                draggingMasterItemIDs = [item.id]
                            }
                        } else {
                            draggingMasterItemIDs.removeAll()
                        }
                    },
                    isReorderDragActive: !draggingMasterItemIDs.isEmpty,
                    allowsReorderTarget: !draggingMasterItemIDs.contains(item.id),
                    // Der Hover-Zustand selbst wird bereits lokal in
                    // `MasterAssetItemView` (`reorderHoverEdge`) verwaltet
                    // (siehe dort) – hier auf Sektions-Ebene wird kein
                    // zusätzlicher externer Zustand benötigt.
                    onReorderHover: { _ in },
                    onReorderHoverEnd: {},
                    onReorderCommit: { edge in
                        guard !draggingMasterItemIDs.isEmpty else { return }
                        if edge == .into, case .folder(let folder) = item {
                            projectManager.moveMasterAssetItems(
                                itemIDs: draggingMasterItemIDs,
                                intoFolderID: folder.id,
                                client: client
                            )
                        } else if edge != .into {
                            projectManager.moveMasterAssetItems(
                                itemIDs: draggingMasterItemIDs,
                                targetItemID: item.id,
                                edge: edge,
                                client: client
                            )
                        }
                        draggingMasterItemIDs.removeAll()
                    }
                )

                // NEU (Ein-/Ausklappen von Stammordnern): Bei einem
                // aufgeklappten Ordner (`isExpanded ?? true`) werden seine
                // Kinder rekursiv direkt HIER im selben `FlowLayout`
                // angehängt – flach, nicht eingerückt, exakt dasselbe
                // Prinzip wie bei normalen `ProjectAsset`-Ordnern (siehe
                // `renderAssetViews`).
                if case .folder(let folder) = item, folder.isExpanded ?? true {
                    AnyView(renderMasterAssetViews(items: folder.items))
                }

                // BUGFIX (Ordner-Stammassets zeigen jetzt ihren Inhalt):
                // Analog zum virtuellen Ordner oben, aber für eine
                // `.reference`, die auf ein ECHTES `ProjectAsset` mit
                // `type == .folder` zeigt. Dessen `children` gehören nicht
                // zum `masterAssetItems`-Baum (nur der Ordner selbst ist
                // dort als Referenz eingetragen), werden hier also direkt
                // aus dem `ProjectAsset`-Baum des Ursprungsprojekts
                // gespiegelt – flach ins selbe `FlowLayout` eingehängt,
                // exakt wie bei `folder.items` oben.
                if case .reference(let reference) = item,
                   let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient),
                   resolved.type == .folder,
                   resolved.isExpanded ?? true,
                   let originProject = currentClient.projects.first(where: { $0.id == reference.projectId }) {
                    AnyView(renderNestedFolderAssetViews(
                        resolved.children ?? [],
                        originProject: originProject,
                        originProjectName: originProject.name
                    ))
                }
            }
        }
    }

    /// NEU (Bugfix: Ordner-Stammassets zeigen jetzt ihren Inhalt): Einheitliche
    /// Klapp-Logik für `renderMasterAssetViews`s `onClick`/`onToggleExpand` –
    /// vorher nur für virtuelle `.folder`-Items (`MasterAssetFolder`)
    /// vorhanden. Eine `.reference`, die auf ein ECHTES `ProjectAsset` mit
    /// `type == .folder` zeigt, braucht denselben Effekt, aber über einen
    /// ANDEREN Model-Aufruf: Es gibt keinen eigenen "ist dieser
    /// Ordner-Stammasset aufgeklappt"-Zustand – stattdessen wird direkt
    /// `ProjectAsset.isExpanded` DESSELBEN Ordners im Ursprungsprojekt
    /// umgeschaltet (`ProjectManager.toggleFolderExpanded`), exakt derselbe
    /// Zustand, der auch im normalen Asset-Baum jenes Projekts für diesen
    /// Ordner gilt. Während einer aktiven Type-to-Search unterdrückt,
    /// gleicher Grund wie beim virtuellen Ordner.
    private func toggleExpandIfApplicable(for item: MasterAssetItem) {
        guard assetSearchQuery.isEmpty else { return }
        switch item {
        case .folder(let folder):
            projectManager.toggleMasterAssetFolderExpanded(folderID: folder.id, client: client)
        case .reference(let reference):
            guard let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient),
                  resolved.type == .folder,
                  let originProject = currentClient.projects.first(where: { $0.id == reference.projectId })
            else { return }
            projectManager.toggleFolderExpanded(folderID: reference.assetId, in: originProject, in: client)
        }
    }

    /// GEÄNDERT (Türkis-Kinder mit voller Asset-Funktionalität): Rekursives
    /// Pendant zu `renderMasterAssetViews`, aber für den ECHTEN
    /// `ProjectAsset`-Baum innerhalb eines Ordners, der als Stammasset
    /// referenziert wurde. Wird ausschließlich für den INHALT eines solchen
    /// Ordners aufgerufen (siehe oben), nicht für den Ordner selbst – der
    /// bleibt weiterhin eine ganz normale `.reference`-Kachel
    /// (`MasterAssetItemView.referenceTile`).
    ///
    /// GEÄNDERT: Rendert jetzt dieselbe `AssetItemView` wie normale Assets
    /// (`renderAssetViews`), nur mit `accentTint: .masterAssetTurquoise`
    /// erzwungen – dadurch bekommen diese Kinder exakt dieselbe Optik/
    /// Hover-Lift/Kontextmenü/QuickLook/natives Drag & Drop (inkl. Rausziehen
    /// in den Finder bzw. z.B. Premiere Pro) wie ein normales Asset, nur in
    /// Türkis statt der normalen Auswahlfarbe (siehe `AssetItemView.
    /// borderColor`/`selectionFillColor`). Diese Kinder sind weiterhin keine
    /// eigenen `MasterAssetItem`s im clientweiten Baum (nur der Ordner selbst
    /// ist dort referenziert), sondern werden direkt aus dem
    /// `ProjectAsset`-Baum des Ursprungsprojekts gespiegelt – jede Mutation
    /// (Umbenennen, Löschen, Gruppieren, Umsortieren, Stammasset-Toggle, …)
    /// greift deshalb direkt auf `originProject` statt auf `project` (das
    /// gerade GEÖFFNETE Projekt) zu, siehe die einzelnen Callbacks unten.
    @ViewBuilder
    private func renderNestedFolderAssetViews(
        _ assets: [ProjectAsset],
        originProject: Project,
        originProjectName: String
    ) -> some View {
        ForEach(assets) { asset in
            Group {
                AssetItemView(
                    asset: asset,
                    assetURL: nestedMasterAssetURL(for: asset, originProjectName: originProjectName),
                    isSelected: selectedNestedMasterAssetIDs.contains(asset.id),
                    selectedCount: selectedNestedMasterAssetIDs.count,
                    dragURLs: {
                        getURLsForSelectedNestedMasterAssets(
                            clicked: asset,
                            allAssets: assets,
                            originProjectName: originProjectName
                        )
                    },
                    isDragging: draggingNestedMasterAssetIDs.contains(asset.id),
                    // Keine geerbte Elternordner-Pastelltönung hier – die
                    // erzwungene Türkis-Akzentfarbe (`accentTint` unten)
                    // ersetzt Auswahl-/Rahmenfarbe ohnehin vollständig.
                    backgroundTint: nil,
                    onClick: {
                        handleNestedMasterAssetClick(asset: asset, allAssets: assets)
                        // Klick auf die Kachel selbst klappt Ordner
                        // genauso ein/aus wie bei normalen Assets (siehe
                        // `renderAssetViews`), während einer aktiven
                        // Type-to-Search-Suche unterdrückt.
                        if asset.type == .folder, assetSearchQuery.isEmpty {
                            projectManager.toggleFolderExpanded(folderID: asset.id, in: originProject, in: client)
                        }
                    },
                    onDoubleClick: {
                        if !selectedNestedMasterAssetIDs.contains(asset.id) {
                            selectedNestedMasterAssetIDs = OrderedSelection([asset.id])
                        }
                        // Ordner klappen bereits bei jedem Klick auf (s.o.);
                        // Doppelklick öffnet nur Nicht-Ordner, exakt wie bei
                        // normalen Assets.
                        if asset.type != .folder {
                            openMasterAssetReference(asset, originProjectName: originProjectName)
                        }
                    },
                    // NEU (Inline-Umbenennen): siehe `AssetItemView` – der
                    // Ursprungsordner wird hier festgehalten, damit der neue
                    // Titel im RICHTIGEN Projekt gespeichert wird.
                    renamingAssetID: $renamingAssetID,
                    onRename: { newTitle in
                        commitAssetRename(asset, newTitle: newTitle, originProject: originProject)
                    },
                    onDelete: {
                        handleNestedMasterAssetDelete(asset, originProject: originProject)
                    },
                    // NEU (Mehrfach-Umbenennen): derselbe Eintrag wie bei
                    // normalen Assets, nur mit den Ursprungsprojekten der
                    // markierten Kinder.
                    extraMenuItems: nestedMultiRenameMenuItems(for: asset),
                    onToggleExpand: {
                        guard assetSearchQuery.isEmpty else { return }
                        projectManager.toggleFolderExpanded(folderID: asset.id, in: originProject, in: client)
                    },
                    onUngroup: {
                        guard asset.type == .folder else { return }
                        projectManager.ungroupFolder(folderID: asset.id, in: originProject, in: client)
                    },
                    onGroup: {
                        groupSelectedNestedMasterAssets(allAssets: assets, originProject: originProject)
                    },
                    onSortByName: {
                        projectManager.sortFolderChildren(folderID: asset.id, by: .name, in: originProject, in: client)
                    },
                    onSortByDate: {
                        projectManager.sortFolderChildren(folderID: asset.id, by: .dateAdded, in: originProject, in: client)
                    },
                    // NEU: Ein Kind eines Ordner-Stammassets lässt sich
                    // zusätzlich auch für sich genommen als eigenes,
                    // eigenständiges Top-Level-Stammasset anpinnen – exakt
                    // dieselbe Umschaltung wie bei einem normalen Asset
                    // (`renderAssetViews`), nur mit `originProject` statt
                    // `project` als Ursprung.
                    onAddToMasterAsset: projectManager.isMasterAsset(asset.id, in: currentClient) ? nil : {
                        projectManager.addAssetToMasterAssets(assetID: asset.id, project: originProject, client: client)
                    },
                    onRemoveFromMasterAsset: projectManager.isMasterAsset(asset.id, in: currentClient) ? {
                        projectManager.removeAssetFromMasterAssets(assetID: asset.id, client: client)
                    } : nil,
                    onDragStateChanged: { isDragging in
                        if isDragging {
                            if selectedNestedMasterAssetIDs.contains(asset.id) {
                                draggingNestedMasterAssetIDs = selectedNestedMasterAssetIDs.asSet
                            } else {
                                draggingNestedMasterAssetIDs = [asset.id]
                            }
                        } else {
                            draggingNestedMasterAssetIDs.removeAll()
                        }
                    },
                    isReorderDragActive: !draggingNestedMasterAssetIDs.isEmpty,
                    allowsReorderTarget: !draggingNestedMasterAssetIDs.contains(asset.id),
                    onReorderCommit: { edge in
                        guard !draggingNestedMasterAssetIDs.isEmpty else { return }
                        if edge == .into, asset.type == .folder {
                            projectManager.moveAssets(
                                assetIDs: draggingNestedMasterAssetIDs,
                                intoFolderID: asset.id,
                                in: originProject,
                                in: client
                            )
                            if !(asset.isExpanded ?? true) {
                                projectManager.toggleFolderExpanded(folderID: asset.id, in: originProject, in: client)
                            }
                        } else if edge != .into {
                            projectManager.moveAssets(
                                assetIDs: draggingNestedMasterAssetIDs,
                                targetAssetID: asset.id,
                                edge: edge,
                                in: originProject,
                                in: client
                            )
                        }
                        draggingNestedMasterAssetIDs.removeAll()
                    },
                    onExternalDrop: { urls, edge in
                        guard !urls.isEmpty else { return }
                        if edge == .into, asset.type == .folder {
                            projectManager.insertExternalAssets(
                                urls: urls,
                                target: .insideFolder(folderID: asset.id),
                                in: originProject,
                                in: client
                            )
                            if !(asset.isExpanded ?? true) {
                                projectManager.toggleFolderExpanded(folderID: asset.id, in: originProject, in: client)
                            }
                        } else if edge != .into {
                            projectManager.insertExternalAssets(
                                urls: urls,
                                target: .beside(assetID: asset.id, edge: edge),
                                in: originProject,
                                in: client
                            )
                        }
                    },
                    accentTint: .masterAssetTurquoise,
                    // NEU (Asset per Drag & Drop in ein anderes Projekt
                    // verschieben): WICHTIG – `originProject` als Quelle,
                    // NICHT `project`. Der Inhalt eines Ordner-Stammassets
                    // liegt physisch weiterhin in seinem Ursprungsprojekt,
                    // das nicht zwangsläufig das gerade geöffnete ist
                    // (gleiche Unterscheidung wie bei allen anderen
                    // Callbacks hier).
                    draggedAssetReference: {
                        DraggedAssetReference(
                            assetIDs: draggedNestedMasterAssetIDs(clicked: asset, allAssets: assets),
                            sourceProjectID: originProject.id,
                            clientID: client.id
                        )
                    }
                )

                // BUGFIX (Compiler: "opaque type in terms of itself"):
                // Rekursive `@ViewBuilder`-Funktionen können ihren eigenen
                // `some View`-Rückgabetyp nicht aus sich selbst ableiten –
                // exakt dasselbe Problem wie bei `renderMasterAssetViews`
                // (siehe dort, `AnyView(renderMasterAssetViews(...))`).
                // Gleicher Fix hier: rekursiver Aufruf in `AnyView` gekapselt.
                if asset.type == .folder, asset.isExpanded ?? true, let children = asset.children {
                    AnyView(renderNestedFolderAssetViews(
                        children,
                        originProject: originProject,
                        originProjectName: originProjectName
                    ))
                }
            }
        }
    }

    /// NEU: Analog zu `getURLForAsset(_:)`, aber für ein Stammasset, dessen
    /// Ursprungsprojekt NICHT zwangsläufig das aktuell geöffnete Projekt
    /// ist – `originProjectName` kommt daher von außen (aufgelöst über
    /// `MasterAssetReference.projectId`), statt wie dort implizit
    /// `currentProjectName` zu verwenden.
    private func masterAssetFileURL(for asset: ProjectAsset, originProjectName: String) -> URL? {
        guard asset.type != .folder else { return nil }
        if asset.type == .link {
            var urlString = asset.pathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlString.lowercased().hasPrefix("http://") && !urlString.lowercased().hasPrefix("https://") {
                urlString = "https://" + urlString
            }
            return URL(string: urlString)
        }
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        return overallURL
            .appendingPathComponent(currentClient.name, isDirectory: true)
            .appendingPathComponent(originProjectName, isDirectory: true)
            .appendingPathComponent(asset.pathOrURL)
    }

    /// NEU: Öffnet ein Stammasset per Doppelklick – identisches Verhalten
    /// zu `openAsset(_:)` bei normalen Assets, nur mit dem Ursprungsprojekt
    /// statt `currentProjectName` als Pfad-Basis. Für Ordner-Referenzen wird
    /// (analog zu `primaryPreviewURL`) die erste enthaltene Datei geöffnet.
    private func openMasterAssetReference(_ asset: ProjectAsset, originProjectName: String) {
        if asset.type == .folder {
            guard let firstChild = asset.children?.first(where: { $0.type != .folder }) else { return }
            openMasterAssetReference(firstChild, originProjectName: originProjectName)
            return
        }
        guard let url = masterAssetFileURL(for: asset, originProjectName: originProjectName) else { return }
        ExternalOpener.open(url)
    }

    // ENTFERNT (Umsetzungsplan Punkt 5): `revealMasterAssetInFinder` ist
    // seit der Umstellung von `MasterAssetItemView` auf `.multiFileDrag(...)`
    // (Punkt 3) toter Code – "Im Finder anzeigen" bietet `.multiFileDrag(...)`
    // jetzt bereits generisch über `currentURL`/`selectedURLs` an, siehe
    // Kommentar an `MasterAssetItemView.onRevealReferenceInFinder` (entfernt)
    // weiter unten in dieser Datei.

    /// NEU: `ProjectAsset.allNestedFileURLs` löst Pfade relativ zum eigenen
    /// (via `resolvedURL`, also fest auf `pathOrURL` als absoluten Pfad
    /// bezogenen) Kontext auf und eignet sich deshalb NICHT direkt für
    /// Stammassets mit fremdem Ursprungsprojekt – dieser kleine rekursive
    /// Helfer baut stattdessen jede URL über `masterAssetFileURL(for:originProjectName:)` auf.
    private func resolveNestedURLs(_ asset: ProjectAsset, originProjectName: String) -> [URL] {
        if asset.type != .folder {
            return masterAssetFileURL(for: asset, originProjectName: originProjectName).map { [$0] } ?? []
        }
        return (asset.children ?? []).flatMap { resolveNestedURLs($0, originProjectName: originProjectName) }
    }

    // NEU (Dokumenten-Viewer): Eigene kleine Properties halten den
    // Typprüfungs-Kontext der großen `assetScrollSection` klein.
    @ViewBuilder
    private var documentViewerCanvasLayer: some View {
        DocumentViewerCanvasHost(workspace: documentViewers)
    }

    @ViewBuilder
    private var documentViewerDropLayer: some View {
        DocumentViewerDropZone(
            resolveReference: { reference in
                MainActor.assumeIsolated {
                    DocumentViewerReferenceResolution.fileURLs(
                        for: reference,
                        projectManager: projectManager
                    )
                }
            },
            onDropURLs: { urls in
                MainActor.assumeIsolated {
                    documentViewers.addViewers(for: urls)
                }
            }
        )
        .padding(.horizontal, assetHoverInset)
    }

    // AUSGELAGERT (Fix für "unable to type-check this expression in
    // reasonable time"): War vorher der komplette Inhalt des `ZStack`, das
    // ScrollView + FlowLayout + PhotoTossOverlay zusammenhält, inklusive
    // seiner sehr langen Modifier-Kette (`.background`, `.overlay`,
    // `.animation`, `.quickLookPreview`, `.coordinateSpace`,
    // `.onPreferenceChange` x2, `.zIndex`, …). Diese Kombination aus tiefer
    // View-Verschachtelung UND vielen Modifiern in einem einzigen Ausdruck
    // ist der wahrscheinlichste Haupttreiber des Timeouts (die exakte
    // Zeile aus der Fehlermeldung – die `FlowLayout`-Zeile – lag genau in
    // der Mitte davon). Eigene Property mit explizitem `some View`
    // begrenzt die Inferenz auf genau diesen Abschnitt.
    @ViewBuilder
    private var assetScrollSection: some View {
            ZStack(alignment: .bottomLeading) {
                ScrollView(.vertical, showsIndicators: true) {
                // ZStack, damit die "Klick auf freie Fläche entmarkiert alles"-
                // Ebene HINTER dem FlowLayout liegt (statt als Wrapper darüber).
                // Wichtig: Läge der Tap-Gesture-Empfänger stattdessen auf einem
                // Vorfahren der Assets (z.B. direkt auf der ScrollView), würde
                // ein Klick auf ein Asset trotzdem zusätzlich diesen Tap
                // auslösen (multiFileDrag() ist eine eigene AppKit-NSView mit
                // eigenem mouseDown, die SwiftUIs Gesture-Erkennung auf
                // Vorfahren-Views nicht automatisch blockiert) – die gerade
                // gesetzte Auswahl wäre sofort wieder weg. Als Geschwister-
                // Ebene HINTER den Assets bekommt die Fläche nur echte Klicks
                // auf leeren Platz.
                // NEU (Dokumenten-Viewer): Der innere ZStack bleibt der
                // unveränderte Asset-Inhalt (Klickfläche + Kacheln). Der
                // Viewer-Canvas liegt als GESCHWISTER darüber und bringt
                // seine eigene Höhe in den scrollbaren Inhalt ein, ohne
                // dass das untere Asset-Padding ihn nach unten verschiebt.
                ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ClickCatcherView {
                        selectedAssetIDs.removeAll()
                        // Auswahl aufgehoben -> "halber" Suchmodus endet ebenfalls.
                        searchSelectionActive = false
                        searchQueryAllSelected = false
                    }
                    // GEÄNDERT (Scroll-Platz unten, siehe
                    // `assetListBottomPadding`): Die Klickfläche wird um genau
                    // den unteren Scroll-Rand verkürzt. Zusammen mit dem
                    // gleich darunter angehängten Padding ergibt sich dadurch
                    // exakt die Viewport-Höhe – der zusätzliche Scroll-Platz
                    // entsteht also NUR, wenn der Inhalt ohnehin länger ist als
                    // der sichtbare Bereich. Bei wenigen Assets bleibt die
                    // Liste weiterhin nicht scrollbar (kein überflüssiger
                    // Scrollbalken).
                    .frame(
                        maxWidth: .infinity,
                        minHeight: max(0, scrollViewportHeight - assetListBottomPadding),
                        alignment: .topLeading
                    )
                    // NEU (externes Drag & Drop, Schritt 3): Vorher war NUR
                    // das Plus-Symbol (siehe `.dropDestination(...)` weiter
                    // unten an dessen Button) ein gültiges Dropziel für aus
                    // dem Finder gezogene Dateien/Links. Jetzt zusätzlich
                    // die komplette freie Fläche dieses ZStacks (inkl. dem
                    // Bereich hinter/zwischen den Asset-Karten) – deckt
                    // weiterhin nur den "ans Ende anhängen"-Fall ab
                    // (`AssetInsertionTarget.end`, siehe `handleDroppedItems`
                    // unten), ist aber nicht mehr auf das kleine Plus-Icon
                    // beschränkt. Das positionierte Einfügen "neben"/"in"
                    // ein bestimmtes Asset läuft weiterhin separat über die
                    // pro Zeile registrierten Drop-Zonen (siehe Schritt 4 /
                    // `onExternalDrop` bei `.multiFileDrag(...)` unten).
                    .dropDestination(for: URL.self) { items, _ in
                        handleDroppedItems(items)
                        return true
                    } isTargeted: { targeted in
                        isTargetedForFullAreaDrop = targeted
                    }
                    
                    assetFlow
                }
                // Schiebt den eigentlichen Inhalt wieder um `assetHoverInset`
                // nach innen, damit er trotz der breiteren ScrollView (siehe
                // reduziertes VStack-Padding unten) optisch an derselben
                // Stelle wie vorher landet. Der so entstehende Rand gehört
                // weiterhin zur ScrollView selbst und wird deshalb NICHT mehr
                // von ihr weggeclippt.
                // GEÄNDERT: Zusätzlich `assetHoverTopInset` oben drauf – das
                // Gegenstück zum negativen Top-Padding an der Aufrufstelle
                // von `assetScrollSection` (siehe `body`). Schiebt die
                // oberste Kachel-Reihe innerhalb der (jetzt etwas nach oben
                // gewachsenen) ScrollView wieder exakt an ihre alte Position
                // zurück, lässt darüber aber Platz für den Hover-Zoom übrig,
                // statt ihn an der Kante abzuschneiden.
                .padding(.horizontal, assetHoverInset)
                .padding(.top, assetHoverTopInset)
                // NEU: Zusätzlicher Scroll-Platz unter der letzten Kachel
                // (siehe `assetListBottomPadding`) – vergrößert den scrollbaren
                // Inhalt, sodass man bewusst noch etwas weiter nach unten
                // scrollen kann, statt dass die unterste Reihe am Rand klebt.
                .padding(.bottom, assetListBottomPadding)

                    // NEU (Dokumenten-Viewer): transparente Canvas-Ebene über
                    // dem Asset-Inhalt. Sie beginnt an derselben Stelle wie
                    // die Asset-Kacheln und bestimmt – wenn Viewer tiefer
                    // liegen – die zusätzliche Scrollhöhe.
                    documentViewerCanvasLayer
                        .padding(.horizontal, assetHoverInset)
                        .padding(.top, assetHoverTopInset)
                }
                // NEU (Foto-Wurf-Feature, Phase 4 – "verdeckt Assets"
                // erkennen): Misst die Position DIESES (scrollenden)
                // Inhalts relativ zur ScrollView (siehe
                // `.coordinateSpace(name: "assetScrollView")` weiter unten)
                // – bewusst als `.background` auf dem ZStack (bewegt sich
                // MIT dem Scroll-Inhalt), NICHT wie die Höhen-Messung oben
                // als `.background` auf der ScrollView selbst (die bliebe
                // fix an Ort und Stelle).
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .preference(
                                key: AssetScrollOffsetKey.self,
                                value: proxy.frame(in: .named("assetScrollView")).minY
                            )
                    }
                )
            }
            .background(
                // Misst die sichtbare Höhe der ScrollView, damit die Tap-Fläche
                // oben auch bei wenigen Assets bis zum unteren Rand reicht.
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            scrollViewportHeight = proxy.size.height
                            documentViewers.updateScrollMetrics(
                                offset: documentViewers.scrollOffset,
                                viewportHeight: proxy.size.height
                            )
                        }
                        .onChange(of: proxy.size.height) { _, newHeight in
                            scrollViewportHeight = newHeight
                            documentViewers.updateScrollMetrics(
                                offset: documentViewers.scrollOffset,
                                viewportHeight: newHeight
                            )
                        }
                }
            )
            // GEÄNDERT (Performance-Bugfix, "Ruckeln über den Foto-Thumbnails"):
            // Der Rolloff oben war eine ECHTE `.mask(...)` auf der ScrollView.
            //
            // Eine Maske zwingt das System, die KOMPLETTE ScrollView (alle
            // sichtbaren Kacheln, jede mit eigener Transform- und Schatten-
            // Ebene) in einen vollflächigen Offscreen-Puffer zu rendern und
            // diesen dann mit einem Bildschirm-großen Alpha-Verlauf über den
            // Hintergrund zu blenden. Genau darunter liegen aber die
            // animierten Foto-Kacheln (`PhotoTossOverlay`, `.zIndex(-1)`) –
            // der Blend muss also bei JEDEM Frame neu passieren, solange
            // irgendwo eine Kachel in Bewegung ist. Dazu kam: der Offscreen-
            // Puffer gilt für das ganze ScrollView-Rechteck, nicht nur für
            // den schmalen Streifen, der überhaupt geblendet wird.
            //
            // Jetzt: ein einfaches Verlaufsband in der Farbe, die jede Kachel
            // ohnehin als Hintergrund hat (`AssetTileBackdrop.color`, siehe
            // dort). Optisch identisch – die Kacheln verschwinden nach oben
            // hin in genau der Fensterhintergrundfarbe, die sie ohnehin
            // haben –, aber ohne Maske, ohne Offscreen-Puffer und nur über
            // die Höhe des Rolloffs statt über den ganzen Viewport.
            //
            // WICHTIG: Das Band liegt weiterhin VOR dem Rahmen-Overlay
            // weiter unten, damit der Drop-Rahmen nicht mit-ausgeblendet
            // wird. Und `assetTopFadeOpacity == 0` (ganz oben in der Liste)
            // hängt es komplett aus dem Baum aus – vorher war die Maske auch
            // dann aktiv und damit teuer, nur ohne sichtbare Wirkung.
            .overlay(alignment: .top) {
                AssetTopFadeBand(fade: assetTopFade, height: assetTopFadeHeight)
            }
            // NEU (externes Drag & Drop, Schritt 3): Umlaufender Rahmen um
            // die GESAMTE ScrollView, sobald ein Finder-Drag über der
            // freien Fläche hängt – dasselbe visuelle Prinzip wie der
            // bestehende Rahmen um das Plus-Symbol (`isTargetedForDrop`),
            // nur eben für die gesamte Fläche statt nur das kleine Icon.
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isTargetedForFullAreaDrop ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .animation(.easeOut(duration: 0.12), value: isTargetedForFullAreaDrop)
            // Die Vorschau wird NICHT mehr über Swifts eigenen Modifier
            // geöffnet – siehe `onChange(of: quickLookURL)` oben.
            // NEU (Rolloff oben) – ZUVERLÄSSIGE Scroll-Messung: Statt den
            // Wert aus dem `PreferenceKey` unten abzuleiten (der aus der
            // Geometrie des Scroll-INHALTS stammt und dessen Aktualisierung
            // während des Scrollens nicht garantiert ist), wird hier die
            // dafür vorgesehene API benutzt: Sie meldet den Scroll-Stand
            // direkt von der ScrollView selbst und feuert zuverlässig bei
            // jeder Positionsänderung.
            //
            // Bewusst in 10 Stufen quantisiert: Jede Zuweisung an den `@State`
            // wertet den (großen) Body dieser View neu aus. Mit Stufen passiert
            // das nur im obersten Bereich; darunter bleibt der Wert konstant 1
            // und es passiert gar nichts mehr.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // 0 = ganz oben, danach wachsend. `contentInsets` wird
                // mitgerechnet, weil der Offset bei gesetzten Rändern bereits
                // negativ startet.
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, scrolledDistance in
                // NEU (Dokumenten-Viewer): Scroll-Offset für die Platzierung
                // neuer Viewer und für das automatische Weiterscrollen
                // merken – bewusst ohne beobachtete Property, damit das
                // Scrollen nicht die gesamte View neu auswertet.
                documentViewers.updateScrollMetrics(
                    offset: scrolledDistance,
                    viewportHeight: scrollViewportHeight
                )
                let raw = min(CGFloat(1), scrolledDistance / assetTopFadeHeight)
                let stepped = (raw * 10).rounded() / 10
                // GEÄNDERT (Performance, 3. Runde): Der Wert geht jetzt in
                // `assetTopFade` (siehe dort) und wertet dadurch nur noch das
                // Verlaufsband neu aus – nicht mehr die gesamte View.
                if Double(stepped) != assetTopFade.opacity {
                    assetTopFade.opacity = Double(stepped)
                }
            }
            .onPreferenceChange(AssetScrollOffsetKey.self) { offset in
                // PERF (Ruckeln bei vollem Bildschirm, GEFUNDENE URSACHE):
                // Zuerst prüfen, ob überhaupt noch etwas zu tun ist.
                //
                // Dieser Callback feuert bei JEDER Änderung des
                // Scroll-Offsets, beim Scrollen also in jedem Frame. Das
                // frühere `if offset < -2 { assetListHasScrolled = true }`
                // sah harmlos aus, war es aber nicht: Eine Zuweisung an
                // `@State` wertet den Body auch dann neu aus, wenn der Wert
                // GLEICH bleibt – SwiftUI vergleicht hier nicht. Damit wurde
                // bei JEDEM Scroll-Frame ein kompletter Neuaufbau der
                // gesamten Asset-Fläche ausgelöst: alle sichtbaren Kacheln
                // neu gebaut, ihre AppKit-Interaktions-Ansichten
                // aktualisiert und die Zeilen erneut gepackt. Bei einem
                // vollen Bildschirm ist genau das das Ruckeln – mit
                // wenigen Kacheln fällt derselbe Aufwand nicht auf, was zu
                // der Beobachtung "nur bei vielen Assets" passt.
                //
                // Der Schalter ist eine Einbahnstraße (einmal `true`, bleibt
                // `true`) – nach dem ersten Setzen also gar nichts mehr tun.
                guard !photoToss.hasScrolled else { return }

                // Kleiner Toleranz-Puffer (statt exakt `< 0`) gegen
                // Rubber-Banding-Zittern am oberen Rand unter macOS, das
                // sonst gelegentlich bereits im Ruhezustand hauchdünn
                // negative Werte liefert.
                if offset < -2 {
                    photoToss.hasScrolled = true
                }
            }
            // NEU (Foto-Wurf-Feature, Phase 4 – Einbindung): Fix am
            // unteren Rand der SICHTBAREN ScrollView (nicht am Ende des
            // scrollbaren Gesamtinhalts – siehe Plan-Kommentar "über die
            // komplette Breite der Detail-Ansicht") positioniert, rein
            // dekorativ (`allowsHitTesting(false)`, siehe
            // `PhotoTossOverlay` selbst) und blendet sofort aus, sobald
            // `assetListHasScrolled` (siehe `.onPreferenceChange` oben)
            // signalisiert, dass echte Assets darunter geraten könnten.
            //
            // GEÄNDERT ("hinter Assets wandern"): Liegt jetzt als
            // GESCHWISTER der ScrollView im umschließenden `ZStack` (siehe
            // dessen Öffnung oben) statt als `.overlay(...)` DARAUF – nur
            // als eigenständiges ZStack-Kind lässt sich der `.zIndex(...)`
            // unten überhaupt wirksam setzen (ein `.overlay(...)` liegt
            // qua Definition immer über seiner Basis-View, unabhängig von
            // jedem Z-Index-Wert).
            PhotoTossOverlay(
                model: photoToss,
                onSinkBehindAssets: {
                    photoPileState.isSunk = true
                }
            )
            .padding(.horizontal, assetHoverInset)
            // NEU ("hinter Assets wandern"): Negativer Z-Index schiebt den
            // Stapel hinter die ScrollView (deren eigener, impliziter
            // Z-Index 0 ist) – die ScrollView selbst hat keinen
            // deckenden Hintergrund, in freien Flächen bleibt der Stapel
            // also weiterhin sichtbar, nur eben nicht mehr VOR echten
            // Asset-Kacheln. `1` (statt 0) im Normalzustand rein defensiv,
            // damit die bisherige "immer davor"-Optik exakt erhalten
            // bleibt, auch falls die ScrollView selbst irgendwo einen
            // eigenen positiven Z-Index bekommen sollte.
            .zIndex(-1)

            // GEÄNDERT (Info-Modus): Das Info-Panel lag früher hier als
            // drittes Geschwister im ZStack. Da es jetzt in der Mitte der
            // Detailansicht steht und der Blur ALLES darunter erfassen muss,
            // lebt es in `body` (Geschwister der `HSplitView`).
            }
            // Benannter Coordinate Space, den `AssetScrollOffsetKey` oben
            // braucht, um die Scroll-Position des Asset-Inhalts relativ zur
            // ScrollView zu messen (siehe Kommentar an `AssetScrollOffsetKey`).
            .coordinateSpace(name: "assetScrollView")
            // NEU (Dokumenten-Viewer): Die ca. 80 Punkte hohe Ablagezone
            // klebt am unteren sichtbaren Rand des PROJEKTBEREICHS (nicht
            // am Fenster und nicht am Upload-Panel). Sie liegt über der
            // ScrollView, gibt ohne Drag aber jeden Treffer nach unten
            // weiter (siehe `DocumentViewerDropZoneNSView.hitTest`).
            .overlay(alignment: .bottom) {
                documentViewerDropLayer
            }
            // NEU (Foto-Wurf-Feature, Phase 4 – Kandidaten laden): `.task(id:)`
            // statt `.onAppear` – bricht die vorherige Lade-Task
            // automatisch ab und startet neu, sobald sich `project.id`
            // ändert (siehe Plan-Kommentar). Das greift zuverlässig
            // unabhängig davon, ob ContentView für den Projektwechsel eine
            // komplett neue `ProjectDetailView`-Instanz erzeugt oder
            // dieselbe wiederverwendet.
            .task(id: project.id) {
                await loadTossThumbnails()
            }
    }

    // AUSGELAGERT (Fix für "unable to type-check this expression in
    // reasonable time"): War vorher der Closure-Body von
    // `.task(id: project.id) { ... }` direkt im Body. Async-Logik mit
    // `withTaskGroup`/`for await` innerhalb eines ViewBuilder-Ausdrucks
    // trägt spürbar zur Inferenzlast bei – als eigenständige `async`-
    // Methode entfällt das für den Type-Checker komplett.
    private func loadTossThumbnails() async {
        // Zustand vom eventuell vorherigen Projekt zurücksetzen –
        // `@State` überlebt einen Wiedereinsatz derselben View-
        // Instanz (siehe Kommentar oben), die Kacheln des
        // vorherigen Projekts dürfen aber niemals ins neue
        // "hinüberschwappen".
        photoToss.images = []
        photoToss.hasScrolled = false
        photoPileState.isSunk = false

        // NEU (Performance beim Öffnen eines Projekts): Kurze Pause,
        // BEVOR überhaupt QuickLook angefasst wird. Die Wurf-Animation ist
        // rein dekorativ – `QLThumbnailGenerator` stößt pro Anfrage aber
        // einen eigenen Out-of-Process-Renderer an (siehe
        // `AssetThumbnailProvider`), und genau das lief bisher exakt
        // gleichzeitig mit dem Aufbau der kompletten Asset-Fläche los.
        // Das Warten hier verschiebt es hinter den ersten Frame; wird in
        // der Zwischenzeit zum nächsten Projekt gewechselt, bricht
        // `.task(id: project.id)` diese Task ohnehin automatisch ab, und
        // die Thumbnail-Anfragen entstehen dann gar nicht erst.
        if !StartupPreloader.shared.preparedProjectIDs.contains(project.id) {
            try? await Task.sleep(for: .milliseconds(350))
        }
        guard !Task.isCancelled else { return }

        guard let currentProject = getCurrentProject() else { return }
        // GEÄNDERT (Startup-Preload, 2026-09-29): Die Auswahl kommt jetzt
        // aus der DETERMINISTISCHEN Funktion (Seed = Projekt-ID) – dadurch
        // lädt `StartupPreloader` während der Start-Animation GENAU die
        // Thumbnails vor, die hier gleich gebraucht werden.
        let candidates = ProjectManager.tossAnimationAssets(for: currentProject)
        guard !candidates.isEmpty else { return }

        // NEU (Phase 5 – Cancellation): `withTaskGroup` sorgt
        // dafür, dass ALLE hier gestarteten Kind-Tasks automatisch
        // mit abgebrochen werden, sobald diese `.task(id:)`-Task
        // selbst abgebrochen wird (z.B. weil der Nutzer sofort zum
        // nächsten Projekt weiterklickt) – anders als bei
        // "losgelösten" `Task { ... }`-Aufrufen, die weiterliefen.
        await withTaskGroup(of: NSImage?.self) { group in
            for asset in candidates {
                guard let url = getURLForAsset(asset) else { continue }
                group.addTask {
                    await AssetThumbnailProvider.shared.thumbnail(for: url)
                }
            }

            // NEU (Phase 3 – "nacheinander" auch bei warmem Cache):
            // `for await` liefert die Ergebnisse in FERTIGSTELLUNGS-
            // statt Start-Reihenfolge – exakt das gewünschte
            // Verhalten ("jedes Bild fliegt rein, sobald sein
            // Thumbnail fertig geladen ist"), die eigentliche
            // künstliche Staffelung übernimmt bereits
            // `PhotoTossOverlay.appendAndAnimate`.
            for await image in group {
                guard !Task.isCancelled else { break }
                if let image {
                    photoToss.images.append(image)
                }
            }
        }
    }

    // MARK: - Mehrfachauswahl Logik

    /// NEU (Feature „Überall mit ⌘⌫ löschen"): Gesamtzahl der ausgewählten
    /// Objekte über ALLE DREI Auswahl-Bereiche (normale Assets,
    /// Top-Level-Stammassets, Kinder eines Ordner-Stammassets). Dient nur
    /// als Auslöser für `syncDeleteTarget()` – siehe die Begründung dort.
    private var selectedAssetCountTotal: Int {
        selectedAssetIDs.count + selectedMasterItemIDs.count + selectedNestedMasterAssetIDs.count
    }

    /// NEU (Feature „Überall mit ⌘⌫ löschen"): Meldet dem Verteiler, dass in
    /// DIESEM Bereich gerade Objekte ausgewählt sind, und wie sie gelöscht
    /// werden.
    ///
    /// GEÄNDERT (Einstellungen-Ausbau): Die Rückfrage lässt sich jetzt
    /// einschalten (siehe `GeneralSettings.warnBeforeDeletingAssets`).
    /// Standardmäßig bleibt es beim bisherigen Verhalten – Assets wurden hier
    /// schon immer ohne Rückfrage gelöscht, weil sie jederzeit wieder
    /// hinzuzufügen sind. Wer die Rückfrage als Sicherheitsnetz möchte,
    /// bekommt sie über die Einstellungen; ⌘⌫ und ⇧⌘⌫ verhalten sich dann
    /// unterschiedlich (mit/ohne Rückfrage), wie überall sonst in der App.
    private func syncDeleteTarget() {
        deleteController.update(
            .detail,
            count: selectedAssetCountTotal,
            // NEU (Wunsch 2026-10-02): Die Eingabetaste benennt das ausgewählte
            // Objekt direkt in der Kachel um.
            rename: { startRenamingCurrentSelection() },
            // NEU (Wunsch 2026-10-06): ⌘C/⌘V/⌥⌘V (Finder-Regeln).
            //
            // ⚠️ `nil`, wenn es hier NICHTS zu kopieren bzw. einzufügen gibt:
            // Dann lässt der Verteiler das Kürzel unangetastet, und das
            // vorhandene ⌘C „Neuer Kunde“ (siehe `ContentView`) greift wie
            // bisher. Ein Knopf mit `.disabled` reichte dafür NICHT – genau
            // daran ist die erste Fassung gescheitert (siehe
            // `KeyboardActionController.handleCopyPasteKey`).
            copy: selectedAssetIDs.isEmpty ? nil : { copySelectedAssets() },
            paste: AssetClipboard.shared.isEmpty ? nil : { moving in pasteAssets(moving: moving) }
        ) { withConfirmation in
            guard withConfirmation,
                  AppSettingsStore.shared.data.general.confirmsAssetDeletion else {
                deleteCurrentAssetSelection()
                return
            }
            assetDeletionPendingConfirmation = true
        }
    }

    /// NEU (Wunsch 2026-10-02): Startet den Inline-Umbenennen-Modus für die
    /// gerade markierte Kachel – die Eingabetaste ruft das auf.
    ///
    /// ⚠️ DREI AUSWAHL-BEREICHE, EINE TASTE: Datei-Assets, Stammasset-Kinder
    /// (Dateien aus fremden Ursprungsprojekten) und Stammasset-ORDNER haben
    /// getrennte Auswahlen und getrennte Bearbeitungs-Zustände. Die Reihenfolge
    /// entspricht der des Löschens (siehe `selectedAssetCountTotal`): erst das
    /// Naheliegendste, dann die Sonderfälle.
    private func startRenamingCurrentSelection() {
        if let id = selectedAssetIDs.first {
            renamingAssetID = id
            return
        }
        // Stammasset-Kinder sind DATEIEN – sie benutzen denselben Zustand wie
        // normale Assets, ihre Kachel bekommt ihn über dieselbe Bindung.
        if let id = selectedNestedMasterAssetIDs.first {
            renamingAssetID = id
            return
        }
        // Stammasset-Kacheln sind ORDNER im Stammdaten-Bereich – eigener
        // Zustand, eigener Umbenennen-Weg.
        if let id = selectedMasterItemIDs.first {
            renamingMasterFolderID = id
        }
    }

    /// NEU: Löscht die Auswahl aus GENAU EINEM der drei sich wechselseitig
    /// ausschließenden Auswahl-Bereiche. Wird sowohl vom Tastenkürzel als
    /// auch (früher) vom unsichtbaren ⌘⌫-Knopf gerufen – die Prüfung auf den
    /// nicht-leeren Bereich passiert erst hier, also immer mit dem aktuellen
    /// Stand der drei Sets.
    private func deleteCurrentAssetSelection() {
        if !selectedMasterItemIDs.isEmpty {
            deleteSelectedMasterItems()
        } else if !selectedNestedMasterAssetIDs.isEmpty {
            deleteSelectedNestedMasterAssets()
        } else {
            deleteSelectedAssets()
        }
    }

    /// NEU (Inline-Umbenennen): Speichert den in der Kachel getippten Titel.
    ///
    /// `originProject` ist `nil` für Assets des gerade GEÖFFNETEN Projekts und
    /// das Ursprungsprojekt für Kinder eines im Stammasset-Bereich
    /// referenzierten Ordners. Ohne dessen `id` würde `updateAssetTitle` das
    /// Asset dort nicht finden und der neue Name verpuffte wirkungslos –
    /// derselbe Zusammenhang, den vorher `assetToRenameOriginProject`
    /// abgedeckt hat.
    private func commitAssetRename(_ asset: ProjectAsset, newTitle: String, originProject: Project?) {
        let targetProject = originProject ?? project
        // GEÄNDERT (2026-09-30, echtes Umbenennen): Hier lief bisher
        // `updateAssetTitle`, das NUR den Titel setzte – die Datei im
        // Projektordner behielt ihren Namen. Jetzt wird die Datei wirklich
        // umbenannt (Endung bleibt, `pathOrURL` zieht mit) und der Titel auf
        // den tatsächlich vergebenen Dateinamen gesetzt.
        projectManager.renameAsset(assetID: asset.id, newName: newTitle, in: targetProject, client: client)
    }

    /// NEU (Inline-Umbenennen): Speichert den in der Kachel getippten Namen
    /// eines Stammasset-Ordners (nur eine Referenz-Bezeichnung, es wird keine
    /// Datei angefasst).
    private func commitMasterFolderRename(_ folder: MasterAssetFolder, newName: String) {
        projectManager.renameMasterAssetFolder(folderID: folder.id, newName: newName, client: client)
    }

    // NEU: Löscht alle aktuell ausgewählten Assets (⌘+Backspace).
    // Wird auf `getCurrentProject()` statt auf `project` aufgerufen, damit
    // wir wie überall sonst in dieser View mit dem aktuellen Stand aus dem
    // ProjectManager arbeiten und nicht mit einer evtl. veralteten Kopie.
    //
    // GEÄNDERT (Löschregel, 2026-09-30): Jetzt werden auch die PHYSISCHEN
    // Dateien entfernt (bis hierher blieben sie liegen, nur der Eintrag
    // verschwand). Unter 10 GB wandern sie in den Papierkorb, darüber kommt
    // erst die Vorwarnung.
    private func deleteSelectedAssets() {
        guard !selectedAssetIDs.isEmpty else { return }
        deleteAssetsTakingFiles(selectedAssetIDs.ordered)
    }

    /// NEU (Wunsch 2026-10-06): ⌘C – die markierten Assets merken.
    ///
    /// Gemerkt werden nur IDs und das Herkunftsprojekt (siehe `AssetClipboard`),
    /// nicht die Dateien selbst: Kopiert wird erst beim Einfügen. Das ist
    /// dieselbe Logik wie im Finder – und es hat denselben angenehmen
    /// Nebeneffekt: Solange nichts eingefügt wurde, kann man beliebig oft an
    /// verschiedenen Stellen „einfügen“, ohne dass sich die Quelle verändert.
    private func copySelectedAssets() {
        guard let currentProject = getCurrentProject(), !selectedAssetIDs.isEmpty else { return }
        let ids = selectedAssetIDs.ordered

        AssetClipboard.shared.copy(clientID: client.id, projectID: currentProject.id, assetIDs: ids)

        UndoService.shared.noteHint(
            ids.count == 1 ? "1 Objekt kopiert" : "\(ids.count) Objekte kopiert",
            detail: "Im Zielprojekt ⌘V zum Einfügen, ⌥⌘V zum Verschieben."
        )
    }

    /// NEU (Wunsch 2026-10-06): ⌘V (kopierend) bzw. ⌥⌘V (verschiebend)
    /// einfügen – nach den Finder-Regeln und mit voller Mehrfachauswahl.
    ///
    /// ⚠️ `moving == true` benutzt den bestehenden `moveAssets`-Weg (derselbe
    /// wie beim Ziehen eines Assets auf eine andere Projektzeile) – dort ist
    /// das Verschieben innerhalb DESSELBEN Projekts bewusst ein No-Op, es
    /// passiert also schlicht nichts, wenn man ⌥⌘V im eigenen Projekt drückt.
    private func pasteAssets(moving: Bool) {
        guard let targetProject = getCurrentProject() else { return }
        let clipboard = AssetClipboard.shared
        guard !clipboard.isEmpty,
              let sourceClientID = clipboard.clientID,
              let sourceProjectID = clipboard.projectID else { return }

        // Einfügen geht nur innerhalb eines Kunden – Grund steht im Kopf von
        // `AssetClipboard`. Lieber sagen als still nichts tun.
        guard sourceClientID == client.id else {
            UndoService.shared.noteHint(
                "Nicht möglich",
                detail: "Einfügen geht nur innerhalb desselben Kunden."
            )
            AppFeedback.errorBeep()
            return
        }

        // Quelle FRISCH holen: Zwischen ⌘C und ⌘V kann das Quellprojekt
        // gelöscht worden sein.
        guard let sourceProject = projectManager.clients
            .first(where: { $0.id == sourceClientID })?
            .projects.first(where: { $0.id == sourceProjectID }) else {
            clipboard.clear()
            UndoService.shared.noteHint(
                "Quelle nicht mehr vorhanden",
                detail: "Das Projekt, aus dem kopiert wurde, gibt es nicht mehr."
            )
            AppFeedback.errorBeep()
            return
        }

        // Alles, was die beiden Aktionen brauchen, EINMAL festhalten – die
        // Wiederholen-Hülle weiter unten benutzt dieselben Werte.
        let manager = projectManager
        let clientID = client.id
        let assetIDs = clipboard.assetIDs
        let targetProjectID = targetProject.id

        /// Kopiert erneut – für ⌘⇧Z (siehe den Datei-Teil unten). Bewusst
        /// dieselbe Funktion wie beim Einfügen: Die Kopien bekommen dabei
        /// dieselben Namen wie beim ersten Mal, weil die alten im Papierkorb
        /// liegen.
        func performCopy() -> ProjectManager.AssetCopyResult? {
            guard let liveClient = manager.clients.first(where: { $0.id == clientID }),
                  let source = liveClient.projects.first(where: { $0.id == sourceProjectID }),
                  let target = liveClient.projects.first(where: { $0.id == targetProjectID }) else { return nil }
            return manager.copyAssets(assetIDs: assetIDs, fromProject: source, toProject: target, client: liveClient)
        }

        if moving {
            manager.moveAssets(assetIDs: assetIDs, fromProject: sourceProject, toProject: targetProject, client: client)
            // Die IDs bleiben beim Verschieben erhalten – die verschobenen
            // Objekte werden deshalb gleich markiert (wie im Finder: was man
            // gerade abgelegt hat, ist markiert). Im EIGENEN Projekt ist das
            // ein No-Op (siehe `moveAssets`) – dann passiert schlicht nichts.
            selectPastedAssets(assetIDs, count: assetIDs.count, verb: "verschoben")
            return
        }

        guard let result = performCopy() else {
            UndoService.shared.noteHint("Nicht möglich", detail: "Das Zielprojekt gibt es nicht mehr.")
            AppFeedback.errorBeep()
            return
        }

        selectPastedAssets(result.newAssetIDs, count: result.copiedCount, verb: "eingefügt")

        // NEU: Der Datei-Teil für ⌘Z.
        //
        // ⚠️ OHNE IHN WÄRE ⌘Z HIER EINE LÜGE: Das automatische Rückgängigmachen
        // stellt nur das MODELL wieder her – die kopierten Dateien blieben im
        // Projektordner liegen, und der Ordnerabgleich (FSEvents) würde sie
        // Sekunden später als NEUE Assets wieder aufnehmen. Sichtbar wäre ein
        // ⌘Z, das kurz wirkt und dann von selbst zurückkommt.
        let clientName = client.name
        let targetProjectName = targetProject.name
        let copiedFileNames = result.copiedFileNames
        guard !copiedFileNames.isEmpty else { return }

        UndoService.shared.attachFileUndo(undo: {
            var failed = 0
            for fileName in copiedFileNames {
                guard let folder = FileSystemService.shared.projectFolderURL(
                    clientName: clientName,
                    projectName: targetProjectName
                ), FileSystemService.shared.trashing(folder.appendingPathComponent(fileName)) != nil else {
                    failed += 1
                    continue
                }
            }
            guard failed == 0 else {
                return .partial(
                    "\(failed) von \(copiedFileNames.count) Kopien ließen sich nicht in den Papierkorb legen – die Einträge sind weg, die Dateien liegen noch im Projektordner."
                )
            }
            return .done
        }, redo: {
            // Vollständig erneut (Dateien UND Modell) – wie beim Löschen, siehe
            // `registerAssetsDeletionUndo`: Die Kopien bekommen NEUE IDs, das
            // automatische Wiederholen allein brächte die Einträge also nicht
            // an ihren Platz zurück.
            guard let again = performCopy(), again.copiedCount > 0 else {
                return .failed("Das erneute Kopieren war nicht möglich.")
            }
            return .done
        })
    }

    /// Markiert die gerade eingefügten Objekte und sagt, wie viele es waren.
    ///
    /// ⚠️ WARUM DER HINWEIS NICHT NUR BEI FEHLERN KOMMT: Eingefügt wird IMMER
    /// am Ende der Liste. Bei einem langen Projekt liegen die neuen Kacheln
    /// also außerhalb des sichtbaren Bereichs – ohne die Rückmeldung wüsste man
    /// nicht, ob ⌘V überhaupt angekommen ist.
    private func selectPastedAssets(_ ids: [UUID], count: Int, verb: String) {
        guard count > 0 else {
            UndoService.shared.noteHint("Nichts eingefügt", detail: "Die Quelle enthielt keine Objekte mehr.")
            AppFeedback.errorBeep()
            return
        }

        selectedAssetIDs = OrderedSelection(ids)
        lastClickedAssetID = ids.last
        searchSelectionActive = false

        UndoService.shared.noteHint(
            count == 1 ? "1 Objekt \(verb)" : "\(count) Objekte \(verb)"
        )
    }

    /// GEÄNDERT (Löschregel, 2026-09-30): Gemeinsame Basis für das Löschen aus
    /// der Auswahl UND für den Löschen-Knopf an einer einzelnen Kachel.
    ///
    /// Vorher lief der Kachel-Knopf direkt in `projectManager.deleteAssets`
    /// und nahm die Dateien NICHT mit; umgekehrt hätte ein Einzel-Löschen
    /// einer zu großen Datei nach der Vorwarnung die ganze Auswahl entfernt.
    ///
    /// RÜCKGABE: `false` heißt, es wurde (noch) nichts gelöscht, weil erst
    /// gewarnt werden muss – dann darf auch der Eintrag NICHT verschwinden.
    @discardableResult
    private func deleteAssetsTakingFiles(_ ids: [UUID]) -> Bool {
        guard let currentProject = getCurrentProject() else { return false }

        let assets = ids.compactMap {
            projectManager.findAsset(by: $0, in: currentProject.assets)
        }
        // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Hier stand `assets.flatMap(\.allNestedFileURLs)`.
        // Das löst `pathOrURL` mit `URL(fileURLWithPath:)` auf – bei einem
        // Projekt-Asset steht dort aber nur der DATEINAME (bzw. ein Pfad
        // relativ zum Projektordner, siehe `FileSystemService.assetURL`).
        // Daraus wurde `/clip.mov` bezogen auf das Arbeitsverzeichnis des
        // Prozesses: Die Datei existiert dort nicht, also ging das Löschen ins
        // Leere – die Datei blieb liegen, landete NICHT im Papierkorb (und
        // damit auch ohne Papierkorb-Klang), während der Eintrag aus der Liste
        // verschwand. Genau das war der gemeldete Fehler.
        let urls = assets.flatMap {
            fileURLs(for: $0, clientName: client.name, projectName: currentProject.name)
        }

        // NEU (⌘Z, 2026-10-02): VOR dem Löschen einsammeln, welche Datei zu
        // welchem Eintrag gehört – danach ist beides weg.
        let owners = collectFileOwners(for: Set(ids))

        // NEU (Wunsch 2026-10-06): Und ebenfalls VOR dem Löschen: die Datei,
        // die danach ausgewählt werden soll (siehe unten). Nach dem Löschen
        // lässt sie sich nicht mehr bestimmen – dann fehlt der Bezugspunkt,
        // von dem aus „davor" überhaupt eine Bedeutung hat.
        let predecessorID = Self.predecessorID(
            of: ids,
            in: visibleFlattenedAssets(currentProject: currentProject)
        )

        guard let outcome = deleteFilesIfAllowed(urls, scope: .assets, assetIDs: ids) else { return false }

        registerAssetsDeletionUndo(
            removedIDs: Set(ids),
            owners: owners,
            outcome: outcome,
            // ⚠️ `self` wird hier als WERT festgehalten (diese Ansicht ist ein
            // struct, `weak` gibt es nicht). Der Aufruf braucht die Auswahl und
            // die Vorwarnung des Bereichs – beides hängt an der Ansicht. Das
            // Festhalten endet mit dem Schritt selbst (spätestens nach 100
            // weiteren Aktionen).
            repeatDeletion: { self.deleteAssetsTakingFiles(ids) }
        )

        projectManager.deleteAssets(assetIDs: Set(ids), from: currentProject, in: client)
        for id in ids {
            selectedAssetIDs.remove(id)
        }

        // NEU (Wunsch 2026-10-06): Statt einer leeren Auswahl wird die Datei
        // DAVOR ausgewählt (im sichtbaren Raster, also in derselben Reihenfolge,
        // in der man sie sieht).
        //
        // ⚠️ WARUM: Nach dem Löschen stand die Auswahl bisher auf nichts. Wer
        // mehrere Dateien nacheinander aussortiert, musste danach jedes Mal neu
        // zielen – genau die Handbewegung, die man sich sparen will. Die Datei
        // davor ist die einzige Wahl, die für Einzel- UND Mehrfachauswahl
        // dieselbe, naheliegende Antwort gibt (dieselbe Regel wie im Finder:
        // nach dem Löschen steht die Auswahl auf dem Vorgänger).
        if let predecessorID {
            selectedAssetIDs = OrderedSelection([predecessorID])
            // Der Anker für die Pfeiltasten-Navigation wandert mit – sonst
            // würde die nächste Pfeiltaste wieder beim alten (gelöschten)
            // Eintrag ansetzen (siehe `anchorAssetIndex`).
            lastClickedAssetID = predecessorID
        }

        searchSelectionActive = false
        return true
    }

    /// Die Datei, die im sichtbaren Raster VOR der ersten gelöschten steht –
    /// siehe `deleteAssetsTakingFiles`.
    ///
    /// Rückwärts gesucht wird bewusst so lange, bis der erste Eintrag kommt,
    /// der NICHT gelöscht wird: Bei einer Mehrfachauswahl (z.B. „Marker und
    /// Ordner markiert") stehen gelöschte Einträge dazwischen, und die sollen
    /// die neue Auswahl nicht „überspringen". Gibt es davor nichts (die erste
    /// Kachel wurde gelöscht), bleibt es bei einer leeren Auswahl – dann gibt
    /// es schlicht keinen Vorgänger.
    private static func predecessorID(of ids: [UUID], in visible: [ProjectAsset]) -> UUID? {
        let deleted = Set(ids)
        guard let firstIndex = visible.firstIndex(where: { deleted.contains($0.id) }) else { return nil }

        var index = firstIndex - 1
        while index >= 0 {
            if !deleted.contains(visible[index].id) {
                return visible[index].id
            }
            index -= 1
        }
        return nil
    }

    /// NEU (Mehrfach-Umbenennen): Der Menüeintrag für die gemeinsame
    /// Umbenennung.
    ///
    /// Er erscheint NUR, wenn wirklich mehrere Dateien markiert sind und die
    /// rechtsgeklickte dazugehört – sonst gibt es das gewohnte Inline-
    /// Umbenennen in der Kachel, und zwei Wege zum selben Ziel verwirren nur.
    private func multiRenameMenuItems(for asset: ProjectAsset) -> [AssetContextMenuItem] {
        let ids = selectedAssetIDs.ordered
        guard ids.count > 1, selectedAssetIDs.contains(asset.id) else { return [] }

        return [
            AssetContextMenuItem(title: "\(ids.count) Dateien umbenennen …") {
                startMultiRename(entries: assetRenameEntries())
            }
        ]
    }

    /// NEU (Mehrfach-Umbenennen): derselbe Eintrag für die verschachtelten
    /// Kacheln im Stammasset-Bereich. Die Einträge liegen dort in ihren
    /// jeweiligen URSPRUNGSPROJEKTEN, nicht im geöffneten.
    private func nestedMultiRenameMenuItems(for asset: ProjectAsset) -> [AssetContextMenuItem] {
        let ids = selectedNestedMasterAssetIDs.ordered
        guard ids.count > 1, selectedNestedMasterAssetIDs.contains(asset.id) else { return [] }

        return [
            AssetContextMenuItem(title: "\(ids.count) Dateien umbenennen …") {
                startMultiRename(entries: nestedRenameEntries())
            }
        ]
    }

    /// Die markierten Assets des GEÖFFNETEN Projekts als Umbenenn-Einträge.
    private func assetRenameEntries() -> [MultiRenameEntry] {
        guard let currentProject = getCurrentProject() else { return [] }

        return selectedAssetIDs.ordered.compactMap { id in
            guard let asset = projectManager.findAsset(by: id, in: currentProject.assets) else { return nil }
            return MultiRenameEntry(assetID: id, currentName: asset.title, projectID: currentProject.id)
        }
    }

    /// Die markierten Stammasset-Ordnerkinder als Umbenenn-Einträge – jedes in
    /// SEINEM Ursprungsprojekt.
    private func nestedRenameEntries() -> [MultiRenameEntry] {
        selectedNestedMasterAssetIDs.ordered.compactMap { id in
            guard let (asset, originProjectName) = findNestedMasterAsset(id: id, in: currentClient.masterAssetItems),
                  let originProject = currentClient.projects.first(where: { $0.name == originProjectName }) else {
                return nil
            }
            return MultiRenameEntry(assetID: id, currentName: asset.title, projectID: originProject.id)
        }
    }

    /// Die markierten Stammasset-Kacheln als Umbenenn-Einträge.
    ///
    /// Ein Stammasset-ORDNER hat keine Datei – er bekommt einen neuen Namen im
    /// Programm (`projectID == nil`, siehe `renameMasterAssetFolder`). Eine
    /// Referenz spiegelt den Titel des Original-Assets in seinem
    /// Ursprungsprojekt; umbenannt wird deshalb das Original.
    private func masterItemRenameEntries() -> [MultiRenameEntry] {
        selectedMasterItemIDs.ordered.compactMap { id in
            guard let item = findMasterAssetItem(id: id, in: currentClient.masterAssetItems) else { return nil }

            switch item {
            case .folder(let folder):
                return MultiRenameEntry(assetID: folder.id, currentName: folder.name, projectID: nil)
            case .reference(let reference):
                guard let project = currentClient.projects.first(where: { $0.id == reference.projectId }) else { return nil }
                let title = projectManager.findAsset(by: reference.assetId, in: project.assets)?.title ?? ""
                return MultiRenameEntry(assetID: reference.assetId, currentName: title, projectID: reference.projectId)
            }
        }
    }

    /// Öffnet das Blatt und legt dabei die REIHENFOLGE fest, in der die
    /// Nummern später vergeben werden – genau die Reihenfolge des Markierens.
    private func startMultiRename(entries: [MultiRenameEntry]) {
        guard entries.count > 1 else { return }
        multiRenameRequest = MultiRenameRequest(entries: entries)
    }

    /// Schreibt die neuen Namen – und benennt dabei die DATEIEN wirklich um
    /// (geändert 2026-09-30; bis dahin wurde nur der Titel im Programm
    /// geändert und die Datei behielt ihren Namen).
    ///
    /// Die Endung in der Bezeichnung bleibt erhalten (siehe
    /// `MultiRenamePlanner`). Ist ein Zielname im Ordner schon belegt, hängt
    /// die Datei-Ebene " (2)" an und dieser Name wird übernommen – der
    /// Eintrag in der Liste zeigt also immer den echten Dateinamen.
    private func applyMultiRename(baseName: String, request: MultiRenameRequest) {
        let newNames = MultiRenamePlanner.newNames(base: baseName, existing: request.entries.map(\.currentName))

        // NEU (⌘Z, 2026-10-02): Die ganze Umbenennung ist EIN Schritt. Der
        // Titel wird VOR der Schleife gesetzt; zusammengefasst wird automatisch,
        // weil alle Schreibvorgänge in dieselbe Runloop-Runde fallen (siehe
        // `UndoService.scheduleSeal`). Das Wiederholen läuft ohne Zutun über den
        // gemerkten Zustand danach.
        UndoService.shared.describe("Umbenennen (\(request.entries.count) Dateien)")
        for (entry, newName) in zip(request.entries, newNames) {
            if let projectID = entry.projectID,
               let target = client.projects.first(where: { $0.id == projectID }) {
                // Normale Assets, verschachtelte Stammasset-Kinder und
                // Stammasset-Referenzen: Die DATEI wird in ihrem
                // Ursprungsprojekt wirklich umbenannt.
                projectManager.renameAsset(assetID: entry.assetID, newName: newName, in: target, client: client)
            } else {
                // Stammasset-Ordner: reine Bezeichnung im Programm, zu ihm
                // gehört keine Datei.
                projectManager.renameMasterAssetFolder(folderID: entry.assetID, newName: newName, client: client)
            }
        }
    }

    /// Löscht die Dateien einer Auswahl nach der Regel dieses Features.
    ///
    /// RÜCKGABE:
    /// - ein Ergebnis: erledigt – der Aufrufer darf den Eintrag aus dem Modell
    ///   nehmen; `outcome` ist zugleich die Grundlage der Rücknahme (⌘Z).
    /// - `nil`: Es wurde NICHTS angefasst; es ist die Vorwarnung zu sehen, und
    ///   nach deren Bestätigung läuft `confirmPermanentDeletion`.
    ///
    /// GEÄNDERT (⌘Z, 2026-10-02): Statt eines reinen `Bool` kommt jetzt
    /// zurück, WO die Dateien geblieben sind (Papierkorb-Ort bzw. „endgültig
    /// weg") – ohne diese Angabe gäbe es keinen Rückweg.
    @discardableResult
    private func deleteFilesIfAllowed(
        _ urls: [URL],
        scope: PendingPermanentDeletion.Scope,
        assetIDs: [UUID] = [],
        nestedAssetIDs: [UUID] = []
    ) -> FileDeletionOutcome? {
        guard !urls.isEmpty else { return FileDeletionOutcome() }

        let service = FileSystemService.shared
        let sized: [(url: URL, bytes: Int64)] = urls.compactMap { url in
            guard let bytes = service.byteSize(of: url) else { return nil }
            return (url, bytes)
        }

        let tooLarge = sized.filter { $0.bytes >= FileSystemService.permanentDeletionThreshold }

        // Alles, was NICHT zu groß ist – inklusive der Dateien, deren Größe
        // sich nicht lesen ließ (sie sind nicht in `sized`). Sie gehören in
        // den Papierkorb: Sie einfach zu überspringen hieße, sie liegen zu
        // lassen, während der Eintrag aus der Liste verschwindet.
        let tooLargeURLs = Set(tooLarge.map(\.url))
        let smallFiles = urls.filter { !tooLargeURLs.contains($0) }

        if !tooLarge.isEmpty {
            // NEU („Nicht mehr fragen"): Ist die Vorwarnung abgeschaltet,
            // wird direkt endgültig gelöscht – dieselbe Entscheidung, nur
            // ohne Rückfrage.
            if AppSettingsStore.shared.data.general.skipPermanentDeletionWarning {
                var outcome = FileDeletionOutcome()
                for file in tooLarge {
                    if service.deletePermanently(file.url) {
                        outcome.permanentlyDeleted.append(file.url)
                    }
                }
                for url in smallFiles {
                    if let record = service.trashing(url) {
                        outcome.trashed.append(record)
                    }
                }
                return outcome
            }
            // Erst fragen. Bewusst werden ALLE Dateien der Auswahl gemeldet,
            // die zu groß sind – auch wenn daneben kleine in den Papierkorb
            // könnten: Eine Auswahl in zwei verschiedenen Weisen zu behandeln,
            // während der Nutzer nur einmal bestätigt, wäre verwirrend.
            pendingPermanentDeletion = PendingPermanentDeletion(
                files: tooLarge,
                scope: scope,
                assetIDs: assetIDs,
                nestedAssetIDs: nestedAssetIDs,
                smallFiles: smallFiles
            )
            return nil
        }

        var outcome = FileDeletionOutcome()
        for url in urls {
            if let record = service.trashing(url) {
                outcome.trashed.append(record)
            }
        }
        return outcome
    }

    /// Nach bestätigter Vorwarnung: endgültig löschen und den Eintrag entfernen.
    private func confirmPermanentDeletion(
        _ pending: PendingPermanentDeletion,
        skipFutureWarnings: Bool
    ) {
        // NEU („Nicht mehr fragen"): Der Haken in der Vorwarnung schreibt
        // genau diese Einstellung – absichtlich über den Store, damit sie
        // gespeichert wird (`AppSettingsStore.data` speichert bei jeder
        // Änderung) und in den Einstellungen wieder abgeschaltet werden kann.
        if skipFutureWarnings {
            AppSettingsStore.shared.data.general.skipPermanentDeletionWarning = true
        }

        let service = FileSystemService.shared
        var outcome = FileDeletionOutcome()
        for file in pending.files {
            if service.deletePermanently(file.url) {
                outcome.permanentlyDeleted.append(file.url)
            }
        }

        // Die kleineren Dateien derselben Auswahl gehören in den Papierkorb –
        // sie wurden mit derselben Bestätigung miterledigt (siehe
        // `PendingPermanentDeletion.smallFiles`).
        for url in pending.smallFiles {
            if let record = service.trashing(url) {
                outcome.trashed.append(record)
            }
        }

        // GEÄNDERT (2026-09-30): Hier wird NICHT mehr erneut geprüft (siehe
        // `PendingPermanentDeletion`) – es wird genau das entfernt, was
        // vorgewarnt wurde.
        switch pending.scope {
        case .assets:
            guard let currentProject = getCurrentProject() else { return }
            registerAssetsDeletionUndo(
                removedIDs: Set(pending.assetIDs),
                owners: collectFileOwners(for: Set(pending.assetIDs)),
                outcome: outcome,
                repeatDeletion: { self.deleteAssetsTakingFiles(pending.assetIDs) }
            )
            projectManager.deleteAssets(assetIDs: Set(pending.assetIDs), from: currentProject, in: client)
            for id in pending.assetIDs {
                selectedAssetIDs.remove(id)
            }
            searchSelectionActive = false
        case .nestedAssets:
            registerAssetsDeletionUndo(
                removedIDs: Set(pending.nestedAssetIDs),
                owners: collectFileOwners(for: Set(pending.nestedAssetIDs)),
                outcome: outcome,
                repeatDeletion: { self.deleteNestedMasterAssets(pending.nestedAssetIDs) }
            )
            removeNestedMasterAssetsFromModel(pending.nestedAssetIDs)
        }
    }

    // MARK: - Rückgängig für das Löschen (⌘Z)

    /// Was das Löschen der Dateien ergeben hat – Grundlage der Rücknahme.
    private struct FileDeletionOutcome {
        /// Die Dateien, die im Papierkorb liegen – mit dem Ort, an dem sie
        /// vorher lagen (siehe `FileSystemService.TrashedFile`).
        var trashed: [FileSystemService.TrashedFile] = []
        /// Die Dateien, die ENDGÜLTIG weg sind (über 10 GB). Sie lassen sich
        /// nicht zurückholen – das wird beim Rückgängigmachen gesagt.
        var permanentlyDeleted: [URL] = []
    }

    /// Ein Eintrag, dessen Datei im Papierkorb liegt.
    ///
    /// ⚠️ MUSS VOR DEM LÖSCHEN EINGESAMMELT WERDEN: Danach steht der Eintrag
    /// nicht mehr im Modell und seine Datei nicht mehr am alten Platz – dann
    /// ließe sich nicht mehr feststellen, welche Datei zu welchem Eintrag
    /// gehörte.
    private struct DeletedFileOwner {
        let assetID: UUID
        let projectID: UUID
        let title: String
        /// Der Dateiname VOR dem Löschen – darüber wird der Papierkorb-Eintrag
        /// wiedergefunden.
        let fileName: String
    }

    /// Sammelt zu den genannten IDs alle DATEIEN – auch die in Kindern
    /// gelöschter Ordner (ihre Dateien wandern mit in den Papierkorb, ihre IDs
    /// stehen aber nicht in der übergebenen Liste).
    private func collectFileOwners(for ids: Set<UUID>) -> [DeletedFileOwner] {
        var owners: [DeletedFileOwner] = []

        func collect(_ asset: ProjectAsset, projectID: UUID, projectName: String) {
            // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Der Name kommt jetzt aus der
            // RICHTIG aufgelösten Datei-URL, nicht aus `resolvedURL` (siehe die
            // ausführliche Begründung in `fileURLs(for:clientName:projectName:)`).
            // Bei einer Datei in einem Unterordner wäre `lastPathComponent`
            // zwar derselbe, aber sobald der Pfad nicht auflösbar ist, gäbe es
            // hier gar keinen Eintrag mehr – und dann fände die Rücknahme ihre
            // Datei nicht wieder.
            if asset.type == .file,
               let url = FileSystemService.shared.assetURL(for: asset, clientName: currentClient.name, projectName: projectName) {
                owners.append(DeletedFileOwner(assetID: asset.id, projectID: projectID, title: asset.title, fileName: url.lastPathComponent))
            }
            for child in asset.children ?? [] {
                collect(child, projectID: projectID, projectName: projectName)
            }
        }

        // Über ALLE Projekte des Kunden: Die Stammasset-Kacheln zeigen Kinder
        // aus fremden Ursprungsprojekten.
        for project in currentClient.projects {
            for id in ids {
                if let asset = projectManager.findAsset(by: id, in: project.assets) {
                    collect(asset, projectID: project.id, projectName: project.name)
                }
            }
        }
        return owners
    }

    /// Die PHYSISCHEN Dateien eines Assets (und seiner Kinder) – die einzige
    /// richtige Auflösung für alles, was auf der Platte passiert.
    ///
    /// ⚠️ WARUM ES DIESEN HELFER GIBT (2026-10-02): `ProjectAsset.pathOrURL`
    /// enthält bei Projektdateien NUR DEN DATEINAMEN bzw. einen Pfad RELATIV zum
    /// Projektordner – keinen absoluten Pfad. Die vollständige URL entsteht
    /// erst durch Voranstellen von `<Kunde>/<Projekt>` (siehe
    /// `FileSystemService.assetURL`, dort steht auch die Messung an der echten
    /// Datenbank: alle Datei-Assets bestehen ausschließlich aus dem
    /// Dateinamen). `ProjectAsset.resolvedURL` macht dagegen
    /// `URL(fileURLWithPath: pathOrURL)` und landet bei einem reinen Dateinamen
    /// im Arbeitsverzeichnis des Prozesses – für LÖSCHEN und ZURÜCKHOLEN ist das
    /// der Unterschied zwischen „die Datei ist weg" und „die Datei liegt noch
    /// da, der Eintrag aber nicht mehr".
    private func fileURLs(for asset: ProjectAsset, clientName: String, projectName: String) -> [URL] {
        if asset.type != .folder {
            return FileSystemService.shared
                .assetURL(for: asset, clientName: clientName, projectName: projectName)
                .map { [$0] } ?? []
        }
        return (asset.children ?? []).flatMap {
            fileURLs(for: $0, clientName: clientName, projectName: projectName)
        }
    }

    /// Meldet den DATEI-Teil eines Löschens an und benennt den Schritt.
    ///
    /// ⚠️ DAS MODELL MACHT `UndoService` SELBST: Jede Änderung an
    /// `ProjectManager.clients` wird dort aufgezeichnet (siehe
    /// `clients.didSet`) – auch das Entfernen aus mehreren Projekten
    /// gleichzeitig und die Reihenfolge in verschachtelten Ordnern. Hier steht
    /// deshalb nur, was auf der PLATTE passiert: der Papierkorb.
    ///
    /// - `repeatDeletion`: führt das Löschen erneut aus – für ⌘⇧Z. Bewusst der
    ///   normale Weg: Beim zweiten Mal landen die Dateien unter NEUEN Namen im
    ///   Papierkorb, und genau die braucht der nächste ⌘Z-Schritt.
    private func registerAssetsDeletionUndo(
        removedIDs: Set<UUID>,
        owners: [DeletedFileOwner],
        outcome: FileDeletionOutcome,
        repeatDeletion: @escaping () -> Bool
    ) {
        guard !removedIDs.isEmpty else { return }

        UndoService.shared.describe(removedIDs.count == 1 ? "Löschen (1 Objekt)" : "Löschen (\(removedIDs.count) Objekte)")

        let permanentlyDeleted = outcome.permanentlyDeleted.count
        if permanentlyDeleted == 1 {
            UndoService.shared.addCaveat("1 Datei ist endgültig gelöscht (über 10 GB) und kommt nicht zurück.")
        } else if permanentlyDeleted > 1 {
            UndoService.shared.addCaveat("\(permanentlyDeleted) Dateien sind endgültig gelöscht (über 10 GB) und kommen nicht zurück.")
        }

        // Die Namen, die beim Zurückholen tatsächlich herauskommen – sie werden
        // nach dem Modell-Zurückschreiben nachgezogen.
        var restoredNames: [UUID: String] = [:]
        let clientID = client.id
        let manager = projectManager

        // ⚠️ NUR ANHÄNGEN, WENN ES ETWAS ZU TUN GIBT (2026-10-02): Landete keine
        // einzige Datei im Papierkorb (weil die Datei am erwarteten Platz schon
        // fehlte – genau das war der Fall, als der Pfad noch falsch aufgelöst
        // wurde), hätte dieser Datei-Teil nichts zu holen. Der Eintrag bestünde
        // dann NUR aus ihm, und ⌘Z würde „rückgängig gemacht" melden, ohne dass
        // irgendetwas sichtbar zurückkommt. Ohne Datei-Teil bleibt der Schritt
        // das, was er ist: die Rücknahme der Modelländerung.
        guard !outcome.trashed.isEmpty else {
            UndoService.shared.noteDeletion(
                count: 0,
                restorable: false,
                permanentlyDeleted: permanentlyDeleted
            )
            return
        }

        UndoService.shared.attachFileUndo(undo: {
            var missing: [String] = []
            for owner in owners {
                guard let record = outcome.trashed.first(where: { $0.originalFileName == owner.fileName }) else { continue }
                guard let finalURL = FileSystemService.shared.restoreFromTrash(record) else {
                    missing.append(owner.title)
                    continue
                }
                restoredNames[owner.assetID] = finalURL.lastPathComponent
            }
            if missing.isEmpty { return .done }

            // ⚠️ EHRLICH: Der EINTRAG kommt zurück, die DATEI fehlt. Das ist
            // kein reibungsloses „rückgängig gemacht" – der Nutzer muss wissen,
            // dass er den Eintrag wieder löschen sollte.
            let listed = missing.prefix(3).joined(separator: ", ")
            let more = missing.count > 3 ? " und \(missing.count - 3) weitere" : ""
            let what = missing.count == 1 ? "1 Datei" : "\(missing.count) Dateien"
            return .partial("\(what) nicht im Papierkorb gefunden (Eintrag ist zurück, Datei fehlt): \(listed)\(more)")
        }, redo: {
            guard repeatDeletion() else {
                return .failed("Das erneute Löschen war nicht möglich.")
            }
            return .done
        }, patchAfterUndo: {
            // ⚠️ NACH dem Modell: Kam eine Datei unter einem anderen Namen
            // zurück (der alte Platz war belegt), hat das Zurückschreiben gerade
            // den alten eingesetzt – hier wird der echte eingetragen.
            for owner in owners {
                guard let name = restoredNames[owner.assetID], name != owner.fileName else { continue }
                manager.patchAssetFileName(assetID: owner.assetID, projectID: owner.projectID, clientID: clientID, fileName: name)
            }
        })

        UndoService.shared.noteDeletion(
            count: outcome.trashed.count,
            restorable: !outcome.trashed.isEmpty,
            permanentlyDeleted: permanentlyDeleted
        )
    }

    
    private func handleAssetClick(
        asset: ProjectAsset,
        allAssets: [ProjectAsset]
    ) {

        // NEU (Punkt 4, Umsetzungsplan): Wechselseitiges Aufheben der
        // Auswahl – wie in einem Finder ist immer nur EIN Auswahl-Bereich
        // gleichzeitig aktiv. Ein Klick im normalen Asset-Bereich hebt
        // daher eine evtl. bestehende Auswahl im Stammasset-Bereich auf
        // (siehe `handleMasterItemClick` für die umgekehrte Richtung).
        selectedMasterItemIDs.removeAll()
        // NEU (Stammasset-Ordnerinhalt): dritter Auswahl-Bereich, siehe
        // Kommentar an `selectedNestedMasterAssetIDs`.
        selectedNestedMasterAssetIDs.removeAll()

        focusedAssetID = asset.id
        // NEU (Feature „Überall mit ⌘⌫ löschen"): Merken, dass hier
        // gearbeitet wurde – daran erkennt der Verteiler, wen das Kürzel
        // treffen soll.
        deleteController.noteInteraction(in: .detail)

        // NEU: Läuft gerade eine Type-to-Search-Suche und wird jetzt eines
        // der übrig gebliebenen Assets per Maus angeklickt, wechselt die
        // Suche in den "halben" Modus – siehe `searchSelectionActive` oben
        // sowie Case 49 in `handleAssetSearchKeyEvent`.
        if !assetSearchQuery.isEmpty {
            searchSelectionActive = true
        }
        // Ein Mausklick beendet eine evtl. per ⌘+A "ausgewählte" Suche.
        searchQueryAllSelected = false

        let modifierFlags = NSEvent.modifierFlags

        let isCommandPressed =
            modifierFlags.contains(.command)

        let isShiftPressed =
            modifierFlags.contains(.shift)


        // MARK: Shift-Klick
        //
        // Shift hat Vorrang, weil damit ein Bereich ausgewählt wird.
        if isShiftPressed,
           let lastID = lastClickedAssetID,
           let startIndex = allAssets.firstIndex(
               where: { $0.id == lastID }
           ),
           let endIndex = allAssets.firstIndex(
               where: { $0.id == asset.id }
           ) {

            let range =
                min(startIndex, endIndex)
                ...
                max(startIndex, endIndex)

            let rangeIDs =
                Set(
                    allAssets[range]
                        .map { $0.id }
                )


            // Shift + Command:
            // Bereich zur bestehenden Auswahl hinzufügen.
            if isCommandPressed {

                selectedAssetIDs.formUnion(
                    rangeIDs
                )

            } else {

                // Nur Shift:
                // aktuelle Auswahl durch Bereich ersetzen.
                selectedAssetIDs = OrderedSelection(rangeIDs)
            }


            lastClickedAssetID = asset.id


            return
        }


        // MARK: Command-Klick

        if isCommandPressed {

            if selectedAssetIDs.contains(asset.id) {

                selectedAssetIDs.remove(
                    asset.id
                )

            } else {

                selectedAssetIDs.insert(
                    asset.id
                )
            }


            lastClickedAssetID = asset.id

            return
        }


        // MARK: Normaler Klick
                
                // Wenn das angeklickte Asset bereits ausgewählt ist (z.B. bei Rechtsklick für Kontextmenü),
                // behalten wir die bestehende Mehrfachauswahl bei!
                if selectedAssetIDs.contains(asset.id) {
                    lastClickedAssetID = asset.id
                    return
                }

                // Einzelauswahl nur setzen, wenn das Element noch nicht selektiert war
                selectedAssetIDs = OrderedSelection([asset.id])
                lastClickedAssetID = asset.id
    }
    
    
    // MARK: - Drag & Drop Hilfsfunktion für mehrere Dateien
    
    private func getURLsForSelectedAssets(clickedAsset: ProjectAsset, allAssets: [ProjectAsset]) -> [URL] {
        // Falls das gezogene Asset NICHT in der aktuellen Auswahl enthalten ist, nehmen wir nur dieses gezogene
        let assetsToDrag: [ProjectAsset]
        if selectedAssetIDs.contains(clickedAsset.id) {
            assetsToDrag = allAssets.filter { selectedAssetIDs.contains($0.id) }
        } else {
            assetsToDrag = [clickedAsset]
        }
        
        // WICHTIG (Bug 2): Ordner-Assets haben KEINE eigene Datei-URL
        // (pathOrURL == ""). Früher lieferte getURLForAsset(asset) für
        // Ordner fälschlicherweise den Projektordner selbst zurück.
        // Jetzt werden Ordner rekursiv in ihre enthaltenen Datei-URLs
        // aufgelöst (analog zu ProjectAsset.allNestedFileURLs, aber über
        // getURLForAsset, damit die korrekte, absolute Pfadauflösung
        // via BookmarkService/Client/Projekt greift).
        return assetsToDrag.flatMap { asset in
            getAllFileURLs(for: asset)
        }
    }
    
    /// NEU (Asset per Drag & Drop in ein anderes Projekt verschieben):
    /// Exakt dieselbe Auswahl-Regel wie in `getURLsForSelectedAssets`
    /// oben, nur als reine ID-Liste statt als URL-Liste – ist das gezogene
    /// Asset Teil der aktuellen Auswahl, wandert die GESAMTE Auswahl mit,
    /// sonst nur das gezogene Asset selbst. Bewusst eine eigene kleine
    /// Funktion statt eines Umwegs über URLs: Ordner-Assets haben gar
    /// keine eigene Datei-URL, ließen sich darüber also nicht abbilden.
    private func draggedAssetIDs(clickedAsset: ProjectAsset, allAssets: [ProjectAsset]) -> [UUID] {
        if selectedAssetIDs.contains(clickedAsset.id) {
            return allAssets.filter { selectedAssetIDs.contains($0.id) }.map(\.id)
        }
        return [clickedAsset.id]
    }

    /// Löst ein Asset rekursiv in alle enthaltenen, physischen Datei-/Link-URLs auf.
    /// Für Nicht-Ordner liefert das genau `getURLForAsset(asset)`; für Ordner
    /// werden alle Kinder (inkl. verschachtelter Unterordner) eingesammelt.
    private func getAllFileURLs(for asset: ProjectAsset) -> [URL] {
        if asset.type == .folder {
            guard let children = asset.children else { return [] }
            return children.flatMap { getAllFileURLs(for: $0) }
        } else if let url = getURLForAsset(asset) {
            return [url]
        } else {
            return []
        }
    }
    
    // MARK: - Stammdateien-Feature: Mehrfachauswahl & Merge-Logik (Punkt 4)

    // NEU: 1:1 Kopie der Shift/Cmd-Auswahllogik aus `handleAssetClick`
    // oben, aber auf `MasterAssetItem`/`selectedMasterItemIDs` umgemünzt
    // (siehe dort für ausführlichere Kommentare zu den drei Fällen Shift,
    // Cmd und normaler Klick). Bewusst OHNE die dortigen
    // Type-to-Search-Sonderfälle (`assetSearchQuery`/
    // `searchSelectionActive`/`searchQueryAllSelected`/`focusedAssetID`)
    // – für den Stammasset-Bereich gibt es (noch) keine eigene Suche,
    // siehe Feature-Plan Abschnitt 6.
    private func handleMasterItemClick(
        item: MasterAssetItem,
        allItems: [MasterAssetItem]
    ) {
        // Wechselseitiges Aufheben der Auswahl (wie in einem Finder – immer
        // nur ein Auswahl-Bereich gleichzeitig aktiv, siehe `handleAssetClick`
        // für die umgekehrte Richtung).
        selectedAssetIDs.removeAll()
        selectedNestedMasterAssetIDs.removeAll()

        // NEU (Feature „Überall mit ⌘⌫ löschen"): siehe `handleAssetClick`.
        deleteController.noteInteraction(in: .detail)

        let modifierFlags = NSEvent.modifierFlags
        let isCommandPressed = modifierFlags.contains(.command)
        let isShiftPressed = modifierFlags.contains(.shift)

        // MARK: Shift-Klick
        //
        // Shift hat Vorrang, weil damit ein Bereich ausgewählt wird.
        if isShiftPressed,
           let lastID = lastClickedMasterItemID,
           let startIndex = allItems.firstIndex(where: { $0.id == lastID }),
           let endIndex = allItems.firstIndex(where: { $0.id == item.id }) {

            let range = min(startIndex, endIndex)...max(startIndex, endIndex)
            let rangeIDs = Set(allItems[range].map { $0.id })

            // Shift + Command: Bereich zur bestehenden Auswahl hinzufügen.
            if isCommandPressed {
                selectedMasterItemIDs.formUnion(rangeIDs)
            } else {
                // Nur Shift: aktuelle Auswahl durch Bereich ersetzen.
                selectedMasterItemIDs = OrderedSelection(rangeIDs)
            }

            lastClickedMasterItemID = item.id
            return
        }

        // MARK: Command-Klick
        if isCommandPressed {
            if selectedMasterItemIDs.contains(item.id) {
                selectedMasterItemIDs.remove(item.id)
            } else {
                selectedMasterItemIDs.insert(item.id)
            }
            lastClickedMasterItemID = item.id
            return
        }

        // MARK: Normaler Klick
        //
        // Wenn das angeklickte Item bereits ausgewählt ist (z.B. bei
        // Rechtsklick für Kontextmenü), behalten wir die bestehende
        // Mehrfachauswahl bei!
        if selectedMasterItemIDs.contains(item.id) {
            lastClickedMasterItemID = item.id
            return
        }

        // Einzelauswahl nur setzen, wenn das Element noch nicht selektiert war.
        selectedMasterItemIDs = OrderedSelection([item.id])
        lastClickedMasterItemID = item.id
    }

    /// NEU (Bugfix: Ordner-Stammassets "genau wie ein normales Asset"):
    /// DRITTE Variante von `handleAssetClick`/`handleMasterItemClick` –
    /// identisches Shift-Range-/Cmd-Toggle-/Normal-Klick-Verhalten, aber
    /// für Dateien/Unterordner INNERHALB eines im Stammasset-Bereich
    /// referenzierten, echten Ordners. `allAssets` ist dabei (wie bei
    /// `handleAssetClick`) bewusst nur die GESCHWISTER-Ebene, auf der
    /// `asset` liegt – Shift-Range-Select wirkt also innerhalb genau
    /// dieses Unterordners, nicht über den gesamten Baum hinweg.
    private func handleNestedMasterAssetClick(
        asset: ProjectAsset,
        allAssets: [ProjectAsset]
    ) {
        // Wechselseitiges Aufheben der beiden anderen Auswahl-Bereiche.
        selectedAssetIDs.removeAll()
        selectedMasterItemIDs.removeAll()

        // NEU (Feature „Überall mit ⌘⌫ löschen"): siehe `handleAssetClick`.
        deleteController.noteInteraction(in: .detail)

        let modifierFlags = NSEvent.modifierFlags
        let isCommandPressed = modifierFlags.contains(.command)
        let isShiftPressed = modifierFlags.contains(.shift)

        // MARK: Shift-Klick
        if isShiftPressed,
           let lastID = lastClickedNestedMasterAssetID,
           let startIndex = allAssets.firstIndex(where: { $0.id == lastID }),
           let endIndex = allAssets.firstIndex(where: { $0.id == asset.id }) {

            let range = min(startIndex, endIndex)...max(startIndex, endIndex)
            let rangeIDs = Set(allAssets[range].map { $0.id })

            if isCommandPressed {
                selectedNestedMasterAssetIDs.formUnion(rangeIDs)
            } else {
                selectedNestedMasterAssetIDs = OrderedSelection(rangeIDs)
            }
            lastClickedNestedMasterAssetID = asset.id
            return
        }

        // MARK: Command-Klick
        if isCommandPressed {
            if selectedNestedMasterAssetIDs.contains(asset.id) {
                selectedNestedMasterAssetIDs.remove(asset.id)
            } else {
                selectedNestedMasterAssetIDs.insert(asset.id)
            }
            lastClickedNestedMasterAssetID = asset.id
            return
        }

        // MARK: Normaler Klick
        if selectedNestedMasterAssetIDs.contains(asset.id) {
            lastClickedNestedMasterAssetID = asset.id
            return
        }
        selectedNestedMasterAssetIDs = OrderedSelection([asset.id])
        lastClickedNestedMasterAssetID = asset.id
    }

    /// NEU: Analog zu `getURLsForSelectedMasterItems`, aber für die
    /// Mehrfachauswahl INNERHALB eines Stammasset-Ordners. `allAssets` ist
    /// wieder nur die Geschwister-Ebene (siehe `handleNestedMasterAssetClick`).
    private func getURLsForSelectedNestedMasterAssets(
        clicked: ProjectAsset,
        allAssets: [ProjectAsset],
        originProjectName: String
    ) -> [URL] {
        let assetsToDrag: [ProjectAsset]
        if selectedNestedMasterAssetIDs.contains(clicked.id) {
            assetsToDrag = allAssets.filter { selectedNestedMasterAssetIDs.contains($0.id) }
        } else {
            assetsToDrag = [clicked]
        }
        return assetsToDrag.flatMap { resolveNestedURLs($0, originProjectName: originProjectName) }
    }

    /// NEU (Asset per Drag & Drop in ein anderes Projekt verschieben):
    /// Gegenstück zu `draggedAssetIDs(clickedAsset:allAssets:)`, aber für
    /// den Inhalt eines Ordner-Stammassets (eigene Auswahl-Menge, siehe
    /// `selectedNestedMasterAssetIDs`).
    private func draggedNestedMasterAssetIDs(clicked: ProjectAsset, allAssets: [ProjectAsset]) -> [UUID] {
        if selectedNestedMasterAssetIDs.contains(clicked.id) {
            return allAssets.filter { selectedNestedMasterAssetIDs.contains($0.id) }.map(\.id)
        }
        return [clicked.id]
    }

    /// NEU: Die für `AssetItemView.assetURL` benötigte, IMMER vorhandene
    /// (nicht-optionale) URL eines Stammasset-Ordnerkinds – analog zu
    /// `resolvedAssetURL(for:)`, aber über `masterAssetFileURL`/
    /// `resolveNestedURLs` aufgelöst (Ursprungsprojekt ist ja nicht
    /// zwangsläufig `project`).
    private func nestedMasterAssetURL(for asset: ProjectAsset, originProjectName: String) -> URL {
        if asset.type == .folder {
            return resolveNestedURLs(asset, originProjectName: originProjectName).first
                ?? URL(fileURLWithPath: "/__leerer_ordner__")
        }
        return masterAssetFileURL(for: asset, originProjectName: originProjectName)
            ?? URL(fileURLWithPath: "/__leerer_ordner__")
    }

    /// NEU (QuickLook, Bugfix: Ordner-Stammassets "genau wie ein normales
    /// Asset"): Rekursive Suche nach EINEM `ProjectAsset` per `id`
    /// irgendwo INNERHALB eines im Stammasset-Baum referenzierten Ordners
    /// – liefert zusätzlich den Namen von dessen Ursprungsprojekt (für die
    /// Pfadauflösung), da `id` allein dafür nicht reicht (anders als bei
    /// `findMasterAssetItem`, das nur Top-Level-`MasterAssetItem`s
    /// durchsucht und daher hier NICHT weiterhilft).
    private func findNestedMasterAsset(id: UUID, in items: [MasterAssetItem]) -> (asset: ProjectAsset, originProjectName: String)? {
        func search(_ assets: [ProjectAsset]) -> ProjectAsset? {
            for asset in assets {
                if asset.id == id { return asset }
                if let children = asset.children, let found = search(children) {
                    return found
                }
            }
            return nil
        }
        for item in items {
            switch item {
            case .reference(let reference):
                guard let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient),
                      resolved.type == .folder,
                      let originProjectName = currentClient.projects.first(where: { $0.id == reference.projectId })?.name
                else { continue }
                if let found = search(resolved.children ?? []) {
                    return (found, originProjectName)
                }
            case .folder(let folder):
                if let found = findNestedMasterAsset(id: id, in: folder.items) {
                    return found
                }
            }
        }
        return nil
    }

    /// NEU (Türkis-Kinder, volle Asset-Funktionalität): Vereinheitlichtes
    /// `onDelete` für EIN Kind eines Ordner-Stammassets – analog zu
    /// `handleMasterItemDelete`/dem `onDelete` normaler Assets. Ist das
    /// angeklickte Asset Teil einer Mehrfachauswahl (mehr als nur es
    /// selbst), wird über `deleteSelectedNestedMasterAssets()` die GESAMTE
    /// Auswahl gelöscht (dort nach Ursprungsprojekt gruppiert, siehe dort,
    /// da eine Mehrfachauswahl theoretisch über zwei verschiedene
    /// Ordner-Stammassets unterschiedlicher Projekte hinweg entstehen
    /// kann). Ansonsten wird nur DIESES Asset direkt aus `originProject`
    /// entfernt – ohne Bestätigungsdialog, exakt wie bei normalen Assets
    /// (dort gibt es für einzelne Dateien/Ordner ebenfalls keinen extra
    /// Alert).
    private func handleNestedMasterAssetDelete(_ asset: ProjectAsset, originProject: Project) {
        if selectedNestedMasterAssetIDs.contains(asset.id), selectedNestedMasterAssetIDs.count > 1 {
            deleteSelectedNestedMasterAssets()
            return
        }
        projectManager.deleteAssets(assetIDs: [asset.id], from: originProject, in: client)
        selectedNestedMasterAssetIDs.remove(asset.id)
    }

    /// NEU: Rekursive Suche nach dem Ursprungsprojekt EINES
    /// Stammasset-Ordnerkinds – Gegenstück zu `findNestedMasterAsset`
    /// (liefert dort nur den Namen), hier direkt das `Project`-Objekt,
    /// damit `deleteSelectedNestedMasterAssets()` pro Ursprungsprojekt
    /// gruppieren kann.
    private func findNestedMasterAssetOriginProject(id: UUID, in items: [MasterAssetItem]) -> Project? {
        func contains(_ assets: [ProjectAsset]) -> Bool {
            for asset in assets {
                if asset.id == id { return true }
                if let children = asset.children, contains(children) { return true }
            }
            return false
        }
        for item in items {
            switch item {
            case .reference(let reference):
                guard let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient),
                      resolved.type == .folder,
                      let originProject = currentClient.projects.first(where: { $0.id == reference.projectId })
                else { continue }
                if contains(resolved.children ?? []) {
                    return originProject
                }
            case .folder(let folder):
                if let found = findNestedMasterAssetOriginProject(id: id, in: folder.items) {
                    return found
                }
            }
        }
        return nil
    }

    /// NEU (⌘+Backspace, siehe `keyboardShortcutButtons`): Löscht die
    /// aktuelle Mehrfachauswahl von Stammasset-Ordnerkindern. Anders als
    /// `deleteSelectedMasterItems()`/`deleteSelectedAssets()` (die immer
    /// innerhalb EINES Projekts arbeiten) muss hier zuerst nach
    /// Ursprungsprojekt gruppiert werden – die Auswahl kann (per Cmd-Klick
    /// über zwei verschiedene, im Stammasset-Bereich referenzierte Ordner
    /// hinweg) theoretisch Kinder aus zwei unterschiedlichen Projekten
    /// enthalten. `ProjectManager.deleteAssets` erwartet aber immer genau
    /// EIN Zielprojekt, daher ein separater Aufruf pro betroffenem Projekt.
    private func deleteSelectedNestedMasterAssets() {
        guard !selectedNestedMasterAssetIDs.isEmpty else { return }
        deleteNestedMasterAssets(selectedNestedMasterAssetIDs.ordered)
    }

    /// Der eigentliche Weg – mit übergebener ID-Liste, damit ihn auch das
    /// WIEDERHOLEN (⌘⇧Z) nehmen kann: Dort ist die Auswahl längst leer, die
    /// betroffenen Einträge sind aber dieselben.
    @discardableResult
    private func deleteNestedMasterAssets(_ ids: [UUID]) -> Bool {
        guard !ids.isEmpty else { return false }

        // NEU (Löschregel, 2026-09-30): Auch hier werden die PHYSISCHEN
        // Dateien angefasst – dieselbe Regel wie in `deleteSelectedAssets`
        // (unter 10 GB Papierkorb, darüber erst nach Vorwarnung).
        //
        // Die URLs werden hier eingesammelt, VOR dem Gruppieren nach
        // Ursprungsprojekt: Für das Löschen der Dateien ist es unerheblich, in
        // welchem Projekt ein Eintrag steht – gebraucht wird das Projekt nur
        // für den Modell-Zugriff weiter unten.
        let fileURLs = ids.compactMap { id -> [URL]? in
            guard let originProject = findNestedMasterAssetOriginProject(id: id, in: currentClient.masterAssetItems),
                  let asset = projectManager.findAsset(by: id, in: originProject.assets)
            else { return nil }
            // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Auch hier stand
            // `asset.allNestedFileURLs` – und bei einem STAMMASSET ist das
            // doppelt falsch: Die Datei liegt im Projektordner des
            // URSPRUNGSPROJEKTS, nicht in dem des gerade geöffneten. Dafür gibt
            // es bereits `resolveNestedURLs`/`masterAssetFileURL`.
            return resolveNestedURLs(asset, originProjectName: originProject.name)
        }
        .flatMap { $0 }

        // NEU (⌘Z, 2026-10-02): VOR dem Löschen einsammeln, welche Datei zu
        // welchem Eintrag gehört.
        let owners = collectFileOwners(for: Set(ids))

        // `false` heißt: Es wurde noch nichts gelöscht (die Vorwarnung ist zu
        // sehen) – dann darf auch kein Eintrag verschwinden.
        guard let outcome = deleteFilesIfAllowed(
            fileURLs,
            scope: .nestedAssets,
            nestedAssetIDs: ids
        ) else { return false }

        registerAssetsDeletionUndo(
            removedIDs: Set(ids),
            owners: owners,
            outcome: outcome,
            repeatDeletion: { self.deleteNestedMasterAssets(ids) }
        )

        removeNestedMasterAssetsFromModel(ids)
        return true
    }

    /// Nimmt die genannten Stammasset-Ordnerkinder aus ihren Ursprungsprojekten
    /// heraus – die Dateien sind da bereits im Papierkorb oder endgültig weg.
    ///
    /// Bewusst als eigener Schritt mit übergebener ID-Liste: Nach einer
    /// bestätigten Vorwarnung darf nicht erneut geprüft werden (sonst käme
    /// die Warnung immer wieder), und für den Modell-Zugriff muss jedes
    /// betroffene Ursprungsprojekt einzeln aufgelöst werden.
    private func removeNestedMasterAssetsFromModel(_ ids: [UUID]) {
        var idsByProject: [UUID: (project: Project, ids: Set<UUID>)] = [:]
        for id in ids {
            guard let originProject = findNestedMasterAssetOriginProject(id: id, in: currentClient.masterAssetItems) else { continue }
            idsByProject[originProject.id, default: (originProject, [])].ids.insert(id)
        }
        for (_, entry) in idsByProject {
            projectManager.deleteAssets(assetIDs: entry.ids, from: entry.project, in: client)
        }
        for id in ids {
            selectedNestedMasterAssetIDs.remove(id)
        }
    }

    /// NEU: Gruppiert die aktuelle Mehrfachauswahl von
    /// Stammasset-Ordnerkindern zu einem neuen ECHTEN Unterordner im
    /// jeweiligen Ursprungsprojekt – analog zum `onGroup` normaler Assets
    /// (inkl. automatisch geöffnetem Rename-Alert für den neuen Ordner).
    /// Bewusst NUR auf `allAssets` (die Geschwister-Ebene DIESES Aufrufs)
    /// beschränkt (`Set(allAssets...).intersection(...)`), analog zum
    /// Delete-Schutz oben – Gruppieren über zwei verschiedene
    /// Ursprungsordner hinweg ergibt inhaltlich ohnehin keinen Sinn.
    private func groupSelectedNestedMasterAssets(allAssets: [ProjectAsset], originProject: Project) {
        let idsToGroup = Set(allAssets.map(\.id)).intersection(selectedNestedMasterAssetIDs)
        guard idsToGroup.count > 1 else { return }
        let newFolderID = projectManager.groupAssetsIntoFolder(assetIDs: idsToGroup, in: originProject, in: client)
        selectedNestedMasterAssetIDs.subtract(idsToGroup)
        // BUGFIX (frische Daten nach Mutation, gleiches Muster wie beim
        // normalen `onGroup` über `getCurrentProject()`): `originProject`
        // ist eine unveränderliche Kopie von VOR der Mutation – der neue
        // Ordner wird daher über `currentClient` (liest live aus dem
        // ProjectManager) erneut aufgelöst.
        if let newFolderID,
           let freshOriginProject = currentClient.projects.first(where: { $0.id == originProject.id }),
           let newFolder = projectManager.findAsset(by: newFolderID, in: freshOriginProject.assets) {
            // GEÄNDERT (Inline-Umbenennen): Statt eines vorbefüllten Alerts
            // startet der neue Ordner direkt im Bearbeitungsmodus seiner
            // Kachel – der übernommene Name steht darin markiert bereit,
            // sodass man sofort lostippen kann. Wer ihn behalten will, klickt
            // einfach daneben und lässt ihn damit stehen.
            renamingAssetID = newFolder.id
        }
    }

    /// NEU (QuickLook): Analog zu `resolvedMasterAssetFileURL(forItemID:)`,
    /// aber für ein Stammasset-Ordnerkind statt eines Top-Level-Items –
    /// wird von `toggleQuickLook` als dritte Priorität nach
    /// `selectedAssetIDs`/`selectedMasterItemIDs` benutzt.
    private func resolvedNestedMasterAssetFileURL(forItemID id: UUID) -> URL? {
        guard let (asset, originProjectName) = findNestedMasterAsset(id: id, in: currentClient.masterAssetItems) else {
            return nil
        }
        let fileURL: URL? = asset.type == .folder
            ? resolveNestedURLs(asset, originProjectName: originProjectName).first
            : masterAssetFileURL(for: asset, originProjectName: originProjectName)
        guard let fileURL, fileURL.isFileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        return fileURL
    }

    // MARK: - Stammdateien-Feature: Drag & Drop Hilfsfunktion für mehrere Dateien

    /// NEU: Analog zu `getURLsForSelectedAssets`, aber für den
    /// clientweiten Stammasset-Baum – löst pro ausgewähltem Item
    /// (Referenz ODER Ordner) rekursiv über
    /// `masterAssetFileURL(for:originProjectName:)`/
    /// `resolveNestedURLs(_:originProjectName:)` die zugehörigen
    /// Datei-URLs auf.
    private func getURLsForSelectedMasterItems(clicked: MasterAssetItem, allItems: [MasterAssetItem]) -> [URL] {
        // Falls das gezogene Item NICHT in der aktuellen Auswahl enthalten
        // ist, nehmen wir nur dieses eine gezogene Item.
        let itemsToDrag: [MasterAssetItem]
        if selectedMasterItemIDs.contains(clicked.id) {
            itemsToDrag = allItems.filter { selectedMasterItemIDs.contains($0.id) }
        } else {
            itemsToDrag = [clicked]
        }
        return itemsToDrag.flatMap { urlsForMasterItem($0) }
    }

    /// Löst EIN Stammasset-Item rekursiv in alle enthaltenen physischen
    /// Datei-/Link-URLs auf. Für `.reference` über die bereits
    /// vorhandenen `masterAssetFileURL`/`resolveNestedURLs`-Helfer
    /// (Ursprungsprojekt kommt dabei von der Referenz selbst, NICHT vom
    /// aktuell geöffneten Projekt `project` dieser View); für `.folder`
    /// rekursiv über dessen `items` (ein virtueller Stammordner hat ja
    /// selbst keine eigene Datei-URL, analog zu `ProjectAsset`-Ordnern).
    private func urlsForMasterItem(_ item: MasterAssetItem) -> [URL] {
        switch item {
        case .reference(let reference):
            guard let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient) else { return [] }
            guard let originProjectName = currentClient.projects.first(where: { $0.id == reference.projectId })?.name else { return [] }
            if resolved.type == .folder {
                return resolveNestedURLs(resolved, originProjectName: originProjectName)
            } else if let url = masterAssetFileURL(for: resolved, originProjectName: originProjectName) {
                return [url]
            }
            return []
        case .folder(let folder):
            return folder.items.flatMap { urlsForMasterItem($0) }
        }
    }

    /// NEU (Stammdateien-Feature, QuickLook): Rekursive Suche nach EINEM
    /// `MasterAssetItem` (Referenz ODER Ordner) per `id` irgendwo im
    /// (potenziell verschachtelten) Stammasset-Baum – Gegenstück zu
    /// `findMasterAssetFolder(id:in:)` unten, das dort nur nach Ordnern
    /// sucht. Wird von `resolvedMasterAssetFileURL(forItemID:)` benutzt,
    /// um zur aktuellen Stammasset-Auswahl (`selectedMasterItemIDs`) das
    /// zugehörige Item aufzulösen.
    private func findMasterAssetItem(id: UUID, in items: [MasterAssetItem]) -> MasterAssetItem? {
        for item in items {
            if item.id == id { return item }
            if case .folder(let folder) = item, let found = findMasterAssetItem(id: id, in: folder.items) {
                return found
            }
        }
        return nil
    }

    /// NEU (Stammdateien-Feature, QuickLook): Analog zu
    /// `resolvedFileURL(for:)` unten, aber für ein Stammasset-Item
    /// (Referenz ODER virtueller Ordner) statt für ein normales
    /// `ProjectAsset` – wird von `toggleQuickLook` benutzt, sobald statt
    /// eines normalen Assets ein Stammasset ausgewählt ist
    /// (`selectedMasterItemIDs`). Nutzt die bereits vorhandene
    /// `urlsForMasterItem(_:)` (löst bei einem Ordner-Item automatisch
    /// die erste enthaltene Datei auf, exakt wie
    /// `openMasterAssetReference`), prüft die resultierende URL
    /// zusätzlich auf tatsächliche Existenz auf der Platte (gleiche
    /// Absicherung wie `resolvedFileURL(for:)`) und schließt reine
    /// Web-Links aus (`fileURL.isFileURL`), da QuickLook dafür ohnehin
    /// nicht greift.
    private func resolvedMasterAssetFileURL(forItemID id: UUID) -> URL? {
        guard let item = findMasterAssetItem(id: id, in: currentClient.masterAssetItems),
              let fileURL = urlsForMasterItem(item).first,
              fileURL.isFileURL,
              FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        return fileURL
    }

    // MARK: - Stammdateien-Feature: Gruppieren/Auflösen/Löschen (Punkt 4)

    /// NEU: Gruppiert die aktuelle Stammasset-Mehrfachauswahl zu einem
    /// neuen virtuellen Ordner – exakt dasselbe "danach automatisch
    /// umbenennen"-Verhalten wie beim `onGroup` normaler Assets (siehe
    /// dort): Der frisch erzeugte Ordner startet direkt im
    /// Bearbeitungsmodus seiner Kachel (`renamingMasterFolderID`),
    /// vorbefüllt mit dem automatisch generierten Namen. Ein Klick daneben
    /// lässt diesen Namen einfach stehen – genau der gewünschte Fallback,
    /// falls der Nutzer ihn doch behalten möchte.
    private func groupSelectedMasterItems() {
        let newFolderID = projectManager.groupMasterAssetItems(itemIDs: selectedMasterItemIDs.asSet, client: client)
        selectedMasterItemIDs.removeAll()
        if let newFolderID,
           let newFolder = findMasterAssetFolder(id: newFolderID, in: currentClient.masterAssetItems) {
            renamingMasterFolderID = newFolder.id
        }
    }

    /// NEU: Rekursive Suche nach EINEM `MasterAssetFolder` per `id`
    /// irgendwo im (potenziell verschachtelten) Stammasset-Baum – wird
    /// von `groupSelectedMasterItems` gebraucht, um den frisch erzeugten
    /// Ordner für den automatischen Rename-Alert wiederzufinden.
    private func findMasterAssetFolder(id: UUID, in items: [MasterAssetItem]) -> MasterAssetFolder? {
        for item in items {
            switch item {
            case .folder(let folder):
                if folder.id == id { return folder }
                if let found = findMasterAssetFolder(id: id, in: folder.items) { return found }
            case .reference:
                continue
            }
        }
        return nil
    }

    /// NEU: Löst einen virtuellen Stammordner nicht-destruktiv auf (seine
    /// `items` rutschen an seine Position nach). Dünner, rein
    /// dokumentierender Wrapper um `ProjectManager.ungroupMasterAssetFolder`
    /// – analog zum `onUngroup` normaler Assets, das ebenfalls nur direkt
    /// durchreicht.
    private func ungroupMasterFolder(_ folder: MasterAssetFolder) {
        projectManager.ungroupMasterAssetFolder(folderID: folder.id, client: client)
    }

    /// NEU: Vereinheitlichtes `onDelete` für EINE Stammasset-Kachel
    /// (Referenz ODER Ordner). Ist das angeklickte Item Teil einer
    /// aktiven Mehrfachauswahl (mehr als nur es selbst), wird die
    /// GESAMTE Auswahl in einem Rutsch über `removeMasterAssetItems`
    /// entfernt – unabhängig davon, ob sie Referenzen, Ordner oder eine
    /// Mischung aus beidem enthält, ohne Einzel-Bestätigung. Ist es eine
    /// EINZELNE Kachel (keine aktive Mehrfachauswahl), gilt weiterhin die
    /// bisherige Sonderregel für Ordner: Eine einzelne Referenz wird
    /// sofort entfernt, ein einzelner Ordner löst stattdessen nur den
    /// bereits vorhandenen Bestätigungsdialog aus
    /// (`masterFolderToDelete`/`showingDeleteMasterFolderConfirm`) statt
    /// sofort zu löschen.
    private func handleMasterItemDelete(_ item: MasterAssetItem) {
        if selectedMasterItemIDs.contains(item.id), selectedMasterItemIDs.count > 1 {
            projectManager.removeMasterAssetItems(itemIDs: selectedMasterItemIDs.asSet, client: client)
            selectedMasterItemIDs.removeAll()
            return
        }

        switch item {
        case .reference(let reference):
            projectManager.removeAssetFromMasterAssets(assetID: reference.assetId, client: client)
            selectedMasterItemIDs.removeAll()
        case .folder(let folder):
            masterFolderToDelete = folder
            showingDeleteMasterFolderConfirm = true
        }
    }

    /// NEU (⌘+Backspace, siehe `keyboardShortcutButtons`): Löscht die
    /// aktuelle Stammasset-Mehrfachauswahl komplett, unabhängig vom Typ
    /// der einzelnen Items (siehe `handleMasterItemDelete` für die
    /// Einzel-Kachel-Variante inkl. Ordner-Ausnahme).
    private func deleteSelectedMasterItems() {
        guard !selectedMasterItemIDs.isEmpty else { return }
        projectManager.removeMasterAssetItems(itemIDs: selectedMasterItemIDs.asSet, client: client)
        selectedMasterItemIDs.removeAll()
    }

    // MARK: - Allgemeine Hilfsfunktionen
    
    private func getCurrentProject() -> Project? {
        guard let c = projectManager.clients.first(where: { $0.id == client.id }),
              let p = c.projects.first(where: { $0.id == project.id }) else { return nil }
        return p
    }
    
    // BUGFIX: `client`/`project` sind unveränderliche Structs, die
    // ContentView beim Erzeugen dieser View übergeben hat. Wird der Kunde
    // oder das Projekt WÄHREND diese View sichtbar ist umbenannt
    // (Kontextmenü in Sidebar/ProjectListView), ändert sich dadurch nur
    // `projectManager.clients` – die Kopien in `client`/`project` bleiben
    // mit dem ALTEN Namen stehen, bis ContentView diese View mit frischen
    // Werten neu erzeugt (was bei reiner Umbenennung nicht automatisch
    // passiert). Jede Pfadbildung, die weiterhin `client.name`/
    // `project.name` verwendet hätte, würde deshalb den falschen (bereits
    // umbenannten) Ordner suchen. Diese beiden Hilfsgrößen lesen den
    // aktuellen Stand stattdessen live aus dem ProjectManager nach und
    // werden überall dort verwendet, wo der Name in einen Dateisystem-Pfad
    // einfließt oder angezeigt wird.
    private var currentClient: Client {
        projectManager.clients.first(where: { $0.id == client.id }) ?? client
    }
    
    private var currentProjectName: String {
        getCurrentProject()?.name ?? project.name
    }
    
    private func openPremiereProject() {
        // ⚠️ GEÄNDERT (2026-10-03): Die Suche nach der `.prproj`-Datei liegt
        // jetzt in `FileSystemService.premiereProjectURL` – es gibt seit dem
        // Doppelklick in der Projektliste ZWEI Wege, die sie brauchen, und beide
        // müssen dieselbe finden.
        guard let file = FileSystemService.shared.premiereProjectURL(
            clientName: currentClient.name,
            projectName: currentProjectName
        ) else { return }

        // ⚠️ Über `ExternalOpener`: Der Start von Premiere Pro dauert Sekunden –
        // hier stand die Oberfläche vorher genau so lange (gemeldet als „es
        // ruckelt, bis das andere Programm offen ist").
        ExternalOpener.open(file)
    }
    
    private func openAsset(_ asset: ProjectAsset) {
        if asset.type == .link {
            var urlString = asset.pathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlString.lowercased().hasPrefix("http://") && !urlString.lowercased().hasPrefix("https://") {
                urlString = "https://" + urlString
            }
            if let url = URL(string: urlString) {
                ExternalOpener.open(url)
            }
        } else {
            guard let overallURL = BookmarkService.shared.overallFolderURL else { return }
            
            // BUGFIX: siehe Kommentar bei `currentClient`.
            let fileURL = overallURL
                .appendingPathComponent(currentClient.name, isDirectory: true)
                .appendingPathComponent(currentProjectName, isDirectory: true)
                .appendingPathComponent(asset.pathOrURL)
            
            if FileManager.default.fileExists(atPath: fileURL.path) {
                ExternalOpener.open(fileURL)
            }
        }
    }
    
    /// Das Kachel-Rechteck der Datei, die die Vorschau zeigt – in
    /// BILDSCHIRM-Koordinaten (so, wie die Kachel sie meldet, siehe
    /// `TileScreenFrameProbe`).
    ///
    /// ⚠️ DIE REIHENFOLGE IST ENTSCHEIDEND: Es wird ZUERST die AKTUELLE Auswahl
    /// befragt, und der gemerkte `quickLookSourceID` nur als Rückfall benutzt.
    ///
    /// Der Grund: Man kann eine Datei anschauen und dabei mit den PFEILTASTEN
    /// weiterblättern. Dabei öffnet die neue Datei erneut (der Hook oben feuert
    /// jedes Mal), die Auswahl wandert mit – der gemerkte Wert bleibt aber der
    /// alte. Wäre er die erste Wahl, wüchse die Vorschau beim Wechsel aus der
    /// falschen Kachel auf und ginge beim Schließen dorthin zurück, wo man
    /// gerade NICHT mehr war.
    ///
    /// Wird keine Kachel gefunden (z. B. weil sie gerade nicht gebaut ist),
    /// kommt `nil` zurück – dann öffnet die Vorschau ohne Bewegung, statt zu
    /// raten.
    private var quickLookSourceRect: NSRect? {
        guard let id = quickLookAnchorID else { return nil }
        return tileFrames.rect(for: id)
    }

    /// PERF (2026-10-11): Das EINE Asset, aus dem die Vorschau wächst –
    /// dieselbe Reihenfolge, die `quickLookSourceRect` schon vorher benutzt
    /// hat (Auswahl zuerst, gemerkte ID nur als Rückfall). Ausgelagert, weil
    /// die Angabe jetzt an ZWEI Stellen gebraucht wird: hier für den Abruf und
    /// in `quickLookProbeIDs` für die Frage, welche Kachel ihr Rechteck überhaupt
    /// melden muss. Zwei getrennte Kopien dieser Regel würden früher oder
    /// später auseinanderlaufen.
    private var quickLookAnchorID: UUID? {
        selectedAssetIDs.first
            ?? selectedMasterItemIDs.first
            ?? selectedNestedMasterAssetIDs.first
            ?? quickLookSourceID
            ?? lastClickedAssetID
    }

    /// PERF (2026-10-11): Die Kacheln, die ihr Bildschirm-Rechteck melden
    /// müssen – also die, deren Wert überhaupt jemand liest.
    ///
    /// ⚠️ WAS HIER VORHER PASSIERTE: Der Melder (`TileScreenFrameProbe`, eine
    /// echte `NSView`) hing an JEDER sichtbaren Kachel – bei einem großen
    /// Projekt sind das schnell vierzig. Jede davon kostete einen AppKit-View,
    /// eine Scroll-Beobachtung am Clip-View und zwei Koordinaten-Umrechnungen
    /// bei jedem Layout- und jedem Scroll-Schritt. Gebraucht wird der Wert aber
    /// immer nur für EINE Kachel: die, aus der die Vorschau aufwächst (siehe
    /// `quickLookSourceRect`).
    ///
    /// Die beiden NACHBARN kommen dazu, weil man mit den Pfeiltasten durch die
    /// Dateien blättern kann, während die Vorschau offen ist: Die Auswahl
    /// wandert dann in Ein-Schritten weiter, und der nächste Schritt muss sein
    /// Rechteck bereits gemeldet haben, damit das Vorschaubild auch beim
    /// Weiterblättern aus der richtigen Kachel wächst. Mit dem Anker plus
    /// einem Nachbarn in jede Richtung bleibt dieses Verhalten erhalten –
    /// aus vierzig Meldern werden drei.
    private func quickLookProbeIDs(currentProject: Project) -> Set<UUID> {
        guard let anchor = quickLookAnchorID else { return [] }
        var ids: Set<UUID> = [anchor]

        let visible = visibleFlattenedAssets(currentProject: currentProject)
        guard let index = visible.firstIndex(where: { $0.id == anchor }) else { return ids }

        if index > 0 { ids.insert(visible[index - 1].id) }
        if index + 1 < visible.count { ids.insert(visible[index + 1].id) }
        return ids
    }

    private func toggleQuickLook() {
        // ROBUSTHEITS-FIX: Bisher wurde ausschließlich anhand des eigenen
        // `quickLookURL`-States entschieden, ob geöffnet oder geschlossen
        // werden soll. Schließt sich das QuickLook-Panel aber auf einem
        // anderen Weg als über diese Funktion (z.B. weil es beim Tippen/
        // Backspacen während der Suche den Fokus verliert und dadurch
        // automatisch zuklappt, ohne dass SwiftUIs Binding zuverlässig auf
        // `nil` zurückgesetzt wird), blieb `quickLookURL` fälschlich
        // gesetzt. Ein erneuter Leertaste-Druck landete dann im
        // "schließen"-Zweig und setzte nur einen bereits unsichtbaren
        // State zurück – spürbar als "es passiert gar nichts". Wir fragen
        // deshalb zusätzlich das tatsächliche Panel, ob es gerade wirklich
        // sichtbar ist, statt uns blind auf `quickLookURL` zu verlassen.
        let panelIsActuallyVisible = QLPreviewPanel.sharedPreviewPanelExists()
            && (QLPreviewPanel.shared()?.isVisible ?? false)
        
        if panelIsActuallyVisible {
            quickLookURL = nil
            return
        }
        
        // NEU (Stammdateien-Feature): War bisher komplett unberücksichtigt
        // – QuickLook schaute ausschließlich auf `selectedAssetIDs`
        // (normale Assets), eine Auswahl im Stammasset-Bereich
        // (`selectedMasterItemIDs`) wurde hier schlicht ignoriert, die
        // Leertaste löste dafür nur einen Beep aus. Beide Auswahl-Sets
        // schließen sich gegenseitig aus (ein Klick im einen Bereich
        // leert jeweils den anderen, siehe `handleAssetClick`/
        // `handleMasterItemClick`) – daher reicht hier ein einfacher
        // Vorrang für `selectedMasterItemIDs`, sobald `selectedAssetIDs`
        // leer ist. Läuft separat über `resolvedMasterAssetFileURL(...)`
        // (siehe dort), weil die Pfadauflösung beim Stammasset – anders
        // als bei `resolvedFileURL(for:)` – nicht `currentProjectName`,
        // sondern das jeweilige URSPRUNGSPROJEKT der Referenz braucht.
        if selectedAssetIDs.isEmpty,
           let selectedMasterID = selectedMasterItemIDs.first,
           let fileURL = resolvedMasterAssetFileURL(forItemID: selectedMasterID) {
            quickLookSourceID = selectedMasterID
            // Gleicher "erst nil, dann async setzen"-Trick wie unten,
            // gleicher Grund (siehe dortiger Kommentar).
            if quickLookURL != nil {
                quickLookURL = nil
            }
            DispatchQueue.main.async {
                quickLookURL = fileURL
            }
            return
        }

        // NEU (Türkis-Kinder, volle Asset-Funktionalität): Dritte Priorität
        // – eine Auswahl INNERHALB eines im Stammasset-Bereich
        // referenzierten Ordners (`selectedNestedMasterAssetIDs`). Schließt
        // sich mit den beiden Sets oben gegenseitig aus (siehe
        // `handleAssetClick`/`handleMasterItemClick`/
        // `handleNestedMasterAssetClick`), daher reicht auch hier ein
        // einfacher Vorrang, sobald die beiden anderen leer sind.
        if selectedAssetIDs.isEmpty,
           selectedMasterItemIDs.isEmpty,
           let selectedNestedID = selectedNestedMasterAssetIDs.first,
           let fileURL = resolvedNestedMasterAssetFileURL(forItemID: selectedNestedID) {
            quickLookSourceID = selectedNestedID
            if quickLookURL != nil {
                quickLookURL = nil
            }
            DispatchQueue.main.async {
                quickLookURL = fileURL
            }
            return
        }
        
        // ZUSATZ-FIX: `currentProj.assets.first(where:)` durchsuchte bisher nur
        // die oberste Ebene (derselbe Bug-Typ wie Bug 2/5). Lag das ausgewählte
        // Asset innerhalb eines (auch eingeklappten) Ordners, schlug die Suche
        // lautlos fehl und der else-Zweig löste nur einen Beep aus — QuickLook
        // öffnete sich für Kind-Assets nie. Fix: die bereits vorhandene,
        // rekursive `projectManager.findAsset(by:in:)` verwenden.
        //
        // GEÄNDERT (Schritt 5, Pfeiltasten-Navigation): Die eigentliche
        // URL-Auflösung (Typ-Check + Client-/Projektordner + `pathOrURL` +
        // Existenzcheck) steckte hier bisher komplett inline. Jetzt
        // ausgelagert in `resolvedFileURL(for:)` (siehe dort), damit sowohl
        // diese Funktion als auch `selectAdjacentAsset` dieselbe Logik
        // verwenden und nicht unabhängig voneinander auseinanderlaufen
        // können.
        guard let selectedID = selectedAssetIDs.first,
              let currentProj = getCurrentProject(),
              let selectedAsset = projectManager.findAsset(by: selectedID, in: currentProj.assets),
              let fileURL = resolvedFileURL(for: selectedAsset) else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return
        }
        
        // War `quickLookURL` trotz unsichtbarem Panel noch auf genau diese
        // (oder eine andere) URL gesetzt, erkennt SwiftUI eine reine
        // erneute Zuweisung u.U. nicht als Änderung, wenn beide Werte
        // gleich sind -> das Panel würde sich nicht neu öffnen. Deshalb
        // zuerst hart auf `nil` zurücksetzen und erst im nächsten Runloop-
        // Tick die eigentliche URL setzen, damit ein echter Wertwechsel
        // (nil -> URL) stattfindet.
        if quickLookURL != nil {
            quickLookURL = nil
        }
        quickLookSourceID = selectedAsset.id
        DispatchQueue.main.async {
            quickLookURL = fileURL
        }
    }

    // MARK: - Pfeiltasten-Navigation: Anker verschieben

    /// NEU (Schritt 4, Pfeiltasten-Navigation): Springt vom aktuellen
    /// Anker (`lastClickedAssetID`, siehe `anchorAssetIndex`, Schritt 3)
    /// zum nächsten sichtbaren Asset in `direction` (-1 = Pfeil links,
    /// +1 = Pfeil rechts) innerhalb von `visibleFlattenedAssets`
    /// (Schritt 2) – also exakt der Reihenfolge, die auch optisch im
    /// `FlowLayout` erscheint.
    ///
    /// Rückgabewert: `true`, wenn ein Anker vorhanden war und die Funktion
    /// die Navigation damit inhaltlich übernommen hat (auch wenn am Rand
    /// der Liste nur ein Beep ausgelöst wurde) – `false`, wenn mangels
    /// Anker (noch nichts angeklickt, oder der Anker ist aktuell gar
    /// nicht sichtbar) gar nichts getan wurde. Der Aufrufer
    /// (`handleAssetSearchKeyEvent`, Schritt 6) nutzt genau das, um bei
    /// `false` das Tastatur-Event unangetastet durchzureichen
    /// (`return event`) statt es sinnlos zu verschlucken.
    @discardableResult
    private func selectAdjacentAsset(direction: Int) -> Bool {
        guard let currentProject = getCurrentProject() else { return false }
        let visible = visibleFlattenedAssets(currentProject: currentProject)
        guard let anchorIndex = anchorAssetIndex(in: visible) else { return false }

        // Gleiche Prüfung wie zu Beginn von `toggleQuickLook`: Ist das
        // QuickLook-Panel gerade tatsächlich sichtbar, werden beim
        // Weiterlaufen Ordner und Links übersprungen (die haben ohnehin
        // keine eigene Vorschau, siehe die entsprechenden Guards dort) –
        // so landet man beim Durchblättern nie "aus Versehen" auf einem
        // Element, an dem die Vorschau kommentarlos abbrechen würde.
        // Ist das Panel NICHT offen, springt der `while`-Lauf unten dank
        // dieser Bedingung normal zum nächsten sichtbaren Element,
        // unabhängig vom Typ.
        let panelIsActuallyVisible = QLPreviewPanel.sharedPreviewPanelExists()
            && (QLPreviewPanel.shared()?.isVisible ?? false)

        var index = anchorIndex
        var target: ProjectAsset?
        while true {
            index += direction
            guard visible.indices.contains(index) else { break }
            let candidate = visible[index]
            if panelIsActuallyVisible, candidate.type == .link || candidate.type == .folder {
                continue
            }
            target = candidate
            break
        }

        // Rand der Liste erreicht (kein weiteres passendes Element in
        // diese Richtung) -> Beep, KEIN Wrap-Around – konsistent mit dem
        // bestehenden Beep-Verhalten in `toggleQuickLook`.
        guard let target else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return true
        }

        selectedAssetIDs = OrderedSelection([target.id])
        lastClickedAssetID = target.id
        focusedAssetID = target.id

        // Läuft gerade eine Suche, zählt das neue Ziel-Asset als "per
        // Klick ausgewählt" (siehe `searchSelectionActive`-Dokumentation
        // in `handleAssetClick`/`handleAssetSearchKeyEvent`) – exakt das
        // Verhalten, das auch ein echter Mausklick auf ein gefiltertes
        // Ergebnis auslöst, damit die Leertaste danach QuickLook öffnet
        // statt am Suchtext weiterzutippen.
        if !assetSearchQuery.isEmpty {
            searchSelectionActive = true
        }

        // War QuickLook offen (s.o.) und das gefundene Ziel previewbar
        // (durch das Überspringen von Ordnern/Links oben ohnehin
        // garantiert, hier zusätzlich defensiv geprüft – dieselbe
        // Guard-Kombination wie in `toggleQuickLook`), wird die
        // Vorschau-URL direkt auf das neue Ziel gesetzt. Der dortige
        // "erst nil, dann async setzen"-Trick ist hier NICHT nötig, weil
        // sich die URL durch die Navigation tatsächlich ändert (kein
        // SwiftUI-"gleicher Wert wird ignoriert"-Problem) – das Binding
        // aktualisiert die Panel-Vorschau automatisch.
        if panelIsActuallyVisible, let fileURL = resolvedFileURL(for: target) {
            quickLookURL = fileURL
        }

        return true
    }

    /// NEU (Schritt 5, Pfeiltasten-Navigation): Zentral ausgelagerte
    /// URL-Auflösung für QuickLook-fähige Assets – vorher steckte diese
    /// Logik (Typ-Check + Client-/Projektordner + `pathOrURL` +
    /// Existenzcheck) nur inline in `toggleQuickLook`. Jetzt gemeinsam von
    /// `toggleQuickLook` UND `selectAdjacentAsset` verwendet, damit sich
    /// die Pfadlogik künftig nicht an zwei Stellen unabhängig
    /// weiterentwickelt (und z.B. auseinanderläuft, falls sich die
    /// Ordnerstruktur einmal ändert).
    ///
    /// Liefert `nil`, wenn das Asset gar keine eigene Vorschau-Datei
    /// besitzt (Ordner/Link, siehe `getURLForAsset`), der "Overall Folder"
    /// nicht gebookmarkt ist, oder die resultierende Datei auf der Platte
    /// tatsächlich nicht (mehr) existiert.
    private func resolvedFileURL(for asset: ProjectAsset) -> URL? {
        guard asset.type != .link,
              asset.type != .folder,
              let overallURL = BookmarkService.shared.overallFolderURL else {
            return nil
        }

        // BUGFIX: siehe Kommentar bei `currentClient`.
        let fileURL = overallURL
            .appendingPathComponent(currentClient.name, isDirectory: true)
            .appendingPathComponent(currentProjectName, isDirectory: true)
            .appendingPathComponent(asset.pathOrURL)

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        return fileURL
    }
    
    // MARK: - Type-to-Search: Tastatur-Erfassung
    
    /// NEU: Installiert einen lokalen `NSEvent`-Monitor für `.keyDown`, der
    /// die Tastatureingaben für die Type-to-Search abfängt – siehe
    /// Begründung beim `assetSearchKeyMonitor`-State oben. Läuft nur,
    /// solange diese View sichtbar ist (`.onAppear`/`.onDisappear`, exakt
    /// dasselbe Lebenszyklus-Muster wie `activityMonitor`/
    /// `AppActivityMonitor`).
    private func startAssetSearchKeyMonitor() {
        guard assetSearchKeyMonitor == nil else { return } // bereits gestartet
        assetSearchKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleAssetSearchKeyEvent(event)
        }
    }
    
    /// Beendet den Monitor wieder (siehe `.onDisappear`).
    private func stopAssetSearchKeyMonitor() {
        if let assetSearchKeyMonitor {
            NSEvent.removeMonitor(assetSearchKeyMonitor)
        }
        assetSearchKeyMonitor = nil
    }
    
    /// Verarbeitet ein einzelnes `.keyDown`-Event für die Type-to-Search.
    /// Gibt das Event unverändert zurück, wenn es NICHT verbraucht werden
    /// soll (normale Weiterverarbeitung – z.B. während ein Alert/Popover
    /// mit eigenem Textfeld offen ist, oder bei ⌘/⌃/⌥-Tastenkombinationen
    /// wie ⌘+Backspace), oder `nil`, wenn die Suche das Event vollständig
    /// übernommen hat.
    private func handleAssetSearchKeyEvent(_ event: NSEvent) -> NSEvent? {
        // NEU (Dokumenten-Viewer): Ein unmodifiziertes X über einem Viewer
        // gehört dem Viewer und MUSS hier vor jeder Suchverarbeitung
        // ankommen. Die Entscheidung fällt in derselben gemeinsamen
        // Zuständigkeitsprüfung wie im eigenen Viewer-Monitor; dadurch ist
        // das Ergebnis unabhängig von der Reihenfolge der Monitore.
        if MainActor.assumeIsolated({
            DocumentViewerInputRouter.shared.handleKeyEventIfNeeded(event)
        }) {
            return nil
        }

        // Local monitors see every window before its text editor receives the
        // event. Only a visible project in the active window may type-to-search.
        guard isViewVisible,
              assetSearchInputScope.accepts(event, keyWindow: NSApp.keyWindow),
              NSApp.modalWindow == nil else { return event }

        // Während ein Alert/Popover mit eigenem Textfeld offen ist ODER gerade
        // ein Name direkt in einer Kachel bearbeitet wird, nichts abfangen –
        // sonst könnte man dort nicht mehr normal tippen (das getippte Zeichen
        // würde stattdessen die Asset-Suche füllen).
        guard renamingAssetID == nil, renamingMasterFolderID == nil,
              !showingLinkAlert, !showingAddPopover else {
            return event
        }
        
        // ⌘/⌃/⌥-Kombinationen unberührt lassen, damit bestehende
        // Tastenkombinationen (z.B. ⌘+Backspace zum Löschen, ⌘+A zum
        // Markieren des ganzen Suchtexts – siehe der versteckte Button mit
        // .keyboardShortcut("a", ...) weiter unten im Body) weiterhin
        // normal funktionieren. GRUND, warum ⌘+A NICHT hier im Monitor
        // selbst abgefangen wird (das wurde zunächst versucht): ⌘-
        // Tastenkombinationen laufen unter macOS über performKeyEquivalent()
        // der Fenster-Ebene, nicht über den normalen keyDown-Pfad – ein
        // `return nil` hier verhindert zwar theoretisch die Weiterleitung,
        // aber zuverlässig ausgelöst wird ⌘+A (genau wie ⌘+Backspace)
        // stattdessen über einen unsichtbaren Button mit .keyboardShortcut(),
        // der wie ein Menüpunkt direkt beim Fenster registriert ist.
        // Shift bleibt bewusst erlaubt (Großschreibung).
        let blockingModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockingModifiers).isEmpty else {
            return event
        }
        
        switch event.keyCode {
        case 51: // Backspace/Delete
            guard !assetSearchQuery.isEmpty else { return event }
            // NEU: War der gesamte Suchtext per ⌘+A "ausgewählt", löscht
            // dieses Backspace ihn komplett statt nur das letzte Zeichen.
            if searchQueryAllSelected {
                assetSearchQuery = ""
                searchQueryAllSelected = false
                searchSelectionActive = false
                return nil
            }
            assetSearchQuery.removeLast()
            // Suchtext komplett geleert -> "halber" Modus (siehe
            // `searchSelectionActive`) endet, Leertaste verhält sich
            // danach wieder ganz normal (kein aktiver Suchkontext mehr).
            if assetSearchQuery.isEmpty {
                searchSelectionActive = false
            }
            return nil
        case 53: // Escape
            guard !assetSearchQuery.isEmpty else { return event }
            assetSearchQuery = ""
            searchSelectionActive = false
            searchQueryAllSelected = false
            return nil
        case 49: // Leertaste
            // GEÄNDERT: Solange schon eine Suche läuft UND noch keines der
            // gefilterten Assets per Mausklick ausgewählt wurde, zählt die
            // Leertaste als Teil des Suchtexts (analog zum Finder-
            // Verhalten). Sobald aber während einer aktiven Suche eines der
            // übrig gebliebenen Assets angeklickt wurde
            // (`searchSelectionActive == true`), öffnet Leertaste ab da
            // wieder QuickLook – alle anderen Tasten filtern derweil
            // unverändert weiter (siehe `default`-Case unten). Ist gar
            // keine Suche aktiv, öffnet Space ebenfalls weiterhin QuickLook
            // wie bisher.
            searchQueryAllSelected = false
            if !assetSearchQuery.isEmpty && !searchSelectionActive {
                assetSearchQuery.append(" ")
            } else {
                toggleQuickLook()
            }
            return nil
        case 123, 124: // Pfeil links / Pfeil rechts
            // BUGFIX: Pfeiltasten liefern über `event.characters` Zeichen aus
            // dem Private-Use-Bereich (z.B. NSLeftArrowFunctionKey = U+F702),
            // die NICHT in `.controlCharacters` enthalten sind. Ohne diesen
            // eigenen Case fielen sie deshalb unten in den `default`-Zweig
            // durch und wurden dort fälschlich als "normales" getipptes
            // Zeichen an `assetSearchQuery` angehängt – sichtbar als
            // kryptische Glyphen in der Suchleiste.
            //
            // Vor-/Zurück-Navigation zwischen Assets (Schritt 6 des Plans):
            // `selectAdjacentAsset` liefert `false` zurück, wenn mangels
            // Anker (`lastClickedAssetID`) gar nichts zu navigieren war –
            // in dem Fall wird das Event unverändert durchgereicht
            // (`return event`), statt es sinnlos zu verschlucken. Konnte
            // navigiert werden, ist das Event vollständig verbraucht
            // (`return nil`).
            let direction = event.keyCode == 123 ? -1 : 1
            let didNavigate = selectAdjacentAsset(direction: direction)
            return didNavigate ? nil : event
        default:
            // Alle anderen druckbaren Zeichen (Buchstaben, Ziffern, Umlaute,
            // Satzzeichen) – Steuerzeichen (Funktionstasten usw., siehe auch
            // die Pfeiltasten-Sonderbehandlung oben) werden ignoriert und
            // normal weitergereicht.
            guard let characters = event.characters, !characters.isEmpty,
                  characters.rangeOfCharacter(from: .controlCharacters) == nil else {
                return event
            }
            // NEU: War der gesamte Suchtext per ⌘+A "ausgewählt", ersetzt
            // das Tippen eines neuen Zeichens den kompletten Suchtext
            // (analog zu einem echten Textfeld) statt ihn nur anzuhängen.
            if searchQueryAllSelected {
                assetSearchQuery = characters
                searchQueryAllSelected = false
            } else {
                assetSearchQuery.append(characters)
            }
            return nil
        }
    }
    
    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Wähle Dateien oder Ordner für das Projekt aus"
        
        if panel.runModal() == .OK {
            projectManager.insertExternalAssets(urls: panel.urls, target: .end, in: project, in: client)
        }
    }
    
    private func handleDroppedItems(_ urls: [URL]) {
        var externalURLs: [URL] = []
        for url in urls {
            // Preserve the existing behavior when dragging a master asset
            // back into its project; only external URLs go to the importer.
            if url.isFileURL, let reference = masterAssetReference(forDroppedURL: url) {
                projectManager.moveMasterAssetIntoProject(assetID: reference.assetId, targetProject: project, client: client)
                projectManager.removeAssetFromMasterAssets(assetID: reference.assetId, client: client)
            } else {
                externalURLs.append(url)
            }
        }
        projectManager.insertExternalAssets(urls: externalURLs, target: .end, in: project, in: client)
    }

    /// NEU (Stammdateien-Feature, Drag & Drop "raus" in dieses Projekt):
    /// Löst zu einer gedroppten Datei-URL die zugehörige
    /// `MasterAssetReference` auf, FALLS diese URL aktuell zu einem der
    /// clientweiten Stammassets gehört – Gegenstück zu
    /// `handleAssetsDroppedOntoMasterSection` unten (dort die andere
    /// Richtung: normales Asset -> Stammasset-Bereich). Bewusst NUR
    /// `.reference`-Fälle (keine virtuellen Stammordner) – ein kompletter
    /// Ordner soll weiterhin nur über das bestehende Kontextmenü ("Ganzen
    /// Ordner in dieses Projekt verschieben") bewegt werden.
    private func masterAssetReference(forDroppedURL url: URL) -> MasterAssetReference? {
        func search(_ items: [MasterAssetItem]) -> MasterAssetReference? {
            for item in items {
                switch item {
                case .reference(let ref):
                    guard let resolved = projectManager.resolvedMasterAsset(for: ref, in: currentClient),
                          let originProjectName = currentClient.projects.first(where: { $0.id == ref.projectId })?.name,
                          let resolvedURL = masterAssetFileURL(for: resolved, originProjectName: originProjectName)
                    else { continue }
                    if resolvedURL.standardizedFileURL == url.standardizedFileURL {
                        return ref
                    }
                case .folder(let folder):
                    if let found = search(folder.items) { return found }
                }
            }
            return nil
        }
        return search(currentClient.masterAssetItems)
    }

    /// NEU (Stammdateien-Feature, Drag & Drop "rein" aus den normalen
    /// Assets): Wird von `masterAssetSection`s `.dropDestination(...)`
    /// aufgerufen, sobald eine oder mehrere Datei-Kacheln aus dem
    /// normalen Asset-Bereich auf den Stammasset-Bereich gezogen werden.
    /// Bewusst NUR Dateien – Ordner werden übersprungen (`asset.type !=
    /// .folder`), analog zum bereits bestehenden "+"-Kontextmenüpunkt
    /// (`onAddToMasterAsset`), der ebenfalls nur Einzel-Assets erlaubt.
    private func handleAssetsDroppedOntoMasterSection(_ urls: [URL]) {
        guard let currentProject = getCurrentProject() else { return }
        for url in urls {
            guard let asset = findAsset(forDroppedURL: url, in: currentProject.assets),
                  asset.type != .folder else { continue }
            projectManager.addAssetToMasterAssets(assetID: asset.id, project: currentProject, client: client)
        }
    }

    /// NEU (Stammdateien-Feature, Drag & Drop "rein" aus den normalen
    /// Assets): Rekursive Suche nach dem `ProjectAsset`, dessen
    /// aufgelöste Datei-URL (via `getURLForAsset`) mit einer gedroppten
    /// URL übereinstimmt – Gegenstück zu `ProjectManager.findAsset(by:
    /// in:)` (das nach `id` statt nach URL sucht; beim Droppen kennen wir
    /// aber nur die URL, keine `id`).
    private func findAsset(forDroppedURL url: URL, in assets: [ProjectAsset]) -> ProjectAsset? {
        for asset in assets {
            if asset.type == .folder {
                if let found = findAsset(forDroppedURL: url, in: asset.children ?? []) {
                    return found
                }
                continue
            }
            if let assetURL = getURLForAsset(asset), assetURL.standardizedFileURL == url.standardizedFileURL {
                return asset
            }
        }
        return nil
    }
    
    private func getURLForAsset(_ asset: ProjectAsset) -> URL? {
        // GEÄNDERT (Startup-Preload, 2026-09-29): Die Auflösung liegt jetzt
        // in `FileSystemService.assetURL(for:clientName:projectName:)` –
        // dieselbe Funktion benutzt der `StartupPreloader`. Das ist kein
        // Aufräumen, sondern der Kern der Sache: Der Preloader hatte
        // `ProjectAsset.resolvedURL` benutzt, und das löst einen reinen
        // Dateinamen gegen das ARBEITSVERZEICHNIS des Prozesses auf
        // (`.../Containers/<Bundle-ID>/Data/`) statt gegen den
        // Projektordner – `pathOrURL` enthält nämlich NUR den Dateinamen
        // (nachgemessen: alle 1791 Datei-Assets). Mit zwei getrennten
        // Implementierungen konnte das auseinanderlaufen; mit einer kann es
        // das nicht mehr.
        FileSystemService.shared.assetURL(
            for: asset,
            clientName: currentClient.name,
            projectName: currentProjectName
        )
    }
    
    /// Liefert die URL, die als `currentURL`/Icon-Vorschau für ein Asset verwendet wird.
    /// Für Ordner (die selbst keine Datei-URL besitzen) wird ersatzweise die erste
    /// enthaltene Datei-URL genutzt; für leere Ordner ein Platzhalter, der bei
    /// Existenz-/Drag-Prüfungen sicher als "nicht vorhanden" erkannt wird.
    private func resolvedAssetURL(for asset: ProjectAsset) -> URL {
        if let url = getURLForAsset(asset) {
            return url
        }
        // PERF: Nur die ERSTE enthaltene Datei ermitteln (Early-Exit), statt
        // wie zuvor den kompletten Ordner-Unterbaum in ein Array aufzulösen
        // und davon nur `.first` zu nehmen. Das läuft pro Ordner-Kachel bei
        // JEDEM Render – bei großen Ordnern war das die reine Verschwendung
        // eines kompletten Rekursionsdurchlaufs.
        return firstFileURL(for: asset)
            ?? URL(fileURLWithPath: "/__leerer_ordner__")
    }

    /// PERF-Variante von `getAllFileURLs` für Aufrufer, die nur die ERSTE
    /// enthaltene Datei-URL brauchen (z. B. `resolvedAssetURL` für die
    /// Icon-Vorschau einer Ordner-Kachel): bricht beim ersten Fund ab,
    /// statt den gesamten Unterbaum zu durchlaufen.
    private func firstFileURL(for asset: ProjectAsset) -> URL? {
        if asset.type == .folder {
            for child in asset.children ?? [] {
                if let url = firstFileURL(for: child) { return url }
            }
            return nil
        }
        return getURLForAsset(asset)
    }

    // MARK: - Type-to-Search Filter

    /// NEU: Baut aus dem echten Asset-Baum eine GEFILTERTE KOPIE für die
    /// Anzeige während einer aktiven Type-to-Search (siehe
    /// `assetSearchQuery`). Da `ProjectAsset` ein Struct ist, verändert das
    /// Mutieren der lokalen Kopie (`var asset = original`) niemals die
    /// echten, in `projectManager.clients` gespeicherten Daten – nach dem
    /// Leeren der Suche sieht wieder alles exakt wie vorher aus (inkl. des
    /// echten, gespeicherten `isExpanded`-Zustands).
    ///
    /// Regeln:
    /// - Nicht-Ordner-Assets bleiben nur erhalten, wenn ihr Titel den
    ///   Suchtext enthält.
    /// - Ordner bleiben erhalten, wenn entweder ihr eigener Titel matcht
    ///   ODER mindestens ein Nachkomme (rekursiv) matcht.
    /// - GEÄNDERT: Matcht der Ordnername selbst, wird NICHT mehr weiter
    ///   nach dem Suchtext gefiltert – stattdessen wird der komplette,
    ///   ungefilterte Inhalt dieses Ordners übernommen (inkl. aller
    ///   Unterordner, die dafür rekursiv per `expandAllFolders`
    ///   aufgeklappt werden), damit ein Treffer auf den Ordnernamen dessen
    ///   GESAMTEN Inhalt sichtbar macht – nicht nur die Kinder, die
    ///   zusätzlich noch selbst zufällig zum Suchtext passen.
    /// - Matcht nur ein Nachkomme (nicht der Ordner selbst), wird wie
    ///   bisher normal weitergefiltert.
    private func filteredAssets(_ assets: [ProjectAsset], query: String) -> [ProjectAsset] {
        let lowerQuery = query.lowercased()
        return assets.compactMap { original -> ProjectAsset? in
            var asset = original
            let titleMatches = asset.title.lowercased().contains(lowerQuery)

            if asset.type == .folder {
                if titleMatches {
                    asset.children = expandAllFolders(asset.children ?? [])
                    asset.isExpanded = true
                    return asset
                }
                let filteredChildren = filteredAssets(asset.children ?? [], query: query)
                guard !filteredChildren.isEmpty else { return nil }
                asset.children = filteredChildren
                asset.isExpanded = true
                return asset
            } else {
                return titleMatches ? asset : nil
            }
        }
    }
    
    /// NEU: Klont einen Asset-Baum UNVERÄNDERT (kein Filtern, kompletter
    /// Inhalt bleibt erhalten), klappt dabei aber jeden enthaltenen Ordner
    /// rekursiv auf (`isExpanded = true`). Wird von `filteredAssets`
    /// verwendet, sobald ein Ordner selbst ein Suchtreffer ist – siehe
    /// Kommentar dort.
    private func expandAllFolders(_ assets: [ProjectAsset]) -> [ProjectAsset] {
        assets.map { original in
            var asset = original
            if asset.type == .folder {
                asset.children = expandAllFolders(asset.children ?? [])
                asset.isExpanded = true
            }
            return asset
        }
    }
    
    /// NEU: Flacht einen (bereits gefilterten) Asset-Baum rekursiv zu einer
    /// einzigen Liste ab (Ordner + all ihre Kinder, in Reihenfolge), damit
    /// sich die GESAMTZAHL der aktuell sichtbaren Suchtreffer über alle
    /// Ebenen hinweg zählen lässt – siehe `updateAutoSelectionForSoleSearchMatch`.
    private func flattenedAssets(_ assets: [ProjectAsset]) -> [ProjectAsset] {
        var result: [ProjectAsset] = []
        for asset in assets {
            result.append(asset)
            if asset.type == .folder {
                result.append(contentsOf: flattenedAssets(asset.children ?? []))
            }
        }
        return result
    }

    // MARK: - Pfeiltasten-Navigation: sichtbare Asset-Liste

    /// NEU (Schritt 2, Pfeiltasten-Navigation): Zentral ausgelagert aus dem
    /// Body (siehe dort) – genau die Wurzel-Liste, die aktuell gerendert
    /// wird: außerhalb einer Suche die echten, gespeicherten Assets des
    /// Projekts, während einer aktiven Type-to-Search die gefilterte Kopie
    /// (siehe `filteredAssets(_:query:)`). Sowohl der Body als auch
    /// `visibleFlattenedAssets(currentProject:)` unten verwenden exakt
    /// diese Funktion, damit garantiert niemals zwei unabhängig gepflegte
    /// Kopien dieser Weiche auseinanderlaufen können.
    private func displayedAssets(currentProject: Project) -> [ProjectAsset] {
        let base = assetSearchQuery.isEmpty
            ? currentProject.assets
            : filteredAssets(currentProject.assets, query: assetSearchQuery)
        // NEU (Stammdateien-Feature, Abschnitt 5.2): Assets, die irgendwo im
        // clientweiten Stammasset-Baum referenziert sind, werden aus der
        // NORMALEN Liste herausgefiltert – sie erscheinen stattdessen nur
        // noch oben in `masterAssetSection`. Da `visibleFlattenedAssets`
        // (Pfeiltasten-Navigation) bereits AUF dieser Funktion aufbaut, ist
        // die Tastatur-Navigation automatisch konsistent mit mit.
        let masterIDs = projectManager.allMasterAssetIDs(in: currentClient)
        guard !masterIDs.isEmpty else { return base }
        return removeRecursively(base, excluding: masterIDs)
    }

    /// NEU (Stammdateien-Feature, Abschnitt 5.2): Entfernt rekursiv alle
    /// Assets, deren `id` in `excludedIDs` liegt, aus einer KOPIE des
    /// übergebenen Baums – lässt `assets` selbst (z.B. `currentProject.assets`)
    /// unangetastet, exakt dasselbe Kopier-Prinzip wie `filteredAssets(_:query:)`
    /// weiter oben.
    private func removeRecursively(_ assets: [ProjectAsset], excluding excludedIDs: Set<UUID>) -> [ProjectAsset] {
        assets.compactMap { asset -> ProjectAsset? in
            guard !excludedIDs.contains(asset.id) else { return nil }
            var result = asset
            if let children = asset.children {
                result.children = removeRecursively(children, excluding: excludedIDs)
            }
            return result
        }
    }

    /// NEU (Stammdateien-Feature, Suche): Anders als bei normalen Assets
    /// werden Stammordner-Inhalte (`MasterAssetFolder.items`) nirgends
    /// einzeln als eigene Kacheln gerendert – `masterAssetSection` iteriert
    /// nur über die OBERSTE Ebene von `currentClient.masterAssetItems`, ein
    /// Ordner ist immer nur EINE Kachel, kein aufklappbarer Baum wie bei
    /// normalen `ProjectAsset`-Ordnern. Die Filterlogik ist daher einfacher
    /// als `filteredAssets(_:query:)`: kein Kopieren/`expandAllFolders`,
    /// nur ein reines Ja/Nein pro Top-Level-Item.
    ///
    /// Eine Referenz zählt als Treffer, wenn der Titel des aufgelösten
    /// `ProjectAsset` (`projectManager.resolvedMasterAsset(for:in:)?.title`)
    /// den Suchtext enthält. Ein Ordner zählt als Treffer, wenn entweder
    /// sein eigener Name matcht, oder rekursiv mindestens ein enthaltenes
    /// Item matcht (er bleibt dann als GANZE Kachel sichtbar – kein
    /// Teilinhalt, weil es ja keine Teilanzeige gibt).
    private func masterItemMatchesSearch(_ item: MasterAssetItem, query: String) -> Bool {
        let lowerQuery = query.lowercased()
        switch item {
        case .reference(let reference):
            guard let resolved = projectManager.resolvedMasterAsset(for: reference, in: currentClient) else {
                return false
            }
            return resolved.title.lowercased().contains(lowerQuery)
        case .folder(let folder):
            if folder.name.lowercased().contains(lowerQuery) { return true }
            return folder.items.contains { masterItemMatchesSearch($0, query: query) }
        }
    }

    /// NEU (Stammdateien-Feature, Suche): Analog zu
    /// `displayedAssets(currentProject:)`, aber für den Stammasset-Baum
    /// (`currentClient.masterAssetItems`) statt für die normalen Assets
    /// eines Projekts – siehe `masterItemMatchesSearch(_:query:)` für die
    /// eigentliche Match-Logik. Leerer Suchtext → unverändert alles
    /// anzeigen (heutiges Verhalten bleibt erhalten).
    private var displayedMasterAssetItems: [MasterAssetItem] {
        guard !assetSearchQuery.isEmpty else { return currentClient.masterAssetItems }
        return currentClient.masterAssetItems.filter { masterItemMatchesSearch($0, query: assetSearchQuery) }
    }

    /// NEU (Teil 2 – Ladebalken/Platzhalter während ein Export
    /// reinläuft): `ProjectManager.pendingExports` enthält Platzhalter
    /// für ALLE Projekte gleichzeitig (mehrere gleichzeitig laufende
    /// Exports in unterschiedlichen Projekten sind möglich) – hier auf
    /// genau das aktuell angezeigte Kunde/Projekt-Paar gefiltert.
    private var pendingExportPlaceholders: [PendingAssetPlaceholder] {
        // BUGFIX-Muster wie bei `currentClient`/`currentProjectName`
        // selbst (siehe dort): gegen die AKTUELLEN Namen filtern, nicht
        // gegen die ggf. veralteten `client.name`/`project.name`.
        projectManager.pendingExports.filter {
            $0.clientFolderName == currentClient.name && $0.projectFolderName == currentProjectName
        }
    }

    /// NEU (Schritt 2, Pfeiltasten-Navigation): Liefert – anders als
    /// `flattenedAssets(_:)`, die immer den kompletten Baum abflacht,
    /// unabhängig vom Auf-/Zugeklappt-Zustand – genau die Reihenfolge, die
    /// auch OPTISCH im `FlowLayout` erscheint: Kinder eingeklappter Ordner
    /// werden beim Rekursieren ausgelassen.
    ///
    /// Während einer aktiven Suche spielt das keine Rolle, da
    /// `filteredAssets` Ordner in diesem Fall ohnehin künstlich aufklappt
    /// (`isExpanded = true`, siehe dort) – `asset.isExpanded ?? true`
    /// unten liefert also während der Suche für JEDEN Ordner `true` und
    /// diese Funktion verhält sich dann automatisch wie `flattenedAssets`.
    ///
    /// Basiert auf `displayedAssets(currentProject:)` (siehe dort), damit
    /// Body und Navigation garantiert dieselbe Ausgangsliste sehen.
    private func visibleFlattenedAssets(currentProject: Project) -> [ProjectAsset] {
        flattenVisible(displayedAssets(currentProject: currentProject))
    }

    /// PERF-Helfer: ausgelagert aus `visibleFlattenedAssets`, damit
    /// `animationIndexLookup(forDisplayedAssets:)` denselben Flatten-Schritt
    /// auf einer BEREITS berechneten Liste ausführen kann, ohne den teuren
    /// Asset-Baum ein zweites Mal aufzubauen (siehe `assetFlowContent`).
    private func flattenVisible(_ assets: [ProjectAsset]) -> [ProjectAsset] {
        var result: [ProjectAsset] = []
        for asset in assets {
            result.append(asset)
            if asset.type == .folder, asset.isExpanded ?? true {
                result.append(contentsOf: flattenVisible(asset.children ?? []))
            }
        }
        return result
    }

    /// NEU (Schritt 3, Pfeiltasten-Navigation): Bestimmt den Index des
    /// Anker-Elements innerhalb einer bereits berechneten
    /// `visibleFlattenedAssets(currentProject:)`-Liste.
    ///
    /// Als Anker dient bewusst `lastClickedAssetID` und NICHT
    /// `selectedAssetIDs.first` – bei Mehrfachauswahl ist die
    /// `Set`-Reihenfolge undefiniert, während `lastClickedAssetID` genau
    /// das Element ist, von dem aus man mit der Pfeiltaste "weitergehen"
    /// will (analog zu Finder-Verhalten bei Pfeiltasten-Navigation nach
    /// Mehrfachauswahl).
    ///
    /// `nil`, wenn kein Anker gesetzt ist (noch nichts angeklickt) ODER
    /// der Anker in der aktuell sichtbaren Liste nicht (mehr) vorkommt
    /// (z.B. weil er durch eine zwischenzeitliche Suche herausgefiltert
    /// wurde) – die aufrufende Stelle (`selectAdjacentAsset`, Schritt 4)
    /// lässt das Event dann unangetastet durchreichen, statt sinnlos ins
    /// Leere zu navigieren.
    private func anchorAssetIndex(in visibleAssets: [ProjectAsset]) -> Int? {
        guard let lastClickedAssetID else { return nil }
        return visibleAssets.firstIndex(where: { $0.id == lastClickedAssetID })
    }

    // MARK: - Lazye Asset-Fläche: Einträge, Breiten, Zeilen (Option B)

    /// Ein einzelner Eintrag der Asset-Fläche, in GENAU der Reihenfolge, in
    /// der er bisher im `FlowLayout` stand: Premiere-Button, dann die
    /// sichtbaren Assets (inkl. der Kinder aufgeklappter Ordner), dann die
    /// Platzhalter laufender Exporte, zuletzt der "+"-Button.
    enum AssetFlowEntry: Identifiable {
        case premiere
        /// `siblings` ist das Geschwister-Array DIESER Ebene: Die
        /// Auswahl-/Drag-Helfer (`getURLsForSelectedAssets(clickedAsset:
        /// allAssets:)` u. a.) arbeiten bewusst nur auf der aktuellen Ebene.
        /// Im früheren, rekursiven Rendering war das automatisch die
        /// aktuelle Rekursionsebene.
        case asset(ProjectAsset, inheritedTint: FolderColor?, siblings: [ProjectAsset])
        case pending(PendingAssetPlaceholder)
        case addButton

        var id: String {
            switch self {
            case .premiere: return "flow.premiere"
            case .asset(let asset, _, _): return "flow.asset.\(asset.id.uuidString)"
            case .pending(let placeholder): return "flow.pending.\(placeholder.url.path)"
            case .addButton: return "flow.add"
            }
        }
    }

    /// Eine fertig gepackte Zeile. Die ID ist die des ersten Eintrags –
    /// dadurch wechselt die Identität nur, wenn sich der Zeilenanfang
    /// tatsächlich ändert.
    struct AssetFlowRow: Identifiable {
        let entries: [AssetFlowEntry]
        var id: String { entries.first?.id ?? "flow.row.empty" }
    }

    /// Baut die flache Eintragsliste. Die Rekursion entspricht exakt der
    /// früheren: Kinder werden nur durchlaufen, wenn der Ordner aufgeklappt
    /// ist, und erben dabei die EIGENE Farbe des Ordners.
    private func assetFlowEntries(currentProject: Project) -> [AssetFlowEntry] {
        var entries: [AssetFlowEntry] = [.premiere]

        func append(_ assets: [ProjectAsset], parentTint: FolderColor?) {
            for asset in assets {
                entries.append(.asset(
                    asset,
                    inheritedTint: parentTint,
                    siblings: assets
                ))
                if asset.type == .folder, asset.isExpanded ?? true, let children = asset.children {
                    append(children, parentTint: asset.folderColor)
                }
            }
        }
        append(displayedAssets(currentProject: currentProject), parentTint: nil)

        entries.append(contentsOf: pendingExportPlaceholders.map { .pending($0) })
        entries.append(.addButton)
        return entries
    }

    /// Packt die Einträge in Zeilen – dieselbe Greedy-Logik wie das frühere
    /// `FlowLayout`, nur vorab berechnet. Erst dadurch kann der `LazyVStack`
    /// ausschließlich die sichtbaren Zeilen als Views erzeugen.
    ///
    /// Solange die Breite der Fläche noch nicht gemessen ist, kommt eine
    /// leere Liste zurück (ein einziger Frame, siehe `assetFlowSizeProbe`).
    /// Der Schlüssel für die vorbereiteten Einträge. Enthält bewusst den
    /// konservativen `dataRevision` (jede Kundenmutation) statt nur einer
    /// Anzahl oder Projekt-ID: Umbenennen, Datums-/Statuswechsel und das
    /// Auf-/Zuklappen eines Ordners ändern die Ausgabe bei gleicher Anzahl.
    private func assetFlowEntriesKey(currentProject: Project) -> AssetLayoutSnapshotStore.EntriesKey {
        AssetLayoutSnapshotStore.EntriesKey(
            clientID: currentClient.id,
            projectID: currentProject.id,
            dataRevision: projectManager.dataRevision,
            searchQuery: assetSearchQuery,
            pendingExports: pendingExportPlaceholders
        )
    }

    /// Packt die Einträge in Zeilen – über den Snapshot, damit nur eine
    /// BREITENÄnderung erneut packt. Die Einträge (und die darin
    /// enthaltenen Textmessungen) bleiben dabei unverändert.
    private func assetFlowRows(entriesKey: AssetLayoutSnapshotStore.EntriesKey,
                               prepared: AssetLayoutSnapshotStore.PreparedEntries) -> [AssetFlowRow] {
        guard assetFlowWidth > 0 else { return [] }
        // Auf halbe Punkte gerundet: Sub-punktgenaue Fenstergrößen-
        // Änderungen sollen nicht bei jedem Pixel neu packen. Gepackt wird
        // mit genau diesem gerundeten Wert, damit Anzeige und Cache
        // konsistent bleiben.
        let widthHalfPoints = max(1, Int((assetFlowWidth * 2).rounded()))
        let addButtonHalfPoints = max(1, Int(((addButtonWidth > 0 ? addButtonWidth : 36) * 2).rounded()))
        let key = AssetLayoutSnapshotStore.RowsKey(
            entries: entriesKey,
            widthHalfPoints: widthHalfPoints,
            addButtonHalfPoints: addButtonHalfPoints
        )
        return AssetLayoutSnapshotStore.shared.rows(for: key) {
            Self.packAssetFlowRows(
                entries: prepared.entries,
                widths: prepared.widths,
                width: CGFloat(widthHalfPoints) / 2,
                addButtonWidth: CGFloat(addButtonHalfPoints) / 2,
                spacing: assetRowSpacing
            )
        }
    }

    /// Reine Packfunktion (keine View-, Modell- oder State-Zugriffe).
    static func packAssetFlowRows(entries: [AssetFlowEntry],
                                  width: CGFloat,
                                  addButtonWidth: CGFloat,
                                  spacing: CGFloat) -> [AssetFlowRow] {
        let widths = entries.map { assetFlowEntryWidth($0, addButtonWidth: addButtonWidth) }
        return packAssetFlowRows(entries: entries, widths: widths, width: width,
                                 addButtonWidth: addButtonWidth, spacing: spacing)
    }

    /// Packen mit VORBEREITETEN Breiten: Der heiße Pfad liest nur noch
    /// Zahlen aus einem Array (kein Lock, kein Dictionary, keine
    /// Textmessung pro Breitenänderung).
    static func packAssetFlowRows(entries: [AssetFlowEntry],
                                  widths: [CGFloat],
                                  width: CGFloat,
                                  addButtonWidth: CGFloat,
                                  spacing: CGFloat) -> [AssetFlowRow] {
        var rows: [AssetFlowRow] = []
        var current: [AssetFlowEntry] = []
        var x: CGFloat = 0
        let prepared = widths.count == entries.count

        for (index, entry) in entries.enumerated() {
            let entryWidth: CGFloat
            if prepared {
                let cached = widths[index]
                if case .addButton = entry {
                    entryWidth = cached > 0 ? cached : addButtonWidth
                } else {
                    entryWidth = cached
                }
            } else {
                entryWidth = assetFlowEntryWidth(entry, addButtonWidth: addButtonWidth)
            }
            if x + entryWidth > width, !current.isEmpty {
                rows.append(AssetFlowRow(entries: current))
                current = []
                x = 0
            }
            current.append(entry)
            x += entryWidth + spacing
        }
        if !current.isEmpty { rows.append(AssetFlowRow(entries: current)) }
        return rows
    }

    static func assetFlowEntryWidth(_ entry: AssetFlowEntry,
                                            addButtonWidth: CGFloat) -> CGFloat {
        switch entry {
        case .premiere:
            // Quadratisches Logo, siehe `PremiereProLogoButton.size`.
            return 40
        case .addButton:
            return addButtonWidth
        case .pending(let placeholder):
            // NEU (Format-Symbole): Der Platzhalter trägt dasselbe
            // fest-breite Symbol wie das fertige Asset (`nil` → 18 pt),
            // damit beim Fertigstellen nichts springt (siehe
            // `PendingAssetTileView`).
            return Self.assetTileWidth(title: placeholder.fileName, symbolName: nil, hasChevron: false)
        case .asset(let asset, _, _):
            // GEÄNDERT (Format-Symbole): Die ZIP-Sonderbehandlung ist hier
            // entfallen – `assetSymbolName(for:)` liefert für JEDE Datei
            // `nil` (= fest 18 pt), das gilt für das ZIP-Icon genauso.
            return Self.assetTileWidth(
                title: asset.title,
                symbolName: Self.assetSymbolName(for: asset),
                hasChevron: asset.type == .folder
            )
        }
    }

    /// Symbolname eines Assets – dieselbe Zuordnung wie
    /// `AssetItemView.iconName(for:)`. Bewusst als eigene, statische Kopie:
    /// `iconName` ist `private` in `AssetItemView`, und für die
    /// Breitenberechnung wird nur der Name gebraucht.
    ///
    /// GEÄNDERT (Format-Symbole, 2026-09-29): Für `.file` gibt es keinen
    /// SF-Symbolnamen mehr, sondern `nil`. Eine Datei zeichnet entweder das
    /// goldene ZIP-Bild oder das endungsabhängige `AssetFileIcon` – beide
    /// sind quadratisch und fest 18 pt breit, genau der Wert, den
    /// `assetTileWidth(title:symbolName:hasChevron:)` für `nil` annimmt.
    static func assetSymbolName(for asset: ProjectAsset) -> String? {
        switch asset.type {
        case .folder: return (asset.isExpanded ?? true) ? "folder.fill" : "folder"
        case .link: return "globe"
        case .file: return nil
        }
    }

    /// Berechnet die Breite einer Asset-Kachel exakt nach ihrem Aufbau in
    /// `AssetItemView`:
    /// `HStack(spacing: 8) { [Chevron] HStack(spacing: 8) { Icon, Titel }.padding(.horizontal, 12) }`
    ///
    /// `symbolName == nil` bedeutet ein fest 18 pt breites Bildsymbol – das
    /// goldene ZIP-Bild oder das endungsabhängige `AssetFileIcon`
    /// (`AssetFileIcon.defaultSize`).
    static func assetTileWidth(title: String, symbolName: String?, hasChevron: Bool) -> CGFloat {
        var width: CGFloat = 24                                   // .padding(.horizontal, 12)
        width += symbolName.map { symbolWidth($0, pointSize: 13, weight: .regular) } ?? 18
        width += 8                                                // HStack(spacing: 8) innen
        width += measuredTitleWidth(title)
        if hasChevron {
            width += 8                                            // HStack(spacing: 8) außen
            // Beide Chevron-Varianten messen und die breitere nehmen – das
            // Icon wechselt je nach Auf-/Zugeklappt-Zustand.
            width += max(
                symbolWidth("chevron.right", pointSize: 10, weight: .bold),
                symbolWidth("chevron.down", pointSize: 10, weight: .bold)
            )
        }
        // Sicherheitszuschlag: Die tatsächliche SwiftUI-Breite darf die
        // berechnete NICHT überschreiten, sonst könnte eine Zeile rechts
        // überstehen. Etwas zu groß ist dagegen unsichtbar (nur minimal
        // mehr Luft am Zeilenende).
        return ceil(width) + 2
    }

    /// Zwischenspeicher für Symbolbreiten (siehe `symbolWidth`).
    private static var symbolWidthCache: [String: CGFloat] = [:]
    private static let symbolWidthLock = NSLock()

    /// Breite eines SF-Symbols so, wie SwiftUI es zeichnet.
    ///
    /// ⚠️ GEMESSEN (2026-10-12): `NSImage(systemSymbolName:)` samt
    /// `withSymbolConfiguration` kostet **1,9 ms pro Aufruf** – das ist der
    /// teuerste Einzelposten im Kachel-Aufbau überhaupt. Aufgerufen wird er
    /// für JEDEN Ordner-Eintrag pro Durchlauf (Ordner-Symbol + beide
    /// Chevron-Varianten), und der Aufbau der Kachelfläche läuft bei jedem
    /// Öffnen UND bei jedem Neuzeichnen. Über den Zwischenspeicher kostet er
    /// danach nichts mehr – es gibt nur eine Handvoll verschiedener Symbole.
    static func symbolWidth(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let key = "\(name)|\(pointSize)|\(weight.rawValue)"

        symbolWidthLock.lock()
        if let cached = symbolWidthCache[key] {
            symbolWidthLock.unlock()
            return cached
        }
        symbolWidthLock.unlock()

        // Fallback = Punktgröße (wie bisher), falls das Symbol fehlt.
        var width = pointSize
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)) {
            width = image.size.width
        }

        symbolWidthLock.lock()
        symbolWidthCache[key] = width
        symbolWidthLock.unlock()
        return width
    }

    /// Breite eines Kacheltitels in genau der Schrift, die `AssetItemView`
    /// verwendet (App-Schrift 13, mittlerer Schnitt, einzeilig).
    ///
    /// GEÄNDERT (Startup-Preload, 2026-09-29): Die Messung selbst liegt
    /// jetzt im Cache (`AssetTitleWidthCache.measure`) – dort kann
    /// `StartupPreloader` sie vorab und im Hintergrund für alle Titel eines
    /// Projekts ausführen. Vorher wurden bei der ERSTEN Anzeige eines
    /// Projekts alle Titel gemessen, und zwar auf dem Main Thread: Die
    /// Zeilenpackung (`assetFlowRows`) braucht die Breite JEDES Assets,
    /// nicht nur die der sichtbaren.
    static func measuredTitleWidth(_ title: String) -> CGFloat {
        AssetTitleWidthCache.width(for: title) { AssetTitleWidthCache.measure(title) }
    }
    
    /// NEU: Wird bei jeder Änderung von `assetSearchQuery` aufgerufen (siehe
    /// `.onChange` im Body). Bleibt bei der aktuellen Suche über alle Ebenen
    /// hinweg nur noch genau EIN Asset übrig, wird es automatisch ausgewählt
    /// und `searchSelectionActive` gesetzt – exakt derselbe Zustand, den
    /// sonst ein manueller Mausklick auf ein Suchergebnis auslöst (siehe
    /// `handleAssetClick`). Dadurch öffnet die Leertaste sofort QuickLook
    /// für das letzte übrig gebliebene Ergebnis, ohne dass man es zusätzlich
    /// noch anklicken muss. Ist die Suche leer oder bleiben 0 bzw. mehr als
    /// 1 Treffer übrig, passiert nichts – eine bereits bestehende Auswahl
    /// bleibt dann unangetastet.
    ///
    /// GEÄNDERT (Stammdateien-Feature, Suche, Punkt 5): Zählt nicht mehr nur
    /// normale Asset-Treffer, sondern INSGESAMT (normale + Stammasset-
    /// Treffer zusammengerechnet) – bleibt clientweit genau 1 Treffer übrig,
    /// wird je nachdem, in welcher der beiden Listen er steckt,
    /// `selectedAssetIDs` ODER `selectedMasterItemIDs` gesetzt (die jeweils
    /// andere Auswahl bleibt dabei implizit leer, da vorher nie beide
    /// gleichzeitig befüllt sein können).
    private func updateAutoSelectionForSoleSearchMatch(query: String) {
        guard !query.isEmpty, let currentProject = getCurrentProject() else { return }
        let assetMatches = flattenedAssets(filteredAssets(currentProject.assets, query: query))
        let masterMatches = currentClient.masterAssetItems.filter { masterItemMatchesSearch($0, query: query) }
        guard assetMatches.count + masterMatches.count == 1 else { return }

        if let onlyAssetMatch = assetMatches.first {
            selectedMasterItemIDs.removeAll()
            selectedAssetIDs = OrderedSelection([onlyAssetMatch.id])
            lastClickedAssetID = onlyAssetMatch.id
            searchSelectionActive = true
        } else if let onlyMasterMatch = masterMatches.first {
            selectedAssetIDs.removeAll()
            selectedMasterItemIDs = OrderedSelection([onlyMasterMatch.id])
            lastClickedMasterItemID = onlyMasterMatch.id
            searchSelectionActive = true
        }
    }

    // MARK: - Rekursives Rendering für FlowLayout (inkl. Ordner)



        // NEU (ZIP-Feature): Baut die "Als ZIP packen..."/"Entpacken"-
        // Einträge für `AssetItemView.extraMenuItems` – exakt dasselbe
        // Prinzip wie `folderExtraMenuItems`/`referenceExtraMenuItems` bei
        // MasterAssetItemView weiter unten. "Packen" bezieht sich auf die
        // GESAMTE aktuelle Auswahl, sofern das rechtsgeklickte Asset Teil
        // davon ist (exakt dasselbe "ganze Auswahl vs. nur dieses Asset"-
        // Prinzip wie bei `onDelete`/`onGroup` oben), sonst nur auf das
        // rechtsgeklickte Asset selbst. Reine Link-Assets in der Auswahl
        // müssen hier NICHT gesondert behandelt werden – enthält die
        // Auswahl ausschließlich Links, meldet `createZipAsset` das über
        // einen Systembeep und legt kein leeres Archiv an (siehe dort).
        /// NEU (Bild-Werkstatt): Die Einträge, mit denen ein BILD im
        /// Bildeditor geöffnet wird.
        ///
        /// ⚠️ Erscheint nur bei einer Bilddatei: Bei einem Ordner, einem Link,
        /// einem Video oder einer Audiodatei gäbe es nichts zu bearbeiten, und
        /// ein Menüpunkt, der nur eine Fehlermeldung erzeugt, ist schlechter
        /// als gar keiner. Die Prüfung läuft über `UTType` (wie in
        /// `AssetThumbnailProvider`) und nicht über eine Endungsliste – so
        /// zählen auch weniger gebräuchliche Formate mit, solange macOS sie
        /// als Bild kennt.
        ///
        /// Der Monatsname im Titel („Bild bearbeiten") statt „Im Editor
        /// öffnen": Der Punkt steht mitten in einem Menü voller
        /// Dateiaktionen und soll sofort verständlich sein.
        private func imageEditorMenuItems(for asset: ProjectAsset, currentProject: Project) -> [AssetContextMenuItem] {
            guard asset.type == .file, Self.isEditableImage(fileName: asset.pathOrURL) else { return [] }

            return [
                AssetContextMenuItem(title: "Bild bearbeiten …") {
                    openWindow(
                        id: ImageEditorWindow.sceneID,
                        value: ImageEditorLaunch.projectAsset(
                            asset,
                            in: getCurrentProject() ?? currentProject,
                            client: currentClient
                        )
                    )
                }
            ]
        }

        /// Ist diese Datei ein Bild, das der Editor öffnen kann?
        static func isEditableImage(fileName: String) -> Bool {
            let pathExtension = (fileName as NSString).pathExtension.lowercased()
            guard !pathExtension.isEmpty,
                  let type = UTType(filenameExtension: pathExtension) else { return false }
            return type.conforms(to: .image)
        }

        private func zipMenuItems(for asset: ProjectAsset, currentProject: Project) -> [AssetContextMenuItem] {
            let targetIDs = selectedAssetIDs.contains(asset.id) ? selectedAssetIDs.asSet : Set([asset.id])

            var items: [AssetContextMenuItem] = [
                AssetContextMenuItem(
                    title: targetIDs.count > 1 ? "Auswahl als ZIP packen..." : "Als ZIP packen..."
                ) {
                    pendingZipAssetIDs = targetIDs
                    pendingZipInsertAfterAssetID = asset.id
                    // Siehe Doku von `stripSingleFolderPrefix` in
                    // ProjectManager_zip.swift: nur relevant, wenn GENAU
                    // ein Ordner gepackt wird.
                    pendingZipStripSingleFolderPrefix = targetIDs.count == 1 && asset.type == .folder
                    zipNameInput = targetIDs.count == 1 ? asset.title : "Archiv"
                    showingCreateZipAlert = true
                }
            ]

            // "Entpacken" nur für ZIP-Datei-Assets selbst – ergibt bei
            // Mehrfachauswahl keinen Sinn, daher bewusst nur anhand des
            // rechtsgeklickten Assets entschieden, nicht der Auswahl.
            if asset.isZipArchive {
                items.append(
                    AssetContextMenuItem(title: "Entpacken") {
                        projectManager.unzipAsset(assetID: asset.id, in: currentProject, in: client)
                    }
                )
            }

            return items
        }

        /// NEU (transfer.it-Upload-Feature): Liefert die Datei, die bei
        /// einem Drop auf die obere Fensterkante hochgeladen würde – oder
        /// `nil`, wenn dieses Asset am Feature gar nicht teilnimmt. `nil`
        /// schaltet die Zone für diese Kachel komplett ab (inklusive
        /// Hover-Icon), sodass nie Feedback für etwas erscheint, das
        /// danach nicht passiert.
        ///
        /// Die drei `nil`-Gründe entsprechen 1:1 den geklärten offenen
        /// Fragen des Feature-Plans:
        /// - kein Datei-Asset (Ordner/Link) -> Feature gilt nur für Dateien
        /// - mehr als eine Datei in der Drag-Session -> offene Frage 1
        ///   ("nur Unterstützung bei einer Datei")
        /// - dieses Projekt hat bereits eine laufende Session -> offene
        ///   Frage 2 ("mehrere Uploads beim gleichen Projekt erstmal nicht
        ///   möglich")
        private func transferUploadURL(for asset: ProjectAsset, allAssets: [ProjectAsset]) -> URL? {
            guard asset.type == .file else { return nil }
            guard transferUploadManager.canBeginUpload(for: project.id) else { return nil }

            let dragURLs = getURLsForSelectedAssets(clickedAsset: asset, allAssets: allAssets)
            guard dragURLs.count <= 1 else { return nil }

            return dragURLs.first ?? resolvedAssetURL(for: asset)
        }

        @ViewBuilder
        private func assetTile(
            asset: ProjectAsset,
            currentProject: Project,
            siblings: [ProjectAsset],
            inheritedFolderColor: FolderColor?
        ) -> some View {
                let isMasterAsset = projectManager.isMasterAsset(asset.id, in: currentClient)
                // Only cheap eligibility here. Resolving a selected folder's
                // files belongs to drag start, never to drawing every tile.
                let supportsTransfer = asset.type == .file
                    && transferUploadManager.canBeginUpload(for: project.id)
                Group {
                    AssetItemView(
                        asset: asset,
                        assetURL: resolvedAssetURL(for: asset),
                        isSelected: selectedAssetIDs.contains(asset.id),
                        selectedCount: selectedAssetIDs.count,
                        dragURLs: {
                            getURLsForSelectedAssets(clickedAsset: asset, allAssets: siblings)
                        },
                        isDragging: draggingAssetIDs.contains(asset.id),
                        // NEU: Pastell-Hintergrundtönung des direkten
                        // Elternordners (falls vorhanden). Wird NICHT auf dem
                        // Asset selbst gespeichert, sondern beim Rendern aus
                        // dem übergeordneten Rekursionsaufruf abgeleitet
                        // (siehe unten) – funktioniert dadurch automatisch
                        // korrekt bei Umsortieren, Auflösen und Verschachtelung.
                        backgroundTint: inheritedFolderColor,
                        onClick: {
                            handleAssetClick(asset: asset, allAssets: siblings)
                            // NEU: Ein Klick auf den Ordner selbst (nicht nur
                            // auf den kleinen Pfeil) klappt ihn jetzt genauso
                            // ein/aus wie ein Klick auf das Chevron-Icon.
                            // GEÄNDERT: Während einer aktiven Type-to-Search
                            // wird das Auf-/Zuklappen unterdrückt – der Ordner
                            // ist dort ohnehin nur FÜR DIE ANZEIGE aufgeklappt
                            // (siehe `filteredAssets`), ein Toggle würde sonst
                            // den echten, gespeicherten `isExpanded`-Zustand
                            // verändern, obwohl der Nutzer nur die Suche sieht.
                            if asset.type == .folder, assetSearchQuery.isEmpty {
                                projectManager.toggleFolderExpanded(folderID: asset.id, in: currentProject, in: client)
                            }
                        },
                        onDoubleClick: {
                            if !selectedAssetIDs.contains(asset.id) {
                                selectedAssetIDs = OrderedSelection([asset.id])
                            }
                            // NEU: Das Ein-/Ausklappen passiert jetzt schon
                            // bei jedem einzelnen Klick über onClick oben
                            // (inkl. der beiden Klicks, aus denen ein
                            // Doppelklick besteht) – ein zusätzliches Toggle
                            // hier würde den Ordner nur wieder zurückklappen
                            // bzw. doppelt umschalten. Für Ordner bleibt der
                            // Doppelklick deshalb ohne weitere Aktion, für
                            // alle anderen Asset-Typen öffnet er wie gehabt.
                            if asset.type != .folder {
                                openAsset(asset)
                            }
                        },
                        // NEU (Inline-Umbenennen): siehe `AssetItemView`.
                        renamingAssetID: $renamingAssetID,
                        onRename: { newTitle in
                            commitAssetRename(asset, newTitle: newTitle, originProject: nil)
                        },
                        onDelete: {
                            // GEÄNDERT (Löschregel, 2026-09-30): Vorher lief
                            // hier `projectManager.deleteAssets` direkt – die
                            // Dateien blieben liegen. Jetzt gilt auch am
                            // Kachel-Knopf dieselbe Regel wie beim Löschen der
                            // Auswahl (Papierkorb bzw. Vorwarnung).
                            if selectedAssetIDs.contains(asset.id) {
                                deleteSelectedAssets()
                            } else {
                                deleteAssetsTakingFiles([asset.id])
                            }
                        },
                        // NEU (ZIP-Feature): "Als ZIP packen..."/"Entpacken",
                        // siehe `zipMenuItems(for:currentProject:)` oben.
                        // NEU (Bild-Werkstatt): "Bild bearbeiten …" – nur bei
                        // Bilddateien (siehe `imageEditorMenuItems(for:)`).
                        extraMenuItems: multiRenameMenuItems(for: asset)
                            + zipMenuItems(for: asset, currentProject: currentProject)
                            + imageEditorMenuItems(for: asset, currentProject: currentProject),
                        onToggleExpand: {
                            // GEÄNDERT: siehe Kommentar bei onClick oben –
                            // während der Suche kein Effekt auf den echten,
                            // gespeicherten Zustand.
                            guard assetSearchQuery.isEmpty else { return }
                            projectManager.toggleFolderExpanded(folderID: asset.id, in: currentProject, in: client)
                        },
                        onUngroup: {
                                                    projectManager.ungroupFolder(folderID: asset.id, in: currentProject, in: client)
                                                },
                                                onGroup: {
                                                    // NEU: Öffnet nach dem Erstellen automatisch den
                                                    // (bereits für "Umbenennen..." im Kontextmenü
                                                    // existierenden) Rename-Alert für den neuen Ordner,
                                                    // vorbefüllt mit dem übernommenen Namen des ersten
                                                    // ausgewählten Assets. Der bestehende "Abbrechen"-
                                                    // Button dieses Alerts lässt den Namen unverändert
                                                    // stehen – genau das ist der gewünschte Fallback,
                                                    // falls der Nutzer den automatisch übernommenen
                                                    // Namen doch behalten möchte.
                                                    let newFolderID = projectManager.groupAssetsIntoFolder(assetIDs: selectedAssetIDs.asSet, in: currentProject, in: client)
                                                    selectedAssetIDs.removeAll()
                                                    if let newFolderID,
                                                       let freshProject = getCurrentProject(),
                                                       let newFolder = projectManager.findAsset(by: newFolderID, in: freshProject.assets) {
                                                        // GEÄNDERT (Inline-Umbenennen): siehe
                                                        // `groupSelectedNestedMasterAssets`.
                                                        renamingAssetID = newFolder.id
                                                    }
                                                },
                                                onSortByName: {
                                                    projectManager.sortFolderChildren(folderID: asset.id, by: .name, in: currentProject, in: client)
                                                },
                                                onSortByDate: {
                                                    projectManager.sortFolderChildren(folderID: asset.id, by: .dateAdded, in: currentProject, in: client)
                                                },
                        // NEU (Stammdateien-Feature, Abschnitt 5.4a): Immer
                        // nur EINER der beiden Callbacks gesetzt, je nachdem,
                        // ob dieses Asset laut `isMasterAsset` aktuell schon
                        // im clientweiten Stammasset-Baum referenziert ist.
                        onAddToMasterAsset: isMasterAsset ? nil : {
                            projectManager.addAssetToMasterAssets(assetID: asset.id, project: currentProject, client: client)
                        },
                        onRemoveFromMasterAsset: isMasterAsset ? {
                            projectManager.removeAssetFromMasterAssets(assetID: asset.id, client: client)
                        } : nil,
                        onDragStateChanged: { isDragging in
                            if isDragging {
                                if selectedAssetIDs.contains(asset.id) {
                                    draggingAssetIDs = selectedAssetIDs.asSet
                                } else {
                                    draggingAssetIDs = [asset.id]
                                }
                            } else {
                                draggingAssetIDs.removeAll()
                            }
                        },
                        // NEU: Umsortieren per Drag & Drop. `isReorderDragActive`
                        // ist global für die ganze Liste (irgendein Asset wird
                        // gerade gezogen), `allowsReorderTarget` schließt das
                        // gezogene Element selbst als Ablageziel aus.
                        isReorderDragActive: !draggingAssetIDs.isEmpty,
                        allowsReorderTarget: !draggingAssetIDs.contains(asset.id),
                        onReorderCommit: { edge in
                            guard let currentProject = getCurrentProject(),
                                  !draggingAssetIDs.isEmpty else { return }
                            if edge == .into {
                                projectManager.moveAssets(
                                    assetIDs: draggingAssetIDs,
                                    intoFolderID: asset.id,
                                    in: currentProject,
                                    in: client
                                )
                                // NEU: Ordner automatisch aufklappen, damit
                                // die frisch hineinverschobenen Assets
                                // sofort sichtbar sind, statt scheinbar
                                // "verschwunden" zu wirken.
                                if !(asset.isExpanded ?? true) {
                                    projectManager.toggleFolderExpanded(folderID: asset.id, in: currentProject, in: client)
                                }
                            } else {
                                projectManager.moveAssets(
                                    assetIDs: draggingAssetIDs,
                                    targetAssetID: asset.id,
                                    edge: edge,
                                    in: currentProject,
                                    in: client
                                )
                            }
                        },
                        // NEU (externes Drag & Drop, Schritt 4): Gegenstück
                        // zu `onReorderCommit` oben, aber für Drags, die von
                        // AUSSERHALB der App kommen (Finder/Browser). Wird
                        // von `MultiFileDragHelper` gemeldet, sobald bei
                        // einem solchen Drag tatsächlich auf dieser
                        // Asset-Zeile losgelassen wird – `edge` beschreibt
                        // dieselbe Hälften-/Mitte-Zone wie bei
                        // `onReorderCommit` (`.leading`/`.trailing` = davor/
                        // danach einfügen, `.into` = nur bei Ordnern, direkt
                        // hineinlegen).
                        onExternalDrop: { urls, edge in
                            guard let currentProject = getCurrentProject(), !urls.isEmpty else { return }
                            if edge == .into {
                                projectManager.insertExternalAssets(
                                    urls: urls,
                                    target: .insideFolder(folderID: asset.id),
                                    in: currentProject,
                                    in: client
                                )
                                // Gleiche Komfort-Ergänzung wie bei
                                // `onReorderCommit`: Ziel-Ordner automatisch
                                // aufklappen, damit die neu importierten
                                // Assets sofort sichtbar sind.
                                if !(asset.isExpanded ?? true) {
                                    projectManager.toggleFolderExpanded(folderID: asset.id, in: currentProject, in: client)
                                }
                            } else {
                                projectManager.insertExternalAssets(
                                    urls: urls,
                                    target: .beside(assetID: asset.id, edge: edge),
                                    in: currentProject,
                                    in: client
                                )
                            }
                        },
                        // NEU (Asset per Drag & Drop in ein anderes Projekt
                        // verschieben): Quelle des Drags eindeutig
                        // mitschicken. Ist das gezogene Asset Teil der
                        // aktuellen Auswahl, wandert die gesamte Auswahl mit
                        // (siehe `draggedAssetIDs(clickedAsset:allAssets:)`)
                        // – analog zum bestehenden Verhalten beim Ziehen
                        // hinaus in den Finder. GEÄNDERT (Performance,
                        // Punkt 1): als LAZY Closure, damit die
                        // Auswahl-Filterung nicht mehr pro Kachel und
                        // Render anfällt, sondern erst beim Drag-Start.
                        draggedAssetReference: {
                            DraggedAssetReference(
                                assetIDs: draggedAssetIDs(clickedAsset: asset, allAssets: siblings),
                                sourceProjectID: currentProject.id,
                                clientID: client.id
                            )
                        },
                        // File tiles offer the upload action. The native drag
                        // helper checks the actual selection once per drag.
                        onDragProximityToTopEdgeChanged: !supportsTransfer
                            ? nil
                            : { isNear in
                                transferUploadManager.setHoveringTopZone(isNear)
                            },
                        onDroppedOnTopEdge: !supportsTransfer
                            ? nil
                            : {
                                // Erneut auflösen statt den Wert von oben
                                // einzufangen: Zwischen Drag-Start und
                                // Loslassen kann sich die Auswahl geändert
                                // haben.
                                guard let url = transferUploadURL(for: asset, allAssets: siblings) else { return }
                                transferUploadManager.beginUpload(
                                    projectID: currentProject.id,
                                    clientID: client.id,
                                    fileURL: url
                                )
                                projectManager.setTransferPanelOpen(true, project: currentProject, in: client)
                            },
                        canDropOnTopEdge: {
                            transferUploadURL(for: asset, allAssets: siblings) != nil
                        }
                    )
                    .focused($focusedAssetID, equals: asset.id)
                }

                // HINWEIS (Lazye Asset-Fläche): Hier stand früher der
                // rekursive Aufruf für die Kinder eines aufgeklappten
                // Ordners (per `AnyView` verpackt). Die Kinder sind jetzt
                // eigene Einträge in der flachen Zeilenliste (siehe
                // `assetFlowEntries`) – genau das ermöglicht das lazje
                // Rendern. Die Farbvererbung bleibt identisch: Ein Kind
                // erbt die EIGENE Farbe seines direkten Elternordners.
        }
}

/// Prozessweiter Cache für die gemessenen Titelbreiten (siehe
/// `ProjectDetailView.measuredTitleWidth`).
///
/// Bewusst KEIN `@State`: Der Wert wird während der Body-Auswertung
/// gebraucht, und ein Schreiben in `@State` wäre dort nicht erlaubt
/// („Modifying state during view update") und würde einen weiteren
/// Durchlauf auslösen. Der Cache ist reine Beschleunigung – ohne ihn
/// müsste bei JEDEM Body-Durchlauf für jedes Asset eine Core-Text-Messung
/// laufen.
///
/// GEÄNDERT (Startup-Preload, 2026-09-29):
/// - Nicht mehr `private`, damit `StartupPreloader` den Cache schon während
///   der Start-Animation füllen kann (siehe `warmUp(titles:)`).
/// - Mit Sperre: Der Cache wird jetzt von zwei Threads berührt (Main Thread
///   liest während der Body-Auswertung, der Preloader schreibt im
///   Hintergrund) – ein `Dictionary` ohne Sperre würde dabei früher oder
///   später abstürzen.
/// - Die Schrift liegt in `measure(_:)` – vorher stand sie in
///   `measuredTitleWidth`, und der Preloader hätte sie ein zweites Mal
///   aufschreiben müssen. Messen und Nachschlagen MÜSSEN dieselbe Schrift
///   benutzen, sonst liefert die Vorarbeit eine andere Breite als die
///   Anzeige erwartet.
enum AssetTitleWidthCache {
    /// Der Cache-Schlüssel enthält NEBEN dem Titel auch die tatsächlich
    /// verwendete Schrift. Damit kann eine künftig veränderbare Schrift
    /// keine falschen Breiten liefern.
    ///
    /// Bewusst eine Struktur statt einer zusammengeklebten Zeichenkette:
    /// Eine String-Verkettung pro Lookup würde bei 10.000 Assets 10.000
    /// zusätzliche Allokationen erzeugen (gemessen: das Packen eines
    /// 10.000-Asset-Projekts kostete dadurch ~100 ms statt ~1 ms).
    private struct Key: Hashable {
        let font: String
        let title: String
    }

    private static var storage: [Key: CGFloat] = [:]
    private static let lock = NSLock()

    private static func key(for title: String) -> Key {
        Key(font: fontSignature, title: title)
    }

    private static let fontSignature: String =
        "\(titleFont.fontName)|\(titleFont.pointSize)"

    static func width(for title: String, measure: () -> CGFloat) -> CGFloat {
        let key = key(for: title)
        lock.lock()
        if let cached = storage[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let width = measure()
        store(width, for: key)
        return width
    }

    /// NEU (Startup-Preload): Füllt den Cache im Voraus – wird vom
    /// `StartupPreloader` auf einem Hintergrund-Thread aufgerufen. Bereits
    /// bekannte Titel werden übersprungen, die Funktion ist damit auch
    /// mehrfach aufrufbar.
    static func warmUp(titles: [String]) {
        for title in titles {
            let key = key(for: title)
            lock.lock()
            let known = storage[key] != nil
            lock.unlock()
            guard !known else { continue }
            store(measure(title), for: key)
        }
    }

    /// Die Schrift EINMAL auflösen statt bei jeder Messung.
    ///
    /// ⚠️ GEMESSEN (2026-10-12, an den echten 118 Titeln des größten Projekts):
    /// Der bisherige Weg holte bei JEDEM Aufruf `NSFont(name:size:)` – das
    /// kostete **0,60 ms pro Titel**, für ein Projekt also **~70 ms Arbeit auf
    /// dem Main Thread**, und zwar bei jedem ERSTEN Öffnen eines Projekts (die
    /// Breiten werden für die Zeilenpackung ALLER Kacheln gebraucht, siehe
    /// `assetFlowRows`). Mit der einmal aufgelösten Schrift sind es
    /// **0,02 ms pro Titel (~2,4 ms für das ganze Projekt)** – Faktor 30.
    ///
    /// `static let` wird genau einmal und thread-sicher initialisiert; die
    /// Messung läuft auch aus dem Hintergrund-Vorladen
    /// (`StartupPreloader` → `AssetTitleWidthCache.warmUp`), und `NSFont` ist
    /// für Messungen thread-sicher.
    private static let titleFont: NSFont = NSFont(name: "GoogleSans-Regular_Medium", size: 13)
        ?? NSFont.systemFont(ofSize: 13, weight: .medium)

    /// Die Messung in genau der Schrift, die `AssetItemView` für einen
    /// Kacheltitel verwendet (App-Schrift 13, mittlerer Schnitt).
    static func measure(_ title: String) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: titleFont]).width
    }

    private static func store(_ width: CGFloat, for key: Key) {
        lock.lock()
        // Begrenzte Verdrängung statt Komplettleerung: Der frühere
        // `removeAll` erzeugte nach jedem Überschreiten eine vollständige
        // Kaltphase – alle Titel mussten neu gemessen werden. Jetzt fallen
        // nur die ältesten Einträge weg.
        if storage.count >= 8000 {
            for old in storage.keys.prefix(2000) { storage[old] = nil }
        }
        storage[key] = width
        lock.unlock()
    }
}

// MARK: - FlowLayout Definition

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + result.positions[index].x, y: bounds.minY + result.positions[index].y), proposal: .unspecified)
        }
    }

    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (positions: [CGPoint], size: CGSize) {
        let width = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var maxHeight: CGFloat = 0
        var positions: [CGPoint] = []

        for subview in subviews {
            let subviewSize = subview.sizeThatFits(.unspecified)
            if x + subviewSize.width > width, x > 0 {
                x = 0
                y += maxHeight + spacing
                maxHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            maxHeight = max(maxHeight, subviewSize.height)
            x += subviewSize.width + spacing
        }

        let totalHeight = y + maxHeight
        return (positions, CGSize(width: width, height: totalHeight))
    }
}

/// Quadratischer Premiere-Pro-Logo-Button. Verwendet bewusst denselben
/// "Lift"-Hover-Effekt (3D-Neigung, Skalierung, Doppel-Schatten, Glanz-
/// Overlay) wie die Asset-Kacheln in `AssetItemView`, damit er sich optisch
/// nahtlos zwischen ihnen einfügt.
private struct PremiereProLogoButton: View {
    let action: () -> Void

    @State private var isHovering: Bool = false

    /// Kantenlänge des quadratischen Logos.
    private let size: CGFloat = 40

    /// Eckenradius – etwas runder als die Asset-Kacheln (dort 6), damit
    /// das quadratische Logo weicher wirkt.
    private let cornerRadius: CGFloat = 12

    private var glanzOpacity: Double {
        isHovering ? 0.16 : 0
    }

    private var borderColor: Color {
        isHovering ? Color.accentColor.opacity(0.55) : Color.gray.opacity(0.3)
    }

    private var borderLineWidth: CGFloat {
        isHovering ? 1.5 : 1
    }

    var body: some View {
        Button(action: action) {
            // "PremiereProLogo" muss als Image Set in Assets.xcassets liegen
            // (siehe Import-Anleitung).
            Image("PremiereProLogo")
                .smoothlyScaled()
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))

                // Glanz-Overlay – wie bei AssetItemView nur beim Hover sichtbar.
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(glanzOpacity),
                                    Color.white.opacity(0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottom
                            )
                        )
                        .allowsHitTesting(false)
                )

                // Rahmen: Hover > Normal.
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(borderColor, lineWidth: borderLineWidth)
                )

                // Derselbe 3D-"Lift"-Effekt wie bei den Asset-Kacheln.
                // GEÄNDERT: Kennwerte aus `AssetLiftEffect`.
                .rotation3DEffect(
                    .degrees(isHovering ? AssetLiftEffect.tiltDegrees : 0),
                    axis: (x: 1, y: 0, z: 0),
                    anchor: .bottom,
                    // GEÄNDERT (Performance): Perspektive NUR beim Lift –
                    // siehe ausführliche Begründung an `AssetItemView`.
                    perspective: isHovering ? 0.35 : 0
                )
                .scaleEffect(isHovering ? AssetLiftEffect.hoverScale : 1.0)
                .shadow(
                    color: .black.opacity(isHovering ? 0.22 : 0),
                    radius: isHovering ? 8 : 0,
                    y: isHovering ? 6 : 0
                )
                .shadow(
                    color: .black.opacity(isHovering ? 0.12 : 0),
                    radius: isHovering ? 2 : 0,
                    y: isHovering ? 1 : 0
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        // GEÄNDERT: Dauer aus `AssetLiftEffect` (war 0,15 s, jetzt 0,10 s) –
        // der Knopf liegt im selben Raster wie die Asset-Kacheln und muss
        // sich deshalb exakt genauso verhalten.
        .animation(.easeOut(duration: AssetLiftEffect.hoverDuration), value: isHovering)
        .help("Premiere Pro Projekt öffnen")
    }
}

struct AssetItemView: View {
    // NEU (ZIP-Feature, Ladebalken): Zugriff auf `projectManager.zipOperations`,
    // um zu erkennen, ob dieses Asset gerade gepackt wird (dunkelgrauer
    // Platzhalter-Look) bzw. ob GERADE AUS DIESEM ZIP heraus entpackt wird
    // (orangener ZIP-Look bleibt, zusätzlicher Ladebalken obendrauf) – siehe
    // `runningZipOperation` weiter unten.
    @Environment(ProjectManager.self) private var projectManager

    // NEU (Asset-Info-Tooltip, Phase 1): WICHTIG – dieser Controller wird
    // hier ausschließlich AUFGERUFEN (in den Closures unten), niemals im
    // `body` GELESEN. Sonst würde jeder Hover irgendeiner Kachel die
    // gesamte Asset-Fläche neu rendern (siehe Kommentar am Controller).
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController

    let asset: ProjectAsset
    let assetURL: URL
    let isSelected: Bool
    let selectedCount: Int
    let dragURLs: () -> [URL]
    // NEU: true, während dieses Asset Teil einer aktiven nativen Drag-Session ist.
    let isDragging: Bool
    // NEU: Pastell-Hintergrundtönung, geerbt vom direkten Elternordner
    // (siehe `renderAssetViews`). `nil`, wenn dieses Asset auf oberster
    // Ebene liegt oder keiner seiner Elternordner eine Farbe trägt.
    let backgroundTint: FolderColor?
    
    let onClick: () -> Void
    let onDoubleClick: () -> Void
    /// NEU (Inline-Umbenennen): ID des Assets, dessen Titel gerade direkt in
    /// einer Kachel bearbeitet wird. Wird von außen gehalten (statt lokal),
    /// damit auch das Programm die Bearbeitung starten kann – nach dem
    /// Gruppieren startet der frisch angelegte Ordner z.B. direkt darin.
    @Binding var renamingAssetID: UUID?
    /// GEÄNDERT (Inline-Umbenennen): bekam vorher keinen Parameter und löste
    /// nur den Alert aus, bekommt jetzt den fertig getippten Titel.
    let onRename: (String) -> Void
    let onDelete: () -> Void
    // NEU (ZIP-Feature): Zusätzliche, aufrufer-spezifische Kontextmenü-
    // Einträge ("Als ZIP packen...", "Entpacken") – exakt dasselbe Prinzip
    // wie `referenceExtraMenuItems`/`folderExtraMenuItems` bei
    // MasterAssetItemView/folderTile, siehe `zipMenuItems(for:...)` weiter
    // unten. Leer per Default, verändert also nichts an bestehenden
    // Aufrufern. WICHTIG: Position in der Property-Liste muss zur Position
    // im jeweiligen Aufruf passen (direkt nach `onDelete`), sonst meckert
    // der Compiler über die Argument-Reihenfolge.
    var extraMenuItems: [AssetContextMenuItem] = []
    let onToggleExpand: (() -> Void)?
    let onUngroup: (() -> Void)?
    let onGroup: (() -> Void)?
    // NEU: Sortieren des Ordnerinhalts ("Nach Namen sortieren" / "Nach
    // Erstellungsdatum sortieren" im Kontextmenü, siehe MultiFileDragHelper).
    let onSortByName: (() -> Void)?
    let onSortByDate: (() -> Void)?
    // NEU (Stammdateien-Feature, Abschnitt 5.4a): Immer nur EINER der
    // beiden `!= nil`, gesteuert von `renderAssetViews` anhand von
    // `projectManager.isMasterAsset(asset.id, in: client)`.
    let onAddToMasterAsset: (() -> Void)?
    let onRemoveFromMasterAsset: (() -> Void)?
    // NEU: Wird von multiFileDrag() aufgerufen, sobald eine Drag-Session beginnt (true)
    // bzw. endet (false), damit ProjectDetailView den globalen Drag-Zustand pflegen kann.
    let onDragStateChanged: (Bool) -> Void

    // NEU: Umsortieren per Drag & Drop (siehe MultiFileDragHelper.swift).
    let isReorderDragActive: Bool
    let allowsReorderTarget: Bool
    let onReorderCommit: (AssetReorderEdge) -> Void
    // NEU (externes Drag & Drop, Schritt 4): Gegenstück zu `onReorderCommit`
    // für Drags von AUSSERHALB der App (Finder/Browser) – siehe
    // MultiFileDragHelper.swift für die eigentliche Erkennung (Prüfung auf
    // `sender.draggingSource == nil`) sowie `prepareForDragOperation`/
    // `performDragOperation`, die die abgelegten URLs aus der Pasteboard
    // lesen. `edge` verwendet dieselbe Zonen-Einteilung wie beim internen
    // Umsortieren (`.leading`/`.trailing`/`.into`).
    let onExternalDrop: (([URL], AssetReorderEdge) -> Void)?

    // NEU (Stammdateien-Feature, Ordner-Inhalte): Optionale, erzwungene
    // Akzentfarbe – überschreibt NUR die Auswahl-/Rahmenfarbe (siehe
    // `selectionFillColor`/`borderColor` unten), alles andere (Icons,
    // Hover-Lift, Layout, Drag & Drop, QuickLook, Kontextmenü) bleibt
    // 1:1 identisch zu einem normalen Asset. Default `nil` (= normales
    // `Color.accentColor`-Verhalten wie bisher), damit der bestehende
    // Aufruf in `renderAssetViews` unverändert bleibt – wird aktuell
    // ausschließlich von `renderNestedFolderAssetViews` (Stammasset-
    // Ordnerinhalt) mit `Color.masterAssetTurquoise` gesetzt.
    var accentTint: Color? = nil

    // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben):
    // Zusätzlicher, eindeutiger Drag-Payload (siehe
    // `DraggedAssetReference.swift`), den `.multiFileDrag(...)` unten neben
    // den echten Datei-URLs mit auf die Pasteboard legt – erst dadurch weiß
    // die Empfängerseite (`ProjectListView.ProjectCardRow`) EXAKT, welche
    // Assets aus welchem Projekt gezogen wurden, statt das über Dateipfade
    // raten zu müssen (was für Ordner-Assets gar nicht funktionieren kann).
    // Default `nil` = kein solcher Payload, Drag-Verhalten wie bisher.
    // Bewusst als LETZTE Property deklariert, damit der Memberwise-
    // Initializer für bestehende Aufrufe unverändert bleibt.
    var draggedAssetReference: (() -> DraggedAssetReference?)? = nil

    // NEU (transfer.it-Upload-Feature): Weiterreichung an
    // `.multiFileDrag(...)` unten. Beide `nil` bei allem, was nicht am
    // Feature teilnimmt (Ordner, Links, Mehrfachauswahl, bereits laufende
    // Session) – der Helper wertet genau diese Nil-heit aus. MUSS als
    // LETZTE Properties stehen (Memberwise-Initializer, siehe Kommentar
    // bei `draggedAssetReference`).
    var onDragProximityToTopEdgeChanged: ((Bool) -> Void)? = nil
    var onDroppedOnTopEdge: (() -> Void)? = nil
    var canDropOnTopEdge: () -> Bool = { true }

    // NEU: Rein lokaler Hover-Zustand für den "Maus drüber"-Effekt.
    @State private var isHovering: Bool = false

    // NEU (Doppelklick-Rückmeldung, auf Wunsch): Die Kachel springt beim
    // Doppelklick ZWEIMAL kurz hintereinander.
    ///
    /// Zwei getrennte Werte, weil der Sprung aus einem Versatz nach oben
    /// UND einer leichten Vergrößerung besteht (nur Versatz wirkt wie ein
    /// "Hüpfen", nur Skalierung wie ein "Ploppen"). Der Versatz wirkt
    /// ZUSÄTZLICH zum Lift-Scale unten – ohne Doppelklick ist er exakt
    /// `0`/`1` und ändert gar nichts.
    @State private var doubleClickLift: CGFloat = 0
    @State private var doubleClickScale: CGFloat = 1
    @State private var doubleClickTask: Task<Void, Never>?

    /// NEU (Doppelklick-Rückmeldung): Lässt diese Kachel zweimal kurz
    /// aufspringen.
    ///
    /// Bewusst über einen eigenen Task statt über geschachtelte
    /// `withAnimation(...).delay(...)`-Aufrufe: Nur so lassen sich die
    /// beiden Sprünge sauber abbrechen, wenn der Nutzer schnell mehrfach
    /// doppelklickt – sonst würden sich mehrere Animationsketten
    /// überlagern und die Kachel würde unruhig nachzuckeln.
    private func playDoubleClickBounce() {
        doubleClickTask?.cancel()
        doubleClickTask = Task { @MainActor in
            for _ in 0..<2 {
                // Hoch: Feder mit wenig Dämpfung, damit es "poppt".
                withAnimation(.spring(response: 0.17, dampingFraction: 0.46)) {
                    doubleClickLift = -6
                    doubleClickScale = 1.05
                }
                try? await Task.sleep(for: .milliseconds(115))
                guard !Task.isCancelled else { return }

                // Runter: easeIn, damit sie "landet" statt nachzufedern.
                withAnimation(.easeIn(duration: 0.15)) {
                    doubleClickLift = 0
                    doubleClickScale = 1
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
        }
    }

    // NEU: Welche Hälfte dieser Zeile aktuell als Umsortier-Ziel markiert
    // ist (für den Einfüge-Indikator-Strich). `nil` = kein aktives Ziel.
    @State private var reorderHoverEdge: AssetReorderEdge? = nil

    // NEU: Die folgenden computed properties lagern die zuvor direkt inline
    // in der Modifier-Kette stehenden Ternary-Ausdrücke aus. Rein kosmetisch
    // ohne Verhaltensänderung – aber notwendig, damit der Swift-Type-Checker
    // die (durch den zusätzlichen Ordner-Tönungs-Hintergrund noch länger
    // gewordene) Kette in `body` weiterhin in angemessener Zeit auflösen
    // kann ("unable to type-check in reasonable time"). Jeder einzelne
    // Ausdruck bekommt dadurch einen konkreten, bereits feststehenden Typ
    // (z.B. `Color`), statt gemeinsam mit der gesamten View-Kette
    // typinferiert werden zu müssen.

    /// Ob der "Lift"-Effekt (3D-Neigung, Skalierung, Schatten, Glanz) gerade
    /// aktiv sein soll: nur beim Hover und nicht während eines Drags.
    private var isLiftActive: Bool {
        isHovering && !isDragging
    }

    /// Hintergrundfarbe für Auswahl > Hover > Normal.
    private var selectionFillColor: Color {
        if isSelected {
            return (accentTint ?? Color.accentColor).opacity(0.3)
        } else if isHovering {
            return (accentTint ?? Color.gray).opacity(accentTint == nil ? 0.12 : 0.1)
        } else {
            return Color.clear
        }
    }

    /// NEU: Pastell-Tönung des Elternordners (siehe `backgroundTint`).
    private var folderTintFillColor: Color {
        backgroundTint?.pastelBackground ?? Color.clear
    }

    /// NEU: EIGENE Farbe dieses Assets, falls es selbst ein eingefärbter
    /// Ordner ist – bewusst intensiver als `folderTintFillColor` (welche nur
    /// die von einem Elternordner GEERBTE, leichte Tönung ist), damit ein
    /// Ordner selbst deutlicher als seine eigenen Kind-Assets hervorsticht.
    private var ownFolderFillColor: Color {
        guard asset.type == .folder, let color = asset.folderColor else { return .clear }
        return color.ownRowBackground
    }

    /// Deckkraft des Glanz-Overlays.
    private var glanzOpacity: Double {
        isLiftActive ? 0.16 : 0
    }

    // MARK: - ZIP-Design (Wunsch: eigenes, sofort erkennbares Aussehen für
    // ZIP-Archiv-Assets: warm-goldener Hintergrund, orangene Outline,
    // dunkler Schatten vom Kartenrand her).
    //
    // Bewusst NUR für normale Projekt-Assets aktiv (`accentTint == nil`),
    // NICHT für Stammasset-/Masterasset-Kontexte – dort wird `AssetItemView`
    // zwar für den Ordnerinhalt wiederverwendet (siehe `accentTint`-Doku
    // oben), soll optisch aber weiterhin einheitlich türkis bleiben statt
    // vom ZIP-Look überlagert zu werden.

    /// Ob diese Zeile das besondere ZIP-Design bekommen soll.
    private var isZipFile: Bool {
        asset.type == .file && asset.isZipArchive && accentTint == nil
    }

    // MARK: - ZIP-Feature: Laufender Pack-/Entpack-Vorgang (Ladebalken)

    /// NEU (Performance bei vielen Assets): Ein Eintrag in
    /// `projectManager.zipOperations` kann ÜBERHAUPT NUR zu einer ZIP-Datei
    /// existieren (wird gerade gepackt oder ist Quelle eines Entpackvorgangs)
    /// oder zu einem ORDNER (Ziel eines Entpackvorgangs, siehe
    /// `ProjectManager.unzipAsset`). Für alle übrigen Kacheln – den weitaus
    /// größten Teil einer langen Liste – ist das Dictionary damit gar nicht
    /// erst relevant.
    ///
    /// Das ist mehr als ein gesparter Lookup: `zipOperations` gehört zum
    /// beobachteten `@Observable`-Zustand, und JEDER Lesezugriff im `body`
    /// meldet die Kachel als Beobachter an. Ohne diese Einschränkung
    /// invalidierte jeder Fortschritts-Update eines laufenden Vorgangs (bis
    /// zu ~20 pro Sekunde) die Bodies ALLER Kacheln des Projekts.
    private var isZipFeatureRelevant: Bool {
        asset.type == .folder || (asset.type == .file && asset.isZipArchive)
    }

    /// Die Ladebalken-relevante Operation für DIESE Zeile, falls gerade
    /// eine läuft – zwei Fälle:
    /// - Dieses Asset IST der frisch angelegte, noch geschriebene
    ///   ZIP-Platzhalter selbst (`zipOperations[asset.id]`, Kind
    ///   `.packing`).
    /// - Dieses Asset ist ein ZIP, aus dem GERADE entpackt wird – die
    ///   Operation hängt dann am neu angelegten Ziel-ORDNER, referenziert
    ///   aber über `sourceZipAssetID` zurück auf dieses Asset (siehe
    ///   `ProjectManager_zip.swift`, `unzipAsset`).
    private var runningZipOperation: ProjectManager.ZipOperation? {
        guard isZipFeatureRelevant else { return nil }
        if let own = projectManager.zipOperations[asset.id] {
            return own
        }
        guard isZipFile else { return nil }
        return projectManager.zipOperations.values.first {
            $0.kind == .extracting && $0.sourceZipAssetID == asset.id
        }
    }

    /// NEU (ZIP-Feature, "Vorgang abbrechen"): Der eigentliche SCHLÜSSEL
    /// von `projectManager.zipOperations`, unter dem `runningZipOperation`
    /// (siehe oben) gefunden wurde – wird für `cancelZipOperation`
    /// benötigt. Beim Packen ist das identisch zu `asset.id` (Operation
    /// und sichtbares Platzhalter-Asset teilen dieselbe ID), beim
    /// Entpacken dagegen die ID des neu angelegten Ziel-ORDNERS, NICHT
    /// die dieses (Quell-ZIP-)Assets – siehe Kommentar bei
    /// `ZipOperation.sourceZipAssetID`.
    private var runningZipOperationKey: UUID? {
        guard isZipFeatureRelevant else { return nil }
        if projectManager.zipOperations[asset.id] != nil {
            return asset.id
        }
        guard isZipFile else { return nil }
        return projectManager.zipOperations.first {
            $0.value.kind == .extracting && $0.value.sourceZipAssetID == asset.id
        }?.key
    }

    /// Ob DIESES Asset selbst der noch im Schreiben befindliche
    /// ZIP-Platzhalter ist. Bestimmt, ob `packingFraction` (unten) den
    /// Verlauf 0...1 abbildet oder ob das Asset längst fertig ist.
    private var isPackingPlaceholder: Bool {
        guard isZipFeatureRelevant else { return false }
        return projectManager.zipOperations[asset.id]?.kind == .packing
    }

    /// Solange eine Operation läuft, ist die Kachel nicht benutzbar (kein
    /// Klick, kein Umbenennen/Löschen, kein Raus-Ziehen per Drag & Drop) –
    /// verhindert u.a., dass eine noch unvollständig geschriebene
    /// ZIP-Datei aus der App herausgezogen wird.
    private var isBusyWithZipOperation: Bool {
        runningZipOperation != nil
    }

    /// NEU (ZIP-Feature, "Vorgang abbrechen"): Die tatsächlich an
    /// `.multiFileDrag(...)` übergebenen Zusatz-Menüeinträge. Läuft
    /// gerade ein Pack-/Entpack-Vorgang für dieses Asset, ersetzt das die
    /// von außen übergebenen, "normalen" `extraMenuItems` (z.B. "Als ZIP
    /// packen...") komplett durch GENAU EINEN Eintrag ("Vorgang
    /// abbrechen") – die restlichen ergeben auf einer noch unfertigen
    /// Datei keinen Sinn und werden über `isBusyOperation` an
    /// `AssetInteractionNSView.rightMouseDown` ohnehin exklusiv gezeigt
    /// (siehe `MultiFileDragHelper.swift`).
    private var effectiveExtraMenuItems: [AssetContextMenuItem] {
        guard isBusyWithZipOperation else { return extraMenuItems }
        return [
            AssetContextMenuItem(title: "Vorgang abbrechen", isDestructive: true) {
                cancelRunningZipOperation()
            }
        ]
    }

    /// NEU (ZIP-Feature, "Vorgang abbrechen"): Bricht den für dieses
    /// Asset laufenden Pack-/Entpack-Vorgang ab, sofern einer läuft.
    /// Nutzt `runningZipOperationKey` statt blind `asset.id` – beim
    /// Entpacken ist die Operation unter der ID des neu angelegten
    /// Ziel-ORDNERS registriert, nicht unter der dieses (Quell-ZIP-)
    /// Assets (siehe dortiger Kommentar). Der eigentliche Abbruch selbst
    /// ist bereits kooperativ: `ProjectManager.cancelZipOperation` setzt
    /// nur ein Flag, das der jeweilige Hintergrund-Task über die
    /// `isCancelled`-Closure abfragt (siehe `FileSystemService_zip.swift`)
    /// – die Kachel verschwindet danach automatisch wieder, sobald
    /// `finishZipOperation` den halbfertigen Vorgang aufräumt.
    private func cancelRunningZipOperation() {
        guard let key = runningZipOperationKey else { return }
        projectManager.cancelZipOperation(assetID: key)
    }

    /// Fortschritt (0...1) des ÜBERGANGS vom neutralen Platzhalter-Design
    /// zum fertigen, goldenen ZIP-Design. Solange dieses Asset selbst
    /// gepackt wird, ist das exakt der Fortschritt des Pack-Vorgangs
    /// (0% = "genau das Design, das der Platzhalter jetzt schon hat",
    /// 100% = fertiges ZIP-Asset). Ist das Asset bereits fertig (oder war
    /// es nie ein Platzhalter), immer `1` – reines, konstantes Gold-Design.
    /// GEÄNDERT: Ersetzt das vorherige harte Umschalten zwischen "ganz
    /// grau" und "ganz golden" durch einen weichen Verlauf über genau
    /// diesen Wert (siehe `zipFillColor`/`borderColor`/Icon-Sättigung).
    private var packingFraction: Double {
        guard isPackingPlaceholder else { return 1 }
        return projectManager.zipOperations[asset.id]?.fraction ?? 0
    }

    /// Lineare Interpolation zweier Werte – kleiner Hilfsbaustein für die
    /// Farbverläufe unten, damit dort keine Wiederholungen von
    /// `a + (b - a) * t` nötig sind.
    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    /// Basisfarbe (ohne Deckkraft) des NEUTRALEN Platzhalter-Zustands bei
    /// 0% Fortschritt – exakt der Grauton, den das Ladebalken-Asset schon
    /// vorher hatte.
    private var packingGrayBaseRGB: (r: Double, g: Double, b: Double) { (0.16, 0.16, 0.16) }
    private var packingGrayTargetOpacity: Double { isHovering ? 0.85 : 0.75 }

    /// Basisfarbe (ohne Deckkraft) des fertigen, goldenen ZIP-Hintergrunds
    /// bei 100% Fortschritt.
    private var zipGoldBaseRGB: (r: Double, g: Double, b: Double) { (0.96, 0.82, 0.42) }
    private var zipGoldTargetOpacity: Double { isHovering ? 0.6 : 0.48 }

    /// Helle, warm-gelbe Flächenfarbe für FERTIGE ZIP-Archiv-Assets
    /// (`packingFraction == 1`). Bleibt als eigener Name erhalten, weil
    /// z.B. der Rand-Schatten (`zipEdgeShadowOverlay`) unabhängig davon
    /// weiterhin denselben "Ziel"-Goldton als Kontext braucht.
    private var zipFillColor: Color {
        Color(red: zipGoldBaseRGB.r, green: zipGoldBaseRGB.g, blue: zipGoldBaseRGB.b)
            .opacity(zipGoldTargetOpacity)
    }

    /// Schatten, der vom Rand des Buttons ausgeht – aber INNERHALB der
    /// Kachel, auf der gelben Fläche liegt, statt außerhalb der Karte einen
    /// klassischen Drop-Shadow zu werfen (das war der vorherige, zu
    /// entfernende Effekt) und statt auf/über der orangenen Outline zu
    /// sitzen: `.inset(by: 3)` rückt den Rahmen, von dem der Schatten
    /// ausgeht, ein paar Punkte nach innen, sodass zwischen orangener
    /// Outline und Schatten ein schmaler, reingelber Streifen bleibt.
    /// `.clipShape` (auf der vollen Kartenform, also OHNE das Inset)
    /// verhindert außerdem, dass der Blur nach außen über den Button
    /// hinausragt.
    ///
    /// WICHTIG: `.compositingGroup()` VOR `.blur(...)` – ohne das rendert
    /// SwiftUI den halbtransparenten schwarzen Ring auf transparentem Grund
    /// ohne vormultiplizierten Alphakanal, wodurch der geblurrte Rand statt
    /// dunkler zu werden einen HELLEN Halo erzeugt (bekannter SwiftUI-Bug
    /// bei `.blur()` auf teiltransparenten Shapes). `.compositingGroup()`
    /// "flacht" die Form vorher zu einer einzelnen, korrekt vormultiplizierten
    /// Bitmap ab – erst dadurch verdunkelt der Blur tatsächlich statt
    /// aufzuhellen.
    private var zipEdgeShadowOverlay: some View {
        RoundedRectangle(cornerRadius: 6)
            .inset(by: 3)
            .strokeBorder(Color.black.opacity(isHovering ? 0.25 : 0.35), lineWidth: 10)
            .compositingGroup()
            .blur(radius: 5)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .allowsHitTesting(false)
    }

    /// Rahmenfarbe für Auswahl > Hover > Normal. Ist `accentTint` gesetzt
    /// (Stammasset-Ordnerinhalt), bleibt der Rahmen auch im Ruhezustand
    /// dezent eingefärbt statt neutral grau – exakt dasselbe "immer
    /// türkis, kräftiger bei Hover/Auswahl"-Muster wie bei den
    /// Top-Level-Stammasset-Kacheln (`MasterAssetItemView.borderColor`).
    private var borderColor: Color {
        if isZipFile {
            // GEÄNDERT (Ladebalken-Verlauf): Statt hart zwischen "grau,
            // keine besondere Outline" und "orange" umzuschalten, wird
            // linear von Grau (0%) zu Orange (100%) übergeblendet – exakt
            // dieselbe Fortschrittszahl wie beim Hintergrund
            // (`packingFraction`), sodass beides synchron "ankommt".
            let t = packingFraction
            let grayOpacity = isHovering ? 0.55 : 0.4
            let orangeOpacity = isSelected ? 1.0 : (isHovering ? 0.85 : 0.55)
            return Color(
                red: lerp(0.5, 1.0, t),
                green: lerp(0.5, 0.58, t),
                blue: lerp(0.5, 0.0, t)
            ).opacity(lerp(grayOpacity, orangeOpacity, t))
        } else if isSelected {
            return accentTint ?? Color.accentColor
        } else if isHovering {
            return (accentTint ?? Color.accentColor).opacity(0.55)
        } else if let accentTint {
            return accentTint.opacity(0.6)
        } else {
            return Color.gray.opacity(0.3)
        }
    }

    private var borderLineWidth: CGFloat {
        (isSelected || isHovering) ? 1.5 : 1
    }

    // NEU (Drag & Drop "in Ordner verschieben"): Solange die mittlere Zone
    // dieser (Ordner-)Zeile als Umsortier-Ziel markiert ist, wird der
    // normale Auswahl-/Hover-Rahmen durch einen deutlich kräftigeren,
    // durchgehenden Akzent-Rahmen ersetzt – im Gegensatz zum schmalen
    // Einfüge-Strich bei `.leading`/`.trailing` (siehe Overlay weiter
    // unten) soll "ganzer Ordner ist Ziel" auch als GANZE Zeile zu sehen
    // sein, nicht nur an einer Kante.
    private var isFolderDropTarget: Bool {
        reorderHoverEdge == .into
    }

    private var effectiveBorderColor: Color {
        isFolderDropTarget ? Color.accentColor : borderColor
    }

    private var effectiveBorderLineWidth: CGFloat {
        isFolderDropTarget ? 2.5 : borderLineWidth
    }

    /// NEU (Asset-Info-Tooltip, Phase 1): Ausgelagert statt als Ausdruck
    /// direkt im `.help(...)` – die Modifier-Kette dieser View ist bereits
    /// der bekannte Treiber für "unable to type-check this expression in
    /// reasonable time" (siehe Kommentare an `assetScrollSection`).
    ///
    /// Leerer String = kein nativer Tooltip; genau das ist für echte
    /// Mediendateien gewollt, weil der neue Tooltip sie übernimmt.
    private var helpText: String {
        switch asset.type {
        case .folder: return "Ordner: \(asset.title)"
        case .link: return asset.pathOrURL
        default: return ""
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            // Pfeil-Icon für Ordner (Ein-/Ausklappen)
            //
            // WICHTIG (Bug 3 Fix): Das Chevron liegt jetzt AUSSERHALB des
            // per .multiFileDrag() überlagerten Bereichs (siehe unten).
            // Vorher lag die NSView als .overlay über der GESAMTEN HStack
            // (inkl. Chevron) und hat mouseDown/rightMouseDown zuerst
            // abgefangen — ein Klick auf den Pfeil landete deshalb immer
            // als generischer onClick, nie als onToggleExpand. Durch die
            // Trennung in ein eigenständiges Chevron-Element außerhalb
            // des Overlays kommt sein .onTapGesture jetzt tatsächlich an.
            if asset.type == .folder {
                Image(systemName: (asset.isExpanded ?? true) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onToggleExpand?()
                    }
            }

            // Inhalt (Icon + Titel), auf den Auswahl, Rahmen und
            // Multi-File Drag & Drop / Kontextmenü angewendet werden.
            HStack(spacing: 8) {
                // Asset Icon
                // GEÄNDERT (ZIP-Design, Ladebalken-Verlauf): Das farbige
                // "ZIP"-Icon ist jetzt von Anfang an sichtbar (auch beim
                // frisch angelegten Platzhalter) – `.saturation(...)` fährt
                // es aber synchron mit `packingFraction` von komplett
                // schwarz-weiß (0%, `.saturation(0)`) zu voller Farbe (100%,
                // `.saturation(1)`) hoch, statt es erst bei Fertigstellung
                // gegen das generische Datei-Icon auszutauschen.
                if isZipFile {
                    Image("ZIP")
                        .smoothlyScaled()
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                        .saturation(packingFraction)
                } else if AppSettingsStore.shared.data.list.showAssetIcons {
                    // NEU (Einstellungen-Ausbau): Symbole abschaltbar (siehe
                    // `ListSettings.showAssetIcons`). Das ZIP-Symbol bleibt
                    // davon unberührt: Es ist kein Hinweis auf den Dateityp,
                    // sondern zeigt den laufenden Packvorgang an – ohne es
                    // gäbe es für den Fortschritt keine sichtbare Stelle.
                    //
                    // NEU (Format-Symbole, 2026-09-29): Dateien bekommen ihr
                    // ENDUNGS-abhängiges Symbol (Badge mit Familienfarbe +
                    // Symbol + Endung bzw. das Icon des zuständigen
                    // Programms, siehe `AssetFileIcon`). Ordner und Links
                    // behalten die bisherigen SF-Symbole in ihrer Farbe –
                    // dort trägt die FARBE eine echte Bedeutung
                    // (Ordnerfarbe, Türkis der Stammordner).
                    if asset.type == .file {
                        AssetFileIcon(fileExtension: asset.fileExtension)
                    } else {
                        Image(systemName: iconName(for: asset))
                            .foregroundStyle(iconColor(for: asset))
                    }
                }

                // Titel
                // GEÄNDERT (Inline-Umbenennen): Der Titel wird an Ort und
                // Stelle bearbeitbar – Schrift, Ausrichtung und Zeilenanzahl
                // sind EXAKT die des Anzeigetexts, damit die Kachel beim
                // Umschalten nicht springt (siehe `InlineRenameText`).
                InlineRenameText(
                    // NEU (Einstellungen-Ausbau): Die Dateiendung lässt sich
                    // für die Anzeige ausblenden (siehe
                    // `ListSettings.hideFileExtensions`). Der BEARBEITETE
                    // Text bleibt davon unberührt – dort steht immer der
                    // vollständige Name, denn das ist der Wert, der
                    // gespeichert wird.
                    text: assetDisplayTitle(asset.title, isFile: asset.type == .file),
                    font: .appFont(size: 13, weight: .medium),
                    // NEU (Wunsch 2026-10-02): Hier steht ein DATEINAME – beim
                    // Umbenennen ist deshalb nur der Name ohne die Endung
                    // markiert, und die Endung bleibt beim Tippen stehen.
                    selectsNameWithoutExtension: asset.type == .file,
                    isEditing: Binding(
                        get: { renamingAssetID == asset.id },
                        set: { newValue in renamingAssetID = newValue ? asset.id : nil }
                    ),
                    onCommit: onRename
                )
                    // NEU (ZIP-Feature, Ladebalken): Heller Titel auf dem
                    // dunkelgrauen Packing-Hintergrund, damit er lesbar
                    // bleibt – unabhängig vom systemweiten Hell/Dunkel-Modus.
                    .foregroundStyle(isPackingPlaceholder ? Color.white.opacity(0.9) : Color.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Hintergrund, von unten nach oben: durchscheinende "Glas"-Fläche
            // (blurrt alles dahinter) < geerbte Pastelltönung des
            // Elternordners < eigene (intensivere) Farbe, falls dieses Asset
            // selbst ein eingefärbter Ordner ist < Auswahl/Hover. Weiterhin
            // in EINEM .background()-Aufruf per ZStack zusammengefasst statt
            // mehreren separaten .background()-Aufrufen, damit die Modifier-
            // Kette kurz bleibt (siehe Kommentar bei den computed properties
            // oben).
            //
            // NEU (ersetzt das frühere Masken-/Blur-/Schatten-Feature des
            // Foto-Wurf-Stapels, siehe PhotoTossOverlay): Statt pro
            // Foto-Kachel zu berechnen, ob sie GERADE diesen Button
            // überdeckt, und dort selektiv zu blurren/verdunkeln, liegt
            // jetzt einfach diese Fläche permanent hinter dem Button-Inhalt.
            // Weil sie hier – VOR den Hover-Lift-Modifiern weiter unten
            // (rotation3DEffect/scaleEffect/shadow) – Teil derselben
            // Modifier-Kette ist, wird sie exakt so mitgekippt/-skaliert/
            // -verschoben wie der Button selbst; eine eigene Überdeckungs-
            // Berechnung gegen Foto-Kacheln entfällt dadurch komplett.
            //
            // GEÄNDERT (auf Wunsch, "Liquid Glass"-Look): Statt einer
            // blickdichten, fensterhintergrundfarbenen Fläche jetzt ein
            // `.ultraThinMaterial` – SwiftUIs eingebautes "Glas"-Material,
            // das alles DAHINTER (z.B. eine gerade vorbeifliegende
            // Foto-Kachel) live weichzeichnet, dabei aber leicht
            // durchscheinend bleibt, statt es komplett zu verdecken. Titel/
            // Icon bleiben trotzdem gut lesbar, weil Material zusätzlich zum
            // Blur automatisch einen dezenten, hell/dunkel-adaptiven
            // Weichzeichner-Tint mitbringt. Ein hauchdünner, halbtransparent
            // weißer Rand simuliert zusätzlich die typische Glaskante.
            // GEÄNDERT (auf Wunsch, Schwarz/Weiß-Effekt): `.saturation(0)`
            // NUR auf die Material-Fläche selbst (nicht auf die gesamte
            // ZStack) – entsättigt dadurch ausschließlich das, was durch
            // das Glas HINDURCHSCHEINT (den weichgezeichneten Hintergrund,
            // z.B. eine vorbeifliegende Foto-Kachel), während die
            // Tönungs-/Auswahl-Ebenen, die weiter oben in derselben ZStack
            // darüberliegen, weiterhin ihre normale Farbe behalten.
            //
            // ZURÜCKGENOMMEN (Performance-Bugfix): Das Material ist wieder
            // raus. Ein `.ultraThinMaterial` ist ein echter
            // Backdrop-Filter: Jede Kachel lässt das System pro Frame den
            // Bereich HINTER sich neu weichzeichnen. Laufen dort – im
            // Bereich der frei schwebenden Foto-Kacheln (siehe
            // `PhotoTossOverlay`) – bewegte Inhalte, muss JEDE sichtbare
            // Kachel das jeden Frame erneut tun. Bei vielen Assets (zig
            // Backdrop-Layer über animiertem Inhalt) bricht die Bildrate
            // dadurch spürbar ein, obwohl die Assets selbst völlig
            // statisch sind.
            //
            // Stattdessen `AssetTileBackdrop.color`: eine DECKENDE Fläche in
            // der Farbe des Fensterhintergrunds. Damit sieht eine Kachel
            // exakt gleich aus, egal ob dahinter eine Foto-Kachel liegt
            // oder nicht – die Fotos verschwinden hinter den Kacheln (genau
            // das gewünschte "hinter die Assets wandern") – und es gibt
            // keinerlei Backdrop-Sampling mehr.
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(AssetTileBackdrop.color)
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                    // PERF (Ruckeln bei vollem Bildschirm, 3. Runde): Diese
                    // beiden Tönungen sind im Normalfall `Color.clear` – die
                    // Fläche wurde aber TROTZDEM für jede Kachel angelegt.
                    // Eine gefüllte `RoundedRectangle` ist eine eigene
                    // Compositing-Ebene, auch wenn sie nichts malt; bei
                    // einem vollen Bildschirm waren das also ~80 Ebenen, die
                    // bei jedem Scroll- und Hover-Schritt mitgeschleppt
                    // wurden. Gleiches Muster wie bei der Auswahl-Tönung
                    // weiter unten (die war bereits so abgesichert).
                    //
                    // `!= .clear` ist hier bewusst der Vergleich und nicht
                    // `if let`: Die beiden Properties werden an mehreren
                    // Stellen gelesen, ein Umbau auf `Optional` würde nur
                    // die Aufrufer verändern, ohne etwas zu gewinnen.
                    if folderTintFillColor != .clear {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(folderTintFillColor)
                    }
                    if ownFolderFillColor != .clear {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(ownFolderFillColor)
                    }
                    // GEÄNDERT (ZIP-Design, Ladebalken-Verlauf): Statt hart
                    // zwischen "grau" (Platzhalter) und "gold" (fertig)
                    // umzuschalten, blenden zwei Flächen weich ineinander –
                    // der graue Anteil schwindet (1 - packingFraction), der
                    // goldene wächst (packingFraction). Bei 100% bleibt
                    // exakt nur die goldene Fläche übrig (normaler,
                    // fertiger ZIP-Look), bei 0% exakt nur die graue
                    // (identisch zum bisherigen Platzhalter-Design). Auch
                    // der Rand-Schatten blendet im selben Tempo mit ein,
                    // statt erst bei 100% abrupt zu erscheinen.
                    if isZipFile {
                        if packingFraction < 1 {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(
                                    Color(red: packingGrayBaseRGB.r, green: packingGrayBaseRGB.g, blue: packingGrayBaseRGB.b)
                                        .opacity(packingGrayTargetOpacity * (1 - packingFraction))
                                )
                        }
                        if packingFraction > 0 {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(
                                    Color(red: zipGoldBaseRGB.r, green: zipGoldBaseRGB.g, blue: zipGoldBaseRGB.b)
                                        .opacity(zipGoldTargetOpacity * packingFraction)
                                )
                        }
                        // PERF: Nur einhängen, wenn er überhaupt sichtbar ist.
                        // `.opacity(0)` würde die Ebene NICHT entfernen –
                        // und dieser Schatten ist die einzige Stelle an einer
                        // Kachel, die einen echten Offscreen-Pass braucht
                        // (`.compositingGroup()` + `.blur(radius: 5)`, siehe
                        // `zipEdgeShadowOverlay`). Im Ruhezustand (kein
                        // laufender Pack-/Entpack-Vorgang, also praktisch
                        // immer) fällt der Pass damit komplett weg.
                        if packingFraction > 0 {
                            zipEdgeShadowOverlay
                                .opacity(packingFraction)
                        }

                        // NEU (Wunsch: "kein extra Balken", seamless):
                        // Statt eines separaten, abgesetzten Balkens ein
                        // simpler, IMMER heller als der aktuelle
                        // Hintergrund gehaltener Streifen, der nur bis zur
                        // aktuellen Fortschritts-Breite reicht – dadurch
                        // wirkt der Fortschritt wie Teil der Fläche selbst,
                        // bleibt aber (weil konstant heller) klar von ihr
                        // unterscheidbar. Gilt für BEIDE Richtungen: läuft
                        // sowohl während des Packens (auf dem grau/gold
                        // überblendenden Hintergrund) als auch während des
                        // Entpackens (auf dem dabei unverändert goldenen
                        // Hintergrund des Quell-ZIPs, siehe
                        // `runningZipOperation`).
                        if let operation = runningZipOperation {
                            GeometryReader { proxy in
                                Rectangle()
                                    .fill(Color.white.opacity(0.16))
                                    .frame(width: max(0, proxy.size.width * operation.fraction))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .allowsHitTesting(false)
                            .animation(.linear(duration: 0.15), value: operation.fraction)
                        }
                    }
                    // PERF: Die Auswahl-/Hover-Tönung ist im Normalfall
                    // `Color.clear` – dann wird sie gar nicht erst
                    // gezeichnet (spart eine Ebene pro Kachel).
                    if isSelected || isHovering {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(selectionFillColor)
                    }
                }
            )

            // NEU: Glanz-Overlay – simuliert eine Lichtquelle von oben links,
            // nur beim Hover sichtbar, für den "3D-Karte"-Eindruck.
            //
            // PERF (Scrollen bei vielen Assets): jetzt NUR eingehängt, wenn
            // es wirklich etwas zu zeigen gibt. Vorher lag es permanent in
            // der Hierarchie und war lediglich vollständig transparent –
            // eine eigene Ebene pro Kachel bleibt aber trotzdem im
            // Compositing hängen, und bei einigen hundert Kacheln kostet das
            // beim Scrollen spürbar Leistung.
            .overlay {
                if glanzOpacity > 0 {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(glanzOpacity),
                                    Color.white.opacity(0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottom
                            )
                        )
                        .allowsHitTesting(false)
                }
            }

            // NEU (Drag & Drop "in Ordner verschieben"): Zusätzliche,
            // dezente Flächen-Tönung der GESAMTEN Zeile, solange sie als
            // "in diesen Ordner verschieben"-Ziel markiert ist – macht die
            // Zeile als Ganzes als Ziel erkennbar, ergänzend zum kräftigeren
            // Rahmen unten (der allein bei einer bereits selektierten/
            // getönten Zeile sonst zu wenig auffallen würde).
            // PERF: Ebenfalls nur bei Bedarf – `Color.clear` als Füllung
            // kostet pro Kachel trotzdem eine eigene Ebene.
            .overlay {
                if isFolderDropTarget {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.accentColor.opacity(0.18))
                        .allowsHitTesting(false)
                }
            }

            // Rahmen: Auswahl > Hover > Normal (bzw. kräftiger Akzent-Rahmen,
            // solange diese Zeile "in Ordner verschieben"-Ziel ist).
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(effectiveBorderColor, lineWidth: effectiveBorderLineWidth)
            )

            // Leichter 3D-"Lift"-Effekt beim Hover (nur wenn gerade nicht gezogen
            // wird, sonst würde sich der Hover-Effekt mit dem Drag-Effekt beißen):
            // eine minimale Neigung nach vorne (rotation3DEffect) kombiniert mit
            // Skalierung und zwei Schatten-Ebenen (weich/ambient + enger/direktional)
            // für mehr Tiefe als ein reiner Scale+Shadow-Effekt.
            //
            // PERF (WICHTIG, "Ruckeln bei vielen Assets"): Die Perspektive
            // wird jetzt NUR beim Lift gesetzt. Sie ist der Teil, der die
            // Transformation NICHT-AFFIN macht (sie setzt `m34`, also eine
            // echte Perspektiv-Projektion) – und zwar unabhängig davon, ob
            // gerade gedreht wird. Eine nicht-affine Transformation kann
            // Core Animation nicht mehr als einfaches Verschieben behandeln:
            // die Ebene wird statt zu "blitten" neu gerastert. Da JEDE
            // Asset-Kachel diesen Modifier permanent trug, galt das
            // dauerhaft für ALLE Kacheln – und beim Scrollen (oder wenn sich
            // etwas dahinter bewegt) ist genau das der teure Weg.
            //
            // Mit `perspective: 0` UND `degrees: 0` ist die Matrix exakt die
            // Identität. Core Animation erkennt das (`CATransform3DIsIdentity`)
            // und nimmt wieder den schnellen Pfad. Optisch ändert sich nichts,
            // weil ohne Lift ohnehin nicht gedreht wird.
            .rotation3DEffect(
                .degrees(isLiftActive ? 4 : 0),
                axis: (x: 1, y: 0, z: 0),
                anchor: .bottom,
                perspective: isLiftActive ? 0.35 : 0
            )
            .scaleEffect(isLiftActive ? AssetLiftEffect.hoverScale : 1.0)
            // NEU (Doppelklick-Rückmeldung): Sprung nach oben + leichte
            // Vergrößerung, siehe `playDoubleClickBounce`.
            //
            // WICHTIG zur Position in der Kette: BEIDE Modifier stehen VOR
            // dem `.overlay(...)` des Umsortier-Indikators und vor
            // `.multiFileDrag(...)`. Der Sprung bewegt damit nur die
            // Optik – der Einfüge-Strich und die klick-erkennende
            // AppKit-Ansicht bleiben an Ort und Stelle. Andernfalls würde
            // sich die Trefferfläche während des Sprungs mitbewegen und
            // ein schneller zweiter Klick könnte danebengehen.
            .scaleEffect(doubleClickScale)
            .offset(y: doubleClickLift)
            .shadow(
                color: .black.opacity(isLiftActive ? 0.22 : 0),
                radius: isLiftActive ? 8 : 0,
                y: isLiftActive ? 6 : 0
            )
            .shadow(
                color: .black.opacity(isLiftActive ? 0.12 : 0),
                radius: isLiftActive ? 2 : 0,
                y: isLiftActive ? 1 : 0
            )

            // Drag-Feedback: Das Original wird während des Ziehens deutlich
            // transparenter dargestellt (die native Drag-Vorschau mit dem
            // Datei-Icon läuft ja bereits am Cursor mit, siehe MultiFileDragHelper).
            .opacity(isDragging ? 0.35 : 1.0)

            // NEU: Einfüge-Indikator für die Umsortierung – ein schmaler,
            // farbiger Strich am linken ("davor") oder rechten ("danach")
            // Rand, sobald der Hover-Timer aus MultiFileDragHelper diese
            // Zeile als aktuelles Ziel meldet. Liegt als eigener .overlay
            // ÜBER dem Rest, damit er auch bei aktivem Auswahl-/Hover-
            // Hintergrund gut sichtbar bleibt.
            // GEÄNDERT (Drag & Drop "in Ordner verschieben"): Erscheint nur
            // noch bei `.leading`/`.trailing` – die neue `.into`-Zone wird
            // stattdessen über den kräftigeren Rahmen + die Flächen-Tönung
            // oben angezeigt (ein schmaler Strich an EINER Kante würde bei
            // "der GANZE Ordner ist das Ziel" die falsche Botschaft senden).
            .overlay(alignment: reorderHoverEdge == .leading ? .leading : .trailing) {
                if let edge = reorderHoverEdge, edge != .into {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .padding(.vertical, 2)
                        .id(edge) // erzwingt sauberen Wechsel bei Seitenwechsel
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: reorderHoverEdge)

            // GEÄNDERT: Dauer aus `AssetLiftEffect` (war 0,15 s, jetzt 0,10 s)
            // – siehe die Begründung dort.
            .animation(.easeOut(duration: AssetLiftEffect.hoverDuration), value: isHovering)
            .animation(.easeOut(duration: 0.15), value: isDragging)

            // Multi-File Drag & Drop inkl. integriertem Kontextmenü
            .multiFileDrag(
                currentURL: assetURL,
                selectedURLs: dragURLs,
                isSelected: isSelected,
                selectedCount: selectedCount,
                isFolder: asset.type == .folder,
                onClick: { onClick() },
                onDoubleClick: {
                    onDoubleClick()
                    // NEU (auf Wunsch): Der Knopf springt zweimal kurz
                    // hintereinander – siehe `playDoubleClickBounce`.
                    playDoubleClickBounce()
                },
                onRename: { renamingAssetID = asset.id },
                onDelete: { onDelete() },
                // GEÄNDERT (ZIP-Feature, "Vorgang abbrechen"): Solange
                // dieses Asset gerade gepackt/entpackt wird, ersetzt
                // `effectiveExtraMenuItems` die normalen Zusatzeinträge
                // (siehe dort) durch GENAU EINEN Eintrag – "Vorgang
                // abbrechen". `isBusyOperation` unten sorgt zusätzlich
                // dafür, dass `rightMouseDown` in diesem Fall AUSSCHLIESSLICH
                // diese Liste zeigt statt des sonst üblichen großen Menüs.
                extraMenuItems: effectiveExtraMenuItems,
                onGroup: { onGroup?() },
                onUngroup: { onUngroup?() },
                onSortByName: { onSortByName?() },
                onSortByDate: { onSortByDate?() },
                // WICHTIG: Anders als bei onGroup/onUngroup NICHT in einen
                // immer-nicht-nil-Wrapper-Closure packen – die Nil-heit
                // dieser beiden Callbacks selbst ist das Signal, das
                // MultiFileDragHelper.rightMouseDown() auswertet, um genau
                // EINEN der beiden Menüpunkte anzuzeigen (siehe dort).
                onAddToMasterAsset: onAddToMasterAsset,
                onRemoveFromMasterAsset: onRemoveFromMasterAsset,
                onDragStateChanged: { dragging in
                    onDragStateChanged(dragging)
                    // Beim Start des Drags gilt die Zeile nicht mehr als "hovered",
                    // damit Lift-/Schatten-Effekt nicht mit dem Opazitäts-Effekt kollidieren.
                    if dragging { isHovering = false }
                    // NEU (Asset-Info-Tooltip): Drag unterdrückt den Tooltip
                    // (siehe Spezifikation, "Abbruch").
                    if dragging { assetInfoTooltipController.forceHide() }
                },
                // WICHTIG: Ersetzt .onHover() auf dieser View. Die von
                // .multiFileDrag() darübergelegte NSView fängt Maus-Events ab,
                // bevor SwiftUIs eigenes .onHover() sie hier unten je sehen
                // würde – deshalb kam der Hover-Zustand vorher nie an, und der
                // 3D-Effekt blieb unsichtbar. Der Cursor (pointingHand/arrow)
                // wird jetzt direkt in der NSView selbst gesetzt.
                onHoverStateChanged: { hovering in
                    isHovering = hovering
                },
                // NEU: Umsortieren – Weiterreichung der von ProjectDetailView
                // hereingereichten Zustände/Callbacks an die native
                // Interaktions-NSView (siehe MultiFileDragHelper.swift für
                // die eigentliche Hälften-Erkennung + Verzögerungs-Timer).
                isReorderDragActive: isReorderDragActive,
                allowsReorderTarget: allowsReorderTarget,
                onReorderHover: { edge in
                    reorderHoverEdge = edge
                },
                onReorderHoverEnd: {
                    reorderHoverEdge = nil
                },
                onReorderCommit: { edge in
                    onReorderCommit(edge)
                },
                // NEU (externes Drag & Drop, Schritt 4): Weiterreichung an
                // die native Interaktions-NSView, analog zu
                // `onReorderCommit` oben. ACHTUNG: `multiFileDrag(...)`
                // muss dafür in MultiFileDragHelper.swift um genau diesen
                // Parameter erweitert werden (siehe Kommentar dort) –
                // solange das nicht geschehen ist, wird dieser Wert
                // schlicht ignoriert bzw. der Aufruf hier lässt sich nicht
                // compilieren.
                onExternalDrop: { urls, edge in
                    onExternalDrop?(urls, edge)
                },
                // NEU (Asset per Drag & Drop in ein anderes Projekt
                // verschieben): Weiterreichung des zusätzlichen
                // Drag-Payloads an die native Interaktions-NSView, die ihn
                // als eigenes `NSDraggingItem` in die Drag-Session einhängt
                // (siehe `MultiFileDragHelper.beginDragging`).
                // NEU (Asset per Drag & Drop in ein anderes Projekt
                // verschieben): als Closure durchgereicht – die IDs werden
                // jetzt erst beim tatsächlichen Drag-Start berechnet
                // (siehe MultiFileDragHelper), statt bei jedem Render jeder
                // Kachel über alle Geschwister zu filtern.
                draggedAssetReference: draggedAssetReference ?? { nil },
                // NEU (ZIP-Feature, "Vorgang abbrechen"): Weiterreichung an
                // die native Interaktions-NSView (siehe
                // `MultiFileDragHelper.swift`, `AssetInteractionNSView`) –
                // blockiert dort Klick/Doppelklick/natives Ziehen
                // vollständig, lässt aber `rightMouseDown` gezielt NUR
                // `effectiveExtraMenuItems` ("Vorgang abbrechen") anzeigen.
                isBusyOperation: isBusyWithZipOperation,
                // NEU (transfer.it-Upload-Feature): Weiterreichung an die
                // native Interaktions-NSView, die während der Drag-Session
                // die Nähe zur Fensteroberkante prüft (siehe
                // `MultiFileDragHelper.isPointInTopEdgeZone`).
                onDragProximityToTopEdgeChanged: onDragProximityToTopEdgeChanged,
                onDroppedOnTopEdge: onDroppedOnTopEdge,
                canDropOnTopEdge: canDropOnTopEdge,
                // NEU (Asset-Info-Tooltip, Phase 1): Hover-Zustand UND
                // Fenster-Rechteck der Kachel aus derselben NSView-Quelle
                // (siehe `MultiFileDragHelper.setHovering`). OB daraus ein
                // Tooltip wird, entscheidet der Controller – nicht diese
                // View –, damit die Regel an allen drei Hover-Stellen
                // identisch bleibt. Ordner und Links melden das nur mit.
                onHoverInfo: { hovering, frameInWindow, mousePoint in
                    assetInfoTooltipController.updateHover(
                        hovering,
                        assetID: asset.id,
                        url: assetURL,
                        isFolderOrLink: asset.type != .file,
                        anchorFrame: frameInWindow,
                        mousePoint: mousePoint
                    )
                }
            )
        }
        .focusable()
        .focusEffectDisabled()
        // GEÄNDERT (Asset-Info-Tooltip, Phase 1): Für Ordner UND Links
        // bleibt der native Tooltip erhalten (für die gibt es keinen neuen
        // Tooltip, siehe `isFolderOrLink` unten) – für echte Mediendateien
        // entfällt er, sonst erschienen zwei Tooltips nebeneinander.
        .help(helpText)

        // GEÄNDERT (ZIP-Feature, "Vorgang abbrechen"): Vorher wurde die
        // GESAMTE Zeile per `.allowsHitTesting(false)` komplett taub
        // gestellt, solange ein Pack-/Entpack-Vorgang läuft – das hätte
        // auch einen Rechtsklick auf "Vorgang abbrechen" verhindert. Die
        // Sperre für Klick/Doppelklick/natives Ziehen läuft jetzt
        // stattdessen fein-granular INNERHALB der nativen Interaktions-
        // NSView (siehe `isBusyOperation` oben bzw.
        // `AssetInteractionNSView.mouseDown/mouseDragged/mouseUp` in
        // `MultiFileDragHelper.swift`) – nur `rightMouseDown` bleibt dort
        // gezielt funktionsfähig. `.allowsHitTesting` bleibt daher
        // unconditional `true`.

        // Asset tiles are visible at their final position immediately.
        // Per-tile delayed fades created dozens of tasks and a second layout
        // wave after every project switch. Hover/selection animations remain.

    }

    private func iconName(for asset: ProjectAsset) -> String {
        switch asset.type {
        case .folder:
            return (asset.isExpanded ?? true) ? "folder.fill" : "folder"
        case .link:
            return "globe"
        case .file:
            return "doc.fill"
        }
    }

    private func iconColor(for asset: ProjectAsset) -> Color {
        switch asset.type {
        case .folder:
            // NEU: Eigene, automatisch zugewiesene Farbe des Ordners. Alte,
            // vor diesem Feature erstellte Ordner haben `folderColor == nil`
            // -> Fallback auf das bisherige, fest codierte Blau.
            return asset.folderColor?.color ?? .blue
        case .link:
            return .blue
        case .file:
            return .secondary
        }
    }
}

// MARK: - Stammdateien-Feature: Türkis-Farbe (Abschnitt 5.3)

extension Color {
    /// NEU (Stammdateien-Feature, Abschnitt 5.3): Deutlich helleres/
    /// leuchtenderes Türkis als die normalen `FolderColor`-Töne, damit der
    /// Stammasset-Bereich auf den ersten Blick "besonders" wirkt (Vorschlag
    /// aus dem Feature-Plan, Hex `#5FE9D6` – hier direkt über RGB-
    /// Komponenten angegeben, da es bislang keinen projektweiten
    /// `Color(hex:)`-Initializer gibt).
    static let masterAssetTurquoise = Color(red: 0.373, green: 0.914, blue: 0.839)
}

// MARK: - Stammdateien-Feature: Einzelne Zeile im Stammasset-Baum (Abschnitt 5.3/5.4)

/// NEU (Stammdateien-Feature): Dünner Wrapper um EINEN Eintrag des
/// clientweiten Stammasset-Baums (`Client.masterAssetItems`). Für
/// `.reference`-Einträge eine kompakte, türkis eingefärbte Kachel mit
/// Diamant-Badge (optisch an `AssetItemView` angelehnt, aber bewusst
/// einfacher gehalten – siehe Kommentar unten), für `.folder`-Einträge
/// eine eigene, sehr ähnliche Ordner-Zeile.
///
/// GEÄNDERT (Umsetzungsplan Punkt 3): Vorher eine bewusste Vereinfachung
/// gegenüber `AssetItemView` – kein natives Drag & Drop, keine
/// Umsortierung, kein per-Zeile eigenes `AssetInteractionNSView`-Overlay,
/// Kontextmenü über SwiftUIs natives `.contextMenu {}` statt der AppKit-
/// NSMenu-Maschinerie aus `MultiFileDragHelper.swift` ("bewusst NICHT
/// dasselbe multiFileDrag(...) wiederverwenden", siehe ältere Fassung
/// dieses Kommentars). Das gilt jetzt nicht mehr: Referenz- UND
/// Ordner-Kachel nutzen denselben `.multiFileDrag(...)`-Aufruf wie
/// `AssetItemView` (siehe dort als Vorlage), inklusive desselben
/// Lift-Hover-Effekts (rotation3DEffect/scaleEffect/doppelter shadow),
/// derselben Drag-Opazität und desselben Einfüge-Indikator-Strichs beim
/// Umsortieren. Türkis-Rahmenfarbe und Diamant-Badge bleiben als optische
/// Identität der Stammassets erhalten – sie werden nur um den Lift-Effekt
/// ergänzt, nicht ersetzt.
///
/// GEÄNDERT: `onRevealReferenceInFinder` entfällt – `.multiFileDrag(...)`
/// bietet "Im Finder anzeigen" bereits generisch an (baut die Liste
/// direkt aus `currentURL`/`selectedURLs`, siehe
/// `AssetInteractionNSView.revealInFinder()` in `MultiFileDragHelper.swift`),
/// eine zweite, master-spezifische Variante über `extraMenuItems` wäre ein
/// doppelter Eintrag im Menü gewesen.
///
/// WICHTIG (Umsetzungsplan-Reihenfolge): `currentURL`/`selectedURLs`/
/// `isSelected`/`selectedCount`/`isDragging`/`onClick`/`onDragStateChanged`/
/// `onGroup`/`onUngroup`/`isReorderDragActive`/`allowsReorderTarget`/
/// `onReorderHover`/`onReorderHoverEnd`/`onReorderCommit` werden hier nur
/// ENTGEGENGENOMMEN und 1:1 an `.multiFileDrag(...)` weitergereicht. Die
/// eigentliche Model-Logik dahinter (`groupMasterAssetItems`/
/// `ungroupMasterAssetFolder`/rekursives Auflösen der Datei-URLs über
/// `masterAssetFileURL`/`resolveNestedURLs`/Mehrfachauswahl-State/
/// Umsortieren) sowie die Verdrahtung am Aufrufer (`masterAssetSection`)
/// folgen erst in den nächsten Schritten des Umsetzungsplans (Punkt 1/4/5)
/// – bis dahin lässt sich `masterAssetSection` mit dieser neuen Signatur
/// noch NICHT kompilieren.
struct MasterAssetItemView: View {

    // NEU (Asset-Info-Tooltip, Phase 1): Gleiches Muster wie in
    // `AssetItemView` – wird nur AUFGERUFEN, nie im `body` gelesen.
    @Environment(AssetInfoTooltipController.self) private var assetInfoTooltipController

    let item: MasterAssetItem
    let client: Client
    /// ID des AKTUELL GEÖFFNETEN Projekts – steuert NUR, ob "In dieses
    /// Projekt verschieben" angeboten wird bzw. aktiv ist (siehe
    /// Feature-Plan Abschnitt 0), NICHT die Anzeige des Baums selbst (die
    /// bleibt clientweit in jedem Projekt identisch).
    let originProjectID: UUID

    // NEU (Punkt 3): Von außen (siehe `masterAssetSection`, Punkt 5) über
    // die bereits vorhandenen `masterAssetFileURL(for:originProjectName:)`/
    // `resolveNestedURLs(_:originProjectName:)`-Helfer aufgelöste
    // Datei-URL(s) – analog zu `AssetItemView.assetURL`/`dragURLs`. Für
    // Ordner-Kacheln liefert `resolveNestedURLs` rekursiv ALLE enthaltenen
    // Datei-URLs, genau wie `ProjectAsset.allNestedFileURLs` es für normale
    // Assets tut. Dadurch funktionieren native Drags HERAUS aus der App
    // (Finder) automatisch über denselben Mechanismus wie bei normalen
    // Assets – keine zusätzliche Logik in `MultiFileDragHelper` nötig.
    let currentURL: URL
    let selectedURLs: () -> [URL]

    // NEU (Punkt 3; Mehrfachauswahl-State selbst erst Punkt 4): Auswahl-/
    // Drag-Zustand, von außen hereingereicht statt lokal verwaltet – exakt
    // dasselbe Muster wie bei `AssetItemView`.
    let isSelected: Bool
    let selectedCount: Int
    let isDragging: Bool

    /// NEU (Mehrfach-Umbenennen, 2026-09-30): Anzahl der markierten Kacheln im
    /// Stammasset-Bereich und der Aufruf für die gemeinsame Umbenennung.
    ///
    /// Die eigentliche Arbeit bleibt in `ProjectDetailView`
    /// (`masterItemRenameEntries()` kennt die Ursprungsprojekte). Hier wird
    /// nur der Menüeintrag gebaut – und zwar nur dann, wenn DIESE Kachel
    /// markiert ist, sonst böte das Menü einer unmarkierten Kachel eine
    /// Umbenennung fremder Dateien an.
    var multiRenameCount: Int = 0
    var onMultiRename: (() -> Void)? = nil

    let onClick: () -> Void
    let onOpenReference: (ProjectAsset, String) -> Void
    let onMoveReferenceIntoProject: (UUID) -> Void
    // NEU ("In dieses Projekt kopieren"-Feature): Analog zu
    // `onMoveReferenceIntoProject`/`onMoveFolderIntoProject`, aber für die
    // NICHT-destruktive Kopier-Variante (siehe
    // `ProjectManager.copyMasterAssetIntoProject`/
    // `copyMasterAssetFolderIntoProject`) – erscheint im Kontextmenü als
    // zusätzlicher Eintrag neben "In dieses Projekt verschieben" (siehe
    // `referenceExtraMenuItems`/`folderExtraMenuItems` unten).
    let onCopyReferenceIntoProject: (UUID) -> Void
    let onRemoveReference: (UUID) -> Void
    /// NEU (Inline-Umbenennen): ID des Stammordners, dessen Name gerade direkt
    /// in seiner Kachel bearbeitet wird (siehe `folderTileContent`).
    @Binding var renamingFolderID: UUID?
    /// GEÄNDERT (Inline-Umbenennen): bekam vorher keinen Parameter und löste
    /// nur den Alert aus, bekommt jetzt den fertig getippten Namen.
    let onRenameFolder: (MasterAssetFolder, String) -> Void
    let onMoveFolderIntoProject: (UUID) -> Void
    let onCopyFolderIntoProject: (UUID) -> Void
    let onDeleteFolder: (MasterAssetFolder) -> Void
    // NEU (Ein-/Ausklappen von Stammordnern): Analog zu
    // `AssetItemView.onToggleExpand` – wird sowohl vom Chevron-Icon als
    // auch (über `onClick`) von einem Klick auf die gesamte Ordner-Kachel
    // ausgelöst. Bei einer Referenz-Kachel bleibt dieser Callback
    // ungenutzt (nur `folderTile` ruft ihn auf).
    let onToggleExpand: (() -> Void)?
    // NEU (Punkt 3; die eigentlichen Model-Funktionen kommen erst in
    // Punkt 1, die Verdrahtung an dieser Stelle erst in Punkt 4): 1:1
    // weitergereicht an `.multiFileDrag(...)` – dort erscheint
    // "Gruppieren" automatisch nur bei `selectedCount > 1`, "Ordner
    // auflösen" automatisch nur bei `isFolder == true` (siehe
    // `AssetInteractionNSView.rightMouseDown`).
    let onGroup: (() -> Void)?
    let onUngroup: (() -> Void)?
    // NEU: Wird von `.multiFileDrag()` aufgerufen, sobald eine
    // Drag-Session beginnt (true) bzw. endet (false) – exakt dasselbe
    // Muster wie bei `AssetItemView.onDragStateChanged`.
    let onDragStateChanged: (Bool) -> Void

    // NEU (Punkt 3; die eigentliche Verschiebe-Logik erst Punkt 5):
    // Umsortieren per Drag & Drop, identisches Muster zu `AssetItemView`.
    let isReorderDragActive: Bool
    let allowsReorderTarget: Bool
    let onReorderHover: (AssetReorderEdge) -> Void
    let onReorderHoverEnd: () -> Void
    let onReorderCommit: (AssetReorderEdge) -> Void

    @Environment(ProjectManager.self) private var projectManager
    // Rein lokaler Hover-Zustand für den Lift-Effekt, jetzt über
    // `onHoverStateChanged` von `.multiFileDrag()` befüllt statt über ein
    // eigenes `.onHover()` (das von der per `.multiFileDrag()`
    // überlagerten NSView ohnehin nie erreicht würde – siehe
    // `AssetItemView.onHoverStateChanged`-Kommentar).
    @State private var isHovering = false
    // NEU (Punkt 3): ergänzt `isHovering` um den Einfüge-Indikator für die
    // Umsortierung, identisch zu `AssetItemView.reorderHoverEdge`.
    @State private var reorderHoverEdge: AssetReorderEdge? = nil

    /// Ob der Lift-Effekt gerade aktiv sein soll: nur beim Hover und nicht
    /// während eines Drags (identisch zu `AssetItemView.isLiftActive`).
    private var isLiftActive: Bool {
        isHovering && !isDragging
    }

    /// Siehe `AssetItemView.isFolderDropTarget`.
    private var isFolderDropTarget: Bool {
        reorderHoverEdge == .into
    }

    /// Zusätzliche, dezente Flächen-Tönung bei Auswahl bzw. Hover –
    /// ergänzt (nicht ersetzt) die türkise Rahmenfarbe.
    private var selectionFillColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.3)
        } else if isHovering {
            return Color.masterAssetTurquoise.opacity(0.1)
        } else {
            return Color.clear
        }
    }

    /// Rahmenfarbe: Auswahl > fehlende Datei > türkis (Normal/Hover).
    private func borderColor(missing: Bool) -> Color {
        if isSelected {
            return Color.accentColor
        } else if missing {
            return Color.gray.opacity(0.3)
        } else {
            return Color.masterAssetTurquoise.opacity(isHovering ? 0.9 : 0.6)
        }
    }

    private var borderLineWidth: CGFloat {
        (isSelected || isHovering) ? 1.5 : 1
    }

    /// Siehe `AssetItemView.effectiveBorderColor`/`effectiveBorderLineWidth`
    /// – solange die Kachel als "in Ordner verschieben"-Ziel markiert ist,
    /// ersetzt ein kräftiger Akzent-Rahmen den normalen Auswahl-/Hover-/
    /// Türkis-Rahmen.
    private func effectiveBorderColor(missing: Bool) -> Color {
        isFolderDropTarget ? Color.accentColor : borderColor(missing: missing)
    }

    private var effectiveBorderLineWidth: CGFloat {
        isFolderDropTarget ? 2.5 : borderLineWidth
    }

    var body: some View {
        switch item {
        case .reference(let reference):
            referenceTile(reference)
        case .folder(let folder):
            folderTile(folder)
        }
    }

    /// BUGFIX (Ordner-Stammassets nicht aufklappbar): Vorher landete JEDE
    /// `.reference` direkt in der flachen Kachel unten – auch, wenn das
    /// referenzierte Asset selbst ein Ordner (`type == .folder`) war. Dieser
    /// dünne Wrapper stellt für genau diesen Fall zusätzlich einen Chevron
    /// bereit, exakt nach demselben "Chevron liegt AUSSERHALB der per
    /// `.multiFileDrag(...)` überlagerten Fläche"-Muster wie `folderTile`
    /// (siehe dortigen Kommentar) – sonst würde der Klick auf den Pfeil vom
    /// überlagernden Drag-Handling geschluckt.
    @ViewBuilder
    private func referenceTile(_ reference: MasterAssetReference) -> some View {
        let resolved = projectManager.resolvedMasterAsset(for: reference, in: client)

        if resolved?.type == .folder {
            HStack(spacing: 4) {
                Button(action: { onToggleExpand?() }) {
                    Image(systemName: (resolved?.isExpanded ?? true) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                referenceTileContent(reference, resolved: resolved)
            }
        } else {
            referenceTileContent(reference, resolved: resolved)
        }
    }

    /// Der eigentliche, per `.multiFileDrag(...)` überlagerte Kachel-Inhalt
    /// einer Referenz – 1:1 der bisherige Inhalt von `referenceTile`, nur
    /// ausgelagert (siehe `referenceTile` oben) und `resolved` als Parameter
    /// entgegennehmend statt selbst neu aufzulösen.
    @ViewBuilder
    private func referenceTileContent(_ reference: MasterAssetReference, resolved: ProjectAsset?) -> some View {
        // NEU (Abschnitt 3.5, Garbage Collection): `resolved == nil` sollte
        // im Normalbetrieb praktisch nie vorkommen (verwaiste Referenzen
        // werden bereits beim Laden bereinigt, siehe
        // `ProjectManager.reconcileMasterAssetReferences`) – defensiv
        // trotzdem behandelt statt force-unwrapped, exakt das bereits
        // etablierte Muster aus `PinboardZoneOverlayView.isTargetMissing`.
        let originProjectName = client.projects.first(where: { $0.id == reference.projectId })?.name

        HStack(spacing: 8) {
            // NEU (Einstellungen-Ausbau): Symbole abschaltbar (siehe
            // `ListSettings.showAssetIcons`).
            if AppSettingsStore.shared.data.list.showAssetIcons {
                // NEU (Format-Symbole, 2026-09-29): Auch eine Stammdatei ist
                // eine Datei und bekommt ihr endungsabhängiges Symbol. Das
                // Türkis bleibt den Ordnern, Links und der Sektions-
                // Überschrift vorbehalten – es kennzeichnet den
                // STAMMDATEI-Bereich, nicht den Dateityp.
                if let resolved, resolved.type == .file {
                    AssetFileIcon(fileExtension: resolved.fileExtension)
                } else {
                    Image(systemName: iconName(for: resolved))
                        .foregroundStyle(resolved == nil ? Color.secondary : Color.masterAssetTurquoise)
                }
            }

            Text(assetDisplayTitle(resolved?.title ?? "Fehlende Datei", isFile: resolved?.type == .file))
                .fontWeight(.medium)
                .lineLimit(1)
                .strikethrough(resolved == nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(AssetTileBackdrop.color)
                RoundedRectangle(cornerRadius: 6)
                    .fill(selectionFillColor)
            }
        )
        // NEU (Drag & Drop "in Ordner verschieben"): Referenz-Kacheln sind
        // selbst keine Ordner und daher kein `.into`-Ziel; die Fläche
        // bleibt hier trotzdem (analog zu `AssetItemView`) rein defensiv,
        // falls `reorderHoverEdge` durch ein Timing-Artefakt kurz `.into`
        // meldet, bevor `MultiFileDragHelper` es unten (dort gilt `.into`
        // ohnehin nur für `isFolder == true`) endgültig verwirft.
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .fill(isFolderDropTarget ? Color.accentColor.opacity(0.18) : Color.clear)
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(effectiveBorderColor(missing: resolved == nil), lineWidth: effectiveBorderLineWidth)
        )
        // ENTFERNT (auf Wunsch): Diamant-Badge oben rechts über dem
        // normalen Icon. War als einheitliches "diamantartiges"
        // Erkennungsmerkmal für Datei- UND Ordner-Referenzen gedacht –
        // auf einzelnen Kacheln aber unnötig, das Diamant-Icon in der
        // Sektions-Überschrift (`masterAssetSection`, Zeile 656) markiert
        // den gesamten Bereich bereits eindeutig als Stammdateien.
        .opacity(resolved == nil ? 0.6 : 1.0)
        // Lift-Hover-Effekt: 1:1 aus `AssetItemView` übernommen (Punkt 3).
        // GEÄNDERT: Neigung und Vergrößerung aus `AssetLiftEffect`.
        .rotation3DEffect(
            .degrees(isLiftActive ? AssetLiftEffect.tiltDegrees : 0),
            axis: (x: 1, y: 0, z: 0),
            anchor: .bottom,
            // GEÄNDERT (Performance): Perspektive nur beim Lift, siehe
            // ausführliche Begründung an `AssetItemView`.
            perspective: isLiftActive ? 0.35 : 0
        )
        .scaleEffect(isLiftActive ? AssetLiftEffect.hoverScale : 1.0)
        .shadow(
            color: .black.opacity(isLiftActive ? 0.22 : 0),
            radius: isLiftActive ? 8 : 0,
            y: isLiftActive ? 6 : 0
        )
        .shadow(
            color: .black.opacity(isLiftActive ? 0.12 : 0),
            radius: isLiftActive ? 2 : 0,
            y: isLiftActive ? 1 : 0
        )
        // Drag-Opazität: 1:1 aus `AssetItemView` übernommen (Punkt 3).
        .opacity(isDragging ? 0.35 : 1.0)
        // Einfüge-Indikator beim Umsortieren: 1:1 aus `AssetItemView`
        // übernommen (Punkt 3).
        .overlay(alignment: reorderHoverEdge == .leading ? .leading : .trailing) {
            if let edge = reorderHoverEdge, edge != .into {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3)
                    .padding(.vertical, 2)
                    .id(edge)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: reorderHoverEdge)
        // GEÄNDERT: Dauer aus `AssetLiftEffect` (war 0,15 s, jetzt 0,10 s).
        .animation(.easeOut(duration: AssetLiftEffect.hoverDuration), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isDragging)
        // GEÄNDERT (Asset-Info-Tooltip, Phase 1): Der Erfolgsfall wandert
        // in den neuen Tooltip, der Fehlerfall ("Datei nicht gefunden")
        // bleibt bewusst ein natives `.help` – für ihn wird der neue
        // Tooltip gar nicht erst angestoßen (siehe `onHoverInfo` unten).
        .help(resolved == nil ? "Ursprüngliche Datei wurde gelöscht oder verschoben" : "")
        // NEU (Punkt 3): Ersetzt die vorherige manuelle .onHover/
        // .contextMenu/.onTapGesture(count:2)-Logik komplett durch
        // denselben `.multiFileDrag(...)`-Aufruf wie `AssetItemView`.
        .multiFileDrag(
            currentURL: currentURL,
            selectedURLs: selectedURLs,
            isSelected: isSelected,
            selectedCount: selectedCount,
            isFolder: false,
            onClick: { onClick() },
            onDoubleClick: {
                guard let resolved, let originProjectName else { return }
                onOpenReference(resolved, originProjectName)
            },
            onRename: {},
            onDelete: { onRemoveReference(reference.assetId) },
            // Eine Referenz spiegelt nur den Titel des Original-Assets –
            // "Umbenennen..." ergibt hier keinen Sinn.
            showRenameOption: false,
            deleteMenuTitle: "Aus Stammassets entfernen",
            extraMenuItems: referenceExtraMenuItems(reference) + masterMultiRenameMenuItems(),
            onGroup: { onGroup?() },
            onUngroup: nil,
            onDragStateChanged: { dragging in
                onDragStateChanged(dragging)
                // Beim Start des Drags gilt die Kachel nicht mehr als
                // "hovered", damit Lift-/Schatten-Effekt nicht mit dem
                // Opazitäts-Effekt kollidieren.
                if dragging { isHovering = false }
                // NEU (Asset-Info-Tooltip): Drag unterdrückt den Tooltip.
                if dragging { assetInfoTooltipController.forceHide() }
            },
            onHoverStateChanged: { hovering in
                isHovering = hovering
            },
            isReorderDragActive: isReorderDragActive,
            allowsReorderTarget: allowsReorderTarget,
            onReorderHover: { edge in
                reorderHoverEdge = edge
            },
            onReorderHoverEnd: {
                reorderHoverEdge = nil
                onReorderHoverEnd()
            },
            onReorderCommit: { edge in
                onReorderCommit(edge)
            },
            // NEU (Asset-Info-Tooltip, Phase 1): Zweite der drei
            // Hover-Stellen. Ist `resolved == nil` (Originaldatei gelöscht
            // oder verschoben), wird der Controller gar nicht erst
            // angestoßen – für diesen Fall bleibt das native `.help` oben
            // stehen.
            onHoverInfo: { hovering, frameInWindow, mousePoint in
                guard let resolved else { return }
                assetInfoTooltipController.updateHover(
                    hovering,
                    assetID: reference.assetId,
                    url: currentURL,
                    isFolderOrLink: resolved.type != .file,
                    anchorFrame: frameInWindow,
                    mousePoint: mousePoint
                )
            }
        )
    }

    @ViewBuilder
    private func folderTile(_ folder: MasterAssetFolder) -> some View {
        HStack(spacing: 4) {
            // NEU (Ein-/Ausklappen von Stammordnern): Chevron liegt bewusst
            // AUSSERHALB des weiter unten per `.multiFileDrag(...)`
            // überlagerten Bereichs – exakt dasselbe Bugfix-Muster wie bei
            // `AssetItemView.body` (siehe dort): Läge das Chevron INNERHALB
            // der überlagerten Fläche, würde die zugehörige NSView
            // mouseDown zuerst abfangen und ein Klick landete immer nur als
            // generischer `onClick`, nie als `onToggleExpand`.
            //
            // BUGFIX (Chevron reagierte trotzdem nicht): Ein reines
            // `Image().onTapGesture{}` verliert seinen Klick zuverlässig an
            // eine dahinterliegende echte `NSView` (hier: `ClickCatcherView`
            // als `.background()` auf der gesamten `FlowLayout`-Fläche in
            // `masterAssetSection`, siehe dort) – SwiftUIs
            // Gesture-Erkennung wird an dieser Stelle vom AppKit-seitigen
            // Hit-Test übergangen, wenn genau an dieser Position keine
            // eigene, höher priorisierte NSView (wie `.multiFileDrag`)
            // liegt. Ein echter `Button` wird dagegen zuverlässig zuerst
            // getroffen (exakt dasselbe, bereits bewährte Muster wie beim
            // Chevron in `AssetRowView.swift`).
            Button(action: { onToggleExpand?() }) {
                Image(systemName: (folder.isExpanded ?? true) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            folderTileContent(folder)
        }
    }

    /// NEU (Ein-/Ausklappen von Stammordnern): Der eigentliche, per
    /// `.multiFileDrag(...)` überlagerte Kachel-Inhalt – aus `folderTile`
    /// ausgelagert, damit das Chevron (siehe dort) als Geschwister-Element
    /// AUSSERHALB dieser überlagerten Fläche bleibt.
    @ViewBuilder
    private func folderTileContent(_ folder: MasterAssetFolder) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.masterAssetTurquoise)

            // GEÄNDERT (Inline-Umbenennen): Der Ordnername wird an Ort und
            // Stelle bearbeitet – mit exakt der Schrift und Größe, die der
            // Anzeigetext hatte, damit die Kachel beim Umschalten nicht
            // springt.
            InlineRenameText(
                text: folder.name,
                font: .appFont(size: 13, weight: .medium),
                isEditing: Binding(
                    get: { renamingFolderID == folder.id },
                    set: { newValue in renamingFolderID = newValue ? folder.id : nil }
                ),
                onCommit: { newName in onRenameFolder(folder, newName) }
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(AssetTileBackdrop.color)
                RoundedRectangle(cornerRadius: 6)
                    .fill(selectionFillColor)
            }
        )
        // NEU (Drag & Drop "in Ordner verschieben"): Kräftige,
        // durchgehende Flächen-Tönung, solange dieser Ordner als
        // Umsortier-Ziel markiert ist – 1:1 aus `AssetItemView`
        // übernommen (Punkt 3).
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .fill(isFolderDropTarget ? Color.accentColor.opacity(0.18) : Color.clear)
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(effectiveBorderColor(missing: false), lineWidth: effectiveBorderLineWidth)
        )
        // ENTFERNT (auf Wunsch): Diamant-Badge oben rechts, siehe gleicher
        // Kommentar bei `referenceTile` oben – auf einzelnen Kacheln
        // unnötig, das Diamant-Icon in der Sektions-Überschrift genügt.
        // Lift-Hover-Effekt: 1:1 aus `AssetItemView` übernommen (Punkt 3).
        // GEÄNDERT: Neigung und Vergrößerung aus `AssetLiftEffect`.
        .rotation3DEffect(
            .degrees(isLiftActive ? AssetLiftEffect.tiltDegrees : 0),
            axis: (x: 1, y: 0, z: 0),
            anchor: .bottom,
            // GEÄNDERT (Performance): Perspektive nur beim Lift, siehe
            // ausführliche Begründung an `AssetItemView`.
            perspective: isLiftActive ? 0.35 : 0
        )
        .scaleEffect(isLiftActive ? AssetLiftEffect.hoverScale : 1.0)
        .shadow(
            color: .black.opacity(isLiftActive ? 0.22 : 0),
            radius: isLiftActive ? 8 : 0,
            y: isLiftActive ? 6 : 0
        )
        .shadow(
            color: .black.opacity(isLiftActive ? 0.12 : 0),
            radius: isLiftActive ? 2 : 0,
            y: isLiftActive ? 1 : 0
        )
        .opacity(isDragging ? 0.35 : 1.0)
        .overlay(alignment: reorderHoverEdge == .leading ? .leading : .trailing) {
            if let edge = reorderHoverEdge, edge != .into {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3)
                    .padding(.vertical, 2)
                    .id(edge)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: reorderHoverEdge)
        // GEÄNDERT: Dauer aus `AssetLiftEffect` (war 0,15 s, jetzt 0,10 s).
        .animation(.easeOut(duration: AssetLiftEffect.hoverDuration), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isDragging)
        .help("Ordner: \(folder.name)")
        .multiFileDrag(
            currentURL: currentURL,
            selectedURLs: selectedURLs,
            isSelected: isSelected,
            selectedCount: selectedCount,
            isFolder: true,
            onClick: { onClick() },
            // GEÄNDERT (Ein-/Ausklappen von Stammordnern): Ein Klick auf die
            // Kachel klappt den Ordner bereits über `onClick` (siehe
            // `renderMasterAssetViews`) auf/zu – exakt wie bei normalen
            // `ProjectAsset`-Ordnern bleibt der Doppelklick dafür ohne
            // eigene, zusätzliche Aktion.
            onDoubleClick: {},
            onRename: { renamingFolderID = folder.id },
            onDelete: { onDeleteFolder(folder) },
            deleteMenuTitle: "Ordner löschen",
            extraMenuItems: folderExtraMenuItems(folder) + masterMultiRenameMenuItems(),
            onGroup: { onGroup?() },
            onUngroup: { onUngroup?() },
            onDragStateChanged: { dragging in
                onDragStateChanged(dragging)
                if dragging { isHovering = false }
                // NEU (Asset-Info-Tooltip): Drag unterdrückt den Tooltip.
                if dragging { assetInfoTooltipController.forceHide() }
            },
            onHoverStateChanged: { hovering in
                isHovering = hovering
            },
            isReorderDragActive: isReorderDragActive,
            allowsReorderTarget: allowsReorderTarget,
            onReorderHover: { edge in
                reorderHoverEdge = edge
            },
            onReorderHoverEnd: {
                reorderHoverEdge = nil
                onReorderHoverEnd()
            },
            onReorderCommit: { edge in
                onReorderCommit(edge)
            },
            // NEU (Asset-Info-Tooltip, Phase 1): Dritte Hover-Stelle.
            // Immer ein Ordner, also `isFolderOrLink: true` – der
            // Controller blendet dafür in Phase 1–5 nichts ein, räumt aber
            // einen noch sichtbaren Tooltip der Nachbarkachel weg. Das
            // native `.help("Ordner: …")` oben bleibt deshalb bestehen.
            onHoverInfo: { hovering, frameInWindow, mousePoint in
                assetInfoTooltipController.updateHover(
                    hovering,
                    assetID: folder.id,
                    url: currentURL,
                    isFolderOrLink: true,
                    anchorFrame: frameInWindow,
                    mousePoint: mousePoint
                )
            }
        )
    }

    // NEU (Punkt 3): Baut die vorher direkt in `.contextMenu {}` stehenden,
    // referenz-spezifischen Einträge jetzt als `AssetContextMenuItem`-Liste
    // für `extraMenuItems:` (siehe `MultiFileDragHelper.swift`). "Im Finder
    // anzeigen" entfällt hier bewusst – das übernimmt `.multiFileDrag(...)`
    // bereits generisch über `currentURL`/`selectedURLs` (siehe
    // Typ-Kommentar oben).
    /// NEU (Mehrfach-Umbenennen): Eintrag für die gemeinsame Umbenennung der
    /// markierten Stammasset-Kacheln (Dateien in ihren Ursprungsprojekten,
    /// Ordner als reine Bezeichnung).
    private func masterMultiRenameMenuItems() -> [AssetContextMenuItem] {
        guard multiRenameCount > 1, isSelected, let onMultiRename else { return [] }
        return [
            AssetContextMenuItem(title: "\(multiRenameCount) Einträge umbenennen …") {
                onMultiRename()
            }
        ]
    }

    private func referenceExtraMenuItems(_ reference: MasterAssetReference) -> [AssetContextMenuItem] {
        guard reference.projectId != originProjectID else { return [] }
        // NEU ("In dieses Projekt kopieren"-Feature): Beschriftung richtet
        // sich danach, ob die Referenz auf einen Ordner- oder einen Datei-/
        // Link-Asset zeigt – exakt dieselbe Unterscheidung wie beim
        // Aufklapp-Chevron in `referenceTile` oben (`resolved?.type == .folder`).
        let isFolder = projectManager.resolvedMasterAsset(for: reference, in: client)?.type == .folder
        return [
            AssetContextMenuItem(title: "In dieses Projekt verschieben") {
                onMoveReferenceIntoProject(reference.assetId)
            },
            AssetContextMenuItem(title: isFolder ? "Ordner in dieses Projekt kopieren" : "Datei in dieses Projekt kopieren") {
                onCopyReferenceIntoProject(reference.assetId)
            }
        ]
    }

    // NEU (Abschnitt 5.4c): Nur anbieten, wenn der Ordner (rekursiv)
    // mindestens eine "fremde" Referenz enthält, die NICHT schon im
    // aktuell geöffneten Projekt liegt.
    private func folderExtraMenuItems(_ folder: MasterAssetFolder) -> [AssetContextMenuItem] {
        guard containsForeignReference(folder) else { return [] }
        return [
            AssetContextMenuItem(title: "Ganzen Ordner in dieses Projekt verschieben") {
                onMoveFolderIntoProject(folder.id)
            },
            // NEU ("In dieses Projekt kopieren"-Feature): Nicht-destruktives
            // Pendant – kopiert alle fremden Referenzen dieses virtuellen
            // Stammordners zusätzlich physisch ins aktuell geöffnete Projekt,
            // ohne die bestehenden Referenzen anzufassen (siehe
            // `ProjectManager.copyMasterAssetFolderIntoProject`).
            AssetContextMenuItem(title: "Ordner in dieses Projekt kopieren") {
                onCopyFolderIntoProject(folder.id)
            }
        ]
    }

    private func containsForeignReference(_ folder: MasterAssetFolder) -> Bool {
        for item in folder.items {
            switch item {
            case .reference(let ref):
                if ref.projectId != originProjectID { return true }
            case .folder(let sub):
                if containsForeignReference(sub) { return true }
            }
        }
        return false
    }

    /// Kleine, lokale Kopie von `ProjectDetailView.iconName(for:)` – dort
    /// `private`, daher hier nicht direkt aufrufbar. Zusätzlich mit
    /// `nil`-Fall (verwaiste Referenz, siehe oben), den es dort nicht gibt.
    private func iconName(for asset: ProjectAsset?) -> String {
        guard let asset else { return "questionmark.circle" }
        switch asset.type {
        case .folder: return "folder.fill"
        case .link: return "globe"
        case .file: return "doc.fill"
        }
    }
}

// MARK: - Kachel-Hintergrund

/// NEU (Performance-Bugfix): Die gemeinsame, DECKENDE Hintergrundfläche
/// aller Asset-Kacheln (Datei-, Ordner- und Referenz-Kacheln).
///
/// Warum als eigene Konstante an EINER Stelle: Vorher stand an jeder der
/// drei Kachel-Stellen ein `.ultraThinMaterial`. Das ist ein echter
/// Backdrop-Filter – das System zeichnet pro Frame alles neu weich, was
/// HINTER der Kachel liegt. Hinter den Kacheln liegen aber die frei
/// schwebenden Foto-Kacheln des Foto-Wurf-Features (`PhotoTossOverlay`,
/// per `.zIndex(-1)` hinter die ScrollView geschoben). Sobald dort etwas
/// animiert lief, musste JEDE sichtbare Asset-Kachel ihren Hintergrund
/// jeden Frame erneut weichzeichnen – bei vielen Assets brach die Bildrate
/// dadurch ein, obwohl die Assets selbst völlig statisch sind.
///
/// Jetzt: eine blickdichte Fläche in der Farbe des Fensterhintergrunds.
/// Eine Kachel sieht damit exakt gleich aus, egal ob eine Foto-Kachel
/// dahinter liegt oder nicht (genau die Anforderung: „gleiche
/// Hintergrundfarbe wie auf normalem Hintergrund"), und es gibt kein
/// Backdrop-Sampling mehr. Die Fotos verschwinden hinter den Kacheln,
/// in den freien Flächen bleiben sie sichtbar.
///
/// Falls die Detail-Spalte je eine andere Hintergrundfarbe bekommen sollte,
/// ist das die EINZIGE Stelle, die angepasst werden muss.
private enum AssetTileBackdrop {

    /// Semantische Hintergrundfarbe – passt sich automatisch an Hell/Dunkel
    /// und an „Kontrast erhöhen" an. Bewusst KEIN fester RGB-Wert.
    static let color = Color(nsColor: .windowBackgroundColor)
}

// MARK: - Rolloff oben am oberen Rand

/// NEU (Performance, 3. Runde): Träger für die Deckkraft des Rolloff-Bandes
/// über den obersten Kachel-Reihen.
///
/// Bewusst ein eigenes, `@Observable`-Objekt statt eines `@State` in
/// `ProjectDetailView`: Der Wert ändert sich während des Scrollens (in
/// Stufen), und eine Änderung an einem `@State` dieser View würde deren
/// KOMPLETTEN Body neu auswerten – inklusive aller sichtbaren Kacheln, ihrer
/// AppKit-Interaktions-Ansichten und der Zeilen-Packung. Bei einem vollen
/// Bildschirm war jeder dieser Schritte spürbar.
///
/// Weil nur `AssetTopFadeBand` dieses Objekt liest, rendert bei einer
/// Änderung auch nur noch das Band neu.
@Observable
private final class AssetScrollFade {
    var opacity: Double = 0
}

/// Das Rolloff-Band selbst – die EINZIGE View, die `AssetScrollFade` liest.
///
/// Es liegt deckend am oberen Rand der ScrollView und verläuft nach unten in
/// die Fensterhintergrundfarbe – also genau in die Farbe, die jede Kachel
/// ohnehin als Hintergrund hat (siehe `AssetTileBackdrop`). Dadurch sieht es
/// aus wie ein weiches Ausblenden des Inhalts, kostet aber – anders als die
/// frühere echte `.mask(...)` – keinen vollflächigen Offscreen-Pass.
private struct AssetTopFadeBand: View {
    let fade: AssetScrollFade
    let height: CGFloat

    var body: some View {
        // Bei 0 ist das Band gar nicht im Baum (siehe `AssetScrollFade`) –
        // ganz oben in der Liste kostet es also exakt nichts.
        if fade.opacity > 0 {
            LinearGradient(
                colors: [
                    AssetTileBackdrop.color,
                    AssetTileBackdrop.color.opacity(0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
            .opacity(fade.opacity)
            // Reines Deko-Element – darf niemals Klicks oder Mausbewegungen
            // für die Kacheln darunter schlucken.
            .allowsHitTesting(false)
        }
    }
}

/// NEU (Performance, 3. Runde): Einweg-Schalter dafür, dass der Foto-Stapel
/// hinter die Assets gewandert ist.
///
/// Bewusst NICHT `@Observable` und ohne Bezug zum View-Baum: Der Wert wird
/// nirgends gezeichnet oder gelesen, sondern existiert nur, damit
/// `ProjectDetailView` den Zustand beim Projektwechsel zurücksetzen kann.
/// Als `@State` hätte jede Zuweisung den kompletten Body dieser View neu
/// ausgewertet – für einen Wert, den niemand ansieht.
private final class PhotoPileState {
    var isSunk = false
}

// MARK: - Info-Modus: Blur-Hülle

/// NEU (Bugfix "Inhalt rutscht beim Öffnen von ⌘I nach oben", 2. Versuch):
/// Zeichnet ihren Inhalt weich, solange der Info-Modus aktiv ist.
///
/// Der Sinn dieser eigenen View ist NICHT der Blur, sondern WER ihn liest:
/// `isActive` wird hier DRIN ausgelesen, nicht in `ProjectDetailView`.
///
/// Warum das entscheidend ist: Ein in `body` gelesener Wert bindet die View
/// an dessen Änderungen. Stand `assetInfoTooltipController.isActive` direkt
/// im Body von `ProjectDetailView`, wertete JEDES Öffnen/Schliessen des
/// Info-Modus den kompletten Body dieser sehr grossen View neu aus –
/// inklusive aller sichtbaren Kacheln, der Zeilen-Packung und sämtlicher
/// Grössen-Messungen (`assetFlowSizeProbe`, ScrollView-Höhe, Zeilen-Packung).
/// Jede dabei minimal anders ausfallende Messung kann das Layout verschieben,
/// und genau das war als "der ganze ProjectDetailView rutscht nach oben" zu
/// sehen.
///
/// Der Inhalt kommt als fertig gebauter Wert herein (`Content`). Rendert
/// diese Hülle neu, baut SwiftUI den Inhalt deshalb NICHT neu – er ist
/// unverändert und wird nur erneut gezeichnet.
private struct InfoModeBlur<Content: View>: View {

    @Environment(AssetInfoTooltipController.self) private var controller

    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            // GEÄNDERT (Bugfix "Inhalt rutscht beim Öffnen von ⌘I nach
            // oben"): Der Weichzeichner liegt nicht mehr ALS FILTER auf dem
            // Inhalt, sondern ist ein eigener Schleier DARÜBER.
            //
            // Was der Fehler war: Ein auf den Inhalt angewendeter Filter
            // (`.blur(...)` wie auch `.visualEffect { $0.blur(...) }`) hat
            // den kompletten Inhaltsbereich nach oben verschoben. Ursache ist
            // die darunterliegende AppKit-Struktur: Der Inhalt steckt in
            // einer `HSplitView` (= `NSSplitView`), und ein Filter zwingt
            // diese in den Ebenen-Modus ("layer-backed") bzw. in einen
            // eigenen Zeichenpuffer. AppKit vermisst und positioniert seine
            // Teilansichten daraufhin neu – sichtbar als Sprung der
            // Kopfzeile. Die am UNTEREN Rand verankerten Foto-Kacheln blieben
            // dabei stehen, weil sie sich an der unteren Kante ausrichten.
            //
            // Warum es so jetzt nicht mehr passieren kann: `.ultraThinMaterial`
            // ist KEIN Filter auf dem Inhalt, sondern eine zusätzliche,
            // eigenständige Ebene darüber. Sie tastet den Inhalt nicht an und
            // kann ihn deshalb auch nicht verschieben. Dass Materialien hier
            // unbedenklich sind, war schon vorher belegt: Das Info-Panel
            // selbst nutzt seit Beginn `.regularMaterial`, und in dem Build,
            // in dem alles stillstand, war es unverändert vorhanden.
            //
            // Der Schleier WIRKT wie der gewünschte Weichzeichner: Material
            // zeichnet alles hinter sich weich und legt einen dezenten
            // Schleier darüber – genau der "alles dahinter ist weich"-
            // Eindruck, nur ohne den Inhalt selbst zu filtern.
            .overlay {
                if controller.isActive {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        // STÄRKE des Schleiers – die EINE Zahl, die hier
                        // zählt: Siehe `veilStrength` unten.
                        //
                        // Warum überhaupt eine Deckkraft: `.ultraThinMaterial`
                        // in VOLLER Deckkraft ist auf dem ganzen Bildschirm
                        // viel zu stark – alles dahinter wird praktisch
                        // unlesbar. Mit kleiner Deckkraft mischt sich das
                        // weichgezeichnete Bild mit dem scharfen Inhalt, und
                        // es bleibt bei einer leichten Weichzeichnung – genau
                        // das war gedacht.
                        .opacity(Self.veilStrength)
                        // Rein dekorativ – darf niemals Klicks oder
                        // Mausbewegungen für den Inhalt darunter schlucken.
                        .allowsHitTesting(false)
                }
            }
            // Sanftes Überblenden beim Umschalten des Modus (gleiche Dauer
            // wie beim Ein-/Ausblenden des Panels).
            .animation(.easeInOut(duration: 0.4), value: controller.isActive)
    }

    /// Deckkraft des Milchglas-Schleiers über dem Inhalt, solange der
    /// Info-Modus offen ist.
    ///
    /// `0` = Schleier unsichtbar, `1` = volle Material-Deckkraft (viel zu
    /// stark, siehe oben). Bewusst niedrig gewählt: Das Material liefert das
    /// weichgezeichnete Bild, die Deckkraft bestimmt, wie stark es sich
    /// darüberlegt.
    ///
    /// Falls es noch zu milchig wirkt: auf 0.15 senken. Falls es zu wenig
    /// ist: auf 0.4 erhöhen.
    ///
    /// HINWEIS: Bewusst als berechnete Eigenschaft und nicht als
    /// `static let` – in einem generischen Typ (`InfoModeBlur<Content>`)
    /// erlaubt Swift keine gespeicherten statischen Eigenschaften.
    private static var veilStrength: Double { 0.25 }
}
