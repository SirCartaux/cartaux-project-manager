import SwiftUI

/// NEU (Einstellungen-Ausbau): Wendet die Darstellungs-Einstellungen
/// (Erscheinungsbild, Akzentfarbe) auf einen ganzen Fensterinhalt an.
///
/// WARUM ALS MODIFIER UND NICHT DIREKT IN JEDER ANSICHT: Es gibt zwei
/// Fenster (Hauptfenster und Einstellungen), die beide dieselbe Optik
/// tragen müssen. Als Modifier steht die Zuordnung an genau zwei Stellen –
/// und die Schriftgröße braucht hier nicht einmal aufgeführt zu werden, weil
/// sie bereits in `Font.appFont(size:weight:)` selbst berücksichtigt wird
/// (siehe AppFont.swift) und damit jede Schrift der App automatisch erfasst.
struct AppAppearanceModifier: ViewModifier {

    /// `@State` auf die gemeinsame Instanz: Bei einem `@Observable`-Typ
    /// meldet SwiftUI dadurch automatisch eine Neuzeichnung an, sobald sich
    /// Erscheinungsbild oder Akzentfarbe ändern – die Änderung ist also
    /// sofort im ganzen Fenster sichtbar, ohne Neustart.
    @State private var settings = AppSettingsStore.shared

    func body(content: Content) -> some View {
        content
            // `nil` bedeutet „keine Vorgabe" und lässt macOS entscheiden.
            .preferredColorScheme(settings.data.appearance.theme.colorScheme)
            // `nil` bedeutet „Systemakzentfarbe verwenden".
            .tint(settings.data.appearance.accent.color)
    }
}

extension View {
    /// Bequemer Zugriff, analog zu bestehenden Modifiern wie
    /// `.hoverLiftCard(...)`.
    func appAppearance() -> some View {
        modifier(AppAppearanceModifier())
    }
}
