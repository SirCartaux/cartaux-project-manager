import SwiftUI

/// NEU (Design-Überarbeitung der Geld-Zeilen): EINE Zeile für alles, was in
/// der Projektliste einen Geldbetrag trägt – Rechnungen und Beträge ohne
/// Rechnung.
///
/// WARUM NEU GEBAUT (Rückmeldung: "sieht noch zu unharmonisch aus"):
///
/// Eine solche Zeile hatte vorher DREI farbige Elemente, die nichts
/// miteinander zu tun hatten: einen Status-Streifen am linken Rand, ein
/// rundes Symbol-Badge und darunter eine Betrags-Pille in einer dritten
/// Form. Dazu kam, dass Projekt-Zeilen einzeilig sind, Geld-Zeilen aber
/// zweizeilig – die Liste wirkte dadurch zerrissen.
///
/// Der neue Ansatz ist die Optik eines KONTOAUSZUGS, und der löst beides
/// auf einmal:
///
/// 1. Der Betrag steht rechts als ZAHL, nicht als Chip. Dadurch bildet er
///    über alle Zeilen hinweg eine senkrechte Spalte, die man von oben nach
///    unten vergleichen kann – genau das, was man in einer
///    Buchhaltungsliste tut. Eine Pille kann das nicht: Sie wandert je nach
///    Textlänge und bricht die Flucht ausgerissener Beträge.
/// 2. Zwischen Titel und Betrag läuft eine feine Führungslinie, die nach
///    rechts ausblendet. Sie hält beide optisch zusammen und macht aus der
///    Lücke ein Gestaltungsmittel statt eines Lochs.
/// 3. Es bleiben nur ZWEI Farbwerte übrig – das kleine Symbol links und der
///    Betrag – beide in der Farbe der Währung (Blau = Euro, Grün =
///    US-Dollar).
///
/// DIE ZEILE IST EINZEILIG wie eine Projekt-Zeile, damit die Liste
/// durchgehend dieselbe Körnung hat.
///
/// VERHALTEN BEI SCHMALER SPALTE (die Spalte lässt sich bis auf 80 pt
/// ziehen): Die Elemente haben abgestufte Layout-Prioritäten und geben in
/// dieser Reihenfolge nach – erst die Zusatzinfo, dann die Führungslinie,
/// zuletzt wird der Titel gekürzt. Der BETRAG hat die höchste Priorität und
/// bleibt deshalb bis zuletzt vollständig lesbar: Er ist die wichtigste
/// Information einer Buchhaltungszeile.
struct LedgerRow: View {

    /// Was links vor dem Titel steht.
    enum Marker {
        /// Rechnung – ein neutrales Dokument-Symbol.
        case document
        /// Betrag ohne Rechnung – das Marken-Logo der Quelle (Fiverr) bzw.
        /// ein Bargeld-Symbol.
        case source(MoneySource)
    }

    let marker: Marker
    let title: String
    /// Zusatzinfo nach dem Titel (Notiz bzw. Hinweis auf die fehlende
    /// Rechnung). Darf bei Platzmangel als Erstes verschwinden.
    let secondary: String?
    let amount: Double
    let currency: MoneyCurrency
    let isSelected: Bool

    /// NEU (Farb-Abstufung): Wie kräftig die Farbe dieses Geldwerts noch sein
    /// soll – `1` = volle Farbe, `0` = vollständig grau. Siehe
    /// `MoneyFreshness` für die Regel dahinter (Bezugspunkt ist der heutige
    /// Tag, ein Jahr Verlauf bis Grau).
    ///
    /// Bewusst als Parameter und nicht hier berechnet: Diese Zeile kennt zwar
    /// ihr eigenes Datum, aber das Ausgrauen ist eine Regel der GESAMTEN
    /// Liste – sie soll an einer Stelle festgelegt sein und nicht in jeder
    /// Zeile erneut. Die Liste reicht das Ergebnis herein.
    ///
    /// Standard `1` = volle Farbe. Damit bleibt die Zeile überall dort
    /// unverändert, wo es keinen Zeitverlauf gibt.
    var freshness: Double = 1.0

    /// NEU (Bezahlt-Status, 2026-10-02): Eine abweichende Farbe für Symbol
    /// und Betrag – `nil` heißt „wie immer" (Farbe der Währung).
    ///
    /// ⚠️ NUR DIE FARBE, NICHT DIE FORM: Die offene Rechnung unterscheidet
    /// sich allein durch den Ton (rot statt blau) – Betrag, Führungslinie und
    /// Anordnung bleiben identisch, damit die senkrechte Zahlenspalte
    /// vergleichbar bleibt (siehe Typ-Kommentar).
    var tintOverride: Color? = nil

    @State private var isHovering: Bool = false

    /// NEU (2026-09-30): Wird beim Überfahren (und beim Verlassen) gerufen –
    /// damit der Info-Modus die Zahlen DIESER Zeile zeigen kann.
    ///
    /// Bewusst eine Closure und kein Wert: `LedgerRow` weiß nicht, ob eine
    /// Rechnung oder ein Betrag ohne Rechnung dahintersteckt – das weiß nur
    /// der Aufrufer.
    var onHoverChange: ((Bool) -> Void)? = nil

    private var tint: Color { tintOverride ?? currency.accentColor }

    // MARK: - Die Karte (Rahmen + Füllung)
    //
    // Shared styling also lets InvoiceLedgerRow keep a single stationary
    // card while swapping only rowContent and its payment prompt.

    static func cardBorderColor(isSelected: Bool, isHovering: Bool, tintOverride: Color?) -> Color {
        if isSelected {
            return Color.accentColor
        } else if isHovering {
            return Color.accentColor.opacity(0.55)
        } else if let tintOverride {
            // NEU (Bezahlt-Status): Eine offene Rechnung trägt ihren Hinweis
            // auch im Ruhezustand – aber nur als schmalen Rand, nicht als
            // Fläche. Die Zeile soll auffallen, nicht schreien.
            return tintOverride.opacity(0.35)
        } else {
            return Color.gray.opacity(0.3)
        }
    }

    static func cardBorderLineWidth(isSelected: Bool, isHovering: Bool) -> CGFloat {
        (isSelected || isHovering) ? 1.5 : 1
    }

    static func cardTintColor(isSelected: Bool) -> Color {
        isSelected ? Color.accentColor.opacity(0.10) : .clear
    }

    private var borderColor: Color {
        Self.cardBorderColor(isSelected: isSelected, isHovering: isHovering, tintOverride: tintOverride)
    }

    private var borderLineWidth: CGFloat {
        Self.cardBorderLineWidth(isSelected: isSelected, isHovering: isHovering)
    }

    var body: some View {
        rowContent
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .hoverLiftCard(
                isActive: isHovering,
                borderColor: borderColor,
                borderLineWidth: borderLineWidth,
                tintColor: Self.cardTintColor(isSelected: isSelected)
            )
            .contentShape(Rectangle())
            .scrollSafeHover { hovering in
                isHovering = hovering
                // NEU (2026-09-30): Im Info-Modus (⌘I) meldet die Zeile ihre
                // Zahlen an das Panel. Bewusst hier und nicht als eigener
                // Beobachter: Diese Fläche verfolgt die Maus ohnehin schon.
                onHoverChange?(hovering)
            }
    }

    var rowContent: some View {
        HStack(spacing: 8) {
            markerView
                .frame(width: 16)
                .layoutPriority(3)

            Text(title)
                .font(.appFont(size: 13))
                .lineLimit(1)
                // Rechnungsnummern stehen hinten – beim Kürzen bleibt die
                // Zahl dadurch erkennbar, statt ganz zu verschwinden.
                .truncationMode(.middle)
                .layoutPriority(2)

            if let secondary, !secondary.isEmpty {
                Text(secondary)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // Niedrigste Priorität: gibt als Erstes nach.
                    .layoutPriority(-1)
            }

            // Führungslinie: füllt den Rest und blendet nach rechts aus.
            LinearGradient(
                colors: [
                    Color.secondary.opacity(0.04),
                    Color.secondary.opacity(0.22)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .frame(minWidth: 10)

            amountView
                .layoutPriority(4)
        }
    }

    private var markerView: some View {
        Group {
            switch marker {
            case .document:
                Image(systemName: "doc.text")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tint)
            case .source(let source):
                MoneySourceIcon(source: source, size: 14)
            }
        }
        // NEU (Farb-Abstufung): Siehe `freshness`. Die Sättigung wird
        // gesenkt, nicht die Deckkraft – die Zeile bleibt dadurch bis zur
        // letzten Stufe vollständig lesbar.
        .saturation(freshness)
    }

    /// Der Betrag als Zahl mit vorangestelltem Währungszeichen.
    ///
    /// WARUM DAS ZEICHEN VORNE UND NICHT AUS DER LOKALEN FORMATIERUNG:
    /// `MoneyFormatting.string(_:currency:)` hängt das Zeichen je nach
    /// Sprache mal vorne, mal hinten an ("$1,250.00" gegenüber
    /// "1.250,00 €"). In einer Spalte, die man von oben nach unten liest,
    /// würde das die Zahlen gegeneinander verschieben. Deshalb wird die
    /// reine Zahl formatiert und das Zeichen immer selbst davor gesetzt:
    /// "€ 1.250,00" und "$ 1,250.00" stehen dadurch exakt gleich aufgebaut
    /// untereinander.
    private var amountView: some View {
        HStack(spacing: 3) {
            Text(currency.symbol)
                .font(.appFont(size: 10, weight: .semibold))
            Text(MoneyFormatting.amountOnly(amount, currency: currency))
                .font(.appFont(size: 13, weight: .medium))
        }
        .monospacedDigit()
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .help(currency.displayName)
        // NEU (Farb-Abstufung): Der Betrag ist das eigentliche „Geldwert"-
        // Element der Zeile und die einzige Angabe, die in einer senkrechten
        // Spalte verglichen wird – hier fällt der Verlauf am deutlichsten
        // auf. Gleiche Stufe wie das Symbol links, damit die Zeile als Ganzes
        // stiller wird (siehe `markerView`).
        .saturation(freshness)
    }
}
