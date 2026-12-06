import SwiftUI

/// Die Bühne für alle Alltagsversüßer.
///
/// Liegt als Overlay über der gesamten Hauptansicht, fängt aber nur die
/// Fläche der jeweiligen Karte ab. Der Rest des Fensters bleibt bedienbar –
/// das ist der Unterschied zwischen einer Einblendung und einem modalen
/// Dialog.
struct DelightOverlayHost: View {
    @State private var engine = DelightEngine.shared
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let show = engine.currentShow {
                presentation(for: show)
                    .id(show.id)
                    .transition(transition(for: show.item.kind.presentation))
                    .onHover { hovering in
                        // Solange die Maus auf der Karte liegt, wird nicht
                        // automatisch geschlossen. Wer gerade liest, soll
                        // nicht mitten im Satz unterbrochen werden.
                        // Konfetti und Lichtbad füllen das ganze Fenster –
                        // dort darf ein zufälliger Mauszeiger das
                        // Ausblenden nicht dauerhaft blockieren.
                        switch show.item.kind.presentation {
                        case .burst, .glow:
                            isHovering = false
                        default:
                            isHovering = hovering
                        }
                    }
                    .task(id: "\(show.id.uuidString)|\(isHovering)") {
                        guard !isHovering else { return }
                        let seconds = show.autoDismissSeconds
                        try? await Task.sleep(for: .seconds(seconds))
                        guard !Task.isCancelled else { return }
                        engine.autoDismiss(showID: show.id)
                    }
            }

            if let toast = engine.toast {
                VStack {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text(toast)
                            .font(.appFont(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.78))
                    )
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                    .padding(.top, 18)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.12)
                : .spring(response: 0.46, dampingFraction: 0.80),
            value: engine.currentShow?.id)
        .animation(.easeOut(duration: 0.22), value: engine.toast)
        .onChange(of: engine.currentShow?.id) { _, _ in
            isHovering = false
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Bühnen

    @ViewBuilder
    private func presentation(for show: DelightShow) -> some View {
        switch show.item.kind.presentation {
        case .bubble:
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    DelightBubbleView(show: show)
                        .padding(.leading, 18)
                        .padding(.bottom, 20)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .poster:
            VStack {
                Spacer()
                DelightMemeView(show: show)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .note:
            VStack {
                HStack {
                    Spacer()
                    DelightNoteView(show: show)
                        .padding(.trailing, 26)
                        .padding(.top, 22)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .cookie:
            VStack {
                Spacer()
                DelightFortuneCookieView(show: show)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .activity:
            VStack {
                Spacer()
                DelightActivityView(show: show)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .burst:
            DelightBurstView(show: show)
                .allowsHitTesting(false)

        case .glow:
            DelightGlowView(show: show)
                .allowsHitTesting(false)

        case .sound:
            VStack {
                Spacer()
                HStack {
                    DelightSoundView(show: show)
                        .padding(.leading, 22)
                        .padding(.bottom, 22)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func transition(for presentation: DelightPresentation) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        switch presentation {
        case .bubble, .sound:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
        case .note:
            return .asymmetric(
                insertion: .scale(scale: 0.90, anchor: .topTrailing).combined(with: .opacity),
                removal: .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
        case .poster:
            return .asymmetric(
                insertion: .scale(scale: 0.88).combined(with: .opacity),
                removal: .opacity.combined(with: .scale(scale: 0.95)))
        case .cookie:
            return .asymmetric(
                insertion: .scale(scale: 0.78).combined(with: .opacity),
                removal: .opacity.combined(with: .scale(scale: 0.90)))
        case .activity:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .opacity.combined(with: .move(edge: .bottom)))
        case .burst:
            return .opacity
        case .glow:
            return .opacity
        }
    }
}

// MARK: - Sprechblase

/// Die klassische kleine Einblendung: Kritz steht unten links, die Blase
/// zeigt den Text. Wird für die meisten Wort-Typen verwendet.
struct DelightBubbleView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FFF4D6") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            KritzMascot(
                mood: item.kind.mood,
                palette: palette,
                size: 92)
                .offset(y: 8)

            card
                .frame(width: 372, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.kind.title): \(item.plainText)")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                DelightKindChip(kind: item.kind, accent: accent, ink: ink, source: item.source)
                Spacer(minLength: 6)
                if !item.emojis.isEmpty {
                    Text(item.emojis.prefix(3).joined())
                        .font(.system(size: 15))
                        .accessibilityHidden(true)
                }
                DelightIconButton(
                    systemName: "xmark",
                    help: "Schließen",
                    tint: ink,
                    size: 23) {
                        engine.dismiss()
                    }
            }

            if item.title != item.kind.title {
                Text(item.title)
                    .font(.appFont(size: 15, weight: .semibold))
                    .foregroundStyle(ink)
            }

            Text(item.body)
                .font(bodyFont)
                .foregroundStyle(ink.opacity(0.92))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            if let punchline = item.punchline, !punchline.isEmpty {
                Text(punchline)
                    .font(.appFont(size: 11.5))
                    .italic()
                    .foregroundStyle(ink.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 2) {
                DelightIconButton(
                    systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                    help: engine.isFavorite(item) ? "Aus der Merkliste entfernen" : "Merken",
                    tint: engine.isFavorite(item) ? Color(hex: "#D1495B") : ink,
                    isActive: false,
                    size: 24) {
                        engine.toggleFavorite(item)
                    }
                DelightIconButton(
                    systemName: "doc.on.doc",
                    help: "Text kopieren",
                    tint: ink,
                    size: 24) {
                        engine.copyText(item)
                    }
                DelightIconButton(
                    systemName: "speaker.wave.2",
                    help: "Von Kritz vorlesen lassen",
                    tint: ink,
                    size: 24) {
                        engine.speak(item)
                    }
                Spacer()
                DelightSourceBadge(source: item.source, tint: ink.opacity(0.52))
            }
            .padding(.top, 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .background {
            SpeechBubbleShape(paper: paper, ink: ink)
        }
        .shadow(color: .black.opacity(0.16), radius: 16, x: 0, y: 7)
    }

    private var bodyFont: Font {
        switch item.kind {
        case .fakeNotification:
            return .system(size: 12.5, weight: .regular, design: .monospaced)
        case .poem:
            return .system(size: 14, design: .serif)
        default:
            return .appFont(size: 14.5)
        }
    }
}
