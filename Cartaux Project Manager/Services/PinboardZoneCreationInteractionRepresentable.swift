//
//  PinboardZoneCreationInteractionRepresentable.swift
//  Cartaux Project Manager
//


//
//  PinboardZoneCreationInteractionView.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

// MARK: - Pinboard Zone Creation (Rechteck-Ziehen im Erstellungsmodus)

/// NEU (Zonen-Feature, Feature-Plan Abschnitt 5/5b, Schritt 5): Die
/// eigentliche "zweite Hälfte" des Zonen-Erstellungsflusses – NACHDEM ein
/// Web-Link oder eine Projekt-Referenz auf die Pinnwand fallengelassen
/// wurde (siehe `PinboardDropInteractionRepresentable.onBeginZoneCreation`)
/// und der Erstellungsmodus damit aktiv ist, definiert der Nutzer das
/// Rechteck der neuen Zone über eine GANZ NORMALE, separate Maus-Geste:
/// drücken (erste Ecke), bei gehaltener Taste ziehen (Live-Vorschau),
/// loslassen (gegenüberliegende Ecke, committet).
///
/// BEWUSST eine eigene, separate NSView statt eine Erweiterung von
/// `PinboardDropInteractionRepresentable` – dort geht es um das
/// `NSDraggingDestination`-Protokoll (reagiert auf einen laufenden,
/// EXTERNEN Drag, z.B. aus Safari), hier dagegen um ganz normale
/// `mouseDown`/`mouseDragged`/`mouseUp`-Events EINES NEUEN, separaten
/// Klicks INNERHALB des Fensters.
///
/// BUGFIX (Rechteck ziehen tat nichts, Overlay blieb bis Escape hängen):
/// Diese View MUSS per `.overlay(...)` eingehängt werden, NICHT per
/// `.background(...)` (ursprünglich hier fälschlich so implementiert,
/// vermutlich in Analogie zu `PinboardDropInteractionRepresentable`, wo
/// `.background` aber aus einem anderen Grund funktioniert, siehe unten).
/// Grund: `ClientPinboardView.body` hängt diese View über
/// `pinboardZoneCreationInteraction(...)` an den KOMPLETTEN Canvas-ZStack
/// an (Hintergrund, Bilder, Texte, Zonen, UND das SwiftUI-gerenderte
/// `PinboardZoneOverlayView` selbst mit Verdunkelung/Raster/Hinweistext).
/// `.background(...)` platziert eine NSView HINTER diesem gesamten
/// SwiftUI-Inhalt – insbesondere HINTER `ClientPinboardView.backgroundView`,
/// das per `.contentShape(Rectangle()).onTapGesture { endTextEditingIfNeeded() }`
/// die komplette Canvas-Fläche als eigenes SwiftUI-Klickziel beansprucht.
/// SwiftUIs Hit-Testing bevorzugt dabei durchgehend den eigenen,
/// hit-testbaren View-Baum VOR einer per `.background` angehängten
/// AppKit-NSView – ein `mouseDown` an praktisch jeder Stelle des Canvas
/// wurde deshalb von `backgroundView`s Tap-Geste "verschluckt", BEVOR es
/// diese View überhaupt erreichte (kein tatsächlicher Tap musste dafür
/// feuern – reines SwiftUI-Hit-Testing genügt, um die Zustellung an eine
/// dahinterliegende `.background`-NSView zu verhindern). Betrifft NUR
/// normale Maus-Events (`mouseDown`/`mouseDragged`/`mouseUp`) – NICHT
/// `NSDraggingDestination` (siehe `PinboardDropInteractionRepresentable`):
/// externe Drag-Sessions werden vom `NSWindow` unabhängig vom SwiftUI-
/// Hit-Testing direkt an die registrierte `NSDraggingDestination`-View
/// geroutet, weshalb das Zonen-Erstellungs-OVERLAY trotz dieses Bugs schon
/// zuverlässig erschien – nur das anschließende Rechteck-Ziehen (reine
/// Maus-Events) nicht.
///
/// `.overlay(...)` platziert diese (bewusst transparente, siehe
/// `makeNSView` unten) NSView dagegen VOR dem kompletten SwiftUI-Inhalt –
/// sie bekommt Maus-Events dadurch garantiert zuerst, blockiert aber
/// selbst nichts optisch (kein eigenes Zeichnen, nur Event-Erfassung),
/// die darunterliegende Verdunkelung/Raster/Vorschau bleibt normal
/// sichtbar. Gleiches Prinzip wie bei `PinboardTextInteractionView`/
/// `PinboardImageInteractionView`, die ihre jeweilige Interaktions-NSView
/// ebenfalls per `.overlay(...)` (nicht `.background`) einhängen – siehe
/// dortige Kommentare.
///
/// Wird NUR gemountet, solange sich die Pinnwand im Erstellungsmodus
/// befindet (`ClientPinboardView.zoneCreationState != nil`) – siehe
/// `pinboardZoneCreationInteraction(isActive:...)` unten, analog dazu, wie
/// `PinboardTextInteractionView` komplett entfernt wird, wenn
/// `isEditing == true` ist.
extension View {
    /// `canvasPointConverter` rechnet einen rohen, view-lokalen (top-down)
    /// Punkt dieser NSView 1:1 in den festen Pinnwand-Koordinatenraum
    /// (`Pinboard.canvasSize`) um – exakt dieselbe Umrechnung, die
    /// `ClientPinboardView.canvasPoint(fromViewPoint:scale:viewportSize:)`
    /// bereits für Bild-Drops und "Text einfügen" verwendet, hier nur als
    /// Closure durchgereicht, damit diese View selbst nichts über `scale`/
    /// `viewportSize` wissen muss.
    @ViewBuilder
    func pinboardZoneCreationInteraction(
        isActive: Bool,
        canvasPointConverter: @escaping (CGPoint) -> CGPoint,
        onRectChanged: @escaping (CGRect?) -> Void,
        onRectCommitted: @escaping (CGRect) -> Void
    ) -> some View {
        if isActive {
            // BUGFIX: `.overlay` statt `.background` – siehe ausführlicher
            // Kommentar oben an dieser Datei.
            self.overlay {
                PinboardZoneCreationInteractionRepresentable(
                    canvasPointConverter: canvasPointConverter,
                    onRectChanged: onRectChanged,
                    onRectCommitted: onRectCommitted
                )
            }
        } else {
            self
        }
    }
}

private struct PinboardZoneCreationInteractionRepresentable: NSViewRepresentable {
    let canvasPointConverter: (CGPoint) -> CGPoint
    let onRectChanged: (CGRect?) -> Void
    let onRectCommitted: (CGRect) -> Void

    func makeNSView(context: Context) -> PinboardZoneCreationInteractionNSView {
        let view = PinboardZoneCreationInteractionNSView()
        // Gleicher Bugfix wie in den übrigen Pinnwand-Interaktions-Views:
        // ohne diese beiden Zeilen bekommt die View eine undurchsichtig
        // weiße Layer-Hintergrundfarbe.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinboardZoneCreationInteractionNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinboardZoneCreationInteractionNSView) {
        view.canvasPointConverter = canvasPointConverter
        view.onRectChanged = onRectChanged
        view.onRectCommitted = onRectCommitted
    }
}

private final class PinboardZoneCreationInteractionNSView: NSView {
    var canvasPointConverter: ((CGPoint) -> CGPoint)?
    var onRectChanged: ((CGRect?) -> Void)?
    var onRectCommitted: ((CGRect) -> Void)?

    /// Erste, per `mouseDown` fixierte Ecke – bereits im Canvas-
    /// Koordinatenraum (NICHT view-lokal), damit `mouseDragged` sie nicht
    /// bei jedem Event erneut umrechnen muss.
    private var startCanvasPoint: CGPoint?

    // Mindestbewegung (in view-lokalen/Fenster-Pixeln, VOR der
    // Canvas-Umrechnung), bevor eine Bewegung überhaupt als Rechteck-Ziehen
    // gilt – identisches Prinzip wie `dragThreshold` in
    // `PinboardTextInteractionView`/`PinboardZoneResizeHandle`: ein reiner
    // Klick ohne nennenswerte Bewegung soll keine (Mini-)Zone anlegen.
    private let minimumCommitSize: CGFloat = 4

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        startCanvasPoint = canvasPoint(for: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startCanvasPoint, let current = canvasPoint(for: event) else { return }
        onRectChanged?(rect(from: start, to: current))
    }

    override func mouseUp(with event: NSEvent) {
        defer { startCanvasPoint = nil }
        guard let start = startCanvasPoint, let current = canvasPoint(for: event) else { return }

        // Live-Vorschau in jedem Fall beenden, auch wenn das Rechteck
        // gleich als "zu klein" verworfen wird (siehe unten) – sonst
        // bliebe eine winzige Vorschau am zuletzt gemeldeten Punkt
        // hängen, bis der Nutzer erneut zieht.
        onRectChanged?(nil)

        let finalRect = rect(from: start, to: current)
        // NEU: Ein Klick (praktisch keine Bewegung) committet bewusst
        // NICHT sofort eine Mini-Zone – der Erstellungsmodus bleibt
        // stattdessen aktiv, der Nutzer kann direkt erneut ziehen. Ein
        // tatsächlicher Abbruch des Erstellungsmodus passiert nur explizit
        // über Escape (siehe `ClientPinboardView`), nicht implizit durch
        // einen "verunglückten" Klick.
        guard finalRect.width >= minimumCommitSize, finalRect.height >= minimumCommitSize else { return }

        onRectCommitted?(finalRect)
    }

    // MARK: - Helpers

    private func canvasPoint(for event: NSEvent) -> CGPoint? {
        // NSView-Koordinaten haben ihren Ursprung unten links (y wächst
        // nach oben) – auf top-down spiegeln, exakt wie überall sonst auf
        // der Pinnwand (siehe z.B. `PinboardCanvasInteractionView.
        // rightMouseDown`), BEVOR die Umrechnung in den Canvas-
        // Koordinatenraum (`canvasPointConverter`) erfolgt – dieselbe
        // Reihenfolge wie bei der bestehenden Drop-Positions-Umrechnung
        // (`ClientPinboardView.canvasPoint(fromViewPoint:)` erwartet
        // ebenfalls einen bereits top-down gespiegelten Punkt).
        let rawLocalPoint = convert(event.locationInWindow, from: nil)
        let topDownPoint = CGPoint(x: rawLocalPoint.x, y: bounds.height - rawLocalPoint.y)
        return canvasPointConverter?(topDownPoint)
    }

    private func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }
}
