import Foundation
import Testing
@testable import Cartaux_Project_Manager

/// Asset-Anordnung: Packen, Snapshot-Schlüssel und Invalidierung.
@Suite(.serialized)
@MainActor
struct AssetLayoutSnapshotTests {

    private func makeEntries(count: Int = 12) -> [ProjectDetailView.AssetFlowEntry] {
        let assets = (0..<count).map { index in
            ProjectAsset(title: "Asset \(index)", type: .file)
        }
        var entries: [ProjectDetailView.AssetFlowEntry] = [.premiere]
        entries.append(contentsOf: assets.map { .asset($0, inheritedTint: nil, siblings: assets) })
        entries.append(.addButton)
        return entries
    }

    private func prepared(_ count: Int) -> AssetLayoutSnapshotStore.PreparedEntries {
        let entries = makeEntries(count: count)
        let widths = entries.map { ProjectDetailView.assetFlowEntryWidth($0, addButtonWidth: 0) }
        return AssetLayoutSnapshotStore.PreparedEntries(entries: entries, widths: widths)
    }

    private func width(of entry: ProjectDetailView.AssetFlowEntry,
                       addButtonWidth: CGFloat) -> CGFloat {
        ProjectDetailView.assetFlowEntryWidth(entry, addButtonWidth: addButtonWidth)
    }

    @Test func packingKeepsOrderAndNeverOverflowsARow() {
        let entries = makeEntries()
        for width: CGFloat in [180, 320, 900] {
            let rows = ProjectDetailView.packAssetFlowRows(
                entries: entries, width: width, addButtonWidth: 36, spacing: 12)
            #expect(rows.flatMap(\.entries).map(\.id) == entries.map(\.id),
                    "Packing must not reorder or drop entries (width \(width))")
            for row in rows {
                let rowWidth = row.entries.reduce(CGFloat(0)) {
                    $0 + self.width(of: $1, addButtonWidth: 36)
                } + CGFloat(max(0, row.entries.count - 1)) * 12
                if row.entries.count > 1 {
                    #expect(rowWidth <= width,
                            "A multi-entry row must fit the available width (\(rowWidth) > \(width))")
                }
            }
        }
    }

    @Test func narrowerWidthOnlyChangesTheLineBreaks() {
        let entries = makeEntries()
        let wide = ProjectDetailView.packAssetFlowRows(
            entries: entries, width: 900, addButtonWidth: 36, spacing: 12)
        let narrow = ProjectDetailView.packAssetFlowRows(
            entries: entries, width: 220, addButtonWidth: 36, spacing: 12)
        #expect(wide.count < narrow.count)
        #expect(wide.flatMap(\.entries).map(\.id) == narrow.flatMap(\.entries).map(\.id))
    }

    // MARK: - Snapshot-Cache

    private static let fixtureClientID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private static let fixtureProjectID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    private func key(dataRevision: UInt64,
                     search: String = "",
                     pending: [PendingAssetPlaceholder] = []) -> AssetLayoutSnapshotStore.EntriesKey {
        AssetLayoutSnapshotStore.EntriesKey(
            clientID: Self.fixtureClientID, projectID: Self.fixtureProjectID,
            dataRevision: dataRevision, searchQuery: search, pendingExports: pending)
    }

    @Test func identicalInputsComputeEntriesOnce() {
        let store = AssetLayoutSnapshotStore()
        let entryKey = key(dataRevision: 4)
        _ = store.entries(for: entryKey) { self.prepared(3) }
        _ = store.entries(for: entryKey) { self.prepared(9) }
        #expect(store.entryComputationCount == 1,
                "Selection/hover must not trigger another data projection")

        // Datenänderung (gleiche Anzahl!) invalidiert.
        _ = store.entries(for: key(dataRevision: 5)) { self.prepared(3) }
        #expect(store.entryComputationCount == 2)

        // Suchtext invalidiert.
        _ = store.entries(for: key(dataRevision: 5, search: "abc")) { self.prepared(1) }
        #expect(store.entryComputationCount == 3)
    }

    @Test func widthChangeRepacksWithoutRecomputingEntries() {
        let store = AssetLayoutSnapshotStore()
        let entriesKey = key(dataRevision: 9)
        let prepared = store.entries(for: entriesKey) { self.prepared(12) }
        let entries = prepared.entries
        let narrow = AssetLayoutSnapshotStore.RowsKey(
            entries: entriesKey, widthHalfPoints: 400, addButtonHalfPoints: 72)
        let wide = AssetLayoutSnapshotStore.RowsKey(
            entries: entriesKey, widthHalfPoints: 1600, addButtonHalfPoints: 72)

        _ = store.rows(for: narrow) {
            ProjectDetailView.packAssetFlowRows(entries: entries, width: 200,
                                                addButtonWidth: 36, spacing: 12)
        }
        _ = store.rows(for: wide) {
            ProjectDetailView.packAssetFlowRows(entries: entries, width: 800,
                                                addButtonWidth: 36, spacing: 12)
        }
        #expect(store.entryComputationCount == 1)
        #expect(store.rowComputationCount == 2)
        #expect(narrow != wide)
    }

    @Test func pendingExportsArePartOfTheKey() {
        let placeholder = PendingAssetPlaceholder(
            url: URL(fileURLWithPath: "/tmp/export.mov"),
            clientFolderName: "Kunde", projectFolderName: "Projekt", fileName: "export.mov")
        let without = key(dataRevision: 1)
        let with = key(dataRevision: 1, pending: [placeholder])
        #expect(without != with)
    }

    @Test func snapshotStoreStaysBounded() {
        let store = AssetLayoutSnapshotStore()
        for revision in 0..<20 {
            _ = store.entries(for: key(dataRevision: UInt64(revision))) {
                self.prepared(1)
            }
        }
        // Wiederholtes Durchklicken darf nicht unbegrenzt wachsen: der
        // älteste Stand ist verdrängt, ein erneuter Zugriff rechnet neu.
        let before = store.entryComputationCount
        _ = store.entries(for: key(dataRevision: 0)) { self.prepared(1) }
        #expect(store.entryComputationCount == before + 1)
    }
}
