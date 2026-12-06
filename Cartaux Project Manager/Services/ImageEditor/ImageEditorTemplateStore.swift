//
//  ImageEditorTemplateStore.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Vorlagenablage.
//
//  ⚠️ WOMGESETZT DAS GANZE FEATURE EIGENTLICH GEHT:
//  Ein Overlay (Bauchbinde, Ecken-Logo, Zitatkarte) wird EINMAL gebaut und
//  danach viele Male gebraucht – nur mit anderem Text und anderem Bild.
//  Deshalb wird nicht das fertige PNG abgelegt, sondern das DOKUMENT mit
//  seinen Ebenen. Beim nächsten Einsatz werden Text und Bild getauscht, und
//  alles andere (Formen, Effekte, Positionen) bleibt, wie es war.
//
//  ⚠️ WARUM VORLAGEN EINGEBETTETE BILDER BEKOMMEN:
//  Beim Speichern einer Vorlage werden Verweise auf Projektdateien in
//  eingebettete Daten umgewandelt (siehe `makeSelfContained`). Eine Vorlage,
//  die auf „logo.png im Projekt Müller" zeigt, wäre beim nächsten Einsatz
//  wertlos – das Projekt ist dann vielleicht längst abgeschlossen. Eine
//  Vorlage muss für sich allein funktionieren.
//
//  Ablage: `~/Documents/CartauxDatabase/imageTemplates/<Kennung>.json` –
//  derselbe Ordner, in dem die App auch die Kundendaten und die
//  Rechnungseinstellungen führt, damit ein Umzug der Daten alles mitnimmt.
//

import Foundation
import Observation

nonisolated struct ImageEditorTemplate: Identifiable, Codable, Hashable, Sendable {

    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    /// Für die Listenansicht: Maße und Umfang, ohne das Dokument zu laden.
    var canvasWidth: Int
    var canvasHeight: Int
    var layerCount: Int
    var placeholderCount: Int
    /// Kleines Vorschaubild (PNG). Bewusst IM Dokument und nicht als eigene
    /// Datei: So besteht eine Vorlage aus genau einer Datei, die man auch
    /// von Hand weitergeben kann.
    var thumbnailPNG: Data?
    var document: ImageEditorDocument

    var sizeLabel: String {
        "\(canvasWidth) × \(canvasHeight)"
    }
}

@Observable
@MainActor
final class ImageEditorTemplateStore {

    private(set) var templates: [ImageEditorTemplate] = []
    /// Meldung für die Oberfläche (Speichern fehlgeschlagen usw.).
    var lastError: String?

    private let fileManager = FileManager.default
    private let storageFolder: URL?

    private var folderURL: URL {
        storageFolder ?? AppStorageLocations.databaseRootURL
            .appendingPathComponent("imageTemplates", isDirectory: true)
    }

    init(folderURL: URL? = nil) {
        storageFolder = folderURL
        load()
    }

    // MARK: - Laden

    func load() {
        do {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        } catch {
            lastError = "Vorlagenordner nicht anlegbar: \(error.localizedDescription)"
            return
        }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil
        ) else { return }

        var loaded: [ImageEditorTemplate] = []
        for url in entries where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url),
                  let template = try? JSONDecoder().decode(ImageEditorTemplate.self, from: data) else {
                continue
            }
            loaded.append(template)
        }
        // Neueste zuerst – man greift meistens auf die letzte zurück.
        templates = loaded.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    func template(withID id: UUID) -> ImageEditorTemplate? {
        templates.first { $0.id == id }
    }

    // MARK: - Speichern

    /// Legt eine Vorlage an oder ersetzt sie (gleiche Kennung).
    ///
    /// `embedImage` wandelt einen Bildverweis in PNG-Daten um – die Vorlage
    /// bleibt dadurch eigenständig (siehe Dateikopf). Liefert die Funktion
    /// `nil`, bleibt der Verweis unverändert bestehen; das ist besser als
    /// die Ebene zu verlieren.
    @discardableResult
    func save(
        id: UUID?,
        name: String,
        document: ImageEditorDocument,
        thumbnailPNG: Data?,
        embedImage: (ImageEditorImageSource) -> Data?
    ) async -> ImageEditorTemplate? {
        let prepared = Self.makeSelfContained(document: document, embedImage: embedImage)

        var template = ImageEditorTemplate(
            id: id ?? UUID(),
            name: name,
            canvasWidth: prepared.pixelWidth,
            canvasHeight: prepared.pixelHeight,
            layerCount: prepared.layers.count,
            placeholderCount: prepared.placeholderLayers.count,
            thumbnailPNG: thumbnailPNG,
            document: prepared
        )

        if let existing = templates.first(where: { $0.id == template.id }) {
            template.createdAt = existing.createdAt
            template.modifiedAt = Date()
        }

        let url = folderURL.appendingPathComponent("\(template.id.uuidString).json")
        do {
            let snapshot = template
            try await BlockingWork.runThrowing {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.withoutEscapingSlashes]
                let data = try encoder.encode(snapshot)
                try data.write(to: url, options: .atomic)
            }
        } catch {
            lastError = "Vorlage konnte nicht gespeichert werden: \(error.localizedDescription)"
            return nil
        }

        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        templates.sort { $0.modifiedAt > $1.modifiedAt }
        lastError = nil
        return template
    }

    func delete(id: UUID) {
        let url = folderURL.appendingPathComponent("\(id.uuidString).json")
        try? fileManager.removeItem(at: url)
        templates.removeAll { $0.id == id }
    }

    func rename(id: UUID, to newName: String) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        templates[index].name = newName
        templates[index].modifiedAt = Date()
        let template = templates[index]
        let url = folderURL.appendingPathComponent("\(template.id.uuidString).json")
        if let data = try? JSONEncoder().encode(template) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Eigenständig machen

    /// Wandelt alle Dateiverweise in eingebettete Daten um.
    static func makeSelfContained(
        document: ImageEditorDocument,
        embedImage: (ImageEditorImageSource) -> Data?
    ) -> ImageEditorDocument {
        var copy = document
        for index in copy.layers.indices {
            guard case .image(var content) = copy.layers[index].content else { continue }
            switch content.source {
            case .embedded:
                break
            case .projectFile, .externalFile:
                if let data = embedImage(content.source) {
                    content.source = .embedded(pngData: data)
                }
            }
            copy.layers[index].content = .image(content)
        }
        return copy
    }
}
