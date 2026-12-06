//
//  ImageEditorSession.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Der Zustand eines Editorfensters.
//
//  ⚠️ WARUM DANEBEN UND NICHT IN DER ANSICHT:
//  Die Ansicht (`ImageEditorWindowView`) soll beschreiben, WIE es aussieht.
//  Was ein Klick auf „Hintergrund entfernen" fachlich bedeutet (Maske
//  berechnen, in das Dokument schreiben, Rücknahmeschritt anlegen, neu
//  zeichnen) gehört nicht in eine `body`-Kette – sonst wird sie so lang,
//  dass der Swift-Typ-Prüfer daran scheitert (genau das ist in diesem
//  Projekt bei `ProjectDetailView` schon passiert, siehe dortige
//  Kommentare). Alles Fachliche steht deshalb hier, die Ansichten rufen nur
//  noch auf.
//

import Foundation
import CoreGraphics
import SwiftUI
import Observation

@Observable
@MainActor
final class ImageEditorSession {

    // MARK: - Daten

    var document: ImageEditorDocument
    let launch: ImageEditorLaunch

    let imageStore = ImageEditorImageStore()
    let templateStore: ImageEditorTemplateStore
    let history = ImageEditorHistory()

    /// Wird von der Ansicht gesetzt: zum Eintragen des Ergebnisses in das
    /// Projekt und zum Auflösen der Bilddateien.
    var projectManager: ProjectManager?
    var projectFolder: URL?

    /// Der Name, unter dem zuletzt gespeichert wurde. Nach dem ersten
    /// Speichern zeigt das Fenster auf DIESE Datei – sonst würde jedes
    /// weitere Speichern eine neue Kopie anlegen, weil `launch`
    /// unveränderlich ist.
    var savedFileName: String?
    var hasLoaded = false

    // MARK: - Oberflächenzustand

    var selectedLayerIDs: Set<UUID> = []
    var tool: ImageEditorTool = .select
    /// Ausschnitt, der gerade gesetzt wird (Zuschneiden) – noch nicht
    /// angewandt.
    var pendingCropRect: CGRect?
    var zoom: CGFloat = 1
    /// Die Größe des Bereichs, in dem die Zeichenfläche dargestellt wird –
    /// von der Ansicht per `GeometryReader` gemeldet. Wird für „Einpassen"
    /// gebraucht: Ohne die tatsächlich verfügbare Fläche ließe sich nicht
    /// ausrechnen, welcher Maßstab ein Bild vollständig zeigt.
    var canvasViewportSize: CGSize = .zero
    /// Wurde schon einmal eingepasst? Der erste Einpasslauf soll nur einmal
    /// stattfinden – danach hat der Nutzer seinen Maßstab selbst gewählt und
    /// soll ihn nicht durch ein Fenstergrößen-Ereignis verlieren.
    var didAutoFit = false
    var statusMessage: String?
    var errorMessage: String?
    var isBusy = false
    var busyMessage: String?

    /// Das zuletzt gezeichnete Bild. Alle Ansichten zeigen DIESES Bild –
    /// die Vorschau ist damit immer genau das, was auch gespeichert würde.
    private(set) var renderedImage: CGImage?

    // MARK: - Werkzeug-Einstellungen (gelten für NEU erzeugte Ebenen)

    var activeColor: ImageEditorColor = .accent
    var fillColor: ImageEditorColor = .accent
    var usesGradientFill = false
    var gradient = ImageEditorGradient()
    var shapeKind: ImageEditorShapeKind = .roundedRectangle
    var shapeCornerRadius: Double = 28
    var shapePolygonSides = 6
    var shapeStarPoints = 5
    var shapeStarInnerRatio: Double = 0.45
    var shapeStrokeWidth: Double = 0
    var shapeStrokeColor: ImageEditorColor = .white
    var textDefaults = ImageEditorTextContent.default
    var penStrokeWidth: Double = 8

    /// Zauberstab
    var wandTolerance: Double = 0.22
    var wandContiguous = true

    /// Pinsel (Radierer/Wiederherstellen)
    var brushRadius: Double = 70
    var brushHardness: Double = 0.65

    /// Stift-Werkzeug
    var penDraft: ImageEditorPenContent?
    var selectedPenNodeID: UUID?
    /// Welcher Teil eines Stützpunkts bewegt wird (siehe
    /// `ImageEditorPenHandle`).
    var selectedPenHandle: ImageEditorPenHandle = .point

    /// Textbearbeitung in der Zeichenfläche (Doppelklick auf eine Textebene).
    var textEditingLayerID: UUID?

    // MARK: - Freistellung „live"

    /// Während eines Pinselstrichs wird in diesem Feld gemalt. Erst beim
    /// Loslassen wird daraus eine PNG-Maske im Dokument (und damit EIN
    /// Rücknahmeschritt) – siehe `ImageEditorSession+Mask.swift`.
    var liveMaskBuffer: [UInt8]?
    var liveMaskSize: CGSize = .zero
    var liveMaskLayerID: UUID?
    /// Ist die Vorschau der Maske neu zu bauen?
    var liveMaskImage: CGImage?

    // MARK: - Anlegen

    init(launch: ImageEditorLaunch, templateStore: ImageEditorTemplateStore? = nil) {
        self.launch = launch
        self.templateStore = templateStore ?? ImageEditorTemplateStore()
        self.document = ImageEditorDocument(canvasSize: ImageEditorDocument.defaultCanvasSize)
        if let width = launch.initialWidth, let height = launch.initialHeight {
            document.canvasSize = CGSize(width: max(16, width), height: max(16, height))
        }
    }

    // MARK: - Ausgewählte Ebene

    var selectedLayer: ImageEditorLayer? {
        document.layers.last { selectedLayerIDs.contains($0.id) }
    }

    var selectedImageLayer: ImageEditorLayer? {
        guard let layer = selectedLayer, case .image = layer.content else { return nil }
        return layer
    }

    /// Darf die aktuell gewählte Ebene verändert werden? Gesperrte Ebenen
    /// und eine leere Auswahl verhindern jede Bearbeitung – mit einer
    /// verständlichen Meldung statt eines stillen Nichtstuns.
    func requireEditableLayer(for action: String) -> ImageEditorLayer? {
        guard let layer = selectedLayer else {
            statusMessage = "Für „\(action)“ muss zuerst eine Ebene ausgewählt sein."
            return nil
        }
        guard !layer.isLocked else {
            statusMessage = "Die Ebene „\(layer.name)“ ist gesperrt."
            return nil
        }
        return layer
    }

    // MARK: - Verändern mit Rücknahme

    /// Die eine Stelle, über die das Dokument verändert wird.
    ///
    /// `record: false` ist für laufende Handlungen (Ziehen einer Ebene,
    /// Schieberegler): Erst beim Loslassen wird EIN Schritt daraus. Der
    /// Rücknahmestapel kennt dann den Zug als Ganzes, nicht 200 Einzelschritte.
    func mutate(name: String, record: Bool = true, _ change: (inout ImageEditorDocument) -> Void) {
        if record || (pendingTextEditName != nil && name != pendingTextEditName && name != "Textgröße anpassen") {
            flushPendingTextEdit()
        }
        change(&document)
        if record {
            history.commit(document, name: name)
        }
        scheduleRender()
    }

    /// Schließt eine laufende Handlung ab (siehe `mutate(record: false)`).
    func endMutation(name: String) {
        history.commit(document, name: name)
        scheduleRender()
    }

    // MARK: - Tippen aufzeichnen

    private var textCommitTask: Task<Void, Never>?
    private var pendingTextEditName: String?

    var canUndo: Bool { history.canUndo || history.hasChanges(document) }
    var canRedo: Bool { history.canRedo && !history.hasChanges(document) }

    func flushPendingTextEdit() {
        textCommitTask?.cancel()
        textCommitTask = nil
        guard let name = pendingTextEditName else { return }
        pendingTextEditName = nil
        history.commit(document, name: name)
    }

    /// Fasst eine Tipp-Serie zu EINEM Rücknahmeschritt zusammen.
    ///
    /// ⚠️ WARUM ES DAS BRAUCHT: Beim Schreiben in einem Textfeld wird das
    /// Dokument mit jeder Taste geändert – ein Rücknahmeschritt je Buchstabe
    /// wäre unbrauchbar („⌘Z" würde einen Buchstaben löschen). Ein
    /// Textfeld meldet aber kein „ich bin fertig", deshalb wird hier eine
    /// kurze Ruhepause abgewartet: Nach etwa einer Sekunde ohne Tastendruck
    /// gilt der Schreibvorgang als abgeschlossen und wird als EIN Schritt
    /// aufgezeichnet. Wer sofort danach etwas anderes tut, bekommt denselben
    /// Effekt – die nächste bestätigte Handlung schiebt ihn ohnehin in die
    /// Vergangenheit.
    func scheduleHistoryCommit(name: String, delay: Duration = .milliseconds(900)) {
        textCommitTask?.cancel()
        pendingTextEditName = name
        textCommitTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.flushPendingTextEdit()
        }
    }

    // MARK: - Zoom

    /// Der Maßstab, bei dem das ganze Bild in den sichtbaren Bereich passt.
    ///
    /// ⚠️ Bewusst NIE über 1: Ein kleines Bild (ein 200 × 200-Logo)
    /// vergrößert darzustellen, sähe pixelig aus und täuschte eine Auflösung
    /// vor, die es nicht hat. Vergrößern bleibt eine bewusste Entscheidung
    /// über das Zoom-Menü.
    func fitZoom() -> CGFloat {
        let viewport = canvasViewportSize
        guard viewport.width > 112, viewport.height > 112,
              document.canvasSize.width > 1, document.canvasSize.height > 1 else { return zoom }
        // 56 Punkte Rand auf jeder Seite, wie in ImageEditorCanvasView.
        let scale = min(
            (viewport.width - 112) / document.canvasSize.width,
            (viewport.height - 112) / document.canvasSize.height
        )
        return min(max(scale, 0.01), 1)
    }

    /// „Einpassen" – der Maßstab, bei dem alles sichtbar ist.
    func fitToViewport() {
        zoom = fitZoom()
    }

    /// Einmal beim Öffnen einpassen. Folgeaufrufe tun nichts (siehe
    /// `didAutoFit`).
    func autoFitIfNeeded() {
        guard !didAutoFit, canvasViewportSize.width > 112, canvasViewportSize.height > 112 else { return }
        didAutoFit = true
        fitToViewport()
    }

    // MARK: - Zeichnen

    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private let previewRenderer = ImageEditorPreviewRenderer()
    @ObservationIgnored private var renderPending = false
    @ObservationIgnored private var renderEpoch: UInt64 = 0

    /// One worker per editor, with at most one pending latest document.
    /// Continuing gestures cannot grow a queue of expensive frames.
    func scheduleRender() {
        renderPending = true
        guard renderTask == nil else { return }
        renderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self else { return }
            while self.renderPending, !Task.isCancelled {
                self.renderPending = false
                let epoch = self.renderEpoch
                let snapshot = self.document
                let liveMask = self.currentLiveMask()
                let image = await self.previewRenderer.render(
                    document: snapshot, images: self.imageStore.cachedImages(),
                    projectFolder: self.projectFolder,
                    accessURL: BookmarkService.shared.overallFolderURL,
                    liveMask: liveMask
                )
                guard !Task.isCancelled else { break }
                // Undo/load invalidate the in-flight frame. Ordinary gestures may
                // display completed frames in order while the latest one is pending.
                if epoch == self.renderEpoch { self.renderedImage = image }
            }
            self.renderTask = nil
            if self.renderPending { self.scheduleRender() }
        }
    }

    func renderNow() {
        renderEpoch &+= 1
        scheduleRender()
    }

    func cancelRendering() {
        renderEpoch &+= 1
        renderPending = false
        renderTask?.cancel()
    }

    /// Useful for callers that require the final preview rather than an intermediate frame.
    func waitForPreview() async { await renderTask?.value }

    private var liveMaskFingerprint: Data?

    func setLiveMaskFingerprint(_ fingerprint: Data?) {
        liveMaskFingerprint = fingerprint
        if fingerprint == nil { liveMaskImage = nil }
    }

    private func currentLiveMask() -> ImageEditorPreviewRenderer.LiveMask? {
        guard let id = liveMaskLayerID, let buffer = liveMaskBuffer,
              let layer = document.layer(withID: id), case .image(let content) = layer.content,
              let data = content.cutoutMask, data == liveMaskFingerprint else { return nil }
        return .init(layerID: id, data: data, alpha: buffer, size: liveMaskSize)
    }

    /// Zeichnet in voller Auflösung – für Speichern und Export. Bewusst
    /// GETRENNT vom Vorschaubild: Die Vorschau ist verkleinert, das Ergebnis
    /// darf es nicht sein.
    func renderFullResolution() -> CGImage? {
        let resolver = imageStore.preloadedResolver(for: document, projectFolder: projectFolder)
        return ImageEditorRenderEngine.render(document: document, scale: 1, resolver: resolver)
    }

    func renderFullResolutionAsync() async -> CGImage? {
        await previewRenderer.render(document: document, images: imageStore.cachedImages(),
            projectFolder: projectFolder, accessURL: BookmarkService.shared.overallFolderURL,
            scale: 1)
    }

    // MARK: - Ebenen anlegen

    /// Fügt eine neue Ebene oben ein und wählt sie aus.
    @discardableResult
    func insert(_ layer: ImageEditorLayer, name: String, record: Bool = true) -> UUID {
        mutate(name: name, record: record) { document in
            document.append(layer)
        }
        selectedLayerIDs = [layer.id]
        tool = .select
        return layer.id
    }

    func addTextLayer(at center: CGPoint, text: String = "Text") {
        var content = textDefaults
        content.text = text
        // Ein frisch gesetzter Text steht in der aktuellen Farbe der
        // Werkzeugleiste – so ist „Farbe wählen, dann Text setzen" möglich.
        content.color = activeColor
        let size = ImageEditorContentRenderer.naturalSize(for: .text(content))
            ?? CGSize(width: 400, height: 120)
        let layer = ImageEditorLayer(
            center: center,
            size: size,
            content: .text(content)
        )
        insert(layer, name: "Textebene hinzufügen")
        textEditingLayerID = layer.id
    }

    func addShapeLayer(rect: CGRect) {
        let bounded = rect.width < 4 || rect.height < 4
            ? CGRect(x: rect.midX - 160, y: rect.midY - 110, width: 320, height: 220)
            : rect

        var content = ImageEditorShapeContent()
        content.kind = shapeKind
        content.cornerRadius = shapeCornerRadius
        content.polygonSides = shapePolygonSides
        content.starPoints = shapeStarPoints
        content.starInnerRatio = shapeStarInnerRatio
        content.fill = currentFill
        content.strokeColor = shapeStrokeColor
        content.strokeWidth = shapeStrokeWidth

        let layer = ImageEditorLayer(
            center: CGPoint(x: bounded.midX, y: bounded.midY),
            size: bounded.size,
            content: .shape(content)
        )
        insert(layer, name: "Form hinzufügen")
    }

    func addImageLayer(image: CGImage, source: ImageEditorImageSource, centered: Bool = true, record: Bool = true) {
        let pixelSize = CGSize(width: image.width, height: image.height)
        imageStore.store(image, for: source)

        var fitted = pixelSize
        if centered {
            // Höchstens 85 % der Leinwand – ein eingefügtes Bild soll
            // sichtbar IM Bild liegen und nicht darüber hinausragen.
            let maxWidth = document.canvasSize.width * 0.85
            let maxHeight = document.canvasSize.height * 0.85
            let factor = min(1, min(maxWidth / pixelSize.width, maxHeight / pixelSize.height))
            fitted = CGSize(width: pixelSize.width * factor, height: pixelSize.height * factor)
        }

        var content = ImageEditorImageContent(source: source, pixelSize: pixelSize)
        // Ein per Bilddatei geöffnetes Bild ist immer der Austauschplatz
        // schlechthin.
        content.isReplaceable = true

        let layer = ImageEditorLayer(
            center: CGPoint(x: document.canvasSize.width / 2, y: document.canvasSize.height / 2),
            size: fitted,
            content: .image(content),
            role: .imageSlot
        )
        insert(layer, name: "Bild hinzufügen", record: record)
    }

    /// Die aktuell eingestellte Füllung (einfarbig oder Verlauf).
    var currentFill: ImageEditorFill {
        usesGradientFill ? .gradient(gradient) : .solid(fillColor)
    }

    // MARK: - Auswahl und Anordnung

    func selectLayer(id: UUID, extending: Bool = false) {
        flushPendingTextEdit()
        textEditingLayerID = nil
        if extending {
            if selectedLayerIDs.contains(id) { selectedLayerIDs.remove(id) }
            else { selectedLayerIDs.insert(id) }
        } else {
            selectedLayerIDs = [id]
        }
        // Ein Ebenenwechsel beendet eine laufende Stift-Skizze.
        penDraft = nil
        selectedPenNodeID = nil
    }

    func clearSelection() {
        flushPendingTextEdit()
        textEditingLayerID = nil
        selectedLayerIDs = []
    }

    var selectedLayers: [ImageEditorLayer] {
        document.layers.filter { selectedLayerIDs.contains($0.id) }
    }

    /// Verschieben per Pfeiltasten (mit Umschalttaste um 10 Punkte, wie in
    /// jedem Bildprogramm).
    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        let targets = selectedLayers.filter { !$0.isLocked }
        guard !targets.isEmpty else { return }
        mutate(name: "Ebene verschieben", record: false) { document in
            for layer in targets {
                guard var updated = document.layer(withID: layer.id) else { continue }
                updated.center = CGPoint(x: updated.center.x + dx, y: updated.center.y + dy)
                document.update(updated)
            }
        }
        endMutation(name: "Ebene verschieben")
    }

    func duplicateSelection() {
        let ids = selectedLayers.map(\.id)
        guard !ids.isEmpty else { return }
        var newSelection: Set<UUID> = []
        mutate(name: "Ebene duplizieren") { document in
            for id in ids {
                if let copyID = document.duplicateLayer(id: id) {
                    newSelection.insert(copyID)
                }
            }
        }
        selectedLayerIDs = newSelection
    }

    func deleteSelection() {
        let ids = Set(selectedLayers.filter { !$0.isLocked }.map(\.id))
        guard !ids.isEmpty else { return }
        mutate(name: ids.count > 1 ? "Ebenen löschen" : "Ebene löschen") { document in
            for id in ids { document.removeLayer(id: id) }
        }
        selectedLayerIDs.subtract(ids)
        pruneSelection()
        setLiveMaskFingerprint(nil)
        liveMaskBuffer = nil
        liveMaskLayerID = nil
    }

    func bringSelectionForward() {
        moveSelectedLayers(forward: true)
    }

    func sendSelectionBackward() {
        moveSelectedLayers(forward: false)
    }

    private func moveSelectedLayers(forward: Bool) {
        let ids = Set(selectedLayers.filter { !$0.isLocked }.map(\.id))
        guard !ids.isEmpty else { return }
        mutate(name: forward ? "Ebenen nach oben" : "Ebenen nach unten") { document in
            guard document.layers.count > 1 else { return }
            // Nur mit ungewählten Nachbarn tauschen; der Abstand innerhalb
            // einer ausgewählten Gruppe bleibt erhalten, auch am Stapelrand.
            let indices = forward
                ? Array((0..<(document.layers.count - 1)).reversed())
                : Array(1..<document.layers.count)
            for index in indices {
                let neighbor = index + (forward ? 1 : -1)
                if ids.contains(document.layers[index].id),
                   !ids.contains(document.layers[neighbor].id),
                   !document.layers[neighbor].isLocked {
                    document.layers.swapAt(index, neighbor)
                }
            }
        }
    }

    func toggleVisibility(layerID: UUID) {
        guard var layer = document.layer(withID: layerID) else { return }
        layer.isVisible.toggle()
        mutate(name: layer.isVisible ? "Ebene einblenden" : "Ebene ausblenden") { document in
            document.update(layer)
        }
    }

    func toggleLock(layerID: UUID) {
        guard var layer = document.layer(withID: layerID) else { return }
        layer.isLocked.toggle()
        mutate(name: layer.isLocked ? "Ebene sperren" : "Ebene entsperren") { document in
            document.update(layer)
        }
    }

    // MARK: - Rücknahme

    func undo() {
        flushPendingTextEdit()
        history.commit(document, name: "Bearbeitung")
        guard let restored = history.undo() else {
            statusMessage = "Es gibt nichts zurückzunehmen."
            return
        }
        document = restored
        // Eine laufende Pinselmaske gehört zum alten Zustand und muss weg.
        discardLiveMask()
        pruneSelection()
        renderNow()
        statusMessage = "Rückgängig: \(history.redoTitle ?? "Änderung")"
    }

    func redo() {
        flushPendingTextEdit()
        history.commit(document, name: "Bearbeitung")
        guard let restored = history.redo() else {
            statusMessage = "Es gibt nichts wiederherzustellen."
            return
        }
        document = restored
        discardLiveMask()
        pruneSelection()
        renderNow()
        statusMessage = "Wiederhergestellt"
    }

    /// Verwirft alles aus der Auswahl, was es nicht mehr gibt (nach einer
    /// Rücknahme oder einem Löschen).
    private func pruneSelection() {
        selectedLayerIDs = selectedLayerIDs.filter { document.layer(withID: $0) != nil }
        if let id = textEditingLayerID, document.layer(withID: id) == nil {
            textEditingLayerID = nil
        }
        if let id = selectedPenNodeID,
           let penLayer = selectedLayer,
           case .pen(let pen) = penLayer.content,
           !pen.nodes.contains(where: { $0.id == id }) {
            self.selectedPenNodeID = nil
        }
    }

    // MARK: - Zuschneiden

    func applyCrop() {
        guard let rect = pendingCropRect else { return }
        mutate(name: "Zuschneiden") { document in
            document.crop(to: rect)
        }
        pendingCropRect = nil
        tool = .select
        fitToViewport()
        statusMessage = "Zugeschnitten auf \(document.pixelWidth) × \(document.pixelHeight)"
    }

    func cropToCanvasAspect(_ aspect: Double) {
        guard aspect.isFinite, aspect > 0 else { return }
        let canvas = document.canvasSize
        let width = canvas.width
        let height = width / aspect
        let rect: CGRect
        if height <= canvas.height {
            rect = CGRect(x: 0, y: (canvas.height - height) / 2, width: width, height: height)
        } else {
            let adjustedWidth = canvas.height * aspect
            rect = CGRect(x: (canvas.width - adjustedWidth) / 2, y: 0, width: adjustedWidth, height: canvas.height)
        }
        pendingCropRect = rect
    }

    func resizeCanvas(to size: CGSize, keepLayersCentered: Bool) {
        mutate(name: "Leinwandgröße ändern") { document in
            document.canvasSize = size
            if keepLayersCentered { document.centerAllLayers() }
        }
    }

    // MARK: - Ebene setzen (mit fertig aufbereitetem Inhalt)

    /// Ersetzt die Auswahl durch genau eine Ebene – die bequemste Art, aus
    /// einer Werkzeug-Einstellung ein Ergebnis zu machen.
    func selectOnly(layerID: UUID) {
        selectedLayerIDs = [layerID]
    }
}
