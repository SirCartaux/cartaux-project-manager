import Foundation

nonisolated struct FileTransfer: Sendable {
    let source: URL
    let destination: URL
    var reversed: FileTransfer { FileTransfer(source: destination, destination: source) }
}

/// Never delete a destination to make a transfer succeed. Roll back completed
/// transfers if a later file fails, so the unchanged model still points at
/// the original files.
nonisolated enum FileTransferBatch {
    static func perform(_ transfers: [FileTransfer], move: Bool) throws {
        let manager = FileManager.default
        var completed: [FileTransfer] = []
        do {
            for transfer in transfers {
                if transfer.source.standardizedFileURL == transfer.destination.standardizedFileURL { continue }
                if move {
                    try manager.moveItem(at: transfer.source, to: transfer.destination)
                } else {
                    try manager.copyItem(at: transfer.source, to: transfer.destination)
                }
                completed.append(transfer)
            }
        } catch {
            var rollbackErrors: [String] = []
            for transfer in completed.reversed() {
                do {
                    if move {
                        try manager.moveItem(at: transfer.destination, to: transfer.source)
                    } else {
                        try manager.removeItem(at: transfer.destination)
                    }
                } catch { rollbackErrors.append(error.localizedDescription) }
            }
            if !rollbackErrors.isEmpty {
                throw NSError(domain: "Cartaux.FileTransfer", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Die Dateiübertragung ist fehlgeschlagen. Einige Dateien konnten nicht zurückgelegt werden: " + rollbackErrors.joined(separator: "; "),
                    NSUnderlyingErrorKey: error
                ])
            }
            throw error
        }
    }
}


/// Build the complete tree before any file moves. The plan also reserves
/// destination names for siblings which have not been copied yet.
enum AssetFileTransferPlan {
    static func prepare(_ asset: ProjectAsset, source: URL, destination: URL, move: Bool) throws -> (asset: ProjectAsset, transfers: [FileTransfer]) {
        var transfers: [FileTransfer] = []
        var reservedNames = Set<String>()
        func prepare(_ original: ProjectAsset) throws -> ProjectAsset {
            var result = original
            if !move {
                result = ProjectAsset(title: original.title, type: original.type, pathOrURL: original.pathOrURL,
                                      children: original.children, isExpanded: original.isExpanded, folderColor: original.folderColor)
            }
            switch original.type {
            case .link: break
            case .folder:
                result.children = try original.children?.map(prepare)
            case .file:
                let originalName = original.pathOrURL
                guard !originalName.isEmpty, originalName != ".", originalName != "..",
                      !originalName.contains("/"), !originalName.contains("\0") else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                let ext = (originalName as NSString).pathExtension
                let base = (originalName as NSString).deletingPathExtension
                var name = originalName
                var counter = 2
                while reservedNames.contains(name) || FileManager.default.fileExists(atPath: destination.appendingPathComponent(name).path) {
                    name = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                    counter += 1
                }
                reservedNames.insert(name)
                result.pathOrURL = name
                if name != originalName { result.title = name }
                transfers.append(FileTransfer(source: source.appendingPathComponent(originalName), destination: destination.appendingPathComponent(name)))
            }
            return result
        }
        return (try prepare(asset), transfers)
    }
}
