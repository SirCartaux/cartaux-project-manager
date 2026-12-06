//
//  ImageEditorSession+Files.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Öffnen, Speichern, Exportieren, Vorlagen.
//

import Foundation
import CoreGraphics
import AppKit
import UniformTypeIdentifiers

extension ImageEditorSession {

    // MARK: - Öffnen

    /// Baut das Dokument aus dem, was beim Öffnen des Fensters mitgegeben
    /// wurde.
    func load() async {
        guard !hasLoaded, !isBusy else { return }
        isBusy = true
        busyMessage = "Bild wird geöffnet …"
        defer { isBusy = false; busyMessage = nil }

        // Projektordner bestimmen – er ist die Grundlage für das Auflösen von
        // Dateinamen UND für das Zurückschreiben des Ergebnisses.
        if let clientName = launch.clientName, let projectName = launch.projectName {
            projectFolder = FileSystemService.shared.projectFolderURL(
                clientName: clientName,
                projectName: projectName
            )
        }

        switch launch.origin {
        case .empty:
            let width = launch.initialWidth ?? Int(ImageEditorDocument.defaultCanvasSize.width)
            let height = launch.initialHeight ?? Int(ImageEditorDocument.defaultCanvasSize.height)
            document = ImageEditorDocument(canvasSize: CGSize(width: width, height: height))
            document.title = launch.title ?? "Neues Bild"
            if launch.title == nil {
                // Ein sinnvoller Vorschlag für den Dateinamen – sonst steht
                // beim Speichern ein leeres Feld im Dialog.
                document.title = "Bild \(Self.timestampForFileName())"
            }

        case .projectAsset:
            guard let fileName = launch.fileName else { return }
            let source = ImageEditorImageSource.projectFile(fileName: fileName)
            guard let image = await imageStore.loadImage(for: source, projectFolder: projectFolder, accessURL: BookmarkService.shared.overallFolderURL) else {
                errorMessage = "Das Bild „\(fileName)“ konnte nicht geöffnet werden."
                return
            }
            buildFromImage(image, source: source, name: fileName)

        case .externalFile:
            guard let path = launch.externalPath else { return }
            let source = ImageEditorImageSource.externalFile(
                path: path,
                bookmark: launch.externalBookmark
            )
            guard let image = await imageStore.loadImage(for: source, projectFolder: projectFolder, accessURL: BookmarkService.shared.overallFolderURL) else {
                errorMessage = "Das Bild „\((path as NSString).lastPathComponent)“ konnte nicht geöffnet werden."
                return
            }
            buildFromImage(image, source: source, name: (path as NSString).lastPathComponent)

        case .template:
            guard let id = launch.templateID, let template = templateStore.template(withID: id) else {
                errorMessage = "Die Vorlage wurde nicht gefunden."
                return
            }
            document = template.document
            document.title = template.name

        case .templateFile:
            guard let path = launch.externalPath else { return }
            let loaded = await BlockingWork.run {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return ImageEditorTemplate?.none }
                return try? JSONDecoder().decode(ImageEditorTemplate.self, from: data)
            }
            guard let template = loaded else {
                errorMessage = "Die Vorlagendatei konnte nicht gelesen werden."
                return
            }
            document = template.document
            document.title = template.name
        }

        guard !Task.isCancelled else { return }
        hasLoaded = true
        selectedLayerIDs = document.layers.last.map { [$0.id] } ?? []
        history.reset(to: document)
        didAutoFit = false
        autoFitIfNeeded()
        renderNow()
    }

    /// Aus einem einzelnen Bild das Dokument bauen: Leinwand = Bildgröße,
    /// eine Bildebene, die die ganze Fläche einnimmt.
    private func buildFromImage(_ image: CGImage, source: ImageEditorImageSource, name: String) {
        imageStore.store(image, for: source)
        let pixelSize = CGSize(width: image.width, height: image.height)

        var content = ImageEditorImageContent(source: source, pixelSize: pixelSize)
        content.isReplaceable = true

        let layer = ImageEditorLayer(
            name: (name as NSString).deletingPathExtension,
            center: CGPoint(x: pixelSize.width / 2, y: pixelSize.height / 2),
            size: pixelSize,
            content: .image(content),
            role: .imageSlot
        )
        document = ImageEditorDocument(canvasSize: pixelSize, layers: [layer])
        document.title = (name as NSString).deletingPathExtension
    }

    private static func timestampForFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: Date())
    }

    // MARK: - Speichern (zurück ins Projekt)

    /// Der Name, unter dem gespeichert wird. Ist das Fenster aus einem
    /// bestehenden Bild hervorgegangen, ist das dessen Name – sonst der
    /// Titel des Dokuments.
    var saveTargetFileName: String {
        if let savedFileName { return savedFileName }
        if launch.origin == .projectAsset || launch.origin == .externalFile,
           let fileName = launch.fileName {
            return ImageEditorExporter.Format(fileExtension: (fileName as NSString).pathExtension) != nil
                ? fileName : (fileName as NSString).deletingPathExtension + ".png"
        }
        return "\(document.title).png"
    }

    /// Das Format, in dem gespeichert wird.
    ///
    /// ⚠️ Es hängt am QUELLFORMAT: Ein aus einer PNG entstandenes Bild wird
    /// wieder als PNG geschrieben. Das ist die Erwartung, die man beim
    /// Bearbeiten hat – hätte man plötzlich eine JPEG-Kopie daneben, wäre
    /// das eine unangenehme Überraschung.
    var saveFormat: ImageEditorExporter.Format {
        let pathExtension = (saveTargetFileName as NSString).pathExtension.lowercased()
        switch pathExtension {
        case "jpg", "jpeg": return .jpeg
        case "tif", "tiff": return .tiff
        default: return .png
        }
    }

    /// Das Bild zurück in den Projektordner schreiben.
    ///
    /// Gibt zurück, ob es geklappt hat – die Oberfläche zeigt danach den
    /// Hinweis aus `statusMessage` bzw. `errorMessage`.
    @discardableResult
    func saveToProject(overwriteSource: Bool? = nil) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyMessage = "Bild wird gespeichert …"
        defer { isBusy = false; busyMessage = nil }

        guard let clientID = launch.clientID,
              let projectID = launch.projectID,
              let projectManager else {
            errorMessage = "Dieses Bild gehört zu keinem Projekt. Benutze „Speichern unter …“, um es abzulegen."
            return false
        }

        guard let image = await renderFullResolutionAsync() else {
            errorMessage = "Das Bild konnte nicht gezeichnet werden."
            return false
        }

        flushPendingTextEdit()
        let needsTransparency = await BlockingWork.run { ImageEditorExporter.hasTransparency(image) }
        var wantedName = saveTargetFileName
        if needsTransparency, !saveFormat.supportsTransparency {
            // Ehrlich sein statt heimlich entwerten: JPEG kann keine
            // Transparenz, also wird eine PNG daneben gelegt und gesagt warum.
            wantedName = (wantedName as NSString).deletingPathExtension + ".png"
            statusMessage = "Für die Durchsichtigkeit wurde eine PNG angelegt."
        }

        let format: ImageEditorExporter.Format = {
            let pathExtension = (wantedName as NSString).pathExtension.lowercased()
            switch pathExtension {
            case "jpg", "jpeg": return .jpeg
            case "tif", "tiff": return .tiff
            default: return .png
            }
        }()

        guard let data = await BlockingWork.run({ ImageEditorExporter.data(from: image, format: format) }) else {
            errorMessage = "Das Bild konnte nicht als \(format.title) umgewandelt werden."
            return false
        }

        // Beim Bearbeiten eines bestehenden Bildes ist das Überschreiben die
        // Regel; beim angelegten Bild darf nichts ersetzt werden.
        let overwrite = overwriteSource ?? shouldOverwriteProjectFile(named: wantedName)

        let writtenName = await projectManager.writeImageEditorResult(
            data: data,
            fileName: wantedName,
            clientID: clientID,
            projectID: projectID,
            overwriteExisting: overwrite,
            insertAfterAssetID: overwrite ? nil : sourceAssetID(projectManager: projectManager, clientID: clientID, projectID: projectID, fileName: launch.fileName)
        )

        guard let writtenName else {
            errorMessage = "Die Datei konnte nicht in den Projektordner geschrieben werden."
            return false
        }

        // Das Fenster bearbeitet ab jetzt die geschriebene Datei – sonst
        // würde ein zweites Speichern eine weitere Kopie anlegen.
        savedFileName = writtenName
        statusMessage = "Gespeichert: \(writtenName)"
        return true
    }

    func shouldOverwriteProjectFile(named name: String) -> Bool {
        name == savedFileName || (launch.origin == .projectAsset && name == launch.fileName)
    }

    private func sourceAssetID(
        projectManager: ProjectManager,
        clientID: UUID,
        projectID: UUID,
        fileName: String?
    ) -> UUID? {
        guard let fileName,
              let assets = projectManager.assets(projectID: projectID, clientID: clientID) else { return nil }

        var stack = assets
        while let asset = stack.popLast() {
            if asset.type == .file, asset.pathOrURL == fileName { return asset.id }
            if let children = asset.children { stack.append(contentsOf: children) }
        }
        return nil
    }

    // MARK: - Exportieren

    /// Freies Speichern an einen beliebigen Ort. Wird auch dann angeboten,
    /// wenn das Bild zu keinem Projekt gehört.
    func exportWithPanel() {
        guard !isBusy else { return }
        Task { await exportWithPanelAsync() }
    }

    private func exportWithPanelAsync() async {
        guard !isBusy else { return }
        isBusy = true
        busyMessage = "Bild wird exportiert …"
        defer { isBusy = false; busyMessage = nil }


        let panel = NSSavePanel()
        panel.title = "Bild exportieren"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = exportDefaultFileName
        if let projectFolder {
            panel.directoryURL = projectFolder
        }
        panel.allowedContentTypes = ImageEditorExporter.Format.allCases.map { $0.utType }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let format = ImageEditorExporter.Format(fileExtension: url.pathExtension) else {
            errorMessage = "Bitte PNG, JPEG oder TIFF als Dateiformat wählen."
            return
        }
        guard let image = await renderFullResolutionAsync() else {
            errorMessage = "Das Bild konnte nicht gezeichnet werden."
            return
        }
        let hasTransparency = await BlockingWork.run { ImageEditorExporter.hasTransparency(image) }
        if format == .jpeg, hasTransparency {
            let alert = NSAlert()
            alert.messageText = "JPEG unterstützt keine Transparenz"
            alert.informativeText = "Transparente Bereiche werden weiß. Wähle PNG oder TIFF, wenn du die Durchsichtigkeit behalten möchtest."
            alert.addButton(withTitle: "Mit weißem Hintergrund exportieren")
            alert.addButton(withTitle: "Abbrechen")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        guard let data = await BlockingWork.run({ ImageEditorExporter.data(from: image, format: format) }) else {
            errorMessage = "Das Bild konnte nicht geschrieben werden."
            return
        }

        do {
            try await BlockingWork.runThrowing { try ImageEditorExporter.write(data, to: url) }
        } catch {
            errorMessage = "Schreiben fehlgeschlagen: \(error.localizedDescription)"
            return
        }

        // Liegt der Export im Projektordner, gehört er auch in die
        // Asset-Liste – sonst wäre die Datei im Programm unsichtbar.
        await registerExportedFileIfInProject(url: url)
        statusMessage = "Exportiert: \(url.lastPathComponent)"
    }

    private var exportDefaultFileName: String {
        let base = (saveTargetFileName as NSString).deletingPathExtension
        // Ein bearbeitetes Bild nicht unter demselben Namen exportieren –
        // die Vorlage wäre sonst mit einem Handgriff überschrieben.
        return launch.origin == .projectAsset || launch.origin == .externalFile
            ? "\(base) bearbeitet.png"
            : "\(document.title).png"
    }

    private func registerExportedFileIfInProject(url: URL) async {
        guard let projectFolder,
              let clientID = launch.clientID,
              let projectID = launch.projectID,
              let projectManager,
              url.deletingLastPathComponent().standardizedFileURL == projectFolder.standardizedFileURL else {
            return
        }
        // `data: nil` – die Datei liegt schon am Platz, es geht nur noch um
        // den Eintrag in der Asset-Liste. Ein Schreibvorgang mit leeren
        // Daten würde sie löschen.
        await projectManager.writeImageEditorResult(
            data: nil,
            fileName: url.lastPathComponent,
            clientID: clientID,
            projectID: projectID,
            overwriteExisting: true
        )
    }

    // MARK: - Vorlagen

    /// Das aktuelle Dokument als Vorlage ablegen – mit eingebetteten
    /// Bildern, damit sie für sich allein funktioniert.
    @discardableResult
    func saveAsTemplate(name: String) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        busyMessage = "Vorlage wird gespeichert …"
        defer { isBusy = false; busyMessage = nil }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Bitte einen Namen für die Vorlage angeben."
            return false
        }

        flushPendingTextEdit()
        scheduleRender()
        await waitForPreview()
        let preview = renderedImage
        let thumbnailPNG = await BlockingWork.run { () -> Data? in
            guard let preview, let thumbnail = ImageEditorExporter.thumbnail(from: preview, maxPixelSize: 360) else { return nil }
            return ImageEditorExporter.data(from: thumbnail, format: .png)
        }
        var embedded: [ImageEditorImageSource: Data] = [:]
        for layer in document.layers {
            guard case .image(let content) = layer.content else { continue }
            if case .embedded = content.source { continue }
            if embedded[content.source] != nil { continue }
            guard let image = await imageStore.loadImage(for: content.source, projectFolder: projectFolder,
                accessURL: BookmarkService.shared.overallFolderURL) else { continue }
            embedded[content.source] = await BlockingWork.run { ImageEditorExporter.data(from: image, format: .png) }
        }

        guard let template = await templateStore.save(
            id: templateStore.templates.first(where: { $0.name == trimmed })?.id,
            name: trimmed,
            document: document,
            thumbnailPNG: thumbnailPNG,
            embedImage: { embedded[$0] }
        ) else {
            errorMessage = templateStore.lastError ?? "Die Vorlage konnte nicht gespeichert werden."
            return false
        }

        statusMessage = "Vorlage „\(template.name)“ gespeichert"
        return true
    }

    /// Eine Vorlage laden. Der vorherige Entwurf bleibt per Rücknahme erreichbar.
    func applyTemplate(id: UUID) {
        guard let template = templateStore.template(withID: id) else { return }
        mutate(name: "Vorlage anwenden") { document in
            document = template.document
            document.title = template.name
        }
        textEditingLayerID = nil
        penDraft = nil
        selectedPenNodeID = nil
        selectedLayerIDs = document.layers.last.map { [$0.id] } ?? []
        discardLiveMask()
        pendingCropRect = nil
        renderNow()
        fitToViewport()
        statusMessage = "Vorlage „\(template.name)“ geladen – mit ⌘Z rückgängig"
    }

    /// Eine Vorlage auf eine ANDERE Leinwandgröße bringen (z. B. das
    /// 1920×1080-Overlay für Hochformat). Alle Ebenen werden mit skaliert.
    func rescaleDocument(to size: CGSize) {
        let old = document.canvasSize
        guard old.width > 1, old.height > 1 else { return }
        let factor = min(size.width / old.width, size.height / old.height)

        mutate(name: "Leinwandgröße ändern") { document in
            document.canvasSize = size
            for index in document.layers.indices {
                document.layers[index].center = CGPoint(
                    x: document.layers[index].center.x * factor + (size.width - old.width * factor) / 2,
                    y: document.layers[index].center.y * factor + (size.height - old.height * factor) / 2
                )
                document.layers[index].size = CGSize(
                    width: document.layers[index].size.width * factor,
                    height: document.layers[index].size.height * factor
                )
            }
        }
    }

    // MARK: - Bild austauschen (der Kern der Wiederverwendung)

    /// Ein neues Bild in eine bestehende Bildebene legen.
    ///
    /// ⚠️ Die EBENENGRÖSSE BLEIBT UNVERÄNDERT. Genau das ist der Sinn:
    /// Ein Platzhalterrahmen im Overlay bleibt, wo er ist, und die neuen
    /// Bilddaten passen sich hinein. Würde die Ebene auf die Maße des neuen
    /// Bildes springen, wäre die mühsam gebaute Gestaltung mit einem Klick
    /// zerstört.
    func replaceImage(layerID: UUID, with url: URL) {
        guard var layer = document.layer(withID: layerID), !layer.isLocked,
              case .image(var content) = layer.content else { return }
        guard let image = ImageEditorImageStore.decode(url: url) else {
            errorMessage = "Das Bild „\(url.lastPathComponent)“ konnte nicht gelesen werden."
            return
        }

        let bookmark = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let source = ImageEditorImageSource.externalFile(path: url.path, bookmark: bookmark)
        imageStore.store(image, for: source)

        content.source = source
        content.pixelSize = CGSize(width: image.width, height: image.height)
        // Eine Freistellung gehörte zum ALTEN Bild und wäre auf dem neuen
        // sinnlos.
        content.cutoutMask = nil
        layer.content = .image(content)

        discardLiveMask()
        mutate(name: "Bild austauschen") { document in
            document.update(layer)
        }
        statusMessage = "Bild ausgetauscht: \(url.lastPathComponent)"
    }

    /// Öffnet einen Dateiauswahl-Dialog für den Bildaustausch.
    func replaceImageWithPanel(layerID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Bild für die Ebene auswählen"
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        replaceImage(layerID: layerID, with: url)
    }

    // MARK: - Platzhalter

    /// Den Text eines Text-Platzhalters ändern. Bei einem automatischen
    /// Rahmen wächst er dabei mit – so bleibt nichts abgeschnitten, wenn aus
    /// „Name" ein längerer Name wird.
    func setPlaceholderText(layerID: UUID, text: String, record: Bool = true) {
        guard var layer = document.layer(withID: layerID), !layer.isLocked,
              case .text(var content) = layer.content else { return }

        content.text = text
        if content.isAutoSizedBox {
            let measured = ImageEditorContentRenderer.measureText(content)
            layer.size = CGSize(
                width: max(measured.width, content.fontSize * 0.8),
                height: max(measured.height, content.fontSize)
            )
        }
        layer.content = .text(content)

        mutate(name: "Platzhaltertext ändern", record: record) { document in
            document.update(layer)
        }
        // Beim Tippen im Platzhalter-Feld wird wie im Eigenschaftenbereich
        // EIN Rücknahmeschritt aus der ganzen Eingabe.
        if !record {
            scheduleHistoryCommit(name: "Platzhaltertext ändern")
        }
    }

    /// Den Text einer Textebene sofort auf die gemessene Größe bringen –
    /// nach dem Ändern von Schrift, Größe oder Laufweite.
    func refitTextBox(layerID: UUID, record: Bool = true) {
        guard var layer = document.layer(withID: layerID), !layer.isLocked,
              case .text(let content) = layer.content,
              content.isAutoSizedBox else { return }
        let measured = ImageEditorContentRenderer.measureText(content)
        layer.size = CGSize(
            width: max(measured.width, content.fontSize * 0.8),
            height: max(measured.height, content.fontSize)
        )
        mutate(name: "Textgröße anpassen", record: record) { document in
            document.update(layer)
        }
    }

    // MARK: - Leinwand-Vorschau (Fortschritt beim Zeichnen)
}
