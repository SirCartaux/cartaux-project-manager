//
//  ImageEditorEffects.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die „Ebeneneffekte" (in Photoshop „Blending
//  Options"): Schlagschatten, Schein (außen/innen), Kontur und Prägung.
//
//  ⚠️ WARUM JEDER EFFEKT EIN `isEnabled` HAT STATT OPTIONAL ZU SEIN:
//  Ein Effekt wird in der Oberfläche über ein Häkchen ein- und
//  ausgeschaltet. Wäre er optional, würde das Ausschalten die Einstellungen
//  wegwerfen (Farbe, Weichzeichnung, Abstand) – beim Wiedereinschalten
//  stünde wieder der Standardwert da. Genau das kennt man von Photoshop
//  anders: Einmal eingestellt, bleibt es erhalten.
//

import Foundation

// MARK: - Schlagschatten

nonisolated struct ImageEditorShadow: Codable, Hashable, Sendable {

    var isEnabled: Bool = false
    var color: ImageEditorColor = ImageEditorColor(red: 0, green: 0, blue: 0, alpha: 0.55)
    /// Weichzeichnung in Dokumentpixeln.
    var blur: Double = 18
    var offsetX: Double = 0
    var offsetY: Double = 10
    /// Wie weit der Schatten vor dem Weichzeichnen anwächst (in Pixeln).
    var spread: Double = 0

    static let `default` = ImageEditorShadow()
}

// MARK: - Schein

nonisolated struct ImageEditorGlow: Codable, Hashable, Sendable {

    var isEnabled: Bool = false
    var color: ImageEditorColor = ImageEditorColor(red: 1, green: 0.86, blue: 0.35, alpha: 0.85)
    var blur: Double = 22
    /// Wie weit der Schein anwächst (in Pixeln) – das „Ausbreiten" aus
    /// Photoshop. Ohne diesen Wert wirkt ein Schein hinter einer harten
    /// Kante immer etwas dünn.
    var spread: Double = 4

    static let outerDefault = ImageEditorGlow()
    static let innerDefault = ImageEditorGlow(
        color: ImageEditorColor(red: 1, green: 1, blue: 1, alpha: 0.8),
        blur: 14,
        spread: 3
    )
}

// MARK: - Kontur

/// Auf welcher Seite der Kante die Kontur sitzt.
nonisolated enum ImageEditorStrokePosition: String, Codable, CaseIterable, Identifiable, Sendable {

    case outer
    case center
    case inner

    var id: String { rawValue }

    var title: String {
        switch self {
        case .outer: return "Außen"
        case .center: return "Zentriert"
        case .inner: return "Innen"
        }
    }
}

nonisolated struct ImageEditorStroke: Codable, Hashable, Sendable {

    var isEnabled: Bool = false
    var color: ImageEditorColor = .white
    var width: Double = 4
    var position: ImageEditorStrokePosition = .outer

    static let `default` = ImageEditorStroke()
}

// MARK: - Prägung (Bevel & Emboss)

nonisolated enum ImageEditorBevelStyle: String, Codable, CaseIterable, Identifiable, Sendable {

    case innerBevel
    case outerBevel
    case emboss
    case pillowEmboss

    var id: String { rawValue }

    var title: String {
        switch self {
        case .innerBevel: return "Innenliegende Prägung"
        case .outerBevel: return "Außenliegende Prägung"
        case .emboss: return "Relief"
        case .pillowEmboss: return "Relief nach innen"
        }
    }
}

nonisolated struct ImageEditorBevel: Codable, Hashable, Sendable {

    var isEnabled: Bool = false
    var style: ImageEditorBevelStyle = .innerBevel
    /// Tiefe 0 … 1 – wie stark Licht und Schatten ausfallen.
    var depth: Double = 0.6
    /// Größe der Fase in Dokumentpixeln.
    var size: Double = 10
    /// Lichtrichtung in Grad (120° = Licht von links oben, wie in Photoshop).
    var angle: Double = 120
    /// Höhe der Lichtquelle 0 … 1 – beeinflusst den Kontrast der Fase.
    var altitude: Double = 0.5
    var highlightColor: ImageEditorColor = ImageEditorColor(red: 1, green: 1, blue: 1, alpha: 0.75)
    var shadowColor: ImageEditorColor = ImageEditorColor(red: 0, green: 0, blue: 0, alpha: 0.75)

    static let `default` = ImageEditorBevel()
}

// MARK: - Alle Effekte einer Ebene

/// Die vollständige Effekt-Einstellung einer Ebene. Die Reihenfolge, in der
/// gezeichnet wird, entspricht Photoshop: Schatten und äußerer Schein liegen
/// UNTER dem Inhalt, innerer Schein, Kontur und Prägung darüber (siehe
/// `ImageEditorRenderEngine.applyEffects`).
nonisolated struct ImageEditorEffects: Codable, Hashable, Sendable {

    var dropShadow = ImageEditorShadow.default
    var outerGlow = ImageEditorGlow.outerDefault
    var stroke = ImageEditorStroke.default
    var innerGlow = ImageEditorGlow.innerDefault
    var bevel = ImageEditorBevel.default
    /// Innenschatten („Inner Shadow") – optisch ein Schatten, der von der
    /// Kante nach innen fällt; deshalb dieselbe Struktur wie der Schein.
    var innerShadow = ImageEditorShadow(
        color: ImageEditorColor(red: 0, green: 0, blue: 0, alpha: 0.6),
        blur: 12,
        offsetX: 0,
        offsetY: 4
    )

    static let none = ImageEditorEffects()

    /// Ist überhaupt ein Effekt eingeschaltet? Wird als Abkürzung im
    /// Zeichenkern benutzt, um die (teure) Core-Image-Kette zu überspringen.
    var hasAnyEffect: Bool {
        dropShadow.isEnabled || outerGlow.isEnabled || stroke.isEnabled
            || innerGlow.isEnabled || innerShadow.isEnabled || bevel.isEnabled
    }

    /// Kurzfassung für die Ebenenliste – „fx" mit Anzahl, wie man es aus
    /// Photoshop kennt.
    var enabledCount: Int {
        var count = 0
        if dropShadow.isEnabled { count += 1 }
        if outerGlow.isEnabled { count += 1 }
        if stroke.isEnabled { count += 1 }
        if innerGlow.isEnabled { count += 1 }
        if innerShadow.isEnabled { count += 1 }
        if bevel.isEnabled { count += 1 }
        return count
    }
}
