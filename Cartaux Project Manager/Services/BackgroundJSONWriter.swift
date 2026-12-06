import Foundation

/// Ordered writes keep a slower, older snapshot from replacing a newer one.
/// Only explicit flush at quit/reset waits for disk; navigation never does.
nonisolated final class BackgroundJSONWriter: @unchecked Sendable {
    typealias Sink = @Sendable (Data, URL) throws -> Void
    private let queue = DispatchQueue(label: "com.cartaux.settings-writer", qos: .utility)
    private let sink: Sink

    init(sink: @escaping Sink = BackgroundJSONWriter.write) { self.sink = sink }

    func enqueue(_ data: Data, to url: URL, label: String) {
        queue.async { [sink] in Self.perform(data, to: url, label: label, sink: sink) }
    }

    func flush(_ data: Data, to url: URL, label: String) {
        queue.sync { Self.perform(data, to: url, label: label, sink: sink) }
    }

    private static func perform(_ data: Data, to url: URL, label: String, sink: Sink) {
        do { try sink(data, url) }
        catch { print("⚠️ Fehler beim Speichern der \(label): \(error)") }
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
