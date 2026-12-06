//
//  ExternalSearchService.swift
//  Cartaux Project Manager
//
//  NEU (YouTube-Suche, 2026-10-02): Suchanfragen nach draußen geben – in den
//  Standardbrowser.
//
//  ⚠️ WARUM NUR DER BROWSER UND (BISHER) NICHT DIE API: Die YouTube-Data-API
//  braucht einen Schlüssel und hat ein Tageskontingent von 100 Suchen. Für
//  „ich finde hier nichts, such mal draußen" ist der Browser der ehrlichere
//  Weg: kein Schlüssel, keine Kontingentfrage, und der Nutzer landet dort, wo
//  er ohnehin arbeiten würde. Die eingebettete Ergebnisliste ist eine eigene
//  Ausbaustufe (siehe Feature-Plan).
//
//  Bewusst an EINER Stelle: Es kommen weitere Ziele dazu (Epidemic, Freesound,
//  Pixabay) – die Adressen sollen nicht über mehrere Ansichten verstreut sein.
//

import Foundation
import AppKit

enum ExternalSearchService {

    /// Welche Suchmaschine draußen.
    enum Target {
        case youTube

        var displayName: String {
            switch self {
            case .youTube: return "YouTube"
            }
        }
    }

    /// Die Suchadresse für einen Begriff.
    ///
    /// Der Begriff wird über `URLComponents` eingesetzt – damit sind Leerzeichen,
    /// Umlaute, `&` und `#` korrekt kodiert. Zusammengebaute Zeichenketten
    /// („…?search_query=" + begriff) zerlegen sonst genau an diesen Zeichen.
    static func url(for query: String, target: Target = .youTube) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var components = URLComponents()
        switch target {
        case .youTube:
            components.scheme = "https"
            components.host = "www.youtube.com"
            components.path = "/results"
            components.queryItems = [URLQueryItem(name: "search_query", value: trimmed)]
        }
        return components.url
    }

    /// Öffnet die Suche im Standardbrowser.
    ///
    /// RÜCKGABE: `false`, wenn es nichts zu öffnen gab (leerer Begriff) – der
    /// Aufrufer kann dann darauf verzichten, seine Oberfläche zu ändern.
    @discardableResult
    static func open(query: String, target: Target = .youTube) -> Bool {
        guard let url = url(for: query, target: target) else { return false }
        // ⚠️ GEÄNDERT (2026-10-02): asynchron (siehe `ExternalOpener`) – der
        // Browser-Start blockierte sonst die Oberfläche.
        ExternalOpener.open(url)
        return true
    }
}

extension ExternalSearchService.Target {

    /// Der Name eines Marken-Assets in `Assets.xcassets`, falls es für dieses
    /// Ziel eines gibt.
    ///
    /// NEU (2026-10-02): YouTube hat ein eigenes Logo (roter Play-Button). In
    /// einer Liste ist das deutlicher als ein allgemeines Play-Symbol – und man
    /// erkennt sofort, wohin der Eintrag führt. Die Datei ist ein FARBIGES Logo
    /// und wird deshalb NICHT als Template gerendert.
    var brandIconName: String? {
        switch self {
        case .youTube: return "YouTube"
        }
    }

    /// Das Symbol für den Eintrag in der Liste – die Rückfallebene, falls
    /// `brandIconName` fehlt oder das Asset nicht im Bundle landet.
    var symbolName: String {
        switch self {
        case .youTube: return "play.rectangle"
        }
    }
}
