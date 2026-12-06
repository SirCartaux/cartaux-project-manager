//
//  MediaMetadata.swift
//  Cartaux Project Manager
//


import Foundation
import UniformTypeIdentifiers

/// NEU (Asset-Info-Tooltip, Phase 2/3): Reines, `Sendable`-Datenmodell.
/// Alle Gruppen sind optional – jeder Provider füllt nur "seine".
/// KEINE Formatierung und keine Regeln hier: Anzeigetexte, Chips und
/// Cutter-Hinweise entstehen in `MediaMetadataFormatter`.
nonisolated struct MediaMetadata: Sendable, Equatable {

    // MARK: - Grunddaten

    let displayName: String
    let kind: Kind

    var file: FileInfo?
    var video: VideoInfo?
    var audio: AudioInfo?
    var image: ImageInfo?
    var time: TimeInfo?
    var color: ColorInfo?
    var camera: CameraInfo?

    /// Gesetzt, wenn nur Basisinfos vorliegen (siehe Service).
    var limitation: Limitation?

    init(displayName: String, kind: Kind) {
        self.displayName = displayName
        self.kind = kind
    }

    /// Sofort verfügbar, ohne Dateizugriff (nur Name + Endung).
    static func basic(for url: URL) -> MediaMetadata {
        MediaMetadata(displayName: url.lastPathComponent, kind: Kind.detect(url))
    }

    // MARK: - Art der Datei

    enum Kind: Sendable, Equatable {
        case video, audio, image, other

        /// Videoformate, die AVFoundation nicht öffnet. Sie zählen trotzdem
        /// als `.video` (auch wenn macOS die Endung nicht kennt), damit der
        /// Tooltip "Erweiterte Metadaten nicht verfügbar" zeigt statt
        /// stillschweigend nur Dateiinfos.
        static let knownUnsupportedVideoExtensions: Set<String> = [
            "mxf", "mkv", "webm", "avi", "mts", "m2ts",
            "r3d", "braw", "ari", "arx", "crm",
            "flv", "wmv", "asf", "ogv", "divx", "vob"
        ]

        static func isKnownUnsupportedVideo(_ url: URL) -> Bool {
            knownUnsupportedVideoExtensions.contains(url.pathExtension.lowercased())
        }

        static func detect(_ url: URL) -> Kind {
            if isKnownUnsupportedVideo(url) { return .video }

            let ext = url.pathExtension
            guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return .other }

            // SVG ist zwar ein "Bild", ImageIO liest es aber nicht.
            if type.conforms(to: .svg) { return .other }
            // Audio VOR Video prüfen (m4a hängt in der MPEG-4-Familie).
            if type.conforms(to: .audio) { return .audio }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .image) { return .image }
            return .other
        }
    }

    enum Limitation: Sendable, Equatable {
        case fileMissing
        case iCloudPlaceholder
        case unsupportedFormat
        case readFailed
        case timedOut
    }

    // MARK: - Gruppen

    struct FileInfo: Sendable, Equatable {
        var path: String
        var byteCount: Int64?
        var typeDescription: String?
        var fileExtension: String
        var created: Date?
        var modified: Date?
    }

    struct VideoInfo: Sendable, Equatable {
        var codecName: String
        var fourCC: String
        var width: Int
        var height: Int
        var frameRate: Double?
        var bitRate: Double?
        var rotationDegrees: Int = 0
        var pixelAspectRatio: Double?
        var isInterlaced: Bool = false
        var profile: String?
        var level: String?
        var bitDepth: Int?
        var chromaSubsampling: String?
        /// PHASE 4: `true`/`false` = dieser Mac hat (keinen) Hardware-
        /// Decoder für genau dieses Format; `nil` = nicht ermittelbar.
        var isHardwareDecodable: Bool?

        init(codecName: String, fourCC: String, width: Int, height: Int) {
            self.codecName = codecName
            self.fourCC = fourCC
            self.width = width
            self.height = height
        }
    }

    struct AudioInfo: Sendable, Equatable {
        var codecName: String
        var channelCount: Int
        var trackCount: Int
        var sampleRate: Double?
        var bitDepth: Int?
        var bitRate: Double?

        init(codecName: String, channelCount: Int, trackCount: Int) {
            self.codecName = codecName
            self.channelCount = channelCount
            self.trackCount = trackCount
        }
    }

    struct TimeInfo: Sendable, Equatable {
        var duration: Double?

        /// PHASE 4: Start-Timecode aus dem Timecode-Track (`nil` = keiner).
        var startTimecode: Timecode?
        /// PHASE 4: `nil` = nicht gemessen (kein Sample-Cursor, zu wenige
        /// Samples …), sonst Ergebnis der Stichprobe (siehe
        /// `AVDeepMetadataReader`).
        var isVariableFrameRate: Bool?
        /// PHASE 4: Längster gemessener Keyframe-Abstand in Bildern
        /// (1 = Intra-Frame, jedes Bild ein Keyframe). `nil` = nicht messbar.
        var gopLength: Int?
        /// `true`, wenn alle gemessenen Keyframe-Abstände gleich waren.
        var isGOPLengthFixed: Bool = false

        init(duration: Double? = nil) {
            self.duration = duration
        }
    }

    /// Rohwerte eines Timecode-Tracks. Die Darstellung (inkl. Drop-Frame-
    /// Zählung) übernimmt `MediaMetadataFormatter`.
    struct Timecode: Sendable, Equatable {
        /// Bildnummer seit 00:00:00:00 (bei Drop-Frame: TATSÄCHLICH
        /// gezählte Bilder, nicht die Anzeige).
        var frameNumber: Int64
        /// Nominale Bilder pro Sekunde (24, 25, 30, 60 …).
        var frameQuanta: Int
        var isDropFrame: Bool
    }

    struct ColorInfo: Sendable, Equatable {
        var primaries: String?
        var transfer: String?
        var matrix: String?
        var isFullRange: Bool?
        var isHDR: Bool = false
    }

    struct ImageInfo: Sendable, Equatable {
        var width: Int
        var height: Int
        var orientation: Int?
        var dpi: Double?
        var colorProfile: String?
        var bitDepth: Int?
        var hasAlpha: Bool?
        var frameCount: Int?

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    /// PHASE 4 füllt das (QuickTime-Metadata / EXIF); der Formatter zeigt
    /// die Sektion schon jetzt, sobald irgendein Feld gesetzt ist.
    struct CameraInfo: Sendable, Equatable {
        var make: String?
        var model: String?
        var lens: String?
        var iso: Int?
        var aperture: Double?
        var shutterSeconds: Double?
        var focalLengthMM: Double?
        var captureDate: Date?
    }
}
