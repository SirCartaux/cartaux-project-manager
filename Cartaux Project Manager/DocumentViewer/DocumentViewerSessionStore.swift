import AppKit
import Foundation
import OSLog

/// Content coordinates are independent of the viewer's position on the canvas.
nonisolated struct DocumentViewerViewportState: Codable, Equatable, Sendable {
    var zoom: CGFloat
    var offset: CGPoint
    var referenceSize: CGSize? = nil
    var playbackTime: Double? = nil

    var isValid: Bool {
        zoom.isFinite && zoom > 0 && zoom <= 100 &&
        offset.x.isFinite && offset.y.isFinite &&
        (referenceSize.map { $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0 } ?? true) &&
        (playbackTime.map { $0.isFinite && $0 >= 0 } ?? true)
    }
}

nonisolated struct DocumentViewerSavedItem: Codable, Sendable {
    var id: UUID
    var url: URL
    var bookmark: Data?
    var frame: CGRect
    var zOrder: Int
    var viewport: DocumentViewerViewportState?

    var isValid: Bool {
        url.isFileURL && frame.origin.x.isFinite && frame.origin.y.isFinite &&
        frame.width.isFinite && frame.height.isFinite && frame.size.width > 0 && frame.size.height > 0 &&
        frame.width <= 100_000 && frame.height <= 100_000 && abs(frame.minY) <= 10_000_000
    }
}

nonisolated struct DocumentViewerSavedSession: Codable, Sendable {
    var version = 1
    var items: [DocumentViewerSavedItem]
    var scrollOffset: CGFloat? = nil
}

// MARK: - Vorbereitete (übertragbare) Sitzung

/// Ein gespeicherter Eintrag NACH der teuren Arbeit (Bookmark auflösen,
/// ggf. erneuern). Genau dieser Wert darf den Main Actor erreichen; alles,
/// was Dateisystem oder Bookmarks anfasst, passiert vorher auf einem
/// Worker.
nonisolated struct DocumentViewerPreparedItem: Sendable {
    var item: DocumentViewerSavedItem
    /// Die tatsächlich aufgelöste URL (Bookmark bevorzugt, gespeicherter
    /// Pfad als Rückfall).
    var resolvedURL: URL
    /// `true`, wenn der gespeicherte Bookmark veraltet war oder ganz fehlte
    /// und deshalb neu erzeugt wurde. Der Zustand wird bewusst
    /// zurückgegeben statt wie zuvor intern verworfen zu werden.
    var bookmarkWasStale: Bool
}

nonisolated struct DocumentViewerPreparedSession: Sendable {
    var items: [DocumentViewerPreparedItem]
    var scrollOffset: CGFloat? = nil
}

/// Ergebnis eines asynchronen Ladevorgangs. `missing` und `failed` sind
/// bewusst getrennt: Eine nicht vorhandene Sitzung darf (negativ) gecacht
/// werden, ein Lesefehler dagegen nicht dauerhaft – sonst bliebe eine
/// vorübergehend unlesbare Datei für immer unsichtbar.
nonisolated enum DocumentViewerSessionLoadOutcome: Sendable {
    case loaded(DocumentViewerPreparedSession)
    case missing
    case failed(String)

    var preparedSession: DocumentViewerPreparedSession? {
        if case .loaded(let session) = self { return session }
        return nil
    }
}

/// Was der Speicher-Cache über einen Schlüssel weiß.
nonisolated enum DocumentViewerCachedSession: Sendable {
    case loaded(DocumentViewerPreparedSession)
    case missing

    var preparedSession: DocumentViewerPreparedSession? {
        if case .loaded(let session) = self { return session }
        return nil
    }

    var outcome: DocumentViewerSessionLoadOutcome {
        switch self {
        case .loaded(let session): return .loaded(session)
        case .missing: return .missing
        }
    }
}

// MARK: - Hintergrund-Writer

/// Schreibt Sitzungen seriell im Hintergrund. Pro Schlüssel wird immer nur
/// der NEUESTE noch nicht geschriebene Stand gehalten: Ein laufender Write
/// darf fertig werden, alles danach eingereihte wird zusammengefasst. Die
/// Reihenfolge pro `(clientID, projectID)` bleibt dadurch erhalten, und ein
/// älterer Stand kann einen neueren weder auf der Platte noch im Cache
/// überschreiben.
///
/// Der Writer lebt – anders als eine einzelne Detailansicht – so lange
/// weiter, bis die eingereihte Arbeit wirklich erledigt ist: Die
/// Queue-Blöcke halten ihn selbst am Leben.
nonisolated final class DocumentViewerSessionWriter: @unchecked Sendable {
    typealias Sink = @Sendable (Data, URL) throws -> Void

    private struct Job {
        let session: DocumentViewerSavedSession
        let url: URL
    }

    private let queue = DispatchQueue(label: "CPM.DocumentViewer.Persistence", qos: .utility)
    private let sink: Sink
    private let lock = NSLock()
    private var pending: [String: Job] = [:]
    private var draining = false
    private var flushWaiters: [CheckedContinuation<Void, Never>] = []

    init(sink: @escaping Sink = DocumentViewerSessionWriter.defaultSink) {
        self.sink = sink
    }

    func enqueue(_ session: DocumentViewerSavedSession, key: String, url: URL) {
        lock.lock()
        pending[key] = Job(session: session, url: url)
        let shouldDrain = !draining
        if shouldDrain { draining = true }
        lock.unlock()
        if shouldDrain { queue.async { [self] in drain() } }
    }

    /// Wartet, bis alle bis JETZT eingereihten Schreibvorgänge durch sind –
    /// ohne den Main Actor zu blockieren.
    func flush() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if pending.isEmpty && !draining {
                lock.unlock()
                continuation.resume()
                return
            }
            flushWaiters.append(continuation)
            lock.unlock()
        }
    }

    /// Nur für das reguläre Beenden: Ein unbeobachtetes `Task { flush }`
    /// garantiert keinen Abschluss mehr vor dem Prozessende. Blockierend,
    /// aber ausschließlich im Terminate-Pfad.
    func flushSynchronously() {
        queue.sync {}
    }

    private func drain() {
        while true {
            lock.lock()
            if pending.isEmpty {
                draining = false
                let waiters = flushWaiters
                flushWaiters.removeAll()
                lock.unlock()
                for waiter in waiters { waiter.resume() }
                return
            }
            let batch = pending
            pending.removeAll(keepingCapacity: true)
            lock.unlock()

            for (_, job) in batch { write(job) }
        }
    }

    private func write(_ job: Job) {
        let signpost = NavigationSignpost.begin("viewerSessionWrite")
        defer { NavigationSignpost.end("viewerSessionWrite", signpost) }
        do {
            let data = try JSONEncoder().encode(job.session)
            try sink(data, job.url)
        } catch {
            // Der gültige Stand bleibt im Speicher-Cache erhalten; der
            // Fehler wird nachvollziehbar protokolliert.
            DocumentViewerSessionIO.logger.error(
                "Viewer-Anordnung konnte nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    static func defaultSink(_ data: Data, _ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Datei-Ebene (nonisolated)

/// Kapselt alle blockierenden Datei-/Bookmark-Zugriffe. Der Typ kennt
/// keinen Main-Actor-Zustand und kann deshalb gefahrlos von einem Worker
/// benutzt werden.
nonisolated final class DocumentViewerSessionIO: @unchecked Sendable {
    nonisolated static let logger = Logger(
        subsystem: "CartauxProjectManager", category: "DocumentViewers")

    typealias ReadSink = @Sendable (URL) throws -> Data

    let directory: URL
    private let read: ReadSink
    private let writer: DocumentViewerSessionWriter

    init(directory: URL,
         read: @escaping ReadSink = { try Data(contentsOf: $0) },
         write: @escaping DocumentViewerSessionWriter.Sink = DocumentViewerSessionWriter.defaultSink) {
        self.directory = directory
        self.read = read
        self.writer = DocumentViewerSessionWriter(sink: write)
    }

    func url(for key: String) -> URL {
        directory.appendingPathComponent(key).appendingPathExtension("json")
    }

    /// Liest die Datei und löst dabei alle Bookmarks auf – beides auf einem
    /// Worker, damit weder `Data(contentsOf:)` noch
    /// `URL(resolvingBookmarkData:)` den Main Actor blockieren.
    func loadSession(at url: URL) async -> DocumentViewerSessionLoadOutcome {
        let signpost = NavigationSignpost.begin("viewerSessionRead")
        defer { NavigationSignpost.end("viewerSessionRead", signpost) }
        let read = self.read
        return await BlockingWork.run {
            do {
                let data = try read(url)
                let session = try JSONDecoder().decode(DocumentViewerSavedSession.self, from: data)
                guard session.version == 1 else {
                    return DocumentViewerSessionLoadOutcome.failed("Unbekannte Sitzungsversion \(session.version)")
                }
                return .loaded(Self.prepare(session))
            } catch let error as NSError
                where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                return .missing
            } catch {
                if !FileManager.default.fileExists(atPath: url.path) {
                    return .missing
                }
                Self.logger.error(
                    "Viewer-Anordnung konnte nicht geladen werden: \(error.localizedDescription)")
                return .failed(error.localizedDescription)
            }
        }
    }

    func enqueueSave(_ session: DocumentViewerSavedSession, key: String) {
        writer.enqueue(session, key: key, url: url(for: key))
    }

    func flush() async { await writer.flush() }

    func flushSynchronously() { writer.flushSynchronously() }

    // MARK: Bookmarks

    /// Bereitet eine gespeicherte Sitzung für die Anzeige vor. Läuft auf
    /// demselben Worker wie das Lesen.
    ///
    /// Ein Bookmark wird NUR erneuert, wenn keiner gespeichert war oder der
    /// vorhandene veraltet ist. Ein gültiger Bookmark wird unverändert
    /// weiterverwendet (kein unnötiges Neuerzeugen).
    nonisolated static func prepare(_ session: DocumentViewerSavedSession) -> DocumentViewerPreparedSession {
        let prepared = session.items.map { item -> DocumentViewerPreparedItem in
            let resolution = resolve(item)
            var copy = item
            var stale = resolution.isStale
            if copy.bookmark == nil || stale {
                if let refreshed = makeBookmark(for: resolution.url) {
                    copy.bookmark = refreshed
                    stale = false
                }
            }
            return DocumentViewerPreparedItem(item: copy, resolvedURL: resolution.url, bookmarkWasStale: stale)
        }
        return DocumentViewerPreparedSession(items: prepared, scrollOffset: session.scrollOffset)
    }

    /// Löst einen gespeicherten Bookmark auf und meldet ausdrücklich, ob er
    /// veraltet war. Security-Scope wird nur für die Dauer der Arbeit
    /// geöffnet und am selben erfassten URL-Wert wieder geschlossen.
    nonisolated static func resolve(_ item: DocumentViewerSavedItem) -> (url: URL, isStale: Bool) {
        guard let bookmark = item.bookmark else { return (item.url, true) }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            return (item.url, true)
        }
        return (resolved, stale)
    }

    nonisolated static func makeBookmark(for url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return (try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil))
            ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }
}

// MARK: - Store (Main Actor)

/// Speichert die Viewer-Anordnung pro `(Kunde, Projekt)` in einer kleinen
/// eigenen Datei. Der Store ist bewusst langlebig (in der App ein
/// Singleton) und hält einen begrenzten Speicher-Cache, damit ein
/// Zurückwechseln die Geometrie sofort zeigen kann.
///
/// Alle Cache-Zugriffe laufen auf dem Main Actor; die teure Arbeit (Lesen,
/// Dekodieren, Bookmarks) liegt in `DocumentViewerSessionIO` auf einem
/// Worker. `flush()` wartet asynchron, `flushSynchronously()` ist
/// ausschließlich dem Beenden vorbehalten.
@MainActor
protocol DocumentViewerSessionStoring: AnyObject {
    func cachedSession(clientID: UUID, projectID: UUID) -> DocumentViewerCachedSession?
    func loadSession(clientID: UUID, projectID: UUID) async -> DocumentViewerSessionLoadOutcome
    func save(_ session: DocumentViewerSavedSession, clientID: UUID, projectID: UUID)
    func flush() async
    func flushSynchronously()
}

@MainActor
final class DocumentViewerSessionStore: DocumentViewerSessionStoring {
    static let shared = DocumentViewerSessionStore(
        directory: AppStorageLocations.databaseRootURL.appendingPathComponent("document-viewers", isDirectory: true))

    /// Klein und begrenzt: Eine Sitzung besteht aus wenigen hundert Bytes
    /// pro Viewer. 128 Projekte reichen für jede realistische Sitzung und
    /// verhindern unbegrenztes Wachstum bei langem Durchklicken.
    private static let cacheLimit = 128

    /// Ein Cache-Eintrag trägt seine Revision. Damit lässt sich nach jedem
    /// `await` feststellen, ob inzwischen ein NEUERER Stand vorliegt.
    private struct CacheEntry {
        let revision: UInt64
        let value: DocumentViewerCachedSession
    }

    /// Ein laufender Leseauftrag. `id` unterscheidet Aufträge, `epoch`
    /// erkennt eine Invalidierung während des Lesens.
    private struct InFlight {
        let id: UInt64
        let epoch: UInt64
        /// Cache-Revision beim Start. Nach dem Warten gewinnt jeder Stand
        /// mit einer HÖHEREN Revision – für alle Wartenden gleich.
        let startRevision: UInt64
        let task: Task<DocumentViewerSessionLoadOutcome, Never>
    }

    private let io: DocumentViewerSessionIO
    private var cache: [String: CacheEntry] = [:]
    private var cacheOrder: [String] = []
    private var inFlight: [String: InFlight] = [:]
    private var revisionCounter: UInt64 = 0
    private var requestCounter: UInt64 = 0
    private var keyEpoch: [String: UInt64] = [:]
    private var terminationObserver: NSObjectProtocol?

    init(directory: URL,
         read: @escaping DocumentViewerSessionIO.ReadSink = { try Data(contentsOf: $0) },
         write: @escaping DocumentViewerSessionWriter.Sink = DocumentViewerSessionWriter.defaultSink) {
        self.io = DocumentViewerSessionIO(directory: directory, read: read, write: write)
    }

    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    private func key(clientID: UUID, projectID: UUID) -> String {
        "\(clientID.uuidString)-\(projectID.uuidString)"
    }

    /// Sichert ausstehende Schreibvorgänge beim regulären Beenden ab – auch
    /// dann, wenn keine Detailansicht mehr offen ist (z. B. nach einem
    /// schnellen Wechsel und anschließendem Beenden). Nur der SYNCHRONE
    /// Abschluss garantiert, dass der Prozess nicht vorher endet.
    private func installTerminationObserverIfNeeded() {
        guard terminationObserver == nil else { return }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushSynchronously() }
        }
    }

    /// Diagnose: Anzahl der im Speicher gehaltenen Sitzungen (muss durch
    /// die Obergrenze begrenzt bleiben).
    var cachedSessionCount: Int { cache.count }

    /// Diagnose: Anzahl laufender Leseaufträge. Zwei gleichzeitige Aufrufe
    /// für denselben Schlüssel müssen hier EINEN Eintrag ergeben.
    var inFlightLoadCount: Int { inFlight.count }

    /// Reiner Speicher-Lookup. Kein Dateisystemzugriff.
    func cachedSession(clientID: UUID, projectID: UUID) -> DocumentViewerCachedSession? {
        cache[key(clientID: clientID, projectID: projectID)]?.value
    }

    func loadSession(clientID: UUID, projectID: UUID) async -> DocumentViewerSessionLoadOutcome {
        let key = key(clientID: clientID, projectID: projectID)
        var attempt = 0

        while true {
            if let entry = cache[key] { return entry.value.outcome }
            let epoch = keyEpoch[key] ?? 0

            let request: InFlight
            if let existing = inFlight[key], existing.epoch == epoch {
                // Gemeinsamer Auftrag: Auch dieser Aufrufer MUSS nach dem
                // Warten denselben Abschlusscheck durchlaufen wie der
                // Starter – sonst bekäme er veraltete Daten.
                request = existing
            } else {
                requestCounter &+= 1
                let id = requestCounter
                let io = self.io
                let url = io.url(for: key)
                let task = Task { await io.loadSession(at: url) }
                request = InFlight(id: id, epoch: epoch,
                                   startRevision: revisionCounter, task: task)
                inFlight[key] = request
            }

            let outcome = await request.task.value

            // 1) Ein zwischenzeitlich gespeicherter Stand gewinnt für ALLE
            //    Aufrufer – nicht nur für den Starter. Die Revision macht
            //    den Vergleich explizit (kein bloßes „Cache ist nicht leer“).
            if let entry = cache[key], entry.revision > request.startRevision {
                return entry.value.outcome
            }
            if let entry = cache[key] { return entry.value.outcome }

            // 2) Wurde der Schlüssel während des Lesens invalidiert, ist das
            //    Ergebnis nicht mehr vertrauenswürdig: einmal frisch lesen.
            if (keyEpoch[key] ?? 0) != epoch {
                if attempt < 2 {
                    attempt += 1
                    continue
                }
                return outcome
            }

            // 3) Nur der noch aktuelle Auftrag darf abschließen und cachen.
            if inFlight[key]?.id == request.id {
                inFlight[key] = nil
                switch outcome {
                case .loaded(let session):
                    store(.loaded(session), for: key)
                case .missing:
                    // Negative Caching: Eine fehlende Sitzung wird nicht bei
                    // jedem Öffnen erneut per `fileExists` geprüft.
                    store(.missing, for: key)
                case .failed:
                    break // Nicht dauerhaft cachen – ein späterer Versuch darf gelingen.
                }
            }

            // Ein anderer Auftrag kann in der Zwischenzeit einen neueren
            // Stand abgelegt haben.
            if let entry = cache[key] { return entry.value.outcome }
            return outcome
        }
    }

    func save(_ session: DocumentViewerSavedSession, clientID: UUID, projectID: UUID) {
        let key = key(clientID: clientID, projectID: projectID)
        let prepared = DocumentViewerPreparedSession(
            items: session.items.map {
                DocumentViewerPreparedItem(item: $0, resolvedURL: $0.url, bookmarkWasStale: false)
            },
            scrollOffset: session.scrollOffset)
        store(.loaded(prepared), for: key)
        installTerminationObserverIfNeeded()
        io.enqueueSave(session, key: key)
    }

    /// Macht eine gespeicherte/fehlende Sitzung wieder unbekannt (z.B. nach
    /// einer Datei-Ersetzung von außen).
    func invalidate(clientID: UUID, projectID: UUID) {
        let key = key(clientID: clientID, projectID: projectID)
        cache[key] = nil
        cacheOrder.removeAll { $0 == key }
        // Eine Generation für den Schlüssel: laufende Leseaufträge dürfen
        // danach weder cachen noch als aktuell gelten.
        keyEpoch[key, default: 0] &+= 1
        inFlight[key] = nil
    }

    func flush() async { await io.flush() }

    func flushSynchronously() { io.flushSynchronously() }

    private func store(_ entry: DocumentViewerCachedSession, for key: String) {
        revisionCounter &+= 1
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = CacheEntry(revision: revisionCounter, value: entry)
        if cacheOrder.count > Self.cacheLimit {
            let overflow = cacheOrder.count - Self.cacheLimit
            for old in cacheOrder.prefix(overflow) {
                cache[old] = nil
                // Verdrängung ist keine Invalidierung: das Dateisystem bleibt
                // die Wahrheit, ein späteres Lesen ist erlaubt.
            }
            cacheOrder.removeFirst(overflow)
        }
    }
}
