import SwiftUI
import AppKit
import UniformTypeIdentifiers


// MARK: - Asset-Umsortierung (Reorder)

/// NEU: Beschreibt, auf welcher Zone einer Asset-Zeile der Mauszeiger
/// während einer INTERNEN Drag-Session (also: Ziehen eines Assets aus
/// derselben Liste) gerade steht.
/// `.leading` = "davor einfügen", `.trailing` = "danach einfügen".
/// GEÄNDERT (Drag & Drop "in Ordner verschieben"): NEU dazugekommen ist
/// `.into` – die mittlere Zone, ausschließlich bei Ordner-Zeilen angeboten
/// (siehe `updateReorderHover` unten), bedeutet "als letztes Kind in
/// diesen Ordner verschieben" statt davor/danach in dessen Elternebene.
/// Bewusst NICHT `private`, da sowohl dieser Helper als auch
/// ProjectDetailView.swift (für den Einfüge-Indikator und den eigentlichen
/// Model-Umbau via ProjectManager) diesen Typ brauchen.
enum AssetReorderEdge {
    case leading
    case trailing
    case into
}

// NEU (Stammdateien-Feature, Drag&Drop-Angleichung): Generischer Baustein
// für Kontextmenü-Einträge, die es NUR bei bestimmten Aufrufern von
// `multiFileDrag(...)` gibt und die deshalb nicht als fest verdrahtete
// Callbacks (wie `onGroup`/`onUngroup`) in den Helper selbst gehören –
// aktuell ausschließlich von `MasterAssetItemView` genutzt für
// "In dieses Projekt verschieben" / "Ganzen Ordner in dieses Projekt
// verschieben". Bewusst NICHT `private`, da sowohl dieser Helper (baut die
// eigentlichen `NSMenuItem`s daraus) als auch ProjectDetailView.swift (füllt
// die Liste) darauf zugreifen müssen.
struct AssetContextMenuItem {
    let title: String
    var isDestructive: Bool = false
    let action: () -> Void
}

// NEU: Hält EINEN Closure-Handler für einen dynamisch erzeugten
// `NSMenuItem` am Leben, solange das Kontextmenü sichtbar ist.
// `NSMenuItem.target` ist `weak` – ohne eine externe starke Referenz auf
// diesen Handler würde er sofort wieder freigegeben, bevor der Nutzer
// überhaupt klicken kann. `AssetInteractionNSView.rightMouseDown(with:)`
// hält dafür pro Aufruf ein lokales Array solcher Handler, das erst nach
// `menu.popUp(...)` (läuft synchron, bis das Menü geschlossen wird) außer
// Gültigkeitsbereich gerät.
private final class ClosureMenuItemHandler: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

// MARK: - Multi File Drag & Interaction

extension View {

    /// Fügt einer Asset-Ansicht natives macOS-Dragging & Kontextmenü-Unterstützung hinzu.
    ///
    /// WICHTIG: Das komplette Kontextmenü (inkl. "Gruppieren"/"Ordner auflösen")
    /// wird ausschließlich nativ in `AssetInteractionNSView.rightMouseDown(with:)`
    /// aufgebaut. Ein zusätzliches SwiftUI-`.contextMenu {}` an dieser Stelle
    /// würde nie erreicht, weil die NSView als `.overlay` darüber liegt und
    /// `rightMouseDown` zuerst abfängt (kein `super.rightMouseDown()`-Aufruf) —
    /// das war Bug 1 (totes SwiftUI-Menü). Daher hier bewusst KEIN `.contextMenu`.
    func multiFileDrag(
        currentURL: URL,
        // GEÄNDERT (Performance, Punkt 1): LAZY statt eager. Vorher musste
        // der Aufrufer die komplette URL-Liste der Auswahl BEI JEDEM
        // RENDER jeder einzelnen Kachel neu berechnen – inklusive
        // rekursiver Auflösung aller Ordnerinhalte und
        // `BookmarkService`-/Pfad-Lookups pro Datei. Das war O(n²) über
        // alle Kacheln (jede Kachel filterte über ALLE Geschwister) und
        // fiel bei jeder Zustandsänderung der Liste erneut an, obwohl die
        // URLs erst beim tatsächlichen Drag-/Rechtsklick gebraucht werden.
        // Jetzt wird die Closure nur durchgereicht und erst im NSView
        // (beim Drag-Start bzw. Kontextmenü) ausgewertet.
        selectedURLs: @escaping () -> [URL],
        isSelected: Bool,
        selectedCount: Int = 1,
        isFolder: Bool = false,
        onClick: @escaping () -> Void,
        onDoubleClick: @escaping () -> Void,
        onRename: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        // NEU (Stammdateien-Feature, Drag&Drop-Angleichung): Erlaubt
        // Aufrufern, den generischen "Umbenennen..."-Eintrag zu
        // unterdrücken (z.B. eine Stammasset-REFERENZ – ihr Titel spiegelt
        // nur den Namen des Original-Assets, ein eigener Name ergibt daher
        // keinen Sinn) sowie den Titel des Lösch-Eintrags anzupassen (z.B.
        // "Aus Stammassets entfernen" statt "Löschen"). Beide Defaults
        // entsprechen exakt dem bisherigen, fest verdrahteten Verhalten –
        // für normale Assets ändert sich dadurch nichts.
        showRenameOption: Bool = true,
        deleteMenuTitle: String = "Löschen",
        // NEU: Zusätzliche, rein aufrufer-spezifische Kontextmenü-Einträge
        // (siehe `AssetContextMenuItem` oben), die direkt nach
        // "Umbenennen..." eingefügt werden – aktuell nur von
        // `MasterAssetItemView` für "In dieses Projekt verschieben" genutzt.
        // Leer per Default, verändert also für normale Assets nichts.
        extraMenuItems: [AssetContextMenuItem] = [],
        onGroup: (() -> Void)? = nil,
        onUngroup: (() -> Void)? = nil,
        // NEU: Sortieren des Ordnerinhalts ("Nach Namen sortieren" / "Nach
        // Erstellungsdatum sortieren" im Kontextmenü, siehe rightMouseDown
        // unten). Nur relevant, wenn `isFolder == true` – für Nicht-Ordner
        // werden die Einträge im Menü erst gar nicht angezeigt.
        onSortByName: (() -> Void)? = nil,
        onSortByDate: (() -> Void)? = nil,
        // NEU (Stammdateien-Feature, Abschnitt 5.4a): Immer nur EINER der
        // beiden `!= nil`, je nachdem, ob dieses Asset aktuell schon
        // Stammasset ist (siehe `ProjectManager.isMasterAsset`) – steuert,
        // welcher der beiden Menüpunkte im Kontextmenü erscheint (siehe
        // rightMouseDown unten).
        onAddToMasterAsset: (() -> Void)? = nil,
        onRemoveFromMasterAsset: (() -> Void)? = nil,
        // NEU: Meldet true, sobald eine native Drag-Session tatsächlich beginnt,
        // und false, sobald sie endet (egal ob abgebrochen oder abgeschlossen).
        onDragStateChanged: ((Bool) -> Void)? = nil,
        // NEU: Meldet Hover-Zustand (mouseEntered/mouseExited) der nativen
        // Interaktions-NSView. NOTWENDIG, weil diese NSView als .overlay über
        // dem GESAMTEN Asset-Inhalt liegt und damit auch Maus-Events abfängt,
        // die SwiftUIs eigenes .onHover() auf der darunterliegenden View
        // benötigen würde — ohne diesen Callback würde .onHover dort nie
        // zuverlässig feuern (das war der Grund, warum der Hover-Effekt in
        // AssetItemView bisher nicht sichtbar war).
        onHoverStateChanged: ((Bool) -> Void)? = nil,
        // NEU: Reorder-Unterstützung (Umsortieren innerhalb derselben Liste
        // per Drag & Drop). Getrennt von den Callbacks oben, weil diese hier
        // NUR während einer bereits laufenden INTERNEN Drag-Session
        // relevant sind (siehe `isReorderDragActive`) und nichts mit dem
        // Start des Drags selbst zu tun haben.
        //
        // Ob überhaupt irgendwo in der Liste gerade intern gezogen wird.
        // Ohne dieses Flag würde jede Zeile auch auf externe Finder-Drags
        // reagieren, die einfach nur über sie hinwegziehen (siehe
        // draggingEntered/Updated unten) — das wollen wir nicht, externe
        // Drags sollen weiterhin ausschließlich vom "+"-Button behandelt
        // werden.
        isReorderDragActive: Bool = false,
        // Ob DIESE Zeile überhaupt als Ablageziel infrage kommt (i.d.R.
        // `!isDragging`, denn ein Element kann nicht relativ zu sich selbst
        // einsortiert werden).
        allowsReorderTarget: Bool = false,
        // Wird bei jeder (Neu-)Erkennung der Zielhälfte (vorne/hinten)
        // aufgerufen — für den visuellen Einfüge-Indikator.
        onReorderHover: ((AssetReorderEdge) -> Void)? = nil,
        // Wird aufgerufen, sobald die Maus die Zeile verlässt bzw. die
        // interne Drag-Session endet, um den Indikator wieder zu entfernen.
        onReorderHoverEnd: (() -> Void)? = nil,
        // Wird EINMALIG aufgerufen, nachdem der Mauszeiger 1 Sekunde lang
        // ununterbrochen über derselben Zielhälfte verharrt hat — das ist
        // der eigentliche "jetzt verschieben"-Trigger.
        onReorderCommit: ((AssetReorderEdge) -> Void)? = nil,
        // NEU (externes Drag & Drop, Schritt 4): Gegenstück zu
        // `onReorderCommit`, aber für Drags, die von AUSSERHALB der App
        // kommen (Finder/Browser statt einer eigenen AssetInteractionNSView
        // als Quelle). Läuft komplett unabhängig vom `isReorderDragActive`-
        // Gate (das bleibt exklusiv fürs interne Umsortieren) und OHNE
        // 1-Sekunden-Timer – der eigentliche Import passiert ohnehin erst
        // beim tatsächlichen Loslassen (`performDragOperation`), ein
        // versehentliches Auslösen beim bloßen Durchqueren ist hier also
        // kein Risiko. Meldet die abgelegten URLs zusammen mit der zuletzt
        // erkannten Zone (`.leading`/`.trailing`/`.into`, `.into` nur bei
        // Ordner-Zeilen).
        onExternalDrop: (([URL], AssetReorderEdge) -> Void)? = nil,
        // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben):
        // Zusätzlicher, eindeutiger Drag-Payload (siehe
        // `DraggedAssetReference.swift`), der beim Start einer Drag-Session
        // als EIGENES, zusätzliches `NSDraggingItem` mitgeschickt wird –
        // neben (nicht anstelle!) der bisherigen echten Datei-URLs. `nil`
        // (Default) bedeutet: diese Zeile schickt keinen solchen Payload
        // mit, die Drag-Session sieht dann exakt so aus wie bisher.
        // Bewusst als LETZTER Parameter angehängt, damit alle bestehenden
        // Aufrufe unverändert compilieren (Swift verlangt die Argumente in
        // Deklarationsreihenfolge).
        // GEÄNDERT (Performance, Punkt 1): ebenfalls LAZY –
        // `draggedAssetIDs(clickedAsset:allAssets:)` filtert über alle
        // Geschwister und wurde vorher pro Kachel und Render neu ausgewertet.
        draggedAssetReference: @escaping () -> DraggedAssetReference? = { nil },
        // NEU (ZIP-Feature, "Vorgang abbrechen"): Solange für dieses Asset
        // ein Pack-/Entpack-Vorgang läuft, ist die Kachel funktional
        // "gesperrt" (siehe `AssetItemView.isBusyWithZipOperation`) – Klick,
        // Doppelklick, natives Ziehen und alle normalen Kontextmenü-
        // Einträge (Umbenennen/Löschen/Gruppieren/…) sollen dabei
        // weiterhin nichts auslösen. Ein Rechtsklick soll aber trotzdem
        // funktionieren und AUSSCHLIESSLICH die in `extraMenuItems`
        // übergebenen Einträge zeigen (hier: "Vorgang abbrechen") – ohne
        // die sonst übliche Vorab-Selektionsänderung. `false` (Default)
        // entspricht exakt dem bisherigen Verhalten für alle bestehenden
        // Aufrufer.
        isBusyOperation: Bool = false,
        // NEU (transfer.it-Upload-Feature): Meldet, ob der Mauszeiger
        // während einer laufenden nativen Drag-Session in der oberen
        // Fensterzone steht (siehe
        // `TransferUploadConstants.topEdgeDropZoneHeight`) – und zwar NUR
        // bei echten Wechseln, nicht bei jeder Mausbewegung. Reines
        // Feedback-Signal, die eigentliche Treffer-Entscheidung fällt beim
        // Loslassen noch einmal eigenständig (siehe `onDroppedOnTopEdge`).
        //
        // `screenPoint` der Drag-Session ist bereits in SCREEN-Koordinaten –
        // genau deshalb lässt sich hier gegen `window.frame` (Fenster!)
        // prüfen statt gegen die Breite irgendeiner View.
        onDragProximityToTopEdgeChanged: ((Bool) -> Void)? = nil,
        // NEU (transfer.it-Upload-Feature): Wird beim Loslassen aufgerufen,
        // und nur dann, wenn die Zone in diesem Moment getroffen war.
        //
        // WICHTIG: Beide Parameter werden bewusst NUR an Datei-Kacheln
        // verdrahtet (siehe ProjectDetailView) – Ordner/Links und
        // `canDropOnTopEdge` prüft Mehrfachauswahlen erst beim Drag.
        // Bei zwei `nil`-Callbacks wird die Prüfung ganz übersprungen.
        onDroppedOnTopEdge: (() -> Void)? = nil,
        canDropOnTopEdge: @escaping () -> Bool = { true },
        // NEU (Asset-Info-Tooltip): Meldet Hover-Zustand, das
        // Fenster-Rechteck dieser Kachel (per `convert(bounds, to: nil)`)
        // UND die Mausposition in Fenster-Koordinaten (aus
        // `event.locationInWindow` bzw. `mouseLocationOutsideOfEventStream`
        // beim Scroll-Nachführen) aus derselben NSView-Quelle wie
        // `onHoverStateChanged` – siehe Feature-Dokument, Punkt 1.4
        // ("Frame-Ermittlung"). Getrennt von `onHoverStateChanged`, weil
        // dieser Callback zusätzlich Rechteck und Mausposition mitschickt
        // (bei `hovering == false` jeweils `.zero`) und nur vom
        // Tooltip-Controller gebraucht wird, während `onHoverStateChanged`
        // weiterhin ausschließlich für den Lift-Effekt zuständig bleibt.
        onHoverInfo: ((Bool, CGRect, CGPoint) -> Void)? = nil,
        // NEU (Asset-Info-Tooltip): Feuert bei JEDEM Scroll-Tick (siehe
        // `scrollBoundsDidChange` unten), unabhängig vom Hover-Boolean –
        // Grundlage für die 150-ms-Ruhephase-Regel des Tooltips (siehe
        // Feature-Dokument, Timing-Tabelle).
        onScrollActivity: (() -> Void)? = nil
    ) -> some View {

        self
            .overlay {
                MultiFileDragInteractionView(
                    currentURL: currentURL,
                    selectedURLs: selectedURLs,
                    isSelected: isSelected,
                    selectedCount: selectedCount,
                    isFolder: isFolder,
                    onClick: onClick,
                    onDoubleClick: onDoubleClick,
                    onRename: onRename,
                    onDelete: onDelete,
                    showRenameOption: showRenameOption,
                    deleteMenuTitle: deleteMenuTitle,
                    extraMenuItems: extraMenuItems,
                    onGroup: onGroup,
                    onUngroup: onUngroup,
                    onSortByName: onSortByName,
                    onSortByDate: onSortByDate,
                    onAddToMasterAsset: onAddToMasterAsset,
                    onRemoveFromMasterAsset: onRemoveFromMasterAsset,
                    onDragStateChanged: onDragStateChanged,
                    onHoverStateChanged: onHoverStateChanged,
                    isReorderDragActive: isReorderDragActive,
                    allowsReorderTarget: allowsReorderTarget,
                    onReorderHover: onReorderHover,
                    onReorderHoverEnd: onReorderHoverEnd,
                    onReorderCommit: onReorderCommit,
                    onExternalDrop: onExternalDrop,
                    // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben)
                    draggedAssetReference: draggedAssetReference,
                    // NEU (ZIP-Feature, "Vorgang abbrechen")
                    isBusyOperation: isBusyOperation,
                    // NEU (transfer.it-Upload-Feature)
                    onDragProximityToTopEdgeChanged: onDragProximityToTopEdgeChanged,
                    onDroppedOnTopEdge: onDroppedOnTopEdge,
                    canDropOnTopEdge: canDropOnTopEdge,
                    // NEU (Asset-Info-Tooltip)
                    onHoverInfo: onHoverInfo,
                    onScrollActivity: onScrollActivity
                )
            }
    }
}

// MARK: - NSViewRepresentable

private struct MultiFileDragInteractionView: NSViewRepresentable {

    let currentURL: URL
    /// GEÄNDERT (Performance, Punkt 1): siehe `multiFileDrag(...)`. Wird
    /// erst beim Lesen im `AssetInteractionNSView` ausgewertet.
    let selectedURLs: () -> [URL]
    let isSelected: Bool
    let selectedCount: Int
    let isFolder: Bool

    let onClick: () -> Void
    let onDoubleClick: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    // NEU (Stammdateien-Feature, Drag&Drop-Angleichung)
    let showRenameOption: Bool
    let deleteMenuTitle: String
    let extraMenuItems: [AssetContextMenuItem]
    let onGroup: (() -> Void)?
    let onUngroup: (() -> Void)?
    let onSortByName: (() -> Void)?
    let onSortByDate: (() -> Void)?
    // NEU (Stammdateien-Feature, Abschnitt 5.4a)
    let onAddToMasterAsset: (() -> Void)?
    let onRemoveFromMasterAsset: (() -> Void)?
    let onDragStateChanged: ((Bool) -> Void)?
    let onHoverStateChanged: ((Bool) -> Void)?

    // NEU: Reorder-Parameter (siehe multiFileDrag() oben)
    let isReorderDragActive: Bool
    let allowsReorderTarget: Bool
    let onReorderHover: ((AssetReorderEdge) -> Void)?
    let onReorderHoverEnd: (() -> Void)?
    let onReorderCommit: ((AssetReorderEdge) -> Void)?
    // NEU (externes Drag & Drop, Schritt 4)
    let onExternalDrop: (([URL], AssetReorderEdge) -> Void)?
    // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben)
    /// GEÄNDERT (Performance, Punkt 1): siehe `multiFileDrag(...)`.
    let draggedAssetReference: () -> DraggedAssetReference?
    // NEU (ZIP-Feature, "Vorgang abbrechen")
    let isBusyOperation: Bool
    // NEU (transfer.it-Upload-Feature)
    let onDragProximityToTopEdgeChanged: ((Bool) -> Void)?
    let onDroppedOnTopEdge: (() -> Void)?
    let canDropOnTopEdge: () -> Bool
    // NEU (Asset-Info-Tooltip)
    let onHoverInfo: ((Bool, CGRect, CGPoint) -> Void)?
    let onScrollActivity: (() -> Void)?

    func makeNSView(context: Context) -> AssetInteractionNSView {

        let view = AssetInteractionNSView()

        view.currentURL = currentURL
        view.selectedURLsProvider = selectedURLs
        view.isSelected = isSelected
        view.selectedCount = selectedCount
        view.isFolder = isFolder

        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.onRename = onRename
        view.onDelete = onDelete
        // NEU (Stammdateien-Feature, Drag&Drop-Angleichung)
        view.showRenameOption = showRenameOption
        view.deleteMenuTitle = deleteMenuTitle
        view.extraMenuItems = extraMenuItems
        view.onGroup = onGroup
        view.onUngroup = onUngroup
        view.onSortByName = onSortByName
        view.onSortByDate = onSortByDate
        // NEU (Stammdateien-Feature, Abschnitt 5.4a)
        view.onAddToMasterAsset = onAddToMasterAsset
        view.onRemoveFromMasterAsset = onRemoveFromMasterAsset
        view.onDragStateChanged = onDragStateChanged
        view.onHoverStateChanged = onHoverStateChanged

        view.isReorderDragActive = isReorderDragActive
        view.allowsReorderTarget = allowsReorderTarget
        view.onReorderHover = onReorderHover
        view.onReorderHoverEnd = onReorderHoverEnd
        view.onReorderCommit = onReorderCommit
        // NEU (externes Drag & Drop, Schritt 4)
        view.onExternalDrop = onExternalDrop
        // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben)
        view.draggedAssetReferenceProvider = draggedAssetReference
        // NEU (ZIP-Feature, "Vorgang abbrechen")
        view.isBusyOperation = isBusyOperation
        // NEU (transfer.it-Upload-Feature)
        view.onDragProximityToTopEdgeChanged = onDragProximityToTopEdgeChanged
        view.onDroppedOnTopEdge = onDroppedOnTopEdge
        view.canDropOnTopEdge = canDropOnTopEdge
        // NEU (Asset-Info-Tooltip)
        view.onHoverInfo = onHoverInfo
        view.onScrollActivity = onScrollActivity

        // NEU: Registriert die View als Drop-Ziel für Datei- UND Web-URLs.
        // Beide Typen werden von beginDragging() unten geschrieben – je
        // nachdem, ob ein Datei-/Ordner-Asset (.fileURL, via `url as NSURL`
        // für eine lokale URL) oder ein Link-Asset (.URL, da resolvedURL
        // bei Links eine reine Web-URL ohne file://-Schema ist) gezogen
        // wird. Ohne `.URL` würde das Umsortieren für Link-Assets schlicht
        // nie feuern. Wir erkennen eine interne (Umsortier-)Drag-Session
        // NICHT am Pasteboard-Inhalt, sondern schlicht daran, dass
        // `isReorderDragActive` von außen (ProjectDetailView) gerade true
        // ist. Externe Finder-Drags lösen zwar technisch weiterhin
        // draggingEntered/Updated aus, werden darin aber sofort verworfen
        // (siehe unten), verhalten sich also exakt wie vorher.
        view.registerForDraggedTypes([.fileURL, .URL])

        return view
    }

    func updateNSView(
        _ nsView: AssetInteractionNSView,
        context: Context
    ) {

        nsView.currentURL = currentURL
        nsView.selectedURLsProvider = selectedURLs
        nsView.isSelected = isSelected
        nsView.selectedCount = selectedCount
        nsView.isFolder = isFolder

        nsView.onClick = onClick
        nsView.onDoubleClick = onDoubleClick
        nsView.onRename = onRename
        nsView.onDelete = onDelete
        // NEU (Stammdateien-Feature, Drag&Drop-Angleichung)
        nsView.showRenameOption = showRenameOption
        nsView.deleteMenuTitle = deleteMenuTitle
        nsView.extraMenuItems = extraMenuItems
        nsView.onGroup = onGroup
        nsView.onUngroup = onUngroup
        nsView.onSortByName = onSortByName
        nsView.onSortByDate = onSortByDate
        // NEU (Stammdateien-Feature, Abschnitt 5.4a)
        nsView.onAddToMasterAsset = onAddToMasterAsset
        nsView.onRemoveFromMasterAsset = onRemoveFromMasterAsset
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onHoverStateChanged = onHoverStateChanged

        nsView.isReorderDragActive = isReorderDragActive
        nsView.allowsReorderTarget = allowsReorderTarget
        nsView.onReorderHover = onReorderHover
        nsView.onReorderHoverEnd = onReorderHoverEnd
        nsView.onReorderCommit = onReorderCommit
        // NEU (externes Drag & Drop, Schritt 4)
        nsView.onExternalDrop = onExternalDrop
        // NEU (Asset per Drag & Drop in ein anderes Projekt verschieben)
        nsView.draggedAssetReferenceProvider = draggedAssetReference
        // NEU (ZIP-Feature, "Vorgang abbrechen")
        nsView.isBusyOperation = isBusyOperation
        // NEU (transfer.it-Upload-Feature)
        nsView.onDragProximityToTopEdgeChanged = onDragProximityToTopEdgeChanged
        nsView.onDroppedOnTopEdge = onDroppedOnTopEdge
        nsView.canDropOnTopEdge = canDropOnTopEdge
        // NEU (Asset-Info-Tooltip)
        nsView.onHoverInfo = onHoverInfo
        nsView.onScrollActivity = onScrollActivity

        // Falls die Drag-Session von außen (ProjectDetailView) als beendet
        // gemeldet wird (z.B. weil sie außerhalb dieser Zeile endete, ohne
        // dass draggingExited hier je gefeuert hat), räumen wir vorsorglich
        // auf, damit kein Timer verwaist weiterläuft.
        if !isReorderDragActive {
            nsView.cancelReorderHoverIfNeeded()
        }
    }
}


// MARK: - Native macOS Interaction View

final class AssetInteractionNSView: NSView {

    // MARK: Data

    var currentURL: URL = URL(fileURLWithPath: "/")

    /// GEÄNDERT (Performance, Punkt 1): Statt der fertig berechneten Liste
    /// wird nur noch die Closure gehalten, die sie berechnet – siehe
    /// `multiFileDrag(...)` oben.
    var selectedURLsProvider: () -> [URL] = { [] }

    /// Unverändert die tatsächliche Liste. Berechnet sie jetzt aber erst
    /// beim LESEN – also erst beim Drag-Start bzw. beim Aufbau des
    /// Kontextmenüs. Alle bestehenden Verwendungen im Code unten bleiben
    /// dadurch unverändert.
    var selectedURLs: [URL] { selectedURLsProvider() }

    /// Ob DIESES Element momentan Teil der Auswahl ist.
    /// Wird von außen (SwiftUI) aktuell gehalten.
    var isSelected: Bool = false

    /// Anzahl der aktuell insgesamt ausgewählten Elemente (für "Gruppieren").
    var selectedCount: Int = 1

    /// Ob DIESES Element ein Ordner ist (für "Ordner auflösen").
    var isFolder: Bool = false

    // MARK: Callbacks

    var onClick: (() -> Void)?

    var onDoubleClick: (() -> Void)?

    var onRename: (() -> Void)?

    var onDelete: (() -> Void)?

    // NEU (Stammdateien-Feature, Drag&Drop-Angleichung): siehe
    // `multiFileDrag(...)` oben für die ausführliche Begründung.
    var showRenameOption: Bool = true

    var deleteMenuTitle: String = "Löschen"

    var extraMenuItems: [AssetContextMenuItem] = []

    // NEU (ZIP-Feature, "Vorgang abbrechen"): siehe `multiFileDrag(...)`
    // oben für die ausführliche Begründung. Solange `true`, blockieren
    // `mouseDown`/`mouseDragged`/`mouseUp` jede Interaktion vollständig,
    // und `rightMouseDown` zeigt AUSSCHLIESSLICH `extraMenuItems` an.
    var isBusyOperation: Bool = false

    var onGroup: (() -> Void)?

    var onUngroup: (() -> Void)?

    // NEU: Sortieren des Ordnerinhalts nach Namen bzw. Erstellungsdatum
    // (nur relevant, wenn `isFolder == true` – siehe rightMouseDown unten).
    var onSortByName: (() -> Void)?

    var onSortByDate: (() -> Void)?

    // NEU (Stammdateien-Feature, Abschnitt 5.4a): Immer nur EINER der
    // beiden `!= nil` – steuert im Kontextmenü, ob "Zu Stammassets
    // hinzufügen" oder "Aus Stammassets entfernen" angeboten wird.
    var onAddToMasterAsset: (() -> Void)?

    var onRemoveFromMasterAsset: (() -> Void)?

    /// Meldet true, sobald eine echte macOS-Drag-Session startet (siehe
    /// `draggingSession(_:willBeginAt:)`), und false, sobald sie endet
    /// (siehe `draggingSession(_:endedAt:operation:)`) — unabhängig davon,
    /// ob sie mit einem Drop oder einem Abbruch endet.
    var onDragStateChanged: ((Bool) -> Void)?

    // MARK: Reorder (NEU)

    /// Von außen (ProjectDetailView) gesetzt: true, solange IRGENDWO in der
    /// Asset-Liste gerade eine interne Drag-Session läuft (unabhängig
    /// davon, ob diese hier von DIESER Zeile ausging).
    var isReorderDragActive: Bool = false

    /// Ob DIESE Zeile als Ablageziel für eine Umsortierung infrage kommt
    /// (i.d.R. `!isDragging`, siehe AssetItemView).
    var allowsReorderTarget: Bool = false

    var onReorderHover: ((AssetReorderEdge) -> Void)?
    var onReorderHoverEnd: (() -> Void)?
    var onReorderCommit: ((AssetReorderEdge) -> Void)?

    // MARK: Externes Drag & Drop (NEU, Schritt 4)

    /// Wird aufgerufen, sobald ein Drag von AUSSERHALB der App (Finder/
    /// Browser) tatsächlich auf dieser Zeile losgelassen wird – siehe
    /// `performDragOperation` unten. `nil` bedeutet: diese Zeile nimmt
    /// (noch) nicht am positionierten externen Import teil (z.B. weil der
    /// Aufrufer diesen Parameter am `multiFileDrag(...)`-Modifier nicht
    /// gesetzt hat) – `draggingEntered`/`draggingUpdated` verhalten sich
    /// dann für externe Drags weiterhin wie bisher (keine Reaktion).
    var onExternalDrop: (([URL], AssetReorderEdge) -> Void)?

    // MARK: Asset-Verschieben zwischen Projekten (NEU)

    /// Zusätzlicher, eindeutiger Drag-Payload, der beim Start einer
    /// Drag-Session als eigenes `NSDraggingItem` mitgeschickt wird (siehe
    /// `beginDragging(with:)` unten sowie `DraggedAssetReference.swift`).
    /// `nil` = kein Payload, Drag-Session verhält sich exakt wie bisher.
    ///
    /// GEÄNDERT (Performance, Punkt 1): als Closure – die IDs mussten
    /// vorher pro Kachel und Render über alle Geschwister gefiltert werden
    /// (siehe `draggedAssetIDs(clickedAsset:allAssets:)` in
    /// ProjectDetailView), obwohl sie erst beim Drag-Start gebraucht werden.
    var draggedAssetReferenceProvider: () -> DraggedAssetReference? = { nil }

    /// Unverändert der eigentliche Payload – wird jetzt aber erst beim
    /// LESEN (in `beginDragging(with:)`) berechnet.
    var draggedAssetReference: DraggedAssetReference? { draggedAssetReferenceProvider() }

    // MARK: Obere Fensterkante (NEU, transfer.it-Upload-Feature)

    /// Siehe `multiFileDrag(...)` oben für die ausführliche Begründung.
    /// Sind BEIDE `nil`, nimmt diese Kachel am Feature nicht teil und die
    /// Zonen-Prüfung wird während des Drags gar nicht erst gerechnet.
    var onDragProximityToTopEdgeChanged: ((Bool) -> Void)?

    var onDroppedOnTopEdge: (() -> Void)?
    var canDropOnTopEdge: () -> Bool = { true }
    private var topEdgeEligibility: Bool?

    /// Zuletzt nach außen gemeldeter Zustand. `draggingSession(_:movedTo:)`
    /// feuert bei JEDER Mausbewegung – ohne diesen Vergleich löste jedes
    /// einzelne Event ein `@Observable`-Update und damit ein Re-Render der
    /// kompletten `ContentView` aus.
    private var isInTopEdgeZone = false

    /// Ob `screenPoint` in den obersten
    /// `TransferUploadConstants.topEdgeDropZoneHeight` Punkten des
    /// FENSTERS liegt – nicht des Bildschirms und nicht dieser View.
    ///
    /// Screen-Koordinaten wachsen nach OBEN, `windowFrame.maxY` ist also
    /// die Fenster-Oberkante.
    private func isPointInTopEdgeZone(_ screenPoint: NSPoint) -> Bool {
        guard onDragProximityToTopEdgeChanged != nil || onDroppedOnTopEdge != nil else { return false }
        if topEdgeEligibility == nil { topEdgeEligibility = canDropOnTopEdge() }
        guard topEdgeEligibility == true else { return false }
        guard let windowFrame = window?.frame else { return false }
        guard screenPoint.x >= windowFrame.minX, screenPoint.x <= windowFrame.maxX else { return false }

        let distanceFromTop = windowFrame.maxY - screenPoint.y
        return distanceFromTop >= 0 && distanceFromTop <= TransferUploadConstants.topEdgeDropZoneHeight
    }

    /// Zuletzt erkannte Zone (analog zu `currentReorderEdge`, aber für den
    /// externen statt den internen Pfad) – wird in `performDragOperation`
    /// als Fallback genutzt, falls dort aus irgendeinem Grund keine ganz
    /// aktuelle Mausposition mehr vorläge.
    private var lastExternalDropEdge: AssetReorderEdge?

    /// Timer für die kurze Verzögerung: Erst wenn der Mauszeiger diese Zeit
    /// lang UNUNTERBROCHEN über derselben Zielhälfte (vorne/hinten)
    /// verharrt, wird tatsächlich umsortiert. Das verhindert, dass ein
    /// Asset schon beim bloßen Durchqueren anderer Zeilen auf dem Weg nach
    /// draußen (Rausziehen in den Finder) versehentlich verschoben wird.
    private var reorderTimer: Timer?

    /// GEÄNDERT: War vorher 1.0 Sekunden, jetzt spürbar kürzer, damit sich
    /// das Umsortieren beim Ziehen weniger träge anfühlt.
    private let reorderCommitDelay: TimeInterval = 0.3

    /// Die zuletzt erkannte Zielhälfte, gegen die der laufende Timer prüft
    /// (falls sich die Hälfte ändert, wird der Timer verworfen und neu
    /// gestartet — siehe updateReorderHover).
    private var currentReorderEdge: AssetReorderEdge?

    /// Meldet true bei mouseEntered und false bei mouseExited dieser NSView.
    /// NOTWENDIG, weil diese View als .overlay über dem gesamten Asset-Inhalt
    /// liegt und SwiftUIs eigenes .onHover() auf der darunterliegenden View
    /// dadurch nicht zuverlässig feuert.
    var onHoverStateChanged: ((Bool) -> Void)?

    /// NEU (Asset-Info-Tooltip): Meldet zusätzlich zu `onHoverStateChanged`
    /// das Fenster-Rechteck UND die Mausposition dieser Kachel (siehe
    /// `setHovering(_:at:)` unten und `multiFileDrag(...)` oben für die
    /// Begründung der Trennung).
    var onHoverInfo: ((Bool, CGRect, CGPoint) -> Void)?

    /// NEU (Asset-Info-Tooltip): Feuert bei jedem Scroll-Tick (siehe
    /// `scrollBoundsDidChange` unten) – Grundlage der 150-ms-Ruhephase-
    /// Regel des Tooltips.
    var onScrollActivity: (() -> Void)?

    /// BUGFIX: Hält den zuletzt gemeldeten Hover-Zustand fest, damit wir
    /// `onHoverStateChanged` nur bei einer tatsächlichen ÄNDERUNG aufrufen
    /// (siehe `updateHoverState(forMouseAt:)` unten) und nicht bei jedem
    /// Scroll-Tick erneut denselben Wert feuern.
    private var isCurrentlyHovering = false

    // MARK: Drag State

    private var mouseDownLocation: NSPoint = .zero

    // AppKit source callbacks must survive SwiftUI recycling a dragged tile.
    private static var activeDragSource: AssetInteractionNSView?
    private var hasStartedDragging = false

    // Wenn true, wurde die Selektion beim mouseDown absichtlich
    // NICHT sofort auf dieses Element reduziert (weil es bereits
    // Teil einer Mehrfachauswahl war). Findet daraufhin KEIN Drag
    // statt, wird die Reduktion beim mouseUp nachgeholt — genau
    // wie im Finder.
    private var pendingSimpleSelectOnMouseUp = false

    // macOS verwendet normalerweise ungefähr 4 Pixel
    // als Mindestbewegung, bevor ein Drag beginnt.
    private let dragThreshold: CGFloat = 4


    // MARK: NSView Configuration

    override var acceptsFirstResponder: Bool {
        true
    }

    override func acceptsFirstMouse(
        for event: NSEvent?
    ) -> Bool {
        true
    }


    // MARK: Hover Tracking

    // NEU: Eigene Tracking-Area, weil diese NSView als .overlay über dem
    // kompletten Asset-Inhalt liegt und SwiftUIs .onHover() darunter sonst
    // nie zuverlässig feuert. .inVisibleRect sorgt dafür, dass die Area
    // automatisch mitwächst/-schrumpft, wenn sich die Größe der View ändert
    // (z.B. durch den Hover-eigenen scaleEffect), ohne dass wir sie manuell
    // neu anlegen müssten.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        // AppKit updates an inVisibleRect area itself; rebuilding it on every
        // scroll/layout pass creates unnecessary tracking events and allocations.
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        // NEU (Asset-Info-Tooltip, obere linke Ecke am Mauszeiger):
        // `event.locationInWindow` ist exakt der Punkt, an dem der Hover
        // beginnt – dieselben Fenster-Koordinaten wie `anchorFrame`.
        scrollHoverCoordinator?.hoveredView = self
        setHovering(true, at: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        setHovering(false, at: .zero)
    }

    fileprivate func setHovering(_ hovering: Bool, at mousePoint: CGPoint = .zero) {
        guard hovering != isCurrentlyHovering else { return }
        isCurrentlyHovering = hovering
        onHoverStateChanged?(hovering)
        // NEU (Asset-Info-Tooltip): dieselbe Quelle, zusätzlich mit dem
        // aktuellen Fenster-Rechteck und der Mausposition (siehe
        // Feature-Dokument Punkt 1.4).
        onHoverInfo?(
            hovering,
            hovering ? convert(bounds, to: nil) : .zero,
            hovering ? mousePoint : .zero
        )

        if hovering {
            if !hasStartedDragging {
                NSCursor.pointingHand.set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    // A single observer per scroll view replaces one observer per asset.
    private var scrollHoverCoordinator: AssetScrollHoverCoordinator?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScrollObservation()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateScrollObservation()
    }

    private func updateScrollObservation() {
        let clipView = window == nil ? nil : enclosingScrollView?.contentView
        guard scrollHoverCoordinator?.clipView !== clipView else { return }
        stopObservingScroll()
        if let clipView {
            scrollHoverCoordinator = AssetScrollHoverCoordinator.attach(to: clipView)
        }
    }

    private func stopObservingScroll() {
        scrollHoverCoordinator?.detach(self)
        scrollHoverCoordinator = nil
    }

    fileprivate func refreshHoverAfterScroll(at mousePoint: CGPoint) {
        if isCurrentlyHovering {
            onHoverInfo?(true, convert(bounds, to: nil), mousePoint)
        } else {
            setHovering(true, at: mousePoint)
        }
        onScrollActivity?()
    }

    deinit {
        stopObservingScroll()
        reorderTimer?.invalidate()
    }


    // MARK: - Reorder: Ablageziel-Erkennung (NSDraggingDestination)
    //
    // WICHTIG: Diese View "akzeptiert" den Drop hier bewusst NIE offiziell
    // (kein Override von performDragOperation, alle draggingEntered/
    // Updated-Overrides geben `[]` zurück). Ein echtes Akzeptieren würde
    // die laufende NSDraggingSession sofort beenden — die Umsortierung
    // soll aber als NEBENEFFEKT während des Ziehens passieren, ohne die
    // Session zu unterbrechen, damit man z.B. anschließend noch
    // weiterziehen kann (auch nach draußen in den Finder).

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // NEU (externes Drag & Drop, Schritt 4): Läuft als eigener,
        // komplett unabhängiger Codepfad NEBEN dem bestehenden internen
        // Umsortieren (siehe `isExternalDrag` unten) – das
        // `isReorderDragActive`-Gate bleibt exklusiv für Letzteres.
        if isExternalDrag(sender) {
            return handleExternalDraggingUpdate(sender)
        }
        updateReorderHover(with: sender)
        return []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isExternalDrag(sender) {
            return handleExternalDraggingUpdate(sender)
        }
        updateReorderHover(with: sender)
        return []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        cancelReorderHoverIfNeeded()
        cancelExternalDropHoverIfNeeded()
    }

    /// NEU (externes Drag & Drop, Schritt 4): Ein Drag gilt als "von
    /// außerhalb der App" (Finder/Browser), wenn er KEINE eigene
    /// `NSDraggingSource` hat – unsere eigene interne Umsortierung läuft
    /// dagegen immer über eine `AssetInteractionNSView` als Quelle (siehe
    /// `NSDraggingSource`-Konformität weiter unten), `draggingSource` ist
    /// für sie also niemals `nil`.
    private func isExternalDrag(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingSource == nil
    }

    /// NEU (externes Drag & Drop, Schritt 4): Live-Aktualisierung von Zone
    /// und Cursor, während ein externer Drag über dieser Zeile hängt.
    /// Anders als beim internen Pfad (siehe `updateReorderHover`) gibt es
    /// hier bewusst KEINEN 1-Sekunden-Timer: Der eigentliche Import
    /// passiert ohnehin erst beim tatsächlichen Loslassen
    /// (`performDragOperation`), ein versehentliches Auslösen beim bloßen
    /// Durchqueren ist also kein Risiko. `.copy` sorgt für den grünen
    /// Plus-Cursor als Rückmeldung, dass hier abgelegt werden kann.
    private func handleExternalDraggingUpdate(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Kein `onExternalDrop` gesetzt (Aufrufer hat diese Zeile nicht
        // für positioniertes externes Einfügen vorgesehen) -> exakt das
        // bisherige Verhalten: nichts tun, nichts akzeptieren.
        guard onExternalDrop != nil else { return [] }

        let locationInView = convert(sender.draggingLocation, from: nil)
        let edge = computeEdge(forLocationInView: locationInView)

        if edge != lastExternalDropEdge {
            lastExternalDropEdge = edge
            onReorderHover?(edge)
        }

        return .copy
    }

    /// NEU (externes Drag & Drop, Schritt 4): Räumt den visuellen
    /// Zonen-Indikator für den EXTERNEN Pfad auf (Gegenstück zu
    /// `cancelReorderHoverIfNeeded()`, welches ausschließlich den
    /// internen Umsortier-Zustand betrifft). Bewusst NICHT in
    /// `updateNSView` verdrahtet (dort wird `cancelReorderHoverIfNeeded()`
    /// bei `!isReorderDragActive` aufgerufen, was aber praktisch bei JEDEM
    /// Re-Render ohne laufenden internen Drag zutrifft – würde man
    /// `lastExternalDropEdge` dort ebenfalls zurücksetzen, bräche das die
    /// Live-Anzeige während eines externen Drags bei jedem SwiftUI-Update).
    private func cancelExternalDropHoverIfNeeded() {
        guard lastExternalDropEdge != nil else { return }
        lastExternalDropEdge = nil
        onReorderHoverEnd?()
    }

    /// NEU (externes Drag & Drop, Schritt 4 – Ausgelagert aus
    /// `updateReorderHover`): Reine Geometrie-Berechnung, welche Zone
    /// (`.leading`/`.into`/`.trailing`) eine gegebene Position innerhalb
    /// dieser Zeile trifft. Ordner-Zeilen werden in drei Drittel
    /// aufgeteilt (mittleres Drittel = "in den Ordner"), alle anderen
    /// Zeilen bleiben bei der 50/50-Aufteilung. Von beiden Pfaden
    /// (internes Umsortieren UND externer Import) identisch genutzt, damit
    /// sich "wo genau ist die Grenze" nicht auseinanderentwickeln kann.
    private func computeEdge(forLocationInView locationInView: NSPoint) -> AssetReorderEdge {
        if isFolder {
            let third = bounds.width / 3
            if locationInView.x < third {
                return .leading
            } else if locationInView.x < third * 2 {
                return .into
            } else {
                return .trailing
            }
        } else {
            return locationInView.x < bounds.width / 2 ? .leading : .trailing
        }
    }

    /// Berechnet anhand der Mausposition, in welcher Zone dieser Zeile der
    /// Mauszeiger gerade steht, meldet das bei einer Änderung nach außen
    /// (für den visuellen Indikator) und startet/verlängert den
    /// Verzögerungs-Timer (`reorderCommitDelay`) entsprechend.
    /// GEÄNDERT (Drag & Drop "in Ordner verschieben"): Bei Ordner-Zeilen
    /// (`isFolder == true`) wird die Zeile jetzt in DREI statt zwei Zonen
    /// aufgeteilt – linkes Drittel `.leading` (davor einfügen), mittleres
    /// Drittel `.into` (in den Ordner verschieben), rechtes Drittel
    /// `.trailing` (danach einfügen). Nicht-Ordner-Zeilen bleiben bei der
    /// bisherigen 50/50-Aufteilung (`.leading`/`.trailing`), da eine Datei
    /// keine Kinder aufnehmen kann.
    private func updateReorderHover(with sender: NSDraggingInfo) {
        // Kein interner Drag im Gange, oder diese Zeile ist selbst Teil der
        // gezogenen Auswahl (bzw. anderweitig kein gültiges Ziel) -> nichts
        // tun. Das ist auch der Grund, warum ein externer Finder-Drag, der
        // zufällig über eine Asset-Zeile hinwegzieht, hier komplett
        // wirkungslos bleibt (isReorderDragActive ist dann false).
        guard isReorderDragActive, allowsReorderTarget else {
            cancelReorderHoverIfNeeded()
            return
        }

        let locationInView = convert(sender.draggingLocation, from: nil)
        let edge = computeEdge(forLocationInView: locationInView)

        guard edge != currentReorderEdge else {
            // Zielzone unverändert -> laufenden Timer NICHT anfassen,
            // damit die Verzögerung tatsächlich am Stück gezählt wird.
            return
        }

        currentReorderEdge = edge
        onReorderHover?(edge)

        reorderTimer?.invalidate()

        let timer = Timer(timeInterval: reorderCommitDelay, repeats: false) { [weak self] _ in
            guard let self = self,
                  self.isReorderDragActive,
                  self.currentReorderEdge == edge else { return }
            self.onReorderCommit?(edge)
            // Nach dem Verschieben Zustand zurücksetzen: Ein erneutes
            // Verschieben (z.B. weiter in dieselbe Richtung) erfordert
            // wieder die volle Verzögerung – bewusst, damit man nicht aus
            // Versehen mehrfach hintereinander verschiebt, während man
            // eigentlich schon weiterzieht.
            self.currentReorderEdge = nil
            self.reorderTimer = nil
            self.onReorderHoverEnd?()
        }

        // WICHTIG: `Timer.scheduledTimer` würde den Timer nur im
        // `.default`-RunLoop-Modus registrieren. Während einer aktiven
        // Drag-Session (genau wie bei Menü- oder Scroll-Tracking) läuft
        // der Main-RunLoop aber im `.eventTracking`-Modus – ein Timer, der
        // nur im `.default`-Modus läuft, würde deshalb schlicht NIE
        // feuern, solange die Maustaste gedrückt bleibt, und unsere
        // komplette Verzögerung liefe lautlos ins Leere. Durch explizites
        // Hinzufügen im `.common`-Modus (der `.default`, `.eventTracking`
        // UND `.modalPanel` einschließt) feuert der Timer zuverlässig auch
        // mitten im Drag.
        RunLoop.main.add(timer, forMode: .common)
        reorderTimer = timer
    }

    /// Bricht einen evtl. laufenden Verzögerungs-Timer ab und räumt den
    /// visuellen Indikator wieder auf. Wird sowohl bei draggingExited als
    /// auch von außen (updateNSView, falls die Session anderswo endete)
    /// aufgerufen.
    func cancelReorderHoverIfNeeded() {
        guard reorderTimer != nil || currentReorderEdge != nil else { return }
        reorderTimer?.invalidate()
        reorderTimer = nil
        currentReorderEdge = nil
        onReorderHoverEnd?()
    }

    // MARK: - Externes Drag & Drop: tatsächliches Akzeptieren (NEU, Schritt 4)
    //
    // WICHTIG: Anders als beim internen Umsortieren (siehe Kommentar bei
    // draggingEntered oben – dort wird NIE offiziell akzeptiert, damit die
    // laufende Session weiterläuft) MUSS ein externer Drag hier tatsächlich
    // akzeptiert werden, sonst passiert beim Loslassen schlicht nichts.
    // Beide Overrides greifen deshalb ausschließlich für externe Drags
    // (`isExternalDrag`) – ein interner Reorder-Drag durchläuft sie zwar
    // technisch mit, wird aber sofort mit `false` abgelehnt und bleibt
    // dadurch unverändert im bisherigen "nie offiziell akzeptiert"-Verhalten.

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isExternalDrag(sender) && onExternalDrop != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isExternalDrag(sender), let onExternalDrop else { return false }

        // Aus der Pasteboard sowohl Datei- als auch Web-URLs lesen (analog
        // zu dem, was SwiftUIs `.dropDestination(for: URL.self)` an
        // anderer Stelle in dieser App bereits automatisch tut) – die
        // Registrierung für `.fileURL`/`.URL` in `makeNSView` deckt beide
        // Fälle bereits ab.
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: nil
        ) as? [URL], !urls.isEmpty else {
            return false
        }

        // Zone: normalerweise bereits durch draggingUpdated aktuell
        // gehalten (`lastExternalDropEdge`); Neuberechnung an der
        // tatsächlichen Drop-Position nur als Sicherheitsnetz, falls aus
        // irgendeinem Grund kein vorheriges Update ankam.
        let locationInView = convert(sender.draggingLocation, from: nil)
        let edge = lastExternalDropEdge ?? computeEdge(forLocationInView: locationInView)

        cancelExternalDropHoverIfNeeded()
        onExternalDrop(urls, edge)
        return true
    }

    // MARK: Mouse Handling

    override func mouseDown(with event: NSEvent) {
        FileDragTrace.write("VIEWER REVIEW source mouseDown")

        // NEU (ZIP-Feature, "Vorgang abbrechen"): Solange ein Pack-/
        // Entpack-Vorgang läuft, bleibt die Kachel für normale Klicks/
        // Drags komplett taub – nur `rightMouseDown` (siehe dort) bleibt
        // funktionsfähig, damit "Vorgang abbrechen" erreichbar ist.
        guard !isBusyOperation else { return }

        mouseDownLocation = convert(
            event.locationInWindow,
            from: nil
        )

        hasStartedDragging = false
        pendingSimpleSelectOnMouseUp = false

        let modifierFlags = NSEvent.modifierFlags

        let isCommandPressed = modifierFlags.contains(.command)
        let isShiftPressed = modifierFlags.contains(.shift)

        // Finder-artiges Verhalten:
        //
        // Klickt man (ohne ⌘/⇧) auf ein Element, das bereits Teil
        // einer bestehenden Mehrfachauswahl ist, wird die Auswahl
        // NICHT sofort auf dieses eine Element reduziert. Sonst
        // würde ein anschließender Drag nur noch dieses eine
        // Element statt der gesamten Auswahl ziehen.
        //
        // Die Reduktion passiert stattdessen erst bei mouseUp,
        // und auch dann nur, wenn kein Drag stattgefunden hat.
        if isSelected, !isCommandPressed, !isShiftPressed {

            pendingSimpleSelectOnMouseUp = true

        } else {

            // Neues Element, oder ⌘/⇧-Klick: Auswahl sofort
            // aktualisieren, damit visuelles Feedback und
            // lastClickedAssetID sofort stimmen.
            onClick?()
        }
    }


    override func mouseDragged(with event: NSEvent) {
        FileDragTrace.write("VIEWER REVIEW source mouseDragged")

        guard !isBusyOperation else { return }

        guard !hasStartedDragging else {
            return
        }

        let currentLocation = convert(
            event.locationInWindow,
            from: nil
        )

        let deltaX = currentLocation.x - mouseDownLocation.x
        let deltaY = currentLocation.y - mouseDownLocation.y

        let distance = sqrt(
            (deltaX * deltaX) +
            (deltaY * deltaY)
        )

        guard distance >= dragThreshold else {
            return
        }

        hasStartedDragging = true
        pendingSimpleSelectOnMouseUp = false

        beginDragging(with: event)
    }


    override func mouseUp(with event: NSEvent) {

        guard !isBusyOperation else { return }

        let didDrag = hasStartedDragging
        let hadPendingSimpleSelect = pendingSimpleSelectOnMouseUp

        defer {
            hasStartedDragging = false
            pendingSimpleSelectOnMouseUp = false
        }

        // Falls die Selektionsreduktion beim mouseDown zurückgestellt
        // wurde und tatsächlich kein Drag stattgefunden hat, jetzt
        // nachholen (normaler Klick auf ein Mehrfachauswahl-Element).
        if hadPendingSimpleSelect, !didDrag {
            onClick?()
        }

        // Ein Doppelklick wird nach dem normalen Klick
        // erkannt.
        //
        // Das ist absichtlich AppKit-basiert, damit Dragging
        // und Doppelklick sauber voneinander getrennt bleiben.
        if !didDrag, event.clickCount == 2 {
            onDoubleClick?()
        }
    }


    // MARK: Right Click / Context Menu

    override func rightMouseDown(with event: NSEvent) {

        // NEU (Asset-Info-Tooltip): Rechtsklick blendet den Tooltip sofort
        // aus, exakt wie ein Mouse-Exit (siehe Feature-Dokument, Punkt
        // 1.7) – deckt sowohl den Busy- als auch den normalen Menüpfad
        // unten ab, deshalb hier ganz am Anfang statt doppelt vor jedem
        // `menu.popUp(...)`.
        onHoverInfo?(false, .zero, .zero)

        // NEU (ZIP-Feature, "Vorgang abbrechen"): Solange ein Pack-/
        // Entpack-Vorgang läuft, wird bewusst NICHT das normale, große
        // Kontextmenü aufgebaut (Umbenennen/Löschen/Gruppieren/… ergeben
        // auf einer noch unfertigen Datei keinen Sinn) – stattdessen NUR
        // die von außen übergebenen `extraMenuItems` (aktuell genau ein
        // Eintrag: "Vorgang abbrechen", siehe `AssetItemView.zipMenuItems`).
        // Auch die sonst übliche Vorab-Selektionsänderung (`onClick?()`)
        // entfällt hier bewusst, damit ein Rechtsklick auf eine gerade
        // packende Kachel nicht nebenbei die Auswahl anderer Assets
        // verändert.
        if isBusyOperation {
            guard !extraMenuItems.isEmpty else { return }

            let menu = NSMenu()
            var busyItemHandlers: [ClosureMenuItemHandler] = []
            for extraItem in extraMenuItems {
                let handler = ClosureMenuItemHandler(action: extraItem.action)
                busyItemHandlers.append(handler)

                let menuItem = NSMenuItem(
                    title: extraItem.title,
                    action: #selector(ClosureMenuItemHandler.invoke),
                    keyEquivalent: ""
                )
                menuItem.target = handler

                if extraItem.isDestructive {
                    menuItem.attributedTitle = NSAttributedString(
                        string: extraItem.title,
                        attributes: [.foregroundColor: NSColor.systemRed]
                    )
                }

                menu.addItem(menuItem)
            }

            let localPoint = convert(event.locationInWindow, from: nil)
            menu.popUp(positioning: nil, at: localPoint, in: self)
            return
        }

        // Finder-Verhalten VOR dem Menüaufbau herstellen:
        // - Rechtsklick auf ein bereits ausgewähltes Element (Teil einer
        //   Mehrfachauswahl) lässt die bestehende Auswahl unangetastet,
        //   damit "Gruppieren" auf der kompletten Auswahl arbeitet.
        // - Rechtsklick auf ein NICHT ausgewähltes Element reduziert die
        //   Auswahl zuerst auf genau dieses Element (wie im Finder),
        //   damit Aktionen im Menü nicht auf einer veralteten/falschen
        //   `selectedAssetIDs`-Menge operieren.
        if !isSelected {
            onClick?()
        }

        let menu = NSMenu()

        // "Gruppieren" nur bei Mehrfachauswahl anbieten.
        if selectedCount > 1 {

            let groupItem = NSMenuItem(
                title: "\(selectedCount) Elemente in Ordner gruppieren",
                action: #selector(groupAssets),
                keyEquivalent: ""
            )

            groupItem.target = self

            menu.addItem(groupItem)

            menu.addItem(.separator())
        }

        // GEÄNDERT (Stammdateien-Feature, Drag&Drop-Angleichung): Nur noch
        // bedingt angeboten – eine Stammasset-REFERENZ hat keinen eigenen,
        // sinnvoll umbenennbaren Namen (siehe `showRenameOption`).
        if showRenameOption {
            let renameItem = NSMenuItem(
                title: "Umbenennen...",
                action: #selector(renameAsset),
                keyEquivalent: ""
            )

            renameItem.target = self

            menu.addItem(renameItem)
        }

        // NEU (Stammdateien-Feature, Drag&Drop-Angleichung): Aufrufer-
        // spezifische Zusatzeinträge (aktuell nur "In dieses Projekt
        // verschieben" / "Ganzen Ordner verschieben" bei
        // `MasterAssetItemView`) – für normale Assets bleibt `extraMenuItems`
        // leer, hier passiert dann nichts. `extraItemHandlers` muss bis
        // NACH `menu.popUp(...)` weiter unten am Leben bleiben, da
        // `NSMenuItem.target` nur `weak` gehalten wird (siehe
        // `ClosureMenuItemHandler`-Kommentar oben) – `popUp` läuft
        // synchron, bis das Menü geschlossen wird, das lokale Array hier
        // überlebt also exakt lang genug.
        var extraItemHandlers: [ClosureMenuItemHandler] = []
        if !extraMenuItems.isEmpty {
            for extraItem in extraMenuItems {
                let handler = ClosureMenuItemHandler(action: extraItem.action)
                extraItemHandlers.append(handler)

                let menuItem = NSMenuItem(
                    title: extraItem.title,
                    action: #selector(ClosureMenuItemHandler.invoke),
                    keyEquivalent: ""
                )
                menuItem.target = handler

                if extraItem.isDestructive {
                    menuItem.attributedTitle = NSAttributedString(
                        string: extraItem.title,
                        attributes: [.foregroundColor: NSColor.systemRed]
                    )
                }

                menu.addItem(menuItem)
            }
        }

        // NEU (Stammdateien-Feature, Abschnitt 5.4a): Immer nur EINER der
        // beiden Callbacks ist gesetzt (siehe `onAddToMasterAsset`/
        // `onRemoveFromMasterAsset` oben) – je nachdem, ob dieses Asset
        // laut `ProjectManager.isMasterAsset` aktuell schon Stammasset ist.
        if onAddToMasterAsset != nil {
            let addToMasterItem = NSMenuItem(
                title: "Zu Stammassets hinzufügen",
                action: #selector(addToMasterAsset),
                keyEquivalent: ""
            )
            addToMasterItem.target = self
            menu.addItem(addToMasterItem)
        } else if onRemoveFromMasterAsset != nil {
            let removeFromMasterItem = NSMenuItem(
                title: "Aus Stammassets entfernen",
                action: #selector(removeFromMasterAsset),
                keyEquivalent: ""
            )
            removeFromMasterItem.target = self
            menu.addItem(removeFromMasterItem)
        }

        // "Ordner auflösen" nur für Ordner anbieten.
        if isFolder {

            let ungroupItem = NSMenuItem(
                title: "Ordner auflösen",
                action: #selector(ungroupAsset),
                keyEquivalent: ""
            )

            ungroupItem.target = self

            menu.addItem(ungroupItem)

            // NEU: Sortieren des Ordnerinhalts – nur für Ordner, wirkt auf
            // dessen direkte Kinder (siehe ProjectManager.sortFolderChildren).
            menu.addItem(.separator())

            let sortByNameItem = NSMenuItem(
                title: "Nach Namen sortieren",
                action: #selector(sortByName),
                keyEquivalent: ""
            )

            sortByNameItem.target = self

            menu.addItem(sortByNameItem)

            let sortByDateItem = NSMenuItem(
                title: "Nach Erstellungsdatum sortieren",
                action: #selector(sortByDate),
                keyEquivalent: ""
            )

            sortByDateItem.target = self

            menu.addItem(sortByDateItem)
        }

        // NEU ("Im Finder anzeigen"-Feature): Nutzt dieselben URLs wie das
        // Dragging (`selectedURLs`, mit `currentURL` als Fallback bei
        // leerer Auswahl – siehe `urlsToDrag` weiter unten in
        // `beginDragging`). Für Ordner sind das dank
        // `ProjectDetailView.getURLsForSelectedAssets`/`getAllFileURLs`
        // bereits ALLE enthaltenen Datei-URLs (Ordner selbst haben ja
        // keine eigene Datei-URL, siehe dortiger Kommentar), Finder markiert
        // dann gleich alle zusammen. `.isFileURL` filtert dabei
        // Link-Assets heraus (deren URL ein https-Link ist, keine lokale
        // Datei) – enthält die Auswahl NACH diesem Filter gar nichts mehr
        // (z.B. ein einzelner Link oder ein Ordner voller Links), wird der
        // Eintrag erst gar nicht angeboten.
        let revealableURLs = (selectedURLs.isEmpty ? [currentURL] : selectedURLs)
            .filter(\.isFileURL)

        if !revealableURLs.isEmpty {
            let revealItem = NSMenuItem(
                title: "Im Finder anzeigen",
                action: #selector(revealInFinder),
                keyEquivalent: ""
            )

            revealItem.target = self

            menu.addItem(revealItem)
        }

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(
            title: deleteMenuTitle,
            action: #selector(deleteAsset),
            keyEquivalent: ""
        )

        deleteItem.target = self

        // Hinweis: "hasDestructiveAction" existiert nur auf NSButton,
        // nicht auf NSMenuItem — das war der Compile-Fehler.
        // Rote Einfärbung stattdessen über attributedTitle:
        deleteItem.attributedTitle = NSAttributedString(
            string: deleteMenuTitle,
            attributes: [.foregroundColor: NSColor.systemRed]
        )

        menu.addItem(deleteItem)

        // BUG 7 FIX: `event.locationInWindow` ist eine Fensterkoordinate,
        // `popUp(in:)` erwartet aber eine View-lokale Koordinate (relativ
        // zu `self`). Ohne Umrechnung poppte das Menü an der falschen
        // Stelle auf (Versatz je nach Position der View im Fenster).
        let localPoint = convert(
            event.locationInWindow,
            from: nil
        )

        menu.popUp(
            positioning: nil,
            at: localPoint,
            in: self
        )
    }


    @objc private func revealInFinder() {
        // Der "Overall Folder" liegt außerhalb der Sandbox, daher – analog
        // zu allen anderen Zugriffen darauf (siehe FileSystemService) –
        // kurzzeitig den Security-Scope öffnen, bevor Finder die Pfade
        // auflöst.
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }

        let revealableURLs = (selectedURLs.isEmpty ? [currentURL] : selectedURLs)
            .filter(\.isFileURL)
        FileSystemService.shared.revealInFinder(urls: revealableURLs)
    }


    @objc private func renameAsset() {
        onRename?()
    }


    // NEU (Stammdateien-Feature, Abschnitt 5.4a)
    @objc private func addToMasterAsset() {
        onAddToMasterAsset?()
    }


    @objc private func removeFromMasterAsset() {
        onRemoveFromMasterAsset?()
    }


    @objc private func deleteAsset() {
        onDelete?()
    }


    @objc private func groupAssets() {
        onGroup?()
    }


    @objc private func ungroupAsset() {
        onUngroup?()
    }


    @objc private func sortByName() {
        onSortByName?()
    }


    @objc private func sortByDate() {
        onSortByDate?()
    }


    // MARK: - Multi File Dragging

    /// The provider resolves selection membership and expands virtual folders.
    /// Empty virtual folders must never fall back to dragging the project root.
    func resolvedDragURLs() -> [URL] {
        let selection = selectedURLs
        return selection.isEmpty ? (isFolder ? [] : [currentURL]) : selection
    }

    private func beginDragging(with event: NSEvent) {
        let urlsToDrag = resolvedDragURLs()


        guard !urlsToDrag.isEmpty else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return
        }


        // Doppelte URLs entfernen.
        //
        // PERF: Über ein `Set` der bereits gesehenen standardisierten Pfade
        // statt per `uniqueURLs.contains(where:)` – Letzteres berechnete
        // `standardizedFileURL` für jedes bereits aufgenommene Element
        // erneut und war damit O(n²) (bei "alles markieren und ziehen"
        // hunderte Male). `standardizedFileURL` wird jetzt pro URL nur
        // noch EINMAL berechnet.
        var seenPaths: Set<String> = []
        var uniqueURLs: [URL] = []

        for url in urlsToDrag {
            let key = url.isFileURL ? url.standardizedFileURL.path : url.absoluteString
            if seenPaths.insert(key).inserted {
                uniqueURLs.append(url)
            }
        }


        guard !uniqueURLs.isEmpty else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return
        }


        // Für JEDE Datei ein eigenes NSDraggingItem erzeugen.
        //
        // Das ist der entscheidende Unterschied zu
        // registerFileRepresentation() auf einem einzigen
        // NSItemProvider.
        // Do not partially drag a selection: the internal reference still
        // describes every selected asset.
        guard uniqueURLs.allSatisfy(canDrag) else {
            hasStartedDragging = false
            AppFeedback.errorBeep()
            return
        }
        let reference = draggedAssetReference
        let pointer = convert(event.locationInWindow, from: nil)
        let draggingItems = uniqueURLs.enumerated().map { index, url in
            NativeDragPresentation.item(for: url, at: pointer, index: index,
                                        assetReference: index == 0 ? reference : nil)
        }


        guard !draggingItems.isEmpty else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return
        }


        guard NativeDragSessionGate.shared.claim() else {
            hasStartedDragging = false
            return
        }
        Self.activeDragSource = self
        beginDraggingSession(
            with: draggingItems,
            event: event,
            source: self
        )
    }


    // MARK: - URL Validation

    private func canDrag(_ url: URL) -> Bool {

        // Web-Links können immer als URL gezogen werden.
        if !url.isFileURL {
            return true
        }

        // Bei Dateien prüfen wir, ob sie tatsächlich existieren.
        return FileManager.default.fileExists(
            atPath: url.path
        )
    }
}


// MARK: - NSDraggingSource

extension AssetInteractionNSView: NSDraggingSource {

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        return .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint
    ) {
        NativeDragPresentation.configure(session)
        topEdgeEligibility = nil
        hasStartedDragging = true
        onDragStateChanged?(true)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        movedTo screenPoint: NSPoint
    ) {
        // NEU (transfer.it-Upload-Feature): reines Hover-Feedback für das
        // von oben hereinrutschende Icon (siehe TransferTopEdgeHintView).
        // Nur bei echten Zustandswechseln nach außen melden – siehe
        // `isInTopEdgeZone`.
        let inZone = isPointInTopEdgeZone(screenPoint)
        guard inZone != isInTopEdgeZone else { return }
        isInTopEdgeZone = inZone
        onDragProximityToTopEdgeChanged?(inZone)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        // NEU (transfer.it-Upload-Feature): Die Zonen-Prüfung läuft hier
        // NOCH EINMAL eigenständig, statt sich auf `isInTopEdgeZone` zu
        // verlassen – bei sehr schnellen Bewegungen kann das letzte
        // `movedTo` fehlen, der Endpunkt ist die verlässliche Quelle.
        defer {
            Self.activeDragSource = nil
            NativeDragSessionGate.shared.finish()
        }
        let droppedOnTopEdge = operation.isEmpty
            && NSEvent.pressedMouseButtons & 1 == 0
            && isPointInTopEdgeZone(screenPoint)

        if isInTopEdgeZone {
            isInTopEdgeZone = false
            onDragProximityToTopEdgeChanged?(false)
        }

        hasStartedDragging = false
        onDragStateChanged?(false)

        // Bewusst ZULETZT: `onDragStateChanged?(false)` räumt in
        // ProjectDetailView den Drag-Zustand auf, erst danach darf die neue
        // Upload-Session entstehen.
        if droppedOnTopEdge {
            onDroppedOnTopEdge?()
        }
    }

    func ignoreModifierKeys(
        for session: NSDraggingSession
    ) -> Bool {
        return false
    }
}

/// Only the asset under the pointer (and the previously hovered asset) needs
/// hover work during scrolling. Hit testing also respects clipping and child
/// controls; no scan or coordinate conversion for every asset is necessary.
final class AssetScrollHoverCoordinator: NSObject {
    private static let coordinators = NSMapTable<NSClipView, AssetScrollHoverCoordinator>(
        keyOptions: .weakMemory, valueOptions: .strongMemory)
    private(set) weak var clipView: NSClipView?
    weak var hoveredView: AssetInteractionNSView?
    private var attachmentCount = 0

    static func attach(to clipView: NSClipView) -> AssetScrollHoverCoordinator {
        let coordinator: AssetScrollHoverCoordinator
        if let existing = coordinators.object(forKey: clipView) {
            coordinator = existing
        } else {
            coordinator = AssetScrollHoverCoordinator(clipView: clipView)
            coordinators.setObject(coordinator, forKey: clipView)
        }
        coordinator.attachmentCount += 1
        return coordinator
    }

    private init(clipView: NSClipView) {
        self.clipView = clipView
        super.init()
        clipView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
            name: NSView.boundsDidChangeNotification, object: clipView)
    }

    func detach(_ view: AssetInteractionNSView) {
        if hoveredView === view {
            view.setHovering(false)
            hoveredView = nil
        }
        attachmentCount -= 1
        if attachmentCount == 0 {
            NotificationCenter.default.removeObserver(self)
            if let clipView { Self.coordinators.removeObject(forKey: clipView) }
        }
    }

    @objc private func boundsChanged(_ notification: Notification) {
        guard let window = clipView?.window else { return }
        refreshHover(at: window.mouseLocationOutsideOfEventStream)
    }

    // Window coordinates, also usable by deterministic scrolling tests.
    func refreshHover(at point: CGPoint) {
        guard let clipView else { return }
        var target: AssetInteractionNSView?
        if clipView.window?.isKeyWindow == true,
           clipView.bounds.contains(clipView.convert(point, from: nil)) {
            // NSView.hitTest expects coordinates in its superview.
            var hit = clipView.hitTest(clipView.superview?.convert(point, from: nil) ?? point)
            while let view = hit, view !== clipView {
                if let asset = view as? AssetInteractionNSView {
                    target = asset
                    break
                }
                hit = view.superview
            }
        }
        let previous = hoveredView
        if previous !== target { previous?.setHovering(false) }
        hoveredView = target
        if let target {
            target.refreshHoverAfterScroll(at: point)
        } else {
            previous?.onScrollActivity?()
        }
    }
}
