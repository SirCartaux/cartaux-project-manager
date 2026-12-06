import SwiftUI
import AppKit

/// Merkt sich Größe und Position des Hauptfensters unter einem STABILEN
/// Schlüssel.
///
/// ⚠️ WARUM DAS NÖTIG IST: SwiftUI speichert Fenstergrößen normalerweise
/// unter einem Autosave-Namen, der aus der vollständigen Typ-Signatur des
/// WindowGroup-Inhalts gebildet wird. Sobald irgendwo im App-Start ein
/// `.environment(...)`, `.font(...)` oder ein ähnlicher Modifier
/// hinzukommt – was in diesem Projekt ständig passiert –, ändert sich
/// dieser Name. Der alte gespeicherte Rahmen wird dann nicht mehr gefunden,
/// und das Fenster startet wieder in seiner winzigen Standardgröße.
///
/// Diese Klasse löst das mit einem eigenen, unveränderlichen Schlüssel in
/// `UserDefaults` und einem unsichtbaren AppKit-Probe-View. Zusätzlich
/// bekommt das Fenster eine Mindestgröße, damit es nie wieder „ziemlich
/// verkleinert" aufwacht.
@MainActor
final class MainWindowFrameStore {
    static let shared = MainWindowFrameStore()

    private static let frameDefaultsKey = "CartauxProjectManager.mainWindowFrame"
    private static let autosaveName = "CartauxProjectManagerMainWindow"

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var saveTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    private init() {}

    /// Wird vom Probe-View gerufen, sobald das Hauptfenster existiert.
    func attach(to window: NSWindow) {
        guard self.window !== window else { return }

        // Alte Beobachter eines eventuell zuvor offenen Hauptfensters
        // entfernen – es darf immer nur ein Fenster gespeichert werden.
        removeObservers()
        self.window = window

        // Auch AppKits eigener Autosave-Mechanismus bekommt einen stabilen
        // Namen. Das ist die zweite Verteidigungslinie, falls die App einmal
        // ohne unseren eigenen Schlüssel startet.
        window.setFrameAutosaveName(Self.autosaveName)
        window.minSize = NSSize(width: 960, height: 620)

        // SwiftUI setzt seine endgültige Fenstergröße erst nach dem ersten
        // Layoutdurchlauf. Deshalb kurz warten, dann korrigieren.
        Task { @MainActor [weak self, weak window] in
            try? await Task.sleep(for: .milliseconds(140))
            guard let self, let window, self.window === window else { return }
            self.restoreFrame(for: window)
            self.installObservers(for: window)
        }
    }

    /// Erzwingt das sofortige Schreiben (z. B. beim Beenden).
    func saveNow() {
        guard let window else { return }
        saveFrame(window)
    }

    // MARK: - Wiederherstellen

    private func restoreFrame(for window: NSWindow) {
        // Im Vollbild nichts überschreiben. Beim nächsten normalen Start
        // gilt der zuletzt gespeicherte normale Rahmen.
        guard !window.styleMask.contains(.fullScreen) else { return }

        if let saved = storedFrame(), isValid(saved) {
            window.setFrame(saved, display: true)
            return
        }

        // Zweite Chance: AppKits eigener Autosave-Eintrag.
        if window.setFrameUsingName(Self.autosaveName), isValid(window.frame) {
            saveFrame(window)
            return
        }

        let fallback = defaultFrame(for: window)
        window.setFrame(fallback, display: true)
        saveFrame(window)
    }

    private func storedFrame() -> NSRect? {
        guard let raw = defaults.string(forKey: Self.frameDefaultsKey) else { return nil }
        let frame = NSRectFromString(raw)
        return frame.isEmpty ? nil : frame
    }

    /// Prüft, ob ein gespeicherter Rahmen noch benutzbar ist. Er muss groß
    /// genug sein und mindestens ein Stück auf einem angeschlossenen
    /// Bildschirm liegen – sonst wäre das Fenster nach einem Monitorwechsel
    /// unauffindbar.
    private func isValid(_ frame: NSRect) -> Bool {
        guard frame.width >= 900, frame.height >= 560 else { return false }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return true }
        return screens.contains { screen in
            let intersection = screen.visibleFrame.intersection(frame)
            return intersection.width >= 160 && intersection.height >= 120
        }
    }

    private func defaultFrame(for window: NSWindow) -> NSRect {
        let visible = (window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(max(1200, visible.width * 0.86), 1600)
        let height = min(max(760, visible.height * 0.86), 1000)
        let safeWidth = min(width, visible.width - 40)
        let safeHeight = min(height, visible.height - 40)
        return NSRect(
            x: visible.midX - safeWidth / 2,
            y: visible.midY - safeHeight / 2,
            width: safeWidth,
            height: safeHeight)
    }

    // MARK: - Speichern

    private func installObservers(for window: NSWindow) {
        removeObservers()
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleSave() }
            })

        observers.append(center.addObserver(
            forName: NSWindow.didMoveNotification,
            object: window,
            queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleSave() }
            })

        observers.append(center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.saveNow()
                    self?.removeObservers()
                }
            })

        observers.append(center.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                Task { @MainActor in self?.saveNow() }
            })
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func saveFrame(_ window: NSWindow) {
        // Vollbild-Rahmen sind für den nächsten Start unbrauchbar.
        guard !window.styleMask.contains(.fullScreen) else { return }
        guard window.frame.width > 0, window.frame.height > 0 else { return }
        defaults.set(NSStringFromRect(window.frame), forKey: Self.frameDefaultsKey)
        window.saveFrame(usingName: Self.autosaveName)
    }
}

/// Unsichtbarer AppKit-Anker im Hauptfenster. Mehr tut er nicht: Er meldet
/// sein `NSWindow` an `MainWindowFrameStore`.
struct MainWindowFrameProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ProbeView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ProbeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            MainWindowFrameStore.shared.attach(to: window)
        }
    }
}
