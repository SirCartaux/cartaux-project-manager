import Foundation
import Observation

/// Der komplette lokale Vorrat an KI-Versüßern, die Merkliste und der
/// Verlauf – eine kleine JSON-Datei.
///
/// WARUM DER VORRAT NICHT EINFACH NACH DEM ANZEIGEN GELÖSCHT WIRD: Eine
/// DeepSeek-Anfrage liefert eine ganze Portion auf einmal. Würde jeder
/// gezeigte Versüßer verschwinden, müsste die App für die nächste
/// Einblendung sofort wieder Geld ausgeben. Stattdessen bleibt die Portion
/// liegen, wird der Reihe nach gezeigt und erst nachgefüllt, wenn nur noch
/// wenig übrig ist. Das ist der wichtigste Hebel für die 5-Cent-Grenze.
struct DelightCacheFile: Codable {
    /// Alle noch nicht verbrauchten KI-Versüßer.
    var items: [DelightItem]
    /// Vom Nutzer mit dem Herz markierte Versüßer.
    var favorites: [UUID]
    /// Bereits gezeigte IDs. Verhindert, dass dieselbe Pointe zweimal kommt,
    /// solange noch ungesehene im Vorrat liegen.
    var seenIDs: [UUID]
    /// Die letzten Anzeigen (max. 200).
    var history: [DelightHistoryEntry]
    /// Die letzten Texte – auch lokale Versüßer haben keine stabile ID über
    /// Neustarts hinweg, deshalb wird zusätzlich über den Text dedupliziert.
    var seenTexts: [String]
    /// Anzeigen pro Tag, Schlüssel `yyyy-MM-dd`.
    var dailyCounts: [String: Int]
    var lastGeneratedAt: Date?
    var lastAttemptAt: Date?
    var lastShownKind: DelightKind?

    init(
        items: [DelightItem] = [],
        favorites: [UUID] = [],
        seenIDs: [UUID] = [],
        history: [DelightHistoryEntry] = [],
        seenTexts: [String] = [],
        dailyCounts: [String: Int] = [:],
        lastGeneratedAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        lastShownKind: DelightKind? = nil
    ) {
        self.items = items
        self.favorites = favorites
        self.seenIDs = seenIDs
        self.history = history
        self.seenTexts = seenTexts
        self.dailyCounts = dailyCounts
        self.lastGeneratedAt = lastGeneratedAt
        self.lastAttemptAt = lastAttemptAt
        self.lastShownKind = lastShownKind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([DelightItem].self, forKey: .items)) ?? []
        favorites = (try? c.decodeIfPresent([UUID].self, forKey: .favorites)) ?? []
        seenIDs = (try? c.decodeIfPresent([UUID].self, forKey: .seenIDs)) ?? []
        history = (try? c.decodeIfPresent([DelightHistoryEntry].self, forKey: .history)) ?? []
        seenTexts = (try? c.decodeIfPresent([String].self, forKey: .seenTexts)) ?? []
        dailyCounts = (try? c.decodeIfPresent([String: Int].self, forKey: .dailyCounts)) ?? [:]
        lastGeneratedAt = try? c.decodeIfPresent(Date.self, forKey: .lastGeneratedAt)
        lastAttemptAt = try? c.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
        lastShownKind = try? c.decodeIfPresent(DelightKind.self, forKey: .lastShownKind)
    }

    // MARK: Abfragen

    func isFavorite(_ id: UUID) -> Bool { favorites.contains(id) }

    var favoriteItems: [DelightItem] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return favorites.compactMap { byID[$0] }
    }

    /// Alle bekannten Items, Favoriten zuerst, danach die neuesten.
    var galleryItems: [DelightItem] {
        let favoriteSet = Set(favorites)
        return items.sorted { lhs, rhs in
            let lhsFav = favoriteSet.contains(lhs.id)
            let rhsFav = favoriteSet.contains(rhs.id)
            if lhsFav != rhsFav { return lhsFav }
            return lhs.createdAt > rhs.createdAt
        }
    }

    func todayCount(for date: Date = Date(), calendar: Calendar = .current) -> Int {
        dailyCounts[DelightDateKey.dayKey(for: date, calendar: calendar)] ?? 0
    }

    var unseenItems: [DelightItem] {
        let seen = Set(seenIDs)
        return items.filter { !seen.contains($0.id) }
    }

    func unseenItems(enabledKinds: Set<DelightKind>) -> [DelightItem] {
        unseenItems.filter { enabledKinds.contains($0.kind) }
    }

    func items(enabledKinds: Set<DelightKind>) -> [DelightItem] {
        items.filter { enabledKinds.contains($0.kind) }
    }

    // MARK: Mutationen

    /// Fügt eine frische Portion hinzu und kürzt den Vorrat auf ein
    /// vernünftiges Maß. Die Obergrenze verhindert, dass die Datei durch
    /// monatelanges Nachfüllen beliebig wächst.
    mutating func add(items newItems: [DelightItem], maxItems: Int = 80) {
        let existingTexts = Set(items.map(\.stableTextKey)).union(seenTexts)
        var accepted: [DelightItem] = []
        for item in newItems where item.hasBody {
            let key = item.stableTextKey
            guard !existingTexts.contains(key) else { continue }
            guard !accepted.contains(where: { $0.stableTextKey == key }) else { continue }
            accepted.append(item)
        }
        items.append(contentsOf: accepted)
        // Die ältesten fliegen zuerst raus, Favoriten bleiben.
        if items.count > maxItems {
            let favoriteSet = Set(favorites)
            var keep = items.filter { favoriteSet.contains($0.id) }
            let nonFavorites = items
                .filter { !favoriteSet.contains($0.id) }
                .sorted { $0.createdAt > $1.createdAt }
            let room = max(0, maxItems - keep.count)
            keep.append(contentsOf: nonFavorites.prefix(room))
            // Reihenfolge wiederherstellen (nach Alter), damit die Auswahl
            // nicht von der Aufräumaktion abhängt.
            items = keep.sorted { $0.createdAt < $1.createdAt }
        }
    }

    /// Markiert eine Anzeige: gesehen, im Verlauf vermerkt, Tageszähler
    /// erhöht. Der Text wandert zusätzlich in `seenTexts`.
    mutating func markShown(
        _ item: DelightItem,
        reaction: DelightReaction? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DelightHistoryEntry {
        if !seenIDs.contains(item.id) { seenIDs.append(item.id) }
        if seenIDs.count > 400 { seenIDs.removeFirst(seenIDs.count - 400) }

        let key = item.kind == .poem || item.kind == .songSpark ? item.body : item.stableTextKey
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalized.isEmpty, !seenTexts.contains(normalized) {
            seenTexts.append(normalized)
            if seenTexts.count > 120 { seenTexts.removeFirst(seenTexts.count - 120) }
        }

        let dayKey = DelightDateKey.dayKey(for: now, calendar: calendar)
        dailyCounts[dayKey, default: 0] += 1
        lastShownKind = item.kind

        let entry = DelightHistoryEntry(
            itemID: item.id,
            kind: item.kind,
            shownAt: now,
            reaction: reaction,
            source: item.source,
            textPreview: String(item.plainText.prefix(160))
        )
        history.append(entry)
        if history.count > 200 { history.removeFirst(history.count - 200) }

        return entry
    }

    mutating func setReaction(_ reaction: DelightReaction?, for itemID: UUID) {
        guard let index = history.lastIndex(where: { $0.itemID == itemID }) else { return }
        history[index].reaction = reaction
    }

    mutating func toggleFavorite(_ item: DelightItem) {
        if let index = favorites.firstIndex(of: item.id) {
            favorites.remove(at: index)
        } else {
            favorites.append(item.id)
            // Ein Favorit, der nicht mehr im Vorrat liegt (z. B. weil der
            // Cache aufgeräumt wurde), wird wieder aufgenommen. Sonst wäre
            // das Herz wirkungslos.
            if !items.contains(where: { $0.id == item.id }) {
                items.append(item)
            }
        }
    }

    mutating func clearHistory() {
        history.removeAll()
        seenIDs.removeAll()
        seenTexts.removeAll()
        dailyCounts.removeAll()
        lastShownKind = nil
    }

    /// Entfernt alte Tageszähler, damit die Datei nicht über Jahre wächst.
    mutating func pruneDailyCounts(now: Date = Date(), calendar: Calendar = .current, keepDays: Int = 14) {
        let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: now) ?? now
        let cutoffKey = DelightDateKey.dayKey(for: cutoff, calendar: calendar)
        dailyCounts = dailyCounts.filter { $0.key >= cutoffKey }
    }
}

/// Lädt und speichert den Vorrat. Kapselt das Schreiben, damit der
/// Rest des Features nie direkt mit Dateipfaden hantiert.
@MainActor
@Observable
final class DelightCacheStore {
    private(set) var cache: DelightCacheFile
    private let fileURL: URL

    init(fileURL: URL = DelightPaths.cacheURL) {
        self.fileURL = fileURL
        self.cache = Self.read(from: fileURL)
    }

    /// Führt eine Änderung aus und schreibt sie sofort. Die Datei ist
    /// klein; ein zusätzliches Debouncing wie bei den App-Einstellungen
    /// wäre hier nur eine Fehlerquelle.
    func mutate(_ body: (inout DelightCacheFile) -> Void) {
        body(&cache)
        save()
    }

    func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(cache)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            print("⚠️ Alltagsversüßer: Vorrat konnte nicht gespeichert werden: \(error)")
        }
    }

    private static func read(from url: URL) -> DelightCacheFile {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DelightCacheFile.self, from: data) else {
            return DelightCacheFile()
        }
        return decoded
    }
}
