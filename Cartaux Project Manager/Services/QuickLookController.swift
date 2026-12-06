//
//  QuickLookController.swift
//  Cartaux Project Manager
//


import AppKit
import Quartz
import SwiftUI

/// Vorschau der ausgewählten Datei im SYSTEM-Vorschaufenster – also
/// demselben Fenster, das der Finder auf die Leertaste zeigt.
///
/// GEÄNDERT (2026-09-30): Der Controller dient jetzt ZWEI Aufrufern – der
/// Medien-Bibliothek und dem Projekt-Raster. Beide wollen dasselbe Fenster
/// (es ist prozessweit EINES) und dieselbe Bewegungen: Es wächst aus der
/// Kachel auf, zu der es gehört (siehe `sourceFrameOnScreenFor`).
///
/// WARUM DAS SYSTEM-FENSTER UND NICHT EINE EIGENE ANSICHT: `QLPreviewPanel`
/// bringt von Haus aus mit, was man von einer Vorschau erwartet – Größe und
/// Position werden gemerkt, es gibt Zoom, Drehen, „Öffnen mit\", die
/// Vollbild-Pfeile, und es lässt sich bei mehreren Dateien durchblättern.
/// Eine eigene Ansicht wäre in allem schlechter und würde bei jedem
/// Dateityp, den wir nicht selbst darstellen können (PDF, PSD, Audio …),
/// passen müssen.
///
/// EIN Controller für die ganze App (`.shared`): Das Vorschaufenster ist
/// ebenfalls prozessweit EINES – zwei Controller würden sich gegenseitig
/// überschreiben.
///
/// WICHTIG (Security-Scope): Der Media Ordner liegt außerhalb der Sandbox.
/// Solange die Vorschau sichtbar ist, wird der Scope seines Bookmarks offen
/// gehalten und danach wieder geschlossen – dieselbe Regel wie überall sonst
/// im Projekt. Geschlossen wird ausschließlich, was hier auch geöffnet wurde
/// (siehe `endSecurityScope`).
@MainActor
final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    static let shared = QuickLookController()

    private override init() { super.init() }

    /// Die gerade gezeigte Datei – `nil`, wenn keine Vorschau offen ist.
    private var previewURL: URL?
    /// Der offen gehaltene Scope, falls das Öffnen gelungen ist.
    private var grantedScopeURL: URL?
    /// Das Rechteck, aus dem die Vorschau aufwachsen soll – in
    /// BILDSCHIRM-Koordinaten, wie AppKit sie liefert (siehe
    /// `TileScreenFrameProbe`).
    ///
    /// ⚠️ WARUM BILDSCHIRM-KOORDINATEN VON APPKit UND NICHT AUS SWIFTS
    /// KOORDINATENRÄUMEN: SwiftUI hat mehrere (`.local`, `.global`, …), und
    /// welche davon welchen Nullpunkt hat, muss man raten. Die erste Fassung
    /// hat hier geraten und daneben gelegen: Das Bild wuchs am RECHTEN
    /// FENSTERRAND auf, statt an der Kachel. `NSView.convert(_:to: nil)` und
    /// `NSWindow.convertToScreen(_:)` rechnen dagegen exakt – deshalb meldet
    /// die Kachel ihr Rechteck selbst, schon fertig umgerechnet.
    private var sourceFrameOnScreen: NSRect?

    // MARK: - Steuerung

    /// Schaltet die Vorschau um: Ist sie schon für GENAU diese Datei offen,
    /// wird sie geschlossen – die Leertaste wirkt also wie ein Schalter, wie
    /// im Finder. Für eine andere Datei wird sie neu befüllt.
    ///
    /// `sourceFrameOnScreen` ist die Kachel der Datei – in BILDSCHIRM-
    /// Koordinaten (siehe `TileScreenFrameProbe`). Wird sie mitgegeben, wächst
    /// das Vorschaufenster daraus auf – siehe `sourceFrameOnScreenFor` unten.
    ///
    /// `scopeURL` ist der Ordner, dessen Zugriffsrecht offen gehalten werden
    /// muss (Medien-Ordner bzw. Overall Folder).
    func toggle(_ url: URL, sourceFrameOnScreen: NSRect? = nil, scopeURL: URL? = nil) {
        guard let panel = QLPreviewPanel.shared() else { return }

        if panel.isVisible, previewURL == url {
            panel.orderOut(nil)
            endSecurityScope()
            return
        }

        show(url, sourceFrameOnScreen: sourceFrameOnScreen, scopeURL: scopeURL)
    }

    /// Zeigt die Vorschau – ohne Umschalten. Für Aufrufer, die schon wissen,
    /// dass sie öffnen wollen (und das Schließen selbst regeln, siehe die
    /// `quickLookURL`-Logik in `ProjectDetailView`).
    func show(_ url: URL, sourceFrameOnScreen: NSRect? = nil, scopeURL: URL? = nil) {
        guard let panel = QLPreviewPanel.shared() else { return }

        previewURL = url
        self.sourceFrameOnScreen = sourceFrameOnScreen
        beginSecurityScope(scopeURL)

        // `dataSource`/`delegate` ausdrücklich setzen: Im Finder übernimmt
        // das die jeweilige Anwendung über die Responder-Kette
        // (`acceptsPreviewPanelControl`), hier gibt es dafür keine passende
        // Stelle in der SwiftUI-Hierarchie – die direkte Zuordnung ist der
        // dokumentierte Weg und funktioniert unabhängig davon.
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = 0
        // (überholt – die Reihenfolge wurde nachgemessen, siehe NACHTRAG
        // unten; die Wartezeit steckt NICHT im Befüllen.)
        //
        // `reloadData` muss auf den Vorschau-Dienst warten – das ist der Teil,
        // der sich wie eine Verzögerung anfühlt. Kommt das Fenster erst danach,
        // steht die Oberfläche so lange still und die Vorschau „ploppt" dann
        // auf einen Schlag da. Andersherum ist das Fenster sofort zu sehen und
        // füllt sich, während es schon aufwächst – der Moment, in dem man
        // wartet, ist damit vom Aufwachsen überdeckt statt davor.
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Schließt die Vorschau, falls sie offen ist. Wird beim Verlassen des
    /// Medien-Tabs gerufen.
    func close() {
        QLPreviewPanel.shared()?.orderOut(nil)
        endSecurityScope()
    }

    // MARK: - QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewURL as NSURL?
    }

    // MARK: - QLPreviewPanelDelegate

    /// ⚠️ HIER ENTSTEHT DIE „WÄCHST AUS DER DATEI"-BEWEGUNG.
    ///
    /// Das Vorschaufenster fragt über diese Meldung, von WELCHER Stelle auf
    /// dem Bildschirm es aufwachsen soll – und führt die Bewegung dann selbst
    /// aus: Genau die, die man vom Finder kennt (das Fenster zieht sich aus
    /// dem Rechteck der Datei auf seine endgültige Größe auf). Ohne diese
    /// Angabe (oder mit `NSZeroRect`) erscheint es einfach so wie ein
    /// Fremdfenster – das war bisher der Unterschied zum Finder.
    ///
    /// Die Bewegung ist nicht nur Kosmetik: Sie überbrückt den Moment, in dem
    /// QuickLook die Vorschau noch rendert. Die Datei „kommt schon heraus",
    /// während drinnen noch gearbeitet wird – dadurch fühlt sich das Öffnen
    /// schneller an, obwohl die eigentliche Arbeit dieselbe ist. Genau so
    /// macht es der Finder auch.
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        sourceFrameOnScreen ?? .zero
    }

    /// Leertaste und Esc schließen die Vorschau wieder – das erwartet man von
    /// einem Vorschaufenster, und ohne diese Meldung würde die Leertaste im
    /// Panel nichts tun (das Fenster bekommt die Taste ja selbst ab).
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        let closesWithSpace = event.charactersIgnoringModifiers == " "
        let closesWithEscape = event.keyCode == 53
        guard closesWithSpace || closesWithEscape else { return false }

        panel.orderOut(nil)
        endSecurityScope()
        return true
    }

    // MARK: - Security-Scope

    private func beginSecurityScope(_ url: URL?) {
        endSecurityScope()
        // Ohne Angabe wird der Medien-Ordner genommen – so bleibt der Aufruf
        // für die Medien-Bibliothek unverändert kurz.
        guard let url = url ?? BookmarkService.shared.mediaFolderURL,
              url.startAccessingSecurityScopedResource() else { return }
        grantedScopeURL = url
    }

    private func endSecurityScope() {
        grantedScopeURL?.stopAccessingSecurityScopedResource()
        grantedScopeURL = nil
    }
}

// MARK: - Kachel-Rechtecke

/// Sammelt die Rechtecke der Kacheln, aus denen die Vorschau aufwachsen soll.
///
/// ⚠️ WARUM NICHT ALS `@State`-Wörterbuch: Die Kacheln melden ihre Rechtecke
/// beim Erscheinen UND bei jeder Größenänderung. Ein beobachtetes Wörterbuch
/// würde damit bei jedem Scrollen und bei jedem Fensterbreiten-Schritt die
/// gesamte (sehr große) Projektansicht neu zeichnen. Dieses Objekt wird NICHT
/// beobachtet: Seine Werte werden nur beim Öffnen der Vorschau gelesen und nie
/// gezeichnet.
@MainActor
final class TileFrameStore {

    private var frames: [UUID: NSRect] = [:]

    func set(_ rect: NSRect, for id: UUID) { frames[id] = rect }

    func rect(for id: UUID) -> NSRect? { frames[id] }
}

/// Meldet das Rechteck einer Kachel in BILDSCHIRM-Koordinaten.
///
/// ⚠️ WARUM ALS ECHTE `NSView` UND NICHT ÜBER `GeometryReader`: SwiftUI hat
/// mehrere Koordinatenräume, und welcher davon welchen Nullpunkt hat, muss man
/// raten – die erste Fassung hat geraten und daneben gelegen (das Bild wuchs
/// am rechten Fensterrand auf). AppKit weiß es dagegen genau:
/// `convert(bounds, to: nil)` liefert Fensterkoordinaten, `convertToScreen`
/// daraus Bildschirmkoordinaten.
///
/// Dass die Ansicht zusätzlich beim SCROLLEN neu meldet, kommt obendrauf: Die
/// Lage im Fenster ändert sich beim Scrollen, die Größe der Kachel nicht – mit
/// einem `GeometryReader` wäre der Wert nach dem ersten Melden also so lange
/// veraltet, bis sich die Größe ändert.
struct TileScreenFrameProbe: NSViewRepresentable {

    let onFrame: (NSRect?) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onFrame = onFrame
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onFrame = onFrame
        view.report()
    }

    final class ProbeView: NSView {

        var onFrame: ((NSRect?) -> Void)?
        private var scrollObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeScrolling()
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        /// Diese Ansicht liegt über einer Kachel und darf nie ein Mausereignis
        /// an sich ziehen.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Beim Scrollen wandert die Kachel im Fenster, ohne dass sie neu
        /// gesetzt wird – deshalb wird das Scrollen eigens beobachtet.
        private func observeScrolling() {
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
                self.scrollObserver = nil
            }

            guard let clipView = enclosingScrollView?.contentView else { return }
            clipView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                self?.report()
            }
        }

        func report() {
            guard let window, bounds.width > 1, bounds.height > 1 else {
                onFrame?(nil)
                return
            }
            onFrame?(window.convertToScreen(convert(bounds, to: nil)))
        }
    }
}

extension View {
    /// NEU (Performance, 2026-10-11): Hängt den Rechteck-Melder
    /// (`TileScreenFrameProbe`) NUR dann an, wenn `active` – und kapselt
    /// gleich den `nil`-Fall.
    ///
    /// WARUM ALS EIGENER MODIFIER: Der Melder wird in großen Kachel-Views
    /// eingehängt (Projekt-Assets, Medien-Raster). Ein ausgeschriebenes
    /// `if` samt `guard let` an der Aufrufstelle hat dort gereicht, um dem
    /// Swift-Type-Checker die Arbeit aus der Hand zu nehmen („unable to
    /// type-check this expression in reasonable time") – hier steht dieselbe
    /// Logik in einer eigenen, kleinen Funktion, und an der Aufrufstelle
    /// bleibt EINE Zeile.
    ///
    /// Der Melder ist ein echtes AppKit-`NSView` samt Scroll-Beobachtung;
    /// er wird nur für die Kacheln gebraucht, deren Rechteck die Vorschau
    /// beim Öffnen liest (`sourceFrameOnScreen:`) – vorher hing er an jeder
    /// sichtbaren Kachel.
    func screenFrameProbe(active: Bool, onFrame: @escaping (NSRect) -> Void) -> some View {
        background {
            if active {
                TileScreenFrameProbe { rect in
                    guard let rect else { return }
                    onFrame(rect)
                }
            }
        }
    }
}
