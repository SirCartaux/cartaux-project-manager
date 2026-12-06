import SwiftUI

/// NEU (Geld-eintragen-Feature): Farben und kleine Darstellungs-Helfer für
/// alles, was mit Geld zu tun hat.
///
/// Bewusst hier (Design-Schicht) und nicht in `Models/MoneyEntry.swift`:
/// Die Modelle dieses Projekts importieren durchgehend nur `Foundation`,
/// damit sie frei von Darstellungsentscheidungen bleiben.
///
/// WICHTIG (Währungstrennung): Euro und US-Dollar haben hier ABSICHTLICH
/// unterschiedliche Farben. Ein Euro-Betrag ist blau, ein Dollar-Betrag
/// grün – so ist auch in einer Liste mit vielen Zahlen auf einen Blick
/// klar, in welcher Währung eine Zeile steht.
extension MoneyCurrency {
    var accentColor: Color {
        switch self {
        case .euro: return .blue
        case .usDollar: return .green
        }
    }
}

extension MoneySource {
    /// Farbe der Quelle: die Farbe ihrer STANDARD-Währung.
    ///
    /// Bewusst nur für die Quellen-Auswahl selbst (Segmentschalter,
    /// Erklärtext) – dort gibt es noch keinen konkreten Betrag. Sobald ein
    /// Betrag im Spiel ist, gilt IMMER die Farbe von `MoneyEntry.currency`:
    /// Die Quelle sagt, woher das Geld kam, die Währung sagt, in welchem
    /// Topf es liegt. Für die Buchhaltung ist die Währung die relevantere
    /// Information.
    var tintColor: Color { defaultCurrency.accentColor }

    /// Der Name eines Marken-Assets in `Assets.xcassets`, falls es für
    /// diese Quelle eines gibt.
    ///
    /// Fiverr hat ein eigenes Logo (grüner Kreis, weißes "fi") – das ist
    /// aussagekräftiger als ein allgemeines Weltkugel-Symbol. Die Datei ist
    /// ein FARBIGES Logo und wird deshalb NICHT als Template gerendert.
    var brandIconName: String? {
        switch self {
        case .fiverr: return "Fiverr"
        case .cash: return nil
        }
    }
}

/// NEU: Das Symbol einer Quelle – Marken-Logo, wo es eines gibt, sonst ein
/// SF-Symbol.
///
/// Eine einzige Stelle, damit das Fiverr-Logo überall in der App identisch
/// erscheint (Liste, Formular, Detailspalte, Dashboard). Wird ein Logo
/// ausgetauscht, ändert sich das an genau einem Ort.
struct MoneySourceIcon: View {
    let source: MoneySource
    var size: CGFloat = 12

    var body: some View {
        if let brandIconName = source.brandIconName {
            // Marken-Logo: unverändert (farbig, nicht getönt), damit es
            // wie das echte Logo aussieht.
            Image(brandIconName)
                .smoothlyScaled()
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: source.symbolName)
                .font(.system(size: size * 0.92, weight: .semibold))
                .frame(width: size, height: size)
        }
    }
}

/// NEU: Währungs-Kennzeichen (€ / $ + Code) in der Farbe seiner Währung.
struct CurrencyBadge: View {
    let currency: MoneyCurrency
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Text(currency.symbol)
                .font(.appFont(size: compact ? 11 : 13, weight: .bold))
            Text(currency.code)
                .font(.appFont(size: 9, weight: .semibold))
                .tracking(0.5)
        }
        .foregroundStyle(currency.accentColor)
        .padding(.horizontal, compact ? 6 : 9)
        .padding(.vertical, compact ? 2 : 4)
        .background(
            Capsule().fill(currency.accentColor.opacity(0.14))
        )
        .overlay(
            Capsule().stroke(currency.accentColor.opacity(0.35), lineWidth: 1)
        )
        .help(currency.displayName)
    }
}

/// NEU: Umstellbares Währungs-Kennzeichen.
///
/// Sitzt im Formular rechts neben dem Betragsfeld. Ein Klick dreht die
/// Währung um (Euro ↔ US-Dollar) – und zwar sichtbar: Die Kachel klappt
/// einmal um ihre Hochachse, der Wechsel passiert genau in dem Moment, in
/// dem sie "auf der Kante" steht. Der Nutzer sieht also, dass sich etwas
/// geändert hat, ohne dass der Betrag dabei verspringt.
struct CurrencyToggleBadge: View {
    let currency: MoneyCurrency
    let action: () -> Void

    /// 0° = sichtbar, 90° = auf der Kante (unsichtbar).
    @State private var flipAngle: Double = 0

    private var isFlipping: Bool { flipAngle != 0 }

    var body: some View {
        Button(action: flip) {
            HStack(spacing: 5) {
                Text(currency.symbol)
                    .font(.appFont(size: 13, weight: .bold))
                Text(currency.code)
                    .font(.appFont(size: 9, weight: .semibold))
                    .tracking(0.5)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.65)
            }
            .foregroundStyle(currency.accentColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(currency.accentColor.opacity(0.14))
            )
            .overlay(
                Capsule().stroke(currency.accentColor.opacity(0.40), lineWidth: 1)
            )
            .rotation3DEffect(
                .degrees(flipAngle),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.45
            )
        }
        .buttonStyle(.plain)
        .help(isFlipping ? "" : "Währung wechseln (aktuell \(currency.displayName))")
    }

    private func flip() {
        guard !isFlipping else { return }

        // Erste Hälfte: auf die Kante drehen …
        withAnimation(.easeIn(duration: 0.13)) { flipAngle = 90 }

        // … in genau diesem Moment (die Kachel ist unsichtbar) die Währung
        // wechseln …
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            action()

            // … und zurückdrehen. Der neue Inhalt erscheint dadurch von
            // selbst – ohne harten Sprung.
            withAnimation(.easeOut(duration: 0.13)) { flipAngle = 0 }
        }
    }
}
