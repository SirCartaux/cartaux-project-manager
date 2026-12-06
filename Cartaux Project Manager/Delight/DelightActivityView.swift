import SwiftUI

/// Rätsel, Mutprobe und Mini-Quest – die drei Versüßer, bei denen man
/// tatsächlich etwas tut.
struct DelightActivityView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#FFF7E6") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                DelightKindChip(kind: item.kind, accent: accent, ink: ink, source: item.source)
                Spacer()
                DelightIconButton(systemName: "xmark", help: "Schließen", tint: ink, size: 23) {
                    cancelTimer()
                    engine.dismiss()
                }
            }

            Text(item.body)
                .font(.appFont(size: 15.5, weight: .medium))
                .foregroundStyle(ink.opacity(0.92))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            switch item.kind {
            case .riddle:
                RiddleContent(item: item, accent: accent, ink: ink, paper: paper)
            case .microChallenge:
                ChallengeContent(item: item, accent: accent, ink: ink, paper: paper, onCancel: cancelTimer)
            case .tinyQuest:
                QuestContent(item: item, accent: accent, ink: ink, paper: paper)
            default:
                EmptyView()
            }

            footer
        }
        .padding(.horizontal, 17)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 392, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(paper)
                    .overlay(
                        DelightPaperBackground(paper: paper, ink: ink, accent: accent)
                            .opacity(0.26)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(ink.opacity(0.12), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 22, x: 0, y: 11)
        .accessibilityElement(children: .contain)
        .onDisappear { cancelTimer() }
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
        }
    }

    private func cancelTimer() {
        // Der Timer lebt in `ChallengeContent`; die Karte wird ohnehin
        // zerstört. Hier bleibt bewusst nur der Sound stehen.
        DelightSoundPlayer.shared.stop()
    }
}

// MARK: - Rätsel

private struct RiddleContent: View {
    let item: DelightItem
    let accent: Color
    let ink: Color
    let paper: Color

    @State private var selected: Int?
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(item.options.enumerated()), id: \.offset) { index, option in
                optionButton(index: index, option: option)
            }

            if item.options.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { revealed = true }
                    DelightSoundPlayer.shared.playChime()
                } label: {
                    Text(revealed ? (item.answer ?? item.punchline ?? "Mehr weiß Kritz auch nicht.") : "Auflösung zeigen")
                        .font(.appFont(size: 11.5, weight: .medium))
                        .foregroundStyle(ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(accent.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }

            if let selected, let explanation = item.answer, !explanation.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: selected == item.answerIndex ? "checkmark.seal.fill" : "lightbulb.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected == item.answerIndex ? Color(hex: "#3D9970") : accent)
                        .padding(.top, 1)
                    Text(explanation)
                        .font(.appFont(size: 11))
                        .foregroundStyle(ink.opacity(0.66))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func optionButton(index: Int, option: String) -> some View {
        let isCorrect = index == item.answerIndex
        let isSelected = selected == index
        let showCorrect = selected != nil && isCorrect
        let showWrong = selected != nil && isSelected && !isCorrect

        let fill: Color = showCorrect
            ? Color(hex: "#3D9970").opacity(0.18)
            : (showWrong ? Color(hex: "#D1495B").opacity(0.16) : accent.opacity(0.08))
        let stroke: Color = showCorrect
            ? Color(hex: "#3D9970").opacity(0.55)
            : (showWrong ? Color(hex: "#D1495B").opacity(0.55) : ink.opacity(0.10))

        let letter = ["A", "B", "C", "D"][min(index, 3)]
        return Button {
            guard selected == nil else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                selected = index
            }
            if isCorrect {
                DelightSoundPlayer.shared.play(notes: ["C5", "E5", "G5", "C5"], tempo: 0.16)
            } else {
                AppFeedback.errorBeep()
            }
        } label: {
            HStack(spacing: 9) {
                Text(letter)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.62))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(ink.opacity(0.07)))
                Text(option)
                    .font(.appFont(size: 12.5))
                    .foregroundStyle(ink.opacity(0.88))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if showCorrect {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: "#3D9970"))
                } else if showWrong {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: "#D1495B"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(fill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(stroke, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .disabled(selected != nil)
    }
}

// MARK: - Mutprobe

private struct ChallengeContent: View {
    let item: DelightItem
    let accent: Color
    let ink: Color
    let paper: Color
    let onCancel: () -> Void

    @State private var remaining: Int?
    @State private var finished = false
    @State private var countdown: Task<Void, Never>?

    private let total = 60

    var body: some View {
        HStack(spacing: 14) {
            ring
            VStack(alignment: .leading, spacing: 8) {
                if finished {
                    Text("Geschafft.")
                        .font(.appFont(size: 15, weight: .semibold))
                        .foregroundStyle(ink)
                    if let punchline = item.punchline {
                        Text(punchline)
                            .font(.appFont(size: 11))
                            .foregroundStyle(ink.opacity(0.60))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if remaining != nil {
                    Text("Läuft. Du musst nichts mehr tun, außer weitermachen.")
                        .font(.appFont(size: 11.5))
                        .foregroundStyle(ink.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Abbrechen") { stop() }
                        .buttonStyle(.plain)
                        .font(.appFont(size: 11))
                        .foregroundStyle(ink.opacity(0.45))
                } else {
                    Button {
                        start()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                                .font(.system(size: 11, weight: .semibold))
                            Text("60 Sekunden starten")
                                .font(.appFont(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .onDisappear { stop() }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.14), lineWidth: 7)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    accent,
                    style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: progress)
            if finished {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(accent)
            } else if let remaining {
                Text("\(remaining)")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                    .monospacedDigit()
            } else {
                Image(systemName: "figure.mind.and.body")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(ink.opacity(0.55))
            }
        }
        .frame(width: 72, height: 72)
    }

    private var progress: Double {
        if finished { return 1 }
        guard let remaining else { return 1 }
        return max(0, min(1, Double(remaining) / Double(total)))
    }

    private func start() {
        remaining = total
        finished = false
        countdown?.cancel()
        countdown = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let value = remaining else { return }
                if value <= 1 {
                    remaining = 0
                    finished = true
                    DelightSoundPlayer.shared.play(notes: ["C5", "E5", "G5", "C5"], tempo: 0.17)
                    return
                }
                remaining = value - 1
            }
        }
    }

    private func stop() {
        countdown?.cancel()
        countdown = nil
        if !finished {
            remaining = nil
        }
    }
}

// MARK: - Mini-Quest

private struct QuestContent: View {
    let item: DelightItem
    let accent: Color
    let ink: Color
    let paper: Color

    @State private var done = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button {
                guard !done else { return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.62)) { done = true }
                DelightSoundPlayer.shared.play(notes: ["G4", "C5", "E5", "G5"], tempo: 0.17)
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(done ? accent : accent.opacity(0.10))
                            .frame(width: 28, height: 28)
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .transition(.scale.combined(with: .opacity))
                        } else {
                            Circle()
                                .stroke(accent.opacity(0.45), lineWidth: 1.2)
                                .frame(width: 28, height: 28)
                        }
                    }
                    Text(done ? "Erledigt." : "Als erledigt markieren")
                        .font(.appFont(size: 12, weight: .semibold))
                        .foregroundStyle(ink.opacity(done ? 0.9 : 0.72))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(done ? 0.15 : 0.07))
                )
            }
            .buttonStyle(.plain)

            if done, let punchline = item.punchline {
                HStack(alignment: .top, spacing: 7) {
                    Text("✨")
                        .font(.system(size: 12))
                    Text(punchline)
                        .font(.appFont(size: 11))
                        .foregroundStyle(ink.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
