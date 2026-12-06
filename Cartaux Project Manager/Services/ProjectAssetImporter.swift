import Foundation

/// The staging directory is outside the project, on the destination volume.
/// Large copies run in the background; publishing uses only same-volume moves.
nonisolated enum ProjectAssetImporter {
    indirect enum Node: Sendable {
        case folder(title: String, children: [Node])
        case file(title: String, stagedName: String)
        case link(title: String, url: String)
    }

    struct StagedImport: Sendable {
        let directory: URL
        let nodes: [Node]

        func discard() { try? FileManager.default.removeItem(at: directory) }
    }

    enum ImportError: LocalizedError {
        case unsupportedFile(String)
        case missingProject
        case missingProjectFolder
        case destinationChanged

        var errorDescription: String? {
            switch self {
            case .unsupportedFile(let name):
                return "„\(name)“ ist eine symbolische Verknüpfung oder keine reguläre Datei und kann nicht importiert werden."
            case .missingProject:
                return "Das Zielprojekt wurde während des Imports entfernt."
            case .missingProjectFolder:
                return "Bitte zuerst einen Projektordner in den Einstellungen auswählen."
            case .destinationChanged:
                return "Der Projektordner wurde während des Imports geändert. Bitte den Import erneut starten."
            }
        }
    }

    @concurrent
    static func stage(urls: [URL], destination: URL) async throws -> StagedImport {
        let fm = FileManager.default
        let directory = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: destination, create: true)
        do {
            func visit(_ url: URL) throws -> Node {
                try Task.checkCancellation()
                if !url.isFileURL { return .link(title: url.host ?? "Web Link", url: url.absoluteString) }
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { throw ImportError.unsupportedFile(url.lastPathComponent) }
                if values.isDirectory == true {
                    let children = try fm.contentsOfDirectory(at: url,
                        includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                        // Protect against importing a source containing the system's staging directory.
                        .filter { $0.standardizedFileURL != directory.standardizedFileURL }
                        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    return .folder(title: url.lastPathComponent, children: try children.map(visit))
                }
                guard values.isRegularFile == true else { throw ImportError.unsupportedFile(url.lastPathComponent) }
                let stagedName = UUID().uuidString
                try fm.copyItem(at: url, to: directory.appendingPathComponent(stagedName))
                return .file(title: url.lastPathComponent, stagedName: stagedName)
            }
            var nodes: [Node] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                nodes.append(try visit(url))
            }
            try Task.checkCancellation()
            return StagedImport(directory: directory, nodes: nodes)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    /// This short publication step and the model insertion run together on the
    /// main actor. Watcher callbacks cannot import a half-published tree, and
    /// project renames/deletion cannot interleave with publishing the files.
    @MainActor
    static func commit(_ staged: StagedImport, to destination: URL,
                       reservedNames: Set<String> = []) throws -> [ProjectAsset] {
        let fm = FileManager.default
        defer { staged.discard() }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let existingNames = try fm.contentsOfDirectory(atPath: destination.path)
        var usedNames = Set((existingNames + Array(reservedNames)).map(nameKey))
        var created: [URL] = []
        do {
            func publish(_ node: Node) throws -> ProjectAsset {
                switch node {
                case .folder(let title, let children):
                    return ProjectAsset(title: title, type: .folder, children: try children.map(publish), isExpanded: false)
                case .link(let title, let url):
                    return ProjectAsset(title: title, type: .link, pathOrURL: url)
                case .file(let title, let stagedName):
                    var counter = 1
                    while true {
                        let name = candidateName(title, counter: counter)
                        counter += 1
                        guard usedNames.insert(nameKey(name)).inserted else { continue }
                        let target = destination.appendingPathComponent(name)
                        do {
                            // moveItem fails if something else claimed this name; never overwrite.
                            try fm.moveItem(at: staged.directory.appendingPathComponent(stagedName), to: target)
                            created.append(target)
                            return ProjectAsset(title: title, type: .file, pathOrURL: name)
                        } catch let error as CocoaError where error.code == .fileWriteFileExists {
                            continue
                        }
                    }
                }
            }
            return try staged.nodes.map(publish)
        } catch {
            // Only our newly created files are removed. Existing files and
            // the source folder are never modified, including on partial failure.
            for url in created { try? fm.removeItem(at: url) }
            throw error
        }
    }

    private static func nameKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func candidateName(_ title: String, counter: Int) -> String {
        guard counter > 1 else { return title }
        let ext = (title as NSString).pathExtension
        var base = (title as NSString).deletingPathExtension
        let suffix = " \(counter)" + (ext.isEmpty ? "" : ".\(ext)")
        // Keep a valid filename even if the original already fills NAME_MAX.
        while !base.isEmpty && (base + suffix).utf8.count > 255 { base.removeLast() }
        return base + suffix
    }
}
