import SwiftUI

/// Die Sammlung: alles, was Kritz bisher von DeepSeek bekommen hat, plus
/// Favoriten und ein paar lokale Beispiele. Ein Ort zum Stöbern, Wiederzeigen
/// und Behalten.
struct DelightGalleryView: View {
    @State private var engine = DelightEngine.shared
    @State private var samples: [DelightItem] = []
    @Environment(\.dismiss) private var dismiss

    private var favorites: [DelightItem] { engine.cache.favoriteItems }
    private var stock: [DelightItem] {
        engine.cache.items.sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if favorites.isEmpty, stock.isEmpty {
                        emptyState
                    }
                    if !favorites.isEmpty {
                        section(title: "Favoriten", icon: "heart.fill", items: favorites)
                    }
                    if !stock.isEmpty {
                        section(title: "KI-Vorrat", icon: "sparkles", items: stock)
                    }
                    if !samples.isEmpty {
                        section(
                            title: "Beispiele aus dem lokalen Vorrat",
                            icon: "internaldrive",
                            items: samples)
                    }
                }
                .padding(22)
            }
        }
        .frame(minWidth: 760, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            let context = DelightContext.current(
                tone: AppSettingsStore.shared.data.delight.tone,
                enabledKinds: engine.enabledKinds,
                todayCount: engine.todayShown,
                stockCount: engine.unseenStockCount)
            samples = DelightOfflineLibrary.samples(context: context)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            KritzMascot(
                mood: .smug,
                palette: DelightKind.speech.defaultPalette.map { Color(hex: $0) },
                size: 54,
                animated: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kritz' Sammlung")
                    .font(.appFont(size: 17, weight: .semibold))
                Text("\(stock.count) von DeepSeek · \(favorites.count) gemerkt · \(engine.unseenStockCount) noch ungesehen")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Fertig") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func section(title: String, icon: String, items: [DelightItem]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title.uppercased())
                    .font(.appFont(size: 10, weight: .semibold))
                    .tracking(0.9)
                    .foregroundStyle(.secondary)
                Text("\(items.count)")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12) {
                ForEach(items) { item in
                    DelightGalleryCard(item: item) {
                        engine.show(item: item, reason: .manual)
                        dismiss()
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            KritzMascot(
                mood: .curious,
                palette: DelightKind.funFact.defaultPalette.map { Color(hex: $0) },
                size: 110)
            Text("Noch nichts gesammelt")
                .font(.appFont(size: 15, weight: .semibold))
            Text("Sobald Kritz mit einem DeepSeek-Token eine Portion geholt hat, erscheint sie hier. Bis dahin zeigt die Vorschau unten, was der lokale Vorrat kann.")
                .font(.appFont(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}

private struct DelightGalleryCard: View {
    let item: DelightItem
    let onShow: () -> Void

    @State private var engine = DelightEngine.shared
    @State private var hovering = false

    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FFF4D6") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    DelightKindChip(kind: item.kind, accent: accent, ink: ink)
                    Spacer(minLength: 2)
                    DelightSourceBadge(source: item.source, tint: ink.opacity(0.48))
                }

                if item.kind == .meme, let top = item.memeTop, let bottom = item.memeBottom {
                    Text(top)
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(ink.opacity(0.8))
                        .lineLimit(1)
                    Text(bottom)
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(ink.opacity(0.55))
                        .lineLimit(1)
                } else {
                    Text(item.body)
                        .font(.appFont(size: 12.5, weight: .medium))
                        .foregroundStyle(ink.opacity(0.86))
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Text(DelightDateKey.shortDate(item.createdAt))
                        .font(.appFont(size: 9))
                        .foregroundStyle(ink.opacity(0.38))
                    Spacer()
                    DelightIconButton(
                        systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                        help: "Merken",
                        tint: engine.isFavorite(item) ? Color(hex: "#D1495B") : ink.opacity(0.6),
                        size: 21) {
                            engine.toggleFavorite(item)
                        }
                    Text("Zeigen")
                        .font(.appFont(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(paper)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(accent.opacity(hovering ? 0.42 : 0.16), lineWidth: 1)
            }
            .shadow(color: .black.opacity(hovering ? 0.12 : 0.05), radius: hovering ? 10 : 4, y: 3)
            .scaleEffect(hovering ? 1.012 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture(perform: onShow)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}
