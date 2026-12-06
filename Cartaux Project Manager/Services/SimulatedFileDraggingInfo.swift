import AppKit

/// NEU (transfer.it-Upload-Feature): Minimale, selbst gebaute Umsetzung von
/// `NSDraggingInfo` – also des Objekts, das AppKit einem Drop-Ziel beim
/// echten Ziehen einer Datei überreicht.
///
/// Zweck: `TransferUploadSession` kann damit den kompletten nativen
/// Drop-Pfad einer `WKWebView` (`draggingEntered` → `draggingUpdated` →
/// `performDragOperation`) von Code aus auslösen, ohne dass der Nutzer die
/// Maustaste gedrückt halten muss. WebKit erzeugt daraus seinerseits die
/// normalen DOM-Events (`dragenter`/`dragover`/`drop`) – die Webseite sieht
/// also exakt dasselbe wie bei einem echten Drop.
///
/// `NSDraggingInfo` ist ein reguläres Protokoll und darf selbst
/// implementiert werden; die einzige Voraussetzung ist eine echte
/// `NSPasteboard` (siehe unten, eigene, eindeutig benannte Pasteboard statt
/// der allgemeinen Drag-Pasteboard, damit ein gleichzeitig laufender echter
/// Drag nicht beeinflusst wird).
///
/// Mehrere Mitglieder des Protokolls sind seit Jahren deprecated
/// (`draggedImage`, `draggedImageLocation`, `slideDraggedImage(to:)`,
/// `namesOfPromisedFilesDropped(atDestination:)`), müssen aber weiterhin
/// vorhanden sein. Sie sind hier bewusst als No-Ops umgesetzt – beim
/// Kompilieren kann es dafür Deprecation-Warnungen geben.
final class SimulatedFileDraggingInfo: NSObject, NSDraggingInfo {

    private let fileURLs: [URL]
    private let pasteboard: NSPasteboard
    private let window: NSWindow?
    private let location: NSPoint
    private let sequence: Int

    /// - Parameters:
    ///   - fileURLs: die zu "droppenden" Dateien (aktuell immer genau eine,
    ///     siehe offene Frage 1 im Feature-Plan).
    ///   - destinationWindow: das Fenster, in dem das Ziel liegt.
    ///   - locationInWindow: Drop-Punkt in FENSTER-Koordinaten (so
    ///     definiert `NSDraggingInfo.draggingLocation` es).
    init(fileURLs: [URL], destinationWindow: NSWindow?, locationInWindow: NSPoint) {
        self.fileURLs = fileURLs
        self.window = destinationWindow
        self.location = locationInWindow
        self.sequence = Int(Date().timeIntervalSince1970 * 1000)

        // Eigene Pasteboard statt `NSPasteboard(name: .drag)`: Letztere
        // gehört dem System-Drag-Mechanismus; sie hier zu überschreiben
        // könnte eine parallel laufende echte Drag-Session sabotieren.
        // Name pro Instanz eindeutig, damit zwei gleichzeitig laufende
        // Sessions (offene Frage 3: mehrere Projekte parallel erlaubt) sich
        // nicht gegenseitig die Pasteboard überschreiben.
        let pb = NSPasteboard(name: NSPasteboard.Name("de.cartaux.transferUpload.simulatedDrag.\(UUID().uuidString)"))
        pb.clearContents()
        pb.writeObjects(fileURLs as [NSURL])
        self.pasteboard = pb

        super.init()
        numberOfValidItemsForDrop = fileURLs.count
    }

    deinit {
        pasteboard.releaseGlobally()
    }

    // MARK: - NSDraggingInfo

    var draggingDestinationWindow: NSWindow? { window }

    var draggingSourceOperationMask: NSDragOperation { [.copy] }

    var draggingLocation: NSPoint { location }

    var draggingPasteboard: NSPasteboard { pasteboard }

    /// `nil` = "der Drag kommt von außerhalb der App". Genau das wollen wir
    /// hier: WebKit soll den Drop wie einen Finder-Drop behandeln.
    var draggingSource: Any? { nil }

    var draggingSequenceNumber: Int { sequence }

    var draggingFormation: NSDraggingFormation = .default

    var animatesToDestination: Bool = false

    var numberOfValidItemsForDrop: Int = 1

    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func resetSpringLoading() {}

    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stop = ObjCBool(false)
        for (index, url) in fileURLs.enumerated() {
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.draggingFrame = NSRect(origin: location, size: NSSize(width: 1, height: 1))
            block(item, index, &stop)
            if stop.boolValue { break }
        }
    }

    // MARK: - Deprecated, aber weiterhin Teil des Protokolls
    //
    // Nur `namesOfPromisedFilesDropped(atDestination:)` ganz unten ist
    // tatsächlich eine Kategorie auf `NSObject`
    // (`NSObject(NSDraggingInfoAdditionsDeprecated)` in den AppKit-Headern)
    // und braucht deshalb `override`. Die folgenden drei sind reine
    // `NSDraggingInfo`-Protokollanforderungen ohne NSObject-Fallback – hier
    // OHNE `override`.

    var draggedImageLocation: NSPoint { location }

    var draggedImage: NSImage? { nil }

    func slideDraggedImage(to screenPoint: NSPoint) {}

    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
}
