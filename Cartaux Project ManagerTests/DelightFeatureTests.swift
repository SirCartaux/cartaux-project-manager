import Testing
import Foundation
import SwiftUI
import AppKit
@testable import Cartaux_Project_Manager

/// Tests für die Alltagsversüßer. Bewusst ohne Netzwerk: Geprüft werden
/// die Teile, die auch offline über Geld, Daten und Darstellung
/// entscheiden – Budgetgrenze, JSON-Hygiene, lokaler Vorrat und
/// Einstellungs-Kompatibilität.
@MainActor
struct DelightFeatureTests {

    // MARK: Einstellungen

    @Test func oldSettingsStayIntactAndDelightStartsWithDefaults() throws {
        let json = """
        {"general":{"confirmDeletions":false},"appearance":{"theme":"dark"}}
        """
        let data = try JSONDecoder().decode(AppSettingsData.self, from: Data(json.utf8))
        #expect(data.general.confirmDeletions == false)
        #expect(data.appearance.theme == .dark)
        #expect(data.delight.isEnabled)
        #expect(data.delight.budgetCents == 5)
        #expect(data.delight.disabledKinds.isEmpty)
        #expect(data.delight.tone == .pun)
    }

    @Test func delightSettingsClampBudgetAndIgnoreUnknownKinds() throws {
        let json = """
        {"isEnabled":true,"frequency":"often","tone":"absurd","budgetCents":9,
         "disabledKinds":["meme","gibtsNichtMehr"]}
        """
        let settings = try JSONDecoder().decode(DelightSettings.self, from: Data(json.utf8))
        #expect(settings.budgetCents == 5)
        #expect(settings.frequency == .often)
        #expect(settings.tone == .absurd)
        #expect(settings.disabledKinds == [.meme])
    }

    @Test func quietHoursWrapAroundMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let from = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 22))!
        let night = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 23))!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 6))!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 12))!

        let settings = DelightSettings()
        #expect(settings.isQuiet(at: night, calendar: calendar))
        #expect(settings.isQuiet(at: morning, calendar: calendar))
        #expect(!settings.isQuiet(at: noon, calendar: calendar))

        var sameHour = settings
        sameHour.quietFromHour = 22
        sameHour.quietToHour = 22
        #expect(!sameHour.isQuiet(at: night, calendar: calendar))
        _ = from
    }

    // MARK: Budget

    @Test func budgetClampsToFiveCentsAndKeepsBuffer() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DelightBudget-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let budget = DelightBudgetStore(
            fileURL: folder.appendingPathComponent("usage.json"),
            capCents: 42)

        #expect(budget.capCents == 5)
        #expect(budget.limitMicros == 50_000)
        #expect(budget.usableLimitMicros == 45_000)
        #expect(budget.remainingMicros == 45_000)
        #expect(!budget.isExhausted)
    }

    @Test func budgetNeverSpendsBeyondTheUsableLimit() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DelightBudget-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let budget = DelightBudgetStore(
            fileURL: folder.appendingPathComponent("usage.json"),
            capCents: 5)

        var rounds = 0
        while budget.affordableOutputTokens(inputTokens: 500) >= 300, rounds < 100 {
            let output = min(2_200, budget.affordableOutputTokens(inputTokens: 500))
            let reservation = budget.reservationMicros(inputTokens: 500, maxOutputTokens: output)
            #expect(reservation <= budget.remainingMicros)

            budget.record(promptTokens: 500, completionTokens: output)
            #expect(budget.spentMicros <= budget.usableLimitMicros)
            #expect(budget.spentMicros < budget.limitMicros)
            rounds += 1
        }

        #expect(rounds > 0)
        #expect(budget.affordableOutputTokens(inputTokens: 500) < 300)
        #expect(budget.spentMicros <= 45_000)
    }

    @Test func budgetResetsInANewMonth() {
        final class Clock {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let clock = Clock(calendar.date(from: DateComponents(year: 2026, month: 10, day: 15))!)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DelightBudget-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let budget = DelightBudgetStore(
            fileURL: folder.appendingPathComponent("usage.json"),
            capCents: 5,
            now: { clock.now },
            calendar: calendar)

        budget.record(promptTokens: 300, completionTokens: 400)
        #expect(budget.spentMicros > 0)
        #expect(budget.ledger.monthKey == "2026-10")

        clock.now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        budget.refreshMonthIfNeeded()
        #expect(budget.spentMicros == 0)
        #expect(budget.ledger.monthKey == "2026-11")
        #expect(budget.remainingMicros == 45_000)
    }

    @Test func productionOfOneBatchCostsClearlyLessThanOneCent() {
        let input = 1_200
        let output = 1_800
        let cost = DelightBudgetStore.inputCostMicros(tokens: input)
            + DelightBudgetStore.outputCostMicros(tokens: output)
        // 1.200 × 0,27 + 1.800 × 1,10 ≈ 2.304 Mikro-Dollar ≈ 0,23 ct.
        #expect(cost > 0)
        #expect(cost < 10_000) // weniger als ein Cent
    }

    // MARK: JSON-Antwort

    @Test func parserStripsCodeFenceAndValidatesItems() throws {
        let content = """
        ```json
        {"delights":[
          {"kind":"speech","body":"  Hallo   Welt  ","punchline":"","emojis":["✨","zu lang bitte",""]},
          {"kind":"meme","body":"OBEN – UNTEN","memeTop":"OBEN","memeBottom":"UNTEN","imageQuery":"office desk"},
          {"kind":"riddle","body":"Was ist das?","options":["A","B","C"],"answerIndex":9,"answer":"C"},
          {"kind":"fortuneCookie","body":"Glück","options":["5","5","7","9","11","13","17"]},
          {"kind":"unbekannt","body":"wird verworfen"},
          {"kind":"speech","body":"http://example.com/kauf-mich"}
        ]}
        ```
        """
        let items = DelightResponseParser.parse(content: content)
        #expect(items.count == 4, "kinds=\(items.map(\.kind.rawValue)) bodies=\(items.map(\.body))")
        guard items.count == 4 else { return }
        #expect(items[0].kind == .speech)
        #expect(items[0].body == "Hallo Welt")
        #expect(items[0].punchline == nil)
        #expect(items[0].emojis.count == 1)
        #expect(items[1].kind == .meme)
        #expect(items[1].memeTop == "OBEN")
        #expect(items[1].memeBottom == "UNTEN")
        #expect(items[1].imageQuery == "office desk")
        #expect(items[2].kind == .riddle)
        #expect(items[2].answerIndex == 2)
        #expect(items[3].kind == .fortuneCookie)
        #expect(items[3].options.count == 6)
    }

    @Test func parserTruncatesOverlongTextAndFillsMissingPalette() {
        let long = String(repeating: "a", count: 500)
        let json = """
        {"delights":[{"kind":"speech","body":"\(long)","palette":["nope"]}]}
        """
        let items = DelightResponseParser.parse(content: json)
        #expect(items.count == 1)
        #expect(items[0].body.count <= 220)
        #expect(items[0].resolvedPalette.count == 3)
        #expect(items[0].title == DelightKind.speech.title)
    }

    @Test func malformedJSONYieldsNoItemsInsteadOfCrashing() {
        #expect(DelightResponseParser.parse(content: "{\"delights\": [").isEmpty)
        #expect(DelightResponseParser.parse(content: "Kein JSON").isEmpty)
        #expect(DelightResponseParser.parse(content: "{}").isEmpty)
    }

    @Test func kindParsingAcceptsCamelCaseFromTheModel() {
        #expect(DelightKind.parsed(from: "fortuneCookie") == .fortuneCookie)
        #expect(DelightKind.parsed(from: "fortunecookie") == .fortuneCookie)
        #expect(DelightKind.parsed(from: "Mood-Glow") == .moodGlow)
        #expect(DelightKind.parsed(from: "gibtsNicht") == nil)
    }

    @Test func hexColorsNormalizeAndRejectGarbage() {
        #expect(Color.normalizedHex("#ff8c61") == "#FF8C61")
        #expect(Color.normalizedHex("abc") == "#AABBCC")
        #expect(Color.normalizedHex("#12345") == nil)
        #expect(Color.normalizedHex("nope") == nil)
    }

    @Test func centFormattingUsesGermanComma() {
        #expect(DelightFormat.cents(2_304) == "0,23 ct")
        #expect(DelightFormat.cents(50_000) == "5,00 ct")
        #expect(DelightFormat.cents(0) == "0,00 ct")
    }

    @Test func parserDropsUnsafeOrDangerousText() {
        let json = """
        {"delights":[
          {"kind":"speech","body":"Ein Witz über den Krieg"},
          {"kind":"speech","body":"Ein völlig harmloser Satz über Kaffee."}
        ]}
        """
        let items = DelightResponseParser.parse(content: json)
        #expect(items.count == 1)
        #expect(items.first?.body.contains("Kaffee") == true)
        #expect(!DelightText.isSafeForDelight("Gewalt und Waffen"))
        #expect(DelightText.isSafeForDelight("Kaffee und Kuchen"))
    }

    @Test func tokenNormalizationStripsBearerPrefixAndQuotes() {
        #expect(DeepSeekDelightService.normalizedKey(" Bearer sk-abc123 ") == "sk-abc123")
        #expect(DeepSeekDelightService.normalizedKey("\"sk-abc123\"") == "sk-abc123")
        #expect(DeepSeekDelightService.normalizedKey("   ") == nil)
    }

    // MARK: Prompt

    @Test func promptAsksForJSONAndStaysPrivacyFriendly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 15))!
        let context = DelightContext.current(
            tone: .absurd,
            enabledKinds: [.speech, .meme, .riddle],
            todayCount: 2,
            stockCount: 5,
            date: date,
            calendar: calendar)
        let prompt = DelightPromptBuilder.makePrompt(context: context, count: 9)

        let system = prompt.messages.first { $0.role == "system" }?.content ?? ""
        let user = prompt.messages.first { $0.role == "user" }?.content ?? ""
        #expect(system.contains("JSON"))
        #expect(system.contains("GENAU 9"))
        #expect(system.contains("memeTop"))
        #expect(system.contains("answerIndex"))
        #expect(user.contains(context.weekday))
        #expect(user.contains("Nachmittag"))
        #expect(!user.localizedCaseInsensitiveContains("kunde"))
        #expect(!user.localizedCaseInsensitiveContains("rechnung"))
        #expect(prompt.estimatedInputTokens > 200)
    }

    // MARK: Lokaler Vorrat

    @Test func offlineLibraryCoversEveryKindWithUsableContent() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 10))!
        let context = DelightContext.current(
            tone: .pun,
            enabledKinds: DelightKind.allCases,
            todayCount: 0,
            stockCount: 0,
            date: date,
            calendar: calendar)

        for kind in DelightKind.allCases {
            let items = DelightOfflineLibrary.items(for: kind, context: context, avoiding: [], now: date)
            #expect(!items.isEmpty, "Kein lokaler Vorrat für \(kind.rawValue)")
            for item in items {
                #expect(item.kind == kind)
                #expect(!item.body.isEmpty)
                #expect(item.resolvedPalette.count == 3)
                #expect(item.source == .offline)
            }
            switch kind {
            case .meme:
                #expect(items.allSatisfy { ($0.memeTop?.isEmpty == false) && ($0.memeBottom?.isEmpty == false) })
                #expect(items.allSatisfy { ($0.imageQuery?.isEmpty == false) })
            case .riddle:
                #expect(items.allSatisfy { $0.options.count >= 2 })
                #expect(items.allSatisfy { item in
                    guard let index = item.answerIndex else { return false }
                    return item.options.indices.contains(index)
                })
            case .fortuneCookie:
                #expect(items.allSatisfy { $0.options.count == 6 })
            case .songSpark, .soundSpark:
                #expect(items.allSatisfy { !$0.notes.isEmpty })
            case .stickerBurst:
                #expect(items.allSatisfy { !$0.emojis.isEmpty })
            case .moodGlow:
                #expect(items.allSatisfy { $0.palette.count == 3 })
            default:
                break
            }
        }

        let samples = DelightOfflineLibrary.samples(context: context, now: date)
        #expect(samples.count == DelightKind.allCases.count)
    }

    @Test func offlineLibraryAvoidsRecentlySeenTexts() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 10))!
        let context = DelightContext.current(
            tone: .warm,
            enabledKinds: [.speech],
            todayCount: 0,
            stockCount: 0,
            date: date,
            calendar: calendar)

        let all = DelightOfflineLibrary.items(for: .speech, context: context, avoiding: [], now: date)
        #expect(!all.isEmpty)
        let first = all[0]
        let filtered = DelightOfflineLibrary.items(
            for: .speech,
            context: context,
            avoiding: [first.stableTextKey],
            now: date)
        #expect(!filtered.contains { $0.stableTextKey == first.stableTextKey })
    }

    // MARK: Auswahl

    @Test func selectionRespectsDisabledKindsAndSeenItems() {
        let date = Date()
        let speech = DelightItem(kind: .speech, body: "A", source: .offline, createdAt: date)
        let meme = DelightItem(kind: .meme, body: "B", source: .offline, createdAt: date)
        let riddle = DelightItem(kind: .riddle, body: "C", source: .offline, createdAt: date)

        let choice = DelightSelection.choose(
            from: [speech, meme, riddle],
            enabledKinds: [.speech, .riddle],
            seenIDs: [speech.id],
            lastKind: .speech,
            lastItemID: speech.id)
        #expect(choice?.id == riddle.id)
    }

    @Test func selectionReturnsNilWhenNothingIsEnabled() {
        let item = DelightItem(kind: .speech, body: "A", source: .offline)
        let choice = DelightSelection.choose(
            from: [item],
            enabledKinds: [],
            seenIDs: [],
            lastKind: nil)
        #expect(choice == nil)
    }

    @Test func selectionAvoidsTheExactSameItemWhenPossible() {
        let date = Date()
        let first = DelightItem(kind: .speech, body: "A", source: .offline, createdAt: date)
        let second = DelightItem(kind: .speech, body: "B", source: .offline, createdAt: date)
        let choice = DelightSelection.choose(
            from: [first, second],
            enabledKinds: [.speech],
            seenIDs: [first.id, second.id],
            lastKind: .speech,
            lastItemID: first.id)
        #expect(choice?.id == second.id)
    }

    @Test func memeExportWritesA1080By1350PNG() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DelightExport-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let item = DelightItem(
            kind: .meme,
            body: "WENN DER EXPORT – ENDLICH FERTIG",
            emojis: ["🎉"],
            memeTop: "WENN DER EXPORT",
            memeBottom: "ENDLICH FERTIG",
            imageQuery: "desk",
            source: .offline)
        let url = try DelightImageExporter.save(item: item, photo: nil, in: folder)
        let data = try Data(contentsOf: url)
        #expect(Array(data.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = NSBitmapImageRep(data: data)
        #expect(rep?.pixelsWide == 1080)
        #expect(rep?.pixelsHigh == 1350)
    }

    // MARK: Kleinkram

    @Test func noteFrequenciesAreCorrect() {
        #expect(abs((DelightSoundPlayer.frequency(for: "A4") ?? 0) - 440) < 0.01)
        #expect(abs((DelightSoundPlayer.frequency(for: "C4") ?? 0) - 261.6256) < 0.05)
        #expect(DelightSoundPlayer.frequency(for: "H4") == nil)
        #expect(DelightSoundPlayer.frequency(for: "C") == nil)
    }

    @Test func monthAndDayKeysAreStable() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 4, hour: 23))!
        #expect(DelightDateKey.monthKey(for: date, calendar: calendar) == "2026-10")
        #expect(DelightDateKey.dayKey(for: date, calendar: calendar) == "2026-10-04")
    }

    @Test func kindMetadataIsComplete() {
        for kind in DelightKind.allCases {
            #expect(!kind.title.isEmpty)
            #expect(!kind.subtitle.isEmpty)
            #expect(!kind.icon.isEmpty)
            #expect(kind.defaultPalette.count == 3)
            #expect(kind.defaultPalette.allSatisfy { Color.normalizedHex($0) != nil })
            #expect(kind.autoDismissSeconds > 0)
            #expect(DelightKind.allCases.filter { $0.group == kind.group }.contains(kind))
        }
        #expect(DelightKind.allCases.count >= 12)
    }
}
