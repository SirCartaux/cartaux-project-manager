//
//  AssetInfoTooltipSettings.swift
//  Cartaux Project Manager
//


import AppKit

/// NEU (Asset-Info-Tooltip, Überarbeitung): Überwacht ⌘I (ein/aus) und Esc
/// (nur aus) und meldet die Tastendrücke an den Info-Controller des
/// jeweiligen Fensters.
///
/// HINWEIS zum Dateinamen: Diese Datei enthielt vorher den app-weiten
/// Ein/Aus-Schalter des Features (`AssetInfoTooltipSettings`), der per ⌘I
/// umgeschaltet wurde – standardmäßig AUS. Auf Wunsch entfällt dieser
/// Schalter komplett: Das Info-Menü wird jetzt direkt über ⌘I geöffnet,
/// während die Maus über einer Datei steht (siehe
/// `AssetInfoTooltipController.handleInfoHotkey()`). Der Inhalt der Datei
/// wurde deshalb ersetzt, der Dateiname blieb unverändert (ein Umbenennen
/// müsste zusätzlich im Xcode-Projekt nachgezogen werden).
///
/// WICHTIG (mehrere Fenster): `NSEvent.addLocalMonitorForEvents` ist
/// APP-WEIT, nicht pro Fenster. Damit bei zwei offenen Projekt-Fenstern
/// nicht beide einen Tooltip zeigen, bekommt JEDER Controller einen
/// eigenen Monitor; er reagiert aber nur, wenn er auch wirklich der
/// Controller des FOKUSSIERTEN Fensters ist (siehe
/// `AssetInfoTooltipController.handleInfoHotkey`).
///
/// WICHTIG (Lebensdauer): Der Monitor wird NICHT mehr im `init` des
/// Controllers angelegt, sondern erst, wenn das dazugehörige Overlay
/// tatsächlich sichtbar ist (`startHotkeyMonitoring()` /
/// `stopHotkeyMonitoring()`, aufgerufen aus `AssetInfoOverlay`).
///
/// GRUND (Bugfix „⌘I geht nach einer Suche nicht mehr"): `@State` legt
/// seinen Anfangswert bei JEDEM Neuaufbau der View erneut an und verwirft
/// die überzähligen Instanzen wieder. Jede davon installierte im `init`
/// einen eigenen Monitor. Solange so ein verworfener Controller noch nicht
/// freigegeben war, kam sein Monitor ZUERST an die Reihe – und da der
/// Rückgabewert `true` lautete, wurde ⌘I dort konsumiert, ohne dass
/// irgendwo ein Panel erschien. Der sichtbare Controller bekam das Event
/// nie zu sehen. Wird der Monitor an die Sichtbarkeit des Overlays
/// gekoppelt, kann ein nicht sichtbarer Controller gar keinen Monitor mehr
/// besitzen.
@MainActor
final class AssetInfoHotkeyMonitor {

    /// Wird bei jedem ⌘I-Druck aufgerufen. Rückgabe `true` = das Event
    /// wurde übernommen und soll konsumiert werden; `false` = unverändert
    /// weiterreichen.
    private let onHotkey: () -> Bool

    /// NEU: Wird bei Esc aufgerufen – ebenfalls `true` = konsumieren.
    private let onEscape: () -> Bool

    // Wie bei `AssetInfoTooltipController.resignKeyObserver`:
    // `nonisolated(unsafe)`, weil `deinit` bei einem `@MainActor`-Typ nicht
    // isoliert ist. Unkritisch, da der Monitor nur einmal in `init` gesetzt
    // und nur einmal in `deinit` entfernt wird.
    private nonisolated(unsafe) var keyMonitor: Any?

    init(onHotkey: @escaping () -> Bool, onEscape: @escaping () -> Bool) {
        self.onHotkey = onHotkey
        self.onEscape = onEscape

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // NEU: Esc schließt den Info-Modus. `keyCode 53` ist
            // `kVK_Escape` (AppKit bietet dafür keinen Swift-Namen).
            //
            // WICHTIG: Nur konsumieren, wenn der Modus wirklich offen war –
            // sonst würde Esc z. B. das Schließen von QuickLook oder eines
            // Sheets blockieren, was hier extrem störend wäre.
            if event.keyCode == 53 {
                return self.onEscape() ? nil : event
            }

            // Nur ⌘I OHNE weitere Modifier (Shift/Option/Control) – damit
            // bleibt z. B. ⌘⇧I unberührt.
            //
            // BUGFIX ("⌘I geht nach einer Suche plötzlich nicht mehr"):
            // Hier stand vorher ein EXAKTER Vergleich `flags == .command`.
            // `.deviceIndependentFlagsMask` enthält aber auch `.capsLock` –
            // war die Feststelltaste aktiv (z.B. weil beim Tippen einer
            // Suchanfrage Großbuchstaben gebraucht wurden), kam hier
            // `.command` zusammen mit `.capsLock` an, der Vergleich schlug
            // fehl und ⌘I verschwand lautlos. Jetzt wird gezielt geprüft,
            // was wirklich ausgeschlossen sein soll.
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command),
                  flags.isDisjoint(with: [.shift, .option, .control]),
                  event.charactersIgnoringModifiers?.lowercased() == "i"
            else { return event }

            // Nur konsumieren, wenn tatsächlich etwas geöffnet wurde –
            // andernfalls soll ⌘I unangetastet weiterlaufen.
            return self.onHotkey() ? nil : event
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }
}