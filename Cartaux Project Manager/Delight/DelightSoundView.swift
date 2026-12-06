import SwiftUI

/// Die Karte für „Mini-Soundtrack“: eine kleine, lokal synthetisierte
/// Melodie, die man auf Knopfdruck hört. Kein Download, keine Datei – nur
/// fünf bis acht Noten, die die KI ausgedacht hat.
struct DelightSoundView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared
    @State private var sound = DelightSoundPlayer.shared

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#E8F8F5") }
    private var accent: Color { palette.count > 1 ? palette[1] : .teal }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            KritzMascot(
                mood: .happy,
                palette: palette,
                size: 88)
                .offset(y: 6)

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    DelightKindChip(kind: item.kind, accent: accent, ink: ink, source: item.source)
                    Spacer(minLength: 4)
                    DelightIconButton(systemName: "xmark", help: "Schließen", tint: ink, size: 22) {
                        sound.stop()
                        engine.dismiss()
                    }
                }

                Text(item.body)
                    .font(.appFont(size: 14.5, weight: .medium))
                    .foregroundStyle(ink.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                if let punchline = item.punchline, !punchline.isEmpty {
                    Text(punchline)
                        .font(.appFont(size: 10.5))
                        .italic()
                        .foregroundStyle(ink.opacity(0.52))
                }

                HStack(spacing: 9) {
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
                        .foregroundStyle(paper)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.plain)

                    DelightEqualizerBars(color: accent, isActive: sound.isPlaying)
                        .frame(width: 42, height: 18)

                    Spacer()

                    noteDots
                }

                HStack(spacing: 2) {
                    DelightIconButton(
                        systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                        help: "Merken",
                        tint: engine.isFavorite(item) ? Color(hex: "#D1495B") : ink,
                        size: 23) {
                            engine.toggleFavorite(item)
                        }
                    DelightIconButton(systemName: "doc.on.doc", help: "Text kopieren", tint: ink, size: 23) {
                        engine.copyText(item)
                    }
                    DelightIconButton(systemName: "speaker.wave.2", help: "Vorlesen", tint: ink, size: 23) {
                        engine.speak(item)
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 15)
            .padding(.top, 13)
            .padding(.bottom, 10)
            .frame(width: 356, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(paper)
                        .overlay(
                            DelightPaperBackground(paper: paper, ink: ink, accent: accent)
                                .opacity(0.24)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(ink.opacity(0.12), lineWidth: 1)
                }
            }
            .shadow(color: .black.opacity(0.20), radius: 18, x: 0, y: 9)
        }
        .onDisappear { sound.stop() }
        .accessibilityElement(children: .contain)
    }

    private var noteDots: some View {
        HStack(spacing: 3) {
            ForEach(Array(item.notes.prefix(6).enumerated()), id: \.offset) { index, _ in
                Circle()
                    .fill(accent.opacity(0.18 + Double(index) * 0.07))
                    .frame(width: 7, height: 7)
            }
        }
    }
}
