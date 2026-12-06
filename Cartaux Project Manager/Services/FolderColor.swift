import SwiftUI

/// NEU: Kuratierte Farbpalette für automatisch eingefärbte Ordner.
///
/// Bewusst ein eigener Typ getrennt von `ClientTagColor`: Client-Tags werden
/// manuell vom Nutzer ausgewählt (Mehrfachauswahl möglich), Ordnerfarben
/// dagegen automatisch beim Erstellen zugewiesen (siehe
/// `ProjectManager.groupAssetsIntoFolder`) – ein Ordner hat immer genau eine
/// Farbe. Die Palette ist mit 16 Farben bewusst größer als die 8 der
/// Client-Tags, damit bei mehreren Ordnern pro Projekt nicht sofort
/// Kollisionen drohen.
enum FolderColor: String, Codable, CaseIterable, Identifiable {
    case red
    case orange
    case amber
    case yellow
    case lime
    case green
    case mint
    case teal
    case cyan
    case blue
    case indigo
    case purple
    case violet
    case pink
    case rose
    case brown

    var id: String { rawValue }

    /// Die Basisfarbe des Ordners – wird u.a. als Ordner-Icon-Farbe verwendet
    /// (ersetzt das bisher fest codierte `.blue` in `AssetRowView`/`ProjectDetailView`).
    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .amber: return Color(red: 1.0, green: 0.76, blue: 0.03)
        case .yellow: return .yellow
        case .lime: return Color(red: 0.66, green: 0.88, blue: 0.39)
        case .green: return .green
        case .mint: return .mint
        case .teal: return .teal
        case .cyan: return .cyan
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .violet: return Color(red: 0.56, green: 0.27, blue: 0.85)
        case .pink: return .pink
        case .rose: return Color(red: 1.0, green: 0.36, blue: 0.54)
        case .brown: return .brown
        }
    }

    var displayName: String {
        switch self {
        case .red: return "Rot"
        case .orange: return "Orange"
        case .amber: return "Amber"
        case .yellow: return "Gelb"
        case .lime: return "Limette"
        case .green: return "Grün"
        case .mint: return "Minze"
        case .teal: return "Türkis"
        case .cyan: return "Cyan"
        case .blue: return "Blau"
        case .indigo: return "Indigo"
        case .purple: return "Lila"
        case .violet: return "Violett"
        case .pink: return "Pink"
        case .rose: return "Rosé"
        case .brown: return "Braun"
        }
    }

    /// Pastell-Ableitung fürs Hintergrund-Tag der Assets innerhalb dieses
    /// Ordners (siehe Punkt 4 im Feature-Plan). Start bewusst mit der
    /// einfachen, stilkonsistenten Variante (`opacity`-basiert, analog zum
    /// bestehenden `isSelected`/`isHovering`-Hintergrund) statt fester
    /// HSB-Pastellwerte – kann bei Bedarf später pro `ColorScheme`
    /// differenziert werden, ohne dass sich diese Schnittstelle ändert.
    var pastelBackground: Color {
        color.opacity(0.15)
    }

    /// NEU: Etwas intensivere Variante für die Zeile des Ordners selbst
    /// (nicht seiner Kinder) – damit der Ordner optisch klar stärker
    /// eingefärbt wirkt als die per `pastelBackground` nur leicht
    /// getönten Assets darin.
    var ownRowBackground: Color {
        color.opacity(0.35)
    }
}
