import Foundation
import SwiftUI
import AppKit

// MARK: - Was ist ein Alltagsversüßer?

/// NEU (Alltagsversüßer): Die 19 Sorten Kleinigkeiten, die „Kritz, der
/// Kritzelgeist“ in den Arbeitstag streut.
///
/// WARUM EIN ENUM UND KEIN `String`: Jeder Typ hat eine eigene Darstellung,
/// eigene Prompt-Regeln und eine eigene Farbe. Als Enum kann keine Stelle
/// im Programm einen Tippfehler in einem Typnamen erzeugen, und der
/// `switch` in der Darstellung ist vom Compiler auf Vollständigkeit
/// geprüft – kommt ein neuer Typ dazu, fällt jede Stelle auf, die ihn noch
/// nicht behandelt.
enum DelightKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case speech
    case meme
    case funFact
    case compliment
    case microChallenge
    case fortuneCookie
    case riddle
    case absurdAward
    case poem
    case songSpark
    case officeWeather
    case horoscope
    case fakeNotification
    case tinyQuest
    case stickerBurst
    case moodGlow
    case soundSpark
    case oracle
    case codename

    var id: String { rawValue }

    /// Robuste Zuordnung einer KI-Antwort zu einem Typ. Die KI schreibt
    /// mal `fortuneCookie`, mal `fortunecookie`, mal mit Leerzeichen –
    /// exakt verglichen wird zuerst, danach ohne Rücksicht auf Groß- und
    /// Kleinschreibung. Unbekanntes ergibt `nil` und wird verworfen.
    static func parsed(from raw: String) -> DelightKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = DelightKind(rawValue: trimmed) { return exact }
        let compact = trimmed
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return DelightKind.allCases.first {
            $0.rawValue.lowercased().filter { character in
                character.isLetter || character.isNumber
            } == compact
        }
    }

    /// Der Name in den Einstellungen und in der Kopfzeile einer Einblendung.
    var title: String {
        switch self {
        case .speech: return "Sprechblase"
        case .meme: return "Kritzelmeme"
        case .funFact: return "Schräges Wissen"
        case .compliment: return "Ehrliches Lob"
        case .microChallenge: return "Mutprobe"
        case .fortuneCookie: return "Glücksknack"
        case .riddle: return "Denkzettel"
        case .absurdAward: return "Preis der Woche"
        case .poem: return "Reimregen"
        case .songSpark: return "Ohrwurm-Skizze"
        case .officeWeather: return "Büro-Wetter"
        case .horoscope: return "Kritzoskop"
        case .fakeNotification: return "Falschmeldung"
        case .tinyQuest: return "Mini-Quest"
        case .stickerBurst: return "Sticker-Regen"
        case .moodGlow: return "Stimmungslicht"
        case .soundSpark: return "Mini-Soundtrack"
        case .oracle: return "Kritz-Orakel"
        case .codename: return "Deckname des Tages"
        }
    }

    /// Ein Satz, der in den Einstellungen unter dem Namen steht.
    var subtitle: String {
        switch self {
        case .speech: return "Kritz sagt etwas, das du gerade nicht erwartet hast."
        case .meme: return "Ein heruntergeladenes Foto, zwei Zeilen Pointe – zum Speichern."
        case .funFact: return "Erfundenes Bürowissen mit erstaunlich gerader Miene."
        case .compliment: return "Ein ehrliches Lob. Ausnahmsweise unironisch."
        case .microChallenge: return "Eine winzige Aufgabe, die in unter einer Minute geht."
        case .fortuneCookie: return "Aufknacken, Weisheit lesen, Glückszahlen behalten."
        case .riddle: return "Drei Antworten, eine davon ist die richtige."
        case .absurdAward: return "Eine feierliche Ehrung für völlig alltägliche Dinge."
        case .poem: return "Ein kleines Gedicht, das sich Buchstabe für Buchstabe aufbaut."
        case .songSpark: return "Eine erfundene Songzeile samt kleiner Melodie."
        case .officeWeather: return "Die Wetterlage über deinem Schreibtisch."
        case .horoscope: return "Was die Sterne heute über deine Dateien sagen."
        case .fakeNotification: return "Eine Systemmeldung, die es zum Glück nicht gibt."
        case .tinyQuest: return "Eine kleine Heldentat mit Häkchen."
        case .stickerBurst: return "Emoji-Konfetti, weil irgendetwas gefeiert werden muss."
        case .moodGlow: return "Ein kurzes Lichtbad in einer von der KI gewählten Farbe."
        case .soundSpark: return "Ein winziger, lokal synthetisierter Ohrwurm."
        case .oracle: return "Frag das Orakel. Es antwortet meistens."
        case .codename: return "Dein Tag bekommt einen geheimen Decknamen."
        }
    }

    var icon: String {
        switch self {
        case .speech: return "bubble.left.and.bubble.right.fill"
        case .meme: return "photo.on.rectangle.angled"
        case .funFact: return "lightbulb.max.fill"
        case .compliment: return "heart.text.square.fill"
        case .microChallenge: return "figure.mind.and.body"
        case .fortuneCookie: return "takeoutbag.and.cup.and.straw.fill"
        case .riddle: return "questionmark.bubble.fill"
        case .absurdAward: return "rosette"
        case .poem: return "text.quote"
        case .songSpark: return "music.note"
        case .officeWeather: return "cloud.sun.fill"
        case .horoscope: return "sparkles"
        case .fakeNotification: return "exclamationmark.triangle.fill"
        case .tinyQuest: return "checkmark.seal.fill"
        case .stickerBurst: return "party.popper.fill"
        case .moodGlow: return "light.max"
        case .soundSpark: return "waveform"
        case .oracle: return "eye.circle.fill"
        case .codename: return "tag.fill"
        }
    }

    /// Wie der Versüßer auf dem Bildschirm erscheint. Mehrere Typen teilen
    /// sich eine Darstellung – das hält die Oberfläche konsistent und macht
    /// neue Typen später billig.
    var presentation: DelightPresentation {
        switch self {
        case .speech, .funFact, .compliment, .officeWeather,
             .horoscope, .fakeNotification, .oracle, .codename:
            return .bubble
        case .meme:
            return .poster
        case .poem, .absurdAward, .songSpark:
            return .note
        case .fortuneCookie:
            return .cookie
        case .riddle, .microChallenge, .tinyQuest:
            return .activity
        case .stickerBurst:
            return .burst
        case .moodGlow:
            return .glow
        case .soundSpark:
            return .sound
        }
    }

    /// Wie lange eine Einblendung ohne Zutun stehen bleibt. Interaktive
    /// Typen bekommen deutlich mehr Zeit – wer gerade ein Rätsel liest,
    /// soll nicht mitten im Nachdenken von einem Timer unterbrochen werden.
    var autoDismissSeconds: TimeInterval {
        switch presentation {
        case .bubble: return 16
        case .note: return 34
        case .poster: return 45
        case .cookie: return 70
        case .activity: return 90
        case .burst: return 7
        case .glow: return 12
        case .sound: return 32
        }
    }

    /// Die Werkfarben. Die KI darf eigene, passende Farben liefern; fehlen
    /// sie oder sind sie unbrauchbar, sieht der Typ trotzdem nach etwas aus.
    var defaultPalette: [String] {
        switch self {
        case .speech: return ["#FFF4D6", "#F2A65A", "#2B2B2B"]
        case .meme: return ["#F4EBD9", "#111111", "#E4572E"]
        case .funFact: return ["#E8F1F2", "#5B8E7D", "#2D3142"]
        case .compliment: return ["#FFE3E3", "#E26D5C", "#3D2C2E"]
        case .microChallenge: return ["#E8F7EE", "#3D9970", "#1B3A2F"]
        case .fortuneCookie: return ["#FFF1D0", "#E09F3E", "#5C3D2E"]
        case .riddle: return ["#EDE7F6", "#6A4C93", "#241E4E"]
        case .absurdAward: return ["#FFF3C4", "#D4A017", "#3B2F00"]
        case .poem: return ["#FDF6E3", "#B56576", "#3A2E2E"]
        case .songSpark: return ["#E3F2FD", "#457B9D", "#1D3557"]
        case .officeWeather: return ["#E0F2FE", "#4A90A4", "#1F3A4D"]
        case .horoscope: return ["#F3E8FF", "#8E6BBE", "#2E1F45"]
        case .fakeNotification: return ["#F5F5F5", "#8A8A8A", "#202020"]
        case .tinyQuest: return ["#FFF7E6", "#F4A261", "#3D2B1F"]
        case .stickerBurst: return ["#FFE066", "#FF6B6B", "#4ECDC4"]
        case .moodGlow: return ["#A8DADC", "#F1FAEE", "#457B9D"]
        case .soundSpark: return ["#E8F8F5", "#2A9D8F", "#173F3A"]
        case .oracle: return ["#F0E6FF", "#9B5DE5", "#2B1B3D"]
        case .codename: return ["#E9F5DB", "#6A994E", "#1F2D17"]
        }
    }

    var group: DelightKindGroup {
        switch self {
        case .speech, .funFact, .compliment, .fakeNotification,
             .officeWeather, .horoscope, .codename, .oracle:
            return .words
        case .meme, .absurdAward, .poem, .songSpark, .fortuneCookie:
            return .surprises
        case .riddle, .microChallenge, .tinyQuest:
            return .interactive
        case .stickerBurst, .moodGlow, .soundSpark:
            return .visual
        }
    }

    var mood: KritzMood {
        switch self {
        case .meme, .absurdAward, .codename: return .smug
        case .riddle, .oracle, .funFact: return .curious
        case .fortuneCookie, .moodGlow, .horoscope: return .sleepy
        case .stickerBurst, .microChallenge: return .wow
        case .compliment, .poem, .songSpark: return .happy
        case .fakeNotification: return .wink
        case .speech, .officeWeather, .tinyQuest, .soundSpark: return .happy
        }
    }
}

/// Die acht Bühnen, auf denen ein Versüßer erscheint.
///
/// `bubble` = Sprechblase unten links, `poster` = Meme-Karte in der Mitte,
/// `note` = Zettel oben rechts, `cookie` = interaktiver Glückskeks,
/// `activity` = Karte mit Rätsel/Aufgabe, `burst` = Konfetti über dem
/// ganzen Fenster, `glow` = kurzes Lichtbad, `sound` = Karte mit Melodie.
enum DelightPresentation: String, Codable, CaseIterable, Hashable {
    case bubble
    case poster
    case note
    case cookie
    case activity
    case burst
    case glow
    case sound
}

/// Die vier Gruppen in der Typen-Auswahl der Einstellungen.
enum DelightKindGroup: String, CaseIterable, Identifiable, Hashable {
    case words
    case surprises
    case interactive
    case visual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .words: return "Worte & Weisheiten"
        case .surprises: return "Überraschungen"
        case .interactive: return "Zum Mitmachen"
        case .visual: return "Für die Augen"
        }
    }

    var subtitle: String {
        switch self {
        case .words: return "Kurze Sprüche, Meldungen und Fundstücke."
        case .surprises: return "Meme, Gedichte, Preise, Kekse."
        case .interactive: return "Rätsel, Aufgaben, Mini-Quests."
        case .visual: return "Konfetti, Licht und kleine Melodien."
        }
    }

    var kinds: [DelightKind] {
        DelightKind.allCases.filter { $0.group == self }
    }
}

/// Woher ein Versüßer stammt. Wird in der Galerie als kleines Abzeichen
/// gezeigt – so ist immer erkennbar, ob DeepSeek gerade kreativ war oder
/// der lokale Vorrat ausgeholfen hat.
enum DelightSource: String, Codable, CaseIterable, Hashable {
    case ai
    case offline

    var label: String {
        switch self {
        case .ai: return "DeepSeek"
        case .offline: return "Lokaler Vorrat"
        }
    }

    var icon: String {
        switch self {
        case .ai: return "sparkles"
        case .offline: return "internaldrive"
        }
    }
}

/// Woher die Fotos für Memes kommen.
///
/// **Warum es diese Wahl gibt:** Ein thematischer Bilderdienst kann zu
/// einer Suchanfrage auch einmal ein unpassendes oder sensibles Foto
/// liefern. Der kuratierte Zufallsvorrat (Picsum/Unsplash) ist langweiliger,
/// aber verlässlich harmlos. Standard ist deshalb die sichere Variante;
/// wer thematische Fotos will, kann sie bewusst einschalten.
enum DelightPhotoSource: String, Codable, CaseIterable, Identifiable, Hashable {
    case curated
    case thematic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .curated: return "Kuratiert & sicher"
        case .thematic: return "Thematisch (Openverse)"
        }
    }

    var subtitle: String {
        switch self {
        case .curated:
            return "Zufällige Fotos aus einem kuratierten Unsplash-Vorrat. Kein Bezug zur Suchanfrage, dafür verlässlich harmlos."
        case .thematic:
            return "Sucht ein passendes, frei lizenziertes Foto zu den von der KI erdachten Begriffen. Mit Inhaltsfilter, aber ohne Garantie auf den perfekten Treffer."
        }
    }
}

/// Wie oft Kritz sich meldet.
enum DelightFrequency: String, Codable, CaseIterable, Identifiable, Hashable {
    case rare
    case normal
    case often
    case party

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rare: return "Ruhig"
        case .normal: return "Normal"
        case .often: return "Oft"
        case .party: return "Dauerbetrieb"
        }
    }

    /// Abstand zwischen zwei automatischen Einblendungen (Sekunden).
    var intervalRange: ClosedRange<Double> {
        switch self {
        case .rare: return 45 * 60...90 * 60
        case .normal: return 20 * 60...45 * 60
        case .often: return 10 * 60...22 * 60
        case .party: return 4 * 60...10 * 60
        }
    }

    /// Harte Obergrenze pro Tag. Verhindert, dass die App an einem langen
    /// Arbeitstag zur Dauerberieselung wird – unabhängig vom Zufallsabstand.
    var dailyLimit: Int {
        switch self {
        case .rare: return 4
        case .normal: return 8
        case .often: return 14
        case .party: return 24
        }
    }

    var summary: String {
        switch self {
        case .rare: return "etwa alle 45–90 Minuten, höchstens 4-mal am Tag"
        case .normal: return "etwa alle 20–45 Minuten, höchstens 8-mal am Tag"
        case .often: return "etwa alle 10–22 Minuten, höchstens 14-mal am Tag"
        case .party: return "etwa alle 4–10 Minuten, höchstens 24-mal am Tag"
        }
    }

    /// Ein zufälliger Abstand innerhalb der gewählten Stufe.
    func nextInterval() -> TimeInterval {
        TimeInterval.random(in: intervalRange)
    }
}

/// Der Ton, in dem die KI schreibt. Diese Auswahl geht in den Prompt –
/// und nur sie (plus Tageszeit/Jahreszeit), nie Inhalte aus der Datenbank.
enum DelightTone: String, Codable, CaseIterable, Identifiable, Hashable {
    case dry
    case pun
    case absurd
    case warm
    case chaos

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dry: return "Trocken"
        case .pun: return "Wortwitzig"
        case .absurd: return "Absurd"
        case .warm: return "Herzlich"
        case .chaos: return "Chaotisch"
        }
    }

    var symbolName: String {
        switch self {
        case .dry: return "face.dashed"
        case .pun: return "theatermasks.fill"
        case .absurd: return "tornado"
        case .warm: return "heart.fill"
        case .chaos: return "sparkles.rectangle.stack.fill"
        }
    }

    /// Der Satz, der im System-Prompt landet. Bewusst als fertiger Text,
    /// damit die Prompt-Datei die einzige Stelle bleibt, an der Tonalität
    /// definiert wird.
    var promptDescriptor: String {
        switch self {
        case .dry:
            return "Trocken, schnodderig und mit gerader Miene. Der Witz entsteht durch Untertreibung, nie durch Ausrufezeichen."
        case .pun:
            return "Wortwitzig und spielerisch. Kalauer sind erlaubt, solange sie überraschend und nicht beleidigend sind."
        case .absurd:
            return "Leicht absurd und unerwartet. Alltägliche Dinge verhalten sich plötzlich seltsam, aber nicht bedrohlich."
        case .warm:
            return "Herzlich, ermutigend und aufrichtig. Kein Kitsch, keine Motivationsposter-Sprache."
        case .chaos:
            return "Chaotisch-fröhlich, wie eine gute Idee um 23:40 Uhr. Kurz, laut gedacht, aber nie unverständlich."
        }
    }
}

// MARK: - Der Versüßer selbst

/// Ein einzelner Alltagsversüßer. Alle Darstellungen lesen aus diesem
/// einen Wert; die KI liefert genau seine Felder als JSON.
struct DelightItem: Codable, Identifiable, Hashable {
    var id: UUID
    var kind: DelightKind
    var title: String
    var body: String
    var punchline: String?
    /// 1–3 Emojis, die als kleine Doodles um die Karte fliegen.
    var emojis: [String]
    /// Drei Hexfarben: Papier, Akzent, Tinte.
    var palette: [String]
    /// Nur für Memes: obere und untere Bildzeile.
    var memeTop: String?
    var memeBottom: String?
    /// Nur für Memes: englische Suchbegriffe für ein frei lizenziertes Foto.
    var imageQuery: String?
    /// Nur für Rätsel: drei Antwortmöglichkeiten.
    var options: [String]
    /// Nur für Rätsel: Index der richtigen Antwort in `options`.
    var answerIndex: Int?
    /// Auflösung, Erklärung oder Orakel-Antwort.
    var answer: String?
    /// Nur für Melodien: Notennamen wie „C4“, „E5“.
    var notes: [String]
    var source: DelightSource
    var createdAt: Date

    init(
        id: UUID = UUID(),
        kind: DelightKind,
        title: String? = nil,
        body: String,
        punchline: String? = nil,
        emojis: [String] = [],
        palette: [String] = [],
        memeTop: String? = nil,
        memeBottom: String? = nil,
        imageQuery: String? = nil,
        options: [String] = [],
        answerIndex: Int? = nil,
        answer: String? = nil,
        notes: [String] = [],
        source: DelightSource = .ai,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title?.isEmpty == false ? (title ?? kind.title) : kind.title
        self.body = body
        self.punchline = punchline
        self.emojis = emojis
        self.palette = palette
        self.memeTop = memeTop
        self.memeBottom = memeBottom
        self.imageQuery = imageQuery
        self.options = options
        self.answerIndex = answerIndex
        self.answer = answer
        self.notes = notes
        self.source = source
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decodeIfPresent(DelightKind.self, forKey: .kind)) ?? .speech
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? kind.title
        if title.isEmpty { title = kind.title }
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? ""
        punchline = try? c.decodeIfPresent(String.self, forKey: .punchline)
        emojis = (try? c.decodeIfPresent([String].self, forKey: .emojis)) ?? []
        palette = (try? c.decodeIfPresent([String].self, forKey: .palette)) ?? []
        memeTop = try? c.decodeIfPresent(String.self, forKey: .memeTop)
        memeBottom = try? c.decodeIfPresent(String.self, forKey: .memeBottom)
        imageQuery = try? c.decodeIfPresent(String.self, forKey: .imageQuery)
        options = (try? c.decodeIfPresent([String].self, forKey: .options)) ?? []
        answerIndex = try? c.decodeIfPresent(Int.self, forKey: .answerIndex)
        answer = try? c.decodeIfPresent(String.self, forKey: .answer)
        notes = (try? c.decodeIfPresent([String].self, forKey: .notes)) ?? []
        source = (try? c.decodeIfPresent(DelightSource.self, forKey: .source)) ?? .ai
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? .distantPast
    }

    /// Drei gültige Farben, notfalls aus den Werkfarben des Typs ergänzt.
    var resolvedPalette: [String] {
        var result: [String] = []
        for raw in palette {
            guard let hex = Color.normalizedHex(raw), !result.contains(hex) else { continue }
            result.append(hex)
            if result.count == 3 { break }
        }
        for hex in kind.defaultPalette where result.count < 3 {
            if !result.contains(hex) { result.append(hex) }
        }
        return Array(result.prefix(3))
    }

    var paletteColors: [Color] {
        resolvedPalette.map { Color(hex: $0) }
    }

    /// Papier-, Akzent- und Tintenfarbe – die drei Rollen, die alle Karten
    /// verwenden. Fehlt eine Farbe, springt die Werkpalette ein.
    var paperColor: Color { paletteColors.first ?? Color(hex: "#FFF4D6") }
    var accentColor: Color { paletteColors.count > 1 ? paletteColors[1] : .orange }
    var inkColor: Color { paletteColors.count > 2 ? paletteColors[2] : .black }

    /// Für Sprachnotizen, Kopieren und die Galerie.
    var plainText: String {
        var parts: [String] = [body]
        if let punchline, !punchline.isEmpty { parts.append(punchline) }
        if kind == .meme {
            let top = memeTop ?? ""
            let bottom = memeBottom ?? ""
            if !top.isEmpty || !bottom.isEmpty {
                parts = [top, bottom].filter { !$0.isEmpty }
            }
        }
        return parts.joined(separator: " – ")
    }

    var hasBody: Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Die Datei-Endung im Cache ist bewusst `.jpg`; für die Anzeige
    /// brauchen wir nur eine stabile Kennung.
    var stableTextKey: String {
        body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - Anzeige & Verlauf

/// Eine konkrete Einblendung. Der `id`-Wert ist pro Anzeige frisch und
/// dient SwiftUI als Identität für Ein- und Ausblendanimationen.
struct DelightShow: Identifiable, Equatable {
    enum Reason: String, Equatable {
        case scheduled
        case launch
        case manual
        case generationTest
    }

    let id: UUID
    let item: DelightItem
    let reason: Reason
    let shownAt: Date

    init(item: DelightItem, reason: Reason) {
        self.id = UUID()
        self.item = item
        self.reason = reason
        self.shownAt = Date()
    }

    var autoDismissSeconds: TimeInterval { item.kind.autoDismissSeconds }
}

enum DelightReaction: String, Codable, Hashable {
    case loved
    case dismissed
}

/// Ein Eintrag im Verlauf. Bewusst klein gehalten – die eigentlichen
/// Inhalte stehen im Cache, hier wird nur festgehalten, was wann gezeigt
/// wurde. So bleibt die Datei auch nach Monaten winzig.
struct DelightHistoryEntry: Codable, Identifiable, Hashable {
    var id: UUID
    var itemID: UUID
    var kind: DelightKind
    var shownAt: Date
    var reaction: DelightReaction?
    var source: DelightSource
    var textPreview: String

    init(
        id: UUID = UUID(),
        itemID: UUID,
        kind: DelightKind,
        shownAt: Date = Date(),
        reaction: DelightReaction? = nil,
        source: DelightSource,
        textPreview: String
    ) {
        self.id = id
        self.itemID = itemID
        self.kind = kind
        self.shownAt = shownAt
        self.reaction = reaction
        self.source = source
        self.textPreview = textPreview
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        itemID = (try? c.decodeIfPresent(UUID.self, forKey: .itemID)) ?? UUID()
        kind = (try? c.decodeIfPresent(DelightKind.self, forKey: .kind)) ?? .speech
        shownAt = (try? c.decodeIfPresent(Date.self, forKey: .shownAt)) ?? .distantPast
        reaction = try? c.decodeIfPresent(DelightReaction.self, forKey: .reaction)
        source = (try? c.decodeIfPresent(DelightSource.self, forKey: .source)) ?? .offline
        textPreview = (try? c.decodeIfPresent(String.self, forKey: .textPreview)) ?? ""
    }
}

// MARK: - Stimmung des Maskottchens

/// Kritz hat fünf Gesichter. Die Zuordnung zum Versüßer-Typ ist absichtlich
/// grob: Ein Meme ist eher verschmitzt, ein Rätsel neugierig, ein
/// Glückskeks verschlafen.
enum KritzMood: String, Hashable {
    case happy
    case curious
    case smug
    case sleepy
    case wow
    case wink
}

// MARK: - Kontext für den Prompt

/// Alles, was Kritz über den Moment wissen darf. Bewusst OHNE Kunden-,
/// Projekt- oder Dateinamen: Der Prompt enthält nur Tageszeit, Wochentag,
/// Jahreszeit, den gewählten Ton und die aktivierten Typen.
struct DelightContext: Equatable, Sendable {
    var hour: Int
    var weekday: String
    var partOfDay: String
    var season: String
    var isWeekend: Bool
    var tone: DelightTone
    var enabledKinds: [DelightKind]
    var todayCount: Int
    var stockCount: Int

    static func current(
        tone: DelightTone,
        enabledKinds: [DelightKind],
        todayCount: Int,
        stockCount: Int,
        date: Date = Date(),
        calendar: Calendar = .current
    ) -> DelightContext {
        let hour = calendar.component(.hour, from: date)
        let weekdayIndex = calendar.component(.weekday, from: date) // 1 = Sonntag
        let weekdays = ["Sonntag", "Montag", "Dienstag", "Mittwoch",
                        "Donnerstag", "Freitag", "Samstag"]
        let month = calendar.component(.month, from: date)

        let partOfDay: String
        switch hour {
        case 5..<11: partOfDay = "Morgen"
        case 11..<14: partOfDay = "Mittag"
        case 14..<18: partOfDay = "Nachmittag"
        case 18..<22: partOfDay = "Abend"
        default: partOfDay = "tiefe Nacht"
        }

        let season: String
        switch month {
        case 3...5: season = "Frühling"
        case 6...8: season = "Sommer"
        case 9...11: season = "Herbst"
        default: season = "Winter"
        }

        return DelightContext(
            hour: hour,
            weekday: weekdays[max(0, min(weekdays.count - 1, weekdayIndex - 1))],
            partOfDay: partOfDay,
            season: season,
            isWeekend: weekdayIndex == 1 || weekdayIndex == 7,
            tone: tone,
            enabledKinds: enabledKinds,
            todayCount: todayCount,
            stockCount: stockCount
        )
    }

    /// Der kompakte Kontextblock im User-Prompt.
    var promptSummary: String {
        let kindList = enabledKinds.map(\.rawValue).joined(separator: ", ")
        return """
        - Wochentag: \(weekday)\(isWeekend ? " (Wochenende)" : "")
        - Tageszeit: \(partOfDay), \(hour) Uhr
        - Jahreszeit: \(season)
        - Gewünschter Ton: \(tone.displayName) – \(tone.promptDescriptor)
        - Erlaubte kinds: \(kindList.isEmpty ? "speech" : kindList)
        - Heute bereits gezeigt: \(todayCount)
        """
    }
}

// MARK: - Datums- und Zahlenhelfer

enum DelightDateKey {
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "de_DE")))
    }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: "de_DE")
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

enum DelightFormat {
    static let german = Locale(identifier: "de_DE")

    /// Mikro-Dollar → deutsche Cent-Anzeige. 10 000 Mikro-Dollar sind
    /// genau ein Cent.
    static func cents(_ micros: Int) -> String {
        let cents = Double(micros) / 10_000.0
        return String(format: "%.2f ct", locale: german, cents)
    }

    static func centsNumber(_ micros: Int) -> String {
        let cents = Double(micros) / 10_000.0
        return String(format: "%.2f", locale: german, cents)
    }

    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(german))
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f %%", locale: german, value * 100)
    }
}

// MARK: - Farben

extension Color {
    /// Nimmt `#RRGGBB`, `RRGGBB`, `#RGB` oder `RGB` und liefert eine Farbe.
    /// Ungültige Angaben werden zu einem neutralen Grau – die Oberfläche
    /// soll nie wegen einer kaputten KI-Farbe abstürzen.
    init(hex raw: String) {
        guard let hex = Self.normalizedHex(raw) else {
            self = Color(white: 0.5)
            return
        }
        // `normalizedHex` liefert die Farbe MIT führendem „#“, Scanner
        // erwartet die reine Hexfolge. Ohne dieses Abschneiden wäre jede
        // Farbe schwarz – ein Fehler, den man erst an der gezeichneten
        // Figur sieht.
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let scanner = Scanner(string: digits)
        var value: UInt64 = 0
        scanner.scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }

    /// Prüft und normalisiert eine Hexfarbe. Das ist die einzige Stelle,
    /// die entscheidet, was als gültige Farbe durchgeht.
    static func normalizedHex(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 3 {
            value = value.map { "\($0)\($0)" }.joined()
        }
        guard value.count == 6 else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return "#" + value.uppercased()
    }

    /// Eine abgedunkelte Variante für Ränder und Schatten.
    func delightDarkened(by amount: Double = 0.18) -> Color {
        // Bewusst über NSColor: SwiftUI bietet keine öffentliche
        // Komponentenabfrage, NSColor schon.
        guard let ns = NSColor(self).usingColorSpace(.deviceRGB) else { return self }
        return Color(
            red: max(0, ns.redComponent - amount),
            green: max(0, ns.greenComponent - amount),
            blue: max(0, ns.blueComponent - amount)
        )
    }
}

// MARK: - Text-Hygiene

/// Die KI ist kreativ, aber nicht immer ordentlich. Diese Helfer kürzen,
/// normalisieren und entschärfen, was aus dem Netz kommt – an EINER Stelle,
/// damit alle Darstellungen dieselben Grenzen kennen.
enum DelightText {
    static func cleaned(_ raw: String, maxLength: Int, keepLineBreaks: Bool = false) -> String {
        var value = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if !keepLineBreaks {
            value = value.replacingOccurrences(of: "\n", with: " ")
        }
        // Mehrfache Leerzeichen zusammenfassen.
        while value.contains("  ") {
            value = value.replacingOccurrences(of: "  ", with: " ")
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Markdown-Reste und Anführungszeichen, die die KI gern mitschickt.
        if value.hasPrefix("**"), value.hasSuffix("**"), value.count > 4 {
            value = String(value.dropFirst(2).dropLast(2))
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'„“”‚‘’ "))
        if value.count > maxLength {
            value = String(value.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    static func isReference(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.contains("http://") || lower.contains("https://") || lower.contains("www.")
    }

    /// Ein sehr kleiner Sicherheitsfilter für KI-Texte. Der Prompt verbietet
    /// solche Inhalte bereits – diese Liste ist die letzte Verteidigungslinie
    /// für den Fall, dass das Modell trotzdem danebenliegt. Bewusst kurz und
    /// auf eindeutige Fälle beschränkt, damit harmlose Sprüche nicht
    /// versehentlich verschwinden.
    private static let forbiddenFragments: [String] = [
        "nazi", "hitler", "holocaust", "genozid",
        "porno", "pornografie", "pornographie", "sex", "sexuell", "sexismus",
        "vergewaltig", "missbrauch", "missbraucht",
        "suizid", "selbstmord", "umbringen", "töten", "tötet", "tötung",
        "waffe", "waffen", "terror", "terrorist",
        "krieg", "kriegs", "gewalttätig", "gewaltverherrlich", "folter",
        "drogen", "kokain", "heroin"
    ]

    static func isSafeForDelight(_ value: String) -> Bool {
        let lower = value.lowercased()
        return !forbiddenFragments.contains { lower.contains($0) }
    }

    static func oneOf(_ candidates: [String], at index: Int) -> String {
        guard !candidates.isEmpty else { return "" }
        return candidates[((index % candidates.count) + candidates.count) % candidates.count]
    }
}

// MARK: - Zufall mit stabiler Kennung

/// Ein winziger deterministischer Zufallsgenerator (SplitMix64). Damit
/// bekommt dieselbe Meme-Kennung immer dieselbe Bildauswahl, auch nach
/// einem Neustart – und die Galerie zeigt nicht bei jedem Öffnen ein
/// anderes Foto.
struct DelightRandom {
    private var state: UInt64

    init(seed: String) {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        state = hash == 0 ? 0x9E3779B97F4A7C15 : hash
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func int(below upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }

    mutating func double() -> Double {
        Double(next() % 10_000) / 10_000.0
    }
}
