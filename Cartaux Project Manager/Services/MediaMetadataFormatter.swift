//
//  MediaMetadataFormatter.swift
//  Cartaux Project Manager
//


//
//  MediaMetadataFormatter.swift
//  Cartaux Project Manager
//


import Foundation

/// NEU (Asset-Info-Tooltip, Phase 2/3): Modell -> Anzeige. Reine,
/// zustandslose Funktionen (dadurch in Phase 5 direkt testbar), deutsche
/// Formatierung, KEIN SwiftUI.
///
/// Hier fallen auch die abgeleiteten Cutter-Hinweise (Regeln auf den
/// Daten) – die View zeigt nur, was `Content.hints` enthält.
enum MediaMetadataFormatter {

    // MARK: - Ausgabe-Typen

    struct Row: Identifiable, Equatable, Sendable {
        let label: String
        let value: String
        var id: String { label }
    }

    struct Section: Identifiable, Equatable, Sendable {
        let title: String
        let symbol: String
        /// 1 = bleibt am längsten, 3 = fällt bei Platzmangel zuerst weg.
        let priority: Int
        let rows: [Row]
        var id: String { title }
    }

    struct Content: Equatable, Sendable {
        var badges: [String] = []
        var durationPill: String?
        var chips: [String] = []
        var sections: [Section] = []
        var hints: [String] = []
        var notice: String?
        /// NEU (Design-Überarbeitung): Die Dateigröße steht als große Zahl
        /// ganz oben – sie ist die Angabe, nach der man beim Überfliegen
        /// sucht. Deshalb steht sie NICHT mehr als Zeile in der Gruppe
        /// „Datei" (siehe `fileSection`).
        var heroSize: String?
    }

    // MARK: - Einstieg

    static func format(_ m: MediaMetadata) -> Content {
        var content = Content()
        content.notice = m.limitation.map(noticeText)
        content.heroSize = m.file?.byteCount.map(fileSize)

        var sections: [Section] = []

        if let video = m.video {
            content.badges = badges(video: video, color: m.color)
            if let duration = m.time?.duration {
                content.durationPill = timecode(
                    seconds: duration,
                    frameRate: video.frameRate,
                    dropFrame: m.time?.startTimecode?.isDropFrame ?? false
                )
            }
            content.chips = videoChips(video)
            sections.append(contentsOf: [
                videoSection(video),
                colorSection(m.color)
            ].compactMap { $0 })
            if let audio = m.audio {
                sections.append(audioSection(audio, duration: nil, audioOnly: false))
            }
            if let section = timeSection(m.time, video: video) { sections.append(section) }
        } else if let audio = m.audio {
            content.chips = audioChips(audio)
            sections.append(audioSection(audio, duration: m.time?.duration, audioOnly: true))
        } else if let image = m.image {
            content.chips = imageChips(image, fileExtension: m.file?.fileExtension)
            if let section = imageSection(image) { sections.append(section) }
        }

        if let section = cameraSection(m.camera) { sections.append(section) }
        if let section = fileSection(m.file) { sections.append(section) }

        content.sections = sections
        content.hints = hints(for: m)
        return content
    }

    // MARK: - Chips & Badges

    private static func videoChips(_ v: MediaMetadata.VideoInfo) -> [String] {
        var chips = [v.codecName, resolution(v.width, v.height)]
        if let fps = v.frameRate { chips.append(frameRate(fps)) }
        if let depth = v.bitDepth { chips.append("\(depth)-bit") }
        return chips
    }

    private static func audioChips(_ a: MediaMetadata.AudioInfo) -> [String] {
        var chips = [a.codecName]
        if let rate = a.sampleRate { chips.append(sampleRate(rate)) }
        if let depth = a.bitDepth { chips.append("\(depth)-bit") }
        if a.channelCount > 0 { chips.append(channelName(a.channelCount) ?? "\(a.channelCount) Kanäle") }
        return chips
    }

    private static func imageChips(_ i: MediaMetadata.ImageInfo, fileExtension: String?) -> [String] {
        var chips: [String] = []
        if let ext = fileExtension, !ext.isEmpty { chips.append(ext.uppercased()) }
        chips.append(resolution(i.width, i.height))
        if let depth = i.bitDepth { chips.append("\(depth)-bit") }
        if i.hasAlpha == true { chips.append("Alpha") }
        return chips
    }

    private static func badges(video v: MediaMetadata.VideoInfo, color: MediaMetadata.ColorInfo?) -> [String] {
        var result: [String] = []
        let long = max(v.width, v.height)
        let short = min(v.width, v.height)
        if long >= 7680 { result.append("8K") }
        else if long >= 3840 || short >= 2160 { result.append("4K") }
        if color?.isHDR == true { result.append("HDR") }
        return result
    }

    // MARK: - Sektionen

    private static func videoSection(_ v: MediaMetadata.VideoInfo) -> Section? {
        var rows: [Row] = []

        let profile = [v.profile, v.level.map { "Level \($0)" }].compactMap { $0 }.joined(separator: " · ")
        if !profile.isEmpty { rows.append(Row(label: "Profil", value: profile)) }

        var aspect = aspectRatio(v.width, v.height)
        if let par = v.pixelAspectRatio, abs(par - 1) > 0.001 {
            aspect += " · Pixel \(number(par, fraction: 0...3))"
        }
        rows.append(Row(label: "Seitenverhältnis", value: aspect))

        if let bitRate = v.bitRate { rows.append(Row(label: "Bitrate", value: self.bitRate(bitRate))) }
        if let chroma = v.chromaSubsampling { rows.append(Row(label: "Chroma", value: chroma)) }
        if v.isInterlaced { rows.append(Row(label: "Bildaufbau", value: "Interlaced")) }
        if v.rotationDegrees != 0 { rows.append(Row(label: "Rotation", value: "\(v.rotationDegrees)°")) }
        if !v.fourCC.isEmpty, v.fourCC != v.codecName {
            rows.append(Row(label: "FourCC", value: v.fourCC))
        }
        return Section(title: "Video", symbol: "film", priority: 1, rows: rows)
    }

    private static func colorSection(_ c: MediaMetadata.ColorInfo?) -> Section? {
        guard let c else { return nil }
        var rows: [Row] = []
        if let value = c.primaries { rows.append(Row(label: "Primärfarben", value: value)) }
        if let value = c.transfer { rows.append(Row(label: "Transfer", value: value)) }
        if let value = c.matrix { rows.append(Row(label: "Matrix", value: value)) }
        if let full = c.isFullRange {
            rows.append(Row(label: "Wertebereich", value: full ? "Voll (0–255)" : "Begrenzt (16–235)"))
        }
        rows.append(Row(label: "Dynamik", value: c.isHDR ? "HDR" : "SDR"))
        return Section(title: "Farbe", symbol: "paintpalette", priority: 2, rows: rows)
    }

    /// PHASE 4: "Zeit & Struktur" – Start-TC, Bildrate (konstant/variabel),
    /// GOP und Hardware-Decode. Jede Zeile erscheint nur, wenn der Wert
    /// gemessen werden konnte.
    private static func timeSection(_ t: MediaMetadata.TimeInfo?, video v: MediaMetadata.VideoInfo) -> Section? {
        var rows: [Row] = []

        if let start = t?.startTimecode {
            let suffix = start.isDropFrame ? " · Drop-Frame" : ""
            rows.append(Row(label: "Start-TC", value: timecode(start) + suffix))
        }

        if let isVariable = t?.isVariableFrameRate {
            var value = isVariable ? "Variabel" : "Konstant"
            if isVariable, let fps = v.frameRate { value += " · Ø \(frameRate(fps))" }
            rows.append(Row(label: "Bildrate", value: value))
        }

        if let gop = t?.gopLength {
            let value: String
            if gop == 1 {
                value = "Intra-Frame (jedes Bild)"
            } else if t?.isGOPLengthFixed == true {
                value = "\(gop) Bilder"
            } else {
                value = "variabel, max. \(gop) Bilder"
            }
            rows.append(Row(label: "GOP", value: value))
        }

        if let hardware = v.isHardwareDecodable {
            rows.append(Row(label: "HW-Decode", value: hardware ? "Ja" : "Nein (nur Software)"))
        }

        return rows.isEmpty ? nil : Section(title: "Zeit", symbol: "clock", priority: 2, rows: rows)
    }

    private static func audioSection(_ a: MediaMetadata.AudioInfo, duration: Double?, audioOnly: Bool) -> Section {
        var rows: [Row] = []
        if let duration { rows.append(Row(label: "Dauer", value: clock(duration))) }
        if !audioOnly {
            rows.append(Row(label: "Codec", value: a.codecName))
            if let rate = a.sampleRate { rows.append(Row(label: "Samplerate", value: sampleRate(rate))) }
        }
        if let depth = a.bitDepth { rows.append(Row(label: "Bit-Tiefe", value: "\(depth)-bit")) }
        if a.channelCount > 0 {
            let name = channelName(a.channelCount)
            rows.append(Row(label: "Kanäle", value: name.map { "\(a.channelCount) · \($0)" } ?? "\(a.channelCount)"))
        }
        if let bitRate = a.bitRate { rows.append(Row(label: "Bitrate", value: self.bitRate(bitRate))) }
        if a.trackCount > 1 { rows.append(Row(label: "Spuren", value: "\(a.trackCount)")) }
        return Section(title: "Audio", symbol: "waveform", priority: 1, rows: rows)
    }

    private static func imageSection(_ i: MediaMetadata.ImageInfo) -> Section? {
        var rows: [Row] = [Row(label: "Seitenverhältnis", value: aspectRatio(i.width, i.height))]
        if let dpi = i.dpi, dpi > 0 { rows.append(Row(label: "Auflösung", value: "\(number(dpi, fraction: 0...1)) dpi")) }
        if let profile = i.colorProfile { rows.append(Row(label: "Farbprofil", value: profile)) }
        if let alpha = i.hasAlpha { rows.append(Row(label: "Alpha", value: alpha ? "Ja" : "Nein")) }
        if let orientation = i.orientation, orientation > 1 {
            rows.append(Row(label: "Ausrichtung", value: orientationName(orientation)))
        }
        if let frames = i.frameCount, frames > 1 {
            rows.append(Row(label: "Frames", value: "Animiert · \(frames)"))
        }
        return Section(title: "Bild", symbol: "photo", priority: 1, rows: rows)
    }

    private static func cameraSection(_ c: MediaMetadata.CameraInfo?) -> Section? {
        guard let c else { return nil }
        var rows: [Row] = []
        var model = c.model
        // Manche Kameras schreiben den Hersteller auch ins Modell
        // ("Canon" / "Canon EOS R5") – sonst stünde er doppelt da.
        if let make = c.make, let name = model, name.lowercased().hasPrefix(make.lowercased()) {
            let rest = name.dropFirst(make.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { model = rest }
        }
        let body = [c.make, model].compactMap { $0 }.joined(separator: " ")
        if !body.isEmpty { rows.append(Row(label: "Kamera", value: body)) }
        if let lens = c.lens { rows.append(Row(label: "Objektiv", value: lens)) }
        if let iso = c.iso { rows.append(Row(label: "ISO", value: "\(iso)")) }
        if let aperture = c.aperture { rows.append(Row(label: "Blende", value: "ƒ/\(number(aperture, fraction: 0...1))")) }
        if let shutter = c.shutterSeconds, shutter > 0 {
            let text = shutter < 1 ? "1/\(Int((1 / shutter).rounded())) s" : "\(number(shutter, fraction: 0...1)) s"
            rows.append(Row(label: "Verschluss", value: text))
        }
        if let focal = c.focalLengthMM { rows.append(Row(label: "Brennweite", value: "\(number(focal, fraction: 0...1)) mm")) }
        if let date = c.captureDate { rows.append(Row(label: "Aufnahme", value: dateText(date))) }
        return rows.isEmpty ? nil : Section(title: "Kamera", symbol: "camera", priority: 2, rows: rows)
    }

    private static func fileSection(_ f: MediaMetadata.FileInfo?) -> Section? {
        guard let f else { return nil }
        var rows: [Row] = []
        // Die Größe ist jetzt die große Zahl oben im Panel (siehe
        // `Content.heroSize`) – als Zeile wäre sie doppelt.
        if let type = f.typeDescription { rows.append(Row(label: "Typ", value: type)) }
        if let date = f.created { rows.append(Row(label: "Erstellt", value: dateText(date))) }
        if let date = f.modified { rows.append(Row(label: "Geändert", value: dateText(date))) }
        rows.append(Row(label: "Pfad", value: f.path))
        return Section(title: "Datei", symbol: "doc", priority: 3, rows: rows)
    }

    // MARK: - Hinweise

    private static func noticeText(_ limitation: MediaMetadata.Limitation) -> String {
        switch limitation {
        case .fileMissing: return "Datei nicht gefunden – verschoben oder gelöscht?"
        case .iCloudPlaceholder: return "Nur in iCloud gespeichert – Details erst nach dem Laden verfügbar."
        case .unsupportedFormat: return "Erweiterte Metadaten für dieses Format nicht verfügbar."
        case .readFailed: return "Details nicht verfügbar."
        case .timedOut: return "Details dauern zu lange – langsames oder Netzlaufwerk?"
        }
    }

    /// Cutter-Hinweise (abgeleitet). Long-GOP wird seit Phase 4 GEMESSEN
    /// (`time.gopLength`); nur wenn die Messung fehlt, gilt 10-bit
    /// H.264/HEVC weiter pauschal als "meist Long-GOP".
    private static func hints(for m: MediaMetadata) -> [String] {
        var result: [String] = []

        if let v = m.video {
            let longGOPCodecs: Set<String> = ["avc1", "avc3", "hvc1", "hev1", "dvh1", "dvhe"]
            let isLongGOPCodec = longGOPCodecs.contains(v.fourCC)
            let gop = m.time?.gopLength

            // Intra-Only (Abstand 1) ist trivial zu schneiden – kein Hinweis.
            if let depth = v.bitDepth, depth >= 10, isLongGOPCodec, gop != 1 {
                if let gop {
                    let length = m.time?.isGOPLengthFixed == true ? "\(gop)" : "bis \(gop)"
                    result.append("\(depth)-bit \(v.codecName), GOP \(length) – schwer zu schneiden, ggf. Proxy erzeugen.")
                } else {
                    result.append("\(depth)-bit \(v.codecName) (meist Long-GOP) – schwer zu schneiden, ggf. Proxy erzeugen.")
                }
            }
            if m.time?.isVariableFrameRate == true {
                result.append("Variable Bildrate (VFR) – in Premiere und Resolve riskant (Audio-Drift, Ruckler), ggf. vorher in konstante Bildrate umwandeln.")
            }
            if isLongGOPCodec, v.isHardwareDecodable == false {
                result.append("Kein Hardware-Decode für dieses Format auf diesem Mac – Wiedergabe und Schnitt belasten die CPU.")
            }
            if v.width % 2 != 0 || v.height % 2 != 0 {
                result.append("Ungerade Pixelmaße (\(resolution(v.width, v.height))) – manche Encoder und Schnittprogramme erwarten gerade Werte.")
            }
            if v.rotationDegrees != 0 {
                result.append("Rotations-Flag (\(v.rotationDegrees)°) – nicht jedes Schnittprogramm wertet es aus.")
            }
            if v.isInterlaced {
                result.append("Interlaced – Field-Order vor dem Schnitt prüfen.")
            }
            if m.color?.isHDR == true {
                let transfer = m.color?.transfer.map { " (\($0))" } ?? ""
                result.append("HDR-Material\(transfer) – in einer SDR-Timeline ohne Tone-Mapping flau.")
            }
            if m.audio == nil {
                result.append("Keine Tonspur.")
            }
        }
        return result
    }

    // MARK: - Zahlen & Einheiten (deutsch)

    private static let german = Locale(identifier: "de_DE")

    static func number(_ value: Double, fraction: ClosedRange<Int> = 0...0) -> String {
        value.formatted(
            .number
                .locale(german)
                .precision(.fractionLength(fraction))
                .grouping(.never)
        )
    }

    static func resolution(_ width: Int, _ height: Int) -> String {
        "\(width)×\(height)"
    }

    static func aspectRatio(_ width: Int, _ height: Int) -> String {
        guard width > 0, height > 0 else { return "–" }
        let ratio = Double(width) / Double(height)
        let known: [(Double, String)] = [
            (16.0 / 9, "16:9"), (4.0 / 3, "4:3"), (3.0 / 2, "3:2"), (1, "1:1"),
            (9.0 / 16, "9:16"), (3.0 / 4, "3:4"), (2.0 / 3, "2:3"), (5.0 / 4, "5:4"),
            (21.0 / 9, "21:9")
        ]
        if let match = known.first(where: { abs($0.0 - ratio) < 0.01 }) { return match.1 }
        return "\(number(ratio, fraction: 2...2)):1"
    }

    /// 23,976 statt 24, 29,97 statt 30 …
    static func frameRate(_ fps: Double) -> String {
        let nearest = fps.rounded()
        if abs(fps - nearest) < 0.005 { return "\(Int(nearest)) fps" }
        for base in [24.0, 30, 48, 60, 120] {
            let ntsc = base * 1000 / 1001
            if abs(fps - ntsc) < 0.02 {
                let digits = (base == 24 || base == 48) ? 3 : 2
                return "\(number(ntsc, fraction: digits...digits)) fps"
            }
        }
        return "\(number(fps, fraction: 0...2)) fps"
    }

    static func bitRate(_ bitsPerSecond: Double) -> String {
        if bitsPerSecond >= 1_000_000 { return "\(number(bitsPerSecond / 1_000_000, fraction: 1...1)) Mbit/s" }
        if bitsPerSecond >= 1_000 { return "\(number(bitsPerSecond / 1_000, fraction: 0...0)) kbit/s" }
        return "\(Int(bitsPerSecond)) bit/s"
    }

    static func sampleRate(_ hertz: Double) -> String {
        "\(number(hertz / 1000, fraction: 0...1)) kHz"
    }

    static func channelName(_ count: Int) -> String? {
        switch count {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 4: return "Quad"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return nil
        }
    }

    /// Dezimal wie im Finder (1 MB = 1000 KB).
    static func fileSize(_ bytes: Int64) -> String {
        let units = ["Byte", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var index = 0
        while value >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let digits = [0, 0, 1, 2, 2][index]
        return "\(number(value, fraction: digits...digits)) \(units[index])"
    }

    /// Dauer als Timecode. Nominale Zählung (23,976 -> 24); mit `dropFrame`
    /// wird wie bei 29,97/59,94 üblich gezählt (Nummern werden übersprungen,
    /// damit die Anzeige mit der Uhrzeit übereinstimmt).
    static func timecode(seconds: Double, frameRate: Double?, dropFrame: Bool = false) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        guard let fps = frameRate, fps > 0 else { return clock(seconds) }
        let quanta = max(Int(fps.rounded()), 1)
        let totalFrames = Int64((seconds * fps).rounded())
        return timecodeString(frames: totalFrames, quanta: quanta, dropFrame: dropFrame)
    }

    /// Start-Timecode einer Datei (Drop-Frame mit ";" vor den Bildern).
    static func timecode(_ tc: MediaMetadata.Timecode) -> String {
        timecodeString(frames: tc.frameNumber, quanta: tc.frameQuanta, dropFrame: tc.isDropFrame)
    }

    /// Bildnummer -> "HH:MM:SS:FF" bzw. "HH:MM:SS;FF".
    ///
    /// Drop-Frame gibt es nur bei 30 (29,97) und 60 (59,94): Zu Beginn jeder
    /// Minute, außer jeder zehnten, werden 2 bzw. 4 Bildnummern übersprungen.
    /// Bei anderen Raten wird das Flag ignoriert (nicht definiert).
    static func timecodeString(frames: Int64, quanta: Int, dropFrame: Bool) -> String {
        guard quanta > 0 else { return "–" }
        let q = Int64(quanta)
        var n = max(frames, 0)

        let dropped: Int64 = dropFrame ? (quanta == 30 ? 2 : (quanta == 60 ? 4 : 0)) : 0
        if dropped > 0 {
            let per10Minutes = q * 600 - dropped * 9   // 17982 bei 30
            let perMinute = q * 60 - dropped           // 1798 bei 30
            let tens = n / per10Minutes
            let rest = n % per10Minutes
            n += dropped * 9 * tens + dropped * (max(rest - dropped, 0) / perMinute)
        }

        let frame = n % q
        let totalSeconds = n / q
        let separator = dropped > 0 ? ";" : ":"

        func two(_ value: Int64) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return "\(two(totalSeconds / 3600)):\(two((totalSeconds / 60) % 60)):\(two(totalSeconds % 60))\(separator)\(two(frame))"
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "–" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total / 60) % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private static func dateText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(german))
    }

    private static func orientationName(_ exif: Int) -> String {
        switch exif {
        case 2: return "Gespiegelt"
        case 3: return "180° gedreht"
        case 4: return "Vertikal gespiegelt"
        case 5, 7: return "Gedreht + gespiegelt"
        case 6: return "90° im Uhrzeigersinn"
        case 8: return "90° gegen den Uhrzeigersinn"
        default: return "EXIF \(exif)"
        }
    }
}
