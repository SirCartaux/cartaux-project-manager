import AppKit
import UniformTypeIdentifiers

/// A small, eagerly rendered preview stays attached to the pointer regardless
/// of the source row's width, hover scale or layout during a native drag.
enum NativeDragPresentation {
    private static let size = NSSize(width: 48, height: 48)
    // Keep the most recently used file types resident so an active drag never
    // has to redraw an icon after an opportunistic cache eviction.
    private static var icons: [String: NSImage] = [:]
    private static var iconOrder: [String] = []
    private static let iconLimit = 64

    static func frame(at pointer: NSPoint, index: Int = 0) -> NSRect {
        let offset = CGFloat(min(max(index, 0), 2)) * 4
        return NSRect(x: pointer.x - size.width / 2 + offset,
                      y: pointer.y - size.height / 2 + offset,
                      width: size.width, height: size.height)
    }

    static func item(for url: URL, at pointer: NSPoint, index: Int = 0,
                     assetReference: DraggedAssetReference? = nil) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: NativeDragPayload.item(for: url, assetReference: assetReference))
        item.setDraggingFrame(frame(at: pointer, index: index), contents: icon(for: url))
        return item
    }

    static func configure(_ session: NSDraggingSession) {
        session.draggingFormation = .none
        session.draggingLeaderIndex = 0
        // Some external destinations import successfully but report no native
        // operation. Do not then animate the icon back across the screen.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    static func icon(for url: URL) -> NSImage {
        let key = url.isFileURL ? url.pathExtension.lowercased() : "__link__"
        if let cached = icons[key] {
            iconOrder.removeAll { $0 == key }
            iconOrder.append(key)
            return cached
        }
        let source: NSImage
        if url.isFileURL {
            source = NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
        } else {
            source = NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage()
        }
        // Rasterize once. Never resize a shared NSWorkspace image or ask the
        // destination to render a large/vector icon while tracking the pointer.
        let image = NSImage(size: size)
        image.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: size), from: .zero,
                    operation: .sourceOver, fraction: 1)
        image.unlockFocus()
        if iconOrder.count >= iconLimit {
            icons.removeValue(forKey: iconOrder.removeFirst())
        }
        icons[key] = image
        iconOrder.append(key)
        return image
    }
}
