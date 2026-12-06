//
//  AudioTrimEditorView.swift
//  Cartaux Project Manager
//
//  NEU (Zuschneiden, 2026-10-02): Editor zum Zuschneiden von Musik und
//  Soundeffekten – vorne, hinten und mitten drin.
//
//  ⚠️ AUFBAU: Bewusst in mehrere kleine Views zerlegt. Diese Datei hatte
//  vorher einen einzigen großen `body` – und genau daran ist der Typ-Prüfer
//  in `ProjectDetailView` schon einmal gescheitert („unable to type-check
//  this expression in reasonable time"). Kleine Teile sind hier nicht
//  Geschmack, sondern Notwendigkeit.
//

import SwiftUI
import AppKit

// MARK: - Der Editor

struct AudioTrimEditorView: View {

    @Environment(MediaLibraryManager.self) private var libraryManager
    @Environment(\.dismiss) private var dismiss

    let file: SoundFile
    let category: SoundFileCategory

    @State private var plan: AudioTrimPlan
    @State private var peaks: [Float] = []
    @State private var isAnalyzing = true
    /// Der Vorschlag (Stille am Anfang/Ende), solange er noch nicht
    /// angewendet wurde.
    @State private var suggestion: AudioTrimPlan?
    /// Der markierte Bereich, den „Auswahl herausschneiden" entfernt.
    @State private var selection: ClosedRange<TimeInterval>?
    @State private var playhead: TimeInterval = 0
    /// NEU (Redesign): Der vom Nutzer gesetzte Cursor. Die Leertaste spielt
    /// ab hier, der Doppelklick spielt ab dem Anfangspunkt.
    @State private var cursorTime: TimeInterval = 0
    /// Für die Doppelklick-Erkennung (gleiches Muster wie in den Kacheln).
    @State private var lastClickTime: Date?
    @State private var isPreviewing = false
    @State private var isWriting = false
    @State private var saveMode: TrimSaveMode = .copy
    @State private var errorMessage: String?

    @State private var previewTask: Task<Void, Never>?
    @State private var volumeTask: Task<Void, Never>?
    /// NEU (2026-10-02): Der Beobachter für die Rücktaste (siehe
    /// `installDeleteMonitor`).
    @State private var deleteMonitor: Any?

    /// NEU (Messung, 2026-10-02): Wie lange das Öffnen dieses Blattes gedauert
    /// hat.
    ///
    /// ⚠️ WARUM DAS IN DER OBERFLÄCHE STEHT: "Hängt beim Zuschneiden" ist eine
    /// Beobachtung, keine Messung – dieselbe Datei kann auf einem anderen
    /// Rechner, von einer anderen Platte oder mit kaltem Dateicache völlig
    /// anders aussehen. Die Angabe hier trennt die beiden Fragen sauber:
    /// WANN war etwas zu sehen (erste Balken) und wann war alles fertig.
    /// Steht die erste Zahl schon nach Millisekunden, ist die Rechnung nicht
    /// das Problem, sondern das Warten auf die Datei.
    ///
    /// Wird nach ein paar Sekunden wieder ausgeblendet
    /// (siehe `loadPeaksAndAnalyze`).
    @State private var loadTiming: LoadTiming?
    /// Der Zeitpunkt, zu dem die ersten Balken standen.
    @State private var firstBarTime: TimeInterval?

    /// Zwei Zahlen zum Öffnen des Blattes: erst etwas sehen, dann fertig sein.
    struct LoadTiming: Equatable {
        let firstBars: TimeInterval
        let total: TimeInterval

        var summary: String {
            let finished = "Analysiert in \(Self.number(total)) s"
            // Nur erwähnen, wenn dazwischen wirklich Wartezeit lag – sonst
            // stehen dort zwei praktisch gleiche Zahlen.
            guard total - firstBars > 0.15 else { return finished }
            return "Erste Balken \(Self.number(firstBars)) s · \(finished)"
        }

        private static func number(_ value: TimeInterval) -> String {
            String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
        }
    }

    @FocusState private var isKeyFocused: Bool

    /// Das Ausgabeformat. Ausgangspunkt ist die Quelldatei: Ist ihr Format
    /// reproduzierbar, gibt es nur eine Möglichkeit und die Formatwahl
    /// erscheint gar nicht erst (siehe `AudioTrimOutputFormat.options`).
    @State private var outputFormat: AudioTrimOutputFormat

    init(file: SoundFile, category: SoundFileCategory) {
        self.file = file
        self.category = category
        _plan = State(initialValue: AudioTrimPlan(originalDuration: file.duration ?? 0))
        _outputFormat = State(
            initialValue: AudioTrimOutputFormat
                .options(forSourceExtension: (file.fileName as NSString).pathExtension)
                .first ?? .aac
        )
    }

    /// Alle Formate, die für diese Quelle in Frage kommen.
    private var formatOptions: [AudioTrimOutputFormat] {
        AudioTrimOutputFormat.options(forSourceExtension: (file.fileName as NSString).pathExtension)
    }

    /// Kann die Datei in IHREM Format zurückgeschrieben werden?
    private var sourceFormatIsPreserved: Bool {
        outputFormat.matches(sourceExtension: (file.fileName as NSString).pathExtension)
    }

    private var sourceURL: URL {
        FileSystemService.shared.soundFileURL(fileName: file.fileName, category: category)
    }

    /// Wird beim Überschreiben in eine gleichnamige Datei geschrieben, oder
    /// bekommt das Ergebnis eine andere Endung (mp3 → m4a)?
    private var overwriteChangesExtension: Bool {
        outputFormat.fileExtension.lowercased() != (file.fileName as NSString).pathExtension.lowercased()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            editorBody
            Divider()
            footer
        }
        .frame(width: 880)
        .focusable()
        .focused($isKeyFocused)
        .onAppear {
            isKeyFocused = true
            installDeleteMonitor()
        }
        .onKeyPress(.space) {
            togglePreview()
            return .handled
        }
        .task { await loadPeaksAndAnalyze() }
        .onDisappear {
            removeDeleteMonitor()
            stopPreview()
        }
    }

    // MARK: - Rücktaste

    /// ⚠️ WARUM EIN EREIGNIS-BEOBACHTER UND NICHT `onKeyPress`: Die Rücktaste
    /// kommt dort NIE an. macOS behandelt sie als Bearbeitungs-Befehl
    /// (`deleteBackward:`) und schickt sie durch die Responder-Kette – an
    /// SwiftUI vorbei. Nachgemessen: Die Leertaste kam über `onKeyPress` an,
    /// die Rücktaste nicht.
    ///
    /// ⚠️ UND WARUM ÜBER BINDINGS: Der Beobachter lebt länger als ein
    /// Auswerten des `body` – er hält eine KOPIE dieser View. Ein direkter
    /// Zugriff auf `selection` oder `plan` läse also den Stand von damals.
    /// `Binding` greift dagegen auf den echten Speicher zu.
    private func installDeleteMonitor() {
        guard deleteMonitor == nil else { return }

        let selectionBinding = $selection
        let planBinding = $plan

        deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 51 = Rücktaste, 117 = Entf (vorwärts).
            guard event.keyCode == 51 || event.keyCode == 117 else { return event }
            // Ohne markierten Bereich nichts tun – die Taste gehört dann
            // niemandem hier.
            guard let range = selectionBinding.wrappedValue else { return event }

            planBinding.wrappedValue.remove(range: range)
            planBinding.wrappedValue.clampFades()
            selectionBinding.wrappedValue = nil
            return nil // verbraucht, damit nichts anderes zusätzlich reagiert
        }
    }

    private func removeDeleteMonitor() {
        guard let deleteMonitor else { return }
        NSEvent.removeMonitor(deleteMonitor)
        self.deleteMonitor = nil
    }

    // MARK: Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Zuschneiden")
                .font(.appFont(size: 15, weight: .semibold))
            Text(file.title)
                .font(.appFont(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

        }
        // Feste Höhe: Der Kopf darf sich nicht verändern, sonst wandert das
        // ganze Fenster, sobald sich unten etwas ändert.
        .frame(height: 46, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    // MARK: Inhalt

    private var editorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusArea
            waveformSection
            actionRow
            cutArea
            messageArea
        }
        .padding(16)
    }

    // MARK: Fester Statusstreifen

    /// Ein Streifen, der IMMER vorhanden ist: mal die Analyse-Meldung, mal der
    /// Vorschlag, sonst die Bedienhilfe.
    ///
    /// ⚠️ WARUM FESTE HÖHE: Vorher kamen und gingen diese Texte einzeln, und
    /// das Fenster hat dabei jedes Mal seine Größe neu bestimmt – es ist beim
    /// Öffnen gesprungen. Ein Fenster, das sich selbst verändert, wirkt
    /// kaputt, obwohl alles funktioniert. Feste Streifen kosten etwas Platz
    /// und sind dafür ruhig.
    private var statusArea: some View {
        Group {
            if let suggestion {
                suggestionContent(suggestion)
            } else if isAnalyzing {
                analyzingContent
            } else {
                operatingHint
            }
        }
        .frame(height: 54, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.accentColor.opacity(isAnalyzing ? 0.06 : (suggestion == nil ? 0.04 : 0.10)))
        )
    }

    private var analyzingContent: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Wellenform und Stille werden analysiert…")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
    }

    /// Die Bedienhilfe – steht dauerhaft hier, damit man sie nicht suchen muss.
    private var operatingHint: some View {
        Text("Klick setzt den Cursor · Leertaste spielt ab dort · Doppelklick ab dem Anfang · Ziehen markiert einen Bereich, ⌫ löscht ihn · Striche ziehen = Anfang/Ende · Griffe oben = Ein-/Ausblenden, senkrecht ziehen = Kurvenform")
            .font(.appFont(size: 10.5))
            .foregroundStyle(.secondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .help("Der Puffer beim Vorschlag schützt ein weiches Einsetzen davor, angeknabbert zu werden.")
    }

    /// Der Vorschlag – bewusst mit EINEM Knopf: erst vorschlagen, dann
    /// bestätigen, statt automatisch zu schneiden.
    private func suggestionContent(_ suggestion: AudioTrimPlan) -> some View {
        let leading = suggestion.segments[0].start
        let trailing = suggestion.originalDuration - suggestion.segments[0].end

        return HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("Stille am Rand erkannt")
                    .font(.appFont(size: 12, weight: .medium))
                Text(suggestionText(leading: leading, trailing: trailing))
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button("Anwenden") {
                plan = suggestion
                self.suggestion = nil
                stopPreview()
            }
            .controlSize(.small)

            Button {
                self.suggestion = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Vorschlag verwerfen")
        }
        .padding(.horizontal, 12)
    }

    private func suggestionText(leading: TimeInterval, trailing: TimeInterval) -> String {
        var parts: [String] = []
        if leading > AudioTrimSuggestion.minimumSilence {
            parts.append("vorne \(Self.seconds(leading))")
        }
        if trailing > AudioTrimSuggestion.minimumSilence {
            parts.append("hinten \(Self.seconds(trailing))")
        }
        return "\(parts.joined(separator: " und ")) Stille – mit \(Int(AudioTrimSuggestion.padding * 1000)) ms Puffer."
    }

    // MARK: Wellenform

    private var waveformSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                TrimWaveformCanvas(
                    peaks: peaks,
                    plan: plan,
                    selection: selection,
                    cursorTime: cursorTime,
                    playhead: playhead,
                    fadeHandles: fadeHandles(width: width).map(\.rect)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleDrag(value, width: width)
                        }
                        .onEnded { value in
                            handleDragEnded(value, width: width)
                        }
                )
            }
            .frame(height: 240)
        }
    }

    // MARK: Eine Zeile statt drei

    /// GEÄNDERT (Redesign, 2026-10-02): Die Playtaste und die beiden
    /// Fade-Regler sind entfallen.
    ///
    /// ⚠️ WARUM DAS WEGKONNTE: Gespielt wird mit der Leertaste (ab dem
    /// Cursor, den man in die Wellenform klickt), die Fades zieht man direkt
    /// an den kleinen Griffen oben in der Wellenform – und sieht sie dort auch
    /// als Verjüngung der Wellenform. Ein Knopf und zwei Regler für etwas, das
    /// die Wellenform selbst schon kann, waren nur Bedienelemente, die Platz
    /// wegnehmen, den die Wellenform besser gebrauchen kann.
    private var actionRow: some View {
        HStack(spacing: 12) {
            Text("Cursor \(Self.seconds(cursorTime))")
                .font(.appFont(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            if isPreviewing {
                Text("läuft – Leertaste stoppt")
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(Color.accentColor)
            }

            Divider().frame(height: 16)

            if let selection {
                Button("Auswahl herausschneiden") {
                    cutSelection()
                }
                .controlSize(.small)

                Text("\(Self.seconds(selection.lowerBound))–\(Self.seconds(selection.upperBound))")
                    .font(.appFont(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text("Ziehen markiert einen Bereich zum Herausschneiden")
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            // Messung des Öffnens – verschwindet von selbst wieder.
            if let loadTiming {
                Text(loadTiming.summary)
                    .font(.appFont(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help("Gemessen beim Öffnen: Zeit bis die ersten Balken standen und Gesamtzeit bis die Analyse fertig war.")
            }

            Text(durationSummary)
                .font(.appFont(size: 11, weight: .medium))
                .monospacedDigit()
        }
        // ⚠️ FESTE HÖHE: Sobald ein Bereich markiert ist, taucht hier ein
        // Knopf auf – ohne feste Höhe würde die Zeile (und mit ihr das
        // Fenster) in dem Moment höher.
        .frame(height: 24, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var durationSummary: String {
        let before = Self.seconds(plan.originalDuration)
        let after = Self.seconds(plan.resultDuration)
        guard plan.removedDuration > 0.005 else { return "\(after)" }
        return "\(before) → \(after)  (− \(Self.seconds(plan.removedDuration)))"
    }

    /// Ein greifbarer Fade-Griff – welcher Abschnitt, welche Seite, welches
    /// Rechteck.
    struct FadeHandle: Identifiable {
        var id: String { "\(segmentIndex)-\(isIn ? "in" : "out")" }
        let segmentIndex: Int
        let isIn: Bool
        let rect: CGRect
    }

    /// ALLE Fade-Griffe – je Abschnitt einer am Anfang und einer am Ende.
    ///
    /// ⚠️ DAS SIND AUCH DIE GRIFFE AN DEN SCHNITTEN: Ein Schnitt erzeugt zwei
    /// neue Kanten (Ende des linken Teils, Anfang des rechten). Beide
    /// bekommen ihren eigenen Griff – der linke wächst nach LINKS (der Ton
    /// blendet aus), der rechte nach RECHTS (der Ton blendet ein). Damit
    /// lassen sich die beiden Seiten eines Schnitts einzeln einstellen.
    ///
    /// Die Breite des Griffes zeigt die eingestellte Länge.
    func fadeHandles(width: CGFloat) -> [FadeHandle] {
        guard width > 0, plan.originalDuration > 0 else { return [] }
        let pixelsPerSecond = width / CGFloat(plan.originalDuration)

        var handles: [FadeHandle] = []
        for (index, segment) in plan.segments.enumerated() {
            let startX = CGFloat(segment.start / plan.originalDuration) * width
            let endX = CGFloat(segment.end / plan.originalDuration) * width

            let inWidth = max(Self.fadeHandleMinimumWidth, CGFloat(segment.fadeIn) * pixelsPerSecond)
            handles.append(FadeHandle(
                segmentIndex: index,
                isIn: true,
                rect: CGRect(x: startX, y: 4, width: inWidth, height: Self.fadeHandleHeight)
            ))

            let outWidth = max(Self.fadeHandleMinimumWidth, CGFloat(segment.fadeOut) * pixelsPerSecond)
            handles.append(FadeHandle(
                segmentIndex: index,
                isIn: false,
                rect: CGRect(x: endX - outWidth, y: 4, width: outWidth, height: Self.fadeHandleHeight)
            ))
        }
        return handles
    }

    /// Kleinste Breite eines Fade-Griffes (in Punkten) – ein Fade von 0 s wäre
    /// sonst nicht mehr zu treffen.
    private static let fadeHandleMinimumWidth: CGFloat = 18
    /// Höhe der Griffe; sie liegen im oberen Streifen der Wellenform.
    private static let fadeHandleHeight: CGFloat = 13

    // MARK: Liste der Schnitte

    /// Auch hier ein fester Streifen: Die Schnitt-Chips erschienen bisher erst,
    /// wenn es Schnitte gab – und das Fenster wurde dabei höher.
    private var cutArea: some View {
        Group {
            if plan.cuts.isEmpty {
                Text("")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(plan.cuts.enumerated()), id: \.offset) { _, cut in
                            cutChip(cut)
                        }
                    }
                }
            }
        }
        .frame(height: 26, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cutChip(_ cut: ClosedRange<TimeInterval>) -> some View {
        HStack(spacing: 5) {
            Text("\(Self.seconds(cut.lowerBound))–\(Self.seconds(cut.upperBound))")
                .font(.appFont(size: 10.5))
                .monospacedDigit()

            Button {
                plan.restoreCut(cut)
                stopPreview()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("Diesen Schnitt zurücknehmen")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule().fill(Color.secondary.opacity(0.14))
        )
    }

    /// Fester Streifen für Fehlermeldungen – damit das Fenster nicht springt,
    /// wenn eine erscheint oder verschwindet.
    private var messageArea: some View {
        Group {
            if let errorMessage {
                Text(errorMessage)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("")
            }
        }
        .frame(height: 30, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Fuß

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Eine Formatwahl gibt es nur, wenn das Ausgangsformat nicht
            // reproduzierbar ist (mp3, ogg …) – sonst bliebe sie eine Frage
            // ohne Alternative.
            //
            // ⚠️ FESTE HÖHE AUCH HIER: Der Streifen ist leer, wenn es nichts
            // zu wählen gibt – sonst wäre das Fenster bei mp3-Dateien höher
            // als bei WAV-Dateien.
            Group {
                if formatOptions.count > 1 {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Format")
                            .font(.appFont(size: 11.5, weight: .medium))
                        Picker("", selection: $outputFormat) {
                            ForEach(formatOptions, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                } else {
                    Text("")
                }
            }
            .frame(height: 48, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("", selection: $saveMode) {
                ForEach(TrimSaveMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(saveMode.explanation(
                format: outputFormat,
                changesExtension: overwriteChangesExtension,
                title: file.title,
                sourceFormatIsPreserved: sourceFormatIsPreserved
            ))
                .font(.appFont(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .minimumScaleFactor(0.9)
                .fixedSize(horizontal: false, vertical: true)
                // Feste Höhe: Je nach Wahl ist dieser Text zwei oder drei
                // Zeilen lang – auch hier darf das Fenster nicht mitwandern.
                .frame(height: 42, alignment: .topLeading)

            HStack {
                Button("Abbrechen", role: .cancel) {
                    stopPreview()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if isWriting {
                    ProgressView().controlSize(.small)
                }

                Button("Übernehmen") {
                    Task { await apply() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isWriting || plan.isUnchanged || plan.resultDuration < 0.05)
            }
        }
        .padding(16)
    }

    // MARK: - Laden und Vorschlagen

    private func loadPeaksAndAnalyze() async {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else {
            isAnalyzing = false
            return
        }
        let access = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if access { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        // Für die Messung unten: ab hier läuft die Uhr.
        let started = Date()
        firstBarTime = nil

        // ⚠️ BEIDE DURCHLÄUFE GLEICHZEITIG (2026-10-02): Wellenform und
        // Stille-Analyse lesen zwar dieselbe Datei, sind aber voneinander
        // unabhängig. Hintereinander kostete das ZWEIMAL die volle Lese- und
        // Dekodierzeit – bei einer langen Datei war das der Unterschied
        // zwischen „geht so" und „unbrauchbar". Nebeneinander arbeiten sie auf
        // zwei Kernen; beide Funktionen sind `@concurrent`, laufen also
        // wirklich nebenläufig und nicht auf dem MainActor.
        async let waveformTask: Void = ProgressiveWaveform.build(from: sourceURL) { level in
            await MainActor.run {
                // Der ERSTE Aufruf ist die Antwort auf "wie lange sieht man
                // nichts?" – die weiteren sind Fortschritt.
                if firstBarTime == nil { firstBarTime = Date().timeIntervalSince(started) }
                peaks = level
            }
        }
        async let silenceTask = AudioSilenceAnalyzer.analyze(url: sourceURL)

        await waveformTask

        // Dauer nachziehen, falls die Bibliothek sie (noch) nicht kennt.
        if plan.originalDuration <= 0, let duration = await WaveformGenerator.duration(of: sourceURL) {
            plan = AudioTrimPlan(originalDuration: duration)
        }

        if let result = await silenceTask {
            suggestion = AudioTrimSuggestion.plan(from: result)
        }
        isAnalyzing = false

        // Messung anzeigen und nach ein paar Sekunden wieder ausblenden.
        loadTiming = LoadTiming(
            firstBars: firstBarTime ?? Date().timeIntervalSince(started),
            total: Date().timeIntervalSince(started)
        )
        Task {
            try? await Task.sleep(for: .seconds(7))
            withAnimation(.easeOut(duration: 0.35)) { loadTiming = nil }
        }
    }

    // MARK: - Ziehen in der Wellenform

    /// Was gerade gezogen wird.
    private enum TrimDrag {
        case none
        case selecting(anchor: TimeInterval)
        case edge(segmentIndex: Int, isStart: Bool)
        /// NEU (2026-10-02): EIN Fade-Griff. Welcher Abschnitt und welche
        /// Seite steckt mit drin – ein Schnitt hat zwei davon (Ende links,
        /// Anfang rechts), und die sind getrennt einstellbar.
        case fade(segmentIndex: Int, isIn: Bool)
    }

    @State private var drag: TrimDrag = .none
    /// Wie nah man einer Kante kommen muss, um sie zu greifen (in Punkten).
    private static let edgeGrabWidth: CGFloat = 9

    private func handleDrag(_ value: DragGesture.Value, width: CGFloat) {
        guard width > 0, plan.originalDuration > 0 else { return }

        switch drag {
        case .none:
            // Beim ersten Ereignis entscheiden, was das für ein Zug ist.
            //
            // ⚠️ REIHENFOLGE = VORRANG: Erst die Fade-Griffe (sie liegen oben
            // und sind klein), dann die Kanten, sonst ein Bereich. Andersherum
            // würde der Anfangspunkt-Strich die Fade-Griffe überdecken und
            // man käme nie an die Fades.
            let startTime = time(for: value.startLocation.x, width: width)

            // Die Fade-Griffe zuerst: Sie liegen oben und sind klein. Ohne
            // diesen Vorrang käme man an die Blende eines Schnitts nie heran –
            // an derselben Stelle liegen auch die beiden Kanten.
            if let handle = fadeHandles(width: width).first(where: {
                $0.rect.insetBy(dx: -2, dy: -2).contains(value.startLocation)
            }) {
                drag = .fade(segmentIndex: handle.segmentIndex, isIn: handle.isIn)
            } else if let (index, isStart) = edge(at: startTime, width: width) {
                drag = .edge(segmentIndex: index, isStart: isStart)
            } else {
                drag = .selecting(anchor: startTime)
            }
            handleDrag(value, width: width)

        case .selecting(let anchor):
            let current = time(for: value.location.x, width: width)
            selection = min(anchor, current)...max(anchor, current)

        case .edge(let index, let isStart):
            let current = time(for: value.location.x, width: width)
            if isStart {
                if index == 0 { plan.setStart(current) } else { moveSegmentStart(index, to: current) }
            } else {
                if index == plan.segments.count - 1 { plan.setEnd(current) } else { moveSegmentEnd(index, to: current) }
            }
            // Ein kürzerer Abschnitt kann die eingestellte Blendenlänge zu
            // groß machen – sie wächst sonst über den Schnitt hinaus.
            plan.clampFades()
            stopPreview()

        case .fade(let index, let isIn):
            guard index < plan.segments.count else { break }
            let pointer = time(for: value.location.x, width: width)

            // NEU (2026-10-02): Die Länge kommt aus der WAAGRECHTEN Bewegung,
            // die FORM aus der SENKRECHTEN.
            //
            // ⚠️ WARUM DAS DEN GRIFF STEHEN LÄSST: Der Kurvenwert wird aus der
            // Verschiebung seit dem Anfassen berechnet, nicht aus der Mausposition
            // – nach oben ziehen ändert also nur die Form, nicht die Lage.
            // Nach oben = die Kurve hält sich an der lauten Seite (nähert sich
            // der vollen Lautstärke), nach unten = sie bleibt lange leise.
            let curve = min(max(-value.translation.height / 55, -1), 1)

            if isIn {
                plan.segments[index].fadeIn = max(0, pointer - plan.segments[index].start)
                plan.segments[index].fadeInCurve = curve
            } else {
                plan.segments[index].fadeOut = max(0, plan.segments[index].end - pointer)
                plan.segments[index].fadeOutCurve = curve
            }
            plan.clampFades()
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, width: CGFloat) {
        let wasSelecting: Bool
        if case .selecting = drag { wasSelecting = true } else { wasSelecting = false }
        drag = .none

        guard wasSelecting else { return }

        // Ein Klick ohne Ziehen: keinen Mini-Bereich stehen lassen, sondern den
        // CURSOR setzen. Ein Doppelklick spielt ab dem Anfangspunkt.
        if let selection, selection.upperBound - selection.lowerBound < 0.04 {
            let clicked = selection.lowerBound
            self.selection = nil

            // ⚠️ GEÄNDERT (2026-10-02): Ein Klick setzt den Cursor. Er spielt
            // NUR dann sofort weiter, wenn die Wiedergabe SCHON LIEF – dann
            // springt sie an die neue Stelle, statt anzuhalten.
            // Ist die Wiedergabe angehalten, wird nur der Cursor gesetzt: Wer
            // auf eine stehende Anzeige klickt, will sehen, WO er landet, und
            // nicht plötzlich Ton hören. (Das war die frühere Regel und sie
            // war richtig – nur das Abspielen während der Wiedergabe fehlte.)
            let wasPlaying = isPreviewing
            cursorTime = clicked
            if wasPlaying {
                // `startPreview` hält eine eventuell laufende Hörprobe selbst
                // an (siehe dort) – ein zusätzliches `stopPreview()` wäre nur
                // ein unnötiges Zwischenbild.
                startPreview(from: clicked)
            }

            let now = Date()
            let isDoubleClick = lastClickTime.map { now.timeIntervalSince($0) < NSEvent.doubleClickInterval } ?? false
            lastClickTime = isDoubleClick ? nil : now

            if isDoubleClick {
                playFromStart()
            }
        } else {
            lastClickTime = nil
        }
    }

    /// Spielt ab dem derzeitigen Anfangspunkt – der Doppelklick auf die
    /// Wellenform. Der Cursor wandert dorthin mit, damit danach klar ist, wo
    /// die Leertaste weitermachen würde.
    private func playFromStart() {
        guard let first = plan.segments.first else { return }
        cursorTime = first.start
        startPreview(from: first.start)
    }

    /// Die Kante, die nahe genug an diesem Zeitpunkt liegt.
    private func edge(at time: TimeInterval, width: CGFloat) -> (Int, Bool)? {
        guard plan.originalDuration > 0 else { return nil }
        let tolerance = AudioTrimPlan.originalDurationTolerance * plan.originalDuration

        for (index, segment) in plan.segments.enumerated() {
            if abs(segment.start - time) < tolerance { return (index, true) }
            if abs(segment.end - time) < tolerance { return (index, false) }
        }
        return nil
    }

    /// Zeitpunkt (in Sekunden) für eine X-Position.
    private func time(for x: CGFloat, width: CGFloat) -> TimeInterval {
        let fraction = min(max(0, x / width), 1)
        return fraction * plan.originalDuration
    }

    // MARK: - Bearbeiten

    private func cutSelection() {
        guard let selection else { return }
        plan.remove(range: selection)
        self.selection = nil
        plan.clampFades()
        stopPreview()
    }

    private func moveSegmentStart(_ index: Int, to time: TimeInterval) {
        guard index > 0, index < plan.segments.count else { return }
        let lowerLimit = plan.segments[index - 1].end + 0.01
        plan.segments[index].start = min(max(lowerLimit, time), plan.segments[index].end - 0.01)
    }

    private func moveSegmentEnd(_ index: Int, to time: TimeInterval) {
        guard index >= 0, index < plan.segments.count - 1 else { return }
        let upperLimit = plan.segments[index + 1].start - 0.01
        plan.segments[index].end = max(min(upperLimit, time), plan.segments[index].start + 0.01)
    }

    // MARK: - Vorschau

    private func togglePreview() {
        if isPreviewing {
            stopPreview()
        } else {
            // GEÄNDERT (Redesign): Die Leertaste spielt ab dem CURSOR – den
            // setzt man mit einem Klick in die Wellenform. Die Playtaste gibt
            // es nicht mehr.
            startPreview(from: cursorTime)
        }
    }

    /// Spielt die BEHALTENEN Abschnitte der Reihe nach vor – also genau das,
    /// was am Ende herauskommt. Die Fades werden dabei über die Lautstärke
    /// hörbar gemacht (`previewGain`), damit man sie VOR dem Speichern
    /// beurteilen kann.
    private func startPreview(from sourceTime: TimeInterval?) {
        stopPreview()
        guard let firstSegment = plan.segments.first else { return }

        var queue = plan.segments
        var startAt = firstSegment.start

        if let sourceTime {
            let index = plan.segments.firstIndex { sourceTime >= $0.start && sourceTime < $0.end }
                ?? plan.segments.firstIndex { sourceTime < $0.start }
            if let index {
                queue = Array(plan.segments[index...])
                startAt = plan.segments[index].start
                // Innerhalb des Abschnitts genau dort einsteigen, wo geklickt
                // wurde.
                if sourceTime >= plan.segments[index].start, sourceTime < plan.segments[index].end {
                    startAt = sourceTime
                }
            }
        }

        isPreviewing = true
        // EINMAL laden und danach nur noch springen: Jedes `play(...)` würde
        // die Datei neu einlesen und zwischen den Abschnitten eine hörbare
        // Pause erzeugen.
        AudioPlaybackService.shared.play(soundFile: file, category: category, startingAt: startAt)

        previewTask = Task { @MainActor in
            for (position, segment) in queue.enumerated() {
                let from = position == 0 ? startAt : segment.start
                try? await Task.sleep(for: .seconds(max(0, segment.end - from)))
                if Task.isCancelled { return }
                // Sprung zum nächsten behaltenen Abschnitt (überspringt das,
                // was weggeschnitten ist).
                if position < queue.count - 1 {
                    AudioPlaybackService.shared.seek(to: queue[position + 1].start)
                }
            }
            if !Task.isCancelled { stopPreview() }
        }

        startVolumeTicker()
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        volumeTask?.cancel()
        volumeTask = nil
        if isPreviewing {
            AudioPlaybackService.shared.stop()
            isPreviewing = false
        }
        // ⚠️ WICHTIG: Die Lautstärke zurücksetzen. Der Fade lässt sie am Ende
        // bei 0 stehen – und `togglePlayPause` in der Liste setzt denselben
        // Player fort, ohne sie neu zu setzen. Ohne diese Zeile wäre die
        // nächste Wiedergabe dieser Datei stumm.
        AudioPlaybackService.shared.setPlaybackVolume(
            AppSettingsStore.shared.data.library.playbackVolume
        )
        playhead = 0
    }

    /// Der Lautstärke-Verlauf muss während der Vorschau laufen: Er setzt die
    /// Lautstärke des laufenden Players auf den Wert, den der Plan an dieser
    /// Stelle vorsieht (Fades und kurze Blenden an den Schnitten).
    private func startVolumeTicker() {
        volumeTask?.cancel()
        volumeTask = Task { @MainActor in
            while !Task.isCancelled {
                let time = AudioPlaybackService.shared.preciseTime
                playhead = time
                AudioPlaybackService.shared.setPlaybackVolume(plan.gain(atSourceTime: time))
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    // MARK: - Speichern

    private func apply() async {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else {
            errorMessage = "Der Media-Ordner ist nicht eingerichtet."
            return
        }
        stopPreview()
        isWriting = true
        errorMessage = nil
        defer { isWriting = false }

        let access = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if access { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        let format = outputFormat
        let baseName = (file.title as NSString).deletingPathExtension

        // Immer erst in eine TEMPDATEI schreiben: Geht etwas schief, ist die
        // Originaldatei unangetastet.
        let templateURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName) (zugeschnitten).\(format.fileExtension)")

        do {
            try await AudioTrimRenderer.render(
                plan: plan,
                sourceURL: sourceURL,
                destinationURL: templateURL,
                format: format
            )
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        switch saveMode {
        case .copy:
            // Über den vorhandenen Import laufen lassen: Er legt die Datei an
            // ihren Platz, prüft auf Duplikate, erzeugt Dauer und Wellenform
            // und schreibt den Bibliothekseintrag – alles an EINER Stelle.
            _ = await libraryManager.importSoundFiles(sourceURLs: [templateURL], category: category)

        case .overwrite:
            do {
                try await replaceOriginal(with: templateURL, format: format)
            } catch {
                errorMessage = "Die Originaldatei konnte nicht ersetzt werden: \(error.localizedDescription)"
                try? FileManager.default.removeItem(at: templateURL)
                return
            }
        }

        try? FileManager.default.removeItem(at: templateURL)
        dismiss()
    }

    /// Ersetzt die Originaldatei durch das frisch geschriebene Ergebnis.
    ///
    /// ⚠️ Der Eintrag in der Bibliothek muss mitziehen: Aus `fileName` wird
    /// die Datei-URL aufgelöst (Wiedergabe, Wellenform, Finder). Ändert sich
    /// dazu noch die Endung (mp3 → m4a), wandert die alte Datei in den
    /// Papierkorb – eine Datei namens `.mp3`, die AAC-Inhalt hat, wäre eine
    /// Falle für jedes andere Programm.
    /// ⚠️ `async`: Das Nachziehen des Bibliothekseintrags berechnet den
    /// Inhalts-Hash der neuen Datei – das passiert `@concurrent` nebenher statt
    /// auf dem MainActor (siehe `refreshSoundFileAfterRewrite`).
    private func replaceOriginal(with renderedURL: URL, format: AudioTrimOutputFormat) async throws {
        let fileManager = FileManager.default
        let oldURL = sourceURL

        let directory = oldURL.deletingLastPathComponent()
        let newFileName = "\(( file.fileName as NSString).deletingPathExtension).\(format.fileExtension)"
        let newURL = directory.appendingPathComponent(newFileName)

        if overwriteChangesExtension {
            // Andere Endung: alte Datei weg (Papierkorb), neue daneben.
            _ = FileSystemService.shared.moveToTrash(oldURL)
        } else {
            // Gleiche Endung: an Ort und Stelle ersetzen.
            try? fileManager.removeItem(at: oldURL)
        }

        try fileManager.moveItem(at: renderedURL, to: newURL)

        await libraryManager.refreshSoundFileAfterRewrite(
            id: file.id,
            category: category,
            fileName: newFileName,
            fileURL: newURL
        )
    }

    // MARK: - Kleinkram

    /// "1:03.4" bzw. "12.4 s" – kurz genug für die Zeile.
    static func seconds(_ value: TimeInterval) -> String {
        guard value.isFinite, value > 0 else { return "0" }
        let minutes = Int(value) / 60
        let seconds = value - Double(minutes * 60)
        if minutes > 0 {
            return String(format: "%d:%04.1f", minutes, seconds)
        }
        return String(format: "%.2f s", seconds)
    }
}

// MARK: - Speicherart

/// Was mit der Datei passiert, wenn der Nutzer auf „Übernehmen" drückt.
enum TrimSaveMode: String, CaseIterable, Identifiable {
    case copy
    case overwrite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .copy: return "Als Kopie anlegen"
        case .overwrite: return "Original ersetzen"
        }
    }

    func explanation(
        format: AudioTrimOutputFormat,
        changesExtension: Bool,
        title: String,
        sourceFormatIsPreserved: Bool
    ) -> String {
        // ⚠️ Der wichtigste Satz: Wenn das Ausgangsformat NICHT erhalten
        // werden kann, muss das hier stehen – und zwar mit dem Grund. Wer
        // eine MP3 zuschneidet, erwartet eine MP3 zurück; dass macOS keine
        // erzeugen kann, weiß niemand von selbst.
        let formatNote: String
        if sourceFormatIsPreserved {
            formatNote = "Das Format bleibt erhalten (\(format.fileExtension.uppercased())\(format.isLossless ? ", unkomprimiert" : ""))."
        } else {
            formatNote = "Das Ausgangsformat lässt sich nicht erzeugen – macOS hat weder einen MP3- noch einen Ogg-Encoder. Du wählst oben, was stattdessen entsteht, der Ton selbst bleibt unverändert."
        }

        switch self {
        case .copy:
            return "Die neue Datei landet als „\(title) (zugeschnitten)“ in der Bibliothek, das Original bleibt unverändert. \(formatNote)"
        case .overwrite:
            if changesExtension {
                return "Die Originaldatei wird ersetzt – sie bekommt dabei die Endung .\(format.fileExtension), die alte Datei wandert in den Papierkorb. \(formatNote)"
            }
            return "Die Originaldatei wird überschrieben (ohne Rückweg – es bleibt keine Kopie). \(formatNote)"
        }
    }
}

// MARK: - Die Wellenform des Editors

/// Zeichnet Peaks, behaltene/weggeschnittene Bereiche, Markierung und
/// Abspielposition. Zustandslos – alles kommt als Parameter herein.
private struct TrimWaveformCanvas: View {

    let peaks: [Float]
    let plan: AudioTrimPlan
    let selection: ClosedRange<TimeInterval>?
    /// Der vom Nutzer gesetzte Cursor.
    let cursorTime: TimeInterval
    let playhead: TimeInterval
    /// Die Greif-Rechtecke der Fades (siehe `fadeHandles(width:)`).
    let fadeHandles: [CGRect]

    var body: some View {
        Canvas { context, size in
            drawBackground(context: context, size: size)
            drawPeaks(context: context, size: size)
            drawFadeTriangles(context: context, size: size)
            drawSelection(context: context, size: size)
            drawEdges(context: context, size: size)
            drawFadeHandles(context: context)
            drawPlayhead(context: context, size: size)
            drawCursor(context: context, size: size)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    private func x(for time: TimeInterval, width: CGFloat) -> CGFloat {
        guard plan.originalDuration > 0 else { return 0 }
        return CGFloat(time / plan.originalDuration) * width
    }

    private func drawBackground(context: GraphicsContext, size: CGSize) {
        // Weggeschnittene Bereiche abdunkeln, damit sofort sichtbar ist, was
        // übrig bleibt.
        for cut in plan.cuts {
            let startX = x(for: cut.lowerBound, width: size.width)
            let endX = x(for: cut.upperBound, width: size.width)
            let rect = CGRect(x: startX, y: 0, width: max(1, endX - startX), height: size.height)
            context.fill(Path(rect), with: .color(.black.opacity(0.28)))
        }
    }

    private func drawPeaks(context: GraphicsContext, size: CGSize) {
        guard !peaks.isEmpty else {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(path, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
            return
        }

        let barWidth = size.width / CGFloat(peaks.count)
        for (index, peak) in peaks.enumerated() {
            let time = (Double(index) / Double(peaks.count)) * plan.originalDuration
            let isKept = plan.segment(containing: time) != nil

            // NEU (Redesign): Innerhalb der behaltenen Bereiche wird die Höhe
            // mit dem Lautstärke-Verlauf des Plans skaliert – dadurch SIEHT
            // man das Ein- und Ausblenden als Verjüngung der Wellenform, und
            // die kurzen Blenden an Schnitten gleich mit. Ausserhalb bleibt
            // die volle Höhe stehen (nur abgedunkelt), damit man weiterhin
            // erkennt, was man gerade wegschneidet.
            let amplitudeScale = isKept ? CGFloat(plan.gain(atSourceTime: time)) : 1
            let barHeight = max(1.5, CGFloat(peak) * size.height * amplitudeScale)
            let rect = CGRect(
                x: CGFloat(index) * barWidth,
                y: (size.height - barHeight) / 2,
                width: max(1, barWidth * 0.75),
                height: barHeight
            )
            let color: Color = isKept ? .accentColor : Color.secondary.opacity(0.35)
            context.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .color(color))
        }
    }

    private func drawSelection(context: GraphicsContext, size: CGSize) {
        guard let selection else { return }
        let startX = x(for: selection.lowerBound, width: size.width)
        let endX = x(for: selection.upperBound, width: size.width)
        let rect = CGRect(x: startX, y: 0, width: max(1, endX - startX), height: size.height)

        context.fill(Path(rect), with: .color(.accentColor.opacity(0.22)))
        context.stroke(
            Path(rect),
            with: .color(.accentColor.opacity(0.8)),
            lineWidth: 1
        )
    }

    /// Die greifbaren Kanten: Anfang und Ende jedes behaltenen Abschnitts.
    private func drawEdges(context: GraphicsContext, size: CGSize) {
        for segment in plan.segments {
            for time in [segment.start, segment.end] {
                let positionX = x(for: time, width: size.width)
                var path = Path()
                path.move(to: CGPoint(x: positionX, y: 0))
                path.addLine(to: CGPoint(x: positionX, y: size.height))
                context.stroke(path, with: .color(.white.opacity(0.75)), lineWidth: 1.5)

                // Griff in der Mitte – zeigt, dass man hier ziehen kann.
                let knob = CGRect(x: positionX - 3.5, y: size.height / 2 - 8, width: 7, height: 16)
                context.fill(
                    Path(roundedRect: knob, cornerRadius: 2),
                    with: .color(.white.opacity(0.9))
                )
            }
        }
    }

    private func drawPlayhead(context: GraphicsContext, size: CGSize) {
        guard playhead > 0 else { return }
        let positionX = x(for: playhead, width: size.width)
        var path = Path()
        path.move(to: CGPoint(x: positionX, y: 0))
        path.addLine(to: CGPoint(x: positionX, y: size.height))
        context.stroke(path, with: .color(.red.opacity(0.85)), lineWidth: 1.5)
    }

    /// Der Cursor: die Stelle, an der die Leertaste losspielt.
    private func drawCursor(context: GraphicsContext, size: CGSize) {
        guard cursorTime > 0 else { return }
        let positionX = x(for: cursorTime, width: size.width)

        var path = Path()
        path.move(to: CGPoint(x: positionX, y: 0))
        path.addLine(to: CGPoint(x: positionX, y: size.height))
        context.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: 2)

        // Kleines Dreieck oben – sonst geht der Cursor in einer hellen
        // Wellenform unter.
        var flag = Path()
        flag.move(to: CGPoint(x: positionX - 5, y: 0))
        flag.addLine(to: CGPoint(x: positionX + 5, y: 0))
        flag.addLine(to: CGPoint(x: positionX, y: 9))
        flag.closeSubpath()
        context.fill(flag, with: .color(.white.opacity(0.9)))
    }

    /// Die beiden Fade-Griffe.
    ///
    /// Sie sind so breit wie der eingestellte Fade – man sieht also nicht nur
    /// die Verjüngung der Wellenform, sondern auch, wie lang der Fade ist.
    /// Die dunklen Dreiecke über den Fades.
    ///
    /// Form wie gewünscht: Eine Kathete liegt genau auf der Linie, an der der
    /// Abschnitt endet (beim Ausblenden) beziehungsweise beginnt (beim
    /// Einblenden), die andere läuft oben entlang der Fade-Länge, und die
    /// Hypotenuse verbindet beide. Dadurch sieht man auf einen Blick, WO
    /// geblendet wird und WIE LANG – zusätzlich zur Verjüngung der Wellenform.
    private func drawFadeTriangles(context: GraphicsContext, size: CGSize) {
        let shade = GraphicsContext.Shading.color(.black.opacity(0.24))

        for segment in plan.segments {
            if segment.fadeIn > 0 {
                drawFadeTriangle(
                    context: context,
                    size: size,
                    fromTime: segment.start,
                    length: segment.fadeIn,
                    curve: segment.fadeInCurve,
                    isIn: true,
                    shade: shade
                )
            }

            if segment.fadeOut > 0 {
                drawFadeTriangle(
                    context: context,
                    size: size,
                    fromTime: segment.end - segment.fadeOut,
                    length: segment.fadeOut,
                    curve: segment.fadeOutCurve,
                    isIn: false,
                    shade: shade
                )
            }
        }
    }

    /// Ein Fade-Dreieck, dessen Hypotenuse die KURVE nachzeichnet.
    ///
    /// Aufbau wie gewünscht: eine Kathete auf der Linie, an der der Abschnitt
    /// endet (Ausblenden) bzw. beginnt (Einblenden), eine oben entlang der
    /// Fade-Länge – und dazwischen nicht eine gerade Linie, sondern die
    /// tatsächliche Form des Verlaufs. Zieht man den Griff also nach oben, wölbt
    /// sich die Hypotenuse entsprechend.
    private func drawFadeTriangle(
        context: GraphicsContext,
        size: CGSize,
        fromTime: TimeInterval,
        length: TimeInterval,
        curve: Double,
        isIn: Bool,
        shade: GraphicsContext.Shading
    ) {
        let steps = 24
        let leftX = x(for: fromTime, width: size.width)
        let rightX = x(for: fromTime + length, width: size.width)
        let width = rightX - leftX

        // Höhe der Kurve an einer Stelle: volle Lautstärke = oben (0),
        // leise = unten (Höhe der Wellenform).
        func height(_ u: Double) -> CGFloat {
            let gain = AudioTrimPlan.curveGain(t: 1 - u, curve: curve)
            return (1 - CGFloat(gain)) * size.height
        }

        var path = Path()
        if isIn {
            // Senkrechte Kante LINKS (der Anfang des Abschnitts), oben nach
            // rechts, dann die Kurve zurück nach links unten.
            path.move(to: CGPoint(x: leftX, y: 0))
            path.addLine(to: CGPoint(x: rightX, y: 0))
            for step in 1...steps {
                let u = Double(step) / Double(steps)
                path.addLine(to: CGPoint(x: rightX - width * CGFloat(u), y: height(u)))
            }
        } else {
            // Die Kurve von links oben nach rechts unten, dann die senkrechte
            // Kante RECHTS (das Ende des Abschnitts).
            for step in 0...steps {
                let u = Double(step) / Double(steps)
                let point = CGPoint(x: leftX + width * CGFloat(u), y: height(u))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.addLine(to: CGPoint(x: rightX, y: 0))
        }
        path.closeSubpath()
        context.fill(path, with: shade)
    }

    private func drawFadeHandles(context: GraphicsContext) {
        for rect in fadeHandles {
            context.fill(
                Path(roundedRect: rect, cornerRadius: 3),
                with: .color(Color.accentColor.opacity(0.9))
            )

            // Drei kurze Striche als Griff-Muster.
            let centerX = rect.midX
            let centerY = rect.midY
            for offset in [-3.5, 0, 3.5] {
                var line = Path()
                line.move(to: CGPoint(x: centerX + offset, y: centerY - 3))
                line.addLine(to: CGPoint(x: centerX + offset, y: centerY + 3))
                context.stroke(line, with: .color(.white.opacity(0.75)), lineWidth: 1)
            }
        }
    }
}

// MARK: - Ende

// ⚠️ ENTFERNT (2026-10-02): Das frühere `FlowRow`-Layout für die
// Schnitt-Chips. Die Chips liegen jetzt in einer waagerecht scrollenden
// Zeile fester Höhe – ein umbrechendes Layout hätte den Streifen und damit
// das Fenster wieder in der Höhe verändert, und genau das sollte aufhören.
