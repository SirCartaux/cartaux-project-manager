import Foundation
import Testing
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct FolderAssetImportTests {
    private func workspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-folder-import-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func file(_ path: String, under root: URL, contents: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func flatten(_ assets: [ProjectAsset]) -> [ProjectAsset] {
        assets.flatMap { [$0] + flatten($0.children ?? []) }
    }

    @Test func nestedFoldersAndEmptyFoldersAreVirtualAndNamesStayVisible() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source/Assets", isDirectory: true)
        let destination = root.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        _ = try file("Images/Logo.png", under: source, contents: "first logo")
        _ = try file("Video/Deep/Logo.png", under: source, contents: "second logo")
        _ = try file("Video/Deep/.notes", under: source, contents: "hidden file")
        _ = try file("Logo.png", under: destination, contents: "existing logo")
        _ = try file("Logo 2.png", under: destination, contents: "existing second logo")
        let staged = try await ProjectAssetImporter.stage(urls: [source], destination: destination)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).count == 2)
        let assets = try ProjectAssetImporter.commit(staged, to: destination)
        let folder = try #require(assets.first)
        #expect(folder.type == .folder && folder.title == "Assets" && folder.pathOrURL.isEmpty)
        #expect(folder.children?.map(\.title) == ["Empty", "Images", "Video"])
        #expect(folder.children?.first?.children?.isEmpty == true)
        let files = flatten(assets).filter { $0.type == .file }
        let logos = files.filter { $0.title == "Logo.png" }
        #expect(logos.map(\.pathOrURL) == ["Logo 3.png", "Logo 4.png"])
        #expect(Set(files.map(\.pathOrURL)).count == 3)
        #expect(try String(contentsOf: destination.appendingPathComponent("Logo.png"), encoding: .utf8) == "existing logo")
        #expect(try String(contentsOf: destination.appendingPathComponent("Logo 3.png"), encoding: .utf8) == "first logo")
        #expect(try String(contentsOf: destination.appendingPathComponent("Logo 4.png"), encoding: .utf8) == "second logo")
        #expect(try String(contentsOf: source.appendingPathComponent("Images/Logo.png"), encoding: .utf8) == "first logo")
        for url in try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: [.isDirectoryKey]) {
            #expect(try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == false)
        }
        #expect(!FileManager.default.fileExists(atPath: staged.directory.path))
        let decoded = try JSONDecoder().decode([ProjectAsset].self, from: JSONEncoder().encode(assets))
        #expect(decoded == assets, "Virtual structure and original titles must survive relaunch")
    }

    @Test func caseConflictsAndMissingModelFilesReserveTheirNames() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try file("Source/logo.PNG", under: root, contents: "new")
        let destination = root.appendingPathComponent("Project")
        _ = try file("LOGO.png", under: destination, contents: "existing")
        let staged = try await ProjectAssetImporter.stage(urls: [source], destination: destination)
        let result = try ProjectAssetImporter.commit(staged, to: destination, reservedNames: ["logo 2.png"])
        #expect(result.first?.title == "logo.PNG")
        #expect(result.first?.pathOrURL == "logo 3.PNG")
        #expect(try String(contentsOf: destination.appendingPathComponent("LOGO.png"), encoding: .utf8) == "existing")
    }

    @Test func commitFailureRollsBackOnlyNewFiles() throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Staging")
        let destination = root.appendingPathComponent("Project")
        _ = try file("present", under: directory, contents: "new")
        _ = try file("keep.txt", under: destination, contents: "untouched")
        let staged = ProjectAssetImporter.StagedImport(directory: directory, nodes: [
            .file(title: "keep.txt", stagedName: "present"),
            .file(title: "missing.txt", stagedName: "does-not-exist")
        ])
        #expect(throws: (any Error).self) { try ProjectAssetImporter.commit(staged, to: destination) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["keep.txt"])
        #expect(try String(contentsOf: destination.appendingPathComponent("keep.txt"), encoding: .utf8) == "untouched")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func symlinkCyclesFailWithoutTouchingDestination() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source")
        let destination = root.appendingPathComponent("Project")
        _ = try file("a.txt", under: source, contents: "source")
        _ = try file("keep.txt", under: destination, contents: "untouched")
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("loop"), withDestinationURL: source)
        do {
            let staged = try await ProjectAssetImporter.stage(urls: [source], destination: destination)
            staged.discard()
            Issue.record("Following a symlink cycle would recurse indefinitely")
        } catch is ProjectAssetImporter.ImportError { }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["keep.txt"])
        #expect(try String(contentsOf: source.appendingPathComponent("a.txt"), encoding: .utf8) == "source")
    }

    @Test func dropIntoFolderAndBesideAssetUseOneImportPathAndRemainFlat() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source/Imported")
        _ = try file("Nested/take.mov", under: source, contents: "take")
        let target = ProjectAsset(title: "Existing virtual folder", type: .folder, children: [])
        let project = Project(name: "Project", assets: [target])
        let client = Client(name: "Client", projects: [project])
        let overall = root.appendingPathComponent("Overall")
        let destination = overall.appendingPathComponent("Client/Project")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let manager = ProjectManager(assetImportRoot: { overall })
        manager.clients = [client] // Saving remains disabled; only the temporary fixture is used.
        let first = try #require(manager.insertExternalAssets(urls: [source], target: .insideFolder(folderID: target.id), in: project, in: client))
        let second = try #require(manager.insertExternalAssets(urls: [source], target: .beside(assetID: target.id, edge: .leading), in: project, in: client))
        #expect(manager.assetImportCounts[project.id] == 2)
        await first.value
        await second.value
        let assets = manager.clients[0].projects[0].assets
        #expect(assets.map(\.title) == ["Imported", "Existing virtual folder"])
        #expect(assets[1].children?.first?.title == "Imported")
        #expect(flatten(assets).filter { $0.type == .file }.map(\.title) == ["take.mov", "take.mov"])
        #expect(Set(flatten(assets).filter { $0.type == .file }.map(\.pathOrURL)) == ["take.mov", "take 2.mov"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: destination.path)) == ["take.mov", "take 2.mov"])
        #expect(manager.assetImportCounts.isEmpty)
        #expect(manager.assetImportErrorMessage == nil)
    }

    @Test func droppingAnExistingProjectFileBackDoesNotDuplicateIt() async throws {
        let root = try workspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Client/Project")
        let existing = try file("take.mov", under: destination, contents: "existing")
        let asset = ProjectAsset(title: "take.mov", type: .file, pathOrURL: "take.mov")
        let project = Project(name: "Project", assets: [ProjectAsset(title: "Folder", type: .folder, children: [asset])])
        let client = Client(name: "Client", projects: [project])
        let manager = ProjectManager(assetImportRoot: { root })
        manager.clients = [client]
        let task = try #require(manager.insertExternalAssets(urls: [existing], target: .end, in: project, in: client))
        await task.value
        #expect(manager.clients[0].projects[0].assets == project.assets)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["take.mov"])
        #expect(manager.assetImportErrorMessage == nil)
    }

    @Test func disappearedDropTargetFallsBackToEndAndLinksNeedNoProjectDirectory() async throws {
        let project = Project(name: "Project")
        let client = Client(name: "Client", projects: [project])
        let manager = ProjectManager(assetImportRoot: { nil })
        manager.clients = [client]
        let task = try #require(manager.insertExternalAssets(urls: [URL(string: "https://example.com/page")!],
            target: .insideFolder(folderID: UUID()), in: project, in: client))
        await task.value
        #expect(manager.clients[0].projects[0].assets.first?.type == .link)
        #expect(manager.clients[0].projects[0].assets.first?.pathOrURL == "https://example.com/page")
        #expect(manager.assetImportErrorMessage == nil)
    }
}
