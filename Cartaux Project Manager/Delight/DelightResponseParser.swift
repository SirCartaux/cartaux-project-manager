import Foundation
import SwiftUI

/// Verwandelt die JSON-Antwort von DeepSeek in `DelightItem`s.
///
/// WARUM HIER SO VIEL MISSTRAUEN STECKT: Ein Sprachmodell hält sich fast
/// immer an das Format – aber „fast immer“ ist bei einer Datei, die später
/// die Oberfläche speist, nicht genug. Unbekannte Typen, zu lange Texte,
/// fehlende Pflichtfelder, kaputte Hexfarben und Codezäune werden hier
/// zentral abgefangen. Die Views können sich anschließend darauf verlassen,
/// dass jedes Item anzeigbar ist.
enum DelightResponseParser {

    static func parse(
        content: String,
        source: DelightSource = .ai,
        now: Date = Date()
    ) -> [DelightItem] {
        guard let data = cleanedJSONData(from: content) else { return [] }
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return []
        }

        let rawItems: [Any]
        if let dictionary = root as? [String: Any] {
            if let array = dictionary["delights"] as? [Any] {
                rawItems = array
            } else if let array = dictionary["items"] as? [Any] {
                rawItems = array
            } else if dictionary["kind"] != nil {
                rawItems = [dictionary]
            } else {
                rawItems = []
            }
        } else if let array = root as? [Any] {
            rawItems = array
        } else {
            rawItems = []
        }

        var result: [DelightItem] = []
        var seenKeys = Set<String>()

        for raw in rawItems {
            guard let dictionary = raw as? [String: Any] else { continue }
            guard let kindRaw = string(dictionary["kind"]),
                  let kind = DelightKind.parsed(from: kindRaw) else { continue }

            guard let item = makeItem(from: dictionary, kind: kind, source: source, now: now) else { continue }
            let key = item.stableTextKey
            guard !key.isEmpty, !seenKeys.contains(key) else { continue }
            seenKeys.insert(key)
            result.append(item)
            if result.count >= 24 { break }
        }

        return result
    }

    // MARK: - Ein Item

    private static func makeItem(
        from dictionary: [String: Any],
        kind: DelightKind,
        source: DelightSource,
        now: Date
    ) -> DelightItem? {
        var top = cleaned(string(dictionary["memeTop"]), limit: 48)
        var bottom = cleaned(string(dictionary["memeBottom"]), limit: 48)
        let rawBody = string(dictionary["body"]) ?? ""
        let titleText = string(dictionary["title"]) ?? ""
        var body = DelightText.cleaned(
            rawBody,
            maxLength: kind == .poem ? 420 : 220,
            keepLineBreaks: kind == .poem)

        if (top?.isEmpty ?? true), (bottom?.isEmpty ?? true), kind == .meme {
            // Die KI hat die Bildzeilen vergessen (oder nur `body` gefüllt).
            // Ein Meme ohne Text wäre leer – also den Body sinnvoll aufteilen.
            if let separator = body.range(of: " – ") {
                top = cleaned(String(body[..<separator.lowerBound]), limit: 48)
                bottom = cleaned(String(body[separator.upperBound...]), limit: 48)
            } else {
                top = cleaned(kind.title.uppercased(), limit: 48)
                bottom = cleaned(body, limit: 48) ?? ""
            }
        }

        if kind == .meme {
            if let safeTop = top, !safeTop.isEmpty { top = safeTop }
            if let safeBottom = bottom, !safeBottom.isEmpty { bottom = safeBottom }
            if body.isEmpty {
                body = [top, bottom].compactMap { $0 }.joined(separator: " – ")
            }
        }

        if body.isEmpty {
            switch kind {
            case .stickerBurst:
                body = "Kritz hat Konfetti gefunden. Es musste raus."
            case .moodGlow:
                body = "Ein kurzes Lichtbad für diesen Moment."
            default:
                return nil
            }
        }

        // Links, Codezäune und Ähnliches haben in einer Einblendung nichts
        // verloren. Lieber verwerfen als eine halbe Webseite anzeigen.
        guard !DelightText.isReference(body),
              !body.contains("```"),
              body.count >= 2 else { return nil }

        let safetyCheck = [body, titleText, string(dictionary["punchline"]) ?? "",
                           string(dictionary["answer"]) ?? "",
                           (stringArray(dictionary["options"]) ?? []).joined(separator: " ")]
            .joined(separator: " ")
        guard DelightText.isSafeForDelight(safetyCheck) else { return nil }

        let title = cleaned(string(dictionary["title"]), limit: 48).flatMap { $0.isEmpty ? nil : $0 } ?? kind.title
        let punchline = cleaned(string(dictionary["punchline"]), limit: 110).flatMap { $0.isEmpty ? nil : $0 }

        var emojis = (stringArray(dictionary["emojis"]) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains { $0.isWhitespace } }
            .map { String($0.prefix(8)) }
        if emojis.count > 4 { emojis = Array(emojis.prefix(4)) }

        let palette = resolvedPalette(stringArray(dictionary["palette"]), kind: kind)

        var options = (stringArray(dictionary["options"]) ?? [])
            .map { cleaned($0, limit: 48) ?? "" }
            .filter { !$0.isEmpty }
        if options.count > 4 { options = Array(options.prefix(4)) }

        var answerIndex = integer(dictionary["answerIndex"])
        if options.count < 2 {
            answerIndex = nil
        } else if let index = answerIndex {
            answerIndex = min(max(0, index), options.count - 1)
        }

        let answer = cleaned(string(dictionary["answer"]), limit: 220).flatMap { $0.isEmpty ? nil : $0 }

        var imageQuery = cleaned(string(dictionary["imageQuery"]), limit: 80).flatMap { $0.isEmpty ? nil : $0 }
        if kind == .meme, imageQuery == nil {
            imageQuery = "creative studio workspace"
        }
        if let query = imageQuery, DelightText.isReference(query) {
            imageQuery = nil
        }

        let notes = normalizedNotes(stringArray(dictionary["notes"]))
            ?? ["C4", "E4", "G4", "A4", "C5", "E5", "G5"]

        // Für einen Glückskeks braucht die Rückseite sechs Zahlen. Wenn die
        // KI keine gültigen geliefert hat, werden sie deterministisch aus
        // dem Text abgeleitet – dann sind sie wenigstens immer dieselben
        // für denselben Keks.
        if kind == .fortuneCookie {
            let numbers = options.compactMap { Int($0) }.filter { (1...99).contains($0) }
            if Set(numbers).count < 6 {
                options = fortuneNumbers(seed: body)
            } else {
                options = Array(Set(numbers)).sorted().prefix(6).map(String.init)
            }
        }

        return DelightItem(
            kind: kind,
            title: title,
            body: body,
            punchline: punchline,
            emojis: emojis,
            palette: palette,
            memeTop: top,
            memeBottom: bottom,
            imageQuery: imageQuery,
            options: options,
            answerIndex: answerIndex,
            answer: answer,
            notes: kind == .songSpark || kind == .soundSpark ? notes : [],
            source: source,
            createdAt: now)
    }

    // MARK: - JSON-Vorbereitung

    /// Entfernt Codezäune und alles vor dem ersten `{` bzw. nach dem
    /// letzten `}`. Modelle packen ihre JSON-Antwort gern in ```json … ```,
    /// obwohl `response_format` das verbietet.
    static func cleanedJSONData(from content: String) -> Data? {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            text = String(text[start...end])
        } else if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end {
            text = String(text[start...end])
        }
        return text.data(using: .utf8)
    }

    // MARK: - Helfer

    private static func string(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func stringArray(_ value: Any?) -> [String]? {
        if let array = value as? [String] { return array }
        if let array = value as? [Any] {
            return array.compactMap { string($0) }
        }
        if let single = value as? String {
            return [single]
        }
        return nil
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func cleaned(_ raw: String?, limit: Int, keepLineBreaks: Bool = false) -> String? {
        guard let raw else { return nil }
        return DelightText.cleaned(raw, maxLength: limit, keepLineBreaks: keepLineBreaks)
    }

    private static func resolvedPalette(_ raw: [String]?, kind: DelightKind) -> [String] {
        var result: [String] = []
        for color in raw ?? [] {
            guard let hex = Color.normalizedHex(color), !result.contains(hex) else { continue }
            result.append(hex)
            if result.count == 3 { break }
        }
        for hex in kind.defaultPalette where result.count < 3 {
            if !result.contains(hex) { result.append(hex) }
        }
        return Array(result.prefix(3))
    }

    private static func normalizedNotes(_ raw: [String]?) -> [String]? {
        guard let raw else { return nil }
        let allowed = CharacterSet(charactersIn: "ABCDEFG#b0123456789")
        var result: [String] = []
        for note in raw {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count == 2 || trimmed.count == 3 else { continue }
            guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { continue }
            let normalized = trimmed.uppercased()
            guard "ABCDEFG".contains(normalized.first ?? "X") else { continue }
            result.append(normalized)
        }
        let unique = Array(NSOrderedSet(array: result)) as? [String] ?? result
        return unique.isEmpty ? nil : Array(unique.prefix(8))
    }

    private static func fortuneNumbers(seed: String) -> [String] {
        var random = DelightRandom(seed: seed)
        var numbers: [Int] = []
        while numbers.count < 6 {
            let value = 1 + random.int(below: 99)
            if !numbers.contains(value) { numbers.append(value) }
        }
        return numbers.sorted().map(String.init)
    }
}
