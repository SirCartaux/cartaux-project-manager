import Foundation

/// Finder favorites depend only on active project paths, not on assets,
/// pinboard positions, invoices, or timer values.
enum FinderSidebarPlan {
    static func folders(in clients: [Client], root: URL?) -> [URL] {
        guard let root else { return [] }
        return clients.flatMap { client in
            client.projects.filter(\.effectiveIsActive).map { project in
                root.appendingPathComponent(client.name, isDirectory: true)
                    .appendingPathComponent(project.name, isDirectory: true)
            }
        }.sorted { $0.path < $1.path }
    }

    @concurrent
    static func existingFolders(_ folders: [URL]) async throws -> [URL] {
        var existing: [URL] = []
        for folder in folders {
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: folder.path) { existing.append(folder) }
        }
        return existing
    }
}
