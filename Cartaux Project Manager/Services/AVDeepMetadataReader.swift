//
//  AVDeepMetadataReader.swift
//  Cartaux Project Manager
//


//
//  AVDeepMetadataReader.swift
//  Cartaux Project Manager
//


import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

/// NEU (Asset-Info-Tooltip, Phase 4): Die "Tiefenfelder" für Videodateien –
/// Start-Timecode, VFR-Erkennung, GOP-Länge, Hardware-Decode und
/// Kamera-Tags aus den QuickTime-Metadaten.
///
/// Alles hier ist BEST EFFORT: Jeder Teil darf still scheitern (Feld bleibt
/// `nil`), ohne die Basis-Metadaten aus `AVMetadataProvider` zu gefährden.
/// Deshalb gibt es weder `throws` noch einen Fehlerzustand.
///
/// THREADING: AVFoundation loads run asynchronously. Synchronous cursor,
/// reader and decoder calls use BlockingWork, with explicit cancellation
/// checks inside sample loops. No file access runs on the UI actor.
nonisolated enum AVDeepMetadataReader {

    // MARK: - Ergebnis

    struct Result: Sendable {
        var startTimecode: MediaMetadata.Timecode?
        var isVariableFrameRate: Bool?
        var gopLength: Int?
        var isGOPLengthFixed = false
        var isHardwareDecodable: Bool?
        var camera: MediaMetadata.CameraInfo?

        static let empty = Result()
    }

    // MARK: - Stellschrauben

    /// VFR-Stichprobe: Fenster an diesen Anteilen der Track-Dauer …
    private static let vfrWindowStarts: [Double] = [0, 0.5, 0.9]
    /// … mit höchstens so vielen Samples je Fenster (Präsentationsreihenfolge).
    private static let vfrWindowSampleCount = 400
    /// Mindestanzahl gemessener Bildabstände, sonst keine Aussage.
    private static let vfrMinimumDeltas = 8
    /// Ein Bildabstand, der um mehr als diesen Anteil vom Median abweicht,
    /// gilt als variabel. 20 % schluckt Rundungsrauschen (1001/1002 Ticks),
    /// erkennt aber echte VFR-Aufnahmen (Screen-Recording, Low-Light-iPhone).
    private static let vfrTolerance = 0.2
    /// GOP-Messung: höchstens so viele Samples ab Dateianfang (Decode-Order).
    private static let gopMaxSamples = 3000

    /// FourCCs der Timecode-Sample-Formate ('tmcd' = 32 Bit, 'tc64' = 64 Bit).
    /// Bewusst als Literale statt `kCMTimeCodeFormatType_…`, damit es keine
    /// Typ-Reibung zwischen den Swift-Importen gibt. Die "Counter"-Formate
    /// ('cn32'/'cn64') sind KEIN Timecode und werden ignoriert.
    private static let timeCode32: UInt32 = 0x746D_6364
    private static let timeCode64: UInt32 = 0x7463_3634
    /// `kCMTimeCodeFlag_DropFrame`
    private static let dropFrameFlag: UInt32 = 1 << 0

    // MARK: - Einstieg

    /// Liest alle Tiefenfelder. Gibt bei `isVideo == false` sofort
    /// `.empty` zurück (Audio-Dateien haben nichts davon).
    static func read(url: URL, isVideo: Bool) async -> Result {
        guard isVideo else { return .empty }

        // `Task.detached` erbt die Abbruch-Kette NICHT – deshalb reicht der
        // Cancellation-Handler sie explizit an den inneren Task durch.
        let task = Task.detached(priority: .utility) { () async -> Result in
            await AVDeepMetadataReader.readAll(url: url)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func readAll(url: URL) async -> Result {
        var result = Result()
        let asset = AVURLAsset(url: url)

        guard
            let videoTracks = try? await asset.loadTracks(withMediaType: .video),
            let videoTrack = videoTracks.first
        else { return result }
        if Task.isCancelled { return result }

        // 1) Kamera-Tags (nur Container-Metadaten, sehr billig)
        result.camera = await readCamera(asset)
        if Task.isCancelled { return result }

        // 2) Hardware-Decode (Format-Description des ersten Video-Tracks)
        if let descriptions = try? await videoTrack.load(.formatDescriptions),
           let description = descriptions.first {
            result.isHardwareDecodable = await BlockingWork.run { supportsHardwareDecode(description) }
        }
        if Task.isCancelled { return result }

        // 3) Start-Timecode
        if let timecodeTracks = try? await asset.loadTracks(withMediaType: .timecode),
           let timecodeTrack = timecodeTracks.first {
            result.startTimecode = await BlockingWork.run { readStartTimecode(asset: asset, track: timecodeTrack) }
        }
        if Task.isCancelled { return result }

        // 4) VFR + GOP (Sample-Cursor – nur Sample-Tabellen, kein Dekodieren)
        let canCursor = (try? await videoTrack.load(.canProvideSampleCursors)) ?? false
        if canCursor {
            let timeRange = (try? await videoTrack.load(.timeRange)) ?? .invalid
            result.isVariableFrameRate = await BlockingWork.runCancellable { cancelled in
                detectVariableFrameRate(track: videoTrack, timeRange: timeRange, isCancelled: cancelled)
            }
            if Task.isCancelled { return result }

            if let gop = await BlockingWork.runCancellable({ cancelled in
                measureGOP(track: videoTrack, isCancelled: cancelled)
            }) {
                result.gopLength = gop.length
                result.isGOPLengthFixed = gop.isFixed
            }
        }

        return result
    }

    // MARK: - Kamera-Tags (QuickTime-Metadaten)

    /// Liest Hersteller/Modell/Aufnahmedatum. Klappt zuverlässig bei iPhone-
    /// Videos (`com.apple.quicktime.make/model/creationdate`); Profi-Kameras
    /// (Sony, Canon, ARRI …) legen ihre Daten oft nur in Sidecar-XML oder
    /// herstellereigenen Atomen ab – dort bleibt die Sektion dann leer.
    /// Objektiv/ISO/Blende gibt es bei Video im Container praktisch nie;
    /// die Felder bleiben für Bilder (EXIF, siehe `ImageMetadataProvider`).
    private static func readCamera(_ asset: AVURLAsset) async -> MediaMetadata.CameraInfo? {
        guard let items = try? await asset.load(.metadata), !items.isEmpty else { return nil }

        func string(_ identifiers: [AVMetadataIdentifier]) async -> String? {
            for identifier in identifiers {
                guard let item = items.first(where: { $0.identifier == identifier }),
                      let value = try? await item.load(.stringValue)
                else { continue }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return nil
        }

        func date(_ identifiers: [AVMetadataIdentifier]) async -> Date? {
            for identifier in identifiers {
                guard let item = items.first(where: { $0.identifier == identifier }),
                      let value = try? await item.load(.dateValue)
                else { continue }
                return value
            }
            return nil
        }

        var camera = MediaMetadata.CameraInfo()
        camera.make = await string([.quickTimeMetadataMake, .commonIdentifierMake])
        camera.model = await string([.quickTimeMetadataModel, .commonIdentifierModel])
        camera.captureDate = await date([.quickTimeMetadataCreationDate, .commonIdentifierCreationDate])

        let hasAnything = camera.make != nil || camera.model != nil || camera.captureDate != nil
        return hasAnything ? camera : nil
    }

    // MARK: - Hardware-Decode

    /// Fragt VideoToolbox, ob für GENAU diese Format-Description ein
    /// Hardware-Decoder erzeugt werden kann. `VTIsHardwareDecodeSupported`
    /// wäre billiger, prüft aber nur den Codec-Typ und würde z. B. für
    /// H.264 10-bit 4:2:2 fälschlich "Ja" sagen – genau der Fall, der für
    /// Cutter zählt. Die Session wird nur erzeugt und sofort wieder
    /// verworfen (es wird nichts dekodiert).
    ///
    /// `nil`, wenn der Fehler nichts über die Hardware aussagt.
    private static func supportsHardwareDecode(_ description: CMFormatDescription) -> Bool? {
        guard CMFormatDescriptionGetMediaType(description) == kCMMediaType_Video else { return nil }

        let specification = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true
        ] as CFDictionary

        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: description,
            decoderSpecification: specification,
            imageBufferAttributes: nil,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        if let session { VTDecompressionSessionInvalidate(session) }

        if status == noErr { return true }
        if status == kVTCouldNotFindVideoDecoderErr { return false }
        return nil
    }

    // MARK: - Start-Timecode

    /// Liest das ERSTE Sample des Timecode-Tracks: Es enthält die Bildnummer
    /// des Startpunkts (Big-Endian, 32 oder 64 Bit). Frame-Quanta und
    /// Drop-Frame-Flag stehen in der Format-Description des Samples.
    private static func readStartTimecode(asset: AVAsset, track: AVAssetTrack) -> MediaMetadata.Timecode? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }

        guard
            let sample = output.copyNextSampleBuffer(),
            let description = CMSampleBufferGetFormatDescription(sample),
            let block = CMSampleBufferGetDataBuffer(sample)
        else { return nil }

        let quanta = Int(CMTimeCodeFormatDescriptionGetFrameQuanta(description))
        guard quanta > 0 else { return nil }
        let flags = CMTimeCodeFormatDescriptionGetTimeCodeFlags(description)

        let frameNumber: Int64
        switch CMFormatDescriptionGetMediaSubType(description) {
        case timeCode32:
            var raw: UInt32 = 0
            let status = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 4, destination: &raw)
            guard status == kCMBlockBufferNoErr else { return nil }
            frameNumber = Int64(Int32(bitPattern: UInt32(bigEndian: raw)))
        case timeCode64:
            var raw: UInt64 = 0
            let status = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 8, destination: &raw)
            guard status == kCMBlockBufferNoErr else { return nil }
            frameNumber = Int64(bitPattern: UInt64(bigEndian: raw))
        default:
            return nil
        }

        return MediaMetadata.Timecode(
            frameNumber: max(frameNumber, 0),
            frameQuanta: quanta,
            isDropFrame: (flags & dropFrameFlag) != 0
        )
    }

    // MARK: - VFR-Erkennung

    /// Stichprobe über `AVSampleCursor`: Der Cursor läuft nur durch die
    /// Sample-Tabellen der Datei (moov), es wird NICHTS dekodiert. Statt die
    /// ganze Datei abzulaufen (170.000 Samples bei zwei Stunden), werden drei
    /// Fenster gemessen – Anfang, Mitte, Ende –, weil sich VFR (z. B. ein
    /// Screen-Recording) meist über die ganze Datei zeigt.
    ///
    /// Gemessen werden die Abstände aufeinanderfolgender Präsentationszeiten;
    /// B-Frames stören dabei nicht (Präsentationsreihenfolge). Ein Abstand,
    /// der um mehr als `vfrTolerance` vom Median abweicht, macht die Datei
    /// zu "variabel".
    ///
    /// GRENZEN: Eine Datei, die nur AUSSERHALB der Fenster variiert, wird
    /// als konstant gemeldet. Und ein einzelner ausgelassener Frame reicht
    /// bereits – bei iPhone-Aufnahmen ist das durchaus gewollt (die Kamera
    /// gibt Frames wirklich unregelmäßig aus, und genau das macht Schnitt-
    /// programmen Probleme).
    ///
    /// `nil`, wenn zu wenige Samples für eine Aussage vorliegen.
    private static func detectVariableFrameRate(track: AVAssetTrack, timeRange: CMTimeRange, isCancelled: @Sendable () -> Bool) -> Bool? {
        guard timeRange.isValid, timeRange.duration.isNumeric, timeRange.duration.seconds > 0 else {
            return nil
        }

        var deltas: [Double] = []

        for fraction in vfrWindowStarts {
            if isCancelled() { return nil }

            let offset = CMTimeMultiplyByFloat64(timeRange.duration, multiplier: fraction)
            let start = CMTimeAdd(timeRange.start, offset)
            guard let cursor = track.makeSampleCursor(presentationTimeStamp: start) else { continue }

            var previous: Double?
            for _ in 0..<vfrWindowSampleCount {
                if isCancelled() { return nil }
                let timestamp = cursor.presentationTimeStamp
                if timestamp.isNumeric {
                    let seconds = timestamp.seconds
                    if let previous {
                        let delta = seconds - previous
                        if delta > 0 { deltas.append(delta) }
                    }
                    previous = seconds
                }
                if cursor.stepInPresentationOrder(byCount: 1) == 0 { break }
            }
        }

        guard deltas.count >= vfrMinimumDeltas else { return nil }

        let sorted = deltas.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return nil }

        return deltas.contains { abs($0 - median) / median > vfrTolerance }
    }

    // MARK: - GOP-Länge

    /// Läuft die ersten `gopMaxSamples` Samples in DECODE-Reihenfolge ab und
    /// misst die Abstände zwischen Keyframes (`sampleIsFullSync`).
    ///
    /// - `length` = LÄNGSTER Abstand (für Schnittprogramme zählt der
    ///   schlimmste Fall beim Scrubben).
    /// - `isFixed` = alle Abstände gleich.
    /// - Ein All-Intra-Codec (ProRes, DNxHR, MJPEG) liefert `length == 1`.
    ///
    /// GRENZEN: Open-GOP-Material (HEVC mit CRA-Bildern) markiert manche
    /// Einstiegspunkte nur als "partial sync" – die zählen hier nicht mit,
    /// der gemessene Abstand kann dann größer ausfallen. Kommen in den ersten
    /// `gopMaxSamples` Samples weniger als zwei Keyframes vor, gibt es keinen
    /// Wert.
    private static func measureGOP(track: AVAssetTrack, isCancelled: @Sendable () -> Bool) -> (length: Int, isFixed: Bool)? {
        guard let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { return nil }

        var index = 0
        var lastKeyframe: Int?
        var distances: [Int] = []

        while index < gopMaxSamples {
            if isCancelled() { return nil }

            if cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue {
                if let lastKeyframe { distances.append(index - lastKeyframe) }
                lastKeyframe = index
            }
            if cursor.stepInDecodeOrder(byCount: 1) == 0 { break }
            index += 1
        }

        guard let longest = distances.max() else { return nil }
        return (longest, Set(distances).count == 1)
    }
}