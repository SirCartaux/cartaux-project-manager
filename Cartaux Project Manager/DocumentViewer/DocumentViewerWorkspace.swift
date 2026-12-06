import AppKit
import CoreGraphics
import Foundation
import Observation

// MARK: - Ein geöffneter Viewer

/// Der reine Zustand eines Viewers. Die eigentliche `NSView` lebt im Canvas
/// (siehe `DocumentViewerCanvasView`); hier stehen nur die Angaben, die für
/// Position, Stapelreihenfolge und Scrollhöhe gebraucht werden.
struct DocumentViewerItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    /// Position/Größe im Koordinatensystem des scrollbaren Projektinhalts
    /// (Ursprung oben links, y wächst nach unten). Bewusst KEINE
    /// Bildschirmkoordinaten.
    var frame: CGRect
    /// Größer = weiter vorne. Die Canvas-Reihenfolge der Subviews ist die
    /// zweite, tatsächlich wirksame Quelle für Treffer.
    var zOrder: Int
}

// MARK: - Workspace

/// Hält die geöffneten Viewer einer Projektansicht.
///
/// WICHTIG (Performance): Hohe Mausfrequenz (Ziehen, Zoomen, Scrollen) wird
/// NICHT über beobachtete Properties geführt. Die Viewer-`NSView`s ändern
/// ihre Frames direkt; hier landen nur committete Werte. Beobachtet ist
/// ausschließlich `contentHeight`, und das wird nur von einem kleinen Host
/// gelesen, damit nicht bei jeder Bewegung die große `ProjectDetailView`
/// neu ausgewertet wird.
@MainActor
@Observable
final class DocumentViewerWorkspace {

    /// Die einzige beobachtete Eigenschaft: Höhe des scrollbaren Inhalts.
    private(set) var contentHeight: CGFloat = 0

    @ObservationIgnored private(set) var items: [DocumentViewerItem] = []
    @ObservationIgnored private var nextZOrder = 1
    @ObservationIgnored private var lastPublishedContentHeight: CGFloat = 0

    /// Breite des Canvas im scrollbaren Inhalt. Wird vom Canvas gemeldet.
    @ObservationIgnored private(set) var canvasWidth: CGFloat = 0
    /// Höhe des sichtbaren Scroll-Ausschnitts.
    @ObservationIgnored private(set) var viewportHeight: CGFloat = 0
    /// Scroll-Offset im Inhalts-Koordinatensystem (0 = ganz oben).
    @ObservationIgnored private(set) var scrollOffset: CGFloat = 0

    /// Wird nach jeder strukturellen Änderung gerufen (neuer/geschlossener
    /// Viewer, Stapelreihenfolge, committeter Frame). Der Canvas
    /// synchronisiert daraufhin seine Subviews.
    @ObservationIgnored var onChange: ((DocumentViewerWorkspaceChange) -> Void)?
    @ObservationIgnored var captureViewerState: (() -> [UUID: DocumentViewerViewportState])?
    @ObservationIgnored private var savedViewports: [UUID: DocumentViewerViewportState] = [:]
    @ObservationIgnored private var bookmarks: [UUID: Data] = [:]
    @ObservationIgnored private var persistence: (client: UUID, project: UUID, store: any DocumentViewerSessionStoring)?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?
    @ObservationIgnored var pendingScrollOffset: CGFloat?

    /// Monotone Generation für Ladeaufträge. A → B → A ist damit sicher:
    /// Ein verspäteter Auftrag für das FRÜHERE A gehört einer älteren
    /// Generation an und wird verworfen, auch wenn die Projekt-ID wieder
    /// stimmt.
    @ObservationIgnored private var restoreGeneration: UInt64 = 0
    /// Zählt ausschließlich ECHTE lokale Änderungen (Viewer hinzufügen/
    /// schließen, Frame, Stapel). Ein laufender Restore darf einen solchen
    /// Zustand niemals überschreiben.
    @ObservationIgnored private var localMutationEpoch: UInt64 = 0
    /// Ein laufender, noch nicht angewendeter Restore. Lokale Aktionen
    /// werden ab dem ersten Klick hier mitgeschrieben, damit sie beim
    /// Eintreffen der gespeicherten Sitzung ZUSAMMENGEFÜHRT und nicht durch
    /// einen unvollständigen Vollsnapshot ersetzt werden.
    @ObservationIgnored private var pendingRestore: PendingSessionRestore?
    @ObservationIgnored private var loadFailed = false

    private var isRestorePending: Bool { pendingRestore != nil }

    deinit {
        saveTask?.cancel()
        restoreTask?.cancel()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    // MARK: - Wiederherstellen (ohne Main-Actor-Blockade)

    /// Beginnt die Wiederherstellung. Ist die Sitzung bereits im Speicher
    /// (warmer Wechsel), wird die gespeicherte Geometrie SOFORT gesetzt.
    /// Andernfalls läuft das Lesen/Dekodieren/Bookmark-Auflösen auf einem
    /// Worker; die UI bleibt währenddessen bedienbar.
    func restoreSession(clientID: UUID, projectID: UUID,
                        store: (any DocumentViewerSessionStoring)? = nil) {
        let store = store ?? DocumentViewerSessionStore.shared
        if let persistence, persistence.client == clientID, persistence.project == projectID { return }
        NavigationSignpost.event("viewerRestoreBegan")
        if persistence != nil { suspendSession() }

        restoreTask?.cancel()
        restoreTask = nil
        restoreGeneration &+= 1
        let generation = restoreGeneration
        localMutationEpoch = 0
        pendingRestore = nil
        loadFailed = false
        persistence = (clientID, projectID, store)
        installTerminationObserver()

        switch store.cachedSession(clientID: clientID, projectID: projectID) {
        case .loaded(let session):
            applyRestoredSession(session)
        case .missing:
            applyRestoredSession(nil)
        case nil:
            beginAsynchronousRestore(clientID: clientID, projectID: projectID,
                                     store: store, generation: generation)
        }
    }

    private func beginAsynchronousRestore(clientID: UUID, projectID: UUID,
                                          store: any DocumentViewerSessionStoring,
                                          generation: UInt64) {
        let pending = PendingSessionRestore(
            clientID: clientID, projectID: projectID, store: store, generation: generation)
        pendingRestore = pending
        // Der Task hält `pending` STARK und `self` nur schwach: Verschwindet
        // die Ansicht, führt er das Zusammenführen trotzdem im Store zu
        // Ende (siehe `PendingSessionRestore.persist`).
        restoreTask = Task { @MainActor [weak self, pending] in
            let outcome = await pending.store.loadSession(clientID: clientID, projectID: projectID)
            if let self, pending.isAttached {
                self.finishAttachedRestore(pending, outcome: outcome)
            } else {
                PendingSessionRestore.persist(outcome: outcome, pending: pending)
            }
        }
    }

    /// Der Restore ist fertig und die Ansicht ist noch da: gespeicherte
    /// Basis und lokale Aktionen zusammenführen und anwenden.
    private func finishAttachedRestore(_ pending: PendingSessionRestore,
                                       outcome: DocumentViewerSessionLoadOutcome) {
        guard pendingRestore === pending,
              pending.isAttached,
              restoreGeneration == pending.generation,
              let persistence,
              persistence.client == pending.clientID,
              persistence.project == pending.projectID
        else {
            PendingSessionRestore.persist(outcome: outcome, pending: pending)
            return
        }

        pendingRestore = nil
        restoreTask = nil

        if case .failed = outcome {
            // Kein leeres Ergebnis anwenden. Die lokal hinzugefügten Viewer
            // bleiben sichtbar; gespeichert wird dieser Teilstand nicht.
            loadFailed = true
            onChange?(.viewersChanged)
            return
        }

        let merged = pending.mergedSession(base: outcome.preparedSession)
        applyRestoredSession(DocumentViewerPreparedSession(
            items: merged.items.map {
                DocumentViewerPreparedItem(item: $0, resolvedURL: $0.url, bookmarkWasStale: false)
            },
            scrollOffset: merged.scrollOffset))
        localMutationEpoch = 0
        if pending.hadLocalChanges { scheduleSessionSave() }
    }

    /// Wendet einen bereits vorbereiteten (übertragbaren) Wert an – reine
    /// Speicherarbeit, kein Datei- oder Bookmark-Zugriff.
    private func applyRestoredSession(_ session: DocumentViewerPreparedSession?) {
        var seen = Set<UUID>()
        let restored = (session?.items ?? [])
            .filter { $0.item.isValid && seen.insert($0.item.id).inserted }
            .sorted { $0.item.zOrder < $1.item.zOrder }
        items = restored.enumerated().map { index, prepared in
            if let viewport = prepared.item.viewport, viewport.isValid {
                savedViewports[prepared.item.id] = viewport
            }
            bookmarks[prepared.item.id] = prepared.item.bookmark
            return DocumentViewerItem(id: prepared.item.id, url: prepared.resolvedURL,
                                      frame: prepared.item.frame, zOrder: index + 1)
        }
        nextZOrder = items.count + 1
        if !items.isEmpty, let offset = session?.scrollOffset, offset.isFinite {
            pendingScrollOffset = max(0, offset)
        }
        recomputeContentHeight(force: true)
        onChange?(.viewersChanged)
    }

    /// Wartet in Tests auf einen laufenden Restore. Im UI-Pfad nie nötig.
    func waitForPendingRestore() async {
        await restoreTask?.value
    }

    private func installTerminationObserver() {
        guard terminationObserver == nil else { return }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Snapshot sichern und den Hintergrund-Writer SYNCHRON
                // abschließen: Ein unbeobachtetes `Task { flush }` würde
                // das Prozessende nicht zuverlässig abwarten.
                self.saveSession()
                self.persistence?.store.flushSynchronously()
            }
        }
    }

    func viewport(for id: UUID) -> DocumentViewerViewportState? { savedViewports[id] }

    func scheduleSessionSave() {
        guard persistence != nil else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.saveSession()
        }
    }

    /// Darf der aktuelle Speicherzustand geschrieben werden? Während ein
    /// Restore läuft, sind `items` unvollständig – ohne lokale Änderung darf
    /// dieser Zwischenstand eine vorhandene Datei nicht überschreiben. Ein
    /// Lesefehler ebenso wenig.
    private var mayPersistCurrentState: Bool {
        // Während eines laufenden Restores ist `items` NUR der lokale
        // Teilstand. Er darf niemals als vollständiger Snapshot geschrieben
        // werden – das Zusammenführen übernimmt `PendingSessionRestore`.
        // Ein Ladefehler blockiert das automatische Speichern GÄNZLICH: Die
        // gespeicherte Basis ist unbekannt, ein Teilstand würde die Datei
        // verfälschen. Erst ein erfolgreicher Restore hebt die Sperre auf.
        guard persistence != nil, pendingRestore == nil, !loadFailed else { return false }
        if localMutationEpoch > 0 { return true }
        return !items.isEmpty
    }

    /// Erfasst den Snapshot auf dem Main Actor (solange die Views noch
    /// existieren), legt ihn in den Speicher-Cache und übergibt ihn dem
    /// langlebigen Hintergrund-Writer. Kein Warten auf die Platte.
    func saveSession() {
        saveTask?.cancel()
        saveTask = nil
        guard mayPersistCurrentState, let persistence else { return }
        for (id, state) in captureViewerState?() ?? [:] where state.isValid { savedViewports[id] = state }
        let saved = items.map { item in
            DocumentViewerSavedItem(id: item.id, url: item.url, bookmark: bookmarks[item.id],
                frame: item.frame, zOrder: item.zOrder, viewport: savedViewports[item.id])
        }
        persistence.store.save(
            DocumentViewerSavedSession(items: saved, scrollOffset: pendingScrollOffset ?? scrollOffset),
            clientID: persistence.client, projectID: persistence.project)
    }

    /// Expliziter Abschluss (Tests / geordnetes Verlassen): Snapshot
    /// vormerken und auf den Hintergrund-Writer warten – ohne den Main
    /// Actor währenddessen zu blockieren.
    func flushSessionPersistence() async {
        guard let store = persistence?.store else { return }
        saveSession()
        await store.flush()
    }

    /// Beendet, dasselbe Muster wie zuvor: Ein Projektwechsel ist kein
    /// explizites Schließen – die Dokumente öffnen sich mit ihrem
    /// gespeicherten Layout wieder. Der Unterschied ist, dass hier NICHT
    /// mehr auf die Platte gewartet wird.
    func suspendSession() {
        NavigationSignpost.event("viewerSuspendBegan")
        restoreGeneration &+= 1

        if let pending = pendingRestore {
            // Lokale Aktionen (z. B. ein während des Ladens geöffnetes
            // Dokument) gehen an den weiterlaufenden Zusammenführungs-Task.
            // Vorher noch die Viewports der sichtbaren Viewer erfassen,
            // solange die Views existieren.
            pending.detach()
            if let capture = captureViewerState {
                for (id, state) in capture() where state.isValid {
                    pending.recordViewport(state, for: id)
                }
            }
            pendingRestore = nil
        } else {
            saveSession()
        }

        // Der Restore-Task wird bewusst NICHT abgebrochen: Er muss die
        // gespeicherte Basis noch mit den lokalen Aktionen zusammenführen
        // und im langlebigen Store ablegen.
        persistence = nil
        pendingScrollOffset = nil
        loadFailed = false
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        terminationObserver = nil
        removeAll()
        savedViewports.removeAll()
        bookmarks.removeAll()
    }

    private func noteLocalMutation() {
        localMutationEpoch &+= 1
    }

    var viewerCount: Int { items.count }

    /// Unterkante des aktuell sichtbaren Ausschnitts im Inhalts-System.
    var visibleBottom: CGFloat {
        max(0, scrollOffset) + max(0, viewportHeight)
    }

    // MARK: Messwerte

    func updateScrollMetrics(offset: CGFloat, viewportHeight: CGFloat, canvasWidth: CGFloat? = nil) {
        let newOffset = max(0, offset)
        let newViewport = max(0, viewportHeight)
        var changed = false
        if abs(newOffset - scrollOffset) > 0.5 {
            scrollOffset = newOffset
            changed = true
            if !items.isEmpty { scheduleSessionSave() }
        }
        if abs(newViewport - self.viewportHeight) > 0.5 {
            self.viewportHeight = newViewport
            changed = true
        }
        if let canvasWidth, canvasWidth > 1, abs(canvasWidth - self.canvasWidth) > 0.5 {
            self.canvasWidth = canvasWidth
            changed = true
        }
        if changed {
            // Kein Publisher: Scrollen darf die View nicht neu auswerten.
            // Die benötigte Höhe wird beim nächsten Commit neu berechnet.
        }
    }

    // MARK: Öffnen

    /// Öffnet für jede Datei-URL einen eigenen Viewer. Mehrere Viewer werden
    /// leicht versetzt angeordnet. Gibt die neuen IDs zurück.
    @discardableResult
    func addViewers(for urls: [URL]) -> [UUID] {
        guard !urls.isEmpty else { return [] }

        let usableWidth = canvasWidth > 1
            ? canvasWidth
            : max(DocumentViewerGeometry.minimumSize.width, 640)
        let visibleBottom = self.visibleBottom > 0
            ? self.visibleBottom
            : max(viewportHeight, DocumentViewerGeometry.preferredSize.height + 80)

        var newIDs: [UUID] = []
        for (index, url) in urls.enumerated() {
            let frame = DocumentViewerGeometry.initialFrame(
                index: index,
                canvasWidth: usableWidth,
                viewportHeight: viewportHeight,
                visibleBottom: visibleBottom
            )
            let item = DocumentViewerItem(
                id: UUID(),
                url: url,
                frame: frame,
                zOrder: nextZOrder
            )
            nextZOrder += 1
            items.append(item)
            newIDs.append(item.id)
            pendingRestore?.noteAdded(item)
            if persistence != nil {
                // Bookmarks entstehen NICHT mehr synchron im Klick-/Drop-
                // Pfad. Der Eintrag ist auch ohne Bookmark gültig (URL-
                // Rückfall); der Bookmark wird nachgeliefert.
                enqueueBookmarkCapture(for: item.id, url: url)
            }
        }

        noteLocalMutation()
        updateContentHeight(
            DocumentViewerGeometry.requiredContentHeight(
                normalContentHeight: max(viewportHeight, 0),
                viewerFrames: items.map(\.frame)
            ),
            force: true
        )
        onChange?(.viewersChanged)
        scheduleSessionSave()
        return newIDs
    }

    /// Erzeugt den Bookmark eines neu geöffneten Dokuments auf einem Worker
    /// und speichert die Sitzung danach erneut. Ein Abbruch/Navigieren macht
    /// den Auftrag wirkungslos; die Berechtigung wird am selben erfassten
    /// URL-Wert wieder geschlossen.
    private func enqueueBookmarkCapture(for id: UUID, url: URL) {
        guard let persistence else { return }
        let clientID = persistence.client
        let projectID = persistence.project
        Task { @MainActor [weak self] in
            let bookmark = await BlockingWork.run { DocumentViewerSessionIO.makeBookmark(for: url) }
            guard let self, !Task.isCancelled, let bookmark else { return }
            guard let current = self.persistence,
                  current.client == clientID, current.project == projectID,
                  self.items.contains(where: { $0.id == id }) else { return }
            self.bookmarks[id] = bookmark
            self.pendingRestore?.recordBookmark(bookmark, for: id)
            self.scheduleSessionSave()
        }
    }

    // MARK: Committen und Begrenzen

    /// Committet einen live verschobenen/vergrößerten Viewer.
    func commitFrame(_ frame: CGRect, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let clamped: CGRect
        if canvasWidth > 1 {
            clamped = DocumentViewerGeometry.clampedToCanvasWidth(frame, canvasWidth: canvasWidth)
        } else {
            // Noch keine Breite gemessen: nur die Oberkante begrenzen.
            var normalized = frame
            normalized.origin.y = max(0, normalized.origin.y)
            normalized.size.width = max(1, normalized.size.width)
            normalized.size.height = max(1, normalized.size.height)
            clamped = normalized
        }
        guard items[index].frame != clamped else { return }
        items[index].frame = clamped
        pendingRestore?.updateAddedItem(id: id, frame: clamped)
        noteLocalMutation()
        recomputeContentHeight()
        onChange?(.frameCommitted(id))
        scheduleSessionSave()
    }

    /// Übernimmt Frames, die der Canvas beim Layout (z.B. nach einer
    /// Fensterbreiten-Änderung) selbst begrenzt hat. Bewusst OHNE
    /// `onChange`-Rückruf: Der Canvas ist gerade mitten im Layout.
    func applyCanvasFrames(_ frames: [UUID: CGRect]) {
        var changed = false
        for (id, frame) in frames {
            guard let index = items.firstIndex(where: { $0.id == id }),
                  items[index].frame != frame else { continue }
            items[index].frame = frame
            pendingRestore?.updateAddedItem(id: id, frame: frame)
            changed = true
        }
        if changed {
            noteLocalMutation()
            recomputeContentHeight()
            scheduleSessionSave()
        }
    }

    /// Bringt einen Viewer nach vorne. Die Subview-Reihenfolge im Canvas
    /// folgt diesem Wert.
    func bringToFront(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let highest = items.map(\.zOrder).max() ?? 0
        guard items[index].zOrder != highest else { return }
        items[index].zOrder = max(nextZOrder, highest + 1)
        nextZOrder = items[index].zOrder + 1
        pendingRestore?.updateAddedItem(id: id, zOrder: items[index].zOrder)
        noteLocalMutation()
        onChange?(.stackingChanged)
        scheduleSessionSave()
    }

    /// Entfernt einen Viewer. Die Ressourcen (Dateizugriff, Player,
    /// Quick-Look-Instanz) gibt der zugehörige Container frei.
    @discardableResult
    func removeViewer(_ id: UUID) -> DocumentViewerItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = items.remove(at: index)
        savedViewports.removeValue(forKey: id)
        bookmarks.removeValue(forKey: id)
        pendingRestore?.noteRemoved(id)
        noteLocalMutation()
        recomputeContentHeight()
        onChange?(.viewersChanged)
        scheduleSessionSave()
        return removed
    }

    func removeAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
        nextZOrder = 1
        noteLocalMutation()
        updateContentHeight(0, force: true)
        onChange?(.viewersChanged)
        scheduleSessionSave()
    }

    // MARK: Treffer / Stapel

    /// Der oberste Viewer an einem Punkt im Inhalts-Koordinatensystem.
    /// `visibleRect` schneidet ausge-scrollte Viewer aus (deren Frame im
    /// Inhalt weiterhin gültig ist, die man aber nicht sieht).
    func topmostItem(at point: CGPoint, visibleRect: CGRect? = nil) -> DocumentViewerItem? {
        items
            .sorted { $0.zOrder > $1.zOrder }
            .first { item in
                guard item.frame.contains(point) else { return false }
                if let visibleRect {
                    let visibleFrame = item.frame.intersection(visibleRect)
                    guard !visibleFrame.isNull, visibleFrame.contains(point) else { return false }
                }
                return true
            }
    }

    func item(withID id: UUID) -> DocumentViewerItem? {
        items.first { $0.id == id }
    }

    // MARK: Scrollhöhe

    /// Wächst während eines Ziehvorgangs vorausschauend, damit das
    /// automatische Weiterscrollen nicht am Ende des Inhalts hängen bleibt.
    func ensureContentHeight(deepestBottom: CGFloat, headroom: CGFloat = 0) {
        let required = max(
            max(viewportHeight, 0),
            deepestBottom + DocumentViewerGeometry.bottomContentGap + max(0, headroom)
        )
        // In 80-Punkte-Stufen: Während eines Ziehvorgangs soll nicht jedes
        // Pixel eine SwiftUI-Auswertung des Hosts auslösen. Nur WACHSEN,
        // damit ein Hochziehen den Inhalt nicht mitten in der Geste
        // schrumpfen lässt (das passiert erst beim Commit/Trimmen).
        let stepped = ceil(max(0, required) / 80) * 80
        updateContentHeight(max(contentHeight, stepped))
    }

    /// Entfernt ungenutzten Zusatzraum (nach dem Loslassen, beim Schließen
    /// und nach dem Hochziehen eines Viewers).
    func trimContentHeight() {
        recomputeContentHeight(force: true)
    }

    private func recomputeContentHeight(force: Bool = false) {
        let required = DocumentViewerGeometry.requiredContentHeight(
            normalContentHeight: max(viewportHeight, 0),
            viewerFrames: items.map(\.frame)
        )
        updateContentHeight(required, force: force)
    }

    private func updateContentHeight(_ value: CGFloat, force: Bool = false) {
        let clamped = max(0, value)
        if !force, abs(clamped - lastPublishedContentHeight) < 0.5 { return }
        // Auch bei `force` keine identische Zuweisung: Sie würde den
        // kleinen Canvas-Host ohne sichtbare Änderung neu auswerten.
        guard abs(clamped - contentHeight) >= 0.001 else { return }
        lastPublishedContentHeight = clamped
        contentHeight = clamped
    }
}

// MARK: - Änderungsarten

enum DocumentViewerWorkspaceChange {
    case viewersChanged
    case stackingChanged
    case frameCommitted(UUID)
}

// MARK: - Interne Drag-Payloads auflösen

/// Übersetzt einen `DraggedAssetReference` (CPM-interner Drag) in die
/// tatsächlichen Datei-URLs. Das ist der Fallback für Drag-Quellen, die
/// keinen `public.file-url`-Typ auf die Pasteboard legen; bei den heutigen
/// nativen Drags sind die URL-Repräsentationen bereits enthalten.
@MainActor
enum DocumentViewerReferenceResolution {

    static func fileURLs(
        for reference: DraggedAssetReference,
        projectManager: ProjectManager
    ) -> [URL] {
        guard let client = projectManager.clients.first(where: { $0.id == reference.clientID }),
              let project = client.projects.first(where: { $0.id == reference.sourceProjectID }) else {
            return []
        }

        var urls: [URL] = []

        func appendAsset(_ asset: ProjectAsset) {
            switch asset.type {
            case .file:
                if let url = FileSystemService.shared.assetURL(
                    for: asset,
                    clientName: client.name,
                    projectName: project.name
                ) {
                    urls.append(url)
                }
            case .link:
                // Links sind keine Dokumentdateien; der Viewer zeigt Dateien.
                break
            case .folder:
                for child in asset.children ?? [] {
                    appendAsset(child)
                }
            }
        }

        for assetID in reference.assetIDs {
            if let asset = projectManager.findAsset(by: assetID, in: project.assets) {
                appendAsset(asset)
            }
        }
        return urls
    }
}

// MARK: - Zusammenführen eines späten Restores

/// Hält die während eines laufenden Restores entstandenen lokalen
/// Änderungen, bis die gespeicherte Basis eingetroffen ist.
///
/// Der Typ ist bewusst `@MainActor` und wird vom Lade-Task STARK gehalten:
/// Auch wenn `ProjectDetailView` und der Workspace längst verschwunden sind,
/// kann der Task damit noch `Basis + lokale Änderungen` in den langlebigen
/// Store schreiben.
@MainActor
private final class PendingSessionRestore {
    let clientID: UUID
    let projectID: UUID
    let store: any DocumentViewerSessionStoring
    let generation: UInt64

    /// `false`, sobald die Ansicht verlassen wurde. Dann werden keine
    /// UI-Werte mehr angewendet, aber das Zusammenführen läuft weiter.
    private(set) var isAttached = true

    private(set) var added: [DocumentViewerItem] = []
    private(set) var removed: Set<UUID> = []
    private var viewports: [UUID: DocumentViewerViewportState] = [:]
    private var bookmarks: [UUID: Data] = [:]

    init(clientID: UUID, projectID: UUID,
         store: any DocumentViewerSessionStoring, generation: UInt64) {
        self.clientID = clientID
        self.projectID = projectID
        self.store = store
        self.generation = generation
    }

    var hadLocalChanges: Bool { !added.isEmpty || !removed.isEmpty }
    var hasLocalChanges: Bool { hadLocalChanges }

    func detach() { isAttached = false }

    func noteAdded(_ item: DocumentViewerItem) {
        added.removeAll { $0.id == item.id }
        added.append(item)
        removed.remove(item.id)
    }

    func noteRemoved(_ id: UUID) {
        if let index = added.firstIndex(where: { $0.id == id }) {
            added.remove(at: index)
        } else {
            // Ein gespeicherter Viewer wurde geschlossen: beim
            // Zusammenführen auslassen.
            removed.insert(id)
        }
        viewports[id] = nil
        bookmarks[id] = nil
    }

    func updateAddedItem(id: UUID, frame: CGRect? = nil, zOrder: Int? = nil) {
        guard let index = added.firstIndex(where: { $0.id == id }) else { return }
        if let frame { added[index].frame = frame }
        if let zOrder { added[index].zOrder = zOrder }
    }

    func recordViewport(_ viewport: DocumentViewerViewportState, for id: UUID) {
        viewports[id] = viewport
    }

    func recordBookmark(_ bookmark: Data, for id: UUID) {
        bookmarks[id] = bookmark
    }

    /// Basis-Sitzung plus lokale Änderungen. Die Basis behält ihre
    /// Reihenfolge und Geometrie; lokale Viewer werden dahinter einsortiert.
    func mergedSession(base: DocumentViewerPreparedSession?) -> DocumentViewerSavedSession {
        var saved: [DocumentViewerSavedItem] = []
        for prepared in (base?.items ?? []).sorted(by: { $0.item.zOrder < $1.item.zOrder }) {
            guard !removed.contains(prepared.item.id) else { continue }
            saved.append(DocumentViewerSavedItem(
                id: prepared.item.id,
                url: prepared.resolvedURL,
                bookmark: prepared.item.bookmark,
                frame: prepared.item.frame,
                zOrder: saved.count + 1,
                viewport: prepared.item.viewport))
        }
        for item in added.sorted(by: { $0.zOrder < $1.zOrder }) {
            saved.append(DocumentViewerSavedItem(
                id: item.id,
                url: item.url,
                bookmark: bookmarks[item.id],
                frame: item.frame,
                zOrder: saved.count + 1,
                viewport: viewports[item.id]))
        }
        return DocumentViewerSavedSession(items: saved, scrollOffset: base?.scrollOffset)
    }

    /// Wird gerufen, wenn die Ansicht nicht mehr da ist (oder eine andere
    /// Sitzung inzwischen aktiv ist). Schreibt NUR dann, wenn tatsächlich
    /// lokale Änderungen vorliegen – sonst bliebe die vorhandene Datei
    /// unangetastet. Ein Ladefehler wird nicht durch einen Teilstand
    /// verdeckt.
    static func persist(outcome: DocumentViewerSessionLoadOutcome,
                        pending: PendingSessionRestore) {
        guard pending.hasLocalChanges else { return }
        if case .failed = outcome { return }
        let merged = pending.mergedSession(base: outcome.preparedSession)
        pending.store.save(merged, clientID: pending.clientID, projectID: pending.projectID)
    }
}
