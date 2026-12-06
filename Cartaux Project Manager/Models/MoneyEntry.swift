import Foundation

// MARK: - Währung

/// NEU (Geld-eintragen-Feature): Die Währung eines Betrags.
///
/// WARUM ES DIESEN TYP ÜBERHAUPT GIBT: Fiverr zahlt in US-Dollar aus und
/// rechnet selbst in Euro um – zu einem Kurs und zu einem Zeitpunkt, die
/// diese App nicht kennt. Eine Umrechnung hier wäre zwangsläufig falsch.
/// Deshalb werden Euro und US-Dollar in der kompletten App GETRENNT
/// geführt und niemals addiert. Jeder Geldwert trägt seine Währung mit
/// sich, statt sie zu erraten.
enum MoneyCurrency: String, Codable, CaseIterable, Identifiable, Hashable {
    case euro
    case usDollar

    var id: String { rawValue }

    /// ISO-Code, für kompakte Beschriftungen ("EUR"/"USD").
    var code: String {
        switch self {
        case .euro: return "EUR"
        case .usDollar: return "USD"
        }
    }

    var displayName: String {
        switch self {
        case .euro: return "Euro"
        case .usDollar: return "US-Dollar"
        }
    }

    /// Währungszeichen, für Badges und Piktogramme.
    var symbol: String {
        switch self {
        case .euro: return "€"
        case .usDollar: return "$"
        }
    }

    /// Locale für die Formatierung – bewusst NICHT das System-Locale.
    ///
    /// Ein Dollar-Betrag soll auch auf einem deutschen Rechner als
    /// "$1,250.00" erscheinen, nicht als "1.250,00 $". Nur so ist auf einen
    /// Blick klar, in welcher Währung eine Zahl steht – genau das ist bei
    /// der getrennten Buchführung (siehe Typ-Kommentar oben) überlebens-
    /// wichtig.
    var localeIdentifier: String {
        switch self {
        case .euro: return "de_DE"
        case .usDollar: return "en_US"
        }
    }

    /// Formatiert einen Betrag in DIESER Währung, inklusive Währungszeichen.
    func formatted(_ amount: Double) -> String {
        MoneyFormatting.string(amount, currency: self)
    }

    /// Die jeweils andere Währung – die eigentliche Umstellung des
    /// Währungssymbols im Formular ist ein einziger Aufruf davon.
    var flipped: MoneyCurrency {
        switch self {
        case .euro: return .usDollar
        case .usDollar: return .euro
        }
    }
}

// MARK: - Quelle

/// NEU: Woher ein Geldbetrag kommt, der NICHT über eine Rechnung läuft.
///
/// Fiverr-Aufträge werden über die Plattform abgerechnet – dafür gibt es
/// bewusst keine Rechnung. Bargeld wird ebenfalls ohne Rechnung bezahlt.
/// Beide Fälle können in dieser App erfasst werden, damit die Buchhaltung
/// vollständig ist.
enum MoneySource: String, Codable, CaseIterable, Identifiable, Hashable {
    case fiverr
    case cash

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fiverr: return "Fiverr"
        case .cash: return "Bar"
        }
    }

    /// SF-Symbol für Badges/Zeilen.
    var symbolName: String {
        switch self {
        case .fiverr: return "globe"
        case .cash: return "banknote"
        }
    }

    /// Zusätzliche Erklärung, die im Formular unter der Auswahl steht.
    var explanation: String {
        switch self {
        case .fiverr:
            return "Fiverr zahlt in der Regel in US-Dollar aus – deshalb ist USD voreingestellt. Über das Währungssymbol neben dem Betrag lässt sich auf Euro umstellen."
        case .cash:
            return "Bargeld wird in der Regel in Euro geführt – deshalb ist EUR voreingestellt. Über das Währungssymbol neben dem Betrag lässt sich auf US-Dollar umstellen."
        }
    }

    /// Die Währung, mit der diese Quelle VOREINGESTELLT wird.
    ///
    /// WICHTIG (geändert): Das ist nur noch ein Startwert, keine Festlegung.
    /// Quelle und Währung sind voneinander unabhängig – man kann einen
    /// Fiverr-Auftrag also auch in Euro erfassen (z.B. weil der
    /// Euro-Betrag bereits umgerechnet vorliegt). Umgestellt wird die
    /// Währung über das Währungssymbol neben dem Betragsfeld (ein Klick
    /// dreht sie um).
    ///
    /// Die TRENNUNG selbst bleibt dabei unangetastet: Sie findet nicht mehr
    /// über die Quelle statt, sondern über `MoneyEntry.currency` – die
    /// Summen werden weiterhin strikt pro Währung gebildet und niemals
    /// umgerechnet (siehe `MoneyCurrency` und `EarningsSummary`).
    var defaultCurrency: MoneyCurrency {
        switch self {
        case .fiverr: return .usDollar
        case .cash: return .euro
        }
    }
}

// MARK: - Eintrag

/// NEU (Geld-eintragen-Feature): Ein einzelner Betrag, der ohne Rechnung
/// eingenommen wurde (Fiverr oder Bargeld), fest verbunden mit seinem
/// Datum. Das ist der Kern der Anforderung "wenn man auf ok drückt, weiß
/// das Programm fest, dass an diesem Datum dieses Geld erwirtschaftet
/// wurde".
///
/// Lebt pro Kunde (siehe `Client.moneyEntries`), genau wie `Invoice` –
/// erfasst wird der Eintrag schließlich über das Rechnungs-Fenster des
/// gerade ausgewählten Kunden.
struct MoneyEntry: Identifiable, Codable, Hashable {

    let id: UUID

    /// Tag der Einnahme. Bestimmt, in welchem Monat/Jahr der Betrag in der
    /// Buchhaltung landet.
    var date: Date

    /// Der Betrag in `currency` – keine Vorzeichenlogik, nur positive
    /// Einnahmen.
    var amount: Double

    var source: MoneySource

    /// Die Währung dieses Betrags.
    ///
    /// Wird beim Erfassen aus `source.defaultCurrency` vorbelegt, ist aber
    /// FREI umstellbar (ein Klick auf das Währungssymbol neben dem
    /// Betragsfeld dreht sie um). Quelle und Währung sind also unabhängig –
    /// ein Fiverr-Auftrag kann in Dollar ODER in Euro erfasst werden.
    ///
    /// Genau dieser Wert entscheidet später, in welcher der beiden
    /// getrennten Summen der Betrag landet (siehe `EarningsSummary`).
    var currency: MoneyCurrency

    /// Freie Notiz, z.B. Auftragsnummer oder Projektname.
    var note: String?

    init(
        id: UUID = UUID(),
        date: Date,
        amount: Double,
        source: MoneySource,
        currency: MoneyCurrency? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.date = date
        self.amount = amount
        self.source = source
        // Ohne ausdrückliche Angabe gilt der Standard der Quelle.
        self.currency = currency ?? source.defaultCurrency
        self.note = note
    }

    /// Die Zusatzinfo, die in der Projektliste NACH dem Titel steht.
    ///
    /// Bewusst hier und nicht in der View: Die Regel "Notiz, sonst der
    /// Hinweis, dass es keine Rechnung gibt" ist eine Eigenschaft des
    /// Eintrags, keine Frage der Darstellung.
    var listSecondaryText: String {
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return note
        }
        return "ohne Rechnung"
    }

    /// Abwärtskompatibilität nach demselben Muster wie überall sonst in
    /// diesem Projekt: fehlt ein Schlüssel in einem älter gespeicherten
    /// Eintrag, wird er abgeleitet statt den ganzen Eintrag zu verwerfen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        amount = try c.decode(Double.self, forKey: .amount)
        source = try c.decodeIfPresent(MoneySource.self, forKey: .source) ?? .cash
        // Fällt auf den Standard der Quelle zurück – ein Eintrag ohne
        // gespeicherte Währung landet also nie in der falschen Summe.
        currency = try c.decodeIfPresent(MoneyCurrency.self, forKey: .currency) ?? source.defaultCurrency
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

// MARK: - Formatierung

/// NEU: Zentrale Betragsformatierung pro Währung. Eine einzige Stelle,
/// damit dieselbe Zahl überall gleich aussieht – und damit nirgends
/// versehentlich mit dem System-Locale formatiert wird (siehe
/// `MoneyCurrency.localeIdentifier`).
enum MoneyFormatting {

    private static func makeFormatter(_ localeIdentifier: String) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: localeIdentifier)
        return formatter
    }

    // `static let` in einem nicht-generischen Enum ist erlaubt (vgl. die
    // Falle bei `InfoModeBlur<Content>`, wo genau das nicht geht).
    private static let euroFormatter = makeFormatter(MoneyCurrency.euro.localeIdentifier)
    private static let dollarFormatter = makeFormatter(MoneyCurrency.usDollar.localeIdentifier)

    static func string(_ amount: Double, currency: MoneyCurrency) -> String {
        let formatter = currency == .euro ? euroFormatter : dollarFormatter
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount) \(currency.code)"
    }

    /// Formatiert ohne Nachkommastellen – für Achsenbeschriftungen und
    /// kompakte Kennzahlen, wo "1.250 €" besser lesbar ist als "1.250,00 €".
    static func compactString(_ amount: Double, currency: MoneyCurrency) -> String {
        let formatter = currency == .euro ? euroFormatter : dollarFormatter
        let previous = formatter.maximumFractionDigits
        formatter.maximumFractionDigits = 0
        defer { formatter.maximumFractionDigits = previous }
        return formatter.string(from: NSNumber(value: amount)) ?? "\(Int(amount)) \(currency.code)"
    }

    /// Formatiert ohne Währungszeichen, aber mit den Nachkommastellen und
    /// Tausenderzeichen der jeweiligen Währung ("1.250,00" bzw. "1,250.00").
    ///
    /// Gedacht für Stellen, die das Währungszeichen SELBST davor setzen –
    /// z.B. die Betragsspalte der Projektliste, wo Euro- und Dollar-Beträge
    /// gleich aufgebaut sein sollen ("€ 1.250,00" / "$ 1,250.00").
    /// `string(_:currency:)` würde dort "€ 1.250,00 €" ergeben.
    static func amountOnly(_ amount: Double, currency: MoneyCurrency) -> String {
        let formatter = currency == .euro ? euroAmountFormatter : dollarAmountFormatter
        return formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.2f", amount)
    }

    /// Kurzer Monatsname (deutsch) für die Monatsbalken im Dashboard.
    static func shortMonthName(_ month: Int) -> String {
        let names = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun",
                     "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]
        guard month >= 1, month <= 12 else { return "" }
        return names[month - 1]
    }

    /// Wandelt eine Eingabe in einen Betrag um.
    ///
    /// Nimmt bewusst BEIDE Schreibweisen an: "1.250,50" (deutsch) und
    /// "1,250.50" (englisch). Wer einen Dollar-Betrag von Fiverr
    /// abschreibt, tippt ihn oft in der englischen Schreibweise ein – ein
    /// reiner de_DE-Parser würde das stillschweigend zu 1,25 machen.
    ///
    /// Gibt `nil` zurück, wenn die Eingabe leer oder unbrauchbar ist –
    /// der Aufrufer entscheidet dann, ob er das als 0 oder als Fehler
    /// behandelt.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        for formatter in [germanDecimalParser, englishDecimalParser] {
            if let number = formatter.number(from: trimmed) {
                return number.doubleValue
            }
        }
        // Letzter Versuch: reine Zahl ohne Tausenderzeichen.
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private static func makeAmountFormatter(_ localeIdentifier: String) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: localeIdentifier)
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }

    private static let euroAmountFormatter = makeAmountFormatter(MoneyCurrency.euro.localeIdentifier)
    private static let dollarAmountFormatter = makeAmountFormatter(MoneyCurrency.usDollar.localeIdentifier)

    private static func makeDecimalParser(_ localeIdentifier: String) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: localeIdentifier)
        return formatter
    }

    private static let germanDecimalParser = makeDecimalParser("de_DE")
    private static let englishDecimalParser = makeDecimalParser("en_US")
}

// MARK: - Einnahmen-Übersicht

/// NEU: Alle Einnahmen eines Zeitraums – STRIKT nach Währung getrennt.
///
/// Es gibt hier bewusst KEINE gemeinsame Gesamtsumme über beide Währungen.
/// Eine solche Summe ließe sich nur mit einem Umrechnungskurs bilden, und
/// genau den kennt die App nicht (siehe `MoneyCurrency`). Die Struktur
/// macht diese Regel zu einer Eigenschaft des Typs statt zu einer
/// Konvention, die man versehentlich brechen kann: Auf die Dollar-Summe
/// kommt man nur über `usDollar`, auf die Euro-Summe nur über `euro`.
struct EarningsSummary: Hashable {

    /// Summe aller Rechnungsbeträge. Rechnungen entstehen in Euro.
    var invoiceEuro: Double = 0

    /// "Geld eintragen"-Einträge mit Quelle "Bar", nach Währung getrennt.
    var cashEuro: Double = 0
    var cashUSD: Double = 0

    /// "Geld eintragen"-Einträge mit Quelle "Fiverr", nach Währung getrennt.
    var fiverrEuro: Double = 0
    var fiverrUSD: Double = 0

    /// Einnahmen in Euro (Rechnungen + alle Einträge in Euro).
    var euro: Double { invoiceEuro + cashEuro + fiverrEuro }

    /// Einnahmen in US-Dollar (alle Einträge in Dollar).
    var usDollar: Double { cashUSD + fiverrUSD }

    /// Einnahmen OHNE Rechnung, je Währung – für die Aufschlüsselung im
    /// Dashboard.
    var manualEuro: Double { cashEuro + fiverrEuro }
    var manualUSD: Double { cashUSD + fiverrUSD }

    var isZero: Bool { euro == 0 && usDollar == 0 }

    /// Anzahl der berücksichtigten Vorgänge – unabhängig von der Währung
    /// gezählt, weil eine Anzahl keine Einheit hat.
    var count: Int = 0

    mutating func add(invoiceTotal: Double) {
        invoiceEuro += invoiceTotal
        count += 1
    }

    /// Ordnet einen Eintrag seinem Topf zu.
    ///
    /// Entscheidend ist die WÄHRUNG des Eintrags (`entry.currency`) – sie
    /// bestimmt, welche Summe wächst. Die Quelle entscheidet nur, in welche
    /// der beiden gleichwährigen Unterzeilen der Betrag zusätzlich notiert
    /// wird (für die Aufschlüsselung im Dashboard).
    mutating func add(_ entry: MoneyEntry) {
        switch (entry.source, entry.currency) {
        case (.cash, .euro): cashEuro += entry.amount
        case (.cash, .usDollar): cashUSD += entry.amount
        case (.fiverr, .euro): fiverrEuro += entry.amount
        case (.fiverr, .usDollar): fiverrUSD += entry.amount
        }
        count += 1
    }

    mutating func add(_ other: EarningsSummary) {
        invoiceEuro += other.invoiceEuro
        cashEuro += other.cashEuro
        cashUSD += other.cashUSD
        fiverrEuro += other.fiverrEuro
        fiverrUSD += other.fiverrUSD
        count += other.count
    }
}
