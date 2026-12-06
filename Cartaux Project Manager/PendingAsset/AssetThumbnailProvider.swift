//
//  AssetThumbnailProvider.swift
//  Cartaux Project Manager
//


import Foundation
import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Bounded, shared preview decoding. Disk reads never block the cache actor.
actor AssetThumbnailProvider {
    static let shared = AssetThumbnailProvider()
    typealias Loader = @Sendable (URL, CGFloat) async -> NSImage?

    private let cache = NSCache<NSString, NSImage>()
    private let work = CoalescingWorkPool<String, NSImage?>(limit: 3)
    private let loader: Loader?

    init(loader: Loader? = nil) {
        self.loader = loader
        cache.countLimit = 300
        cache.totalCostLimit = 128 * 1024 * 1024
    }

    func thumbnail(for url: URL, maxPixelSize: CGFloat = 240) async -> NSImage? {
        guard maxPixelSize.isFinite, maxPixelSize > 0, !Task.isCancelled else { return nil }
        let size = ceil(maxPixelSize)
        let key = "\(url.absoluteString)|\(size)"
        return try? await work.value(for: key) {
            await self.loadAndCache(url, size: size)
        }
    }

    private func loadAndCache(_ url: URL, size: CGFloat) async -> NSImage? {
        let (overallFolder, mediaFolder) = await MainActor.run {
            (BookmarkService.shared.overallFolderURL, BookmarkService.shared.mediaFolderURL)
        }
        let grantedOverall = overallFolder?.startAccessingSecurityScopedResource() ?? false
        let grantedMedia = mediaFolder?.startAccessingSecurityScopedResource() ?? false
        defer {
            if grantedOverall { overallFolder?.stopAccessingSecurityScopedResource() }
            if grantedMedia { mediaFolder?.stopAccessingSecurityScopedResource() }
        }
        guard !Task.isCancelled else { return nil }
        let fingerprint = await BlockingWork.run { Self.fingerprint(for: url) }
        guard !Task.isCancelled else { return nil }
        // A small toss-animation thumbnail must not satisfy a large media tile.
        let key = fingerprint.map { "\($0)|\(size)" as NSString }
        if let key, let image = cache.object(forKey: key) { return image }

        let image: NSImage?
        if let loader {
            image = await loader(url, size)
        } else {
            image = await Self.render(url, size: size)
        }
        guard !Task.isCancelled else { return nil }
        if let key, let image {
            cache.setObject(image, forKey: key, cost: Self.byteCost(of: image))
        }
        return image
    }

    private nonisolated static func render(_ url: URL, size: CGFloat) async -> NSImage? {
        if isVideo(url), let image = await videoFrame(for: url, maxPixelSize: size) {
            return image
        }
        guard !Task.isCancelled else { return nil }
        if isImage(url), let image = await BlockingWork.run({ imageThumbnail(for: url, maxPixelSize: size) }) {
            return image
        }
        guard !Task.isCancelled else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url,
            size: CGSize(width: size, height: size), scale: 2, representationTypes: .thumbnail)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            do {
                return try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            } catch { return nil }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
    }

    // MARK: - Standbild für Videodateien (eigener Prozess statt QuickLook-XPC)

    /// Ist `url` eine Videodatei? Bewusst über `UTType` (Typ-Konformität)
    /// statt über eine Endungsliste – so zählen auch exotische Container
    /// (.mts, .webm, .mkv …) mit, solange macOS sie als Film kennt.
    private nonisolated static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    /// Ist `url` eine Bilddatei? Wie `isVideo` über `UTType` statt über eine
    /// Endungsliste.
    private nonisolated static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .image)
    }

    /// Vorschaubild für eine Bilddatei – rein im eigenen Prozess über
    /// ImageIO. `kCGImageSourceThumbnailMaxPixelSize` lässt ImageIO das Bild
    /// beim Dekodieren gleich verkleinern (statt es erst in voller Größe in
    /// den Speicher zu holen und dann zu skalieren) – bei einem 50-Megapixel-
    /// Foto ist das der Unterschied zwischen „sofort" und „spürbar".
    private nonisolated static func imageThumbnail(for url: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            // EXIF-Orientierung anwenden – sonst liegen Hochkant-Fotos quer.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize * 2
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// Erzeugt ein Standbild aus einer Videodatei. Läuft vollständig im
    /// eigenen Prozess – deshalb gilt hier der oben geöffnete
    /// Security-Scope, anders als beim QuickLook-XPC-Dienst.
    private nonisolated static func videoFrame(for url: URL, maxPixelSize: CGFloat) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        // Handy-Videos sind oft hochkant/rotiert aufgenommen – ohne das
        // sähen die Kacheln quer liegend aus.
        generator.appliesPreferredTrackTransform = true
        // Deckel gegen sehr hochauflösendes Material: Wir brauchen nur ein
        // Kachelbild, kein 4K-Standbild.
        generator.maximumSize = CGSize(width: maxPixelSize * 2, height: maxPixelSize * 2)
        // Große Toleranz: Wir wollen irgendein aussagekräftiges Bild, nicht
        // das Bild zu einer exakten Zeit. Das erlaubt AVFoundation, den
        // nächstgelegenen Keyframe zu nehmen – um Größenordnungen schneller
        // als ein exaktes Dekodieren.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity

        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            guard !Task.isCancelled else { return nil }
            let seconds = duration.isFinite && duration > 3 ? min(2.0, duration * 0.1) : 0
            do {
                let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
                return NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
            } catch { return nil }
        } onCancel: {
            asset.cancelLoading()
            generator.cancelAllCGImageGeneration()
        }
    }

    /// NEU: Eindeutiger Cache-Schlüssel aus Pfad + letztem Änderungsdatum +
    /// Dateigröße. `nil`, falls die Datei gerade nicht (mehr) lesbar ist –
    /// in diesem Fall wird schlicht nicht gecached, statt mit einem
    /// unsicheren/instabilen Schlüssel ein potenziell falsches Thumbnail
    /// zwischenzuspeichern.
    private nonisolated static func fingerprint(for url: URL) -> String? {
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        guard let values = try? freshURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return nil
        }
        let modificationTimestamp = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = values.fileSize ?? 0
        return "\(url.path)#\(modificationTimestamp)#\(size)"
    }

    /// NEU: Ungefähre Größe der dekodierten Bitmap in Bytes – wird als
    /// `cost` an den `NSCache` durchgereicht, damit dessen
    /// `totalCostLimit` (siehe `init`) überhaupt greifen kann.
    private nonisolated static func byteCost(of image: NSImage) -> Int {
        guard let rep = image.representations.first as? NSBitmapImageRep else {
            return max(1, Int(image.size.width * image.size.height * 4))
        }
        return rep.bytesPerRow * rep.pixelsHigh
    }

}
