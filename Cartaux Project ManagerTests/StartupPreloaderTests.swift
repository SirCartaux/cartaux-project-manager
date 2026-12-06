import Foundation
import Testing
@testable import Cartaux_Project_Manager

@MainActor
struct StartupPreloaderTests {
    @Test func historiesAreIndependentAndKeepFiveProjectsForOneCustomer() throws {
        var state = LastSelectionState()
        let boards = (0..<4).map { _ in UUID() }
        let projects = (0..<6).map { _ in UUID() }
        for id in boards { state.recordNavigationVisit(clientID: id, projectID: nil) }
        for id in projects { state.recordNavigationVisit(clientID: boards[0], projectID: id) }
        #expect(state.recentPinboardIDs == Array(boards.reversed().prefix(3)))
        #expect(state.recentProjects.map(\.projectID) == Array(projects.reversed().prefix(5)))
        state.recordNavigationVisit(clientID: boards[1], projectID: nil)
        state.recordNavigationVisit(clientID: boards[0], projectID: projects[2])
        #expect(state.recentPinboardIDs == [boards[1], boards[3], boards[2]])
        #expect(state.recentProjects.map(\.projectID) == [projects[2], projects[5], projects[4], projects[3], projects[1]])
        let restored = try JSONDecoder().decode(LastSelectionState.self, from: JSONEncoder().encode(state))
        #expect(restored.recentPinboardIDs == state.recentPinboardIDs)
        #expect(restored.recentProjects == state.recentProjects)
    }

    @Test func olderSelectionFilesMigrateWithoutInventingProjects() throws {
        let client = UUID(), project = UUID(), board = UUID()
        let json: [String: Any] = [
            "clientID": client.uuidString, "projectID": project.uuidString,
            "recentVisits": [
                ["clientID": client.uuidString, "projectID": project.uuidString],
                ["clientID": board.uuidString]
            ]
        ]
        let state = try JSONDecoder().decode(LastSelectionState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(state.recentPinboardIDs == [board])
        #expect(state.recentProjects == [.init(clientID: client, projectID: project)])
        var explicitEmpty = json
        explicitEmpty["recentPinboardIDs"] = [] as [String]
        explicitEmpty["recentProjects"] = [] as [String]
        let empty = try JSONDecoder().decode(LastSelectionState.self, from: JSONSerialization.data(withJSONObject: explicitEmpty))
        #expect(empty.recentPinboardIDs.isEmpty && empty.recentProjects.isEmpty)
        let fresh = try JSONDecoder().decode(LastSelectionState.self, from: Data("{}".utf8))
        #expect(fresh.recentPinboardIDs.isEmpty && fresh.recentProjects.isEmpty)
    }

    @Test func planUsesExactMRUOrderAndIncludesPinboardsWithoutProjects() {
        let projects = (0..<7).map { Project(name: "Project \($0)") }
        let owner = Client(name: "Owner", projects: projects)
        let boards = (0..<4).map { Client(name: "Board \($0)") }
        var state = LastSelectionState()
        state.recentPinboardIDs = [UUID(), boards[2].id, boards[2].id, boards[0].id, boards[3].id, boards[1].id]
        state.recentProjects = [RecentProjectVisit(clientID: owner.id, projectID: UUID())]
            + [5, 2, 5, 0, 6, 1, 3].map { .init(clientID: owner.id, projectID: projects[$0].id) }
        let plan = StartupPreloader.makePlan(clients: [owner] + boards, selection: state)
        #expect(plan.pinboards.map(\.id) == [boards[2].id, boards[0].id, boards[3].id])
        #expect(plan.projects.map(\.project.id) == [5, 2, 0, 6, 1].map { projects[$0].id })
        #expect(plan.projects.allSatisfy { $0.client.id == owner.id })
    }

    @Test func startupWaitCompletesSelectedProjectPreparation() async {
        let project = Project(name: "Prepared fixture", assets: [ProjectAsset(title: "Warm title", type: .link)])
        let client = Client(name: "Owner", projects: [project])
        var selection = LastSelectionState()
        selection.recordNavigationVisit(clientID: client.id, projectID: nil)
        selection.recordNavigationVisit(clientID: client.id, projectID: project.id)
        let worker = StartupPreloader()
        worker.start(clients: [client], projectManager: ProjectManager(), selection: selection)
        // Großzügige Obergrenze: Der Test prüft FUNKTIONALITÄT (Vorladen
        // schließt ab und bereitet das Projekt vor), nicht Geschwindigkeit.
        // Unter paralleler Last anderer Suiten waren 5 s zu knapp.
        await worker.waitUntilReady(maximumWait: .seconds(30))
        #expect(worker.isFinished)
        #expect(worker.preparedProjectIDs == [project.id])
        _ = AssetTitleWidthCache.width(for: "Warm title") {
            Issue.record("Opening a prepared project must not measure its title again")
            return 0
        }
    }
}
