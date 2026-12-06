//
//  AVMetadataProvider.swift
//  Cartaux Project Manager
//


//
//  AVMetadataProvider.swift
//  Cartaux Project Manager
//


import Foundation
import AVFoundation
import CoreMedia

/// NEU (Asset-Info-Tooltip, Phase 2/3): Liest Video- und Audiodateien über
/// AVFoundation.
///
/// PHASE 2: Dauer, Codec, Auflösung, Bildrate, Bitrate, Audio-Basics.
/// PHASE 3: Farbraum/HDR (Format-Description-Extensions), Bit-Tiefe,
/// Chroma und Profil/Level (aus den `avcC`/`hvcC`-Atomen – dafür wird
/// nichts dekodiert, nur ein paar Header-Bytes gelesen).
/// PHASE 4: Start-Timecode, VFR, GOP, Hardware-Decode und Kamera-Tags
/// kommen aus `AVDeepMetadataReader` und laufen PARALLEL zu den Basis-Daten
/// (eigene Asset-Instanz, eigener Task) – sie verlängern die Ladezeit also
/// nur um den Überschuss, nicht um ihre Summe.
///
/// Es werden ausschließlich die asynchronen `load(...)`-Aufrufe genutzt
/// (nichts blockiert), und jeder davon ist ein Cancellation-Punkt.
nonisolated struct AVMetadataProvider: MediaMetadataProvider {

    private enum ProviderError: Error {
        case noMediaTracks
    }

    /// ⚠️ `nonisolated` (2026-10-02): Dieses `init` wird als STANDARDWERT im
    /// Initialisierer von `MediaMetadataService` ausgewertet, und der läuft in
    /// einem nicht-isolierten Kontext – ohne `nonisolated` warnt der Compiler
    /// hier (in Swift 6 ein Fehler). Der Typ hat keinen Zustand, es gibt also
    /// nichts zu schützen.
    nonisolated init() {}

    func canHandle(url: URL, kind: MediaMetadata.Kind) -> Bool {
        (kind == .video || kind == .audio) && !MediaMetadata.Kind.isKnownUnsupportedVideo(url)
    }

    func loadMetadata(url: URL, base: MediaMetadata) async throws -> MediaMetadata {
        // PHASE 4: Tiefenfelder sofort parallel anstoßen. Scheitert unten
        // etwas (`throw`), bricht Swift das `async let` automatisch ab.
        async let deepFields = AVDeepMetadataReader.read(url: url, isVideo: base.kind == .video)

        let asset = AVURLAsset(url: url)

        let duration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        // Weder Bild noch Ton -> AVFoundation kann mit der Datei nichts
        // anfangen (Service macht daraus `.readFailed`).
        guard !videoTracks.isEmpty || !audioTracks.isEmpty else {
            throw ProviderError.noMediaTracks
        }

        var result = base
        result.time = MediaMetadata.TimeInfo(duration: duration.isNumeric ? duration.seconds : nil)

        if let track = videoTracks.first {
            let (video, color) = try await readVideo(track)
            result.video = video
            result.color = color
        }

        if let track = audioTracks.first {
            result.audio = try await readAudio(track, trackCount: audioTracks.count)
        }

        let deep = await deepFields
        Self.apply(deep, to: &result)
        return result
    }

    /// PHASE 4: Tiefenfelder in den Datensatz übernehmen. Fehlende Werte
    /// bleiben `nil` (der Formatter blendet die Zeilen dann aus).
    private static func apply(_ deep: AVDeepMetadataReader.Result, to result: inout MediaMetadata) {
        if var time = result.time {
            time.startTimecode = deep.startTimecode
            time.isVariableFrameRate = deep.isVariableFrameRate
            time.gopLength = deep.gopLength
            time.isGOPLengthFixed = deep.isGOPLengthFixed
            result.time = time
        }
        result.video?.isHardwareDecodable = deep.isHardwareDecodable
        if let camera = deep.camera {
            result.camera = camera
        }
    }

    // MARK: - Video

    private func readVideo(_ track: AVAssetTrack) async throws -> (MediaMetadata.VideoInfo, MediaMetadata.ColorInfo?) {
        let naturalSize = try await track.load(.naturalSize)
        let frameRate = try await track.load(.nominalFrameRate)
        let dataRate = try await track.load(.estimatedDataRate)
        let transform = try await track.load(.preferredTransform)
        let descriptions = try await track.load(.formatDescriptions)
        let characteristics = try await track.load(.mediaCharacteristics)

        // Anzeigegröße = natürliche Größe MIT Rotation (iPhone-Hochkant).
        let displaySize = naturalSize.applying(transform)
        let width = Int(abs(displaySize.width).rounded())
        let height = Int(abs(displaySize.height).rounded())

        let formatDescription = descriptions.first
        let fourCC = formatDescription.map { Self.fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? ""

        var info = MediaMetadata.VideoInfo(
            codecName: fourCC.isEmpty ? "Unbekannt" : Self.codecName(forFourCC: fourCC),
            fourCC: fourCC,
            width: width,
            height: height
        )
        info.frameRate = frameRate > 0 ? Double(frameRate) : nil
        info.bitRate = dataRate > 0 ? Double(dataRate) : nil
        info.rotationDegrees = Self.rotationDegrees(of: transform)

        var color: MediaMetadata.ColorInfo?
        if let formatDescription {
            info.pixelAspectRatio = Self.pixelAspectRatio(of: formatDescription)
            info.isInterlaced = Self.isInterlaced(formatDescription)
            Self.applyCodecConfiguration(to: &info, formatDescription: formatDescription)
            color = Self.readColor(
                formatDescription,
                isHDRTrack: characteristics.contains(.containsHDRVideo)
            )
        }

        return (info, color)
    }

    /// 0 / 90 / 180 / 270 aus der Track-Transformation.
    private static func rotationDegrees(of transform: CGAffineTransform) -> Int {
        let radians = atan2(Double(transform.b), Double(transform.a))
        let degrees = Int((radians * 180 / .pi).rounded())
        let snapped = Int((Double(degrees) / 90).rounded()) * 90
        return ((snapped % 360) + 360) % 360
    }

    private static func pixelAspectRatio(of formatDescription: CMFormatDescription) -> Double? {
        guard
            let dict = CMFormatDescriptionGetExtension(
                formatDescription,
                extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio
            ) as? [String: Any],
            let horizontal = (dict["HorizontalSpacing"] as? NSNumber)?.doubleValue,
            let vertical = (dict["VerticalSpacing"] as? NSNumber)?.doubleValue,
            horizontal > 0, vertical > 0
        else { return nil }
        return horizontal / vertical
    }

    private static func isInterlaced(_ formatDescription: CMFormatDescription) -> Bool {
        let fieldCount = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_FieldCount
        ) as? NSNumber
        return (fieldCount?.intValue ?? 1) > 1
    }

    // MARK: - Codec-Konfiguration (Bit-Tiefe, Chroma, Profil, Level)

    private struct CodecConfiguration {
        var profile: String?
        var level: String?
        var bitDepth: Int?
        var chroma: String?
    }

    private static func applyCodecConfiguration(
        to info: inout MediaMetadata.VideoInfo,
        formatDescription: CMFormatDescription
    ) {
        let atoms = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
        ) as? [String: Any]

        var configuration: CodecConfiguration?
        if let hvcC = atoms?["hvcC"] as? Data {
            configuration = parseHEVCConfiguration(hvcC)
        } else if let avcC = atoms?["avcC"] as? Data {
            configuration = parseAVCConfiguration(avcC)
        } else {
            // ProRes trägt keine Konfig-Atome – die Familie steckt im FourCC.
            switch info.fourCC {
            case "apch", "apcn", "apcs", "apco":
                configuration = CodecConfiguration(profile: nil, level: nil, bitDepth: 10, chroma: "4:2:2")
            case "ap4h", "ap4x":
                configuration = CodecConfiguration(profile: nil, level: nil, bitDepth: nil, chroma: "4:4:4")
            default:
                break
            }
        }

        guard let configuration else { return }
        info.profile = configuration.profile
        info.level = configuration.level
        info.bitDepth = configuration.bitDepth
        info.chromaSubsampling = configuration.chroma
    }

    private static func chromaName(forIndex index: Int) -> String? {
        switch index {
        case 0: return "4:0:0"
        case 1: return "4:2:0"
        case 2: return "4:2:2"
        case 3: return "4:4:4"
        default: return nil
        }
    }

    /// `hvcC`-Layout (ISO/IEC 14496-15): Byte 1 = Profile-Space/Tier/Profil,
    /// Byte 12 = Level, Byte 16 = Chroma-Format, Byte 17 = Bit-Tiefe (Luma) − 8.
    private static func parseHEVCConfiguration(_ data: Data) -> CodecConfiguration? {
        let bytes = [UInt8](data)
        guard bytes.count >= 18 else { return nil }

        let profileIDC = Int(bytes[1] & 0x1F)
        let levelIDC = Int(bytes[12])
        let chromaIndex = Int(bytes[16] & 0x03)
        let bitDepth = Int(bytes[17] & 0x07) + 8

        let profile: String
        switch profileIDC {
        case 1: profile = "Main"
        case 2: profile = "Main 10"
        case 3: profile = "Main Still Picture"
        case 4: profile = "Range Extensions"
        default: profile = "Profil \(profileIDC)"
        }

        // Level-IDC = Level × 30 (123 -> 4.1).
        let major = levelIDC / 30
        let minor = (levelIDC % 30) / 3
        let level = minor == 0 ? "\(major)" : "\(major).\(minor)"

        return CodecConfiguration(
            profile: profile,
            level: level,
            bitDepth: bitDepth,
            chroma: chromaName(forIndex: chromaIndex)
        )
    }

    /// `avcC`-Layout: Byte 1 = Profil, Byte 3 = Level (× 10). Bit-Tiefe und
    /// Chroma stehen nur bei "High"-Profilen in einem Anhang HINTER den
    /// SPS-/PPS-Listen – deshalb wird hier bis dorthin durchgelaufen.
    private static func parseAVCConfiguration(_ data: Data) -> CodecConfiguration? {
        let bytes = [UInt8](data)
        guard bytes.count >= 7 else { return nil }

        let profileIDC = Int(bytes[1])
        let levelIDC = Int(bytes[3])

        let profile: String
        switch profileIDC {
        case 66: profile = "Baseline"
        case 77: profile = "Main"
        case 88: profile = "Extended"
        case 100: profile = "High"
        case 110: profile = "High 10"
        case 122: profile = "High 4:2:2"
        case 244: profile = "High 4:4:4 Predictive"
        case 44: profile = "CAVLC 4:4:4"
        default: profile = "Profil \(profileIDC)"
        }

        let major = levelIDC / 10
        let minor = levelIDC % 10
        let level = minor == 0 ? "\(major)" : "\(major).\(minor)"

        var bitDepth = 8
        var chromaIndex = 1

        let highProfiles: Set<Int> = [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135]
        if highProfiles.contains(profileIDC) {
            var index = 5
            let spsCount = Int(bytes[index] & 0x1F)
            index += 1
            var valid = true
            for _ in 0..<spsCount {
                guard index + 2 <= bytes.count else { valid = false; break }
                let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
                index += 2 + length
            }
            if valid, index < bytes.count {
                let ppsCount = Int(bytes[index])
                index += 1
                for _ in 0..<ppsCount {
                    guard index + 2 <= bytes.count else { valid = false; break }
                    let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
                    index += 2 + length
                }
            } else {
                valid = false
            }
            if valid, index + 2 <= bytes.count {
                chromaIndex = Int(bytes[index] & 0x03)
                bitDepth = Int(bytes[index + 1] & 0x07) + 8
            }
        }

        return CodecConfiguration(
            profile: profile,
            level: level,
            bitDepth: bitDepth,
            chroma: chromaName(forIndex: chromaIndex)
        )
    }

    // MARK: - Farbe / HDR

    private static func readColor(
        _ formatDescription: CMFormatDescription,
        isHDRTrack: Bool
    ) -> MediaMetadata.ColorInfo? {
        let rawPrimaries = CMFormatDescriptionGetExtension(
            formatDescription, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries
        ) as? String
        let rawTransfer = CMFormatDescriptionGetExtension(
            formatDescription, extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String
        let rawMatrix = CMFormatDescriptionGetExtension(
            formatDescription, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix
        ) as? String
        let fullRange = (CMFormatDescriptionGetExtension(
            formatDescription, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo
        ) as? NSNumber)?.boolValue

        let transfer = rawTransfer.map(transferName)
        let isHDR = isHDRTrack || transfer == "HLG" || transfer == "PQ"

        var color = MediaMetadata.ColorInfo()
        color.primaries = rawPrimaries.map(primariesName)
        color.transfer = transfer
        color.matrix = rawMatrix.map(matrixName)
        color.isFullRange = fullRange
        color.isHDR = isHDR

        let hasAnything = color.primaries != nil || color.transfer != nil
            || color.matrix != nil || color.isFullRange != nil || isHDR
        return hasAnything ? color : nil
    }

    // Die Rohwerte sind die Strings der `kCMFormatDescription…`-Konstanten
    // (z.B. "ITU_R_709_2", "SMPTE_ST_2084_PQ"). Bewusst tolerant per
    // `contains` geprüft statt gegen jede Konstante einzeln.

    private static func primariesName(_ raw: String) -> String {
        if raw.contains("2020") { return "Rec. 2020" }
        if raw.contains("P3_D65") { return "P3-D65" }
        if raw.contains("DCI") { return "DCI-P3" }
        if raw.contains("709") { return "Rec. 709" }
        if raw.contains("EBU") { return "EBU 3213 (PAL)" }
        if raw.contains("SMPTE_C") { return "SMPTE-C" }
        return raw
    }

    private static func transferName(_ raw: String) -> String {
        if raw.contains("HLG") { return "HLG" }
        if raw.contains("2084") { return "PQ" }
        if raw.contains("709") { return "Rec. 709" }
        if raw.contains("2020") { return "Rec. 2020" }
        if raw.contains("sRGB") { return "sRGB" }
        if raw.contains("Linear") { return "Linear" }
        if raw.contains("240M") { return "SMPTE 240M" }
        if raw.contains("428") { return "SMPTE ST 428" }
        return raw
    }

    private static func matrixName(_ raw: String) -> String {
        if raw.contains("2020") { return "Rec. 2020" }
        if raw.contains("709") { return "Rec. 709" }
        if raw.contains("601") { return "Rec. 601" }
        if raw.contains("240M") { return "SMPTE 240M" }
        return raw
    }

    // MARK: - Audio

    private func readAudio(_ track: AVAssetTrack, trackCount: Int) async throws -> MediaMetadata.AudioInfo {
        let descriptions = try await track.load(.formatDescriptions)
        let dataRate = try await track.load(.estimatedDataRate)

        var info = MediaMetadata.AudioInfo(codecName: "Unbekannt", channelCount: 0, trackCount: trackCount)
        info.bitRate = dataRate > 0 ? Double(dataRate) : nil

        if let formatDescription = descriptions.first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee {
            info.codecName = Self.audioCodecName(forFormatID: basic.mFormatID)
            info.channelCount = Int(basic.mChannelsPerFrame)
            info.sampleRate = basic.mSampleRate > 0 ? basic.mSampleRate : nil
            // Komprimierte Formate (AAC …) melden 0 Bit pro Kanal.
            info.bitDepth = basic.mBitsPerChannel > 0 ? Int(basic.mBitsPerChannel) : nil
        }
        return info
    }

    // MARK: - FourCC-Helfer

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        let scalars = bytes.map { byte -> Character in
            (0x20..<0x7F).contains(byte) ? Character(UnicodeScalar(byte)) : "?"
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    private static func codecName(forFourCC fourCC: String) -> String {
        switch fourCC {
        case "avc1", "avc3": return "H.264"
        case "hvc1", "hev1": return "HEVC"
        case "dvh1", "dvhe": return "Dolby Vision (HEVC)"
        case "av01": return "AV1"
        case "vp09": return "VP9"
        case "apch": return "ProRes 422 HQ"
        case "apcn": return "ProRes 422"
        case "apcs": return "ProRes 422 LT"
        case "apco": return "ProRes 422 Proxy"
        case "ap4h": return "ProRes 4444"
        case "ap4x": return "ProRes 4444 XQ"
        case "aprn": return "ProRes RAW"
        case "aprh": return "ProRes RAW HQ"
        case "mp4v": return "MPEG-4 Visual"
        case "jpeg", "mjpa", "mjpb": return "Motion JPEG"
        case "dvc", "dvcp", "dvpp", "dv5n", "dv5p": return "DV"
        default: return fourCC
        }
    }

    private static func audioCodecName(forFormatID formatID: UInt32) -> String {
        switch fourCC(formatID) {
        case "lpcm": return "PCM"
        case "aac": return "AAC"
        case "aach": return "HE-AAC"
        case "aacp": return "HE-AAC v2"
        case "alac": return "ALAC"
        case ".mp3": return "MP3"
        case "ac-3": return "AC-3"
        case "ec-3": return "E-AC-3"
        case "fLaC": return "FLAC"
        case "Opus": return "Opus"
        case let other: return other
        }
    }
}
