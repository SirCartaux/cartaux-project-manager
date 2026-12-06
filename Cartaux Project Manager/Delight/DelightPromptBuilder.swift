import Foundation

/// Eine einzelne Nachricht an die Chat-Completions-API. Bewusst exakt so
/// benannt wie im JSON der Schnittstelle, damit die Anfrage ohne weitere
/// Übersetzungsschicht auskommt.
struct DeepSeekMessage: Codable, Sendable, Hashable {
    let role: String
    let content: String

    static func system(_ content: String) -> DeepSeekMessage {
        DeepSeekMessage(role: "system", content: content)
    }

    static func user(_ content: String) -> DeepSeekMessage {
        DeepSeekMessage(role: "user", content: content)
    }
}

/// Prompt und Token-Schätzung in einem Wert. Die Schätzung wird VOR der
/// Anfrage gebraucht, um das Budget hart zu begrenzen – deshalb muss sie
/// ohne Netzwerk und ohne Tokenizer auskommen.
struct DelightPrompt {
    let messages: [DeepSeekMessage]
    /// Konservative Obergrenze für die Eingabe-Token.
    let estimatedInputTokens: Int
}

/// Baut den Prompt für eine ganze Portion Alltagsversüßer.
///
/// **Warum eine PORTION und nicht ein einzelner Spruch?** Jede Anfrage
/// kostet mindestens die Systemanweisung. Bei einem einzelnen Satz wäre
/// der Prompt länger als die Antwort – das Budget wäre nach wenigen
/// Einblendungen aufgebraucht. Eine Portion von 8–14 Versüßern teilt sich
/// diese Fixkosten und reicht je nach Häufigkeit mehrere Wochen.
enum DelightPromptBuilder {

    /// Die Anzahl der Einträge, die für diese Portion angefragt wird.
    /// Bei vielen aktivierten Typen etwas mehr, bei wenigen weniger.
    static func batchCount(for enabledKinds: [DelightKind]) -> Int {
        switch enabledKinds.count {
        case 0: return 0
        case 1...3: return 6
        case 4...7: return 8
        case 8...12: return 10
        default: return 12
        }
    }

    static func makePrompt(context: DelightContext, count: Int) -> DelightPrompt {
        let messages = [
            DeepSeekMessage.system(systemPrompt(count: count)),
            DeepSeekMessage.user(userPrompt(context: context, count: count))
        ]
        let rawCharacters = messages.reduce(0) { $0 + $1.content.count }
        // Deutsch braucht erfahrungsgemäß etwa 3–3,5 Zeichen pro Token.
        // 2,8 Zeichen/Token + 20 % Aufschlag ist absichtlich pessimistisch:
        // Eine zu niedrige Schätzung würde das Budget sprengen, eine zu
        // hohe kostet nur etwas Reserve.
        let estimate = Int(ceil(Double(rawCharacters) / 2.8 * 1.2)) + 120
        return DelightPrompt(messages: messages, estimatedInputTokens: estimate)
    }

    static func systemPrompt(count: Int) -> String {
        """
        Du bist „Kritz", der Kritzelgeist in der macOS-Projektmanagement-App „Cartaux". Du erfindest kurze Alltagsversüßer für eine kreative Person, die viel allein am Schreibtisch arbeitet. Deine Schnipsel tauchen mitten in der Arbeit auf, lassen kurz schmunzeln und verschwinden wieder.

        TON: schlagfertig, warm, leicht absurd, niemals kitschig, belehrend oder verletzend. Du duzt die Person. Keine Werbung, keine Politik, keine Gesundheits-, Finanz- oder Rechtsratschläge, keine Anspielungen auf echte Personen, Marken oder geschützte Werke. Keine Links. Keine Behauptungen über echte Fakten – erfundene Büro-Weisheiten dürfen gern plausibel klingen, werden aber nicht als Wahrheit ausgegeben.

        ANTWORTFORMAT: Antworte AUSSCHLIESSLICH mit einem JSON-Objekt, ohne Markdown, ohne Kommentar, ohne Codezaun. Exakt diese Struktur:
        {"delights":[{"kind":"speech","title":"...","body":"...","punchline":"...","emojis":["✨"],"palette":["#FFF4D6","#F2A65A","#2B2B2B"],"memeTop":"...","memeBottom":"...","imageQuery":"...","options":["..."],"answerIndex":0,"answer":"...","notes":["C4","E4","G4"]}]}

        REGELN:
        - Erzeuge GENAU \(count) Einträge. Jeder Eintrag hat genau ein `kind` aus der erlaubten Liste.
        - Mische die Typen; zwei Einträge desselben Typs nur, wenn es nicht anders geht.
        - `title` höchstens 36 Zeichen, `body` höchstens 180 Zeichen, `punchline` höchstens 90 Zeichen.
        - Für `meme`: `memeTop` und `memeBottom` (je höchstens 42 Zeichen) sowie `imageQuery` sind Pflicht. `imageQuery` sind 2–4 englische, konkrete, fotografierbare Begriffe, ohne Marken und ohne Menschen im Close-up.
        - Für `riddle`: `options` enthält genau 3 Antworten (je höchstens 40 Zeichen), `answerIndex` ist 0, 1 oder 2, `answer` ist die kurze Erklärung, `body` die Rätselfrage.
        - Für `microChallenge` und `tinyQuest`: `body` ist eine konkrete Aufgabe, die in höchstens 60 Sekunden machbar ist; `punchline` ist die augenzwinkernde Belohnung.
        - Für `fortuneCookie`: `body` ist die Weisheit; `options` enthält sechs verschiedene Glückszahlen als Strings zwischen 1 und 99.
        - Für `songSpark` und `soundSpark`: `notes` enthält 5–8 Noten aus C4, D4, E4, G4, A4, C5, D5, E5, G5, A5; `body` ist eine kurze Songzeile oder Beschreibung; `punchline` ist das Genre.
        - `palette` enthält genau drei zueinander passende Hexfarben (Papier, Akzent, Tinte); `emojis` ein bis drei passende Emojis.
        - Erfinde alles selbst. Keine Wiederholungen, keine Kalenderweisheiten („Carpe diem"), kein Firmensprech, keine Frage-Antwort-Floskeln.
        - Schreibe auf Deutsch. Die App setzt deine Texte unverändert ein.
        """
    }

    static func userPrompt(context: DelightContext, count: Int) -> String {
        """
        Kontext für diese Portion:
        \(context.promptSummary)

        Bitte liefere \(count) frische Einträge als JSON. Beginne nicht mit einer Begrüßung und entschuldige dich nicht.
        """
    }

    /// Schätzt die Eingabe-Token eines beliebigen Textes. Wird auch für
    /// die Anzeige „geschätzt“ im Fehlerfall verwendet.
    static func estimatedTokens(for text: String) -> Int {
        Int(ceil(Double(text.count) / 2.8)) + 20
    }
}
