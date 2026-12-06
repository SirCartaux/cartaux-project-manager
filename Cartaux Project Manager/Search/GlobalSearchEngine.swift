import SwiftUI

/// NEU (⌘F, Globale Suche): Ein einzelner Treffer der App-weiten Suche –
/// entweder ein Kunde, ein Projekt, eine Rechnung oder ein Asset
/// innerhalb eines Projekts. Trägt IMMER den zugehörigen `Client` (und
/// bei Projekten/Assets zusätzlich das `Project`) direkt mit, damit sich
/// ein Treffer ohne erneutes Nachschlagen in eine Navigation ummünzen
/// lässt (siehe `ContentView.handleGlobalSearchSelection`).
///
/// Bewusst KEINE automatisch synthetisierte `Hashable`-Konformität:
/// `ProjectAsset` ist nur `Equatable`, nicht `Hashable` (siehe dortiger
/// Kommentar), würde die Synthese also verhindern. Stattdessen wird hier
/// manuell ausschließlich über `id` (String) verglichen/gehasht – für
/// eine reine Anzeige-/Navigations-Identität in `List`/`ForEach` genügt
/// das vollständig.
enum GlobalSearchResult: Identifiable {
    case client(Client)
    case project(Project, client: Client)
    case invoice(Invoice, client: Client)
    case asset(ProjectAsset, project: Project, client: Client)
    // NEU: Direkter Sprung in einen der drei Bibliothek-Bereiche
    // (Musik/Soundeffekte/Medien). Bewusst KEIN Suchergebnis im engeren
    // Sinn, sondern ein Navigationsziel – siehe die Gruppe
    // "Schnellzugriff" in `GlobalSearchEngine.search`.
    case libraryTab(LibraryTab)

    /// NEU (Wunsch 2026-10-04): Direkter Sprung in EIN Fach des Medien-Tabs
    /// (Memes, Overlays, Logos, Intro, Transition, Greenscreen, Animation,
    /// Hintergrund, Sonstiges, Ohne Kategorie) – dieselbe Idee wie
    /// `libraryTab`, nur eine Ebene tiefer.
    ///
    /// ⚠️ WARUM DAS NÜTZLICH IST: Die Fächer sind der eigentliche Einstieg in
    /// die Medienablage („zeig mir alle Greenscreens“). Über die Suche ist das
    /// jetzt ein Handgriff – „⌘F, gre, Enter“ – statt Tab öffnen und Fach
    /// anklicken. Die Farbe im Menü ist DIESELBE wie am Fach und am Etikett
    /// der Kachel (siehe `LibraryBadgeStyling.categoryColor`).
    case mediaCategory(MediaCategory)

    var id: String {
        switch self {
        case .client(let client): return "client-\(client.id)"
        case .project(let project, _): return "project-\(project.id)"
        case .invoice(let invoice, _): return "invoice-\(invoice.id)"
        case .asset(let asset, _, _): return "asset-\(asset.id)"
        case .libraryTab(let tab): return "library-\(tab.title)"
        case .mediaCategory(let category): return "media-category-\(category.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .client(let client): return client.name
        case .project(let project, _): return project.name
        case .invoice(let invoice, _): return "Rechnung \(invoice.number)"
        case .asset(let asset, _, _): return asset.title
        case .libraryTab(let tab): return tab.title
        case .mediaCategory(let category): return category.title
        }
    }

    /// Zusätzliche Einordnungs-Zeile unter dem Titel – bei Kunden nicht
    /// nötig (der Titel IST schon der Kundenname), bei allem anderen
    /// hilft der Kontext (welcher Kunde, ggf. welches Projekt), gerade
    /// wenn mehrere Kunden ähnlich benannte Projekte/Dateien haben.
    var subtitle: String? {
        switch self {
        case .client:
            return nil
        case .project(_, let client):
            return client.name
        case .invoice(_, let client):
            return client.name
        case .asset(_, let project, let client):
            return "\(client.name) – \(project.name)"
        case .libraryTab:
            return "Bibliothek"
        case .mediaCategory:
            return "Medien-Fach"
        }
    }

    var iconName: String {
        switch self {
        case .client:
            return "person.crop.circle"
        case .project:
            return "folder"
        case .invoice:
            return "eurosign.circle"
        case .asset(let asset, _, _):
            switch asset.type {
            case .folder: return "folder"
            case .link: return "link"
            case .file: return "doc"
            }
        case .libraryTab(let tab):
            return tab.iconName
        case .mediaCategory(let category):
            return category.symbolName
        }
    }

    var iconColor: Color {
        switch self {
        case .client: return .accentColor
        case .project: return .orange
        case .invoice: return .green
        case .asset: return .secondary
        case .libraryTab(let tab):
            switch tab {
            case .music: return .purple
            case .soundEffects: return .teal
            case .media: return .orange
            }
        case .mediaCategory(let category):
            // NEU (Wunsch 2026-10-04): genau die Farbe, die das Fach in der
            // Fächer-Leiste und am Etikett der Kachel trägt – so erkennt man
            // das Ziel im Menü sofort wieder.
            return LibraryBadgeStyling.categoryColor(category)
        }
    }
}

extension GlobalSearchResult: Equatable, Hashable {
    static func == (lhs: GlobalSearchResult, rhs: GlobalSearchResult) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// NEU (⌘F, Globale Suche): Eine benannte Gruppe von Treffern (z.B. alle
/// "Kunden"-Treffer), Grundlage für die Section-Gliederung in
/// `GlobalSearchView`.
struct GlobalSearchResultGroup: Identifiable {
    let title: String
    let items: [GlobalSearchResult]
    var id: String { title }
}

/// NEU (⌘F, Globale Suche): Reine, zustandslose Such-Logik – bewusst als
/// `enum`-Namespace ohne Cases (analog zu `WaveformGenerator`/
/// `LibraryBadgeStyling`), damit `GlobalSearchView` sie ohne eigene
/// Instanz direkt aufrufen kann. Durchsucht Kunden, Projekte, Rechnungen
/// und Assets (inkl. verschachtelter Ordner-Inhalte) anhand EINES
/// gemeinsamen Suchtexts.
enum GlobalSearchEngine {

    /// Always ready; opening an empty search never needs the project database.
    static let quickAccessResults = search("", in: [])

    /// `limitPerGroup` verhindert, dass eine sehr allgemeine Anfrage
    /// (z.B. ein einzelner Buchstabe) bei vielen Kunden/Projekten eine
    /// riesige, unübersichtliche Trefferliste erzeugt – die Suche bleibt
    /// dadurch bewusst "Quick-Jump"-artig statt ein vollständiger
    /// Datenexport.
    static func search(_ rawQuery: String, in clients: [Client], limitPerGroup: Int = 8) -> [GlobalSearchResultGroup] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        var groups: [GlobalSearchResultGroup] = []

        // NEU: Schnellzugriff auf die drei Bibliothek-Bereiche.
        //
        // Steht bewusst GANZ OBEN und ist auch bei LEERER Suche gefüllt:
        // Damit führt "⌘F, m, Enter" direkt in den Medien-Bereich, ohne
        // dass man den Suchtext überhaupt vollständig tippen muss. Bei
        // leerer Suche sind alle drei sichtbar (man sieht also sofort,
        // welche Ziele es gibt), sonst nur die passenden.
        let tabMatches = LibraryTab.allCases.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
        if !tabMatches.isEmpty {
            groups.append(
                GlobalSearchResultGroup(
                    title: "Bibliothek",
                    items: tabMatches.map(GlobalSearchResult.libraryTab)
                )
            )
        }

        // NEU (Wunsch 2026-10-04): Die Fächer des Medien-Tabs (Memes,
        // Overlays, Logos, …) – dieselbe Regel wie oben: bei leerer Suche ALLE
        // (man sieht also gleich, welche Ziele es gibt), sonst nur die
        // passenden. Bewusst eine EIGENE Gruppe: „Bibliothek“ sind die drei
        // Bereiche, das hier sind Ziele INNERHALB eines davon – in einer
        // gemeinsamen Liste wäre nicht zu sehen, dass ein Fach den Medien-Tab
        // öffnet (und nicht etwa den Musik-Tab).
        let categoryMatches = MediaCategory.allCases.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
        if !categoryMatches.isEmpty {
            groups.append(
                GlobalSearchResultGroup(
                    title: "Medien-Fächer",
                    items: categoryMatches.map(GlobalSearchResult.mediaCategory)
                )
            )
        }

        // Bei leerer Suche gibt es nichts weiter zu durchsuchen – die
        // Schnellzugriff-Gruppe ist dann das Ergebnis.
        guard !query.isEmpty else { return groups }

        var clientResults: [GlobalSearchResult] = []
        var projectResults: [GlobalSearchResult] = []
        var invoiceResults: [GlobalSearchResult] = []
        var assetResults: [GlobalSearchResult] = []

        for client in clients {
            if client.name.localizedCaseInsensitiveContains(query) {
                clientResults.append(.client(client))
            }

            for project in client.projects {
                if project.name.localizedCaseInsensitiveContains(query) {
                    projectResults.append(.project(project, client: client))
                }
                assetResults.append(
                    contentsOf: matchingAssets(in: project.assets, project: project, client: client, query: query)
                )
            }

            for invoice in client.invoices {
                if invoice.number.localizedCaseInsensitiveContains(query)
                    || invoice.recipientName.localizedCaseInsensitiveContains(query) {
                    invoiceResults.append(.invoice(invoice, client: client))
                }
            }
        }

        // Die eigentlichen Daten-Treffer – in fester Reihenfolge
        // (Kunden → Projekte → Rechnungen → Dateien) und jeweils auf
        // `limitPerGroup` begrenzt, damit die Liste ein Quick-Jump bleibt
        // und kein vollständiger Datenexport wird.
        var dataGroups: [GlobalSearchResultGroup] = []
        if !clientResults.isEmpty {
            dataGroups.append(GlobalSearchResultGroup(title: "Kunden", items: Array(clientResults.prefix(limitPerGroup))))
        }
        if !projectResults.isEmpty {
            dataGroups.append(GlobalSearchResultGroup(title: "Projekte", items: Array(projectResults.prefix(limitPerGroup))))
        }
        if !invoiceResults.isEmpty {
            dataGroups.append(GlobalSearchResultGroup(title: "Rechnungen", items: Array(invoiceResults.prefix(limitPerGroup))))
        }
        if !assetResults.isEmpty {
            dataGroups.append(GlobalSearchResultGroup(title: "Dateien", items: Array(assetResults.prefix(limitPerGroup))))
        }

        groups.append(contentsOf: dataGroups)
        return groups
    }

    /// Durchsucht die Asset-Liste eines Projekts REKURSIV – ein Treffer
    /// tief in einem Unterordner soll genauso auffindbar sein wie einer
    /// auf oberster Ebene, ohne dass der Nutzer den passenden Ordner
    /// vorher selbst aufklappen müsste.
    private static func matchingAssets(
        in assets: [ProjectAsset],
        project: Project,
        client: Client,
        query: String
    ) -> [GlobalSearchResult] {
        var results: [GlobalSearchResult] = []
        for asset in assets {
            if asset.title.localizedCaseInsensitiveContains(query) {
                results.append(.asset(asset, project: project, client: client))
            }
            if let children = asset.children {
                results.append(contentsOf: matchingAssets(in: children, project: project, client: client, query: query))
            }
        }
        return results
    }
}


/// Searchable strings only: the worker never touches UI or mutable application state.
nonisolated struct GlobalSearchIndex: Sendable {
    struct Entry: Sendable {
        let id: String
        let fields: [String]
        let asciiFields: [String?]

        init(id: String, fields: [String]) {
            self.id = id
            self.fields = fields
            // Ordinary file names can use a literal substring comparison.
            // Unicode names retain Foundation's existing locale-aware behavior.
            asciiFields = fields.map { field in
                field.utf8.allSatisfy { $0 < 128 } ? field.lowercased() : nil
            }
        }

        func matches(_ query: String, asciiQuery: String?) -> Bool {
            for index in fields.indices {
                if let asciiQuery, let field = asciiFields[index] {
                    if field.contains(asciiQuery) { return true }
                } else if fields[index].localizedCaseInsensitiveContains(query) {
                    return true
                }
            }
            return false
        }
    }
    struct Group: Sendable {
        let title: String
        let entries: [Entry]
        let showsWhenEmpty: Bool
        private var postings: [UInt32: [Int]]?
        private var unicodeOffsets: [Int] = []

        init(title: String, entries: [Entry], showsWhenEmpty: Bool) {
            self.title = title
            self.entries = entries
            self.showsWhenEmpty = showsWhenEmpty
        }

        /// Built on a background executor. Three-byte fragments narrow a
        /// substring query without changing matching, limits, or result order.
        func indexed() throws -> Group {
            var result = self
            var postings: [UInt32: [Int]] = [:]
            var unicodeOffsets: [Int] = []
            for (offset, entry) in entries.enumerated() {
                if offset.isMultiple(of: 128) { try Task.checkCancellation() }
                if entry.asciiFields.contains(where: { $0 == nil }) {
                    unicodeOffsets.append(offset)
                    continue
                }
                var fragments: Set<UInt32> = []
                for field in entry.asciiFields.compactMap({ $0 }) {
                    fragments.formUnion(Self.fragments(of: field))
                }
                for fragment in fragments { postings[fragment, default: []].append(offset) }
            }
            result.postings = postings
            result.unicodeOffsets = unicodeOffsets
            return result
        }

        private static func fragments(of text: String) -> [UInt32] {
            let bytes = Array(text.utf8)
            guard bytes.count >= 3 else { return [] }
            return (0..<(bytes.count - 2)).map {
                UInt32(bytes[$0]) << 16 | UInt32(bytes[$0 + 1]) << 8 | UInt32(bytes[$0 + 2])
            }
        }

        /// nil means scan all entries (short/Unicode queries or a cold index).
        func candidates(for asciiQuery: String?) -> [Int]? {
            guard let asciiQuery, let postings else { return nil }
            let fragments = Self.fragments(of: asciiQuery)
            guard !fragments.isEmpty else { return nil }
            var smallest: [Int]?
            for fragment in fragments {
                guard let offsets = postings[fragment] else { return unicodeOffsets }
                if smallest == nil || offsets.count < smallest!.count { smallest = offsets }
            }
            guard let smallest else { return nil }
            if unicodeOffsets.isEmpty { return smallest }
            // Both lists are sorted and disjoint. Preserve the original order
            // even when ASCII and Unicode names are interleaved.
            var merged: [Int] = []
            var left = 0, right = 0
            while left < smallest.count && right < unicodeOffsets.count {
                if smallest[left] < unicodeOffsets[right] {
                    merged.append(smallest[left]); left += 1
                } else {
                    merged.append(unicodeOffsets[right]); right += 1
                }
            }
            merged.append(contentsOf: smallest[left...])
            merged.append(contentsOf: unicodeOffsets[right...])
            return merged
        }
    }
    struct Matches: Sendable {
        let title: String
        let ids: [String]
    }
    let groups: [Group]

    @concurrent
    func prepared() async throws -> GlobalSearchIndex {
        GlobalSearchIndex(groups: try groups.map { try $0.indexed() })
    }

    @concurrent
    func search(_ rawQuery: String, limitPerGroup: Int = 8) async throws -> [Matches] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // Turkish/Azeri have locale-specific ASCII I casing. Preserve the
        // original matcher there, and for every non-ASCII query or field.
        let language = Locale.current.language.languageCode?.identifier
        let asciiQuery = language != "tr" && language != "az"
            && query.utf8.allSatisfy { $0 < 128 } ? query.lowercased() : nil
        var result: [Matches] = []
        for group in groups {
            guard !query.isEmpty || group.showsWhenEmpty else { continue }
            let limit = group.showsWhenEmpty ? group.entries.count : max(0, limitPerGroup)
            guard limit > 0 else { continue }
            var ids: [String] = []
            let candidates = query.isEmpty ? nil : group.candidates(for: asciiQuery)
            for position in 0..<(candidates?.count ?? group.entries.count) {
                if position.isMultiple(of: 128) { try Task.checkCancellation() }
                let entry = group.entries[candidates?[position] ?? position]
                if query.isEmpty || entry.matches(query, asciiQuery: asciiQuery) {
                    ids.append(entry.id)
                    if ids.count == limit { break }
                }
            }
            if !ids.isEmpty { result.append(Matches(title: group.title, ids: ids)) }
        }
        try Task.checkCancellation()
        return result
    }
}

extension GlobalSearchEngine {
    /// Built once per data revision, yielding regularly while extracting UI-owned values.
    static func makeIndex(in clients: [Client]) async throws
        -> (index: GlobalSearchIndex, lookup: [String: GlobalSearchResult]) {
        var lookup: [String: GlobalSearchResult] = [:]
        var entries = Array(repeating: [GlobalSearchIndex.Entry](), count: 6)
        func append(_ item: GlobalSearchResult, fields: [String], group: Int) {
            lookup[item.id] = item
            entries[group].append(.init(id: item.id, fields: fields))
        }
        for tab in LibraryTab.allCases { append(.libraryTab(tab), fields: [tab.title], group: 0) }
        for category in MediaCategory.allCases { append(.mediaCategory(category), fields: [category.title], group: 1) }
        var count = 0
        func checkpoint() async throws {
            count += 1
            if count.isMultiple(of: 128) {
                await Task.yield()
                try Task.checkCancellation()
            }
        }
        for client in clients {
            try await checkpoint()
            append(.client(client), fields: [client.name], group: 2)
            for project in client.projects {
                try await checkpoint()
                append(.project(project, client: client), fields: [project.name], group: 3)
                var stack = Array(project.assets.reversed())
                while let asset = stack.popLast() {
                    try await checkpoint()
                    append(.asset(asset, project: project, client: client), fields: [asset.title], group: 5)
                    if let children = asset.children { stack.append(contentsOf: children.reversed()) }
                }
            }
            for invoice in client.invoices {
                try await checkpoint()
                append(.invoice(invoice, client: client), fields: [invoice.number, invoice.recipientName], group: 4)
            }
        }
        try Task.checkCancellation()
        let titles = ["Bibliothek", "Medien-Fächer", "Kunden", "Projekte", "Rechnungen", "Dateien"]
        let groups = titles.indices.map {
            GlobalSearchIndex.Group(title: titles[$0], entries: entries[$0], showsWhenEmpty: $0 < 2)
        }
        return (try await GlobalSearchIndex(groups: groups).prepared(), lookup)
    }
}
