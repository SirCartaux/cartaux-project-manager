//
//  PinboardDropInteractionRepresentable.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Pinboard Drop Interaction (Bilder, Web-Links & Projekt-Referenzen)

/// NEU (Zonen-Feature, Feature-Plan Abschnitt 5 + 10 Schritt 4): Ersetzt
/// das bisherige SwiftUI-`.dropDestination(for: URL.self)` auf der
/// Pinnwand-Leinwand (siehe `ClientPinboardView.body`) durch eine eigene,
/// native AppKit-`NSViewRepresentable`.
///
/// GRUND (siehe Feature-Plan Abschnitt 5, "Architektur-Entscheidung"):
/// SwiftUIs `.dropDestination`-`isTargeted`-Closure liefert nur einen
/// `Bool` – für das künftige Zonen-Erstellungs-Overlay muss aber schon
/// WÄHREND des Drags (VOR dem Loslassen) bekannt sein, WAS gerade gezogen
/// wird (Bilddatei vs. externer Web-Link vs. Projekt-Referenz), um den
/// passenden Hinweistext ("Zone für [...] auswählen…") einzublenden.
/// `NSDraggingDestination`s `draggingEntered`/`draggingUpdated` erlauben
/// genau das: sie dürfen den Pasteboard-Inhalt bereits testweise (ohne zu
/// droppen) auslesen.
///
/// GEÄNDERT (Feature-Plan Abschnitt 5 + 10 Schritt 5): Deckte bisher (siehe
/// Kommentar an `PinboardDropInteractionNSView` unten, Schritt 4) NUR
/// Bild-Drops ab. Jetzt zusätzlich:
/// - Externe Web-Links (`http`/`https`-URLs, z.B. aus Safari an die
///   Adresszeile gezogen) → löst den Zonen-ERSTELLUNGSMODUS aus (Overlay
///   + anschließendes Rechteck-Ziehen, siehe `PinboardZoneOverlayView`/
///   `PinboardZoneCreationInteractionView.swift`), speichert dabei aber
///   selbst NOCH KEINE Zone – das passiert erst nach dem separaten
///   Rechteck-Ziehen (siehe `ClientPinboardView.finishZoneCreation`).
/// - Projekt-Referenzen (`PinboardProjectReference`, siehe
///   `PinboardProjectReference.swift`, gezogen aus `ProjectListView`) →
///   analog zu Web-Links, ebenfalls Auslöser für den Erstellungsmodus.
/// - Bild-Drops bleiben unverändert (1:1 wie bisher, KEIN
///   Erstellungsmodus).
///
/// Zusätzlich liefert diese View jetzt schon WÄHREND eines noch laufenden,
/// externen Drags (vor dem Loslassen) einen Hinweistext an
/// `onZoneCreationHintChanged`, damit `ClientPinboardView` das Overlay
/// bereits beim bloßen Berühren des Fensters einblenden kann (Nutzerfluss
/// A, Feature-Plan Abschnitt 1, Schritt 2 – "nicht erst beim Loslassen").
extension View {
    /// WICHTIG – bewusst `.background(...)`, NICHT `.overlay(...)`: exakt
    /// dasselbe Prinzip wie in `PinboardCanvasInteractionView.swift`
    /// (dortiger Kommentar gilt hier unverändert, siehe auch die
    /// ausführliche Erklärung an `ClientPinboardView.lastHoverPoint`, warum
    /// eine eigene NSView zusammen mit `.dropDestination` bzw. am selben
    /// Canvas-Punkt konkurrierenden NSViews "nicht stabil/dokumentiert"
    /// ist). `.background`-Inhalt liegt HINTER Bildern/Texten, die
    /// jeweils ihre eigene, weiter VORN liegende Interaktions-NSView haben
    /// (`PinboardImageInteractionView`/`PinboardTextInteractionView`). Ein
    /// Drop trifft diese neue View also nur dann, wenn an dieser Stelle
    /// gerade kein Bild/Text davorliegt – exakt dieselbe, im Projekt
    /// bereits etablierte Einschränkung wie beim Rechtsklick-Kontextmenü
    /// auf dem Hintergrund (siehe `PinboardCanvasInteractionView`). Ein
    /// `.overlay(...)` würde dagegen ALLE Drags über der GESAMTEN Leinwand
    /// abfangen, auch die über bereits bestehenden Bildern/Texten, und
    /// deren eigene Maus-Interaktion (Verschieben/Rotieren/Rechtsklick)
    /// dabei blockieren – identisches Problem wie dort dokumentiert.
    func pinboardDropInteraction(
        isTargetedForDrop: Binding<Bool>,
        onDroppedImageURLs: @escaping ([URL], CGPoint) -> Void,
        // NEU (Schritt 5): Feuert bei JEDER Änderung des Hinweistexts
        // WÄHREND eines laufenden externen Drags – `nil`, sobald der Drag
        // das Fenster verlässt, endet, oder keinen erkennbaren Link/
        // Projekt-Inhalt (mehr) enthält. Bewusst getrennt von
        // `onBeginZoneCreation` unten: Dieser Callback beschreibt nur die
        // reine VORSCHAU während des Drags, NICHT das tatsächliche
        // Auslösen des Erstellungsmodus (das passiert erst beim
        // tatsächlichen Loslassen, siehe `performDragOperation`).
        onZoneCreationHintChanged: @escaping (String?) -> Void = { _ in },
        // NEU (Schritt 5): Feuert einmalig beim Loslassen eines Web-Links
        // oder einer Projekt-Referenz über der Leinwand – startet den
        // Zonen-ERSTELLUNGSMODUS (Overlay bleibt/erscheint, anschließendes
        // Rechteck-Ziehen folgt als separate Maus-Geste). Speichert NOCH
        // KEINE Zone (siehe Kommentar oben).
        onBeginZoneCreation: @escaping (PinboardZoneLink, String) -> Void = { _, _ in }
    ) -> some View {
        background {
            PinboardDropInteractionRepresentable(
                isTargetedForDrop: isTargetedForDrop,
                onDroppedImageURLs: onDroppedImageURLs,
                onZoneCreationHintChanged: onZoneCreationHintChanged,
                onBeginZoneCreation: onBeginZoneCreation
            )
        }
    }
}

private struct PinboardDropInteractionRepresentable: NSViewRepresentable {
    @Binding var isTargetedForDrop: Bool
    let onDroppedImageURLs: ([URL], CGPoint) -> Void
    let onZoneCreationHintChanged: (String?) -> Void
    let onBeginZoneCreation: (PinboardZoneLink, String) -> Void

    func makeNSView(context: Context) -> PinboardDropInteractionNSView {
        let view = PinboardDropInteractionNSView()
        // Gleicher Bugfix wie in PinboardCanvasInteractionView/
        // PinboardImageInteractionView/PinboardTextInteractionView: ohne
        // diese beiden Zeilen bekommt die View eine undurchsichtig weiße
        // Layer-Hintergrundfarbe.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        // NEU (Schritt 5): Registrierung zusätzlich für den eigenen
        // Projekt-Referenz-Pasteboard-Typ (siehe
        // `PinboardProjectReference.swift`) – `.fileURL`/`.URL` deckten
        // bereits seit Schritt 4 Datei- UND Web-URLs ab (siehe
        // `AssetInteractionNSView` in MultiFileDragHelper.swift für
        // dasselbe Registrierungsmuster).
        // GEÄNDERT (Bugfix "Drop passiert nichts"): `.cartauxProjectReference`
        // ist jetzt der pure, literale `NSPasteboard.PasteboardType`
        // (siehe `PinboardProjectReference.swift`), NICHT mehr von
        // `UTType.cartauxProjectReference.identifier` abgeleitet – siehe
        // dortiger Kommentar zum "dynamischen Identifier"-Problem ohne
        // Info.plist-Deklaration.
        view.registerForDraggedTypes([
            .fileURL,
            .URL,
            .cartauxProjectReference,
        ])
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: PinboardDropInteractionNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: PinboardDropInteractionNSView) {
        view.onDroppedImageURLs = onDroppedImageURLs
        view.onZoneCreationHintChanged = onZoneCreationHintChanged
        view.onBeginZoneCreation = onBeginZoneCreation
        // BUGFIX (Compile-Fehler "Referencing property 'wrappedValue'
        // requires wrapper 'Binding<Bool>'"): `isTargetedForDrop` (ohne
        // `$`) ist innerhalb dieser Struct bereits der ENTPACKTE `Bool`-
        // Wert, nicht das `Binding<Bool>` selbst – `.wrappedValue` darauf
        // ergibt daher keinen Sinn und kompiliert nicht. Das eigentliche
        // `Binding<Bool>` liefert nur `$isTargetedForDrop`. Zusätzlich
        // ist `PinboardDropInteractionRepresentable` ein Struct (Value
        // Type) – `self`/seine Properties lassen sich ohnehin nicht
        // direkt in einer `@escaping`-Closure erfassen. Deshalb hier das
        // Binding VOR der Closure in eine lokale Konstante ziehen (reines
        // Kopieren der Referenz-Semantik von `Binding`, kein `self`-
        // Capture mehr nötig) und innerhalb der Closure darüber zugreifen.
        let targetedBinding = $isTargetedForDrop
        view.onTargetedChanged = { targeted in
            // NEU: `draggingEntered`/`draggingUpdated`/`draggingExited`
            // laufen zwar bereits auf dem Main-Thread, ein `@State`-Update
            // wird aber lieber explizit in den nächsten Run-Loop-Zyklus
            // eingereiht (statt synchron mitten aus dem laufenden
            // AppKit-Callback heraus), um SwiftUIs "Modifying state during
            // view update, this will cause undefined behavior"-Warnung bei
            // ungünstigem Timing zuverlässig zu vermeiden.
            DispatchQueue.main.async {
                targetedBinding.wrappedValue = targeted
            }
        }
    }
}

private final class PinboardDropInteractionNSView: NSView {
    var onDroppedImageURLs: (([URL], CGPoint) -> Void)?
    var onZoneCreationHintChanged: ((String?) -> Void)?
    var onBeginZoneCreation: ((PinboardZoneLink, String) -> Void)?
    var onTargetedChanged: ((Bool) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateState(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateState(for: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetedChanged?(false)
        // NEU (Schritt 5, Nutzerfluss A/B Punkt 5 "Drag abbrechen"):
        // Verlässt der Drag das Fenster wieder, OHNE dass gedroppt wurde,
        // muss die Vorschau (Hinweistext im Erstellungs-Overlay)
        // verschwinden – anders als `onBeginZoneCreation` (siehe unten)
        // wurde hier ja noch NICHTS "committet", es gibt also nichts
        // aufzuräumen außer diese reine Vorschau.
        onZoneCreationHintChanged?(nil)
    }

    // NEU: Zusätzliches Aufräumen für den Fall, dass die Drag-Session
    // beendet wird, OHNE dass zuvor `draggingExited` auf DIESER View
    // gefeuert hat (z.B. Drop andernorts, oder Abbruch per Escape/
    // Loslassen außerhalb des Fensters) – Sicherheitsnetz, damit das
    // Highlight (`isTargetedForDrop`) bzw. der Hinweistext nie "hängen"
    // bleiben.
    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargetedChanged?(false)
        onZoneCreationHintChanged?(nil)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        containsAcceptableImageURLs(sender) || zoneCreationCandidate(for: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetedChanged?(false)

        // Bilddatei(en) -> unverändertes Verhalten aus Schritt 4, KEIN
        // Zonen-Erstellungsmodus.
        if let urls = fileURLs(from: sender) {
            let imageURLs = urls.filter { isImageFile($0) }
            if !imageURLs.isEmpty {
                onZoneCreationHintChanged?(nil)

                // NSView-Koordinaten haben ihren Ursprung unten links (y
                // wächst nach oben) – auf top-down spiegeln, exakt wie in
                // `PinboardCanvasInteractionView.rightMouseDown`, damit
                // das Ergebnis im selben Koordinatenraum liegt wie zuvor
                // die `location` von SwiftUIs `.dropDestination` (siehe
                // `ClientPinboardView.canvasPoint(fromViewPoint:)`, die
                // diesen Punkt unverändert weiterverarbeitet).
                let rawLocalPoint = convert(sender.draggingLocation, from: nil)
                let topDownPoint = CGPoint(x: rawLocalPoint.x, y: bounds.height - rawLocalPoint.y)

                onDroppedImageURLs?(imageURLs, topDownPoint)
                return true
            }
        }

        // NEU (Schritt 5): Web-Link oder Projekt-Referenz -> startet NUR
        // den Erstellungsmodus (Overlay + anschließendes separates
        // Rechteck-Ziehen), speichert selbst NOCH KEINE Zone. Die
        // Drop-Position wird dafür bewusst NICHT verwendet – die erste
        // Ecke des Rechtecks definiert der Nutzer gleich per eigenem,
        // neuen `mouseDown` (siehe Feature-Plan Abschnitt 5,
        // `PinboardZoneCreationInteractionView.swift`).
        if let candidate = zoneCreationCandidate(for: sender) {
            onZoneCreationHintChanged?(nil)
            onBeginZoneCreation?(candidate.link, candidate.hintText)
            return true
        }

        return false
    }

    // MARK: - Helpers

    private func updateState(for sender: NSDraggingInfo) -> NSDragOperation {
        if containsAcceptableImageURLs(sender) {
            onTargetedChanged?(true)
            onZoneCreationHintChanged?(nil)
            return .copy
        }
        if let candidate = zoneCreationCandidate(for: sender) {
            onTargetedChanged?(false)
            onZoneCreationHintChanged?(candidate.hintText)
            return .copy
        }
        onTargetedChanged?(false)
        onZoneCreationHintChanged?(nil)
        return []
    }

    /// NEU: Prüft testweise (OHNE zu droppen), ob die Pasteboard mindestens
    /// eine Bilddatei-URL enthält – exakt dieselbe Prüfung wie die
    /// bisherige `ClientPinboardView.isImageFile`, nur schon WÄHREND des
    /// Drags statt erst beim Loslassen.
    private func containsAcceptableImageURLs(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = fileURLs(from: sender) else { return false }
        return urls.contains { isImageFile($0) }
    }

    private func fileURLs(from sender: NSDraggingInfo) -> [URL]? {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
    }

    private func isImageFile(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// NEU (Schritt 5): Was auf der Pasteboard liegt, das (statt eines
    /// Bild-Drops) den Zonen-Erstellungsmodus auslösen würde – entweder
    /// ein externer Web-Link oder eine aus `ProjectListView` gezogene
    /// Projekt-Referenz. Bewusst als kleiner lokaler Typ statt direkt
    /// `PinboardZoneLink`, damit zusätzlich der fürs Overlay nötige
    /// Hinweistext (Domain bzw. Projektname) mitgeführt werden kann, ohne
    /// den WEITEREN Aufrufer (`ClientPinboardView`) mit dieser Ableitung
    /// zu belasten.
    private struct ZoneCreationCandidate {
        let link: PinboardZoneLink
        let hintText: String
    }

    private func zoneCreationCandidate(for sender: NSDraggingInfo) -> ZoneCreationCandidate? {
        // Projekt-Referenz zuerst prüfen: eine `PinboardProjectReference`
        // registriert zwar NUR ihren eigenen UTType, nicht `.URL` – die
        // Reihenfolge ist hier also nicht sicherheitskritisch, macht die
        // Priorität aber explizit (Projekt vor Web-Link, falls jemals
        // beide gleichzeitig auf derselben Pasteboard lägen).
        if let reference = projectReference(from: sender) {
            return ZoneCreationCandidate(
                link: .project(projectId: reference.projectId),
                hintText: reference.projectName
            )
        }
        if let (url, hintText) = webLink(from: sender) {
            return ZoneCreationCandidate(link: .url(url), hintText: hintText)
        }
        return nil
    }

    /// NEU (Schritt 5): Liest testweise (ohne zu droppen) eine
    /// `http`/`https`-URL von der Pasteboard – Datei-URLs (auch
    /// Bilddateien, die schon oben separat behandelt werden) werden
    /// bewusst ausgeschlossen, damit ein Bild-Drop niemals fälschlich als
    /// Web-Link erkannt wird.
    private func webLink(from sender: NSDraggingInfo) -> (URL, hintText: String)? {
        guard let urls = fileURLs(from: sender) else { return nil }
        guard let url = urls.first(where: { !$0.isFileURL && ($0.scheme == "http" || $0.scheme == "https") }) else {
            return nil
        }
        let hintText = url.host ?? url.absoluteString
        return (url, hintText)
    }

    /// NEU (Schritt 5): Liest testweise (ohne zu droppen) den eigenen
    /// `PinboardProjectReference`-Payload direkt als Rohdaten von der
    /// Pasteboard und dekodiert ihn manuell per `JSONDecoder` – SwiftUIs
    /// `.draggable(_:)`/`CodableRepresentation` kodiert `Transferable`-
    /// Payloads intern als JSON, das lässt sich also auch außerhalb des
    /// eigentlichen SwiftUI-`Transferable`-Mechanismus direkt aus der
    /// rohen `NSDraggingInfo`-Pasteboard lesen (siehe Feature-Plan
    /// Abschnitt 6 für den Hintergrund/Fallback, falls sich das beim
    /// Implementieren als nicht zuverlässig herausstellen sollte).
    private func projectReference(from sender: NSDraggingInfo) -> PinboardProjectReference? {
        guard let data = sender.draggingPasteboard.data(forType: .cartauxProjectReference) else { return nil }
        return try? JSONDecoder().decode(PinboardProjectReference.self, from: data)
    }
}
