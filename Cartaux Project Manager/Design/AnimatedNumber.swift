import SwiftUI

/// NEU: Eine Zahl, die beim Erscheinen von 0 auf ihren Zielwert hochzählt.
///
/// WICHTIG (Aufbau): Der laufende Wert liegt als `@State` in DIESER View,
/// nicht im Dashboard. Dadurch wertet SwiftUI pro Zwischenschritt nur
/// dieses kleine `Text` neu aus – die umgebende Ansicht (und damit die
/// komplette Kennzahlen-Berechnung über alle Kunden) läuft NICHT bei jedem
/// Schritt erneut. Ein Hochzählen direkt im Dashboard hätte dessen `body`
/// dutzende Male neu gebaut.
///
/// Die Formatierung kommt von außen (`format`), damit jede Stelle ihre
/// eigene Darstellung behält (Ganzzahl, Währung, kompakt …). Schriftart,
/// Größe und Farbe werden ebenfalls von außen gesetzt – `.font(...)` und
/// `.foregroundStyle(...)` wirken über die Umgebung auf den inneren Text.
struct AnimatedNumber: View {

    /// Der Wert, auf den hochgezählt wird.
    let value: Double

    /// Verzögerung vor dem Start – passend zur gestaffelten Einblendung des
    /// Abschnitts, damit die Zahl erst hochläuft, wenn die Karte auch
    /// sichtbar ist.
    var startDelay: Double = 0

    /// Gesamtdauer des Hochzählens.
    var duration: Double = 0.9

    /// Anzahl der Zwischenschritte. Mehr Schritte = flüssiger, kostet aber
    /// entsprechend mehr Neuauswertungen dieses kleinen Textes.
    var steps: Int = 26

    let format: (Double) -> String

    @State private var shown: Double = 0

    /// Merkt sich, ob schon einmal hochgezählt wurde. Spätere Wertänderungen
    /// (z.B. nach einer Korrektur) springen dann direkt – ein erneutes
    /// Hochzählen von 0 wäre in dem Moment nur irritierend.
    @State private var hasAnimated = false

    var body: some View {
        Text(format(shown))
            .monospacedDigit()
            .contentTransition(.numericText())
            .task(id: value) { await animate(to: value) }
    }

    private func animate(to target: Double) async {
        if hasAnimated {
            // Spätere Wertänderungen springen NICHT hart, sondern rollen
            // kurz nach – wichtig für den Zeitraum-Umschalter der
            // Einnahmen-Kacheln: Der Klick soll sichtbar etwas bewegen.
            // Ein erneutes Hochzählen von 0 wäre hier dagegen irritierend.
            withAnimation(.easeOut(duration: 0.45)) { shown = target }
            return
        }
        hasAnimated = true

        if startDelay > 0 {
            do { try await Task.sleep(for: .seconds(startDelay)) } catch { return }
        }
        guard !Task.isCancelled else { return }

        guard target != 0, target.isFinite else {
            shown = 0
            return
        }

        let stepTime = duration / Double(steps)
        for step in 1...steps {
            do { try await Task.sleep(for: .seconds(stepTime)) } catch { return }
            // Beschleunigungs-Kurve: schnell los, oben sanft ausrollen –
            // wirkt wie "nach oben schießen" und nicht wie ein Zähler.
            let progress = Double(step) / Double(steps)
            let eased = 1 - pow(1 - progress, 3)
            shown = target * eased
        }
        shown = target
    }
}

/// NEU: Ein kompletter Zahlenblock (Kennzahl, Währungsbetrag, Zeilenwert)
/// mit Hochzähl-Animation.
struct AnimatedAmount: View {

    let amount: Double
    let currency: MoneyCurrency
    var startDelay: Double = 0
    var compact: Bool = false
    var duration: Double = 0.9

    var body: some View {
        AnimatedNumber(
            value: amount,
            startDelay: startDelay,
            duration: duration
        ) { running in
            compact
                ? MoneyFormatting.compactString(running, currency: currency)
                : MoneyFormatting.string(running, currency: currency)
        }
    }
}
