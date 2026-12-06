import SwiftUI
import AppKit

// MARK: - Kritz

/// Kritz, der Kritzelgeist: ein kleiner, leicht verzogen wirkender
/// Tintenklecks mit Bleistift, Wangen und einem Gesicht, das je nach
/// Versüßer anders guckt.
///
/// **Warum eine gezeichnete Figur statt eines Emojis?** Ein Emoji sieht in
/// jeder App gleich aus. Eine eigene Figur macht die Einblendungen
/// wiedererkennbar – und sie kann blinzeln, atmen und mit dem Bleistift
/// wackeln. Das ist der Unterschied zwischen „Popup“ und „kleiner Moment“.
struct KritzMascot: View {
    var mood: KritzMood = .happy
    var palette: [Color] = [Color(hex: "#FFF4D6"), Color(hex: "#F2A65A"), Color(hex: "#2B2B2B")]
    var size: CGFloat = 92
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blinking = false
    @State private var breathing = false

    private var paper: Color { palette.first ?? Color(hex: "#FFF4D6") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        ZStack {
            // Boden-Schatten – verankert die Figur, sonst schwebt sie.
            Ellipse()
                .fill(ink.opacity(0.12))
                .frame(width: size * 0.58, height: size * 0.10)
                .offset(y: size * 0.43)

            pencil
                .rotationEffect(.degrees(22))
                .offset(x: size * 0.31, y: size * 0.10)

            ZStack {
                KritzBlobShape()
                    .fill(
                        LinearGradient(
                            colors: [paper, paper.opacity(0.90)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing))
                    .overlay(
                        KritzBlobShape()
                            .stroke(ink.opacity(0.88), lineWidth: max(1.4, size * 0.022)))
                    .shadow(color: ink.opacity(0.20), radius: size * 0.06, x: 0, y: size * 0.035)

                cheeks
                eyes
                mouth
            }
            .frame(width: size * 0.80, height: size * 0.82)
            .rotationEffect(.degrees(breathing ? 2.2 : -2.2))

            if mood == .sleepy {
                Text("z")
                    .font(.system(size: size * 0.16, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.45))
                    .offset(x: size * 0.30, y: -size * 0.28)
                Text("z")
                    .font(.system(size: size * 0.11, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.30))
                    .offset(x: size * 0.39, y: -size * 0.40)
            }
            if mood == .wow || mood == .curious {
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.13, weight: .bold))
                    .foregroundStyle(accent)
                    .offset(x: -size * 0.36, y: -size * 0.30)
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            guard animated, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .task(id: mood) {
            guard animated, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 2.4...5.2)))
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.07)) { blinking = true }
                try? await Task.sleep(for: .seconds(0.13))
                withAnimation(.easeOut(duration: 0.09)) { blinking = false }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Teile

    private var pencil: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: size * 0.022, style: .continuous)
                .fill(accent)
                .frame(width: size * 0.07, height: size * 0.42)
            RoundedRectangle(cornerRadius: size * 0.015, style: .continuous)
                .fill(Color(hex: "#E8A0A0"))
                .frame(width: size * 0.07, height: size * 0.075)
                .offset(y: -size * 0.012)
            Triangle()
                .fill(Color(hex: "#E7C79B"))
                .frame(width: size * 0.07, height: size * 0.06)
                .rotationEffect(.degrees(180))
                .offset(y: size * 0.43)
            Circle()
                .fill(ink.opacity(0.8))
                .frame(width: size * 0.022, height: size * 0.022)
                .offset(y: size * 0.475)
        }
        .frame(width: size * 0.10, height: size * 0.50)
    }

    private var cheeks: some View {
        HStack(spacing: size * 0.22) {
            Ellipse()
                .fill(accent.opacity(0.30))
                .frame(width: size * 0.10, height: size * 0.055)
            Ellipse()
                .fill(accent.opacity(0.30))
                .frame(width: size * 0.10, height: size * 0.055)
        }
        .offset(y: size * 0.13)
    }

    private var eyes: some View {
        HStack(spacing: size * 0.15) {
            eye(isWinking: mood == .wink)
            eye(isWinking: false)
        }
        .offset(y: -size * 0.04)
    }

    @ViewBuilder
    private func eye(isWinking: Bool) -> some View {
        let closed = blinking || isWinking || mood == .sleepy
        let height: CGFloat = mood == .wow ? size * 0.11 : size * 0.095
        if mood == .wow {
            ZStack {
                Circle().fill(.white).frame(width: size * 0.10, height: size * 0.10)
                Circle().fill(ink).frame(width: size * 0.045, height: size * 0.045)
            }
        } else if mood == .smug {
            Capsule()
                .fill(ink)
                .frame(width: size * 0.075, height: closed ? size * 0.012 : size * 0.055)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(paper)
                        .frame(height: size * 0.026)
                }
        } else {
            Capsule()
                .fill(ink)
                .frame(width: size * 0.06, height: closed ? size * 0.012 : height)
        }
    }

    private var mouth: some View {
        KritzMouthShape(mood: mood)
            .stroke(ink.opacity(0.85),
                    style: StrokeStyle(lineWidth: max(1.4, size * 0.018), lineCap: .round))
            .frame(width: size * 0.22, height: size * 0.11)
            .offset(y: size * 0.15)
    }
}

/// Der Körper: eine leicht asymmetrische Blase mit gewelltem Saum. Die
/// Kurven sind absichtlich nicht mathematisch glatt – Kritz ist gezeichnet,
/// nicht konstruiert.
struct KritzBlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + w * x, y: rect.minY + h * y)
        }

        var path = Path()
        path.move(to: point(0.50, 0.03))
        path.addCurve(to: point(0.93, 0.36),
                      control1: point(0.69, 0.00),
                      control2: point(0.89, 0.14))
        path.addCurve(to: point(0.89, 0.70),
                      control1: point(0.96, 0.48),
                      control2: point(0.93, 0.61))
        path.addCurve(to: point(0.78, 0.76),
                      control1: point(0.87, 0.76),
                      control2: point(0.82, 0.72))
        path.addCurve(to: point(0.67, 0.81),
                      control1: point(0.74, 0.80),
                      control2: point(0.71, 0.84))
        path.addCurve(to: point(0.54, 0.75),
                      control1: point(0.62, 0.79),
                      control2: point(0.59, 0.72))
        path.addCurve(to: point(0.42, 0.81),
                      control1: point(0.49, 0.79),
                      control2: point(0.47, 0.84))
        path.addCurve(to: point(0.31, 0.75),
                      control1: point(0.37, 0.79),
                      control2: point(0.35, 0.71))
        path.addCurve(to: point(0.20, 0.79),
                      control1: point(0.26, 0.78),
                      control2: point(0.24, 0.82))
        path.addCurve(to: point(0.09, 0.69),
                      control1: point(0.15, 0.77),
                      control2: point(0.11, 0.73))
        path.addCurve(to: point(0.07, 0.36),
                      control1: point(0.05, 0.59),
                      control2: point(0.03, 0.48))
        path.addCurve(to: point(0.50, 0.03),
                      control1: point(0.10, 0.14),
                      control2: point(0.31, 0.00))
        path.closeSubpath()
        return path
    }
}

struct KritzMouthShape: Shape {
    var mood: KritzMood

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        switch mood {
        case .happy, .wink:
            path.move(to: CGPoint(x: rect.minX + w * 0.10, y: rect.minY + h * 0.30))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + w * 0.90, y: rect.minY + h * 0.30),
                control: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 1.15))
        case .smug:
            path.move(to: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.62))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + w * 0.88, y: rect.minY + h * 0.28),
                control: CGPoint(x: rect.minX + w * 0.56, y: rect.minY + h * 0.18))
        case .curious:
            path.addEllipse(in: CGRect(x: rect.minX + w * 0.32, y: rect.minY + h * 0.10,
                                      width: w * 0.36, height: h * 0.65))
        case .sleepy:
            path.move(to: CGPoint(x: rect.minX + w * 0.25, y: rect.minY + h * 0.45))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + w * 0.75, y: rect.minY + h * 0.45),
                control: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.80))
        case .wow:
            path.addEllipse(in: CGRect(x: rect.minX + w * 0.28, y: rect.minY + h * 0.05,
                                      width: w * 0.44, height: h * 0.80))
        }
        return path
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Sprechblase

/// Die Blase mit dem kleinen Zipfel unten links. Der Zipfel ist ein
/// separates Dreieck hinter dem Körper – so bleibt die Kontur sauber, ohne
/// dass eine einzige, extrem komplizierte Pfadkurve gepflegt werden muss.
struct SpeechBubbleShape: View {
    var paper: Color
    var ink: Color
    var cornerRadius: CGFloat = 20

    var body: some View {
        ZStack(alignment: .topLeading) {
            BubbleTailShape()
                .fill(paper)
                .overlay(
                    BubbleTailShape()
                        .stroke(ink.opacity(0.20), lineWidth: 1))
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(paper)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(ink.opacity(0.20), lineWidth: 1))
        }
    }
}

struct BubbleTailShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.minX
        let y = rect.maxY
        path.move(to: CGPoint(x: x + 26, y: y - 34))
        path.addQuadCurve(
            to: CGPoint(x: x - 7, y: y + 11),
            control: CGPoint(x: x + 3, y: y - 6))
        path.addQuadCurve(
            to: CGPoint(x: x + 62, y: y - 22),
            control: CGPoint(x: x + 28, y: y - 2))
        path.closeSubpath()
        return path
    }
}

// MARK: - Papier

/// Der Papier-Look, den fast alle Karten teilen: ein sehr weicher Verlauf,
/// ein paar kaum sichtbare Punkte und eine warme Ecke. Bewusst dezent –
/// die Inhalte sollen wirken, nicht das Hintergrundmuster.
struct DelightPaperBackground: View {
    var paper: Color
    var ink: Color
    var accent: Color

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    paper,
                    paper.opacity(0.96),
                    accent.opacity(0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing)
            Canvas { context, size in
                let spacing: CGFloat = 18
                let dot = Color(red: 0.15, green: 0.13, blue: 0.11).opacity(0.07)
                var y: CGFloat = spacing
                while y < size.height {
                    var x: CGFloat = spacing
                    while x < size.width {
                        context.fill(
                            Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)),
                            with: .color(dot))
                        x += spacing
                    }
                    y += spacing
                }
            }
            RadialGradient(
                colors: [accent.opacity(0.16), .clear],
                center: .topTrailing,
                startRadius: 8,
                endRadius: 240)
        }
    }
}

// MARK: - Gemeinsame Bedienelemente

/// Ein kleiner runder Symbolknopf. Die Hover-Fläche ist etwas größer als
/// das Symbol, damit man ihn auch mit der Maus sicher trifft.
struct DelightIconButton: View {
    let systemName: String
    var help: String = ""
    var tint: Color = .primary
    var isActive: Bool = false
    var size: CGFloat = 26
    var action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: max(10, size * 0.46), weight: .semibold))
                .foregroundStyle(isActive ? Color.white : tint.opacity(hovering ? 1 : 0.72))
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(isActive ? tint : (hovering ? tint.opacity(0.13) : .clear))
                )
                .scaleEffect(hovering && !reduceMotion ? 1.07 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help.isEmpty ? systemName : help)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

struct DelightKindChip: View {
    let kind: DelightKind
    var accent: Color
    var ink: Color
    var source: DelightSource? = nil

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: kind.icon)
                .font(.system(size: 8.5, weight: .bold))
            Text(kind.title.uppercased())
                .font(.appFont(size: 9, weight: .semibold))
                .tracking(0.7)
            if let source {
                Circle()
                    .fill(source == .ai ? accent : ink.opacity(0.35))
                    .frame(width: 4, height: 4)
            }
        }
        .foregroundStyle(ink.opacity(0.72))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(accent.opacity(0.14))
                .overlay(Capsule().stroke(accent.opacity(0.22), lineWidth: 0.5))
        )
    }
}

/// Die drei bis vier Emojis, die wie angepinnte Doodles um die Karte
/// schweben. Position und Drehung hängen an der Item-ID und sind damit
/// stabil – kein Zappeln bei jedem Neuzeichnen.
struct DelightEmojiCloud: View {
    let emojis: [String]
    let seed: UUID
    var size: CGFloat = 19

    var body: some View {
        ZStack {
            ForEach(Array(emojis.prefix(4).enumerated()), id: \.offset) { index, emoji in
                let angle = Double(index) * (360.0 / Double(max(1, emojis.count))) + 25
                let radius = size * 1.7
                Text(emoji)
                    .font(.system(size: size))
                    .rotationEffect(.degrees(angle / 3 - 12))
                    .offset(
                        x: cos(angle * .pi / 180) * radius,
                        y: sin(angle * .pi / 180) * radius * 0.55)
                    .opacity(0.9)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Ein Typ-Abzeichen mit „KI“ oder „lokal“ für die Galerie.
struct DelightSourceBadge: View {
    let source: DelightSource
    var tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: source.icon)
                .font(.system(size: 8, weight: .bold))
            Text(source.label)
                .font(.appFont(size: 9, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}
