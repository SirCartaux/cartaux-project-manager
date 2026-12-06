//
//  PinboardFontMenuCache.swift
//  Cartaux Project Manager
//


//
//  PinboardFontMenuCache.swift
//  Cartaux Project Manager
//

import AppKit
// Für `CTFontManagerCopyAvailableFontFamilyNames` / `CTFontCreateWith-
// FontDescriptor` – siehe `buildEntries()` unten.
import CoreText

// MARK: - Schriftarten-Liste fürs Pinnwand-Kontextmenü

/// NEU (Performance + Schriftvorschau): Einmal pro Programmlauf ermittelte
/// Liste aller installierten Schriftfamilien, jeweils zusammen mit der
/// passenden `NSFont`, in der ihr Name im Kontextmenü gezeichnet wird
/// (siehe `PinboardTextInteractionView.rightMouseDown`).
///
/// Warum eine eigene Datei/Klasse statt eines `static let` direkt in
/// `PinboardTextInteractionNSView`: Jene Klasse ist `private`, wäre vom
/// App-Start aus (siehe `Cartaux_Project_ManagerApp.onAppear`) also gar
/// nicht erreichbar. Genau dort soll das Aufbauen der Liste aber im
/// Hintergrund angestoßen werden, damit sie beim ersten Rechtsklick auf
/// einen Pinnwand-Text längst fertig ist.
///
/// Hintergrund: `availableFontFamilies` abzufragen, alphabetisch zu
/// sortieren und für jede der (je nach Mac schnell mehreren hundert)
/// Familien eine Font-Instanz zu erzeugen, dauert spürbar. Bisher
/// passierte das bei JEDEM Rechtsklick erneut, sichtbar als kurze
/// Verzögerung, bevor das Menü aufging.
final class PinboardFontMenuCache: @unchecked Sendable {

    /// Eine Schriftfamilie plus die fertige Font-Instanz für die
    /// Menü-Darstellung ihres eigenen Namens.
    struct Entry {
        let familyName: String
        /// In dieser Schrift wird der Name im Menü gezeichnet – bei
        /// Familien, die die Buchstaben ihres eigenen Namens gar nicht
        /// darstellen können (Symbol-/Icon-Schriften wie Wingdings, oder
        /// Schriften ohne lateinische Zeichen), bewusst die normale
        /// Menüschrift, damit der Eintrag lesbar bleibt. Siehe
        /// `canRender(_:with:)` unten.
        let menuFont: NSFont
    }

    static let shared = PinboardFontMenuCache()
    private init() {}

    /// Schriftgröße der Menüeinträge. Bewusst etwas größer als die
    /// Standard-Menüschrift, weil eine Schriftvorschau bei sehr kleiner
    /// Größe kaum noch unterscheidbar ist.
    private static let menuFontSize: CGFloat = 14

    // Der Zugriff kann sowohl vom Main Thread (Rechtsklick) als auch von
    // der Warmup-Aufgabe im Hintergrund (siehe `warmUp()`) kommen –
    // deshalb ein simples Lock um den zwischengespeicherten Wert.
    private let lock = NSLock()
    private var cachedEntries: [Entry]?

    /// Die fertige, alphabetisch sortierte Liste. Beim ALLERERSTEN Zugriff
    /// wird sie aufgebaut (und dauert entsprechend), danach ist es ein
    /// reiner Rückgabewert. Ist `warmUp()` beim App-Start gelaufen, trifft
    /// der erste Rechtsklick die bereits fertige Liste an.
    var entries: [Entry] {
        lock.lock()
        if let cachedEntries {
            lock.unlock()
            return cachedEntries
        }
        lock.unlock()

        let built = Self.buildEntries()

        lock.lock()
        // Doppelt gebaut (falls Warmup und Rechtsklick sich exakt
        // überschneiden) ist unkritisch – das Ergebnis ist identisch,
        // gespeichert wird einfach das zuletzt fertige.
        cachedEntries = built
        lock.unlock()
        return built
    }

    /// Stößt den Aufbau der Liste im Hintergrund an. Wird beim App-Start
    /// aufgerufen (siehe `Cartaux_Project_ManagerApp`), damit die Arbeit
    /// in die Zeit fällt, in der ohnehin der Startbildschirm liegt, statt
    /// beim ersten Rechtsklick auf einen Pinnwand-Text.
    ///
    /// Mehrfaches Aufrufen ist unschädlich (der zweite Aufruf findet die
    /// Liste bereits fertig vor).
    func warmUp() {
        Task.detached(priority: .utility) { [self] in
            _ = entries
        }
    }

    // MARK: - Aufbau

    /// WICHTIG – CoreText statt `NSFontManager`: `NSFontManager` ist
    /// AppKit und nicht für die Nutzung außerhalb des Main Threads
    /// gedacht, dieser Aufbau soll aber ausdrücklich im Hintergrund laufen
    /// (siehe `warmUp()`). `CTFontManagerCopyAvailableFontFamilyNames`
    /// liefert dieselben Familiennamen, ist thread-sicher und zudem
    /// schneller. `NSFont` und `CTFont` sind "toll-free bridged", die
    /// erzeugten Instanzen lassen sich also unverändert als `NSFont` im
    /// Menü verwenden.
    private static func buildEntries() -> [Entry] {
        let familyNames = (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).sorted()
        let fallbackFont = NSFont.menuFont(ofSize: menuFontSize)

        return familyNames.map { family in
            let descriptor = CTFontDescriptorCreateWithAttributes(
                [kCTFontFamilyNameAttribute: family] as CFDictionary
            )
            let font = CTFontCreateWithFontDescriptor(descriptor, menuFontSize, nil) as NSFont

            return Entry(
                familyName: family,
                menuFont: canRender(family, with: font) ? font : fallbackFont
            )
        }
    }

    /// Prüft, ob `string` in `font` überhaupt darstellbar ist – also ob es
    /// für JEDES Zeichen einen echten Glyphen gibt. Ohne diese Prüfung
    /// erschienen Symbol-Schriften (Wingdings & Co.) im Menü als Reihe
    /// unleserlicher Symbole oder leerer Kästchen, und man könnte sie
    /// nicht mehr auswählen, ohne vorher zu raten.
    private static func canRender(_ string: String, with font: NSFont) -> Bool {
        let characters = Array(string.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        // Gibt `false` zurück, sobald auch nur ein Zeichen keinen Glyphen
        // in dieser Schrift hat.
        return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
    }
}