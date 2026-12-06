import Foundation

/// Wiederverwendbarer Snapshot der vorbereiteten Asset-Anordnung.
///
/// Der `LazyVStack` verhindert nur, dass *Views* für unsichtbare Zeilen
/// entstehen – nicht die O(n)-Vorarbeit (Filtern, Masterasset-Ausschluss,
/// Flattening, Breitenabfragen, Zeilenpacken), die bisher bei JEDER
/// Auswertung von `ProjectDetailView.body` lief. Dieser Cache hält das
/// Ergebnis projektbezogen fest.
///
/// Bewusst getrennt in zwei Stufen:
/// - **Einträge** hängen an Daten/Revision, Suchtext und laufenden Exporten.
/// - **Zeilen** hängen zusätzlich an der Breite. Eine reine
///   Breitenänderung packt deshalb nur neu, ohne die Einträge (und damit
///   die Textmessungen) erneut zu erzeugen.
@MainActor
final class AssetLayoutSnapshotStore {

    static let shared = AssetLayoutSnapshotStore()

    struct EntriesKey: Hashable {
        let clientID: UUID
        let projectID: UUID
        /// Konservativer Daten-Schlüssel: reagiert auf JEDE Kundenmutation –
        /// also auch auf Umbenennen, Datums-/Statuswechsel und das Auf-/Zu-
        /// klappen eines Ordners, jeweils bei gleicher Asset-Anzahl.
        let dataRevision: UInt64
        let searchQuery: String
        /// Laufende Exporte sind nicht Teil von `dataRevision`; ihre
        /// Identität (inkl. frischer UUID pro Export) gehört deshalb in den
        /// Schlüssel. Fortschrittsbytes stehen bewusst NICHT hier – die
        /// liest nur die einzelne Kachel.
        let pendingExports: [PendingAssetPlaceholder]
    }

    struct RowsKey: Hashable {
        let entries: EntriesKey
        /// Breite in halben Punkten: sub-punktgenaue Fenstergrößen-
        /// Änderungen sollen nicht bei jedem Pixel neu packen.
        let widthHalfPoints: Int
        let addButtonHalfPoints: Int
    }

    /// Fertig projizierte Einträge MIT ihren vorberechneten Breiten.
    ///
    /// Die Trennung ist der Punkt: Eine reine Breitenänderung (Fenster
    /// breiter/schmaler) darf nur das Packen wiederholen, nicht die
    /// Text-/Symbolmessung für alle Assets.
    struct PreparedEntries {
        let entries: [ProjectDetailView.AssetFlowEntry]
        /// Index-gleich zu `entries`; `.addButton` hat 0 und wird beim
        /// Packen durch die gemessene Knopfbreite ersetzt.
        let widths: [CGFloat]
    }

    private var entries: [EntriesKey: PreparedEntries] = [:]
    private var rows: [RowsKey: [ProjectDetailView.AssetFlowRow]] = [:]
    private var entryOrder: [EntriesKey] = []
    private var rowOrder: [RowsKey] = []
    /// Drei Projekte reichen für schnelles Hin und Her; mehr würde bei
    /// 10.000 Assets unnötig Speicher halten.
    private let limit = 3

    /// Diagnosezähler für Tests: „Auswahl/Hover lösen keine neue
    /// Projektion aus“.
    private(set) var entryComputationCount = 0
    private(set) var rowComputationCount = 0

    func entries(for key: EntriesKey,
                 compute: () -> PreparedEntries) -> PreparedEntries {
        if let cached = entries[key] { return cached }
        entryComputationCount += 1
        NavigationSignpost.event("assetEntriesComputed")
        let value = compute()
        if entries[key] == nil { entryOrder.append(key) }
        entries[key] = value
        if entryOrder.count > limit {
            let overflow = entryOrder.count - limit
            for old in entryOrder.prefix(overflow) { entries[old] = nil }
            entryOrder.removeFirst(overflow)
        }
        return value
    }

    func rows(for key: RowsKey,
              compute: () -> [ProjectDetailView.AssetFlowRow]) -> [ProjectDetailView.AssetFlowRow] {
        if let cached = rows[key] { return cached }
        rowComputationCount += 1
        NavigationSignpost.event("assetRowsPacked")
        let value = compute()
        if rows[key] == nil { rowOrder.append(key) }
        rows[key] = value
        if rowOrder.count > limit {
            let overflow = rowOrder.count - limit
            for old in rowOrder.prefix(overflow) { rows[old] = nil }
            rowOrder.removeFirst(overflow)
        }
        return value
    }

    /// Verwirft alle Snapshots (z. B. für einen vollständigen Neuaufbau).
    func invalidateAll() {
        entries.removeAll()
        rows.removeAll()
        entryOrder.removeAll()
        rowOrder.removeAll()
    }
}
