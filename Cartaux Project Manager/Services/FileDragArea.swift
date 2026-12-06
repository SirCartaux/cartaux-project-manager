//
//  FileDragArea.swift
//  Cartaux Project Manager
//
//  Ersetzt `FileDragPayload` (gelöscht).
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Warum es diese Datei überhaupt gibt
//
// BUGFIX „Premiere Pro nimmt Musik und Soundeffekte aus der Bibliothek nicht
// an" – und zwar der ZWEITE Anlauf. Der erste (`FileDragPayload`) hat den
// Inhalt des Drags umgebaut, aber die Ursache nicht getroffen. Ein
// Messprogramm (`/tmp/windowprobe/dragpayload2.swift`) hat den Unterschied
// dann sichtbar gemacht. Es hat beide Wege beschrieben und danach die
// Pasteboard danach befragt, welche Typen SOFORT Inhalt haben und welche nur
// angekündigt sind:
//
//   A) `NSItemProvider(object: url as NSURL)` – das ist der Weg, den
//      SwiftUIs `.onDrag` intern nimmt:
//        public.file-url    -> nur angekündigt (lazy)
//        public.url         -> nur angekündigt (lazy)
//
//   B) `NSURL` direkt als `pasteboardWriter` einer `NSDraggingItem` – der
//      ursprüngliche native Weg für Projekt-Assets:
//        public.file-url    -> Inhalt SOFORT
//
// DAS IST DIE URSACHE. Ein `NSItemProvider` ist ein Versprechen: Er MELDET
// an, welche Typen er liefern KANN, und erzeugt den Inhalt erst, wenn der
// Empfänger danach fragt (und dann asynchron). Der Finder versteht dieses
// Protokoll – er fragt nach und wartet. Die Adobe-Programme tun das nicht:
// Premiere Pro prüft beim Überfahren, ob zu den angebotenen Typen sofort
// etwas da ist, bekommt für `public.file-url` nichts, lehnt den Drop ab und
// zeigt das Verbotssymbol. Deshalb ging derselbe Drag in den Finder, aber
// nicht nach Premiere Pro – und deshalb half es auch nichts, zusätzliche
// Typen anzumelden: `registerDataRepresentation` ist ebenfalls lazy, alle
// Angaben bleiben „angekündigt".
//
// In SwiftUI gibt es keinen Weg, einen ECHTEN Pasteboard-Inhalt zu
// schreiben – `.onDrag`/`.draggable` arbeiten immer über einen Provider. Der
// Drag muss also von AppKit kommen. Diese Datei baut dafür genau die
// Mechanik nach, die im Programm für Projekt-Assets schon funktioniert:
// Die URL-Repräsentationen werden inzwischen über `NativeDragPayload`
// vollständig vorab geschrieben; `NativeDragPresentation` liefert für
// Bibliothek und Projekt-Assets dieselbe kompakte Vorschau.
//
// WAS DABEI NICHT PASSIEREN DURFTE: Die Zeilen der Bibliothek haben einen
// Abspiel-Knopf, ein Kontextmenü und einen direkt in der Zeile bearbeitbaren
// Titel. Die naheliegende Umsetzung – eine AppKit-Fläche als `.overlay`, die
// selbst die Maus-Ereignisse entgegennimmt (so macht es
// `MultiFileDragHelper`) – hätte all das verschluckt. Deshalb geht diese
// Umsetzung einen anderen Weg: Die AppKit-Fläche nimmt NIE ein
// Maus-Ereignis an, sie ist nur noch Ankerpunkt und Koordinatensystem. Auf
// das Ziehen wird von außen geschaut.

// MARK: - Die Drag-Quelle

/// Sagt AppKit, was mit der gezogenen Datei passieren darf. Wie beim Ziehen
/// aus dem Finder: KOPIEREN. Es wird nichts verschoben und nichts gelöscht.
final class FileDragSource: NSObject, NSDraggingSource {
    static let shared = FileDragSource()
    // Keep the originating view alive if a lazy list recycles it mid-drag.
    var activeAnchor: FileDragAnchorView?

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        NativeDragPresentation.configure(session)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        activeAnchor = nil
        NativeDragSessionGate.shared.finish()
        FileDragController.shared.resetPress()
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

// MARK: - Der Anker

/// Unsichtbare AppKit-Fläche hinter einer Zeile oder Kachel.
///
/// Sie tut zwei Dinge:
///  1. Sie gibt der Drag-Session ein Zuhause (eine `NSDraggingSession` kann
///     nur von einer View aus gestartet werden, die in einem Fenster hängt).
///  2. Sie liefert das Koordinatensystem, in dem der Mauszeiger beim
///     Loslassen der Drag-Fläche liegen muss (`bounds`).
///
/// Sie tut ausdrücklich NICHT: Maus-Ereignisse annehmen. `hitTest` gibt
/// immer `nil` zurück, die Fläche ist damit „durchsichtig für Klicks" – der
/// Abspiel-Knopf, das Kontextmenü und der bearbeitbare Titel in derselben
/// Zeile funktionieren unverändert.
final class FileDragAnchorView: NSView {

    /// Liefert die Datei, die gezogen werden soll – `nil`, wenn es gerade
    /// keine gibt (z.B. weil der Media Ordner nicht bekannt ist). Als
    /// Closure und nicht als Wert, weil die Zeile ihren Inhalt bei jedem
    /// Neuzeichnen neu setzt (siehe `updateNSView`).
    var fileURLProvider: () -> URL? = { nil }

    /// Wird gerufen, wenn das Ziehen WIRKLICH beginnt (nicht schon beim
    /// Drücken). Die Kachel im Medien-Tab wählt damit die angefasste Datei
    /// aus – vorher passierte das im `.onDrag`-Block, der hier entfällt.
    var onDragStart: () -> Void = {}

    /// Durchsichtig für alle Maus-Ereignisse – siehe Typ-Kommentar.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// NEU: Ob diese Fläche den übergebenen Punkt (im eigenen
    /// Koordinatensystem) beanspruchen darf.
    ///
    /// `visibleRect` statt `bounds` ist hier wichtig: Zeilen, die aus der
    /// Liste herausgescrollt sind, hängen weiterhin im View-Baum und haben
    /// weiterhin eine gültige `bounds`. `visibleRect` ist der Teil, der
    /// wirklich sichtbar (also nicht vom Scrollbereich beschnitten) ist –
    /// nur dort darf ein Druck ein Ziehen auslösen.
    func covers(_ pointInOwnCoordinates: NSPoint) -> Bool {
        // With clipsToBounds == false, AppKit's visibleRect can extend
        // beyond this row. Intersect both rectangles so neighbouring rows
        // never compete for the same press in the unordered weak registry.
        !isHiddenOrHasHiddenAncestor && bounds.intersection(visibleRect).contains(pointInOwnCoordinates)
    }

    /// Startet die eigentliche Drag-Session mit der Datei-URL als echtem
    /// Pasteboard-Inhalt.
    @discardableResult
    func startDragSession(fileURL: URL, event: NSEvent) -> Bool {
        guard window != nil, fileURL.isFileURL,
              FileManager.default.fileExists(atPath: fileURL.path),
              NativeDragSessionGate.shared.claim() else { return false }
        // Materialize every pasteboard type before AppKit hands the drag to
        // another process. No deferred NSURL writer or file promise is needed.
        let point = convert(event.locationInWindow, from: nil)
        let draggingItem = NativeDragPresentation.item(for: fileURL, at: point)
        FileDragSource.shared.activeAnchor = self
        beginDraggingSession(with: [draggingItem], event: event, source: FileDragSource.shared)
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            FileDragController.shared.unregister(self)
        } else {
            FileDragController.shared.register(self)
        }
    }
}

// MARK: - VORÜBERGEHENDE DIAGNOSE

/// ⚠️ TEMPORÄR (Diagnose, 2026-09-29):
/// Schreibt Mausdruck, Ziehbewegungen, die dabei gefundenen Flächen und
/// (seit dem Download-Wächter) auch die Download-Ereignisse in eine
/// Protokolldatei.
///
/// WOZU: Fehler rund um Maus und Dateisystem lassen sich ohne Maus nicht
/// nachstellen (eine Simulation würde dem Nutzer den Zeiger stehlen). Das
/// Protokoll liefert stattdessen harte Fakten.
///
/// WO DIE DATEI LIEGT: `FileManager.default.temporaryDirectory` – in der
/// Sandbox ist das `~/Library/Containers/Laise-Moat.Cartaux-Project-Manager/
/// Data/tmp/cartaux-debug.log`. Sie wird bei jedem Programmstart neu
/// angefangen, damit sie nicht über mehrere Sitzungen zusammenwächst.
///
/// ENTFERNEN, sobald beide Baustellen bestätigt sind: alle Aufrufe von
/// `FileDragTrace.write(...)` und dieser Typ.
enum FileDragTrace {

    static let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("cartaux-debug.log")

    private static var handle: FileHandle?

    /// Kurzform für einen Punkt/ein Rechteck in einer Protokollzeile.
    static func point(_ p: NSPoint) -> String {
        String(format: "(%.0f|%.0f)", p.x, p.y)
    }

    static func rect(_ r: NSRect) -> String {
        String(format: "(%.0f|%.0f %.0fx%.0f)", r.origin.x, r.origin.y, r.width, r.height)
    }

    static func write(_ line: String) {
        if handle == nil {
            try? FileManager.default.removeItem(at: fileURL)
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            handle = try? FileHandle(forWritingTo: fileURL)
        }
        guard let data = (line + "\n").data(using: .utf8) else { return }
        try? handle?.write(contentsOf: data)
    }
}

// MARK: - Den Mausdruck beanspruchen

/// Beansprucht den Mausdruck in DIESEM Bereich, ohne dabei etwas zu tun.
///
/// ⚠️ DAS IST DER SCHLÜSSEL DES GANZEN DRAG-MECHANISMUS – und die Stelle, an
/// der zwei frühere Anläufe gescheitert sind. Die Messung (Protokoll vom
/// 2026-09-30) hat beide Richtungen belegt:
///
///  * **Zu wenig beansprucht:** Ein Bereich ohne eigene Geste fällt an die
///    AppKit-Ansichten darunter durch – hier an die Zeilenverfolgung der
///    `List` (ein `NSTableView`). Die beginnt beim Drücken eine eiggene,
///    innere Ereignisschleife und holt sich die Zieh-Ereignisse direkt aus
///    der Warteschlange, an der Verteilung vorbei. Der Beobachter bekommt
///    den Druck noch mit, das Ziehen aber nie → es passiert nichts.
///  * **ZU VIEL beansprucht:** Liegt die Geste auf der GANZEN Zeile, dann
///    streitet sie sich mit der KLICK-Geste der Waveform (die zum Springen
///    im Track dient). Zwei konkurrierende Gesten lassen SwiftUI die Maus
///    verfolgen, BIS die Sache entschieden ist – und in dieser Verfolgung
///    verschwinden die Zieh-Ereignisse wieder. Ergebnis: Der Drag lief am
///    Titel, aber nicht mehr über der Waveform – genau andersherum als
///    vorher.
///
/// **Die Lösung ist deshalb: den Druck nur dort beanspruchen, wo es noch
/// keine Geste gibt.** Im Musik-Zeile sind das die Titelspalte und die
/// Dauer-Anzeige. Waveform (eigene Klick-Geste), Abspiel-Knopf (ein Knopf)
/// und der leere Rand dazwischen sind bereits versorgt und bleiben
/// unangetastet – dort entsteht damit auch kein Streit.
///
/// Warum die Geste leer sein darf: Sie tut sichtbar nichts (ein Klick auf
/// die Titelspalte tat vorher schon nichts), aber sie gibt den Druck in die
/// SwiftUI-Verteilung, und nur dort laufen die Ereignisse normal.
struct FileDragPressClaimModifier: ViewModifier {

    /// NEU (Auswahl in der Bibliothek, 2026-09-30): Was ein Klick auf diese
    /// Fläche tun soll. Ohne Callback tut die Geste sichtbar nichts – genau
    /// wie vorher. Sie ist trotzdem nötig, siehe unten.
    var onClick: (() -> Void)? = nil

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { onClick?() }
    }
}

extension View {
    /// Siehe `FileDragPressClaimModifier` – nur in Bereichen benutzen, die
    /// noch KEINE eigene Geste haben (sonst entsteht der Gesten-Streit, der
    /// die Zieh-Ereignisse verschwinden lässt).
    func claimsMousePressForFileDrag() -> some View {
        modifier(FileDragPressClaimModifier())
    }

    /// NEU (Auswahl in der Bibliothek, 2026-09-30): dieselbe Beanspruchung,
    /// meldet aber den Klick.
    ///
    /// ⚠️ WARUM DAS NÖTIG IST: Eine Geste gewinnt gegen die Geste der
    /// übergeordneten View. Die Zeile in `SoundfileRowView` kann deshalb
    /// keine eigene Tap-Geste für die Auswahl benutzen – der Klick kommt dort
    /// gar nicht an, weil die Titel-Spalte den Druck mit ihrer leeren Geste
    /// beansprucht. Der Klick wird also HIER gemeldet, wo er tatsächlich
    /// ankommt.
    func claimsMousePressForFileDrag(onClick: @escaping () -> Void) -> some View {
        modifier(FileDragPressClaimModifier(onClick: onClick))
    }
}

// MARK: - Die Drag-Steuerung

/// Beobachtet die Maus im gesamten Programm und startet die Drag-Session
/// für die Fläche, auf der gedrückt wurde.
///
/// WARUM EIN ZENTRALER BEOBACHTER und nicht eine Ereignis-Behandlung in der
/// Fläche selbst: siehe `FileDragAnchorView.hitTest`. Eine Fläche, die
/// Maus-Ereignisse entgegennimmt, verschluckt sie – und mit ihnen den
/// Abspiel-Knopf, das Kontextmenü und den bearbeitbaren Titel. Ein
/// Beobachter, der die Ereignisse NUR ANSIEHT und unverändert weiterreicht,
/// kann dagegen nichts kaputtmachen. Dass er programmweit lauscht, ist
/// unkritisch: Er wird erst eingehängt, wenn die Bibliothek eine Zeile
/// anlegt, er rechnet pro Ereignis nur einen Punktvergleich, und er gibt
/// jedes Ereignis unverändert zurück.
final class FileDragController {

    static let shared = FileDragController()

    /// Schwache Registrierung: Verschwindet eine Zeile, räumt sie sich hier
    /// von selbst auf – es kann also nichts veralten.
    private let anchors = NSHashTable<FileDragAnchorView>.weakObjects()
    private var monitor: Any?

    /// Die Fläche, auf der zuletzt gedrückt wurde (nicht: überfahren wurde!).
    /// Ohne das würde jede Bewegung über einer Zeile ein Ziehen auslösen.
    private weak var pressedAnchor: FileDragAnchorView?
    private var pressLocationInWindow: NSPoint?
    /// Verhindert, dass eine einzige Ziehbewegung mehrere Sessions startet.
    private var didStartDrag = false
    private let observesEvents: Bool
    private let startSession: (FileDragAnchorView, URL, NSEvent) -> Bool

    init(observesEvents: Bool = true,
         startSession: @escaping (FileDragAnchorView, URL, NSEvent) -> Bool = {
             $0.startDragSession(fileURL: $1, event: $2)
         }) {
        self.observesEvents = observesEvents
        self.startSession = startSession
    }

    func resetPress() {
        pressedAnchor = nil
        pressLocationInWindow = nil
        didStartDrag = false
    }

    /// Die Strecke (in Punkten), die die Maus zurücklegen muss, damit aus
    /// einem Druck ein Ziehen wird. Genau wie in `MultiFileDragHelper` –
    /// ohne diese Schwelle würde schon ein leichtes Wackeln beim Klicken
    /// einen Drag starten und den Klick verschlucken.
    private static let dragThreshold: CGFloat = 3

    func register(_ anchor: FileDragAnchorView) {
        anchors.add(anchor)
        if observesEvents { installMonitorIfNeeded() }
    }

    func unregister(_ anchor: FileDragAnchorView) {
        anchors.remove(anchor)
        if pressedAnchor === anchor {
            pressedAnchor = nil
            pressLocationInWindow = nil
        }
        // Der Beobachter bleibt eingehängt, auch wenn gerade keine Zeile
        // sichtbar ist: Er kostet nichts und muss sonst bei jedem
        // Hereinscrollen wieder neu gesetzt werden.
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { event in
            self.handle(event)
        }
    }

    /// Observes presses and consumes the event which starts a native drag.
    @discardableResult
    func handle(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            didStartDrag = false
            pressLocationInWindow = event.locationInWindow
            pressedAnchor = anchor(under: event)

        case .leftMouseUp:
            resetPress()

        case .leftMouseDragged:
            guard !didStartDrag, !NativeDragSessionGate.shared.isActive else { return event }

            // A drag belongs to the original mouse press, even after the
            // pointer leaves the row or crosses another tile. Never infer a
            // source from an unrelated drag that started elsewhere.
            guard let anchor = pressedAnchor,
                  let start = pressLocationInWindow,
                  let window = anchor.window,
                  event.window === window,
                  !anchor.isHiddenOrHasHiddenAncestor else { return event }

            let dx = event.locationInWindow.x - start.x
            let dy = event.locationInWindow.y - start.y
            guard (dx * dx + dy * dy) >= Self.dragThreshold * Self.dragThreshold else {
                return event
            }

            guard let fileURL = anchor.fileURLProvider() else {
                FileDragTrace.write("ABBRUCH: keine Datei-URL")
                return event
            }

            didStartDrag = true
            FileDragTrace.write(
                "SESSION datei=\(fileURL.lastPathComponent)"
                + " flaeche=\(FileDragTrace.rect(anchor.convert(anchor.bounds, to: nil)))"
            )
            guard startSession(anchor, fileURL, event) else {
                resetPress()
                return event
            }
            // Selection can rebuild the SwiftUI row. Start the native
            // session before invoking callbacks that may detach its view.
            anchor.onDragStart()
            // AppKit now owns this gesture. Do not also deliver the drag
            // to SwiftUI's click/seek recognizers underneath the anchor.
            return nil

        default:
            break
        }

        return event
    }

    /// Welche Fläche liegt unter dem Mauszeiger?
    ///
    /// Bewusst über einen Punktvergleich statt über `hitTest`: Die Flächen
    /// sind absichtlich klick-durchlässig (siehe `FileDragAnchorView`), sie
    /// würden sich also selbst nie finden.
    private func anchor(under event: NSEvent) -> FileDragAnchorView? {
        guard let window = event.window else { return nil }

        // AUSNAHME-INLINE-UMBENENNEN: In einer Bibliotheks-Zeile lässt sich
        // der Titel direkt bearbeiten (siehe `InlineRenameText`). Dort ist
        // das Ziehen mit gedrückter Maustaste eine TEXTMARKIERUNG und darf
        // auf keinen Fall eine Datei ziehen. Ein bearbeitbares Textfeld
        // arbeitet intern mit einem „Field Editor" (`NSTextView`), der als
        // eigene View über dem Feld liegt – liegt der Druck darin, ist diese
        // Zeile gemeint und nicht der Drag.
        //
        // Die Prüfung ist absichtlich eng (Field Editor UND Punkt darin):
        // Wird gerade irgendwo im Fenster ein Text bearbeitet, sollen Drags
        // aus der Bibliothek weiterhin funktionieren.
        if let fieldEditor = window.firstResponder as? NSTextView,
           fieldEditor.isFieldEditor {
            let pointInEditor = fieldEditor.convert(event.locationInWindow, from: nil)
            if fieldEditor.bounds.contains(pointInEditor) { return nil }
        }

        // NEU (Dokumenten-Viewer): Liegt der Druck auf einem sichtbaren
        // Viewer, gehört die Geste dem Viewer. Der globale Beobachter darf
        // dann KEINEN dahinterliegenden Asset-Drag starten – auch wenn die
        // Kachel im Asset-Raster an derselben Stelle liegt. Dieselbe
        // gemeinsame Zuständigkeitsprüfung fragt auch die Tastatur (X).
        if DocumentViewerInputRouter.shared.isPointOverViewer(
            window: window,
            pointInWindow: event.locationInWindow
        ) {
            return nil
        }

        for case let anchor as FileDragAnchorView in anchors.allObjects {
            guard anchor.window === window else { continue }
            // `from: nil` rechnet aus Fenster-Koordinaten um.
            let point = anchor.convert(event.locationInWindow, from: nil)
            if anchor.covers(point) { return anchor }
        }
        return nil
    }
}

// MARK: - SwiftUI-Anbindung

/// Hängt einen `FileDragAnchorView` hinter den Inhalt und macht ihn damit
/// ziehbar.
///
/// Verwendung als `.background` der Zeile/Kachel:
/// ```swift
/// .background(FileDragAnchor(fileURL: { draggedFileURL() }))
/// ```
/// Es ist bewusst KEIN eigener Container-Typ, der den Inhalt umschließt:
/// Als `.background` bleibt die Reihenfolge der übrigen Modifier – Hover,
/// Hover-Lift, Kontextmenü, Sheet – exakt so, wie sie war.
struct FileDragAnchor: NSViewRepresentable {
    /// Die Datei, die gezogen werden soll.
    let fileURL: () -> URL?
    /// Optional: Wird beim tatsächlichen Beginn eines Drags gerufen.
    var onDragStart: () -> Void = {}

    func makeNSView(context: Context) -> FileDragAnchorView {
        let view = FileDragAnchorView()
        view.fileURLProvider = fileURL
        view.onDragStart = onDragStart
        return view
    }

    func updateNSView(_ view: FileDragAnchorView, context: Context) {
        // Bei jedem Neuzeichnen neu gesetzt – die Closures der Zeile greifen
        // auf deren aktuellen Zustand zu (z.B. die gerade ausgewählte
        // Datei), und dieser ändert sich ohne Neubau der View.
        view.fileURLProvider = fileURL
        view.onDragStart = onDragStart
    }
}
