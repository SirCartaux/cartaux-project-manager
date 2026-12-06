import Foundation
import CoreGraphics

/// Owns all mutable rendering caches on a serial executor away from the UI.
actor ImageEditorPreviewRenderer {
    struct LiveMask: Sendable {
        let layerID: UUID
        let data: Data
        let alpha: [UInt8]
        let size: CGSize
    }
    private struct CachedArtwork {
        let layer: ImageEditorLayer
        let scale: CGFloat
        let sourceImage: CGImage?
        let image: CGImage
        var bytes: Int { image.bytesPerRow * image.height }
    }
    private var artworkCache: [UUID: CachedArtwork] = [:]
    private var decodedImages: [ImageEditorImageSource: CGImage] = [:]
    private var decodedMasks: [Data: CGImage] = [:]
    private var artworkBytes = 0
    private let artworkBudget = 64 * 1024 * 1024
    private(set) var artworkRenderCount = 0

    func render(document: ImageEditorDocument, images: [ImageEditorImageSource: CGImage],
                projectFolder: URL?, accessURL: URL?, liveMask: LiveMask? = nil, scale requestedScale: CGFloat? = nil) -> CGImage? {
        let access = accessURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { accessURL?.stopAccessingSecurityScopedResource() } }
        let scale = requestedScale ?? ImageEditorRenderEngine.previewScale(for: document.canvasSize)
        var activeImages: [ImageEditorImageSource: CGImage] = [:]
        var activeMasks: [Data: CGImage] = [:]
        for layer in document.layers where layer.isVisible {
            guard case .image(let content) = layer.content else { continue }
            let source = content.source
            if let image = images[source] ?? decodedImages[source] {
                activeImages[source] = image
            } else {
                switch source {
                case .embedded(let data): activeImages[source] = ImageEditorImageStore.decode(data: data)
                case .projectFile(let name):
                    if let folder = projectFolder {
                        activeImages[source] = ImageEditorImageStore.decode(url: folder.appendingPathComponent(name))
                    }
                case .externalFile(let path, _):
                    activeImages[source] = ImageEditorImageStore.decode(url: URL(fileURLWithPath: path))
                }
            }
            if let data = content.cutoutMask {
                activeMasks[data] = decodedMasks[data] ?? ImageEditorRenderEngine.decodeMask(data)
            }
        }
        // Retain only sources used by the current document, including after undo/template changes.
        decodedImages = activeImages
        decodedMasks = activeMasks
        if let liveMask {
            activeMasks[liveMask.data] = ImageEditorMaskUtilities.makeImage(alpha: liveMask.alpha, size: liveMask.size)
        }
        let resolver = ImageEditorRenderResolver.preloaded(images: activeImages, masks: activeMasks)
        let ids = Set(document.layers.map(\.id))
        artworkCache = artworkCache.filter { ids.contains($0.key) }
        artworkBytes = artworkCache.values.reduce(0) { $0 + $1.bytes }
        return ImageEditorRenderEngine.render(document: document, scale: scale, resolver: resolver) { layer in
            var sourceImage: CGImage?
            if case .image(let content) = layer.content { sourceImage = activeImages[content.source] }
            if layer.id != liveMask?.layerID, let cached = self.artworkCache[layer.id],
               cached.layer.content == layer.content, cached.layer.size == layer.size,
               cached.layer.effects == layer.effects, cached.scale == scale,
               cached.sourceImage === sourceImage {
                return cached.image
            }
            self.artworkRenderCount += 1
            guard let image = ImageEditorRenderEngine.renderLayerArtwork(layer: layer, scale: scale, resolver: resolver) else { return nil }
            if let previous = self.artworkCache.removeValue(forKey: layer.id) { self.artworkBytes -= previous.bytes }
            // Live brush strokes must never reuse a baked image from a previous stamp.
            if layer.id != liveMask?.layerID {
                let entry = CachedArtwork(layer: layer, scale: scale, sourceImage: sourceImage, image: image)
                if entry.bytes <= self.artworkBudget {
                    if self.artworkBytes + entry.bytes > self.artworkBudget {
                        self.artworkCache.removeAll(keepingCapacity: true)
                        self.artworkBytes = 0
                    }
                    self.artworkCache[layer.id] = entry
                    self.artworkBytes += entry.bytes
                }
            }
            return image
        }
    }
}
