//
//  ImageEditorColor.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Farbe, Füllung und Füllmodus des Bildeditors.
//
//  ⚠️ WARUM EIGENE FARB-/FÜLLTYPEN UND NICHT `NSColor`/`Color`:
//  Das Dokument wird als JSON gespeichert (Vorlagen, siehe
//  `ImageEditorTemplateStore`). `NSColor`/SwiftUIs `Color` sind zwar
//  kodierbar, aber formatabhängig – ein über einen Farbraum deklariertes
//  `Color` schreibt beim einen Rechner einen anderen JSON-Block als beim
//  anderen. Ein einfacher RGBA-Wert mit festen Komponenten ist dagegen
//  stabil, vergleichbar (`Hashable` – der Rücknahme-Stapel des Editors
//  vergleicht Dokumente) und direkt in `CGColor`/`Color` übersetzbar.
//

import SwiftUI
import AppKit

// MARK: - Farbe

/// Eine Farbe als vier Komponenten (0 … 1) im sRGB-Farbraum.
nonisolated struct ImageEditorColor: Codable, Hashable, Sendable {

    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Alle Komponenten auf denselben Wert – für Graustufen und Weiß/Schwarz.
    static func white(_ value: Double = 1, alpha: Double = 1) -> ImageEditorColor {
        ImageEditorColor(red: value, green: value, blue: value, alpha: alpha)
    }

    static let black = ImageEditorColor(red: 0, green: 0, blue: 0)
    static let white = ImageEditorColor(red: 1, green: 1, blue: 1)
    static let clear = ImageEditorColor(red: 0, green: 0, blue: 0, alpha: 0)

    /// Akzentfarbe der App – Startwert für neue Text-/Formebenen. Bewusst
    /// erst beim Lesen aufgelöst, damit das Dokument nicht von einer
    /// Systemeinstellung abhängt.
    static var accent: ImageEditorColor {
        ImageEditorColor(nsColor: .controlAccentColor) ?? ImageEditorColor(red: 0.16, green: 0.5, blue: 0.96)
    }

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// `nil`, wenn die Farbe nicht in sRGB darstellbar ist (z. B. eine
    /// Musterfarbe aus dem Systemfarbwähler) – dann bleibt die bisherige
    /// Farbe lieber stehen, statt auf Schwarz zurückzufallen.
    init?(nsColor: NSColor) {
        guard let converted = nsColor.usingColorSpace(.sRGB) else { return nil }
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// Multipliziert die Deckkraft – für Effekte, die zusätzlich zur eigenen
    /// Deckkraft noch eine Regler-Deckkraft haben (Schein, Kontur).
    func withAlpha(_ newAlpha: Double) -> ImageEditorColor {
        var copy = self
        copy.alpha = newAlpha
        return copy
    }
}

// MARK: - Füllung

/// Ein linearer Verlauf über die Bounding-Box der Ebene.
nonisolated struct ImageEditorGradient: Codable, Hashable, Sendable {

    var startColor: ImageEditorColor
    var endColor: ImageEditorColor
    /// Richtung in Grad: 0 = von links nach rechts, 90 = von oben nach unten.
    var angle: Double

    init(
        startColor: ImageEditorColor = ImageEditorColor(red: 1, green: 0.84, blue: 0.35),
        endColor: ImageEditorColor = ImageEditorColor(red: 0.94, green: 0.36, blue: 0.16),
        angle: Double = 90
    ) {
        self.startColor = startColor
        self.endColor = endColor
        self.angle = angle
    }
}

/// Womit eine Form oder ein Pfad gefüllt wird.
nonisolated enum ImageEditorFill: Codable, Hashable, Sendable {

    case none
    case solid(ImageEditorColor)
    case gradient(ImageEditorGradient)

    var isNone: Bool {
        if case .none = self { return true }
        return false
    }

    /// Die eine Farbe, die die Oberfläche als Farbfeld anzeigt. Bei einem
    /// Verlauf ist das der Anfangswert – so verhält sich der Farbwähler in
    /// der Bedienleiste wie in Photoshop, wo das Farbfeld den Verlauf
    /// stellvertretend zeigt.
    var representativeColor: ImageEditorColor {
        switch self {
        case .none: return .clear
        case .solid(let color): return color
        case .gradient(let gradient): return gradient.startColor
        }
    }

    static func solidRGB(_ red: Double, _ green: Double, _ blue: Double, alpha: Double = 1) -> ImageEditorFill {
        .solid(ImageEditorColor(red: red, green: green, blue: blue, alpha: alpha))
    }
}

// MARK: - Füllmodus

/// Wie eine Ebene mit dem darunter liegenden Bild verrechnet wird.
///
/// Bewusst dieselbe Auswahl wie in Photoshop & Co. – die Namen sind dort
/// eingeführt und müssen nicht neu gelernt werden. `cgBlendMode` bildet
/// jeden Fall 1:1 auf den Modus ab, den Core Graphics zum Zeichnen benutzt.
nonisolated enum ImageEditorBlendMode: String, Codable, CaseIterable, Identifiable, Sendable {

    case normal
    case multiply
    case screen
    case overlay
    case darken
    case lighten
    case colorDodge
    case colorBurn
    case softLight
    case hardLight
    case difference
    case exclusion
    case hue
    case saturation
    case color
    case luminosity

    var id: String { rawValue }

    var cgBlendMode: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .colorDodge: return .colorDodge
        case .colorBurn: return .colorBurn
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiplizieren"
        case .screen: return "Negativ multiplizieren"
        case .overlay: return "Überlagern"
        case .darken: return "Abdunkeln"
        case .lighten: return "Aufhellen"
        case .colorDodge: return "Farbig abwedeln"
        case .colorBurn: return "Farbig nachbelichten"
        case .softLight: return "Weiches Licht"
        case .hardLight: return "Hartes Licht"
        case .difference: return "Differenz"
        case .exclusion: return "Ausschließen"
        case .hue: return "Farbton"
        case .saturation: return "Sättigung"
        case .color: return "Farbe"
        case .luminosity: return "Luminanz"
        }
    }

    /// Die Modi, die in der Praxis die meisten Fälle abdecken – stehen oben
    /// im Auswahlmenü, der Rest folgt nach einem Trenner.
    static let common: [ImageEditorBlendMode] = [
        .normal, .multiply, .screen, .overlay, .softLight, .lighten, .darken
    ]

    static let advanced: [ImageEditorBlendMode] = [
        .colorDodge, .colorBurn, .hardLight, .difference, .exclusion,
        .hue, .saturation, .color, .luminosity
    ]
}
