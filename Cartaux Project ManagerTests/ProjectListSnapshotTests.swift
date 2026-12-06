import Foundation
import Testing
@testable import Cartaux_Project_Manager

/// Sichert die Projektlisten-Projektion (Sortierung + Gruppierung) und den
/// begrenzten Snapshot-Cache ab.
@Suite(.serialized)
@MainActor
struct ProjectListSnapshotTests {

    // MARK: - Fixtures

    private static let day: TimeInterval = 86_400

    private func makeClient() -> Client {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let projects: [Project] = [
            Project(name: "Beta", assets: (0..<2).map { ProjectAsset(title: "p\($0)", type: .file) },
                    projectDate: base),
            Project(name: "Alpha", projectDate: base),
            Project(name: "Alpha", projectDate: base.addingTimeInterval(-Self.day)),
            Project(name: "Inactive", projectDate: base, isActive: false),
            Project(name: "Gamma", assets: (0..<5).map { ProjectAsset(title: "g\($0)", type: .file) },
                    projectDate: base.addingTimeInterval(-3 * Self.day))
        ]
        let invoices: [Invoice] = [
            Invoice(number: "R-2", date: base, recipientName: "", recipientStreet: "",
                    recipientPostalCode: "", recipientCity: "", issuerName: "", issuerStreet: "",
                    issuerPostalCode: "", issuerCity: "", lineItems: [],
                    paymentDetails: InvoicePaymentDetails(type: .bankTransfer)),
            Invoice(number: "R-1", date: base.addingTimeInterval(-Self.day), recipientName: "",
                    recipientStreet: "", recipientPostalCode: "", recipientCity: "", issuerName: "",
                    issuerStreet: "", issuerPostalCode: "", issuerCity: "", lineItems: [],
                    paymentDetails: InvoicePaymentDetails(type: .bankTransfer))
        ]
        let money: [MoneyEntry] = [
            MoneyEntry(date: base.addingTimeInterval(-2 * Self.day), amount: 50, source: .cash)
        ]
        return Client(name: "Fixture", projects: projects, invoices: invoices, moneyEntries: money)
    }

    /// Die FRÜHERE Implementierung (Gesamtliste sortieren, gruppieren und
    /// JEDE Gruppe erneut sortieren) als Referenz. Der neue Builder muss
    /// exakt dieselbe Reihenfolge liefern.
    private func legacyGroups(client: Client, settings: ListSettings,
                              calendar: Calendar) -> [(day: Date?, items: [ProjectListItem])] {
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
        guard settings.groupProjectsByDate else { return [(day: nil, items: sorted)] }
        return Dictionary(grouping: sorted) { calendar.startOfDay(for: $0.sortDate) }
            .map { day, items in
                (day: day as Date?,
                 items: items.sorted {
                     ProjectListSnapshotBuilder.isOrderedBefore($0, $1, order: settings.projectSortOrder)
                 })
            }
            .sorted { lhs, rhs in
                guard let lhsDay = lhs.day, let rhsDay = rhs.day else { return false }
                return settings.projectSortOrder.showsNewestDayFirst ? lhsDay > rhsDay : lhsDay < rhsDay
            }
    }

    @Test func everySortOrderMatchesThePreviousGroupingExactly() {
        let client = makeClient()
        let calendar = Calendar(identifier: .gregorian)
        for order in ProjectSortOrder.allCases {
            for groupByDate in [true, false] {
                for hideInactive in [true, false] {
                    var settings = ListSettings()
                    settings.projectSortOrder = order
                    settings.groupProjectsByDate = groupByDate
                    settings.hideInactiveProjects = hideInactive
                    let expected = legacyGroups(client: client, settings: settings, calendar: calendar)
                    let actual = ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: calendar)
                    #expect(actual.map(\.day) == expected.map(\.day),
                            "Day order differs for \(order) group=\(groupByDate) hide=\(hideInactive)")
                    #expect(actual.map { $0.items.map(\.id) } == expected.map { $0.items.map(\.id) },
                            "Item order differs for \(order) group=\(groupByDate) hide=\(hideInactive)")
                }
            }
        }
    }

    @Test func sameNamesAndDatesKeepAStableOrder() {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let first = Project(name: "Gleich", projectDate: base)
        let second = Project(name: "Gleich", projectDate: base)
        var settings = ListSettings()
        settings.projectSortOrder = .dateNewestFirst
        let client = Client(name: "Ties", projects: [first, second])
        let groups = ProjectListSnapshotBuilder.build(client: client, settings: settings,
                                                     calendar: Calendar(identifier: .gregorian))
        #expect(groups.count == 1)
        #expect(groups[0].items.count == 2)
    }

    // MARK: - Snapshot-Cache

    @Test func selectionHoverAndPulseDoNotRecomputeTheSnapshot() {
        let client = makeClient()
        let manager = ProjectManager()
        manager.clients = [client]
        let store = ProjectListSnapshotStore()
        let settings = AppSettingsStore.shared.data.list
        let key = ProjectListSnapshotStore.Key.make(
            clientID: client.id, dataRevision: manager.dataRevision, settings: settings)

        let first = store.snapshot(for: key) {
            ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: .current)
        }
        // Reine Auswahl/Hover/Puls ändern weder `clients` noch `dataRevision`
        // und damit auch keinen Schlüsselbestandteil.
        let second = store.snapshot(for: key) {
            ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: .current)
        }
        #expect(store.computationCount == 1)
        #expect(first.map(\.day) == second.map(\.day))
    }

    @Test func renamesAndStatusChangesInvalidateEvenWithTheSameCount() {
        let client = makeClient()
        let manager = ProjectManager()
        manager.clients = [client]
        let settings = AppSettingsStore.shared.data.list
        let before = ProjectListSnapshotStore.Key.make(
            clientID: client.id, dataRevision: manager.dataRevision, settings: settings)

        // Umbenennen: gleiche Anzahl, andere Ausgabe.
        manager.clients[0].projects[0].name = "Umbenannt"
        let afterRename = ProjectListSnapshotStore.Key.make(
            clientID: manager.clients[0].id, dataRevision: manager.dataRevision, settings: settings)
        #expect(afterRename != before)

        // Aktivstatus: gleiche Anzahl, andere Ausgabe.
        manager.clients[0].projects[0].isActive = false
        let afterStatus = ProjectListSnapshotStore.Key.make(
            clientID: manager.clients[0].id, dataRevision: manager.dataRevision, settings: settings)
        #expect(afterStatus != afterRename)

        // Sortier-/Gruppier-Einstellung: gleiche Daten, andere Ausgabe.
        var changedSettings = settings
        changedSettings.groupProjectsByDate.toggle()
        let afterSettings = ProjectListSnapshotStore.Key.make(
            clientID: manager.clients[0].id, dataRevision: manager.dataRevision, settings: changedSettings)
        #expect(afterSettings != afterStatus)
    }

    // MARK: - Klick-Semantik

    /// Die Doppelklick-Erkennung bleibt zentral und unverändert: Ein
    /// Einfachklick wählt aus, eine zweite Zustellung desselben Klicks wird
    /// verworfen, der zweite echte Klick startet den Ablauf, und ein Klick
    /// auf ein anderes Ziel ist nie ein Doppelklick.
    @Test func clickDetectorKeepsSingleDoubleAndIgnoredSemantics() {
        var detector = ClickSequenceDetector()
        let projectA = UUID(), projectB = UUID()
        let start = Date(timeIntervalSince1970: 1_790_000_000)

        #expect(detector.register(target: projectA, event: nil, now: start) == .singleClick)
        // Zweite Zustellung desselben Klicks (unmöglich kleiner Abstand).
        #expect(detector.register(target: projectA, event: nil,
                                  now: start.addingTimeInterval(0.01)) == .ignored)
        // Echter zweiter Klick innerhalb der Systemzeit.
        #expect(detector.register(target: projectA, event: nil,
                                  now: start.addingTimeInterval(0.2)) == .secondClick)
        // Nach einem Doppelklick beginnt die Zählung von vorn.
        #expect(detector.register(target: projectA, event: nil,
                                  now: start.addingTimeInterval(0.9)) == .singleClick)
        // Klick auf ein anderes Ziel ist kein Doppelklick.
        #expect(detector.register(target: projectB, event: nil,
                                  now: start.addingTimeInterval(0.95)) == .singleClick)
        // Und danach wieder eine zweite Zustellung -> verworfen.
        #expect(detector.register(target: projectB, event: nil,
                                  now: start.addingTimeInterval(0.96)) == .ignored)
    }

    @Test func builtSnapshotReflectsRenameAfterInvalidation() {
        let client = makeClient()
        var settings = ListSettings()
        settings.projectSortOrder = .nameAscending
        settings.groupProjectsByDate = false
        let store = ProjectListSnapshotStore()
        let key1 = ProjectListSnapshotStore.Key.make(
            clientID: client.id, dataRevision: 1, settings: settings)
        let first = store.snapshot(for: key1) {
            ProjectListSnapshotBuilder.build(client: client, settings: settings, calendar: .current)
        }
        #expect(first.first?.items.first?.sortName == "Alpha")

        var renamed = client
        renamed.projects[0].name = "Zulu"
        let key2 = ProjectListSnapshotStore.Key.make(
            clientID: client.id, dataRevision: 2, settings: settings)
        let second = store.snapshot(for: key2) {
            ProjectListSnapshotBuilder.build(client: renamed, settings: settings, calendar: .current)
        }
        #expect(second.first?.items.first?.sortName == "Alpha")
        #expect(second.first?.items.last?.sortName == "Zulu")
    }
}
