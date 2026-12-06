import Foundation

/// Owned by one ProjectManager, rather than the short-lived search sheet.
/// Query cancellation never throws away a shared build; model changes do.
@MainActor
final class GlobalSearchStore {
    final class Snapshot {
        let revision: UInt64
        let index: GlobalSearchIndex
        let lookup: [String: GlobalSearchResult]

        init(revision: UInt64, index: GlobalSearchIndex, lookup: [String: GlobalSearchResult]) {
            self.revision = revision
            self.index = index
            self.lookup = lookup
        }
    }

    typealias Builder = ([Client]) async throws -> (index: GlobalSearchIndex, lookup: [String: GlobalSearchResult])
    private let build: Builder
    private var ready: Snapshot?
    private var pending: (revision: UInt64, task: Task<Snapshot, Error>)?
    private var generation: UInt64 = 0

    init(build: @escaping Builder = GlobalSearchEngine.makeIndex) {
        self.build = build
    }

    func invalidate() {
        generation &+= 1
        pending?.task.cancel()
        pending = nil
        ready = nil
    }

    @discardableResult
    func prepare(clients: [Client], revision: UInt64) -> Task<Snapshot, Error> {
        if let ready, ready.revision == revision { return Task { ready } }
        if let pending, pending.revision == revision { return pending.task }
        invalidate()
        let generation = generation
        let task = Task { [weak self, build] in
            let built = try await build(clients)
            try Task.checkCancellation()
            guard let self, self.generation == generation else { throw CancellationError() }
            let snapshot = Snapshot(revision: revision, index: built.index, lookup: built.lookup)
            self.ready = snapshot
            self.pending = nil
            return snapshot
        }
        pending = (revision, task)
        return task
    }

    func snapshot(clients: [Client], revision: UInt64) async throws -> Snapshot {
        try Task.checkCancellation()
        if let ready, ready.revision == revision { return ready }
        let snapshot = try await prepare(clients: clients, revision: revision).value
        try Task.checkCancellation()
        return snapshot
    }
}
