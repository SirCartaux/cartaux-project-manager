//
//  InfoSummaryPanel.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30: Das zweite Gesicht des Info-Modus – Projekt, Rechnung,
//  Kunde.
//

import SwiftUI

/// Zeigt die Zusammenfassung zu dem, worüber die Maus gerade steht.
///
/// Bewusst im selben Look wie das Asset-Panel (`AssetInfoTooltipView`):
/// gleiche Fläche, gleicher Schatten, gleiche Schriftgrößen. Beides ist
/// derselbe Modus, also darf es auch gleich aussehen – nur der Inhalt
/// unterscheidet sich.
struct InfoSummaryPanel: View {

    let summary: InfoSummary

    private var sizeProbe: FolderSizeProbe { FolderSizeProbe.shared }

    var body: some View {
        // ⚠️ Diese Zeile ist der Grund, warum das Panel sich meldet, sobald
        // eine Dateigröße fertig gemessen ist: Sie LESEN erzeugt die
        // Abhängigkeit. Ohne sie bliebe die Anzeige für immer bei „wird
        // ermittelt …" stehen.
        let _ = sizeProbe.revision

        VStack(alignment: .leading, spacing: 12) {
            header

            if let hero = summary.hero {
                Divider().opacity(0.45)
                heroView(hero)
            }

            if !summary.chips.isEmpty {
                InfoChipGridView(chips: summary.chips.map(chipModel))
            }

            // Der Rest in Gruppen. Getrennt wird nur, wenn es auch wirklich
            // mehrere Gruppen gibt – bei einer einzigen wären die Linien
            // überflüssige Unruhe.
            ForEach(Array(visibleGroups.enumerated()), id: \.element.id) { index, group in
                if index > 0 || summary.hero != nil || !summary.chips.isEmpty {
                    Divider().opacity(0.3)
                }
                InfoGroupBlockView(title: group.title, rows: group.rows.map(rowModel))
            }
        }
        .padding(16)
        .frame(minWidth: 300, maxWidth: 380, alignment: .leading)
        .infoPanelSurface()
    }

    /// Gruppen ohne Zeilen fallen weg. Der Bauplan darf dadurch großzügig
    /// sein (z. B. „Gruppe nur, wenn es eine Notiz gibt"), ohne dass leere
    /// Überschriften im Panel auftauchen.
    private var visibleGroups: [InfoSummaryGroup] {
        summary.groups.filter { !$0.rows.isEmpty }
    }

    // MARK: - Kopf

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: summary.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(summary.title)
                    .font(.appFont(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle = summary.subtitle {
                    Text(subtitle)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Hauptzahl

    private func heroView(_ hero: InfoSummaryHero) -> some View {
        let parts = InfoPanelFormatting.valueAndUnit(valueText(for: hero.value))
        let share = shareInfo(for: hero.value)

        return InfoHeroNumberView(
            value: parts.value,
            unit: parts.unit,
            caption: hero.caption,
            symbol: hero.symbol,
            tint: hero.emphasis ? Color.accentColor : Color.primary,
            share: share?.share,
            shareCaption: share?.caption
        )
    }

    /// Der Anteil der größten Datei an der Gesamtmenge, als Balken.
    ///
    /// ⚠️ WARUM DAS HIER GERECHNET WIRD UND NICHT IM BAUPLEIN: Beide Zahlen
    /// kommen erst aus der Hintergrundmessung (`FolderSizeProbe`). Der Anteil
    /// ist eine Ableitung aus zwei Werten – die gehört dorthin, wo beide
    /// vorliegen. Im Bauplan müsste dafür ein Messergebnis abgewartet werden.
    ///
    /// Die Zahl stand vorher nirgends: Man hatte „Gesamtgröße" und „größte
    /// Datei" untereinander und musste selbst abschätzen, ob eine einzelne
    /// Datei die Menge dominiert.
    private func shareInfo(for value: InfoSummaryValue) -> (share: Double, caption: String)? {
        guard case .folderStats(let key, .totalSize) = value,
              let stats = sizeProbe.stats(for: key),
              stats.totalBytes > 0,
              stats.largestFileBytes > 0
        else { return nil }

        let share = Double(stats.largestFileBytes) / Double(stats.totalBytes)
        let percent = Int((share * 100).rounded())
        return (share, "Größte Datei · \(percent) % der Menge")
    }

    // MARK: - Zeilen und Kacheln

    private func chipModel(_ chip: InfoSummaryChip) -> InfoSummaryChipView.Model {
        InfoSummaryChipView.Model(
            symbol: chip.symbol,
            value: valueText(for: chip.value),
            caption: chip.caption,
            emphasis: chip.emphasis,
            isPending: isPending(chip.value)
        )
    }

    private func rowModel(_ row: InfoSummaryRow) -> InfoDetailRowView.Model {
        InfoDetailRowView.Model(
            symbol: row.symbol,
            label: row.label,
            value: valueText(for: row.value),
            emphasis: row.emphasis,
            isPending: isPending(row.value)
        )
    }

    /// Ob für diesen Wert noch gemessen wird – solche Angaben werden blasser
    /// gezeichnet, damit sie nicht wie ein Ergebnis aussehen.
    private func isPending(_ value: InfoSummaryValue) -> Bool {
        switch value {
        case .text:
            return false
        case .folderStats(let key, _):
            return sizeProbe.stats(for: key) == nil
        }
    }

    /// Der Wert einer Zeile. Bei den Dateigrößen kommt er aus dem
    /// Zwischenspeicher des `FolderSizeProbe` – falls er noch nicht da ist,
    /// steht hier ausdrücklich „wird ermittelt …" statt einer Null, die man
    /// für das Ergebnis halten könnte.
    private func valueText(for value: InfoSummaryValue) -> String {
        switch value {
        case .text(let text):
            return text

        case .folderStats(let key, let pick):
            guard let stats = sizeProbe.stats(for: key) else { return InfoPanelFormatting.pending }
            switch pick {
            case .totalSize:
                return InfoPanelFormatting.size(stats.totalBytes)
            case .fileCount:
                return "\(stats.fileCount)"
            case .folderCount:
                return "\(stats.folderCount)"
            case .largestFile:
                guard let name = stats.largestFileName else { return "keine" }
                return "\(name) · \(InfoPanelFormatting.size(stats.largestFileBytes))"
            }
        }
    }
}
