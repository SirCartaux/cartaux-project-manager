//
//  PinboardZoneResizeHandle.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

// MARK: - Pinboard Zone Interaction (Übersichtsmodus)

/// NEU (Zonen-Feature): Welche der vier Ecken einer Zone gerade per
/// Resize-Handle gezogen wird (siehe `PinboardZoneInteractionNSView`
/// unten) bzw. `nil`, wenn stattdessen im Zoneninneren gezogen wird
/// (= Verschieben statt Resizen). Referenziert im Canvas-Koordinatenraum
/// TOP-DOWN, wie überall sonst auf der Pinnwand (siehe
/// `PinboardZone`-Dokumentation in Pinboard.swift): `.topLeft` ist die
/// gespeicherte `x`/`y`-Ecke, `.bottomRight` die gegenüberliegende.
enum PinboardZoneResizeHandle: CaseIterable, Hashable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// NEU (Zonen-Feature, Übersichtsmodus "Z" gehalten – siehe Feature-Plan
/// Abschnitt 5e): Native macOS-Interaktion für EINE bestehende Zone:
/// - Ziehen im Zoneninneren zum Verschieben (identisches Prinzip wie bei
///   Bildern/Texten)
/// - Ziehen an einem der vier Eck-Handles zum Verändern von Breite/Höhe
/// - Rechtsklick-Kontextmenü: "Zone löschen"
///
/// BEWUSST eine eigene, separate Kopie nach EXAKT demselben Bauplan wie
/// `PinboardTextInteractionView.swift` (gleiches
/// `accumulatedTranslation`/`isMouseDown`-Flag-Muster, siehe dortiger
/// ausführlicher Kommentar zum Bugfix "Klick auf ein offenes Kontextmenü
/// löst später ein unerwartetes `mouseDragged` aus") statt eine
/// gemeinsame, verallgemeinerte Version zu bauen – gleiche Begründung wie
/// dort: geringeres Risiko, bereits stabile Interaktionen versehentlich zu
/// verbuggen.
///
/// NEU (Zwischenschritt, Feature-Plan Abschnitt 10, Schritt 3): Wird von
/// `ClientPinboardView` aktuell noch mit lokal gehaltenen Test-Zonen
/// verdrahtet (siehe dortiger `debugTestZones`-Kommentar), NICHT mit
/// `pinboard.zones`/`ProjectManager` – das folgt erst in Schritt 5.
extension View {
    /// WICHTIG: Wird NUR im Übersichtsmodus (Taste "Z" gehalten) gemountet
    /// – analog dazu, wie `PinboardTextInteractionView` komplett entfernt
    /// wird, wenn `isEditing == true` ist (siehe dortiger Kommentar zum
    /// "AppKit schluckt SwiftUI-Gesten"-Problem). Im Normalmodus reicht
    /// die einfache Hover/Klick-Logik aus `PinboardZoneView`
    /// (ClientPinboardView.swift) aus.
    func pinboardZoneInteraction(
        scale: CGFloat,
        onMoveChanged: @escaping (CGSize) -> Void,
        onMoveEnded: @escaping (CGSize) -> Void,
        onResizeChanged: @escaping (PinboardZoneResizeHandle, CGSize) -> Void,
        onResizeEnded: @escaping (PinboardZoneResizeHandle, CGSize) -> Void,
        onDelete: @escaping () -> Void,
        // NEU (Bugfix "Hover-Label funktioniert nicht zuverlässig"): Diese
        // View liegt per `.overlay(...)` VOR dem SwiftUI-Inhalt (siehe
        // Kommentar unten an `PinboardZoneInteractionRepresentable`) und
        // fängt dadurch JEDE Mausbewegung über der Zone ab, BEVOR SwiftUIs
        // eigenes `.onHover(...)` sie überhaupt mitbekommt – Hover-Events
        // kamen dadurch beim aufrufenden `PinboardZoneOverviewItemView`
        // nicht (mehr) zuverlässig an. Fix: Hover-Erkennung direkt HIER in
        // der AppKit-View selbst per `NSTrackingArea` (siehe
        // `PinboardZoneInteractionNSView.updateTrackingAreas`) statt in
        // SwiftUI – Default-Closure (`{ _ in }`), damit bestehende
        // Aufrufstellen ohne Interesse am Hover-Status nicht angepasst
        // werden müssen.
        onHoverChanged: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        overlay {
            PinboardZoneInteractionRepresentable(
                scale: scale,
                onMoveChanged: onMoveChanged,
                onMoveEnded: onMoveEnded,
                onResizeChanged: onResizeChanged,
                onResizeEnded: onResizeEnded,
                onDelete: onDelete,
                onHoverChanged: onHoverChanged
            )
        }
    }
}

private struct PinboardZoneInteractionRepresentable: NSViewRepresentable {
    let scale: CGFloat
    let onMoveChanged: (CGSize) -> Void
    let onMoveEnded: (CGSize) -> Void
    let onResizeChanged: (PinboardZoneResizeHandle, CGSize) -> Void
    let onResizeEnded: (PinboardZoneResizeHandle, CGSize) -> Void
    let onDelete: () -> Void
    let onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> PinboardZoneInteractionNSView {
        let view = PinboardZoneInteractionNSView()
        // Gleicher Bugfix wie in PinboardImageInteractionView/
        // PinboardTextInteractionView: ohne diese beiden Zeilen bekommt
        // die View eine undurchsichtig weiße Layer-Hintergrundfarbe.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinboardZoneInteractionNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinboardZoneInteractionNSView) {
        view.scale = scale
        view.onMoveChanged = onMoveChanged
        view.onMoveEnded = onMoveEnded
        view.onResizeChanged = onResizeChanged
        view.onResizeEnded = onResizeEnded
        view.onDelete = onDelete
        view.onHoverChanged = onHoverChanged
    }
}

private final class PinboardZoneInteractionNSView: NSView {

    var scale: CGFloat = 1
    var onMoveChanged: ((CGSize) -> Void)?
    var onMoveEnded: ((CGSize) -> Void)?
    var onResizeChanged: ((PinboardZoneResizeHandle, CGSize) -> Void)?
    var onResizeEnded: ((PinboardZoneResizeHandle, CGSize) -> Void)?
    var onDelete: (() -> Void)?
    // NEU (Bugfix "Hover-Label funktioniert nicht zuverlässig"): siehe
    // ausführlicher Kommentar an `pinboardZoneInteraction(...)` oben.
    var onHoverChanged: ((Bool) -> Void)?

    // NEU: Die aktuell installierte Tracking-Area, damit `updateTrackingAreas`
    // bei jedem Aufruf zuerst die alte entfernen kann, bevor sie (mit ggf.
    // geänderten `bounds`, z.B. nach einem Resize der Zone) neu angelegt
    // wird – ohne das würden sich bei jedem Update weitere, überlappende
    // Tracking-Areas ansammeln.
    private var hoverTrackingArea: NSTrackingArea?

    // Fenster-Koordinaten statt view-lokaler Koordinaten für die
    // Bewegungs-/Resize-DELTAS – identischer Grund wie in
    // PinboardTextInteractionNSView (Rückkopplungsschleife durch
    // `.position(...)`, siehe dortiger Kommentar): `event.locationInWindow`
    // liefert die tatsächliche Fenster-/Bildschirmposition unabhängig von
    // etwaigen CALayer-Transforms (z.B. dem `.scaleEffect(scale)` auf der
    // gesamten Leinwand), die reinen Deltas werden anschließend per
    // `/ scale` zurück in den unskalierten Canvas-Koordinatenraum
    // umgerechnet.
    private var mouseDownWindowLocation: NSPoint = .zero
    private var accumulatedTranslation: CGSize = .zero
    private var hasMoved = false
    private let dragThreshold: CGFloat = 4

    // NEU: Welches Eck-Handle (falls überhaupt eines) beim `mouseDown`
    // getroffen wurde – bestimmt, ob `mouseDragged`/`mouseUp` als Resize
    // (an genau diesem Handle) oder als Verschieben interpretiert wird.
    // Wird bereits in `mouseDown` einmalig ermittelt (NICHT bei jedem
    // `mouseDragged` neu), damit ein Wechsel des Handles während EINER
    // laufenden Geste ausgeschlossen ist, selbst wenn die Maus dabei über
    // ein anderes Handle wandert.
    private var activeHandle: PinboardZoneResizeHandle?

    // Toleranzradius (in unskalierten Canvas-Einheiten – siehe
    // `handle(at:)` unten) um jede der vier Ecken, innerhalb dessen ein
    // `mouseDown` als Resize statt als Verschieben zählt. Bewusst größer
    // als die rein visuelle Handle-Größe (10pt, siehe
    // `PinboardZoneOverlayView.PinboardZoneOverviewItemView`), damit die
    // Handles auch bei kleiner Zonengröße/starkem Herauszoomen noch
    // zuverlässig treffbar sind. GEÄNDERT (auf Wunsch, größere Hitbox):
    // von 14 auf 22 erhöht – die Handles waren insbesondere bei kleineren
    // Zonen oder herausgezoomter Pinnwand (wo `scale` < 1 ist und sich der
    // sichtbare Handle dadurch optisch noch weiter verkleinert) schwer
    // präzise zu treffen.
    private let handleHitRadius: CGFloat = 22

    // NEU (Bugfix, identisches Muster wie
    // PinboardTextInteractionNSView.isMouseDown): Ohne dieses Flag würde
    // ein `mouseDragged` OHNE vorausgegangenes echtes `mouseDown` auf
    // DIESER View (z.B. weil der vorherige Klick primär ein offenes
    // Kontextmenü geschlossen hat) gegen eine veraltete
    // `mouseDownWindowLocation` rechnen und einen großen, wild
    // schwankenden Sprung verursachen.
    private var isMouseDown = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Hover-Erkennung (Bugfix "Hover-Label funktioniert nicht
    // zuverlässig")

    // NEU: Da diese View per `.overlay(...)` VOR dem SwiftUI-Inhalt liegt
    // (siehe `pinboardZoneInteraction(...)` oben) und dadurch alle
    // Maus-Events dieser Fläche abfängt, kann `PinboardZoneOverviewItemView`
    // sich nicht mehr auf SwiftUIs eigenes `.onHover(...)` verlassen –
    // stattdessen übernimmt diese `NSTrackingArea` die Erkennung direkt
    // hier und meldet sie über `onHoverChanged` nach außen. Gleiches
    // Prinzip wie bei `PinboardZoneOverviewItemView.isHovering`, nur eine
    // Ebene tiefer.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Alte Tracking-Area zuerst entfernen – sonst sammeln sich bei
        // jedem Aufruf (z.B. nach einem Resize der Zone, wodurch sich
        // `bounds` ändert) weitere, überlappende Tracking-Areas an.
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let newTrackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(newTrackingArea)
        hoverTrackingArea = newTrackingArea
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    // MARK: Verschieben & Resizen

    override func mouseDown(with event: NSEvent) {
        isMouseDown = true
        mouseDownWindowLocation = event.locationInWindow
        accumulatedTranslation = .zero
        hasMoved = false
        activeHandle = handle(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isMouseDown else { return }

        let currentWindowLocation = event.locationInWindow
        let rawDeltaX = currentWindowLocation.x - mouseDownWindowLocation.x
        let rawDeltaY = -(currentWindowLocation.y - mouseDownWindowLocation.y)

        // Erst ab einer Mindestbewegung tatsächlich als Drag werten –
        // gleicher Grund wie bei Bildern/Texten (ein einfacher Klick auf
        // die Zone soll NICHTS auslösen, siehe `onOpen` im Normalmodus,
        // hier im Übersichtsmodus entsprechend keine Mini-Bewegung).
        let distance = sqrt(rawDeltaX * rawDeltaX + rawDeltaY * rawDeltaY)
        guard distance >= dragThreshold else { return }

        hasMoved = true
        accumulatedTranslation = CGSize(width: rawDeltaX / scale, height: rawDeltaY / scale)

        if let activeHandle {
            onResizeChanged?(activeHandle, accumulatedTranslation)
        } else {
            onMoveChanged?(accumulatedTranslation)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            isMouseDown = false
            hasMoved = false
            accumulatedTranslation = .zero
            activeHandle = nil
        }

        // Nur bei tatsächlicher Bewegung committen, gleiches Prinzip wie
        // bei Bildern/Texten – ein reiner Klick ohne Bewegung soll weder
        // die Position noch die Größe verändern.
        guard hasMoved else { return }

        if let activeHandle {
            onResizeEnded?(activeHandle, accumulatedTranslation)
        } else {
            onMoveEnded?(accumulatedTranslation)
        }
    }

    // MARK: Rechtsklick-Kontextmenü ("Zone löschen")

    override func rightMouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let menu = NSMenu()

        // Analog zum "Löschen"-Eintrag in
        // PinboardTextInteractionView.rightMouseDown (rot eingefärbt,
        // einziger Eintrag – siehe Feature-Plan Abschnitt 7, "Zone
        // löschen").
        let deleteItem = NSMenuItem(title: "Zone löschen", action: #selector(deleteZone), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.attributedTitle = NSAttributedString(
            string: "Zone löschen",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        menu.addItem(deleteItem)

        menu.popUp(positioning: nil, at: localPoint, in: self)
    }

    @objc private func deleteZone() {
        onDelete?()
    }

    // MARK: Eck-Handle-Erkennung

    /// NEU: Prüft, ob `rawPoint` (das Ergebnis von
    /// `convert(event.locationInWindow, from: nil)`, also bereits in der
    /// EIGENEN unskalierten Bounds-Koordinate dieser View – ihr `frame`
    /// entspricht exakt `zone.width`×`zone.height` im Canvas-
    /// Koordinatenraum, siehe `PinboardZoneOverviewItemView`) innerhalb
    /// des Toleranzradius eines der vier Eck-Handles liegt.
    ///
    /// NSView-Koordinaten haben ihren Ursprung unten links (y wächst nach
    /// oben) – auf top-down spiegeln, exakt wie in
    /// `PinboardCanvasInteractionView.rightMouseDown`, damit das Ergebnis
    /// im selben Koordinatenraum liegt wie `PinboardZone.x`/`.y`
    /// (obere linke Ecke = `.topLeft`).
    private func handle(at rawPoint: NSPoint) -> PinboardZoneResizeHandle? {
        let point = CGPoint(x: rawPoint.x, y: bounds.height - rawPoint.y)

        let corners: [(PinboardZoneResizeHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: 0, y: 0)),
            (.topRight, CGPoint(x: bounds.width, y: 0)),
            (.bottomLeft, CGPoint(x: 0, y: bounds.height)),
            (.bottomRight, CGPoint(x: bounds.width, y: bounds.height)),
        ]

        for (candidateHandle, corner) in corners {
            let dx = point.x - corner.x
            let dy = point.y - corner.y
            if sqrt(dx * dx + dy * dy) <= handleHitRadius {
                return candidateHandle
            }
        }
        return nil
    }
}
