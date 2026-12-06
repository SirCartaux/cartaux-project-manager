import Foundation
import CoreGraphics
import Testing
@testable import Cartaux_Project_Manager

/// Deterministische Mikromessungen für die umgebauten Navigationspfade.
///
/// ⚠️ Diese Werte sind KEINE Instruments-/Frame-Messung. Sie messen die
/// reine App-Code-Arbeit der betroffenen Pfade (Projektion, Snapshot-Lookup,
/// Suspend/Writer). Sichtbare Hitches und SwiftUI-Layoutarbeit müssen
/// getrennt mit Instruments geprüft werden.
@Suite(.serialized)
@MainActor
struct NavigationMeasurementTests {

    private struct Samples {
        var values: [Double] = []
        mutating func add(_ duration: Duration) {
            values.append(Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1_000_000_000_000_000)
        }
        var p50: Double { percentile(0.5) }
        var p95: Double { percentile(0.95) }
        var max: Double { values.max() ?? 0 }
        private func percentile(_ q: Double) -> Double {
            guard !values.isEmpty else { return 0 }
            let sorted = values.sorted()
            let index = min(sorted.count - 1, Int(Double(sorted.count - 1) * q))
            return sorted[index]
        }
        var summary: String {
            String(format: "p50=%.2fms p95=%.2fms max=%.2fms (n=%d)",
                   p50, p95, max, values.count)
        }
    }

    private func measure(_ iterations: Int, _ body: () -> Void) -> Samples {
        var samples = Samples()
        for _ in 0..<iterations {
            let clock = ContinuousClock()
            let duration = clock.measure(body)
            samples.add(duration)
        }
        return samples
    }

    /// Schreibt die Messwerte zusätzlich in eine Datei: Swift Testing fängt
    /// `print` ein, und die Zahlen sollen im Abschlussbericht nachvollziehbar
    /// sein. Kein Main-Thread-Logging im Produktivpfad – nur hier im Test.
    private func report(_ line: String) {
        print(line)
        let path = ProcessInfo.processInfo.environment["CPM_MEASUREMENT_FILE"]
            ?? "/tmp/cpm-navigation-measurements.txt"
        let url = URL(fileURLWithPath: path)
        let data = Data((line + "\n").utf8)
        if FileManager.default.fileExists(atPath: path),
           let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    // MARK: - Projektliste: Sortieren + Gruppieren

    private func makeLargeClient() -> Client {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let projects = (0..<700).map { index in
            Project(name: "Projekt \(index % 97)", projectDate: base.addingTimeInterval(-Double(index) * 3600))
        }
        let invoices = (0..<150).map { index in
            Invoice(number: "R-\(index)", date: base.addingTimeInterval(Double(index) * 1800),
                    recipientName: "", recipientStreet: "", recipientPostalCode: "", recipientCity: "",
                    issuerName: "", issuerStreet: "", issuerPostalCode: "", issuerCity: "",
                    lineItems: [], paymentDetails: InvoicePaymentDetails(type: .bankTransfer))
        }
        let money = (0..<150).map { index in
            MoneyEntry(date: base.addingTimeInterval(Double(index) * 900), amount: Double(index), source: .cash)
        }
        return Client(name: "Measure", projects: projects, invoices: invoices, moneyEntries: money)
    }

    /// Die FRÜHERE Projektion: Gesamtliste sortieren, gruppieren und jede
    /// Tagesgruppe erneut sortieren.
    private func legacyProjection(client: Client, settings: ListSettings,
                                  calendar: Calendar) -> Int {
        var allItems: [ProjectListItem] = client.projects.map(ProjectListItem.project)
            + client.invoices.map(ProjectListItem.invoice)
            + client.moneyEntries.map(ProjectListItem.moneyEntry)
        if settings.hideInactiveProjects {
            allItems = allItems.filter {
                if case .project(let project) = $0 { return project.effectiveIsActive }
                return true
            }
        }
        let sorted = allItems.sorted {
            ProjectListSnapshotBuilder.isOrderedBefore($0, $1, order: settings.projectSortOrder)
        }
        let grouped = Dictionary(grouping: sorted) { calendar.startOfDay(for: $0.sortDate) }
        return grouped.map { _, items in
            items.sorted {
                ProjectListSnapshotBuilder.isOrderedBefore($0, $1, order: settings.projectSortOrder)
            }
        }.sorted { $0.count < $1.count }.count
    }

    /// Nur bei ausdrücklich aktivierter Messung (`CPM_MEASUREMENTS=1` bzw.
    /// `TEST_RUNNER_CPM_MEASUREMENTS=1`): Der Lauf legt große Fixtures an und
    /// würde parallel laufende Cache-Tests unter Speicherdruck bringen.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CPM_MEASUREMENTS"] == "1"))
    func projectListProjectionBeforeAfter() {
        let client = makeLargeClient()
        let calendar = Calendar(identifier: .gregorian)
        let settings = ListSettings()
        let iterations = 40

        let legacy = measure(iterations) {
            _ = legacyProjection(client: client, settings: settings, calendar: calendar)
        }
        let current = measure(iterations) {
            _ = ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: calendar)
        }
        report("MESSUNG Projektliste (1.000 Einträge) vorher: \(legacy.summary)")
        report("MESSUNG Projektliste (1.000 Einträge) nachher: \(current.summary)")
        #expect(current.p95 <= legacy.p95 * 1.15,
                "The single-sort builder must not be slower than the previous double sort")
    }

    @Test func cachedListLookupReplacesRecurringProjection() {
        let client = makeLargeClient()
        let settings = ListSettings()
        let store = ProjectListSnapshotStore()
        let key = ProjectListSnapshotStore.Key.make(
            clientID: client.id, dataRevision: 1, settings: settings)

        let first = measure(1) {
            _ = store.snapshot(for: key) {
                ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: .current)
            }
        }
        let cached = measure(200) {
            _ = store.snapshot(for: key) {
                ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: .current)
            }
        }
        report("MESSUNG Listen-Snapshot erster Aufbau: \(first.summary)")
        report("MESSUNG Listen-Snapshot Cache-Treffer: \(cached.summary)")
        #expect(store.computationCount == 1)
        #expect(cached.p95 < 0.5, "A cached list lookup must be a pure memory read")
    }

    /// Der reine Auswahl-Handler: Doppelklick-Erkennung plus (im echten
    /// Pfad) ein Cache-Lookup. Zielwert ist p95 < 5 ms.
    @Test func clickHandlerCoreWorkStaysWithinBudget() {
        var detector = ClickSequenceDetector()
        let target = UUID()
        var date = Date(timeIntervalSince1970: 1_790_000_000)
        var samples = Samples()
        for _ in 0..<300 {
            let clock = ContinuousClock()
            let duration = clock.measure {
                _ = detector.register(target: target, event: nil, now: date)
            }
            samples.add(duration)
            date = date.addingTimeInterval(1) // keine Doppelklick-Erkennung
        }
        report("MESSUNG Auswahl-Handler-Kern: \(samples.summary)")
        #expect(samples.p95 < 5, "The selection handler core must stay below the 5 ms budget")
    }

    /// Baut die Einträge für ein großes Projekt (1.000 bzw. 10.000 Assets).
    private func makeAssetEntries(_ count: Int) -> [ProjectDetailView.AssetFlowEntry] {
        var assets: [ProjectAsset] = []
        assets.reserveCapacity(count)
        for index in 0..<count {
            assets.append(ProjectAsset(title: "Asset \(index)", type: .file))
        }
        var entries: [ProjectDetailView.AssetFlowEntry] = [.premiere]
        entries.append(contentsOf: assets.map { .asset($0, inheritedTint: nil, siblings: assets) })
        entries.append(.addButton)
        return entries
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CPM_MEASUREMENTS"] == "1"))
    func assetPackingAtOneThousandAndTenThousandAssets() {
        for count in [1_000, 10_000] {
            let entries = makeAssetEntries(count)
            let clock = ContinuousClock()

            // Kalt: Titelbreiten sind noch nicht gemessen.
            let cold = clock.measure {
                _ = ProjectDetailView.packAssetFlowRows(entries: entries, width: 900,
                                                        addButtonWidth: 36, spacing: 12)
            }
            // Warm: Breiten sind im Snapshot vorbereitet (wie im echten
            // Pfad), es wird nur noch gepackt.
            let widths = entries.map { ProjectDetailView.assetFlowEntryWidth($0, addButtonWidth: 36) }
            let warmSamples = measure(20) {
                _ = ProjectDetailView.packAssetFlowRows(entries: entries, widths: widths, width: 900,
                                                        addButtonWidth: 36, spacing: 12)
            }
            // Referenz: der alte Weg, der die Breiten bei JEDEM Packen
            // erneut nachschlägt.
            let lookupSamples = measure(5) {
                _ = ProjectDetailView.packAssetFlowRows(entries: entries, width: 900,
                                                        addButtonWidth: 36, spacing: 12)
            }
            report("MESSUNG Assetlayout \(count) Assets – kalt (inkl. erster Textmessung): \(cold)")
            report("MESSUNG Assetlayout \(count) Assets – warm, mit vorbereiteten Breiten: \(warmSamples.summary)")
            report("MESSUNG Assetlayout \(count) Assets – warm, Breiten pro Durchlauf nachgeschlagen (alt): \(lookupSamples.summary)")
        }
    }

    // MARK: - Viewer: Suspend ohne Writer-Barriere

    @Test func suspendBeforeAfterAgainstASlowWriter() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-measure-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentViewerSessionStore(directory: root) { data, url in
            Thread.sleep(forTimeInterval: 0.03) // simuliert eine langsame Platte
            try DocumentViewerSessionWriter.defaultSink(data, url)
        }
        let workspace = DocumentViewerWorkspace()
        workspace.restoreSession(clientID: UUID(), projectID: UUID(), store: store)
        await workspace.waitForPendingRestore()
        workspace.addViewers(for: (0..<3).map { URL(fileURLWithPath: "/tmp/doc\($0).png") })

        // ALT: die frühere Barriere `queue.sync {}` nach dem Vormerken.
        let oldClock = ContinuousClock()
        let old = oldClock.measure {
            workspace.saveSession()
            store.flushSynchronously()
        }

        // NEU: Suspendieren ohne Warten.
        let newClock = ContinuousClock()
        let new = newClock.measure {
            workspace.suspendSession()
        }
        report("MESSUNG Viewer-Suspend bei 30 ms langsamem Write, alte Barriere: \(old)")
        report("MESSUNG Viewer-Suspend ohne Warten (neu): \(new)")

        let oldMilliseconds = Double(old.components.seconds) * 1_000
            + Double(old.components.attoseconds) / 1_000_000_000_000_000
        let newMilliseconds = Double(new.components.seconds) * 1_000
            + Double(new.components.attoseconds) / 1_000_000_000_000_000
        #expect(oldMilliseconds >= 25, "The previous barrier really waited for the writer")
        #expect(newMilliseconds < 10, "suspendSession must not wait for disk I/O")
        await store.flush()
    }

    @Test func warmSessionRestoreIsMemoryOnly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-measure-warm-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let client = UUID(), project = UUID()
        let store = DocumentViewerSessionStore(directory: root)
        let writer = DocumentViewerWorkspace()
        writer.restoreSession(clientID: client, projectID: project, store: store)
        await writer.waitForPendingRestore()
        writer.addViewers(for: (0..<5).map { URL(fileURLWithPath: "/tmp/warm\($0).pdf") })
        writer.suspendSession()
        await store.flush()

        // Kalt: frischer Store, Disk + Decode + Bookmark-Auflösung.
        let coldStore = DocumentViewerSessionStore(directory: root)
        let coldWorkspace = DocumentViewerWorkspace()
        let coldStart = ContinuousClock.now
        coldWorkspace.restoreSession(clientID: client, projectID: project, store: coldStore)
        let coldReturn = coldStart.duration(to: .now)
        await coldWorkspace.waitForPendingRestore()
        let coldComplete = coldStart.duration(to: .now)
        #expect(coldWorkspace.items.count == 5)

        // Warm: neuer Workspace, ABER derselbe Store (Cache-Treffer).
        let warmWorkspace = DocumentViewerWorkspace()
        let warmClock = ContinuousClock()
        let warm = warmClock.measure {
            warmWorkspace.restoreSession(clientID: client, projectID: project, store: coldStore)
        }
        report("MESSUNG Restore kalt – Rückkehr ohne Warten: \(coldReturn)")
        report("MESSUNG Restore kalt – bis fertig: \(coldComplete)")
        report("MESSUNG Restore warm (Cache-Treffer): \(warm)")
        #expect(warmWorkspace.items.count == 5)
        let warmMilliseconds = Double(warm.components.seconds) * 1_000
            + Double(warm.components.attoseconds) / 1_000_000_000_000_000
        #expect(warmMilliseconds < 5, "A warm restore must only apply memory values")
        _ = warmWorkspace
    }

    @Test func sessionCacheStaysBoundedAcrossManyVisits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CPM-measure-bound-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentViewerSessionStore(directory: root)
        let session = DocumentViewerSavedSession(items: [
            DocumentViewerSavedItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/a.txt"),
                frame: CGRect(x: 10, y: 10, width: 200, height: 200), zOrder: 1)
        ])
        for _ in 0..<300 {
            store.save(session, clientID: UUID(), projectID: UUID())
        }
        #expect(store.cachedSessionCount <= 128, "The session cache must stay bounded")
        await store.flush()
    }
}
