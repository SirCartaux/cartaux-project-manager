import SwiftUI
import AppKit

// MARK: - Pinboard Text Interaction

/// NEU: Native macOS-Interaktion für einen einzelnen Pinnwand-Text:
/// - Ziehen zum Verschieben (identisches Prinzip wie bei Bildern)
/// - Scrollrad zum Drehen, Shift+Scrollrad zum Verstellen der Schriftgröße
///   (GEÄNDERT: identisches Muster wie Rotation/Skalierung bei
///   PinboardImageInteractionView – ursprünglich gab es hier bewusst KEINEN
///   Shift-Sonderfall, weil Text noch keine Rotation kannte; das wurde
///   nachträglich ergänzt, siehe `scrollWheel` unten)
/// - Doppelklick ODER "Bearbeiten" im Kontextmenü zum Umschalten in den
///   Bearbeitungsmodus
/// - Rechtsklick-Kontextmenü: Bearbeiten, Schriftart (Untermenü mit
///   Häkchen), Farbe (Untermenü mit Häkchen), Schatten (Toggle), Löschen
///
/// BEWUSST eine separate, duplizierte Kopie von
/// `PinboardImageInteractionView` statt einer gemeinsamen, verallgemeinerten
/// Version (siehe Feature-Plan, Abschnitt "Interaktions-View: neu bauen
/// oder bestehende erweitern?", Option 1 – geringeres Risiko, die bereits
/// stabile Bild-Interaktion versehentlich zu verbuggen. Bei Bedarf später
/// zusammenlegen, sobald sich die Text-Bearbeitung als stabil erwiesen hat).
extension View {
    /// WICHTIG: Der komplette AppKit-Interaktions-Layer wird NUR angehängt,
    /// wenn `isEditing == false`. Im Bearbeitungsmodus liegt sonst (exakt
    /// das "AppKit schluckt SwiftUI-Gesten"-Problem, das aus dem
    /// Datei-Dragging schon bekannt ist – siehe MultiFileDragHelper.swift)
    /// eine NSView über dem SwiftUI-TextField und blockiert Tastatur- und
    /// Cursor-Klicks. Ohne Layer bekommt das TextField ungehindert alle
    /// Events.
    @ViewBuilder
    func pinboardTextInteraction(
        isEditing: Bool,
        scale: CGFloat,
        onMoveChanged: @escaping (CGSize) -> Void,
        onMoveEnded: @escaping (CGSize) -> Void,
        onRotate: @escaping (Double) -> Void,
        onFontSizeDelta: @escaping (Double) -> Void,
        onEdit: @escaping () -> Void,
        onSetFont: @escaping (PinboardFontChoice) -> Void,
        currentFont: PinboardFontChoice,
        onSetColor: @escaping (PinboardTextColor) -> Void,
        currentColor: PinboardTextColor,
        onToggleShadow: @escaping () -> Void,
        hasDropShadow: Bool,
        onDelete: @escaping () -> Void
    ) -> some View {
        if isEditing {
            self
        } else {
            self.overlay {
                PinboardTextInteractionRepresentable(
                    scale: scale,
                    onMoveChanged: onMoveChanged,
                    onMoveEnded: onMoveEnded,
                    onRotate: onRotate,
                    onFontSizeDelta: onFontSizeDelta,
                    onEdit: onEdit,
                    onSetFont: onSetFont,
                    currentFont: currentFont,
                    onSetColor: onSetColor,
                    currentColor: currentColor,
                    onToggleShadow: onToggleShadow,
                    hasDropShadow: hasDropShadow,
                    onDelete: onDelete
                )
            }
        }
    }
}

private struct PinboardTextInteractionRepresentable: NSViewRepresentable {
    let scale: CGFloat
    let onMoveChanged: (CGSize) -> Void
    let onMoveEnded: (CGSize) -> Void
    let onRotate: (Double) -> Void
    let onFontSizeDelta: (Double) -> Void
    let onEdit: () -> Void
    let onSetFont: (PinboardFontChoice) -> Void
    let currentFont: PinboardFontChoice
    let onSetColor: (PinboardTextColor) -> Void
    let currentColor: PinboardTextColor
    let onToggleShadow: () -> Void
    let hasDropShadow: Bool
    let onDelete: () -> Void

    func makeNSView(context: Context) -> PinboardTextInteractionNSView {
        let view = PinboardTextInteractionNSView()
        // Gleicher Bugfix wie in PinboardImageInteractionView: ohne diese
        // beiden Zeilen bekommt die View eine undurchsichtig weiße
        // Layer-Hintergrundfarbe.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinboardTextInteractionNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinboardTextInteractionNSView) {
        view.scale = scale
        view.onMoveChanged = onMoveChanged
        view.onMoveEnded = onMoveEnded
        view.onRotate = onRotate
        view.onFontSizeDelta = onFontSizeDelta
        view.onEdit = onEdit
        view.onSetFont = onSetFont
        view.currentFont = currentFont
        view.onSetColor = onSetColor
        view.currentColor = currentColor
        view.onToggleShadow = onToggleShadow
        view.hasDropShadow = hasDropShadow
        view.onDelete = onDelete
    }
}

private final class PinboardTextInteractionNSView: NSView {

    var scale: CGFloat = 1
    var onMoveChanged: ((CGSize) -> Void)?
    var onMoveEnded: ((CGSize) -> Void)?
    var onRotate: ((Double) -> Void)?
    var onFontSizeDelta: ((Double) -> Void)?
    var onEdit: (() -> Void)?
    var onSetFont: ((PinboardFontChoice) -> Void)?
    var currentFont: PinboardFontChoice = .appDefault
    var onSetColor: ((PinboardTextColor) -> Void)?
    var currentColor: PinboardTextColor = .black
    var onToggleShadow: (() -> Void)?
    var hasDropShadow: Bool = false
    var onDelete: (() -> Void)?

    // Fenster-Koordinaten statt view-lokaler Koordinaten – gleicher Grund
    // wie in PinboardImageInteractionNSView (Rückkopplungsschleife durch
    // `.position(...)`, siehe dortiger Kommentar).
    private var mouseDownWindowLocation: NSPoint = .zero
    private var accumulatedTranslation: CGSize = .zero
    private var hasMoved = false
    private var hasStartedDrag = false
    private let dragThreshold: CGFloat = 4

    // NEU (Bugfix): Explizites Flag, ob GERADE ein echtes `mouseDown` auf
    // DIESER View lief. Grund: Klickt man irgendwo hin, um ein offenes
    // Kontextmenü (z.B. das Hintergrund-Menü, siehe
    // PinboardCanvasInteractionView) wieder zu schließen, "gehört" dieser
    // Klick primär dem Menü – AppKit liefert dafür NICHT zuverlässig ein
    // `mouseDown` an darunterliegende Views aus, wohl aber gelegentlich
    // ein nachfolgendes `mouseDragged`, sobald sich die Maus danach
    // bewegt. Ohne dieses Flag rechnete `mouseDragged` in diesem Fall
    // gegen das NOCH VOM LETZTEN ECHTEN Drag stammende, längst veraltete
    // `mouseDownWindowLocation` – das ergab einen großen, wild
    // schwankenden Sprung UND ließ den Text bei jeder weiteren
    // Mausbewegung "an der Maus kleben" (immer wieder derselbe veraltete
    // Anker). Mit dem Flag wird jedes `mouseDragged` ohne vorausgegangenes
    // `mouseDown` auf DIESER View schlicht ignoriert.
    private var isMouseDown = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Verschieben & Doppelklick zum Bearbeiten

    override func mouseDown(with event: NSEvent) {
        isMouseDown = true
        mouseDownWindowLocation = event.locationInWindow
        accumulatedTranslation = .zero
        hasMoved = false
        hasStartedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        // NEU (Bugfix): siehe Kommentar bei `isMouseDown` oben.
        guard isMouseDown else { return }

        let currentWindowLocation = event.locationInWindow
        let rawDeltaX = currentWindowLocation.x - mouseDownWindowLocation.x
        let rawDeltaY = -(currentWindowLocation.y - mouseDownWindowLocation.y)

        // Erst ab einer Mindestbewegung tatsächlich als Drag werten – sonst
        // würde ein einfacher Klick (der zum Doppelklick-Bearbeiten führen
        // soll) schon als Mini-Verschiebung committen.
        let distance = sqrt(rawDeltaX * rawDeltaX + rawDeltaY * rawDeltaY)
        guard distance >= dragThreshold else { return }

        hasStartedDrag = true
        hasMoved = true
        accumulatedTranslation = CGSize(width: rawDeltaX / scale, height: rawDeltaY / scale)
        onMoveChanged?(accumulatedTranslation)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            isMouseDown = false
            hasMoved = false
            hasStartedDrag = false
            accumulatedTranslation = .zero
        }

        // Nur bei tatsächlicher Bewegung committen, gleiches Prinzip wie
        // bei Bildern.
        if hasMoved {
            onMoveEnded?(accumulatedTranslation)
        }

        // Doppelklick OHNE dazwischenliegenden Drag -> Bearbeitungsmodus.
        if event.clickCount == 2, !hasStartedDrag {
            onEdit?()
        }
    }

    // MARK: Scrollrad – Drehen (ohne Shift) / Schriftgröße-Skalierung (mit Shift)

    override func scrollWheel(with event: NSEvent) {
        // GEÄNDERT: Gleiches Muster wie bei Bildern
        // (PinboardImageInteractionNSView.scrollWheel) – Shift+Scrollrad
        // ändert die Schriftgröße (der Skalierungs-Hebel für Text, analog
        // zu `onScale` bei Bildern), Scrollrad OHNE Shift dreht den Text.
        // BEWUSST ohne die dortige aufwändige Geste-Phasen-/Achsen-
        // Behandlung (Bounds-Check nur beim ersten Event, X/Y-Achsen-
        // Erkennung für Shift+Scroll, Grenz-Event-Filterung): Das war dort
        // primär nötig, weil Bilder bis auf das 30-fache skalieren und die
        // eigenen Bounds während der Geste dadurch drastisch schrumpfen
        // können ("spackt"-Bug). Schriftgröße bewegt sich nur in einem
        // engen 10–300pt-Fenster (siehe
        // ProjectManager.adjustPinboardTextFontSize) – das Problem tritt
        // hier in der Praxis nicht auf.
        //
        // scrollingDeltaY statt deltaY: berücksichtigt automatisch
        // "natürliches Scrollen".
        if event.modifierFlags.contains(.shift) {
            // GEÄNDERT (auf Wunsch): Von 0.3 auf 0.15 halbiert, gleicher
            // Grund und identischer Faktor wie bei
            // PinboardImageInteractionNSView.scrollWheel (Rotation dort
            // analog auch halbiert).
            onFontSizeDelta?(event.scrollingDeltaY * 0.15)
        } else {
            onRotate?(event.scrollingDeltaY * 0.15)
        }
    }

    // MARK: Rechtsklick-Kontextmenü

    override func rightMouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let menu = NSMenu()

        let editItem = NSMenuItem(title: "Bearbeiten", action: #selector(editText), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)

        menu.addItem(.separator())

        // Schriftart-Untermenü, aktive Auswahl mit Häkchen – exakt das
        // Muster, das TagPickerMenuContent bei den Kunden-Tags schon
        // verwendet. NEU: Listet ALLE auf dem System installierten
        // Schriftfamilien auf (statt nur einer festen 4er-Auswahl), plus
        // "Standard" (App-eigene Schrift) ganz oben als Sonderfall.
        let fontSubmenu = NSMenu()

        let standardItem = NSMenuItem(title: PinboardFontChoice.appDefault.displayName, action: #selector(selectFont(_:)), keyEquivalent: "")
        standardItem.target = self
        standardItem.representedObject = PinboardFontChoice.appDefault
        standardItem.state = (currentFont == .appDefault) ? .on : .off
        fontSubmenu.addItem(standardItem)
        fontSubmenu.addItem(.separator())

        // GEÄNDERT (Performance + Schriftvorschau): Liste UND die jeweils
        // passende Vorschau-Font kommen jetzt aus `PinboardFontMenuCache`
        // (siehe dortige Datei) – einmal pro Programmlauf aufgebaut und
        // beim App-Start bereits im Hintergrund vorgewärmt, statt bei
        // JEDEM Rechtsklick erneut mehrere hundert Familien abzufragen,
        // zu sortieren und Font-Instanzen zu erzeugen.
        for entry in PinboardFontMenuCache.shared.entries {
            let choice = PinboardFontChoice(familyName: entry.familyName)
            let item = NSMenuItem(title: entry.familyName, action: #selector(selectFont(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice
            item.state = (choice == currentFont) ? .on : .off
            // NEU (auf Wunsch): Jeder Eintrag wird in SEINER EIGENEN
            // Schrift gezeichnet – man sieht also direkt im Menü, wie die
            // Schrift aussieht, statt nur ihren Namen zu lesen.
            // `attributedTitle` überschreibt dabei `title` in der
            // Darstellung; `title` bleibt trotzdem gesetzt, weil sich
            // NSMenus Typeahead-Sprungnavigation daran orientiert.
            item.attributedTitle = NSAttributedString(
                string: entry.familyName,
                attributes: [.font: entry.menuFont]
            )
            fontSubmenu.addItem(item)
        }

        let fontItem = NSMenuItem(title: "Schriftart", action: nil, keyEquivalent: "")
        menu.setSubmenu(fontSubmenu, for: fontItem)
        menu.addItem(fontItem)

        // Farb-Untermenü, gleiches Muster.
        let colorSubmenu = NSMenu()
        for choice in PinboardTextColor.allCases {
            let item = NSMenuItem(title: choice.displayName, action: #selector(selectColor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice
            item.state = (choice == currentColor) ? .on : .off
            colorSubmenu.addItem(item)
        }
        let colorItem = NSMenuItem(title: "Farbe", action: nil, keyEquivalent: "")
        menu.setSubmenu(colorSubmenu, for: colorItem)
        menu.addItem(colorItem)

        let shadowItem = NSMenuItem(title: "Schatten", action: #selector(toggleShadow), keyEquivalent: "")
        shadowItem.target = self
        shadowItem.state = hasDropShadow ? .on : .off
        menu.addItem(shadowItem)

        menu.addItem(.separator())

        let deleteItem = NSMenuItem(title: "Löschen", action: #selector(deleteText), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.attributedTitle = NSAttributedString(
            string: "Löschen",
            attributes: [.foregroundColor: NSColor.systemRed]
        )
        menu.addItem(deleteItem)

        menu.popUp(positioning: nil, at: localPoint, in: self)
    }

    @objc private func editText() {
        onEdit?()
    }

    @objc private func selectFont(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? PinboardFontChoice else { return }
        onSetFont?(choice)
    }

    @objc private func selectColor(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? PinboardTextColor else { return }
        onSetColor?(choice)
    }

    @objc private func toggleShadow() {
        onToggleShadow?()
    }

    @objc private func deleteText() {
        onDelete?()
    }
}
