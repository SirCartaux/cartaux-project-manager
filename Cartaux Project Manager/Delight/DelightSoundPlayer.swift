import Foundation
import AVFoundation
import Observation

/// Spielt die winzigen Melodien, die DeepSeek für „Ohrwurm-Skizze“ und
/// „Mini-Soundtrack“ erfindet – und liest auf Wunsch einen Versüßer vor.
///
/// **Warum lokal synthetisiert statt heruntergeladen?** Ein KI-Modell, das
/// Töne als Datei liefert, wäre teuer und langsam. Die KI liefert hier nur
/// fünf bis acht Notennamen; die eigentliche Klangerzeugung passiert auf
/// dem Mac mit einer Handvoll Sinuswellen. Das kostet keinen Cent, klingt
/// für einen kurzen Ohrwurm völlig ausreichend und funktioniert offline.
@MainActor
@Observable
final class DelightSoundPlayer {
    static let shared = DelightSoundPlayer()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let speech = AVSpeechSynthesizer()
    private var isConfigured = false
    private var stopTask: Task<Void, Never>?

    private(set) var isPlaying = false

    private init() {}

    // MARK: Melodie

    /// Spielt eine Folge von Notennamen (z. B. `["C4", "E4", "G4"]`).
    func play(notes: [String], tempo: Double = 0.28) {
        let frequencies = notes.compactMap(Self.frequency(for:)).prefix(12).map { $0 }
        guard !frequencies.isEmpty else { return }
        guard let buffer = makeBuffer(frequencies: Array(frequencies), noteDuration: max(0.12, min(tempo, 0.6))) else {
            return
        }
        guard configureIfNeeded(format: buffer.format) else { return }

        do {
            if !engine.isRunning {
                try engine.start()
            }
        } catch {
            print("⚠️ Alltagsversüßer: Audioausgabe nicht verfügbar: \(error)")
            return
        }

        stopTask?.cancel()
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        isPlaying = true

        let total = Double(buffer.frameLength) / buffer.format.sampleRate
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(total + 0.1))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.isPlaying = false
            }
        }
    }

    /// Der leise Begrüßungston beim Erscheinen einer Karte. Bewusst kurz
    /// und weich – er soll die Aufmerksamkeit nicht aus dem Arbeitsfluss
    /// reißen.
    func playChime() {
        play(notes: ["C5", "E5", "G5"], tempo: 0.22)
    }

    // MARK: Vorlesen

    func speak(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if speech.isSpeaking {
            speech.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = 0.47
        utterance.pitchMultiplier = 1.18
        utterance.volume = 0.85
        speech.speak(utterance)
    }

    func stopSpeaking() {
        if speech.isSpeaking {
            speech.stopSpeaking(at: .immediate)
        }
    }

    func stop() {
        stopTask?.cancel()
        player.stop()
        isPlaying = false
    }

    // MARK: Klangerzeugung

    private func configureIfNeeded(format: AVAudioFormat) -> Bool {
        if !isConfigured {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.55
            isConfigured = true
        }
        return true
    }

    private func makeBuffer(frequencies: [Double], noteDuration: Double) -> AVAudioPCMBuffer? {
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return nil
        }
        let fade = 0.14
        let totalSeconds = noteDuration * Double(frequencies.count) + fade
        let frameCount = AVAudioFrameCount(totalSeconds * sampleRate)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = frameCount

        for index in 0..<Int(frameCount) {
            channel[index] = 0
        }

        for (noteIndex, frequency) in frequencies.enumerated() {
            let start = Int(Double(noteIndex) * noteDuration * sampleRate)
            let frames = Int(noteDuration * sampleRate)
            guard start < Int(frameCount) else { break }
            let usable = min(frames, Int(frameCount) - start)
            guard usable > 0 else { break }

            for frame in 0..<usable {
                let time = Double(frame) / sampleRate
                // Weiche Hüllkurve: kurzer Anschlag, sanftes Ausklingen.
                let attack = min(1, time / 0.012)
                let release = exp(-time * 7.5)
                let envelope = attack * release
                // Grundton plus leichte Oktave – das klingt nach kleinem
                // Glockenspiel statt nach Testsignal.
                let sample = sin(2 * .pi * frequency * time) * 0.72
                    + sin(2 * .pi * frequency * 2 * time) * 0.10
                channel[start + frame] += Float(sample * envelope * 0.12)
            }
        }

        return buffer
    }

    // MARK: Noten

    /// Wandelt „C4“, „F#5“ oder „Bb3“ in eine Frequenz um. Ungültige
    /// Noten werden übersprungen, nicht als Fehler behandelt – die KI darf
    /// ruhig einmal danebenliegen.
    static func frequency(for note: String) -> Double? {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return nil }
        let names: [Character: Int] = [
            "C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11
        ]
        guard let base = names[Character(first.uppercased())] else { return nil }

        var index = trimmed.index(after: trimmed.startIndex)
        var semitone = base
        if index < trimmed.endIndex {
            let accidental = trimmed[index]
            if accidental == "#" || accidental == "♯" {
                semitone += 1
                index = trimmed.index(after: index)
            } else if accidental == "b" || accidental == "♭" || accidental == "B" {
                semitone -= 1
                index = trimmed.index(after: index)
            }
        }
        let octaveText = trimmed[index...]
        guard let octave = Int(octaveText), (0...9).contains(octave) else { return nil }
        let midi = (octave + 1) * 12 + semitone
        return 440.0 * pow(2.0, (Double(midi) - 69.0) / 12.0)
    }
}
