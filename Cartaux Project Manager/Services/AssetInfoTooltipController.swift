//
//  AssetInfoTooltipController.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

/// NEU (Asset-Info-Tooltip): Zustandsautomat + Task-Verwaltung des
/// Info-Modus.
///
/// GEÄNDERT (Überarbeitung): Kein Hover-Popup mehr, sondern ein MODUS.
/// ⌘I schaltet ihn ein, ⌘I schaltet ihn wieder aus. Während er aktiv ist,
/// steht das Info-Panel fest in der Mitte der Detailansicht, alles darunter
/// ist leicht geblurt – und die Maus kann weiter frei über die Assets
/// fahren: Das jeweils gehoverte Asset füllt das Panel (ohne Hover:
/// „Keine Datei“).
///
/// LEBENSDAUER: bewusst PRO FENSTER, nicht app-weit wie
/// `TransferUploadManager` (siehe `Cartaux_Project_ManagerApp.swift`) –
/// `WindowGroup` erlaubt mehrere Fenster, und jedes hätte sonst denselben
/// Zustand. Lebt daher als `@State` in `ProjectDetailView` und wird von
/// dort per `.environment(...)` durchgereicht.
///
/// WICHTIG (Performance): Die Asset-Kacheln (`AssetItemView`,
/// `MasterAssetItemView`) RUFEN hier nur Methoden AUF, sie LESEN keine
/// Properties. Nur die Info-Überlagerung beobachtet diesen Controller –
/// würde eine Kachel z.B. `isActive` im Body lesen, würde jeder Hover die
/// gesamte Asset-Fläche neu rendern.
@MainActor
@Observable
final class AssetInfoTooltipController {

    // MARK: - Zustand

    /// Ob der Info-Modus gerade aktiv ist. ⌘I schaltet ihn um.
    private(set) var isActive = false

    /// Das Asset, dessen Daten gerade ANGEZEIGT werden. `nil` bedeutet:
    /// die Maus steht über keiner Datei → das Panel zeigt „Keine Datei“.
    private(set) var displayedAssetID: UUID?

    /// Basisdaten (Dateiname) – stehen sofort beim Wechsel.
    private(set) var basicMetadata: MediaMetadata?

    /// Vollständige Metadaten – `nil`, solange noch geladen wird
    /// (Shimmer-Zustand im Panel).
    private(set) var metadata: MediaMetadata?

    /// NEU: Vorschau für den Kopfbereich (aus dem bereits gecachten
    /// `AssetThumbnailProvider`). `nil`, solange sie lädt oder es keine
    /// gibt – die View zeigt dann einen Platzhalter.
    private(set) var thumbnail: NSImage?

    /// NEU (2026-09-30): Die Zusammenfassung, über der die Maus GERADE
    /// steht – ein Projekt, eine Rechnung oder ein Kunde.
    ///
    /// `nil` = keine. Dann zeigt das Panel wie bisher die Asset-Daten (bzw.
    /// „Keine Datei“). Sie hat bewusst VORRANG vor dem Asset: Wer über einer
    /// Listenzeile steht, will deren Zahlen sehen – nicht die der zuletzt
    /// überfahrenen Kachel.
    private(set) var summary: InfoSummary?

    // MARK: - Interna

    /// Das Asset, über dem die Maus GERADE steht. Voraussetzung dafür, dass
    /// ein Hover das angezeigte Asset wechseln kann.
    private var hoveredAssetID: UUID?
    private var hoveredURL: URL?

    // PERF: Reine Interna – KEINE View liest sie. Ohne
    // `@ObservationIgnored` zählt sie das `@Observable`-Makro zum
    // beobachteten Zustand, und jede Zuweisung löst die komplette
    // Observation-Benachrichtigung aus, obwohl sie niemand beobachtet.
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var hotkeyMonitor: AssetInfoHotkeyMonitor?

    /// Das Fenster, in dem dieses Panel tatsächlich lebt.
    ///
    /// GEÄNDERT (Bugfix): Wird von `AssetInfoOverlay` gemeldet und dafür
    /// gebraucht, die „Fenster wird inaktiv“-Benachrichtigung zu filtern
    /// (siehe `init`).
    ///
    /// Bewusst `weak`: Ein Fenster darf nicht dadurch am Leben gehalten
    /// werden, dass ein Controller es kennt. Und `@ObservationIgnored`,
    /// weil keine View diesen Wert liest.
    @ObservationIgnored private weak var hostWindow: NSWindow?

    // `nonisolated(unsafe)`, weil `deinit` bei einem `@MainActor`-Typ
    // NICHT actor-isoliert ist (kann von jedem Thread aus laufen, wenn das
    // letzte Objekt freigegeben wird) – ein direkter Zugriff auf eine
    // MainActor-isolierte Property wäre dort ein Compile-Fehler. Sicher,
    // weil der Wert nur einmal in `init` gesetzt und nur einmal in
    // `deinit` gelesen wird, keine gleichzeitige Mutation möglich ist.
    private nonisolated(unsafe) var resignKeyObserver: NSObjectProtocol?

    init() {
        // Fenster wird inaktiv -> Info-Modus weg.
        //
        // GEÄNDERT (Bugfix): `object: nil` fängt die Benachrichtigung ALLER
        // Fenster der App ab. Die App hat aber mehrere (Projektfenster UND
        // das Einstellungsfenster, siehe `SettingsView`) – wurde dort ein
        // Fenster inaktiv, schloss sich bisher auch hier der Info-Modus,
        // obwohl mit DIESEM Fenster nichts passiert war. Jetzt wird das
        // meldende Fenster gegen `hostWindow` geprüft.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let resigningWindow = notification.object as? NSWindow
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Ist das eigene Fenster bekannt und ist es NICHT das
                // meldende -> das geht uns nichts an.
                if let hostWindow = self.hostWindow,
                   let resigningWindow,
                   resigningWindow !== hostWindow {
                    return
                }
                self.forceHide()
            }
        }

        // ⌘I schaltet den Info-Modus ein/aus, Esc schließt ihn nur (siehe
        // `handleEscape`).
        //
        // GEÄNDERT (Bugfix „⌘I geht nach einer Suche nicht mehr"): Der
        // Monitor wird hier NICHT mehr angelegt – siehe
        // `startHotkeyMonitoring()`.
    }

    deinit {
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
    }

    // MARK: - Tastatur-Überwachung

    /// Legt den ⌘I-/Esc-Monitor an. Wird von `AssetInfoOverlay` beim
    /// Erscheinen aufgerufen.
    ///
    /// BUGFIX ("⌘I geht nach einer Suche plötzlich nicht mehr"): Vorher
    /// stand das im `init`. Der Anfangswert eines `@State` wird aber bei
    /// JEDEM Neuaufbau der View erneut ausgewertet, und die überzähligen
    /// Instanzen werden verworfen. Jede davon installierte einen eigenen,
    /// app-weiten Tastenmonitor. Solange eine solche verworfene Instanz
    /// noch nicht freigegeben war, lag IHR Monitor vor dem des sichtbaren
    /// Controllers – und weil `handleInfoHotkey` `true` (= „Event
    /// verbraucht“) zurückgibt, wurde ⌘I dort geschluckt, ohne dass je ein
    /// Panel erschien. Genau das sah aus, als funktioniere ⌘I nicht mehr.
    ///
    /// Durch die Kopplung an die Sichtbarkeit des Overlays kann ein nicht
    /// sichtbarer Controller gar keinen Monitor mehr besitzen.
    func startHotkeyMonitoring() {
        guard hotkeyMonitor == nil else { return }
        hotkeyMonitor = AssetInfoHotkeyMonitor(
            onHotkey: { [weak self] in
                self?.handleInfoHotkey() ?? false
            },
            onEscape: { [weak self] in
                self?.handleEscape() ?? false
            }
        )
    }

    /// Entfernt den Monitor wieder (das `deinit` des Monitors entfernt ihn
    /// beim System). Wird von `AssetInfoOverlay` beim Verschwinden
    /// aufgerufen.
    func stopHotkeyMonitoring() {
        hotkeyMonitor = nil
    }

    // MARK: - Fenster

    /// Meldet das Fenster, in dem das Panel angezeigt wird (aufgerufen von
    /// `AssetInfoOverlay`). Siehe `hostWindow`.
    func attach(window: NSWindow?) {
        guard window !== hostWindow else { return }
        hostWindow = window
    }

    // MARK: - Eingänge aus den Kacheln

    /// Einziger Hover-Eingang. Wird aus dem `onHoverInfo`-Callback von
    /// `.multiFileDrag(...)` aufgerufen (siehe `MultiFileDragHelper.swift`).
    ///
    /// Der Hover wechselt AUSSCHLIESSLICH das angezeigte Asset – er schaltet
    /// den Info-Modus weder ein noch aus (das macht ⌘I, siehe
    /// `handleInfoHotkey`). Ohne aktiven Modus ist das ein sehr billiger
    /// No-Op, weil nur zwei Werte gemerkt werden.
    ///
    /// - Parameter isFolderOrLink: Ordner und Links haben keine
    ///   Datei-Metadaten. Über ihnen zeigt das Panel deshalb den Leerzustand
    ///   „Keine Datei“ – genau wie über freier Fläche.
    func updateHover(
        _ hovering: Bool,
        assetID: UUID,
        url: URL?,
        isFolderOrLink: Bool,
        anchorFrame: CGRect,
        mousePoint: CGPoint = .zero
    ) {
        if hovering, !isFolderOrLink, let url {
            hoveredAssetID = assetID
            hoveredURL = url
            // Nur relevant, wenn der Modus offen ist – und nur, wenn es
            // wirklich ein ANDERES Asset ist (sonst würde bei jedem
            // Maus-Wackeln derselbe Datensatz neu geladen).
            if isActive, displayedAssetID != assetID {
                load(assetID: assetID, url: url)
            }
            return
        }

        // Kein Hover (mehr) bzw. ein Asset ohne Datei-Metadaten.
        if hoveredAssetID == assetID {
            hoveredAssetID = nil
            hoveredURL = nil
        }
        if isActive, displayedAssetID == assetID {
            clearDisplayed()
        }
    }

    /// NEU (2026-09-30): Bequemer Aufruf aus einem vorhandenen
    /// Hover-Callback heraus.
    ///
    /// ⚠️ WARUM MIT CLOSURE UND NICHT MIT EINER FERTIGEN ZUSAMMENFASSUNG:
    /// Die Zeilen und Überschriften, die das melden, haben ALLE schon einen
    /// Hover-Beobachter (für ihre eigene Hervorhebung). Es kommt also kein
    /// einziger zusätzlicher dazu – dafür läuft der Aufruf aber bei jedem
    /// Überfahren, auch wenn der Info-Modus GAR NICHT an ist. Deshalb wird
    /// die Zusammenfassung erst gebaut, wenn sie wirklich gebraucht wird.
    func reportHover(_ hovering: Bool, makeSummary: () -> InfoSummary) {
        guard isActive else {
            if summary != nil { summary = nil }
            return
        }
        reportSummary(hovering ? makeSummary() : nil)
    }

    /// NEU: Meldet die Zusammenfassung, über der die Maus steht (oder `nil`).
    func reportSummary(_ summary: InfoSummary?) {
        guard isActive else {
            self.summary = nil
            return
        }
        // Nur bei echter Änderung zuweisen: Die Zeilen melden bei jedem
        // Überfahren, und eine Zuweisung desselben Werts würde trotzdem
        // jedes Mal neu zeichnen lassen (SwiftUI vergleicht nicht).
        guard self.summary != summary else { return }
        self.summary = summary
    }

    /// ⌘I: schaltet den Info-Modus um.
    ///
    /// Rückgabe `true` = der Tastendruck wurde konsumiert. Grundsätzlich
    /// darf ⌘I konsumiert werden: Es hat in dieser App keine andere
    /// Bedeutung, und durchgereicht löste es nur den System-Beep aus.
    ///
    /// AUSNAHME (Bugfix „⌘I geht nicht mehr"): Gehört der Tastendruck
    /// einem ANDEREN Fenster der App, wird er NICHT konsumiert. Sonst
    /// könnte ein Controller aus einem Projekt-Fenster ohne Fokus das
    /// Event schlucken, während im fokussierten Fenster nichts passiert.
    /// (Die App kann mehrere Projektfenster haben, siehe `WindowGroup` –
    /// jedes hat seinen eigenen Controller und damit seinen eigenen
    /// Monitor.)
    ///
    /// Ist gar kein Fenster fokussiert (`NSApp.keyWindow == nil`),
    /// wird bewusst NICHT abgelehnt: Ein Ablehnen würde ⌘I in diesem
    /// Zustand komplett wirkungslos machen.
    @discardableResult
    func handleInfoHotkey() -> Bool {
        if let keyWindow = NSApp.keyWindow, let hostWindow, keyWindow !== hostWindow {
            return false
        }
        setActive(!isActive)
        return true
    }

    /// Esc: schließt den Info-Modus.
    ///
    /// Rückgabe `true` NUR, wenn der Modus auch wirklich offen war – nur dann
    /// darf der Monitor das Event konsumieren. Sonst würde Esc systemweit
    /// blockiert (QuickLook, Sheets, …).
    @discardableResult
    func handleEscape() -> Bool {
        guard isActive else { return false }
        setActive(false)
        return true
    }

    /// Harte Unterdrückung: Fenster inaktiv, Drag-Start, Kontextmenü,
    /// Umbenennen, QuickLook. Schaltet den Modus ab.
    func forceHide() {
        setActive(false)
    }

    // MARK: - Ablauf

    private func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active

        // Ausschalten: Auch die Zusammenfassung wegräumen. Sonst würde beim
        // nächsten Öffnen von ⌘I noch kurz die Zeile von vorhin stehen.
        if !active {
            summary = nil
            return
        }

        // Beim Einschalten sofort das gerade gehoverte Asset übernehmen –
        // steht die Maus über keiner Datei, bleibt es beim Leerzustand.
        if let assetID = hoveredAssetID, let url = hoveredURL {
            load(assetID: assetID, url: url)
        } else {
            clearDisplayed()
        }
    }

    /// Wechselt das angezeigte Asset und lädt dessen Daten. Wird bei einem
    /// weiteren Wechsel (`loadTask` gecancelt) automatisch verworfen.
    private func load(assetID: UUID, url: URL) {
        loadTask?.cancel()
        loadTask = nil

        displayedAssetID = assetID
        basicMetadata = .basic(for: url)
        metadata = nil
        thumbnail = nil

        let scopeRoot = BookmarkService.shared.overallFolderURL
        let kind = basicMetadata?.kind ?? .other
        let wantsThumbnail = kind == .video || kind == .image

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }

            await withTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor [weak self] in
                    let loaded = await MediaMetadataService.shared.metadata(
                        for: url,
                        securityScopeRoot: scopeRoot
                    )
                    guard !Task.isCancelled, let self else { return }
                    withAnimation(.easeOut(duration: 0.18)) { self.metadata = loaded }
                }

                if wantsThumbnail {
                    group.addTask { @MainActor [weak self] in
                        let image = await AssetThumbnailProvider.shared.thumbnail(for: url)
                        guard !Task.isCancelled, let self else { return }
                        withAnimation(.easeOut(duration: 0.2)) { self.thumbnail = image }
                    }
                }
            }
        }
    }

    /// Leerzustand: Die Maus steht über keiner (info-fähigen) Datei – das
    /// Panel zeigt dann „Keine Datei“.
    private func clearDisplayed() {
        loadTask?.cancel()
        loadTask = nil
        displayedAssetID = nil
        basicMetadata = nil
        metadata = nil
        thumbnail = nil
    }
}
