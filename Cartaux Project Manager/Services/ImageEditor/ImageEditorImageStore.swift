//
//  ImageEditorImageStore.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Lädt und hält die Bilder einer Editor-Sitzung.
//
//  ⚠️ WARUM ZWISCHENGESPEICHERT WIRD:
//  Der Zeichenkern läuft bei JEDEM Tastendruck und JEDER Mausbewegung, die
//  das Dokument verändert. Ein Bild dabei jedes Mal von der Platte zu
//  dekodieren, würde das Ziehen einer Ebene sichtbar ruckeln lassen – eine
//  40-Megapixel-Datei braucht dafür einige hundert Millisekunden. Deshalb
//  wird einmal dekodiert und danach nur noch verwiesen.
//
//  ⚠️ WARUM DIE ARBEITSKOPIE VERKLEINERT WERDEN DARF:
//  Für ein Overlay in Projektgröße ist alles über 6000 Punkten Kantenlänge
//  verschenkter Arbeitsspeicher (ein 120-Megapixel-Bild belegt 480 MB). Das
//  Verkleinern passiert beim DEKODIEREN (ImageIO rechnet dabei herunter,
//  statt erst voll zu laden und dann zu skalieren) – das ist um ein
//  Vielfaches schneller und schont den Speicher.
//

import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Observation

@Observable
@MainActor
final class ImageEditorImageStore {

    /// Was ImageIO beim Dekodieren als Arbeitskopie zulässt. Wird bewusst
    /// großzügig gewählt: Ein Overlay wird am Ende in Projekt-/Videoauflösung
    /// gebraucht, alles darüber ist für diesen Zweck ohne Nutzen.
    nonisolated static let maxWorkingPixelSize = 6000

    private var images: [ImageEditorImageSource: CGImage] = [:]
    private var masks: [Data: CGImage] = [:]
    private var undecodable: Set<ImageEditorImageSource> = []

    /// Ein Fehlschlag, den die Oberfläche melden soll (z. B. „Datei nicht
    /// lesbar"). Bewusst hier und nicht als `throws` durch die Ansichten:
    /// Der Zeichenkern kann mit `nil` umgehen, die Meldung ist reine
    /// Rückmeldung.
    private(set) var loadFailure: String?

    // MARK: - Bilder

    /// Das dekodierte Bild zu einer Quelle – aus dem Zwischenspeicher oder
    /// frisch von der Platte. `projectFolder` ist der Ordner, in dem
    /// relative Dateinamen liegen (siehe `ImageEditorImageSource.projectFile`).
    func image(for source: ImageEditorImageSource, projectFolder: URL?) -> CGImage? {
        if let cached = images[source] { return cached }
        guard !undecodable.contains(source) else { return nil }

        guard let url = url(for: source, projectFolder: projectFolder) else {
            if case .embedded(let data) = source {
                // Eingebettete Daten kommen ohne Datei aus.
                if let decoded = Self.decode(data: data) {
                    images[source] = decoded
                    return decoded
                }
            }
            undecodable.insert(source)
            loadFailure = "Das Bild „\(source.displayName)“ konnte nicht geladen werden."
            return nil
        }

        guard let decoded = Self.decode(url: url) else {
            undecodable.insert(source)
            loadFailure = "Das Bild „\(source.displayName)“ konnte nicht gelesen werden."
            return nil
        }
        images[source] = decoded
        return decoded
    }

    func loadImage(for source: ImageEditorImageSource, projectFolder: URL?, accessURL: URL?) async -> CGImage? {
        if let image = images[source] { return image }
        let fileURL = url(for: source, projectFolder: projectFolder)
        let image = await BlockingWork.run {
            let access = accessURL?.startAccessingSecurityScopedResource() ?? false
            defer { if access { accessURL?.stopAccessingSecurityScopedResource() } }
            if let fileURL { return Self.decode(url: fileURL) }
            if case .embedded(let data) = source { return Self.decode(data: data) }
            return nil
        }
        guard !Task.isCancelled else { return nil }
        if let image { store(image, for: source) }
        return image
    }

    /// Trägt ein bereits dekodiertes Bild ein – für den Fall, dass es beim
    /// Öffnen des Fensters schon vorliegt (dann wird es nicht doppelt
    /// dekodiert) und für das Austauschen eines Bildplatzes.
    func store(_ image: CGImage, for source: ImageEditorImageSource) {
        images[source] = image
        undecodable.remove(source)
    }

    func forget(_ source: ImageEditorImageSource) {
        images.removeValue(forKey: source)
        undecodable.remove(source)
    }

    // MARK: - Masken

    func mask(for data: Data) -> CGImage? {
        let key = ImageEditorRenderResolver.fingerprint(of: data)
        if let cached = masks[key] { return cached }
        guard let decoded = ImageEditorRenderEngine.decodeMask(data) else { return nil }
        masks[key] = decoded
        return decoded
    }

    func store(mask data: Data, as image: CGImage) {
        masks[ImageEditorRenderResolver.fingerprint(of: data)] = image
    }

    // MARK: - Auflöser für den Zeichenkern

    func resolver(projectFolder: URL?) -> ImageEditorRenderResolver {
        // ⚠️ Die beiden Funktionen greifen unmittelbar auf die
        // Zwischenspeicher zu, statt die Methoden oben aufzurufen: Der
        // Zeichenkern läuft ausschließlich im Hauptablauf (siehe
        // `ImageEditorSession`), ein Sprung über die Aktor-Grenze wäre hier
        // reine Zeremonie. Wer das Zeichnen je in den Hintergrund verlegt,
        // muss stattdessen `preloadedResolver(for:projectFolder:)` benutzen.
        ImageEditorRenderResolver(
            image: { [self] source in
                if let cached = images[source] { return cached }
                return image(for: source, projectFolder: projectFolder)
            },
            mask: { [self] data in
                let key = ImageEditorRenderResolver.fingerprint(of: data)
                if let cached = masks[key] { return cached }
                guard let decoded = ImageEditorRenderEngine.decodeMask(data) else { return nil }
                masks[key] = decoded
                return decoded
            }
        )
    }

    /// Ein Auflöser, der ALLE vorkommenden Bilder und Masken vorab einlädt.
    /// Damit läuft das Zeichnen für Export und Speichern ohne Dateizugriff –
    /// das ist die Voraussetzung dafür, dass es in den Hintergrund wandern
    /// darf (siehe `ImageEditorSession.export`).
    func preloadedResolver(for document: ImageEditorDocument, projectFolder: URL?) -> ImageEditorRenderResolver {
        var imageTable: [ImageEditorImageSource: CGImage] = [:]
        var maskTable: [Data: CGImage] = [:]

        for layer in document.layers {
            guard case .image(let content) = layer.content else { continue }
            if let image = image(for: content.source, projectFolder: projectFolder) {
                imageTable[content.source] = image
            }
            for data in [content.cutoutMask].compactMap({ $0 }) {
                if let mask = mask(for: data) {
                    maskTable[ImageEditorRenderResolver.fingerprint(of: data)] = mask
                }
            }
        }

        return .preloaded(images: imageTable, masks: maskTable)
    }

    /// Copy-on-write snapshot; reading it never decodes or accesses the disk.
    func cachedImages() -> [ImageEditorImageSource: CGImage] { images }

    // MARK: - Wege zur Datei

    func url(for source: ImageEditorImageSource, projectFolder: URL?) -> URL? {
        switch source {
        case .projectFile(let fileName):
            guard let projectFolder else { return nil }
            return projectFolder.appendingPathComponent(fileName)
        case .externalFile(let path, _):
            return URL(fileURLWithPath: path)
        case .embedded:
            return nil
        }
    }

    // MARK: - Dekodieren

    /// Dekodiert eine Datei zu einer Arbeitskopie (siehe
    /// `maxWorkingPixelSize`).
    nonisolated static func decode(url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decode(source: source)
    }

    nonisolated static func decode(data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return decode(source: source)
    }

    private nonisolated static func decode(source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxWorkingPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return thumbnail
        }
        // Rückfall für Formate, aus denen ImageIO kein Vorschaubild bauen
        // kann (einige RAW-Varianten) – dann eben das volle Bild.
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
