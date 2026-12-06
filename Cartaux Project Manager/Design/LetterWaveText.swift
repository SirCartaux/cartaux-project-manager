//
//  LetterWaveText.swift
//  Cartaux Project Manager
//


import SwiftUI

/// NEU (Buchstaben-Welle): Ein kurzer Titel, dessen BUCHSTABEN beim Klicken
/// nacheinander springen.
///
/// WIE – und warum genau so: über SwiftUIs `TextRenderer`. Der bekommt den
/// FERTIG GESETZTEN Text (Zeilen → Läufe → Glyphen) und darf jeden Buchstaben
/// einzeln zeichnen. Dadurch bleibt die Schrift exakt dieselbe wie überall
/// sonst: Zeilenumbruch, Unterschneidung, Ligaturen, Kürzung.
///
/// Der naheliegende Weg – den Text in einzelne `Text`-Ansichten zu zerlegen –
/// würde genau das zerstören: Leerzeichen verlören ihre Breite, Buchstabenpaare
/// ihre Unterschneidung („Va" rutschte auseinander), und aus einer Kundenliste
/// mit hundert Einträgen würden tausende winziger Ansichten.
///
/// Minimal gehalten: 6 % Skalierung und 3 Punkt Versatz am Höhepunkt. Und
/// bewusst NUR beim Klick: Eine zweite, dauerhaft an das Überfahren gekoppelte
/// Welle ließ eine Liste beim Durchfahren unruhig wirken.
struct LetterWaveText: View {

    let text: String
    let font: Font
    var lineLimit: Int? = 1
    var alignment: TextAlignment = .leading
    /// Zähler: Jede Erhöhung lässt die Buchstaben nacheinander springen.
    /// Bewusst ein Zähler und kein `Bool` – so spielt die Welle auch beim
    /// zweiten Klick auf dieselbe Zeile wieder ab. `0` = noch nie geklickt.
    var jumpPulse: Int = 0

    /// Abgelaufene Zeit der laufenden Welle in Sekunden. `nil` = keine Welle
    /// (alles in Ruhe). Ein Wert statt eines Fortschritts 0…1, weil die
    /// Staffelung pro Buchstabe in Zeit gerechnet wird – so bleibt der
    /// zeitliche Abstand zwischen zwei Buchstaben gleich, egal wie lang der
    /// Name ist.
    @State private var elapsed: Double?
    @State private var waveTask: Task<Void, Never>?

    var body: some View {
        Text(text)
            .font(font)
            .lineLimit(lineLimit)
            .multilineTextAlignment(alignment)
            .textRenderer(
                LetterWaveRenderer(
                    elapsed: elapsed,
                    letterDuration: Self.letterDuration,
                    stagger: Self.stagger
                )
            )
            // Der Klick startet die Sprung-Welle. Kein `onTapGesture` an
            // dieser Stelle – der Klick gehört der Zeile (siehe die Warnung in
            // `InlineRenameText`: eine eigene, folgenlose Geste würde ihn
            // schlucken).
            .onChange(of: jumpPulse) { _, newValue in
                guard newValue > 0 else { return }
                play()
            }
            .onDisappear { waveTask?.cancel() }
    }

    // MARK: - Zeitsteuerung

    /// Wie lange ein einzelner Buchstabe unterwegs ist. Bewusst gemächlich:
    /// Bei kürzeren Zeiten wirkt die Staffelung wie ein Zucken, erst ab etwa
    /// 0,2 s sieht man die Buchstaben wirklich nacheinander springen.
    private static let letterDuration: Double = 0.22
    /// Versatz zwischen zwei benachbarten Buchstaben. Er bestimmt, wie deutlich
    /// die Reihenfolge zu sehen ist – 22 ms sind ein klarer, aber noch zügiger
    /// Schwung.
    private static let stagger: Double = 0.022

    /// Spielt die Welle ab. Läuft sie schon, wird sie neu gestartet.
    ///
    /// GEÄNDERT (Einstellungen-Ausbau): Folgt den Einstellungen
    /// „Animationen“ und „Buchstaben springen beim Anklicken“. Ist eine der
    /// beiden aus, kehrt die Funktion sofort zurück – es wird keine Task
    /// gestartet und kein Zustand verändert, die Buchstaben stehen dann
    /// schlicht still.
    private func play() {
        let settings = AppSettingsStore.shared
        guard settings.animationsEnabled, settings.data.appearance.enableLetterWave else { return }
        waveTask?.cancel()
        // `elapsed = 0` ohne Animation setzen (nicht `withAnimation`): Die
        // Bewegung entsteht NICHT aus SwiftUI-Interpolation, sondern daraus,
        // dass hier 60-mal pro Sekunde ein neuer Wert gesetzt wird.
        elapsed = 0

        // Wie lange die Welle insgesamt läuft, hängt an der LÄNGE des Titels:
        // Der letzte Buchstabe startet erst nach (Anzahl − 1) × Staffelung.
        // Eine feste Dauer würde bei einem langen Kundennamen mitten in der
        // Bewegung abbrechen – der letzte Buchstabe wäre dann nicht fertig und
        // würde sichtbar zurückschnappen.
        let total = Double(max(0, text.count - 1)) * Self.stagger + Self.letterDuration + 0.06

        waveTask = Task { @MainActor in
            // ⚠️ GEMESSEN (2026-10-12, Prozess-Stichprobe mit `sample`):
            // 60 Bilder/s waren der teuerste DAUERPOSTEN im Hauptthread.
            // Jede dieser Zuweisungen lässt SwiftUI den Text neu zeichnen – und
            // weil er in einer `List`-Zeile liegt, hängt daran jedes Mal die
            // Zeilen- und Fenster-Auslegung (im Profil: `NSHostingView.layout()`
            // → `NSTableView`-Zeilenhöhen → `OutlineListCoordinator`, zusammen
            // über die Hälfte der Hauptthread-Zeit). Der Hauptthread war damit
            // für die Dauer der Welle ausgelastet; klickt man in dieser Zeit das
            // nächste Projekt an, verpasst die Welle ihre nächsten Bilder –
            // genau das sichtbare „die Animation bleibt kurz stehen".
            //
            // Für einen SPRUNG-Effekt sind 30 Bilder/s nicht zu unterscheiden
            // (jeder Buchstabe ist ohnehin 0,22 s unterwegs): halbe Last bei
            // gleichem Aussehen. Identische Werte dazwischen sind für SwiftUI
            // keine Änderung und kosten deshalb gar nichts.
            let step = 1.0 / 30.0
            var time = 0.0
            while time < total {
                guard !Task.isCancelled else { return }
                elapsed = time
                try? await Task.sleep(for: .seconds(step))
                time += step
            }
            guard !Task.isCancelled else { return }
            // Ruhe: `nil` heißt „kein Buchstabe bewegt sich".
            elapsed = nil
        }
    }
}

// MARK: - Der eigentliche Effekt

/// Zeichnet jeden Buchstaben einzeln und bewegt ihn entlang eines Bogens.
private struct LetterWaveRenderer: TextRenderer {

    /// Abgelaufene Zeit; `nil` = Ruhe.
    let elapsed: Double?
    let letterDuration: Double
    let stagger: Double

    /// Skalierung am Höhepunkt – bewusst nur wenige Prozent.
    private var peakScale: Double { 1.06 }
    /// Versatz am Höhepunkt in Punkt (negativ = nach oben).
    private var peakLift: Double { -3 }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var index = 0

        for line in layout {
            for run in line {
                for glyph in run {
                    let local = localPhase(at: index)
                    index += 1

                    // Ruhe: VOR dem Start oder schon vorbei. Einfach normal
                    // zeichnen – es darf kein Buchstabe fehlen.
                    guard let local, local > 0, local < 1 else {
                        ctx.draw(glyph)
                        continue
                    }

                    // Bogen 0 → 1 → 0 (`sin`): Der Buchstabe erreicht seinen
                    // Höhepunkt genau in der Mitte und kommt exakt an seinem
                    // Platz wieder an. Es braucht deshalb KEIN Zurücksetzen.
                    let bump = sin(.pi * local)
                    let scale = 1 + (peakScale - 1) * bump
                    let lift = peakLift * bump

                    var copy = ctx
                    let bounds = glyph.typographicBounds.rect
                    // Um die MITTE des Buchstabens skalieren. Ohne das würde
                    // er um seinen linken Rand wachsen und dadurch die ganze
                    // Zeile verschieben.
                    copy.translateBy(x: bounds.midX, y: bounds.midY + lift)
                    copy.scaleBy(x: scale, y: scale)
                    copy.translateBy(x: -bounds.midX, y: -bounds.midY)
                    copy.draw(glyph)
                }
            }
        }
    }

    /// Wann dieser Buchstabe dran ist: Der erste startet sofort, jeder weitere
    /// `stagger` später. Rückgabe `nil`, solange die Welle noch gar nicht
    /// läuft (Ruhe).
    private func localPhase(at index: Int) -> Double? {
        guard let elapsed else { return nil }
        let start = Double(index) * stagger
        guard elapsed > start else { return 0 }
        return (elapsed - start) / letterDuration
    }
}
