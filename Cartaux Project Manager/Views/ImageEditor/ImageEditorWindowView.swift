//
//  ImageEditorWindowView.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Das Editorfenster.
//
//  ⚠️ DER EDITOR IST EIN EIGENES FENSTER, KEIN BLATT.
//  Zuschneiden, Freistellen und Gestalten dauert – oft länger, als man
//  gerade denkt. Als Blatt läge die Projektübersicht die ganze Zeit
//  blockiert darunter; als Fenster kann man daneben weiterarbeiten (etwa die
//  Bildliste durchsehen) und die Arbeit später fortsetzen. Dasselbe Muster
//  benutzt die App beim Upload-Fenster.
//
//  ⚠️ AUFBAU:
//    Werkzeugleiste | Zeichenfläche (+ Platzhalterfeld) | Eigenschaften
//                                                      | Ebenenliste
//  Die Werkzeugleiste ist absichtlich nur eine schmale Spalte aus Symbolen –
//  sie soll der Zeichenfläche so wenig Platz wie möglich nehmen.
//

import SwiftUI
import AppKit

struct ImageEditorWindowView: View {

    let launch: ImageEditorLaunch

    @State private var session: ImageEditorSession
    @Environment(ProjectManager.self) private var projectManager

    @State private var showingTemplateGallery = false
    @State private var showingSizeDialog = false
    @State private var newWidth = 1920
    @State private var newHeight = 1080
    @State private var keyMonitor: Any?
    /// Das eigene Fenster – siehe `ImageEditorWindowProbe`.
    @State private var windowBox = ImageEditorWindowBox()

    @MainActor
    init(launch: ImageEditorLaunch) {
        self.launch = launch
        _session = State(initialValue: ImageEditorSession(launch: launch))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ImageEditorToolRail(session: session)
                Divider()
                canvasArea
                Divider()
                inspectorArea
                Divider()
                layersArea
            }
            .frame(minHeight: 380)

            Divider()
            statusBar
        }
        .disabled(session.isBusy)
        .frame(minWidth: 1020, minHeight: 620)
        .appAppearance()
        .font(.appFont(size: 13))
        .navigationTitle(session.document.title)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showingTemplateGallery) {
            ImageEditorTemplateGalleryView(session: session)
        }
        .alert("Leinwandgröße", isPresented: $showingSizeDialog) {
            TextField("Breite", value: $newWidth, format: .number)
            TextField("Höhe", value: $newHeight, format: .number)
            Button("Abbrechen", role: .cancel) {}
            Button("Übernehmen") {
                session.resizeCanvas(
                    to: CGSize(width: max(16, newWidth), height: max(16, newHeight)),
                    keepLayersCentered: false
                )
            }
        } message: {
            Text("Breite und Höhe in Pixeln. Die Ebenen bleiben, wo sie sind.")
        }
        .alert("Bildeditor", isPresented: Binding(
            get: { session.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { session.errorMessage = nil }
        } message: {
            Text(session.errorMessage ?? "")
        }
        .onAppear {
            session.projectManager = projectManager
            if session.hasLoaded { session.renderNow() }
            installKeyMonitor()
        }
        .task {
            session.projectManager = projectManager
            await session.load()
        }
        .background(ImageEditorWindowProbe(box: windowBox))
        .onDisappear {
            session.cancelRendering()
            removeKeyMonitor()
        }
    }

    // MARK: - Zeichenfläche

    private var canvasArea: some View {
        VStack(spacing: 0) {
            ImageEditorPlaceholderPanel(session: session)

            ZStack(alignment: .top) {
                // Der Rahmen meldet der Sitzung, wie viel Platz da ist –
                // Grundlage für „Einpassen" (siehe `session.fitZoom()`).
                GeometryReader { proxy in
                    ImageEditorCanvasView(session: session)
                        .onAppear {
                            session.canvasViewportSize = proxy.size
                            session.autoFitIfNeeded()
                        }
                        .onChange(of: proxy.size) { _, newValue in
                            session.canvasViewportSize = newValue
                            session.autoFitIfNeeded()
                        }
                }

                if session.tool == .crop {
                    cropBar
                        .padding(.top, 10)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .center) {
                if session.isBusy {
                    busyOverlay
                }
            }
        }
        .frame(minWidth: 360)
    }

    /// Die kleine Leiste beim Zuschneiden – mit den Formaten, die man
    /// wirklich braucht.
    private var cropBar: some View {
        HStack(spacing: 8) {
            Text("Zuschneiden")
                .font(.appFont(size: 11, weight: .semibold))

            ForEach(Self.cropPresets, id: \.0) { preset in
                Button(preset.0) {
                    session.cropToCanvasAspect(preset.1)
                }
                .controlSize(.small)
            }

            Divider().frame(height: 16)

            Button("Anwenden") {
                session.applyCrop()
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(session.pendingCropRect == nil)

            Button("Abbrechen") {
                session.pendingCropRect = nil
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.secondary.opacity(0.25), lineWidth: 1))
        .shadow(radius: 6, y: 2)
    }

    private static let cropPresets: [(String, Double)] = [
        ("16:9", 16.0 / 9.0),
        ("9:16", 9.0 / 16.0),
        ("1:1", 1),
        ("4:5", 4.0 / 5.0)
    ]

    private var busyOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(session.busyMessage ?? "Einen Moment …")
                .font(.appFont(size: 11))
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 12, y: 4)
    }

    // MARK: - Eigenschaften und Ebenen

    private var inspectorArea: some View {
        ImageEditorInspectorView(session: session)
            .frame(width: 296)
            .background(.bar)
    }

    private var layersArea: some View {
        ImageEditorLayersPanel(session: session)
            .frame(width: 232)
            .background(.bar)
    }

    // MARK: - Werkzeugleiste

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                session.undo()
            } label: {
                Label("Rückgängig", systemImage: "arrow.uturn.backward")
            }
            .disabled(!session.canUndo)
            .help(session.history.undoTitle.map { "Rückgängig: \($0)" } ?? "Rückgängig")

            Button {
                session.redo()
            } label: {
                Label("Wiederholen", systemImage: "arrow.uturn.forward")
            }
            .disabled(!session.canRedo)
            .help(session.history.redoTitle.map { "Wiederholen: \($0)" } ?? "Wiederholen")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Bilder hinzufügen …") { session.importImagesWithPanel() }
                Button("Bild aus Zwischenablage einfügen") { session.pasteImage() }
            } label: {
                Label("Hinzufügen", systemImage: "photo.badge.plus")
            }
            .help("Bilder als neue Ebenen hinzufügen · ⌘V zum Einfügen")

            Menu {
                ForEach(ImageEditorSession.CanvasAlignment.allCases) { alignment in
                    Button(alignment.title) { session.alignSelection(to: alignment) }
                }
            } label: {
                Label("Ausrichten", systemImage: "align.horizontal.center")
            }
            .disabled(!session.selectedLayers.contains { !$0.isLocked })
            .help("Auswahl als Gruppe an der Leinwand ausrichten")

            // Zoom
            Menu {
                Button("Einpassen") { session.fitToViewport() }
                Button("Tatsächliche Größe") { session.zoom = 1 }
                Divider()
                ForEach([0.25, 0.5, 1.0, 2.0, 4.0], id: \.self) { value in
                    Button("\(Int(value * 100)) %") { session.zoom = value }
                }
            } label: {
                Label("\(Int((session.zoom * 100).rounded())) %", systemImage: "magnifyingglass")
            }
            .help("Vergrößerung")

            Button {
                showingTemplateGallery = true
            } label: {
                Label("Vorlagen", systemImage: "rectangle.on.rectangle.angled")
            }
            .help("Vorlagen verwalten und das aktuelle Bild als Vorlage speichern")

            Menu {
                Button("Leinwandgröße …") {
                    newWidth = Int(session.document.canvasSize.width)
                    newHeight = Int(session.document.canvasSize.height)
                    showingSizeDialog = true
                }
                Divider()
                Button("Einpassen") {
                    session.fitToViewport()
                }
            } label: {
                Label("Bild", systemImage: "rectangle.on.rectangle")
            }

            Button {
                if session.launch.hasProjectTarget { Task { await session.saveToProject() } }
                else { session.exportWithPanel() }
            } label: {
                Label("Speichern", systemImage: "square.and.arrow.down")
            }
            .help(session.launch.hasProjectTarget
                  ? "Das Bild in den Projektordner schreiben"
                  : "Bild als Datei speichern")

            Menu {
                Button("Speichern unter …") {
                    session.exportWithPanel()
                }
                Button("Als Kopie im Projekt speichern") {
                    Task { await session.saveToProject(overwriteSource: false) }
                }
                .disabled(!session.launch.hasProjectTarget)
            } label: {
                Label("Exportieren", systemImage: "square.and.arrow.up")
            }
        }
    }

    // MARK: - Fußzeile

    private var statusBar: some View {
        HStack(spacing: 10) {
            Text("\(session.document.pixelWidth) × \(session.document.pixelHeight) px")
                .monospacedDigit()

            Text("·")
            Text("\(session.document.layers.count) Ebene(n)")
                .monospacedDigit()

            if let message = session.statusMessage {
                Text("·")
                Text(message)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(hintText)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .font(.appFont(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    /// Ein wechselnder Bedienhinweis – man soll die wichtigsten Griffe
    /// entdecken, ohne ein Handbuch zu lesen.
    private var hintText: String {
        switch session.tool {
        case .select: return "⇧/⌘-Klick: Mehrfachauswahl · ⇧ beim Skalieren: proportional · ⇧ beim Drehen: 15° · ⌘0: Einpassen"
        case .crop: return "Aufziehen für den Ausschnitt · Enter: Anwenden · Esc: Abbrechen"
        case .magicWand: return "Auf die Fläche klicken, die weg soll"
        case .eraser: return "Über den Bereich malen, der weg soll"
        case .restore: return "Über den Bereich malen, der zurückkommen soll"
        case .text: return "Auf die Fläche klicken und schreiben"
        case .shape: return "Aufziehen für die Form"
        case .pen: return "Klicken setzt Punkte · Klicken und ziehen erzeugt Kurven · Enter schließt den Pfad · Esc verwirft"
        case .eyedropper: return "Klicken nimmt die Farbe auf"
        }
    }

    // MARK: - Tastatur

    /// ⚠️ EIN SYSTEMWEITER TASTENBEOBACHTER, KEIN `.onKeyPress`:
    /// `.onKeyPress` bekommt nur Ereignisse, solange die Ansicht den Fokus
    /// hat. Im Editor wechselt der Fokus aber ständig (Textfelder,
    /// Ebenenliste, Zeichenfläche) – die Tastenkürzel würden dann je nach
    /// Fokus mal greifen und mal nicht. Der Beobachter läuft dagegen für das
    /// ganze Fenster, und er kann Ereignisse, die er nicht braucht,
    /// unverändert weiterreichen.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ⚠️ NUR für das EIGENE Fenster zuständig sein. Bei zwei offenen
            // Editorfenstern sehen beide Beobachter jede Taste; ohne diese
            // Prüfung würde die Rücknahme im einen Fenster das Dokument im
            // anderen verändern. `NSApp.keyWindow` wäre hier falsch – das ist
            // das gerade aktive Fenster, nicht zwingend unseres.
            guard let hostWindow = windowBox.window, event.window === hostWindow else { return event }
            guard hostWindow.attachedSheet == nil else { return event }
            // Speichern funktioniert auch während der Texteingabe. Alle
            // anderen Textkürzel (Auswahl, Kopieren, Rücknahme) bleiben nativ.
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "s" {
                return handleKey(event) ? nil : event
            }
            // Solange ein Textfeld die Eingabe hat, gehören Buchstaben dorthin.
            if let responder = event.window?.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }
            return handleKey(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard !session.isBusy else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasCommand = modifiers.contains(.command)
        let hasShift = modifiers.contains(.shift)

        // ⌘-Kürzel
        if hasCommand {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z":
                if hasShift { session.redo() } else { session.undo() }
                return true
            case "s":
                if hasShift {
                    session.exportWithPanel()
                } else if session.launch.hasProjectTarget {
                    Task { await session.saveToProject() }
                } else {
                    session.exportWithPanel()
                }
                return true
            case "v":
                session.pasteImage()
                return true
            case "d":
                session.duplicateSelection()
                return true
            case "a":
                session.selectedLayerIDs = Set(session.document.layers.map { $0.id })
                return true
            case "0":
                session.fitToViewport()
                return true
            case "1":
                session.zoom = 1
                return true
            case "+", "=":
                session.zoom = min(8, session.zoom * 1.25)
                return true
            case "-":
                session.zoom = max(0.01, session.zoom / 1.25)
                return true
            default:
                break
            }
            return false
        }

        switch event.keyCode {
        case 51, 117: // Rücktaste, Entf
            if let layer = session.selectedLayer, case .pen = layer.content, session.selectedPenNodeID != nil {
                session.deleteSelectedPenNode(layerID: layer.id)
            } else {
                session.deleteSelection()
            }
            return true

        case 53: // Esc
            if session.isDrawingPenPath {
                session.cancelPenDraft()
            } else if session.pendingCropRect != nil {
                session.pendingCropRect = nil
            } else if session.textEditingLayerID != nil {
                session.textEditingLayerID = nil
                session.tool = .select
            } else {
                session.clearSelection()
            }
            return true

        case 36, 76: // Enter
            if session.tool == .crop, session.pendingCropRect != nil {
                session.applyCrop()
                return true
            }
            if session.isDrawingPenPath {
                session.commitPenDraft()
                return true
            }
            return false

        case 123: // Pfeil links
            session.nudgeSelection(dx: hasShift ? -10 : -1, dy: 0)
            return true
        case 124:
            session.nudgeSelection(dx: hasShift ? 10 : 1, dy: 0)
            return true
        case 125:
            session.nudgeSelection(dx: 0, dy: hasShift ? 10 : 1)
            return true
        case 126:
            session.nudgeSelection(dx: 0, dy: hasShift ? -10 : -1)
            return true

        default:
            break
        }

        // Werkzeugkürzel (ohne Zusatztaste)
        guard modifiers.isEmpty || modifiers == .shift,
              let character = event.charactersIgnoringModifiers?.first?.lowercased().first else {
            return false
        }
        if let tool = ImageEditorTool.allCases.first(where: { $0.shortcut == character }) {
            session.tool = tool
            if tool != .pen, session.isDrawingPenPath {
                session.commitPenDraft()
            }
            return true
        }

        return false
    }
}
