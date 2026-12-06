import AppKit

/// Eager URL representations, with internal metadata on the same item.
/// A metadata-only extra item would look like a second, unreadable file
/// to destinations which validate every item in a dragging session.
enum NativeDragPayload {
    static func item(for url: URL, assetReference: DraggedAssetReference? = nil) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        let writer = url as NSURL
        for type in writer.writableTypes(for: .general) {
            if let value = writer.pasteboardPropertyList(forType: type) {
                if let string = value as? String {
                    item.setString(string, forType: type)
                } else if let data = value as? Data {
                    item.setData(data, forType: type)
                } else {
                    item.setPropertyList(value, forType: type)
                }
            }
        }
        if let assetReference, let data = try? JSONEncoder().encode(assetReference) {
            item.setData(data, forType: .cartauxAssetReference)
        }
        return item
    }
}

/// All three native drag entry points share one session. In particular,
/// a repeated global shortcut must not start a second drag over the first.
final class NativeDragSessionGate {
    static let shared = NativeDragSessionGate()
    private(set) var isActive = false

    func claim() -> Bool {
        guard !isActive else { return false }
        isActive = true
        return true
    }

    func finish() { isActive = false }
}
