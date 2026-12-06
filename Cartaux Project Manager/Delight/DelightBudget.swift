import Foundation
import Observation

// MARK: - Speicherorte

/// Die Alltagsversüßer bekommen einen eigenen kleinen Ordner in
/// `Application Support`. Bewusst NICHT im `CartauxDatabase`-Ordner:
/// Dort liegen die Daten, die gesichert und exportiert werden. Ein
/// Meme-Cache und ein Monatsbudget haben in einer Datenbanksicherung
/// nichts verloren – und der Bilderordner könnte sie unnötig aufblähen.
enum DelightPaths {
    nonisolated static var rootDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support
            .appendingPathComponent("Cartaux Project Manager", isDirectory: true)
            .appendingPathComponent("Delight", isDirectory: true)
    }

    nonisolated static var cacheURL: URL {
        rootDirectory.appendingPathComponent("delight_cache.json")
    }

    nonisolated static var usageURL: URL {
        rootDirectory.appendingPathComponent("delight_usage.json")
    }

    nonisolated static var photoDirectory: URL {
        rootDirectory.appendingPathComponent("Photos", isDirectory: true)
    }

    nonisolated static func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

// MARK: - Monatsbudget

/// Der gespeicherte Verbrauch eines Monats.
///
/// Gerechnet wird in **Mikro-Dollar** (`1 = 0,000001 US-Dollar`), nicht in
/// `Double`. Bei Beträgen im Bereich von Hundertstel-Cent würde ein
/// Fließkommawert über hunderte Buchungen sonst sichtbar driften – und ein
/// Budget, das „ungefähr“ stimmt, ist kein Budget.
struct DelightUsageLedger: Codable, Equatable {
    /// `yyyy-MM` des Monats, auf den sich die Zahlen beziehen.
    var monthKey: String
    var spentMicros: Int
    var promptTokens: Int
    var completionTokens: Int
    var cacheHitTokens: Int
    var generations: Int
    var lastGenerationAt: Date?

    init(
        monthKey: String = "",
        spentMicros: Int = 0,
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        cacheHitTokens: Int = 0,
        generations: Int = 0,
        lastGenerationAt: Date? = nil
    ) {
        self.monthKey = monthKey
        self.spentMicros = spentMicros
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.cacheHitTokens = cacheHitTokens
        self.generations = generations
        self.lastGenerationAt = lastGenerationAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        monthKey = (try? c.decodeIfPresent(String.self, forKey: .monthKey)) ?? ""
        spentMicros = (try? c.decodeIfPresent(Int.self, forKey: .spentMicros)) ?? 0
        promptTokens = (try? c.decodeIfPresent(Int.self, forKey: .promptTokens)) ?? 0
        completionTokens = (try? c.decodeIfPresent(Int.self, forKey: .completionTokens)) ?? 0
        cacheHitTokens = (try? c.decodeIfPresent(Int.self, forKey: .cacheHitTokens)) ?? 0
        generations = (try? c.decodeIfPresent(Int.self, forKey: .generations)) ?? 0
        lastGenerationAt = try? c.decodeIfPresent(Date.self, forKey: .lastGenerationAt)
    }
}

/// Hält das Monatsbudget hart ein.
///
/// **Die Rechnung:** DeepSeek berechnet `deepseek-chat` derzeit mit
/// 0,27 US-Dollar pro Million Eingabe-Token (Cache-Miss), 0,07 USD
/// (Cache-Hit) und 1,10 USD pro Million Ausgabe-Token. Das sind
/// 0,27 / 0,07 / 1,10 Mikro-Dollar pro Token. Wir rechnen ALLE
/// Eingabe-Token konservativ als Cache-Miss – dann kann die echte
/// Rechnung nur niedriger ausfallen.
///
/// **Die harte Grenze:** Das eingestellte Limit ist immer höchstens
/// 5,00 ct. Davon werden 0,50 ct als Sicherheitspuffer abgezogen. Mehr
/// als diese 4,50 ct werden nie für eine Anfrage reserviert. Selbst wenn
/// der Tokenizer die Eingabe unterschätzt, bleibt die tatsächliche
/// Rechnung durch den Puffer unter 5 ct.
@MainActor
@Observable
final class DelightBudgetStore {

    // MARK: Preise & Grenzen

    /// 1 US-Dollar = 1 000 000 Mikro-Dollar.
    nonisolated static let microsPerDollar = 1_000_000
    /// 1 Cent = 10 000 Mikro-Dollar.
    nonisolated static let microsPerCent = 10_000

    /// Hartes Maximum, egal was in den Einstellungen steht.
    nonisolated static let hardCapCents = 5
    /// Sicherheitsabstand zum harten Limit (0,50 ct).
    nonisolated static let safetyBufferMicros = 5_000

    /// Konservativ: Eingabe immer als Cache-Miss.
    nonisolated static let inputMicrosPerToken = 0.27
    nonisolated static let outputMicrosPerToken = 1.10
    /// Nur für die Anzeige „hätte auch günstiger sein können“.
    nonisolated static let cachedInputMicrosPerToken = 0.07

    // MARK: Zustand

    private(set) var ledger: DelightUsageLedger
    private(set) var capCents: Int
    private let fileURL: URL
    private let now: () -> Date
    private let calendar: Calendar

    init(
        fileURL: URL = DelightPaths.usageURL,
        capCents: Int = DelightBudgetStore.hardCapCents,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current
    ) {
        self.fileURL = fileURL
        self.now = now
        self.calendar = calendar
        self.capCents = Self.clampCap(capCents)
        self.ledger = Self.read(from: fileURL)
        refreshMonthIfNeeded()
    }

    // MARK: Abgeleitete Werte

    var currentMonthKey: String {
        DelightDateKey.monthKey(for: now(), calendar: calendar)
    }

    /// Das eingestellte Limit in Mikro-Dollar.
    var limitMicros: Int { capCents * Self.microsPerCent }

    /// Was tatsächlich ausgegeben werden darf (nach Sicherheitspuffer).
    var usableLimitMicros: Int { max(0, limitMicros - Self.safetyBufferMicros) }

    var spentMicros: Int { ledger.spentMicros }

    var remainingMicros: Int { max(0, usableLimitMicros - spentMicros) }

    var spentFraction: Double {
        guard usableLimitMicros > 0 else { return 1 }
        return min(1, Double(spentMicros) / Double(usableLimitMicros))
    }

    var isExhausted: Bool { remainingMicros <= 0 }

    /// Wie viele Ausgabe-Token sich mit dem Restbudget noch leisten lassen.
    ///
    /// `inputTokens` wird vorher abgezogen. Von dem, was danach übrig
    /// bleibt, werden nur 85 % verplant – die übrigen 15 % fangen eine
    /// ungenaue Token-Schätzung ab.
    func affordableOutputTokens(inputTokens: Int) -> Int {
        let inputCost = Self.inputCostMicros(tokens: max(0, inputTokens))
        let available = remainingMicros - inputCost
        guard available > 0 else { return 0 }
        let conservative = Double(available) * 0.85
        return max(0, Int(conservative / Self.outputMicrosPerToken))
    }

    func reservationMicros(inputTokens: Int, maxOutputTokens: Int) -> Int {
        Self.inputCostMicros(tokens: max(0, inputTokens))
            + Self.outputCostMicros(tokens: max(0, maxOutputTokens))
    }

    /// Kann mit diesem Restbudget überhaupt eine sinnvolle Portion
    /// erzeugt werden? 300 Ausgabe-Token sind das absolute Minimum.
    var canAffordAnotherBatch: Bool {
        affordableOutputTokens(inputTokens: 450) >= 300
    }

    // MARK: Buchung

    /// Bucht eine tatsächliche Anfrage. Gibt die berechneten Kosten zurück.
    @discardableResult
    func record(
        promptTokens: Int,
        completionTokens: Int,
        cacheHitTokens: Int = 0
    ) -> Int {
        refreshMonthIfNeeded()
        let safePrompt = max(0, promptTokens)
        let safeCompletion = max(0, completionTokens)
        // Konservativ: alle Eingabe-Token zum Cache-Miss-Preis.
        let cost = Self.inputCostMicros(tokens: safePrompt)
            + Self.outputCostMicros(tokens: safeCompletion)

        ledger.spentMicros += cost
        ledger.promptTokens += safePrompt
        ledger.completionTokens += safeCompletion
        ledger.cacheHitTokens += max(0, cacheHitTokens)
        ledger.generations += 1
        ledger.lastGenerationAt = now()
        save()
        return cost
    }

    // MARK: Monatswechsel

    /// Setzt den Zähler beim ersten Zugriff in einem neuen Monat zurück.
    /// Wird vor jeder Abfrage und jeder Anzeige aufgerufen.
    func refreshMonthIfNeeded() {
        let key = currentMonthKey
        guard ledger.monthKey != key else { return }
        ledger = DelightUsageLedger(monthKey: key)
        save()
    }

    // MARK: Einstellungen

    func setCap(cents: Int) {
        let clamped = Self.clampCap(cents)
        guard clamped != capCents else { return }
        capCents = clamped
        save()
    }

    static func clampCap(_ cents: Int) -> Int {
        min(hardCapCents, max(1, cents))
    }

    // MARK: Rechenhelfer

    static func inputCostMicros(tokens: Int) -> Int {
        Int(ceil(Double(max(0, tokens)) * inputMicrosPerToken))
    }

    static func outputCostMicros(tokens: Int) -> Int {
        Int(ceil(Double(max(0, tokens)) * outputMicrosPerToken))
    }

    static func cachedInputCostMicros(tokens: Int) -> Int {
        Int(ceil(Double(max(0, tokens)) * cachedInputMicrosPerToken))
    }

    // MARK: Lesen & Schreiben

    private static func read(from url: URL) -> DelightUsageLedger {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DelightUsageLedger.self, from: data) else {
            return DelightUsageLedger()
        }
        return decoded
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(ledger)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            print("⚠️ Alltagsversüßer: Budget konnte nicht gespeichert werden: \(error)")
        }
    }
}
