import SwiftUI

/// Der Zettel oben rechts: Gedichte, absurde Preise und Ohrwürmer.
/// Papier, Tesafilm, leichte Schräglage – als hätte Kritz ihn gerade
/// hingelegt und wäre schnell wieder verschwunden.
struct DelightNoteView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared
    @State private var sound = DelightSoundPlayer.shared

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FDF6E3") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header

            switch item.kind {
            case .poem:
                poemBody
            case .songSpark:
                songBody
            case .absurdAward:
                awardBody
            default:
                Text(item.body)
                    .font(.appFont(size: 14))
                    .foregroundStyle(ink.opacity(0.9))
            }

            if let punchline = item.punchline, !punchline.isEmpty {
                Text(punchline)
                    .font(.appFont(size: 11.5))
                    .italic()
                    .foregroundStyle(ink.opacity(0.56))
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 17)
        .padding(.bottom, 13)
        .frame(width: 356, alignment: .leading)
        .background {
            ZStack {
                TornPaperShape()
                    .fill(paper)
                DelightPaperBackground(paper: paper, ink: ink, accent: accent)
                    .opacity(0.30)
                    .clipShape(TornPaperShape())
                TornPaperShape()
                    .stroke(ink.opacity(0.10), lineWidth: 1)
            }
        }
        .overlay(alignment: .top) {
            pin
                .offset(y: -8)
        }
        .shadow(color: .black.opacity(0.20), radius: 20, x: 0, y: 10)
        .rotationEffect(.degrees(0.9))
        .accessibilityElement(children: .contain)
    }

    // MARK: Teile

    private var header: some View {
        HStack(spacing: 8) {
            DelightKindChip(kind: item.kind, accent: accent, ink: ink, source: item.source)
            Spacer(minLength: 4)
            if item.title != item.kind.title {
                Text(item.title)
                    .font(.appFont(size: 11, weight: .medium))
                    .foregroundStyle(ink.opacity(0.55))
                    .lineLimit(1)
            }
            DelightIconButton(systemName: "xmark", help: "Schließen", tint: ink, size: 22) {
                engine.dismiss()
            }
        }
    }

    private var poemBody: some View {
        DelightTypewriterText(
            text: item.body,
            font: .system(size: 15, design: .serif),
            color: ink.opacity(0.9))
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 3)
    }

    private var songBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.body)
                .font(.system(size: 16, weight: .medium, design: .serif))
                .italic()
                .foregroundStyle(ink.opacity(0.9))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                ForEach(Array(item.notes.prefix(8).enumerated()), id: \.offset) { index, note in
                    Text(note)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ink.opacity(0.66))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(accent.opacity(index % 2 == 0 ? 0.22 : 0.12))
                        )
                }
            }

            HStack(spacing: 8) {
                Button {
                    if sound.isPlaying {
                        sound.stop()
                    } else {
                        engine.playMelody(item)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: sound.isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(sound.isPlaying ? "Stopp" : "Anspielen")
                            .font(.appFont(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(0.20)))
                }
                .buttonStyle(.plain)

                DelightEqualizerBars(color: accent, isActive: sound.isPlaying)
                    .frame(width: 34, height: 16)
            }
        }
    }

    private var awardBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.18))
                        .frame(width: 54, height: 54)
                    Image(systemName: "rosette")
                        .font(.system(size: 27, weight: .medium))
                        .foregroundStyle(accent)
                }
                Text(item.body)
                    .font(.appFont(size: 14.5, weight: .medium))
                    .foregroundStyle(ink.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            DelightIconButton(
                systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                help: engine.isFavorite(item) ? "Aus der Merkliste entfernen" : "Merken",
                tint: engine.isFavorite(item) ? Color(hex: "#D1495B") : ink,
                size: 24) {
                    engine.toggleFavorite(item)
                }
            DelightIconButton(systemName: "doc.on.doc", help: "Text kopieren", tint: ink, size: 24) {
                engine.copyText(item)
            }
            DelightIconButton(systemName: "speaker.wave.2", help: "Vorlesen", tint: ink, size: 24) {
                engine.speak(item)
            }
            Spacer()
            Text("Notiz von Kritz")
                .font(.appFont(size: 9))
                .foregroundStyle(ink.opacity(0.38))
        }
        .padding(.top, 2)
    }

    private var pin: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.95), accent.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
                .frame(width: 17, height: 17)
                .shadow(color: .black.opacity(0.25), radius: 3, x: 1, y: 2)
            Circle()
                .fill(.white.opacity(0.45))
                .frame(width: 5, height: 5)
                .offset(x: -3, y: -3)
        }
    }
}

/// Papier mit unregelmäßigem, gezacktem Saum unten. Kein Rechteck –
/// sonst sähe die Notiz wie ein Dialogfenster aus.
struct TornPaperShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: rect.minX + 2, y: rect.minY + 6))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + 14, y: rect.minY + 1),
            control: CGPoint(x: rect.minX + 5, y: rect.minY + 1))
        path.addLine(to: CGPoint(x: rect.minX + w - 14, y: rect.minY + 3))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w - 2, y: rect.minY + 8),
            control: CGPoint(x: rect.minX + w - 5, y: rect.minY + 2))
        path.addLine(to: CGPoint(x: rect.minX + w - 3, y: rect.minY + h - 9))

        // Gezackter unterer Rand: kleine, ungleichmäßige Wellen.
        let steps = 7
        let stepWidth = (w - 8) / CGFloat(steps)
        for index in 0..<steps {
            let x = rect.minX + w - 3 - CGFloat(index) * stepWidth
            let nextX = x - stepWidth
            let dip = index % 2 == 0 ? CGFloat(4) : CGFloat(-3)
            path.addQuadCurve(
                to: CGPoint(x: nextX, y: rect.minY + h - 11 + dip),
                control: CGPoint(x: (x + nextX) / 2, y: rect.minY + h - 9 - dip))
        }

        path.addLine(to: CGPoint(x: rect.minX + 6, y: rect.minY + h - 7))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + 1, y: rect.minY + h - 16),
            control: CGPoint(x: rect.minX + 1, y: rect.minY + h - 8))
        path.closeSubpath()
        return path
    }
}

/// Buchstabe für Buchstabe. Respektiert „Bewegung reduzieren“ und zeigt
/// in dem Fall sofort den ganzen Text.
struct DelightTypewriterText: View {
    let text: String
    var font: Font
    var color: Color
    var charactersPerSecond: Double = 34

    @State private var visibleCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(displayedText)
            .font(font)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: text) {
                let count = text.count
                guard !reduceMotion else {
                    visibleCount = count
                    return
                }
                visibleCount = 0
                guard count > 0 else { return }
                let delay = max(0.008, 1.0 / max(1, charactersPerSecond))
                for index in 1...count {
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    visibleCount = index
                }
            }
    }

    private var displayedText: String {
        if visibleCount >= text.count {
            return text
        }
        let prefix = String(text.prefix(max(0, visibleCount)))
        return prefix + "▍"
    }
}

/// Kleine tanzende Balken für die Melodie-Karte.
struct DelightEqualizerBars: View {
    var color: Color
    var isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isActive || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<5, id: \.self) { index in
                    let height: CGFloat = isActive
                        ? CGFloat(4 + abs(sin(time * (3.1 + Double(index) * 0.6))) * 12)
                        : CGFloat(3 + (index % 3) * 2)
                    Capsule()
                        .fill(color.opacity(0.75))
                        .frame(width: 3, height: height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
