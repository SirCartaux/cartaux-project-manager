//
//  ImageEditorFontCatalog.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Schriftenliste für die Textwerkzeuge.
//
//  ⚠️ WARUM FAMILIEN UND NICHT SCHNITTE:
//  In der Auswahlliste steht der Name der Schriftfamilie („Helvetica"),
//  nicht jeder einzelne Schnitt („Helvetica-BoldOblique") – das wären
//  mehrere tausend Einträge, in denen niemand etwas findet. Fett und Kursiv
//  sind eigene Schalter, und `ImageEditorContentRenderer.resolveFont`
//  sucht den passenden Schnitt über den Schriftmanager. Fehlt er, bleibt
//  die Grundschrift stehen.
//
//  ⚠️ DIE LISTE WIRD EINMAL GEBAUT UND GEHALTEN:
//  „Welche Schriften sind installiert" muss das System abfragen, und das
//  dauert. In der Auswahlliste würde es bei jedem Aufklappen erneut
//  anfallen.
//

import Foundation
// NEU (2026-10-12): `previewFont` gibt eine SwiftUI-`Font` zurück (`.system`,
// `.custom`) – ohne diesen Import ist `Font` nicht bekannt.
import SwiftUI
import AppKit

enum ImageEditorFontCatalog {

    /// Die Familien, wie sie im System installiert sind – einmal ermittelt.
    /// Das Bilden der Liste passiert ausdrücklich NICHT im `static let`
    /// selbst, weil das schon während des Programmstarts passieren könnte
    /// (siehe `PinboardFontMenuCache.shared.warmUp()` für dasselbe Muster).
    private static var cachedFamilies: [String]?

    static var families: [String] {
        if let cachedFamilies { return cachedFamilies }
        let list = NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        cachedFamilies = list
        return list
    }

    /// Der PostScript-Name des normalen Schnitts einer Familie. Das ist der
    /// Wert, der im Dokument gespeichert wird.
    static func postScriptName(forFamily family: String) -> String {
        let members = NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []
        // Jeder Eintrag ist [Name, PostScript-Name, Gewicht, Neigungsflag].
        // Der erste ist der normale Schnitt.
        if let first = members.first, first.count > 1, let name = first[1] as? String {
            return name
        }
        return family
    }

    /// Der Familienname zu einem gespeicherten PostScript-Namen – für die
    /// Anzeige in der Auswahlliste. Ist die Schrift nicht (mehr) installiert,
    /// wird der gespeicherte Name selbst angezeigt, damit die Einstellung
    /// nicht stillschweigend verschwindet.
    static func familyName(forPostScript postScriptName: String) -> String {
        if postScriptName.isEmpty { return "Systemschrift" }
        guard let font = NSFont(name: postScriptName, size: 12) else { return postScriptName }
        return font.familyName ?? postScriptName
    }

    /// Eine Vorschau-Schrift für die Liste – fällt bei fehlender Schrift auf
    /// die Systemschrift zurück, damit der Eintrag nicht verschwindet.
    static func previewFont(forFamily family: String, size: CGFloat = 12) -> Font {
        guard family != "Systemschrift" else { return .system(size: size) }
        let postScript = postScriptName(forFamily: family)
        return .custom(postScript, size: size)
    }
}
