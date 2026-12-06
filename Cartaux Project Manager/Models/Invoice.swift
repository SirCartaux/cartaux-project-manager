import Foundation

/// NEU (Adressbuch-Feature): Hilfsfunktion für die Migration alter,
/// einzeiliger Adress-Strings (Format "Straße Nr.\nPLZ Ort", wie sie
/// `InvoiceEditorView`/`InvoiceIssuerProfile` früher als einzelnes
/// Freitext-Feld gespeichert haben) in die neuen strukturierten Felder
/// (Straße / PLZ / Ort). Wird an mehreren Stellen für
/// Abwärtskompatibilität gebraucht (`Invoice`, `Client`,
/// `ProjectDatabaseStore.ClientProjectsFile`, `InvoiceIssuerProfile`) –
/// deshalb hier zentral statt viermal dupliziert. Rein Best-Effort: bei
/// unerwartetem Format (z.B. kein Zeilenumbruch) landet einfach alles in
/// `street`, PLZ/Ort bleiben leer statt dass hier geraten wird.
func splitLegacyAddress(_ legacyAddress: String) -> (street: String, postalCode: String, city: String) {
    let lines = legacyAddress
        .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
    let street = lines.first ?? ""
    guard lines.count > 1, !lines[1].isEmpty else { return (street, "", "") }
    let parts = lines[1].split(separator: " ", maxSplits: 1).map(String.init)
    let postalCode = parts.first ?? ""
    let city = parts.count > 1 ? parts[1] : ""
    return (street, postalCode, city)
}

/// NEU: Eine einzelne Position einer Rechnung. `amount` ist bewusst der
/// EINZELPREIS dieser Position (nicht der Gesamtbetrag) – der tatsächlich
/// in Rechnung gestellte Betrag dieser Position ergibt sich aus
/// `lineTotal` (`amount * quantity`, siehe unten).
///
/// GEÄNDERT (auf Wunsch): War vorher der GESAMTBETRAG der Position
/// (Kommentar oben entsprechend angepasst). `quantity` floss dadurch
/// bisher NIRGENDS in einen Geldbetrag ein (weder pro Position noch in
/// `Invoice.total`) – bei z.B. `quantity: 2` wurde trotzdem nur EINMAL
/// `amount` berechnet. Jetzt wird `amount` als Einzelpreis interpretiert
/// und mit `quantity` multipliziert, sowohl pro Position (`lineTotal`,
/// siehe unten) als auch in der Summe (`Invoice.total`, siehe dort).
struct InvoiceLineItem: Identifiable, Codable, Hashable {
    let id: UUID
    var quantity: Int
    var itemDescription: String
    var amount: Double

    init(id: UUID = UUID(), quantity: Int = 1, itemDescription: String = "", amount: Double = 0) {
        self.id = id
        self.quantity = quantity
        self.itemDescription = itemDescription
        self.amount = amount
    }

    // NEU: Der tatsächlich in Rechnung gestellte Betrag DIESER Position –
    // `amount` (Einzelpreis) × `quantity`. Wird sowohl in der
    // Positionstabelle (`InvoicePaperView.invoiceTable`, Spalte BETRAG)
    // als auch in `Invoice.total` (siehe Invoice.swift) verwendet, damit
    // beide garantiert konsistent bleiben.
    var lineTotal: Double {
        amount * Double(quantity)
    }
}

enum InvoicePaymentMethodType: String, Codable {
    case payPal
    case bankTransfer
}

/// NEU: Snapshot der Zahlungsinformationen zum Zeitpunkt der
/// Rechnungserstellung (siehe Architektur-Entscheidung 2 im Feature-Plan).
/// Wird aus `SavedPaymentMethod` kopiert und bleibt danach unverändert,
/// selbst wenn die zugrunde liegende gespeicherte Zahlungsmethode später
/// bearbeitet oder gelöscht wird.
struct InvoicePaymentDetails: Codable, Hashable {
    var type: InvoicePaymentMethodType
    var payPalAddress: String? = nil
    var accountHolder: String? = nil
    var iban: String? = nil
    var bic: String? = nil
    var bankName: String? = nil
}

/// NEU: Eine abgeschlossene Rechnung. Lebt pro Kunde (siehe
/// `Client.invoices`), analog zu `Project`. Absender- und Zahlungsdaten
/// sind bewusst als Snapshot in die Rechnung kopiert (nicht nur
/// referenziert), damit spätere Änderungen an den App-weiten Stammdaten
/// (`InvoiceIssuerProfile`/`SavedPaymentMethod`/`SavedAddress`) bereits
/// erstellte Rechnungen nicht rückwirkend verändern.
///
/// GEÄNDERT (Adressbuch-Feature): `recipientAddress`/`issuerAddress`
/// waren vorher einzelne, freitextige (mehrzeilige) Strings. Jetzt
/// strukturiert in Straße/PLZ/Ort aufgeteilt, damit sich Adressen aus dem
/// neuen globalen Adressbuch (`SavedAddress`, siehe InvoiceSettings.swift)
/// exakt übernehmen lassen. `recipientAddress`/`issuerAddress` existieren
/// weiterhin als READ-ONLY computed properties (Format "Straße\nPLZ Ort"),
/// damit `InvoiceDetailView` (Referenz-Layout, zweizeilige Darstellung)
/// unverändert weiterfunktioniert.
struct Invoice: Identifiable, Codable, Hashable {
    let id: UUID
    var number: String          // z.B. "2026-003", siehe ProjectManager.nextInvoiceNumber
    var date: Date               // Rechnungsdatum, beim Erstellen = heute
    var serviceDate: Date?       // optionales "Leistungsdatum"
    var recipientName: String
    var recipientStreet: String
    var recipientPostalCode: String
    var recipientCity: String
    var issuerName: String        // Snapshot aus InvoiceIssuerProfile
    var issuerStreet: String      // Snapshot aus InvoiceIssuerProfile
    var issuerPostalCode: String  // Snapshot aus InvoiceIssuerProfile
    var issuerCity: String        // Snapshot aus InvoiceIssuerProfile
    var lineItems: [InvoiceLineItem]
    var paymentDetails: InvoicePaymentDetails
    var dueInDays: Int = 14
    var vatNote: String? = "Der Rechnungsbetrag enthält keine Umsatzsteuer, da die Leistung von einer Privatperson erbracht wurde."
    var notes: String? = nil

    /// NEU (Bezahlt-Status, 2026-10-02): Ob diese Rechnung bezahlt ist.
    ///
    /// ⚠️ DER STANDARD IST HIER `false` – NEUE Rechnungen sind also
    /// UNBEZAHLT. Für den Bestand gilt das Gegenteil: Er wurde ohne dieses
    /// Feld gespeichert, und beim Lesen wird ein fehlender Wert als „bezahlt"
    /// ausgelegt (siehe `init(from:)`). Diese Asymmetrie ist Absicht – sie ist
    /// der ganze Migrationsweg dieses Features:
    ///  * Alte Rechnungen (kein Schlüssel in der Datei) → bezahlt.
    ///  * Neu erzeugte (`init(...)`) → unbezahlt.
    ///
    /// ⚠️ EIN EIGENES FELD IST NÖTIG, weil sich „bezahlt" aus nichts
    /// Vorhandenem ableiten lässt: `Invoice` hat kein Zahlungsdatum, und die
    /// Geldeinträge (`MoneyEntry`) sind ein anderer Weg (Einnahmen OHNE
    /// Rechnung). Ein Ableitungsversuch über Betrag und Datum wäre geraten.
    var isPaid: Bool = false

    // GEÄNDERT (auf Wunsch): Summiert jetzt `lineTotal` (Einzelpreis ×
    // Menge) statt des rohen `amount` – bei `quantity: 2` fließt der
    // Positionspreis jetzt also auch tatsächlich doppelt in die Summe ein.
    var total: Double {
        lineItems.reduce(0) { $0 + $1.lineTotal }
    }

    // GEÄNDERT: Computed statt gespeicherter Property (siehe Typ-Kommentar
    // oben) – setzt sich aus den strukturierten Feldern zusammen, exakt im
    // selben Format wie der frühere Freitext ("Straße\nPLZ Ort").
    var recipientAddress: String {
        "\(recipientStreet)\n\(recipientPostalCode) \(recipientCity)"
    }

    var issuerAddress: String {
        "\(issuerStreet)\n\(issuerPostalCode) \(issuerCity)"
    }

    init(
        id: UUID = UUID(),
        number: String,
        date: Date,
        serviceDate: Date? = nil,
        recipientName: String,
        recipientStreet: String,
        recipientPostalCode: String,
        recipientCity: String,
        issuerName: String,
        issuerStreet: String,
        issuerPostalCode: String,
        issuerCity: String,
        lineItems: [InvoiceLineItem],
        paymentDetails: InvoicePaymentDetails,
        dueInDays: Int = 14,
        vatNote: String? = "Der Rechnungsbetrag enthält keine Umsatzsteuer, da die Leistung von einer Privatperson erbracht wurde.",
        notes: String? = nil
    ) {
        self.id = id
        self.number = number
        self.date = date
        self.serviceDate = serviceDate
        self.recipientName = recipientName
        self.recipientStreet = recipientStreet
        self.recipientPostalCode = recipientPostalCode
        self.recipientCity = recipientCity
        self.issuerName = issuerName
        self.issuerStreet = issuerStreet
        self.issuerPostalCode = issuerPostalCode
        self.issuerCity = issuerCity
        self.lineItems = lineItems
        self.paymentDetails = paymentDetails
        self.dueInDays = dueInDays
        self.vatNote = vatNote
        self.notes = notes
    }

    // Abwärtskompatibilität wie im Rest des Projekts: decodeIfPresent für
    // jedes Feld, das potenziell in einer künftigen Version dazukommt –
    // PLUS Migration der alten `recipientAddress`/`issuerAddress`-Strings
    // (siehe `LegacyCodingKeys` unten) in die neuen strukturierten Felder,
    // damit bereits erstellte, gespeicherte Rechnungen beim nächsten Laden
    // nicht plötzlich eine leere Adresse zeigen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        number = try c.decode(String.self, forKey: .number)
        date = try c.decode(Date.self, forKey: .date)
        serviceDate = try c.decodeIfPresent(Date.self, forKey: .serviceDate)
        recipientName = try c.decode(String.self, forKey: .recipientName)
        recipientStreet = try c.decodeIfPresent(String.self, forKey: .recipientStreet) ?? ""
        recipientPostalCode = try c.decodeIfPresent(String.self, forKey: .recipientPostalCode) ?? ""
        recipientCity = try c.decodeIfPresent(String.self, forKey: .recipientCity) ?? ""
        issuerName = try c.decodeIfPresent(String.self, forKey: .issuerName) ?? ""
        issuerStreet = try c.decodeIfPresent(String.self, forKey: .issuerStreet) ?? ""
        issuerPostalCode = try c.decodeIfPresent(String.self, forKey: .issuerPostalCode) ?? ""
        issuerCity = try c.decodeIfPresent(String.self, forKey: .issuerCity) ?? ""
        lineItems = try c.decodeIfPresent([InvoiceLineItem].self, forKey: .lineItems) ?? []
        paymentDetails = try c.decode(InvoicePaymentDetails.self, forKey: .paymentDetails)
        dueInDays = try c.decodeIfPresent(Int.self, forKey: .dueInDays) ?? 14
        vatNote = try c.decodeIfPresent(String.self, forKey: .vatNote)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        // NEU (Bezahlt-Status): FEHLT der Schlüssel, ist die Rechnung aus der
        // Zeit VOR diesem Feature – und die gilt als bezahlt (Wunsch).
        isPaid = try c.decodeIfPresent(Bool.self, forKey: .isPaid) ?? true

        // MIGRATION: ältere, bereits gespeicherte Rechnungen haben
        // `recipientAddress`/`issuerAddress` noch als einzelnen
        // Freitext-String (siehe `LegacyCodingKeys`). Nur anfassen, wenn
        // die neuen strukturierten Felder (noch) komplett leer sind.
        if recipientStreet.isEmpty, recipientPostalCode.isEmpty, recipientCity.isEmpty,
           let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) {
            let legacyRecipientAddress = (try? legacy.decodeIfPresent(String.self, forKey: .recipientAddress)) ?? nil
            if let legacyRecipientAddress, !legacyRecipientAddress.isEmpty {
                let split = splitLegacyAddress(legacyRecipientAddress)
                recipientStreet = split.street
                recipientPostalCode = split.postalCode
                recipientCity = split.city
            }
        }
        if issuerStreet.isEmpty, issuerPostalCode.isEmpty, issuerCity.isEmpty,
           let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) {
            let legacyIssuerAddress = (try? legacy.decodeIfPresent(String.self, forKey: .issuerAddress)) ?? nil
            if let legacyIssuerAddress, !legacyIssuerAddress.isEmpty {
                let split = splitLegacyAddress(legacyIssuerAddress)
                issuerStreet = split.street
                issuerPostalCode = split.postalCode
                issuerCity = split.city
            }
        }
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case recipientAddress
        case issuerAddress
    }
}
