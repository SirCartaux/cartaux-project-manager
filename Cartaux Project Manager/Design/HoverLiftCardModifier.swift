//
//  HoverLiftCardModifier.swift
//  Cartaux Project Manager
//


import SwiftUI

/// NEU (Sidebar-/Projektlisten-Redesign): Wiederverwendbarer "Hover-Lift-
/// Karten"-Effekt, extrahiert aus dem Muster, das bisher schon zweimal
/// fast identisch existierte (`AssetItemView` und `PremiereProLogoButton`,
/// beide in `ProjectDetailView.swift`): Card-Hintergrund inkl. optionaler
/// Farb-Tönung, diagonales Glanz-Overlay, Rahmen, sowie ein leichter 3D-
/// "Lift" (Neigung + Skalierung + Doppel-Schatten), der beim Hover/bei
/// Auswahl aktiv wird.
///
/// Wird ab jetzt zusätzlich für die Zeilen in `SidebarView` und
/// `ProjectListView` verwendet (siehe geplante Umstellung dort), damit
/// alle Stellen exakt dieselbe Optik teilen statt einer dritten, erneut
/// leicht abweichenden Kopie.
///
/// WICHTIG: Dieser Modifier übernimmt selbst KEINE Hover-Erkennung
/// (`.onHover` / `.scrollSafeHover`) – `isActive` wird komplett von außen
/// hereingereicht. Grund: `AssetItemView` läuft in einer `ScrollView`
/// (reines `.onHover` reicht dort zuverlässig), `SidebarView` und
/// `ProjectListView` dagegen in einer `List` (macOS-NSTableView
/// dahinter), wo stattdessen `.scrollSafeHover` nötig ist (siehe
/// `HoverTrackingModifier.swift`, ursprünglich gegen hängenbleibendes
/// Hover beim Scrollen gebaut) – die Wahl des richtigen
/// Hover-Mechanismus bleibt daher bewusst beim jeweiligen Aufrufer.
///
/// Ebenso bewusst NICHT Teil dieses Modifiers: die genaue Priorisierung
/// von Auswahl- vs. Hover-Rahmenfarbe. Die unterscheidet sich leicht
/// zwischen Kunden-Zeilen, Projekt-/Rechnungs-Zeilen und Asset-Kacheln –
/// `borderColor`/`borderLineWidth` kommen deshalb als bereits fertig
/// berechnete Werte vom Aufrufer herein (siehe `AssetItemView`s
/// `borderColor`-computed-property als Vorbild für das Muster
/// "Auswahl > Hover > Normal").
struct HoverLiftCardModifier: ViewModifier {
    /// Ob der Lift-/Glanz-/Schatten-Effekt gerade aktiv sein soll –
    /// typischerweise `isHovering && !isDragging`, ggf. kombiniert mit
    /// `isSelected`, je nachdem was der Aufrufer für sein Element braucht.
    var isActive: Bool

    var cornerRadius: CGFloat = AppSettingsStore.shared.data.appearance.cardCornerRadius

    /// Rahmenfarbe für den aktuellen Zustand (z.B. Auswahl > Hover >
    /// Normal) – vom Aufrufer bereits fertig aufgelöst hereingereicht.
    var borderColor: Color

    var borderLineWidth: CGFloat

    /// Zusätzliche, meist sehr blasse Hintergrund-Tönung UNTER dem Rahmen/
    /// Glanz (z.B. Kunden-Tag-Farbe, Aktiv-Grün, Rechnung-Blau). `.clear`,
    /// wenn keine gewünscht ist. Entspricht `folderTintFillColor` /
    /// `ownFolderFillColor` im Vorbild `AssetItemView`.
    var tintColor: Color = .clear

    /// NEU (Klick-Rückmeldung, auf Wunsch): Ob diese Karte gerade
    /// AUSGEWÄHLT ist.
    ///
    /// Ein Wechsel von `false` auf `true` – also ein Klick auf die Zeile –
    /// lässt sie einmal kurz "aufspringen" (siehe `playBounce`).
    ///
    /// Bewusst an der Auswahl festgemacht und nicht über einen eigenen
    /// Zähler vom Aufrufer: Die Zeilen in `SidebarView`/`ProjectListView`
    /// lösen ihre Auswahl auf unterschiedlichen Wegen aus (einmal über den
    /// `Button` der Card, einmal über ein `.onTapGesture` weiter außen, das
    /// bewusst dort liegt, damit es dem Umsortier-Drag nicht in die Quere
    /// kommt). Über `isSelected` funktioniert der Effekt bei allen gleich –
    /// ohne dass an der Gesten-Verdrahtung irgendetwas angefasst werden
    /// muss.
    ///
    /// Standard `false` = kein Sprung (unverändertes Verhalten für
    /// Aufrufer, die das nicht nutzen).
    var isSelected: Bool = false

    /// Zoom-Puls der Klick-Rückmeldung. Wirkt ZUSÄTZLICH zum Lift-Scale
    /// unten (die beiden `scaleEffect`-Werte multiplizieren sich), ist
    /// ohne Klick also exakt `1` und ändert nichts.
    @State private var bounceScale: CGFloat = 1
    @State private var bounceTask: Task<Void, Never>?

    /// NEU: Ob der Lift-Effekt beim Überfahren laufen darf.
    /// GEÄNDERT (Einstellungen-Ausbau): Folgt jetzt den Einstellungen
    /// „Animationen“ und „Karten heben sich beim Überfahren an“ (siehe
    /// `AppearanceSettings`). Ist eine der beiden aus, wird die Karte
    /// schlicht nicht mehr vergrößert und bekommt keinen Schatten – Rahmen
    /// und Auswahlmarkierung bleiben erhalten, die Zeile bleibt also
    /// weiterhin eindeutig als „überfahren“ bzw. „ausgewählt“ erkennbar.
    private var liftEnabled: Bool {
        let settings = AppSettingsStore.shared
        return settings.animationsEnabled && settings.data.appearance.enableHoverLift
    }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(tintColor)
            )
            // Glanz-Overlay – simuliert eine Lichtquelle von oben links,
            // nur sichtbar, solange `isActive`.
            // GEÄNDERT (Modernisierung): deutlich schwächer und von oben nach
            // unten statt diagonal. Vorher wirkte er zusammen mit der Neigung
            // wie eine Plastikkante.
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isActive ? 0.10 : 0),
                                Color.white.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: borderLineWidth)
            )
            // GEÄNDERT (Modernisierung): Die frühere 3D-Neigung
            // (`rotation3DEffect` mit 4 Grad um die X-Achse) ist ENTFALLEN.
            // Sie war zusammen mit doppeltem Schatten und 3 % Skalierung der
            // klassische "hover-lift"-Look von vor ein paar Jahren und ließ
            // eine dichte Liste unruhig wirken: Jede überfahrene Zeile kippte
            // sichtbar nach hinten. Moderne Listen bewegen sich kaum – ein
            // Hauch Skalierung und EIN weicher Schatten reichen.
            .scaleEffect(isActive && liftEnabled ? 1.008 : 1.0)
            .scaleEffect(bounceScale)
            .shadow(
                color: .black.opacity(isActive && liftEnabled ? 0.10 : 0),
                radius: isActive && liftEnabled ? 9 : 0,
                y: isActive && liftEnabled ? 3 : 0
            )
            // GEÄNDERT (Modernisierung): Feder statt `easeInOut`. Beim
            // schnellen Durchfahren mehrerer Zeilen fühlt sich das lebendiger
            // an und läuft nicht hinterher.
            .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isActive)
            // NEU (Klick-Rückmeldung): siehe `isSelected`/`playBounce`.
            .onChange(of: isSelected) { _, newValue in
                guard newValue else { return }
                playBounce()
            }
    }

    /// NEU (Klick-Rückmeldung): Lässt die Karte einmal kurz aufspringen.
    ///
    /// Erst zügig aufziehen (Feder mit wenig Dämpfung, damit es "poppt")
    /// und nach einer kurzen Haltephase weich zurückfedern. Die laufende
    /// Animation wird bei einem erneuten Klick abgebrochen und neu
    /// gestartet – schnelles Durchklicken fühlt sich dadurch durchgehend
    /// reaktiv an, statt dass Klicks verschluckt werden.
    ///
    /// GEÄNDERT (Einstellungen-Ausbau): Folgt dem Hauptschalter
    /// „Animationen“ – ist er aus, passiert hier nichts.
    private func playBounce() {
        guard AppSettingsStore.shared.animationsEnabled else { return }
        bounceTask?.cancel()
        bounceTask = Task { @MainActor in
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) {
                bounceScale = 1.04
            }
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
                bounceScale = 1
            }
        }
    }
}

extension View {
    /// Bequemer Zugriff, analog zu bestehenden Modifiern wie
    /// `.multiFileDrag(...)`.
    func hoverLiftCard(
        isActive: Bool,
        cornerRadius: CGFloat = AppSettingsStore.shared.data.appearance.cardCornerRadius,
        borderColor: Color,
        borderLineWidth: CGFloat,
        tintColor: Color = .clear,
        // NEU (Klick-Rückmeldung): siehe `HoverLiftCardModifier.isSelected`.
        isSelected: Bool = false
    ) -> some View {
        modifier(
            HoverLiftCardModifier(
                isActive: isActive,
                cornerRadius: cornerRadius,
                borderColor: borderColor,
                borderLineWidth: borderLineWidth,
                tintColor: tintColor,
                isSelected: isSelected
            )
        )
    }
}