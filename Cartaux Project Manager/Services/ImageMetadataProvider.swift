//
//  ImageMetadataProvider.swift
//  Cartaux Project Manager
//


//
//  ImageMetadataProvider.swift
//  Cartaux Project Manager
//


import Foundation
import ImageIO

/// NEU (Asset-Info-Tooltip, Phase 2): Liest Bilddateien über ImageIO.
///
/// `CGImageSourceCopyPropertiesAtIndex` liest nur den Header – das Bild
/// wird NICHT dekodiert (`kCGImageSourceShouldCache: false`), auch ein
/// 100-MP-TIFF kostet also nur Millisekunden.
///
/// PHASE 4: Zusätzlich die Kamera-Tags (TIFF-/EXIF-Dictionary): Hersteller,
/// Modell, Objektiv, ISO, Blende, Belichtungszeit, Brennweite, Aufnahmedatum.
/// Sie stehen im selben Header – es kostet also keinen zusätzlichen Zugriff.
///
/// ImageIO arbeitet synchron und blockiert; deshalb läuft der Aufruf in
/// `BlockingWork`, damit weder die Oberfläche noch der kooperative
/// Swift-Thread-Pool auf einem langsamen Dateizugriff blockiert.
nonisolated struct ImageMetadataProvider: MediaMetadataProvider {

    private struct UnreadableImageError: Error {}

    /// ⚠️ `nonisolated` (2026-10-02): Dieses `init` wird als STANDARDWERT im
    /// Initialisierer von `MediaMetadataService` ausgewertet, und der läuft in
    /// einem nicht-isolierten Kontext – ohne `nonisolated` warnt der Compiler
    /// hier (in Swift 6 ein Fehler). Der Typ hat keinen Zustand, es gibt also
    /// nichts zu schützen.
    nonisolated init() {}

    func canHandle(url: URL, kind: MediaMetadata.Kind) -> Bool {
        kind == .image
    }

    func loadMetadata(url: URL, base: MediaMetadata) async throws -> MediaMetadata {
        try Task.checkCancellation()
        let (info, camera) = try await BlockingWork.runThrowing {
            try ImageMetadataProvider.readImageInfo(url)
        }
        try Task.checkCancellation()

        var result = base
        result.image = info
        result.camera = camera
        return result
    }

    /// ⚠️ `nonisolated` (2026-10-02): Die Funktion wird aus einem
    /// `Task.detached` gerufen – also ausdrücklich abseits des MainActors. Als
    /// MainActor-isolierte Methode (Default-Isolation des Projekts) war das
    /// ein Widerspruch in sich: Sie hat keinen Zustand, sie liest nur den
    /// Datei-Header.
    nonisolated private static func readImageInfo(
        _ url: URL
    ) throws -> (MediaMetadata.ImageInfo, MediaMetadata.CameraInfo?) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary

        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, options),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
            let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            throw UnreadableImageError()
        }

        let orientation = properties[kCGImagePropertyOrientation] as? Int
        // EXIF 5…8 = um 90° gedreht -> Anzeigegröße vertauscht.
        let isQuarterTurned = (orientation ?? 1) >= 5 && (orientation ?? 1) <= 8

        var info = MediaMetadata.ImageInfo(
            width: isQuarterTurned ? pixelHeight : pixelWidth,
            height: isQuarterTurned ? pixelWidth : pixelHeight
        )
        info.orientation = orientation
        info.dpi = properties[kCGImagePropertyDPIWidth] as? Double
        info.colorProfile = properties[kCGImagePropertyProfileName] as? String
        info.bitDepth = properties[kCGImagePropertyDepth] as? Int
        info.hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool
        info.frameCount = CGImageSourceGetCount(source)
        return (info, readCamera(properties))
    }

    // MARK: - Kamera-Tags (EXIF / TIFF)

    /// `nil`, wenn kein einziges Kamera-Feld vorhanden ist (Screenshots,
    /// Grafiken, exportierte PNGs …) – die Sektion erscheint dann nicht.
    private static func readCamera(_ properties: [CFString: Any]) -> MediaMetadata.CameraInfo? {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]

        func text(_ value: Any?) -> String? {
            guard let raw = value as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func number(_ value: Any?) -> Double? {
            (value as? NSNumber)?.doubleValue
        }

        var camera = MediaMetadata.CameraInfo()
        camera.make = text(tiff?[kCGImagePropertyTIFFMake])
        camera.model = text(tiff?[kCGImagePropertyTIFFModel])
        camera.lens = text(exif?[kCGImagePropertyExifLensModel])
        // ISO steht als Array (`ISOSpeedRatings`), meist mit einem Eintrag.
        camera.iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
        camera.aperture = number(exif?[kCGImagePropertyExifFNumber])
        camera.shutterSeconds = number(exif?[kCGImagePropertyExifExposureTime])
        camera.focalLengthMM = number(exif?[kCGImagePropertyExifFocalLength])
        camera.captureDate = exifDate(exif?[kCGImagePropertyExifDateTimeOriginal])

        let hasAnything = camera.make != nil || camera.model != nil || camera.lens != nil
            || camera.iso != nil || camera.aperture != nil || camera.shutterSeconds != nil
            || camera.focalLengthMM != nil || camera.captureDate != nil
        return hasAnything ? camera : nil
    }

    /// EXIF-Datum ("2024:05:01 12:30:00") ohne Zeitzone. Es wird in der
    /// lokalen Zeitzone gelesen, damit die Uhrzeit genau so angezeigt wird,
    /// wie sie in der Datei steht (Wandzeit der Aufnahme).
    private static func exifDate(_ value: Any?) -> Date? {
        guard let raw = value as? String else { return nil }
        // Lokal erzeugt statt als `static let`: `DateFormatter` ist nicht
        // `Sendable`, und der Aufruf passiert selten (einmal je Datei).
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: raw)
    }
}
