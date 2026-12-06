import SwiftUI

/// Der Glückskeks: erst ein Keks, dann ein Klick, dann eine Weissagung
/// und sechs Glückszahlen. Die Interaktion ist der Punkt – deshalb wird
/// die Karte nicht nach fünf Sekunden weggeblendet.
struct DelightFortuneCookieView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared
    @State private var cracked = false
    @State private var revealSlip = false

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FFF1D0") }
    private var accent: Color { palette.count > 1 ? palette[1] : Color(hex: "#E09F3E") }
    private var ink: Color { palette.count > 2 ? palette[2] : Color(hex: "#5C3D2E") }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                DelightKindChip(kind: .fortuneCookie, accent: accent, ink: ink, source: item.source)
                Spacer()
                DelightIconButton(systemName: "xmark", help: "Schließen", tint: ink, size: 23) {
                    engine.dismiss()
                }
            }

            ZStack {
                cookieStage
                if revealSlip {
                    slip
                        .transition(
                            .scale(scale: 0.72)
                            .combined(with: .opacity)
                            .combined(with: .offset(y: 12)))
                }
            }
            .frame(height: 170)

            if revealSlip {
                numbers
            } else {
                Text("Ein Keks. Eine Weisheit. Kein Risiko.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(ink.opacity(0.52))
            }

            HStack(spacing: 8) {
                if !cracked {
                    Button {
                        crack()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("Aufknacken")
                                .font(.appFont(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(paper)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 2) {
                        DelightIconButton(
                            systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                            help: "Merken",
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
                    }
                }
                Spacer()
                Text(cracked ? "Glück ist auch nur ein Ordner." : "Kritz hat hineingeflüstert.")
                    .font(.appFont(size: 9.5))
                    .foregroundStyle(ink.opacity(0.4))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 15)
        .padding(.bottom, 13)
        .frame(width: 352)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(paper)
                    .overlay(
                        DelightPaperBackground(paper: paper, ink: ink, accent: accent)
                            .opacity(0.26)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(ink.opacity(0.13), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 24, x: 0, y: 12)
        .accessibilityElement(children: .contain)
    }

    // MARK: Keks

    private var cookieStage: some View {
        ZStack {
            Ellipse()
                .fill(ink.opacity(0.10))
                .frame(width: 160, height: 16)
                .offset(y: 72)

            // Zwei Hälften. Vor dem Knacken liegen sie zusammen, danach
            // klappen sie auseinander – die Weisheit erscheint dazwischen.
            cookieHalf(flipped: false)
                .rotationEffect(.degrees(cracked ? -24 : -8))
                .offset(x: cracked ? -40 : -3, y: cracked ? 4 : 0)

            cookieHalf(flipped: true)
                .rotationEffect(.degrees(cracked ? 24 : 8))
                .offset(x: cracked ? 40 : 3, y: cracked ? 4 : 0)

            if !cracked {
                Text("🥠")
                    .font(.system(size: 54))
                    .opacity(0.10)
                    .offset(y: -2)
            }
        }
        .animation(.spring(response: 0.48, dampingFraction: 0.68), value: cracked)
        .accessibilityLabel("Glückskeks")
    }

    private func cookieHalf(flipped: Bool) -> some View {
        ZStack {
            CookieHalfShape()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.95), accent.opacity(0.62)],
                        startPoint: .top,
                        endPoint: .bottom))
                .overlay(
                    CookieHalfShape()
                        .stroke(ink.opacity(0.28), lineWidth: 1.2))
                .frame(width: 80, height: 110)
                .overlay(alignment: .center) {
                    VStack(spacing: 7) {
                        Circle().fill(ink.opacity(0.16)).frame(width: 4, height: 4)
                        Circle().fill(ink.opacity(0.12)).frame(width: 3, height: 3)
                        Circle().fill(ink.opacity(0.15)).frame(width: 5, height: 5)
                    }
                    .offset(x: flipped ? -9 : 9)
                }
                .scaleEffect(x: flipped ? -1 : 1, y: 1)
        }
    }

    // MARK: Weissagung

    private var slip: some View {
        VStack(spacing: 7) {
            Text("GLÜCKSKEKS")
                .font(.appFont(size: 8.5, weight: .bold))
                .tracking(2)
                .foregroundStyle(accent)
            Text(item.body)
                .font(.system(size: 14, weight: .medium, design: .serif))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 252)
        .background(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(red: 0.99, green: 0.97, blue: 0.90))
                .shadow(color: .black.opacity(0.13), radius: 7, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        )
        .rotationEffect(.degrees(-0.8))
    }

    private var numbers: some View {
        VStack(spacing: 5) {
            Text("DEINE GLÜCKSZAHLEN")
                .font(.appFont(size: 8, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(ink.opacity(0.45))
            HStack(spacing: 6) {
                ForEach(Array(item.options.prefix(6).enumerated()), id: \.offset) { _, number in
                    Text(number)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(accent.opacity(0.16))
                                .overlay(Circle().stroke(accent.opacity(0.28), lineWidth: 0.7))
                        )
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func crack() {
        DelightSoundPlayer.shared.play(notes: ["E4", "G4", "C5"], tempo: 0.18)
        withAnimation(.spring(response: 0.46, dampingFraction: 0.66)) {
            cracked = true
        }
        Task {
            try? await Task.sleep(for: .seconds(0.18))
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                revealSlip = true
            }
        }
    }
}

/// Eine Kekshälfte: außen eine bauchige Kurve, innen eine flachere.
/// Gespiegelt ergibt das die typische Glückskeks-Form.
struct CookieHalfShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control: CGPoint(x: rect.minX - rect.width * 0.24, y: rect.midY))
        path.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.minY),
            control: CGPoint(x: rect.minX + rect.width * 0.30, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
