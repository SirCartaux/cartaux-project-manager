import AppKit
import UniformTypeIdentifiers

extension ImageEditorSession {
    func importImagesWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Bilder als Ebenen hinzufügen"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        Task { await importImages(from: panel.urls) }
    }

    /// Eingebettete Daten halten die neue Ebene auch nach Verschieben oder
    /// Löschen der Quelldatei weiter verfügbar.
    func importImages(from urls: [URL]) async {
        guard !isBusy else { return }
        isBusy = true
        busyMessage = "Bilder werden eingefügt …"
        defer { isBusy = false; busyMessage = nil }

        var imported: Set<UUID> = []
        var failed: [String] = []
        flushPendingTextEdit()
        for url in urls {
            let decoded = await BlockingWork.run { () -> (CGImage, Data)? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let image = ImageEditorImageStore.decode(url: url),
                      let data = ImageEditorExporter.data(from: image, format: .png) else { return nil }
                return (image, data)
            }
            guard !Task.isCancelled else { break }
            guard let (image, data) = decoded else {
                failed.append(url.lastPathComponent)
                continue
            }
            addImageLayer(image: image, source: .embedded(pngData: data), record: false)
            if let id = selectedLayer?.id {
                if var layer = document.layer(withID: id) {
                    layer.name = url.deletingPathExtension().lastPathComponent
                    document.update(layer)
                }
                imported.insert(id)
            }
        }
        if !imported.isEmpty {
            endMutation(name: "Bilder hinzufügen")
            selectedLayerIDs = imported
            statusMessage = "\(imported.count) Bild(er) als Ebenen hinzugefügt"
        }
        if !failed.isEmpty { errorMessage = "Diese Bilder konnten nicht geöffnet werden: " + failed.joined(separator: ", ") }
    }

    func pasteImage() {
        guard !isBusy else { return }
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            Task { await importImages(from: urls) }
            return
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = ImageEditorExporter.data(from: cgImage, format: .png) else {
            statusMessage = "Kein Bild in der Zwischenablage."
            return
        }
        addImageLayer(image: cgImage, source: .embedded(pngData: data))
        statusMessage = "Bild aus der Zwischenablage eingefügt"
    }
}
