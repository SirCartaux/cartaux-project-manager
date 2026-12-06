import Foundation

/// GEÄNDERT (Adressbuch-Feature): Rechnungssteller-Stammdaten, in Settings
/// editierbar, wird bei jeder neuen Rechnung als Snapshot übernommen
/// (siehe Architektur-Entscheidung 2 im Feature-Plan). `address: String`
/// wurde in strukturierte Felder (Straße/PLZ/Ort) aufgeteilt – analog zu
/// `SavedAddress` unten und zu `Invoice.recipientStreet` etc. –, damit
/// diese Felder genauso editierbar/konsistent sind wie die restliche
/// Adressverwaltung in der App.
struct InvoiceIssuerProfile: Codable, Hashable {
    var name: String = ""
    var street: String = ""
    var postalCode: String = ""
    var city: String = ""

    init(name: String = "", street: String = "", postalCode: String = "", city: String = "") {
        self.name = name
        self.street = street
        self.postalCode = postalCode
        self.city = city
    }

    /// Zusammengesetzte Anzeige-Adresse ("Straße\nPLZ Ort"), z.B. für
    /// Stellen, die (noch) einen einzelnen String erwarten.
    var formattedAddress: String {
        "\(street)\n\(postalCode) \(city)"
    }

    // BUGFIX (Migration, siehe splitLegacyAddress in Invoice.swift):
    // Vorher gab es hier nur ein einziges freitextiges `address`-Feld.
    // Ohne diesen manuellen `init(from:)` würden bereits gespeicherte
    // Rechnungssteller-Stammdaten beim nächsten Laden stillschweigend auf
    // leer zurückgesetzt (der alte `address`-Key existiert in der
    // gespeicherten Datei ja weiterhin, die neuen Keys `street`/
    // `postalCode`/`city` aber noch nicht – decodeIfPresent lässt sie
    // dann einfach leer, ohne diese Migration hier).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        street = try c.decodeIfPresent(String.self, forKey: .street) ?? ""
        postalCode = try c.decodeIfPresent(String.self, forKey: .postalCode) ?? ""
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""

        if street.isEmpty, postalCode.isEmpty, city.isEmpty,
           let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) {
            let legacyAddress = (try? legacy.decodeIfPresent(String.self, forKey: .address)) ?? nil
            if let legacyAddress, !legacyAddress.isEmpty {
                let split = splitLegacyAddress(legacyAddress)
                street = split.street
                postalCode = split.postalCode
                city = split.city
            }
        }
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case address
    }
}

/// NEU: Eine gespeicherte, wiederverwendbare Zahlungsmethode fürs
/// Dropdown im Rechnungs-Editor.
struct SavedPaymentMethod: Identifiable, Codable, Hashable {
    let id: UUID
    var label: String // Anzeigename im Dropdown, z.B. "PayPal privat"
    var type: InvoicePaymentMethodType
    var payPalAddress: String? = nil
    var accountHolder: String? = nil
    var iban: String? = nil
    var bic: String? = nil
    var bankName: String? = nil

    init(
        id: UUID = UUID(),
        label: String,
        type: InvoicePaymentMethodType,
        payPalAddress: String? = nil,
        accountHolder: String? = nil,
        iban: String? = nil,
        bic: String? = nil,
        bankName: String? = nil
    ) {
        self.id = id
        self.label = label
        self.type = type
        self.payPalAddress = payPalAddress
        self.accountHolder = accountHolder
        self.iban = iban
        self.bic = bic
        self.bankName = bankName
    }

    var asInvoicePaymentDetails: InvoicePaymentDetails {
        InvoicePaymentDetails(
            type: type,
            payPalAddress: payPalAddress,
            accountHolder: accountHolder,
            iban: iban,
            bic: bic,
            bankName: bankName
        )
    }
}

/// NEU (Adressbuch-Feature): Eine gespeicherte, wiederverwendbare Adresse
/// fürs Dropdown im Rechnungs-Editor – exakt analog zu
/// `SavedPaymentMethod` oben, nur eben für Adressen statt
/// Zahlungsmethoden. Global über alle Kunden hinweg (kein Kunden-Bezug),
/// damit z.B. dieselbe Firmenadresse für mehrere Kunden/Rechnungen wieder
/// ausgewählt werden kann.
struct SavedAddress: Identifiable, Codable, Hashable {
    let id: UUID
    var label: String       // Anzeigename im Dropdown, z.B. "Musterfirma GmbH"
    var street: String
    var postalCode: String
    var city: String
    // NEU: Der auf der Rechnung zu verwendende (bürgerliche/rechtliche)
    // Name – bewusst GETRENNT von `label`, da `label` primär zum
    // Wiedererkennen im Dropdown dient (kann z.B. ein Spitzname oder
    // Projektbezug sein) und nicht zwangsläufig dem Namen entspricht, der
    // auf der Rechnung stehen muss. Wird in `InvoiceEditorView` beim
    // Auswählen einer Adresse zusätzlich zu Straße/PLZ/Ort in
    // `recipientName` übernommen (siehe dort). Default `""` statt
    // optional, da eine Adresse ohne diesen Namen zwar unvollständig,
    // aber technisch trotzdem gültig ist (Straße/PLZ/Ort reichen für die
    // `isValid`-Prüfung in `AddressEditorView`).
    var fullName: String = ""

    init(
        id: UUID = UUID(),
        label: String,
        street: String = "",
        postalCode: String = "",
        city: String = "",
        fullName: String = ""
    ) {
        self.id = id
        self.label = label
        self.street = street
        self.postalCode = postalCode
        self.city = city
        self.fullName = fullName
    }

    var formattedAddress: String {
        "\(street)\n\(postalCode) \(city)"
    }

    // BUGFIX: Gleiches Problem wie bei `InvoiceSettingsFile` unten (siehe
    // dortiger Kommentar) bzw. wie überall sonst im Projekt dokumentiert:
    // `fullName` ist ein NEUES, nicht-optionales Feld mit `= ""`-Default –
    // die synthetisierte `Decodable`-Konformität würde diesen Default
    // ignorieren und beim Laden bereits gespeicherter Adressen (ohne
    // `fullName`-Schlüssel im JSON) mit `keyNotFound` scheitern. Das wäre
    // hier besonders fatal: `InvoiceSettingsStore.load()` fängt
    // Decode-Fehler mit `try?` ab und würde dann NICHT nur die Adressen,
    // sondern auch Rechnungssteller-Profil, Zahlungsmethoden UND
    // Rechnungsnummern-Zähler stillschweigend auf leer zurücksetzen (die
    // liegen alle in derselben Datei, siehe `InvoiceSettingsFile`).
    // Manueller `init(from:)` mit `decodeIfPresent(...) ?? ""`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        street = try c.decodeIfPresent(String.self, forKey: .street) ?? ""
        postalCode = try c.decodeIfPresent(String.self, forKey: .postalCode) ?? ""
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
        fullName = try c.decodeIfPresent(String.self, forKey: .fullName) ?? ""
    }
}

/// GEÄNDERT (Adressbuch-Feature): Container für die komplette,
/// persistierte Rechnungs-Konfiguration. Wird als EINE kleine JSON-Datei
/// gespeichert (siehe InvoiceSettingsStore).
struct InvoiceSettingsFile: Codable {
    var issuerProfile: InvoiceIssuerProfile = InvoiceIssuerProfile()
    var savedPaymentMethods: [SavedPaymentMethod] = []
    // NEU: Globales Adressbuch (siehe SavedAddress oben).
    var savedAddresses: [SavedAddress] = []
    // Jahr (als String, z.B. "2026") -> nächste zu vergebende laufende Nummer
    var invoiceCounters: [String: Int] = [:]
    // NEU (Einstellungen, Abschnitt "Rechnungsnummern"): Fest eingestelltes
    // Jahr für die Nummerierung. Leer bedeutet "automatisch aus dem
    // Rechnungsdatum" (so war es bisher immer). Wird in den Einstellungen
    // gesetzt, wenn man z.B. schon Rechnungen für das kommende Jahr schreiben
    // will oder die Nummerierung eines bestimmten Jahres fortsetzen möchte.
    var manualInvoiceYear: String = ""

    init(
        issuerProfile: InvoiceIssuerProfile = InvoiceIssuerProfile(),
        savedPaymentMethods: [SavedPaymentMethod] = [],
        savedAddresses: [SavedAddress] = [],
        invoiceCounters: [String: Int] = [:],
        manualInvoiceYear: String = ""
    ) {
        self.issuerProfile = issuerProfile
        self.savedPaymentMethods = savedPaymentMethods
        self.savedAddresses = savedAddresses
        self.invoiceCounters = invoiceCounters
        self.manualInvoiceYear = manualInvoiceYear
    }

    // BUGFIX: Dieser Typ hatte bisher KEINEN manuellen `init(from:)` und
    // verließ sich auf die synthetisierte `Decodable`-Konformität. Das
    // ist hier besonders riskant: `InvoiceSettingsStore.load()` fängt
    // einen Decode-Fehler mit `try?` ab und gibt dann eine KOMPLETT LEERE
    // `InvoiceSettingsFile()` zurück. Da `= []`/`= [:]`-Defaults bei
    // nicht-optionalen Properties von der Synthese ignoriert werden
    // (gleiches Problem wie in Client.swift/Invoice.swift dokumentiert),
    // hätte allein das Hinzufügen von `savedAddresses` hier – ohne diesen
    // Fix – bei jedem Nutzer mit bereits gespeicherten Stammdaten dazu
    // geführt, dass biem nächsten Start Rechnungssteller-Profil,
    // Zahlungsmethoden UND Rechnungsnummern-Zähler stillschweigend auf
    // leer zurückgesetzt worden wären (keyNotFound für `savedAddresses`
    // reißt sonst den kompletten Decode mit). Deshalb hier jetzt derselbe
    // robuste decodeIfPresent-Ansatz wie überall sonst im Projekt.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        issuerProfile = try c.decodeIfPresent(InvoiceIssuerProfile.self, forKey: .issuerProfile) ?? InvoiceIssuerProfile()
        savedPaymentMethods = try c.decodeIfPresent([SavedPaymentMethod].self, forKey: .savedPaymentMethods) ?? []
        savedAddresses = try c.decodeIfPresent([SavedAddress].self, forKey: .savedAddresses) ?? []
        invoiceCounters = try c.decodeIfPresent([String: Int].self, forKey: .invoiceCounters) ?? [:]
        // NEU: Gleiche Regel wie bei allen anderen Feldern hier – ein NEUES,
        // nicht-optionales Feld MUSS mit `decodeIfPresent` gelesen werden.
        // Sonst würde das Laden bereits gespeicherter Einstellungen mit
        // `keyNotFound` scheitern, und `InvoiceSettingsStore.load()` fängt
        // das mit `try?` ab – also wären Rechnungssteller-Profil,
        // Zahlungsmethoden, Adressbuch UND Nummern-Zähler auf einen Schlag
        // weg.
        manualInvoiceYear = try c.decodeIfPresent(String.self, forKey: .manualInvoiceYear) ?? ""
    }
}
