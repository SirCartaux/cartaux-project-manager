import AppKit
import Foundation

// MARK: - Gemeinsame Ereignis-Zuständigkeit

/// Eine EINZIGE, app-weite Stelle, die entscheidet, ob ein Tastatur- oder
/// Mausereignis einem Dokumenten-Viewer gehört.
///
/// WARUM DIESE KLASSE EXISTIERT: Die Asset-Suche und der globale
/// Datei-Drag-Beobachter sind lokale `NSEvent`-Monitore. Die Reihenfolge, in
/// der mehrere Monitore dasselbe Ereignis sehen, ist nicht garantiert. Würde
/// der Suchmonitor zuerst laufen, landete das „x" in der Asset-Suche, bevor
/// der Viewer es sieht; würde der Drag-Beobachter zuerst laufen, könnte er
/// unter einem sichtbaren Viewer einen dahinterliegenden Asset-Drag starten.
///
/// Deshalb fragen BEIDE Stellen dieselbe Prüfung, und der Viewer-Monitor
/// konsumiert das X. Dasselbe Ereignis-Objekt wird nur EINMAL behandelt –
/// auch wenn beide Monitore es sehen.
@MainActor
final class DocumentViewerInputRouter {

    static let shared = DocumentViewerInputRouter()

    private let canvases = NSHashTable<DocumentViewerCanvasView>.weakObjects()
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    /// Deduplizierung für den Fall, dass Such- und Viewer-Monitor dasselbe
    /// X-Ereignis sehen. Die Objektidentität ist hier die einzig
    /// verlässliche Kennung: Synthetische Tastenereignisse (z.B. aus
    /// UI-Tests) können dieselbe Event-Nummer und denselben Zeitstempel
    /// tragen, sind aber unterschiedliche Ereignisse.
    private var lastHandledEvent: NSEvent?
    private var consumedCloseKeyCode: UInt16?

    private init() {}

    // MARK: Registrierung

    func register(_ canvas: DocumentViewerCanvasView) {
        canvases.add(canvas)
        installMonitorsIfNeeded()
    }

    func unregister(_ canvas: DocumentViewerCanvasView) {
        canvases.remove(canvas)
        if canvases.allObjects.isEmpty {
            removeMonitors()
        }
    }

    private func installMonitorsIfNeeded() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handleKeyEventIfNeeded(event) ?? false
                } ? nil : event
            }
        }
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.bringViewerUnderPointerToFront(event)
                }
                return event
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        lastHandledEvent = nil
        consumedCloseKeyCode = nil
    }

    // MARK: Tastatur (X)

    /// Reine Tastenprüfung, ohne Fensterzustand – damit sie testbar bleibt.
    ///
    /// Nur das UNMODIFIZIERTE X: ⌘X (Ausschneiden), ⇧X, ⌥X und ⌃X bleiben
    /// unangetastet. Tastatur-Autorepeat wird ignoriert, damit Festhalten
    /// nicht mehrere Viewer untereinander schließt.
    static func isPlainCloseKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat else { return false }
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard event.modifierFlags.intersection(blocked).isEmpty else { return false }
        return event.charactersIgnoringModifiers?.lowercased() == "x"
    }

    /// `true` = Ereignis gehört einem Viewer und wurde verbraucht.
    ///
    /// Wird sowohl vom Suchmonitor in `ProjectDetailView` (VOR jeder
    /// Suchverarbeitung) als auch vom eigenen Monitor dieses Routers
    /// aufgerufen. Die Deduplizierung stellt sicher, dass auch bei
    /// ungünstiger Monitor-Reihenfolge nur EIN Viewer geschlossen wird.
    @discardableResult
    func handleKeyEventIfNeeded(_ event: NSEvent) -> Bool {
        if event.type == .keyUp {
            if consumedCloseKeyCode == event.keyCode { consumedCloseKeyCode = nil }
            return false
        }
        // Holding X must neither close the next viewer nor leak repeated Xs
        // into type-to-search after the first viewer has disappeared.
        if event.type == .keyDown, event.isARepeat, consumedCloseKeyCode == event.keyCode {
            return true
        }
        if event.type == .keyDown, !event.isARepeat { consumedCloseKeyCode = nil }
        guard Self.isPlainCloseKey(event) else { return false }

        // Dasselbe Ereignis kann von beiden Monitoren gesehen werden.
        if let lastHandledEvent, lastHandledEvent === event {
            return true
        }

        guard let window = event.window,
              window === NSApp.keyWindow,
              NSApp.modalWindow == nil,
              window.attachedSheet == nil,
              let canvas = canvas(for: window) else {
            return false
        }

        // Wird gerade in einem echten Eingabefeld getippt (z.B. Inline-
        // Umbenennen), gehört das X dem Text. Die schreibgeschützte
        // NSTextView EINES VIEWERS ist KEIN Field Editor und bleibt
        // ausdrücklich ausgenommen.
        if let responder = window.firstResponder as? NSTextView,
           responder.isFieldEditor {
            return false
        }

        // Die aktuelle Zeigerposition ist hier maßgeblich – nicht die
        // (oft veraltete) Position des Tastenereignisses.
        let point = window.mouseLocationOutsideOfEventStream
        guard let viewer = canvas.viewerContainer(atWindowPoint: point) else { return false }

        lastHandledEvent = event
        consumedCloseKeyCode = event.keyCode
        canvas.closeViewerFromKeyboard(viewer)
        return true
    }

    // MARK: Maus / Drag

    /// Wird vom globalen `FileDragController` gefragt: Liegt der Druck unter
    /// einem sichtbaren Viewer? Dann darf KEIN dahinterliegender Asset-Drag
    /// gestartet werden.
    func isPointOverViewer(window: NSWindow, pointInWindow: NSPoint) -> Bool {
        guard let canvas = canvas(for: window) else { return false }
        return canvas.viewerContainer(atWindowPoint: pointInWindow) != nil
    }

    func viewerIsFirstResponder(in window: NSWindow?) -> Bool {
        guard let window,
              let responder = window.firstResponder as? NSView else { return false }
        // Der Field-Editor eines echten Textfelds liegt als eigene View über
        // dem Feld und hat mit den Viewern nichts zu tun.
        if let textView = responder as? NSTextView, textView.isFieldEditor { return false }

        var view: NSView? = responder
        while let current = view {
            if current is DocumentViewerContainerView { return true }
            if current is DocumentViewerCanvasView { return true }
            view = current.superview
        }
        return false
    }

    private func bringViewerUnderPointerToFront(_ event: NSEvent) {
        guard let window = event.window,
              let canvas = canvas(for: window),
              let viewer = canvas.viewerContainer(atWindowPoint: event.locationInWindow) else { return }
        canvas.bringViewerToFront(viewer)
    }

    private func canvas(for window: NSWindow) -> DocumentViewerCanvasView? {
        canvases.allObjects.first { canvas in
            canvas.window === window && !canvas.isHiddenOrHasHiddenAncestor
        }
    }
}
