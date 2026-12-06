import Testing
import AppKit
import SwiftUI
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct GlobalSearchPerformanceTests {
    @Test func openingShowsQuickAccessOnFirstLayoutWithoutIndexing() {
        let manager = ProjectManager()
        manager.clients = [Client(name: "Large fixture", projects: [Project(name: "Project",
            assets: (0..<10_000).map { ProjectAsset(title: "Asset \($0)", type: .file) })])]
        let hosting = NSHostingView(rootView: GlobalSearchView(onSelect: { _ in }).environment(manager))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        func rowCount(_ view: NSView) -> Int {
            if let table = view as? NSTableView { return table.numberOfRows }
            return view.subviews.reduce(0) { $0 + rowCount($1) }
        }
        // No yield: asynchronous indexing cannot have completed yet.
        #expect(rowCount(hosting) > 0, "Opening search must show useful content immediately")
    }

    @Test func reopeningReusesIndexAndMutationsRefreshResults() async throws {
        let manager = ProjectManager()
        manager.clients = [Client(name: "Customer", projects: [Project(name: "Before", assets: [
            ProjectAsset(title: "Old file", type: .file)
        ])])]
        let first = try await manager.globalSearch.snapshot(clients: manager.clients, revision: manager.dataRevision)
        let reopened = try await manager.globalSearch.snapshot(clients: manager.clients, revision: manager.dataRevision)
        #expect(first === reopened)
        manager.clients[0].projects[0].name = "After"
        manager.clients[0].projects[0].assets[0].title = "New file"
        let updated = try await manager.globalSearch.snapshot(clients: manager.clients, revision: manager.dataRevision)
        #expect(updated !== first)
        #expect(try await updated.index.search("Old file").isEmpty)
        #expect(try await updated.index.search("Before").isEmpty)
        let matches = try await updated.index.search("New file")
        let id = try #require(matches.first?.ids.first)
        #expect(updated.lookup[id]?.subtitle == "Customer – After")
        manager.clients.removeAll()
        let removed = try await manager.globalSearch.snapshot(clients: manager.clients, revision: manager.dataRevision)
        #expect(try await removed.index.search("New file").isEmpty)
    }

    @Test func rapidQueriesShareBuildEvenWhenAnEarlierQueryIsCancelled() async throws {
        var builds = 0
        let store = GlobalSearchStore { clients in
            builds += 1
            try await Task.sleep(for: .milliseconds(20))
            return try await GlobalSearchEngine.makeIndex(in: clients)
        }
        let clients = [Client(name: "Fixture")]
        let build = store.prepare(clients: clients, revision: 1)
        let obsoleteQuery = Task { try await store.snapshot(clients: clients, revision: 1) }
        await Task.yield()
        obsoleteQuery.cancel()
        let latest = try await store.snapshot(clients: clients, revision: 1)
        #expect(builds == 1)
        #expect(try await build.value === latest)
        do {
            _ = try await obsoleteQuery.value
            Issue.record("Obsolete query must not publish a snapshot")
        } catch is CancellationError { }
        #expect(try await store.snapshot(clients: clients, revision: 1) === latest)
    }

    @Test func invalidatedBuildCannotReplaceNewerData() async throws {
        let store = GlobalSearchStore { clients in
            // Deliberately ignore cancellation inside the builder: the store
            // must still reject an obsolete completion.
            try? await Task.sleep(for: .milliseconds(20))
            return try await GlobalSearchEngine.makeIndex(in: clients)
        }
        let old = store.prepare(clients: [Client(name: "Outdated")], revision: 1)
        store.invalidate()
        let latest = try await store.snapshot(clients: [Client(name: "Current")], revision: 2)
        do {
            _ = try await old.value
            Issue.record("Old revision must be discarded")
        } catch is CancellationError { }
        #expect(try await latest.index.search("Outdated").isEmpty)
        #expect(!(try await latest.index.search("Current")).isEmpty)
        #expect(try await store.snapshot(clients: [], revision: 2) === latest)
    }

    @Test func fastMatcherPreservesUnicodeAndExistingOrdering() async throws {
        let names = ["FILE_001.mov", "file 002.PSD", "Müller", "Straße", "CAFÉ", "Cafe\u{301}",
                     "İstanbul", "ﬃ", "Αθήνα", "東京", "C++ (v2)", "Ä", "SOMMER"]
        let folder = ProjectAsset(title: "Closed folder", type: .folder,
            children: names.map { ProjectAsset(title: $0, type: .file) }, isExpanded: false)
        let clients = [Client(name: "Müller", projects: [Project(name: "Summer", assets: [folder])])]
        let snapshot = try await GlobalSearchEngine.makeIndex(in: clients)
        for query in ["", "  ", "FILE", ".psd", "MÜLLER", "muller", "strasse", "café", "cafe", "i",
                      "istanbul", "ffi", "ΑΘ", "東京", "++", "a", "closed", "Musik", "over", "absent"] {
            for limit in [0, 1, 8, 30] {
                let actual = try await snapshot.index.search(query, limitPerGroup: limit)
                let expected = GlobalSearchEngine.search(query, in: clients, limitPerGroup: limit).filter { !$0.items.isEmpty }
                #expect(actual.map(\.title) == expected.map(\.title))
                #expect(actual.map(\.ids) == expected.map { $0.items.map(\.id) }, "Query: \(query)")
            }
        }
    }

    @Test func fragmentCandidatesPreserveMultiFieldAndUnicodeMatches() async throws {
        let entries: [GlobalSearchIndex.Entry] = [
            .init(id: "first", fields: ["INV-2026-ABC", "Müller"]),
            .init(id: "second", fields: ["INV-2026-ABD", "Client ABC"]),
            .init(id: "third", fields: ["ABABABA", "Second contact"]),
            .init(id: "fourth", fields: ["Other", "Müller ABC"])
        ]
        let index = try await GlobalSearchIndex(groups: [
            .init(title: "Rechnungen", entries: entries, showsWhenEmpty: false)
        ]).prepared()
        for query in ["abc", "2026-ab", "ababa", "contact", "MÜLLER", "ab", "absent"] {
            let expected = entries.filter { entry in
                entry.fields.contains { $0.localizedCaseInsensitiveContains(query) }
            }.map(\.id)
            let result = try await index.search(query, limitPerGroup: 20).flatMap(\.ids)
            #expect(result == expected)
        }
    }

    @Test func largeIndexBenchmark() async throws {
        let entries = (0..<20_000).map { GlobalSearchIndex.Entry(id: "\($0)", fields: ["Asset_\($0)_Final.mov"]) }
        let index = try await GlobalSearchIndex(groups: [.init(title: "Dateien", entries: entries, showsWhenEmpty: false)]).prepared()
        for query in ["missing-file", "19999_Final"] {
            let expected = entries.filter { entry in
                entry.fields.contains { $0.localizedCaseInsensitiveContains(query) }
            }.map(\.id)
            _ = try await index.search(query)
            let startOld = ContinuousClock.now
            for _ in 0..<5 {
                let matches = entries.filter { entry in
                    entry.fields.contains { $0.localizedCaseInsensitiveContains(query) }
                }.map(\.id)
                #expect(matches == expected)
            }
            let old = ContinuousClock.now - startOld
            let startNew = ContinuousClock.now
            for _ in 0..<5 { #expect(try await index.search(query).flatMap(\.ids) == expected) }
            let new = ContinuousClock.now - startNew
            print("SEARCH_BENCHMARK 20,000 entries x 5, query=\(query): previous matcher=\(old), prepared matcher=\(new)")
        }
    }
}
