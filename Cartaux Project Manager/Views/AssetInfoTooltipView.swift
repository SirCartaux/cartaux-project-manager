//
//  AssetInfoTooltipView.swift
//  Cartaux Project Manager
//


//
//  AssetInfoTooltipView.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

/// NEU (Asset-Info-Tooltip, Phase 3): Der eigentliche Tooltip-Inhalt.
/// Aufbau laut Spezifikation: 16:9-Vorschau (Dauer-Pille unten links,
/// Badges oben rechts) -> Dateiname -> Chips -> Sektionen -> Hinweise.
///
/// Die View ist reine Darstellung: Texte, Chips und Hinweise kommen
/// fertig aus `MediaMetadataFormatter`. Platzt der Tooltip aus dem
/// Fenster, lässt `ViewThatFits` Sektionen mit niedriger Priorität weg
/// (Datei -> Farbe/Kamera), statt zu scrollen. Hinweise bleiben immer.
struct AssetInfoTooltipView: View {

    /// ID des aktuell angezeigten Assets. Wird als `task(id:)` benutzt, um
    /// die Einblend-Staffelung bei JEDEM Assetwechsel neu anlaufen zu
    /// lassen (die „Text fliegt von links herein“-Animation).
    let assetID: UUID?
    let basic: MediaMetadata?
    let metadata: MediaMetadata?
    let thumbnail: NSImage?
    /// Höchste erlaubte Gesamthöhe (vom Host, = Detailbereich).
    let maxHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Einblend-Staffelung (Kopf -> Titel -> Chips -> Sektionen …).
    @State private var revealStep = 0

    /// GEÄNDERT (Performance): Aufbereitete Inhalte – EINMAL pro
    /// Metadaten-Satz berechnet (siehe `.task(id: metadata)` unten).
    ///
    /// Vorher lief `MediaMetadataFormatter.format` direkt im `body`, also
    /// bei JEDER Neuauswertung: einmal beim Assetwechsel, dann noch einmal
    /// pro Schritt der Einblend-Staffelung (9 Schritte) und noch einmal,
    /// wenn die Vorschau eintrifft. Das Formatieren ist nicht trivial
    /// (zusammengesetzte Strings, Einheiten- und Datums-Aufbereitung,
    /// Sortierung der Sektionen) – und das für ein Ergebnis, das sich
    /// innerhalb derselben Anzeige gar nicht ändert.
    @State private var content: MediaMetadataFormatter.Content?

    private static let amber = Color(red: 0.96, green: 0.62, blue: 0.04)
    private static let padding: CGFloat = 14

    // NEU (Layout-Überarbeitung): Die Karte hat KEINE feste Breite mehr.
    // Sie „schmiegt“ sich an ihren Inhalt an – nur mit einer unteren Grenze
    // (damit auch wenig Inhalt wie eine Karte wirkt) und einer oberen
    // Grenze (damit sehr lange Werte den Popup nicht sprengen). Genau
    // dadurch entstehen keine freien Flächen mehr.
    private static let minWidth: CGFloat = 268
    private static let maxWidth: CGFloat = 420

    /// Höhe der Vorschau-Leiste. Bewusst FEST statt `aspectRatio`: Die
    /// Breite bestimmt der übrige Inhalt, die Vorschau füllt sie dann als
    /// Banner aus – eine mitwandernde Breite würde die Karte wieder auf die
    /// maximale Breite ziehen (und damit freie Flächen erzeugen).
    private static let headerHeight: CGFloat = 138

    var body: some View {
        Group {
            if basic == nil {
                // Kein Hover über einer Datei (bzw. Ordner/Link) – das Panel
                // bleibt sichtbar und zeigt den Leerzustand.
                emptyState
            } else {
                // Verzichtsstufen: 0 = alles, 1 = ohne Zusatz-Sektionen,
                // 2 = nur Kern-Sektionen. Greift nur in sehr kleinen Fenstern.
                ViewThatFits(in: .vertical) {
                    card(content, dropLevel: 0)
                    card(content, dropLevel: 1)
                    card(content, dropLevel: 2)
                }
            }
        }
        .frame(minWidth: Self.minWidth, maxWidth: Self.maxWidth, alignment: .leading)
        .frame(maxHeight: max(maxHeight - Self.padding * 2, 80), alignment: .top)
        .padding(Self.padding)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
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
        // GEÄNDERT (Performance): Aufbereitung genau einmal pro
        // Metadaten-Satz (siehe Doku an `content` oben). `.task(id:)` läuft
        // zusätzlich beim ersten Erscheinen – dann ist `metadata` noch
        // `nil`, `content` bleibt also korrekt leer und es wird der
        // Shimmer gezeigt.
        .task(id: metadata) {
            content = metadata.map(MediaMetadataFormatter.format)
        }
        // NEU: Die Staffelung läuft bei JEDEM Assetwechsel neu an – das ist
        // die „Text fliegt von links herein“-Animation. `task(id:)` bricht
        // den vorherigen Durchlauf automatisch ab.
        .task(id: assetID) {
            revealStep = 0
            guard !reduceMotion else {
                revealStep = 99
                return
            }
            for step in 1...9 {
                try? await Task.sleep(for: .milliseconds(38))
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.3)) { revealStep = step }
            }
        }
    }

    /// Leerzustand: Die Maus steht über keiner Datei (oder über einem
    /// Ordner/Link, dahinter steckt keine Datei mit Metadaten).
    private var emptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "cursorarrow.rays")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
            Text("Keine Datei")
                .font(.appFont(size: 13, weight: .semibold))
            Text("Mit der Maus über eine Datei fahren")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .reveal(revealStep >= 1)
    }

    // MARK: - Karte (eine Variante pro Verzichtsstufe)

    /// `dropLevel` 0 = alles; 1 = ohne Priorität 3; 2 = ohne Priorität >= 2.
    @ViewBuilder
    private func card(_ content: MediaMetadataFormatter.Content?, dropLevel: Int) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            // 1) Vorschau-Banner (nur Video/Bild).
            if showsHeader {
                header(content)
                    .reveal(revealStep >= 1)
            }

            // 2) Titel + Art der Datei.
            titleBlock
                .reveal(revealStep >= 2)

            // 2b) NEU (Design-Überarbeitung): die Dateigröße als große Zahl.
            // Sie steht bewusst VOR den Chips und blendet im selben Schritt
            // ein wie der Titel: Name und Größe sind die beiden Angaben, die
            // man zuerst sehen will – alles andere erklärt nur.
            if let content, let heroSize = content.heroSize {
                let parts = InfoPanelFormatting.valueAndUnit(heroSize)
                InfoHeroNumberView(
                    value: parts.value,
                    unit: parts.unit,
                    caption: "Dateigröße",
                    symbol: "internaldrive"
                )
                .reveal(revealStep >= 2)
            }

            // 3) Kurzüberblick (Codec/Auflösung/Framerate bzw. Audio-Werte).
            if let content, !content.chips.isEmpty {
                chipsRow(content.chips)
                    .reveal(revealStep >= 3)
            }

            // 4) Datengruppen – jede startet etwas später (Kaskade).
            let visible = content?.sections.filter { $0.priority < 4 - dropLevel } ?? []
            if !visible.isEmpty {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, section in
                        sectionView(section)
                            .reveal(revealStep >= 4 + index)
                    }
                }
            }

            // 5) Auffälliger Hinweisblock (Cutter-Hinweise / Einschränkungen).
            if let content, !content.hints.isEmpty || content.notice != nil {
                hintsView(content)
                    .reveal(revealStep >= 4 + max(visible.count, 1))
            }

            // Ladezustand: nur wenn noch gar keine Daten da sind.
            if content == nil {
                shimmerPlaceholder(animated: dropLevel == 0)
                    .reveal(revealStep >= 4)
            }
        }
    }

    // MARK: - Titel

    /// Dateiname + Art der Datei. Die Art steht als eigene, kleine Zeile
    /// darunter – dadurch ist auf einen Blick klar, WELCHE Art von Datei
    /// man vor sich hat, ohne dafür erst die Chips lesen zu müssen.
    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 9) {
            // NEU (Format-Symbole, 2026-09-29): Statt eines generischen
            // `doc`-Symbols steht hier jetzt das ENDUNGS-abhängige Symbol –
            // dasselbe wie auf der Kachel, nur größer (`AssetFileIcon`).
            // In der Detailkarte ist der Unterschied zwischen Bild, Video,
            // Audio, 3D, Schrift, Schnittprojekt … damit auf einen Blick zu
            // sehen. Fehlt die Endung (bei echten Dateien praktisch
            // ausgeschlossen, das Panel zeigt Ordner/Links gar nicht erst),
            // bleibt das bisherige kleine SF-Symbol stehen.
            if baselineExtension.isEmpty {
                Image(systemName: kindSymbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            } else {
                AssetFileIcon(fileExtension: baselineExtension, size: 24)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(basic?.displayName ?? "")
                    .font(.appFont(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(kindLabel)
                    .font(.appFont(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Dateiendung des angezeigten Assets – aus dem echten Dateinamen
    /// (`displayName`), nicht aus einem womöglich umbenannten Titel, exakt
    /// dasselbe Prinzip wie `ProjectAsset.fileExtension`.
    private var baselineExtension: String {
        ((basic?.displayName ?? "") as NSString).pathExtension.lowercased()
    }

    private var kindSymbol: String {
        switch basic?.kind {
        case .video: return "film"
        case .image: return "photo"
        case .audio: return "waveform"
        default: return "doc"
        }
    }

    private var kindLabel: String {
        switch basic?.kind {
        case .video: return "Video"
        case .image: return "Bild"
        case .audio: return "Audio"
        default: return "Datei"
        }
    }

    // MARK: - Chips

    private func chipsRow(_ chips: [String]) -> some View {
        FlowLayout(spacing: 4) {
            ForEach(chips, id: \.self) { chip in
                chipView(chip)
            }
        }
    }

    // MARK: - Header

    /// Vorschau nur für Video/Bild – und nicht, wenn die Datei fehlt oder
    /// nur in iCloud liegt (QuickLook würde dort evtl. einen Download anstoßen).
    private var showsHeader: Bool {
        guard let kind = basic?.kind, kind == .video || kind == .image else { return false }
        switch metadata?.limitation {
        case .fileMissing, .iCloudPlaceholder: return false
        default: return true
        }
    }

    private func header(_ content: MediaMetadataFormatter.Content?) -> some View {
        ZStack {
            Color.black.opacity(0.85)

            if let thumbnail {
                Image(nsImage: thumbnail)
                    .smoothlyScaled()
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: basic?.kind == .image ? "photo" : "film")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .frame(height: Self.headerHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if let pill = content?.durationPill {
                Text(pill)
                    .font(.appFont(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let badges = content?.badges, !badges.isEmpty {
                HStack(spacing: 4) {
                    ForEach(badges, id: \.self) { badge in
                        Text(badge)
                            .font(.appFont(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                }
                .padding(8)
                .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        )
        .animation(.easeOut(duration: 0.2), value: thumbnail != nil)
    }

    // MARK: - Bausteine

    private func chipView(_ chip: String) -> some View {
        Text(chip)
            .font(.appFont(size: 10))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.08), in: Capsule())
    }

    /// Eine Datengruppe. Die Zeilen liegen in einem `Grid`, damit die
    /// Beschriftungen innerhalb der Gruppe automatisch exakt untereinander
    /// ausgerichtet sind – ohne dafür eine feste Spaltenbreite raten zu
    /// müssen (vorher: starre 92 pt). Das `Grid` wird dabei nur so breit
    /// wie seine Inhalte, wodurch sich die ganze Karte an den Text anpasst.
    private func sectionView(_ section: MediaMetadataFormatter.Section) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: section.symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(section.title.uppercased())
                    .font(.appFont(size: 9, weight: .semibold))
            }
            .foregroundStyle(.secondary)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                ForEach(section.rows) { row in
                    GridRow {
                        Text(row.label)
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.leading)
                        Text(row.value)
                            .font(.appFont(size: 11))
                            .monospacedDigit()
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    /// Cutter-Hinweise und Einschränkungen (Datei fehlt, iCloud, Format
    /// nicht unterstützt …) in Amber.
    private func hintsView(_ content: MediaMetadataFormatter.Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !content.hints.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("CUTTER-HINWEISE")
                        .font(.appFont(size: 9, weight: .semibold))
                }
                .foregroundStyle(Self.amber)

                ForEach(content.hints, id: \.self) { hint in
                    Text(hint)
                        .font(.appFont(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let notice = content.notice {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Self.amber)
                    Text(notice)
                        .font(.appFont(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func shimmerPlaceholder(animated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 9)
                    .frame(maxWidth: index == 3 ? 160 : .infinity, alignment: .leading)
            }
        }
        .shimmering(isActive: animated && !reduceMotion)
        .transition(.opacity)
    }
}

// MARK: - Einblend-Staffelung

private extension View {
    /// Einblenden mit seitlichem Versatz – die Elemente „fliegen“ nacheinander
    /// von links herein. Bewusst nur `opacity` + `offset` (kein Layout-Effekt),
    /// damit die Panelhöhe während der Staffelung nicht springt.
    func reveal(_ isOn: Bool) -> some View {
        opacity(isOn ? 1 : 0)
            .offset(x: isOn ? 0 : -14)
    }
}

// MARK: - Shimmer

private struct ShimmerModifier: ViewModifier {
    let isActive: Bool
    @State private var phase: CGFloat = -0.6

    func body(content: Content) -> some View {
        content
            .overlay {
                if isActive {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.35), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: geo.size.width * phase)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard isActive else { return }
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                    phase = 1.0
                }
            }
    }
}

private extension View {
    func shimmering(isActive: Bool) -> some View {
        modifier(ShimmerModifier(isActive: isActive))
    }
}

// MARK: - Umbruch-Layout für Chips
//
// GEÄNDERT: Nutzt bewusst die bereits vorhandene `FlowLayout` aus
// `ProjectDetailView.swift` (gleiches Interface: `spacing: CGFloat`,
// `Layout`-Protokoll) statt einer eigenen Kopie – eine zweite
// Top-Level-Deklaration desselben Namens im selben Modul wäre eine
// "Invalid redeclaration", auch wenn diese hier `private` wäre.
