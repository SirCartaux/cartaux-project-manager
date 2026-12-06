import SwiftUI
import AppKit

// MARK: - Pinboard Image Interaction

/// NEU: Native macOS-Interaktion für ein einzelnes Pinnwand-Bild:
/// - Ziehen zum Verschieben (ersetzt die bisherige SwiftUI `DragGesture`
///   in ClientPinboardView.PinboardImageView)
/// - Scrollrad zum Drehen, Shift+Scrollrad zum Skalieren
/// - Rechtsklick-Kontextmenü zum Entfernen
///
/// Bewusst als EINE gemeinsame NSView statt mehrerer separater SwiftUI-
/// Gesten nebeneinander: Eine AppKit-View, die eigene Mausereignisse
/// claimt, würde SwiftUI-Gesten im selben Bereich sonst blockieren –
/// dasselbe Muster/Problem wie beim Datei-Dragging in
/// MultiFileDragHelper.swift (AssetInteractionNSView).
extension View {
    func pinboardImageInteraction(
        scale: CGFloat,
        onMoveChanged: @escaping (CGSize) -> Void,
        onMoveEnded: @escaping (CGSize) -> Void,
        onRotate: @escaping (Double) -> Void,
        onScale: @escaping (Double) -> Void,
        onBringToFront: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        overlay {
            PinboardImageInteractionRepresentable(
                scale: scale,
                onMoveChanged: onMoveChanged,
                onMoveEnded: onMoveEnded,
                onRotate: onRotate,
                onScale: onScale,
                onBringToFront: onBringToFront,
                onDelete: onDelete
            )
        }
    }
}

private struct PinboardImageInteractionRepresentable: NSViewRepresentable {
    let scale: CGFloat
    let onMoveChanged: (CGSize) -> Void
    let onMoveEnded: (CGSize) -> Void
    let onRotate: (Double) -> Void
    let onScale: (Double) -> Void
    let onBringToFront: () -> Void
    let onDelete: () -> Void

    func makeNSView(context: Context) -> PinboardImageInteractionNSView {
        let view = PinboardImageInteractionNSView()
        // NEU (Bugfix): Ohne diese beiden Zeilen bekommt die View beim
        // Einbetten in die SwiftUI-Hierarchie automatisch eine eigene,
        // UNDURCHSICHTIG WEISSE Layer-Hintergrundfarbe – das war das
        // "weiße Rechteck" hinter den Pinnwand-Bildern, nicht die
        // (bereits entfernte) `.background(Color.white)` auf SwiftUI-Seite.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinboardImageInteractionNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinboardImageInteractionNSView) {
        view.scale = scale
        view.onMoveChanged = onMoveChanged
        view.onMoveEnded = onMoveEnded
        view.onRotate = onRotate
        view.onScale = onScale
        view.onBringToFront = onBringToFront
        view.onDelete = onDelete
    }
}

private final class PinboardImageInteractionNSView: NSView {

    // Aktueller Skalierungsfaktor der Leinwand (siehe
    // ClientPinboardView.body) – wird gebraucht, um in Bildschirmpunkten
    // gemessene Mausbewegung zurück in den unskalierten
    // Pinnwand-Koordinatenraum umzurechnen (analog zur bisherigen
    // DragGesture-Logik).
    var scale: CGFloat = 1

    var onMoveChanged: ((CGSize) -> Void)?
    var onMoveEnded: ((CGSize) -> Void)?
    var onRotate: ((Double) -> Void)?
    var onScale: ((Double) -> Void)?
    var onBringToFront: (() -> Void)?
    var onDelete: (() -> Void)?

    // NEU (Bugfix): Fenster-Koordinaten statt view-lokaler Koordinaten.
    // Die View selbst wird während des Ziehens live per `.position(...)`
    // verschoben – würde man die Mausposition relativ zu SICH SELBST
    // messen (`convert(_:from:)`), würde sich mit jedem Frame auch der
    // Bezugspunkt der Messung mitbewegen: eine Rückkopplungsschleife, die
    // sich als Zittern/Zurückspringen äußerte. Fenster-Koordinaten bleiben
    // während des gesamten Drags stabil.
    private var mouseDownWindowLocation: NSPoint = .zero
    private var accumulatedTranslation: CGSize = .zero
    private var hasMoved = false

    // NEU (Bugfix): siehe ausführlicher Kommentar zu `isMouseDown` in
    // PinboardTextInteractionView.swift – identisches Problem: ein Klick,
    // der nur ein offenes Kontextmenü schließen soll, kann ein
    // `mouseDragged` ohne vorausgegangenes echtes `mouseDown` auf DIESER
    // View auslösen, was sonst gegen den veralteten
    // `mouseDownWindowLocation`-Anker vom letzten Drag rechnen würde
    // (Sprung + "kleben" an der Maus).
    private var isMouseDown = false

    // NEU (Bugfix Skalieren): Ob gerade eine ZUSAMMENHÄNGENDE Scroll-Geste
    // läuft. Der `bounds.contains(...)`-Check weiter unten in
    // `scrollWheel` schützt zwar davor, dass eine laufende Geste auf ein
    // ANDERES (zuvor gehovertes) Bild überspringt – hat aber einen
    // Seiteneffekt bei Shift+Scroll (Skalieren): `bounds` IST die
    // Bildgröße, und die ändert sich als direkte Folge von `onScale?(...)`
    // noch WÄHREND derselben Geste. Verkleinert man ein Bild, kann der
    // Cursor dadurch aus den (kleiner werdenden) Bounds herausfallen, ohne
    // sich selbst bewegt zu haben – die Geste bricht dann mittendrin ab
    // ("spackt"), bis eine neue Geste beginnt. Deshalb: Bounds nur beim
    // ERSTEN Event einer Geste prüfen (Trackpad: `event.phase == .began`;
    // Mausrad ohne Phasen-Info: schlicht "noch keine Geste aktiv") und für
    // den Rest der Geste nicht erneut validieren – analog zum
    // `isMouseDown`-Muster bei den Drag-Handlern oben. Zurückgesetzt in
    // `scrollWheel` selbst, sobald die Geste endet (`.ended`/`.cancelled`)
    // bzw. nach einer kurzen Inaktivitäts-Pause bei phasenlosen Mäusen.
    private var isScrollGestureActive = false
    private var scrollGestureResetWorkItem: DispatchWorkItem?

    // NEU (Bugfix "wächst kurz vorm Maximum/Minimum wieder in die falsche
    // Richtung"): Ob für Shift+Scroll die X- oder die Y-Achse gelesen
    // werden soll (siehe Kommentar in `scrollWheel`). Wird NUR beim ERSTEN
    // Event einer Geste ermittelt und für deren gesamte Dauer beibehalten
    // – nicht bei jedem einzelnen Event neu verglichen. Grund: Gegen Ende
    // einer Trägheits-Scroll-Geste wird die "echte" Achse (bei einer
    // normalen Maus meist X, siehe unten) betragsmäßig sehr klein, während
    // die eigentlich irrelevante andere Achse durch Restrauschen kurzzeitig
    // größer erscheinen kann – ein Vergleich bei JEDEM Event hätte die
    // Achse dadurch mitten in der Geste flackern lassen.
    private var preferXAxisForShiftScroll = false

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Verschieben

    override func mouseDown(with event: NSEvent) {
        isMouseDown = true
        mouseDownWindowLocation = event.locationInWindow
        accumulatedTranslation = .zero
        hasMoved = false
    }

    override func mouseDragged(with event: NSEvent) {
        // NEU (Bugfix): siehe Kommentar bei `isMouseDown` oben.
        guard isMouseDown else { return }

        let currentWindowLocation = event.locationInWindow

        // AppKit-Koordinaten wachsen nach OBEN, der Pinnwand-
        // Koordinatenraum (wie bei der bisherigen DragGesture) nach
        // UNTEN -> y-Differenz invertieren, damit "Maus nach unten" auch
        // "Bild nach unten" bedeutet.
        let rawDeltaX = currentWindowLocation.x - mouseDownWindowLocation.x
        let rawDeltaY = -(currentWindowLocation.y - mouseDownWindowLocation.y)

        // NEU (Bugfix): Fenster-Koordinaten sind reine Bildschirmpunkte,
        // OHNE die `.scaleEffect(scale)`-Verzerrung der Leinwand – die
        // Umrechnung in Leinwand-Einheiten passiert deshalb genau EINMAL
        // hier. (Vorher: `convert(_:from:)` hatte die View-Hierarchie-
        // Transformation bereits implizit mit reingerechnet, das manuelle
        // Teilen kam also zusätzlich obendrauf – abhängig von der
        // aktuellen Fenstergröße mal zu viel, mal zu wenig.)
        hasMoved = true
        accumulatedTranslation = CGSize(
            width: rawDeltaX / scale,
            height: rawDeltaY / scale
        )
        onMoveChanged?(accumulatedTranslation)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            isMouseDown = false
            hasMoved = false
            accumulatedTranslation = .zero
        }
        // Nur bei tatsächlicher Bewegung committen (reiner Klick ohne
        // Drag soll nichts verändern) – Modell/Persistenz wird bewusst
        // erst HIER aktualisiert, nicht bei jedem mouseDragged-Aufruf,
        // sonst würde jede einzelne Mausbewegung einen neuen
        // Debounced-Save anstoßen (gleiches Prinzip wie vorher bei
        // DragGesture.onEnded).
        if hasMoved {
            onMoveEnded?(accumulatedTranslation)
        }
    }

    // MARK: Scrollrad – Drehen / Skalieren

    override func scrollWheel(with event: NSEvent) {
            // NEU (Bugfix "kurz vorm Maximum/Minimum wieder falsche
            // Richtung"): Trackpad/Magic Mouse senden bei einer Scroll-Geste
            // neben den "echten" Bewegungs-Events (`phase == .changed` bzw.
            // bei Trägheitsscrollen `momentumPhase == .changed`) zusätzlich
            // reine GRENZ-Events (`.began`/`.ended`/`.cancelled`, auf beiden
            // Phasen-Arten). Diese Grenz-Events markieren nur Start/Ende der
            // Geste, tragen dabei aber manchmal ein kleines, bedeutungs-
            // loses oder sogar leicht ENTGEGENGESETZTES Delta – ein
            // bekanntes macOS-Artefakt am Rand der Dezelerationskurve.
            // Wurde dieses Delta (wie bisher) blind mitgezählt, ergab sich
            // genau das gemeldete Verhalten: kurz vorm Maximum ein
            // sichtbarer kleiner Rückschritt durchs `.ended`-Grenz-Event,
            // bzw. beim Start einer neuen (verkleinernden) Geste ein
            // kurzes Wachsen in die falsche Richtung durchs `.began`-
            // Grenz-Event der eigentlich schon "nach unten" gemeinten
            // Geste. Ein klassisches Mausrad ohne jegliche Trägheit liefert
            // dagegen GAR KEINE Phasen-Info (`phase == []` UND
            // `momentumPhase == []`) – dort gibt es kein Grenz-Event zum
            // Herausfiltern, jedes Event zählt.
            let phase = event.phase
            let momentumPhase = event.momentumPhase
            let hasPhaseInfo = phase != [] || momentumPhase != []

            // NEU (Bugfix Skalieren "spackt"): Bounds-Check (siehe unten)
            // nur beim ERSTEN Event einer neuen Geste, nicht bei jedem
            // Event – sonst kann ein während der Geste kleiner werdendes
            // Bild (Bounds = Bildgröße) den Cursor mitten in der Geste aus
            // den eigenen, gerade geschrumpften Bounds herausfallen lassen
            // und die Geste bricht ab.
            if !isScrollGestureActive {
                let localPoint = convert(event.locationInWindow, from: nil)
                guard bounds.contains(localPoint) else { return }
                isScrollGestureActive = true
                // Shift-Achse für die GESAMTE Geste einmalig hier festlegen
                // (siehe Kommentar bei `preferXAxisForShiftScroll` oben).
                preferXAxisForShiftScroll = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }

            // Geste-Ende erkennen (Trackpad: `.ended`/`.cancelled` auf
            // Phase ODER Momentum-Phase). Klassisches Mausrad ohne
            // Phasen-Info bekommt stattdessen den debounced Reset unten.
            if phase == .ended || phase == .cancelled || momentumPhase == .ended || momentumPhase == .cancelled {
                isScrollGestureActive = false
            }
            scrollGestureResetWorkItem?.cancel()
            let resetWorkItem = DispatchWorkItem { [weak self] in
                self?.isScrollGestureActive = false
            }
            scrollGestureResetWorkItem = resetWorkItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: resetWorkItem)

            // Grenz-Events (siehe Kommentar oben) haben kein verlässliches
            // Delta – hier NICHT als Bewegung werten. Nur bei Geräten OHNE
            // jegliche Phasen-Info (hasPhaseInfo == false) gibt es dieses
            // Konzept nicht, dort zählt jedes Event.
            if hasPhaseInfo, phase != .changed, momentumPhase != .changed {
                return
            }

            // scrollingDeltaY statt deltaY: berücksichtigt automatisch, ob
            // der Nutzer "natürliches Scrollen" aktiviert hat (macOS kehrt
            // dafür intern bereits das Vorzeichen um).
            if event.modifierFlags.contains(.shift) {
                // NEU (Bugfix): Bei gehaltener Shift-Taste tauscht macOS bei
                // einem klassischen Mausrad die Scroll-Achse systemweit auf
                // HORIZONTAL um (Standard-OS-Verhalten, z.B. auch in
                // Browsern zu beobachten) – `scrollingDeltaY` ist in diesem
                // Fall oft `0` oder nur ein Rest-Signal, während die
                // eigentliche Bewegung in `scrollingDeltaX` landet. Beim
                // Trackpad-Pinch-Ersatz (zwei Finger + Shift) bleibt der
                // Wert dagegen meist in Y. Welche Achse zutrifft, wird
                // EINMALIG zu Gestenbeginn ermittelt (`preferXAxisForShiftScroll`,
                // siehe oben) statt bei jedem Event neu verglichen.
                let raw = preferXAxisForShiftScroll ? event.scrollingDeltaX : event.scrollingDeltaY
                // Von 0.01 / 0.015 auf 0.025 erhöht, damit man
                // spürbar schneller in die extremen Zoom-Bereiche kommt.
                // GEÄNDERT (auf Wunsch): Auf 0.0125 halbiert – 0.025 war dem
                // Nutzer beim Skalieren per Mausrad zu schnell/ruckartig.
                let factor = 1.0 + (raw * 0.0125)
                onScale?(factor)
            } else {
                // GEÄNDERT (auf Wunsch): Von 0.3 auf 0.15 halbiert – gleicher
                // Grund wie bei der Skalierung oben, jetzt auch fürs Drehen.
                onRotate?(event.scrollingDeltaY * 0.15)
            }
        }    // MARK: Rechtsklick-Kontextmenü

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()

        // NEU (Bugfix): `event.locationInWindow` ist eine FENSTER-Koordinate.
        // `popUp(positioning:at:in:)` erwartet für `at:` aber eine Koordinate
        // im lokalen Koordinatenraum von `self` (dem `in:`-Parameter). Ohne
        // diese Umrechnung erschien das Menü versetzt um genau den Ursprung
        // dieser (kleinen, per `.scaleEffect` skalierten und zentrierten)
        // Bild-View innerhalb des Fensters – daher der auffällige Versatz
        // nach oben rechts. `convert(_:from: nil)` rechnet die Fenster-
        // Koordinate korrekt in Sicht-lokale Koordinaten um, unabhängig von
        // Fenstergröße, Skalierung oder Position der Leinwand.
        let localPoint = convert(event.locationInWindow, from: nil)

        let bringToFrontItem = NSMenuItem(
            title: "Nach ganz oben",
            action: #selector(bringToFront),
            keyEquivalent: ""
        )
        bringToFrontItem.target = self
        menu.addItem(bringToFrontItem)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(
            title: "Entfernen",
            action: #selector(deleteImage),
            keyEquivalent: ""
        )
        deleteItem.target = self
        // Rote Einfärbung analog zum "Löschen"-Eintrag in
        // MultiFileDragHelper.swift (AssetInteractionNSView) –
        // "hasDestructiveAction" existiert nur auf NSButton, nicht auf
        // NSMenuItem.
        deleteItem.attributedTitle = NSAttributedString(
            string: "Entfernen",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        menu.addItem(deleteItem)

        menu.popUp(positioning: nil, at: localPoint, in: self)
    }

    @objc private func bringToFront() {
        onBringToFront?()
    }

    @objc private func deleteImage() {
        onDelete?()
    }
}
