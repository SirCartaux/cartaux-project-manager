import SwiftUI

/// Ein kurzer Konfetti-Regen über dem ganzen Fenster. Kein Klickziel, keine
/// Bestätigung – einfach ein Moment, in dem etwas gefeiert wird.
struct DelightBurstView: View {
    let show: DelightShow

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FFE066") }
    private var accent: Color { palette.count > 1 ? palette[1] : .pink }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    private var emojis: [String] {
        item.emojis.isEmpty ? ["🎉", "✨", "🎊"] : item.emojis
    }

    var body: some View {
        ZStack {
            DelightConfettiCanvas(
                seed: show.id,
                start: show.shownAt,
                palette: palette,
                emojis: emojis)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            VStack {
                Spacer()
                banner
                    .padding(.bottom, 54)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var banner: some View {
        HStack(spacing: 11) {
            Text(emojis.prefix(2).joined())
                .font(.system(size: 27))
                .rotationEffect(.degrees(-8))
            VStack(alignment: .leading, spacing: 2) {
                Text("KONFETTI")
                    .font(.appFont(size: 8.5, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(accent)
                Text(item.body)
                    .font(.appFont(size: 14.5, weight: .medium))
                    .foregroundStyle(ink.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .background {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(paper)
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(ink.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 8)
        .rotationEffect(.degrees(-1.2))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.body)
    }
}

/// Die eigentliche Partikelphysik. Bewusst über `TimelineView` und
/// `Canvas`: keine hunderten Views, keine Animationskette, die bei jedem
/// Frame neu aufgebaut wird. Nach fünf Sekunden ist der Regen vorbei und
/// es wird nichts mehr gezeichnet.
struct DelightConfettiCanvas: View {
    let seed: UUID
    let start: Date
    let palette: [Color]
    let emojis: [String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            EmptyView()
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                Canvas { graphics, size in
                    let elapsed = context.date.timeIntervalSince(start)
                    guard elapsed >= 0, elapsed < 5.2 else { return }
                    draw(in: &graphics, size: size, elapsed: elapsed)
                }
            }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let colors = palette.isEmpty
            ? [Color(hex: "#FF6B6B"), Color(hex: "#FFE066"), Color(hex: "#4ECDC4")]
            : palette
        let origin = CGPoint(x: size.width * 0.5, y: size.height * 0.36)
        let particleCount = 64
        let gravity = 220.0

        for index in 0..<particleCount {
            var random = DelightRandom(seed: "\(seed.uuidString)-confetti-\(index)")
            let angle = Double(random.int(below: 360)) * .pi / 180
            let speed = 150.0 + random.double() * 280.0
            let spin = (random.double() - 0.5) * 720.0
            let delay = random.double() * 0.16
            let localTime = max(0, elapsed - delay)
            guard localTime > 0 else { continue }

            let drag = 0.72
            let distance = speed * localTime * drag
            let x = origin.x + CGFloat(cos(angle) * distance)
            let y = origin.y
                + CGFloat(sin(angle) * distance * 0.55)
                + CGFloat(0.5 * gravity * localTime * localTime)
            guard y < size.height + 30 else { continue }

            let opacity = max(0, 1 - max(0, localTime - 3.4) / 1.6)
            guard opacity > 0 else { continue }

            if index % 3 == 0, !emojis.isEmpty {
                let emoji = emojis[index % emojis.count]
                context.opacity = opacity
                context.draw(
                    Text(emoji).font(.system(size: CGFloat(15 + random.double() * 9))),
                    at: CGPoint(x: x, y: y),
                    anchor: .center)
                context.opacity = 1
            } else {
                let width = CGFloat(4 + random.double() * 4)
                let height = CGFloat(8 + random.double() * 7)
                let color = colors[index % colors.count]
                context.drawLayer { layer in
                    layer.translateBy(x: x, y: y)
                    layer.rotate(by: .degrees(spin * localTime))
                    let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
                    layer.fill(
                        Path(roundedRect: rect, cornerRadius: 1.2),
                        with: .color(color.opacity(opacity)))
                }
            }
        }
    }
}
