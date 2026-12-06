import Foundation

/// Eine vorbereitete Tagesgruppe der Projektliste.
///
/// Bewusst ein Wert und kein View-Zustand: Die Gruppierung wird EINMAL
/// berechnet und danach nur noch gelesen. Eine reine Auswahl-, Hover- oder
/// Puls-Änderung darf sie nicht erneut auslösen.
struct ProjectListDayGroup: Identifiable {
    /// `nil` bedeutet „keine Tagesüberschrift“ (Gruppierung ausgeschaltet).
    let day: Date?
    let items: [ProjectListItem]

    var id: Date? { day }
}

/// Reine, testbare Berechnung der Projektliste (Sortierung + Gruppierung).
///
/// Bewusst frei von SwiftUI, `ProjectManager` und Settings-Singletons: Der
/// Aufrufer übergibt die Werte, das Ergebnis ist damit in Tests exakt
/// reproduzierbar.
enum ProjectListSnapshotBuilder {

    /// Baut die Gruppen aus den Rohdaten eines Kunden.
    ///
    /// GEÄNDERT (Performance): Es wird nur noch EINMAL sortiert. Die frühere
    /// Version sortierte die Gesamtliste und anschließend jede Tagesgruppe
    /// erneut. Da `Dictionary(grouping:)` die Eingabereihenfolge innerhalb
    /// einer Gruppe erhält, ist die zweite Sortierung nachweislich dieselbe
    /// Reihenfolge – sie entfällt, ohne das Ergebnis zu verändern (per
    /// Vergleichstest abgesichert).
    static func build(client: Client,
                      settings: ListSettings,
                      calendar: Calendar) -> [ProjectListDayGroup] {
        var allItems: [ProjectListItem] = client.projects.map(ProjectListItem.project)
            + client.invoices.map(ProjectListItem.invoice)
            + client.moneyEntries.map(ProjectListItem.moneyEntry)

        // Inaktive Projekte ausblenden. Nur PROJEKTE haben diesen Zustand –
        // Rechnungen und Geldeintragungen bleiben immer sichtbar.
        if settings.hideInactiveProjects {
            allItems = allItems.filter { item in
                if case .project(let project) = item { return project.effectiveIsActive }
                return true
            }
        }

        let sorted = allItems.sorted { lhs, rhs in
            isOrderedBefore(lhs, rhs, order: settings.projectSortOrder)
        }

        guard settings.groupProjectsByDate else {
            return [ProjectListDayGroup(day: nil, items: sorted)]
        }

        // Reihenfolge der Tage aus der bereits sortierten Liste übernehmen:
        // Dadurch bleibt die Tagesfolge genau dieselbe wie bisher.
        var byDay: [Date: [ProjectListItem]] = [:]
        var dayOrder: [Date] = []
        for item in sorted {
            let day = calendar.startOfDay(for: item.sortDate)
            if byDay[day] == nil { dayOrder.append(day) }
            byDay[day, default: []].append(item)
        }

        let groups = dayOrder.map { ProjectListDayGroup(day: $0, items: byDay[$0] ?? []) }
        return groups.sorted { lhs, rhs in
            // Die Tagesgruppen laufen in dieselbe Richtung wie die
            // Einstellung: „Älteste zuerst“ dreht also nicht nur die Zeilen
            // INNERHALB eines Tages, sondern auch die Tagesfolge.
            guard let lhsDay = lhs.day, let rhsDay = rhs.day else { return false }
            return settings.projectSortOrder.showsNewestDayFirst ? lhsDay > rhsDay : lhsDay < rhsDay
        }
    }

    /// Der gemeinsame Vergleich für alle fünf Sortierungen. Bewusst EINE
    /// Funktion statt eines Comparators pro Sortierung an mehreren Stellen –
    /// sonst könnten die Reihenfolgen auseinanderlaufen.
    static func isOrderedBefore(_ lhs: ProjectListItem, _ rhs: ProjectListItem,
                                order: ProjectSortOrder) -> Bool {
        switch order {
        case .dateNewestFirst:
            if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
            return lhs.sortName.localizedStandardCompare(rhs.sortName) == .orderedAscending
        case .dateOldestFirst:
            if lhs.sortDate != rhs.sortDate { return lhs.sortDate < rhs.sortDate }
            return lhs.sortName.localizedStandardCompare(rhs.sortName) == .orderedAscending
        case .nameAscending:
            let comparison = lhs.sortName.localizedStandardCompare(rhs.sortName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.sortDate > rhs.sortDate
        case .nameDescending:
            let comparison = lhs.sortName.localizedStandardCompare(rhs.sortName)
            if comparison != .orderedSame { return comparison == .orderedDescending }
            return lhs.sortDate > rhs.sortDate
        case .mostAssets:
            if lhs.sortCount != rhs.sortCount { return lhs.sortCount > rhs.sortCount }
            return lhs.sortDate > rhs.sortDate
        }
    }
}

/// Begrenzter Zwischenspeicher für fertige Projektlisten-Snapshots.
///
/// Der Typ ist bewusst NICHT `@Observable`: Ein Cache-Treffer darf keine
/// View-Invalidierung auslösen. Der Schlüssel enthält alles, was die
/// Ausgabe verändern kann – insbesondere den konservativen
/// `ProjectManager.dataRevision`, damit Umbenennen, Datums- oder
/// Statuswechsel auch bei GLEICHER Anzahl ungültig machen.
@MainActor
final class ProjectListSnapshotStore {

    static let shared = ProjectListSnapshotStore()

    struct Key: Hashable {
        let clientID: UUID
        let dataRevision: UInt64
        let sortOrder: ProjectSortOrder
        let groupByDate: Bool
        let hideInactiveProjects: Bool
        let calendarIdentifier: String
        let timeZoneIdentifier: String
        let localeIdentifier: String
        let firstWeekday: Int
        let minimumDaysInFirstWeek: Int

        /// EINE Stelle für den Schlüssel – die View und die Tests benutzen
        /// denselben Bau, damit sie nicht auseinanderlaufen können.
        static func make(clientID: UUID,
                         dataRevision: UInt64,
                         settings: ListSettings,
                         calendar: Calendar = .current,
                         locale: Locale = .current) -> Key {
            Key(
                clientID: clientID,
                dataRevision: dataRevision,
                sortOrder: settings.projectSortOrder,
                groupByDate: settings.groupProjectsByDate,
                hideInactiveProjects: settings.hideInactiveProjects,
                calendarIdentifier: String(describing: calendar.identifier),
                timeZoneIdentifier: calendar.timeZone.identifier,
                localeIdentifier: locale.identifier,
                firstWeekday: calendar.firstWeekday,
                minimumDaysInFirstWeek: calendar.minimumDaysInFirstWeek
            )
        }
    }

    private var cache: [Key: [ProjectListDayGroup]] = [:]
    private var order: [Key] = []
    private let limit = 8

    /// Diagnosezähler: Wie oft wurde tatsächlich neu gruppiert? Tests
    /// prüfen den Vertrag „Auswahl löst keine neue Projektion aus“.
    private(set) var computationCount = 0

    func snapshot(for key: Key, build: () -> [ProjectListDayGroup]) -> [ProjectListDayGroup] {
        if let cached = cache[key] { return cached }
        computationCount += 1
        NavigationSignpost.event("projectListSnapshotComputed")
        let groups = build()
        if cache[key] == nil { order.append(key) }
        cache[key] = groups
        if order.count > limit {
            let overflow = order.count - limit
            for old in order.prefix(overflow) { cache[old] = nil }
            order.removeFirst(overflow)
        }
        return groups
    }

    /// Verwirft alle Snapshots (z. B. für einen vollständigen Neuladen).
    func invalidateAll() {
        cache.removeAll()
        order.removeAll()
    }
}
