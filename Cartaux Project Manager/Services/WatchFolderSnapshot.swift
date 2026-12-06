import Foundation

/// Only filesystem metadata crosses the boundary; no observable state or moves.
nonisolated enum WatchFolderSnapshot {
    struct Entry: Sendable {
        let url: URL
        let size: Int64
        let modified: Date
        let arrival: Date
    }

    static func read(_ folder: URL, includeArrival: Bool = false) -> [Entry]? {
        var keys: Set<URLResourceKey> = [
            .fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey
        ]
        if includeArrival { keys.formUnion([.addedToDirectoryDateKey, .creationDateKey, .isRegularFileKey]) }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return nil }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isDirectory != true, values.isSymbolicLink != true else { return nil }
            if includeArrival && values.isRegularFile != true { return nil }
            let modified = values.contentModificationDate ?? .distantPast
            let arrival = includeArrival ? (values.addedToDirectoryDate ?? values.creationDate ?? modified) : modified
            return Entry(url: url, size: Int64(values.fileSize ?? 0),
                         modified: modified, arrival: arrival)
        }
    }
}
