import SwiftUI

/// Ein kurzes Lichtbad: Zwei weiche Farbwolken legen sich für ein paar
/// Sekunden über das Fenster, unten flüstert eine kleine Nachricht.
///
/// Bewusst nicht klickbar und ohne Abdunklung – der Arbeitsfluss bleibt
/// sichtbar. Es ist eher ein Sonnenfleck als ein Fenster.
struct DelightGlowView: View {
    let show: DelightShow

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#A8DADC") }
    private var accent: Color { palette.count > 1 ? palette[1] : .teal }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
            let elapsed = context.date.timeIntervalSince(show.shownAt)
            ZStack {
                Color.clear
                    .background {
                        ZStack {
                            RadialGradient(
                                colors: [paper.opacity(0.55), paper.opacity(0.0)],
                                center: .init(x: 0.18 + sin(elapsed * 0.35) * 0.05,
                                              y: 0.22 + cos(elapsed * 0.28) * 0.04),
                                startRadius: 10,
                                endRadius: 520)
                            RadialGradient(
                                colors: [accent.opacity(0.42), accent.opacity(0.0)],
                                center: .init(x: 0.84 + cos(elapsed * 0.31) * 0.05,
                                              y: 0.76 + sin(elapsed * 0.4) * 0.04),
                                startRadius: 10,
                                endRadius: 560)
                            RadialGradient(
                                colors: [ink.opacity(0.16), .clear],
                                center: .center,
                                startRadius: 220,
                                endRadius: 760)
                        }
                        .blendMode(.plusLighter)
                    }

                VStack {
                    Spacer()
                    whisper
                        .padding(.bottom, 44)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }

    private var whisper: some View {
        HStack(spacing: 8) {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
            Text(item.body)
                .font(.appFont(size: 12.5, weight: .medium))
                .foregroundStyle(ink.opacity(0.82))
            if !item.emojis.isEmpty {
                Text(item.emojis.prefix(2).joined())
                    .font(.system(size: 12))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(.regularMaterial)
                .overlay(Capsule().stroke(.white.opacity(0.28), lineWidth: 0.7))
        )
        .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        .accessibilityElement(children: .combine)
    }
}
