import Foundation

/// Shares identical work while bounding actual workers. Each caller can cancel
/// independently; the last caller also cancels the worker or removes queued work.
/// A cancelled, non-cooperative worker keeps its slot until it really exits.
actor CoalescingWorkPool<Key: Hashable & Sendable, Value: Sendable> {
    private struct Job {
        let id: UUID
        let operation: @Sendable () async throws -> Value
        var waiters: [UUID: CheckedContinuation<Value, any Error>]
        var task: Task<Void, Never>?
    }

    private let limit: Int
    private var jobs: [Key: Job] = [:]
    private var queue: [(Key, UUID)] = []
    private var head = 0
    private var active = 0

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    /// Diagnostic count; no per-request history or payloads are retained.
    var pendingRequestCount: Int { jobs.values.reduce(0) { $0 + $1.waiters.count } }

    func value(for key: Key, operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let waiter = UUID()
        let value = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if jobs[key] != nil {
                    jobs[key]?.waiters[waiter] = continuation
                } else {
                    let id = UUID()
                    jobs[key] = Job(id: id, operation: operation, waiters: [waiter: continuation])
                    queue.append((key, id))
                }
                drain()
            }
        } onCancel: {
            Task { await self.cancel(waiter: waiter, key: key) }
        }
        try Task.checkCancellation()
        return value
    }

    private func cancel(waiter: UUID, key: Key) {
        guard let continuation = jobs[key]?.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if let job = jobs[key], job.waiters.isEmpty {
            jobs.removeValue(forKey: key)
            job.task?.cancel()
        }
        drain()
    }

    private func drain() {
        while active < limit && head < queue.count {
            let (key, id) = queue[head]
            head += 1
            guard let job = jobs[key], job.id == id else { continue }
            active += 1
            let operation = job.operation
            jobs[key]?.task = Task {
                let result: Result<Value, any Error>
                do {
                    try Task.checkCancellation()
                    let value = try await operation()
                    try Task.checkCancellation()
                    result = .success(value)
                } catch { result = .failure(error) }
                complete(key: key, id: id, result: result)
            }
        }
        // Amortized O(1) dequeue, without retaining an ever-growing prefix.
        if head == queue.count || head > 1024 {
            queue.removeFirst(head)
            head = 0
        }
        // Also bound tombstones when all running workers are stalled.
        if queue.count - head > max(128, jobs.count * 2) {
            queue = queue.dropFirst(head).filter { key, id in jobs[key]?.id == id }
            head = 0
        }
    }

    private func complete(key: Key, id: UUID, result: Result<Value, any Error>) {
        active -= 1
        if let job = jobs[key], job.id == id {
            jobs.removeValue(forKey: key)
            for continuation in job.waiters.values { continuation.resume(with: result) }
        }
        drain()
    }
}
