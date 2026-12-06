import Foundation
import Testing
@testable import Cartaux_Project_Manager

@MainActor
struct LatestWatchFileTests {
    @Test func picksLastArrivalEvenWhenAnOlderFileWasEditedLater() {
        func entry(_ name: String, _ arrival: Double, _ modified: Double) -> WatchFolderSnapshot.Entry {
            .init(url: URL(fileURLWithPath: "/test/" + name), size: 4,
                  modified: Date(timeIntervalSince1970: modified), arrival: Date(timeIntervalSince1970: arrival))
        }
        let newest = DownloadsWatchService.newestFinished(in: [entry("old.png", 1, 100),
            entry("latest.png", 2, 1), entry("incomplete.CRDOWNLOAD", 3, 3)])
        #expect(newest?.url.lastPathComponent == "latest.png")
    }

    @Test(arguments: [DownloadsWatchService.Source.downloads, .pictures])
    func importsOnceWhileSwitchedOff(source: DownloadsWatchService.Source) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("Source")
        let project = Project(name: "Project")
        let client = Client(name: "Client", projects: [project])
        let destination = root.appendingPathComponent("Client/Project")
        for folder in [input, destination] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let manager = ProjectManager(assetImportRoot: { root })
        manager.clients = [client]
        let service = DownloadsWatchService(source: source)
        let payload = Data("finished".utf8)
        let url = input.appendingPathComponent("Picture.png")
        try payload.write(to: url)
        try payload.write(to: input.appendingPathComponent("other.part"))
        await service.addLatestFile(to: project, in: client, using: manager, from: input)
        #expect(manager.assetImportErrorMessage == nil)
        #expect(manager.clients[0].projects[0].assets.map(\.pathOrURL) == ["Picture.png"])
        #expect(try Data(contentsOf: destination.appendingPathComponent("Picture.png")) == payload)
        #expect(try Data(contentsOf: url) == payload)
        #expect(service.activeProjectID == nil)
    }
}
