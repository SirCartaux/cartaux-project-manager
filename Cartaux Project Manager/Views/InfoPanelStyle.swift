//
//  InfoPanelStyle.swift
//  Cartaux Project Manager
//
//  NEU (2026-09-30): Die gemeinsamen Bausteine der Info-Panels.
//

import SwiftUI

// MARK: - Warum eigene Bausteine
//
// Der Info-Modus hat zwei Gesichter: die Datei (`AssetInfoTooltipView`) und
// die Zusammenfassung zu Projekt, Rechnung oder Kunde
// (`InfoSummaryPanel`). Beide zeigen Datenmengen – und beide sollen gleich
// aussehen. Vorher hatte jede Ansicht ihre eigene Zeilendarstellung; jede
// Verbesserung hätte doppelt gemacht werden müssen.
//
// Die Bausteine hier setzen EINE Bildsprache um:
//   • Fläche   – Material, Lichtkante, zwei Schatten (beide Panels gleich)
//   • Hauptzahl – die eine Zahl, um die es geht, groß und mit Einheit
//   • Kacheln  – Kurzangaben, gleich groß, in Reihen zu drei
//   • Gruppen  – der Rest, nach Bedeutung sortiert und überschrieben
//   • Balken   – ein Anteil, den man sonst ausrechnen müsste

// MARK: - Fläche

/// Der Karten-Look der Info-Panels.
///
/// Die Lichtkante (oben heller als unten) lässt die Karte plastisch wirken,
/// und der zweite, enge Schatten setzt sie scharf auf den Hintergrund ab –
/// ein einzelner, großer Schatten wirkt dagegen weichgezeichnet.
private struct InfoPanelSurface: ViewModifier {

    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.28), .white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
            )
            .shadow(color: .black.opacity(0.30), radius: 24, y: 12)
            .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
    }
}

extension View {

    /// Legt die gemeinsame Panel-Fläche darunter.
    func infoPanelSurface(cornerRadius: CGFloat = 16) -> some View {
        modifier(InfoPanelSurface(cornerRadius: cornerRadius))
    }
}

// MARK: - Hauptzahl

/// Die große Zahl mit Einheit, Bezeichnung und optionalem Anteilsbalken.
///
/// Die Einheit steht bewusst KLEIN und in gedämpfter Farbe neben der Zahl:
/// So bleibt „1,24 GB" eine einzige Aussage, die man ohne Lesen erfasst –
/// „1,24" groß, „GB" als Beiwerk.
struct InfoHeroNumberView: View {

    let value: String
    var unit: String? = nil
    let caption: String
    var symbol: String? = nil
    var tint: Color = .primary
    /// Anteil 0…1 – zeichnet darunter einen schmalen Balken.
    var share: Double? = nil
    var shareCaption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(tint)

                if let unit {
                    Text(unit)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(tint.opacity(0.7))
                }
            }

            Text(caption)
                .font(.appFont(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let share {
                InfoShareBarView(share: share, caption: shareCaption, tint: tint.opacity(0.85))
                    .padding(.top, 2)
            }
        }
        // Das Symbol als Wasserzeichen: Es gibt der Zahl einen Kontext, ohne
        // im Weg zu stehen – deshalb groß, aber sehr blass, und ohne Einfluss
        // auf die Höhe der Karte.
        .overlay(alignment: .topTrailing) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(tint.opacity(0.15))
                    .offset(x: 1, y: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Ein schmaler Balken für einen Anteil (z. B. „die größte Datei macht 34 %
/// der Menge aus"). Diese Zahl stand vorher nirgends – man musste sie sich
/// aus zwei Angaben selbst zusammenreimen.
struct InfoShareBarView: View {

    let share: Double
    var caption: String? = nil
    var tint: Color = .accentColor

    private var clamped: Double { min(max(share, 0), 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(3, geometry.size.width * clamped))
                }
            }
            .frame(height: 4)

            if let caption {
                Text(caption)
                    .font(.appFont(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .animation(.easeOut(duration: 0.45), value: clamped)
    }
}

// MARK: - Kacheln

/// Kurzangaben als gleich große Kacheln.
///
/// ⚠️ WARUM IN REIHEN ZU DREI UND MIT GLEICHER BREITE: Kacheln
/// unterschiedlicher Breite (je nach Textlänge) ergeben eine zackige Fläche,
/// die man wieder zeilenweise lesen muss. Gleiche Breiten ergeben ein Raster,
/// das man mit einem Blick erfasst. `LazyVGrid` könnte das auch, aber es
/// verteilt je nach Breite mal zwei, mal vier Spalten – die Anordnung würde
/// also mit der Textlänge springen.
struct InfoChipGridView: View {

    let chips: [InfoSummaryChipView.Model]
    var columns: Int = 3

    private var rows: [[InfoSummaryChipView.Model]] {
        stride(from: 0, to: chips.count, by: columns).map {
            Array(chips[$0..<min($0 + columns, chips.count)])
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row) { chip in
                        InfoSummaryChipView(model: chip)
                    }

                    // Leere Zellen der letzten Reihe: Damit die vorhandenen
                    // Kacheln ihre Breite behalten, statt sich zu strecken.
                    //
                    // ⚠️ `maxHeight: 1` IST PFLICHT: Eine `Color` ist in BEIDEN
                    // Richtungen dehnbar. Ohne die Begrenzung würde die Reihe
                    // den übrigen Platz der Karte annehmen und die Kacheln
                    // stünden weit auseinandergezogen untereinander.
                    if row.count < columns {
                        ForEach(0..<(columns - row.count), id: \.self) { _ in
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        }
    }
}

/// Eine einzelne Kachel: Symbol und Wert in einer Zeile, Bezeichnung darunter.
struct InfoSummaryChipView: View {

    struct Model: Identifiable {
        let symbol: String
        let value: String
        let caption: String?
        let emphasis: Bool
        /// Für die Messung: derselbe Wert, roh. Wird nur gebraucht, damit
        /// „wird ermittelt …" auch wirklich als solches erkannt wird.
        let isPending: Bool

        var id: String { symbol + "|" + value + "|" + (caption ?? "") }
    }

    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: model.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(model.emphasis ? Color.accentColor : Color.secondary)

                Text(model.value)
                    .font(.appFont(size: 13, weight: .semibold))
                    .foregroundStyle(model.emphasis ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    // Während gemessen wird, sind die Punkte blasser – sie
                    // sollen nicht wie ein Ergebnis aussehen.
                    .opacity(model.isPending ? 0.55 : 1)
            }

            if let caption = model.caption {
                Text(caption)
                    .font(.appFont(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

// MARK: - Gruppen und Zeilen

/// Eine Gruppe von Angaben unter einer kleinen Überschrift.
struct InfoGroupBlockView: View {

    let title: String?
    let rows: [InfoDetailRowView.Model]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary.opacity(0.85))
            }

            VStack(spacing: 4) {
                ForEach(rows) { row in
                    InfoDetailRowView(model: row)
                }
            }
        }
    }
}

/// Eine Zeile „Bezeichnung … Wert".
struct InfoDetailRowView: View {

    struct Model: Identifiable {
        let symbol: String?
        let label: String
        let value: String
        let emphasis: Bool
        let isPending: Bool

        var id: String { label }
    }

    let model: Model

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: model.symbol ?? "circle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(width: 13, alignment: .center)
                // Ohne Symbol bliebe die Zeile trotzdem eingerückt – sonst
                // stünden Bezeichnungen mit und ohne Symbol nicht untereinander.
                .opacity(model.symbol == nil ? 0 : 1)

            Text(model.label)
                .font(.appFont(size: 11.5))
                .foregroundStyle(.secondary)

            Spacer(minLength: 10)

            Text(model.value)
                .font(.appFont(size: 11.5, weight: model.emphasis ? .semibold : .regular))
                .foregroundStyle(model.emphasis ? Color.accentColor : Color.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .truncationMode(.middle)
                .opacity(model.isPending ? 0.55 : 1)
        }
    }
}

// MARK: - Aufbereitung

/// Kleine Helfer für die Darstellung der Werte.
enum InfoPanelFormatting {

    /// Zerlegt „1,24 GB" in „1,24" und „GB" (und „1.234,56 €" genauso) –
    /// damit die Zahl groß und die Einheit klein daneben stehen kann.
    ///
    /// Getrennt wird nur, wenn HINTER dem letzten Leerzeichen keine Ziffer
    /// mehr steht und DAVOR eine: Sonst würde aus „wird ermittelt …" eine
    /// Zahl mit der Einheit „…" werden.
    static func valueAndUnit(_ text: String) -> (value: String, unit: String?) {
        guard let separator = text.lastIndex(of: " ") else { return (text, nil) }

        let unit = String(text[text.index(after: separator)...])
        let number = String(text[..<separator])

        guard !unit.isEmpty,
              unit.rangeOfCharacter(from: .decimalDigits) == nil,
              number.rangeOfCharacter(from: .decimalDigits) != nil
        else { return (text, nil) }

        return (number, unit)
    }

    /// Dateigröße in der Schreibweise des Systems.
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Der Text, der für eine noch laufende Messung steht – bewusst KEINE
    /// Null, die man für ein Ergebnis halten könnte.
    static let pending = "wird ermittelt …"
}
