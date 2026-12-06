import Foundation

struct Client: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var projects: [Project] // NEU: Ein Kunde hat jetzt Projekte
    var tags: [ClientTagColor] = [] // NEU: Farb-Tags, die vor dem Namen angezeigt werden
    // NEU: Pfad zu einem vom Nutzer ausgewählten PNG-Icon, das VOR den
    // Farb-Tags angezeigt wird. Optional mit Default `nil`, gleiches
    // Abwärtskompatibilitäts-Muster wie `tags`/`projectDate`/`folderColor`:
    // alte gespeicherte Kunden ohne diesen Schlüssel laden weiterhin
    // klaglos. Die Datei liegt NICHT im "Overall Folder" (kein
    // Security-Scope nötig zum Anzeigen), sondern in einem eigenen
    // App-Support-Unterordner – siehe FileSystemService.saveClientIcon.
    var iconPath: String? = nil
    // NEU: Digitale Pinnwand dieses Kunden (Bilder + Hintergrund), sichtbar
    // in ClientPinboardView, wenn der Kunde ausgewählt ist, aber kein
    // Projekt. Optional mit Default `nil` – gleiches
    // Abwärtskompatibilitäts-Muster wie `tags`/`iconPath`: alte gespeicherte
    // Kunden ohne diesen Schlüssel laden weiterhin klaglos. Kunden ohne
    // Pinnwand-Nutzung behalten `nil`, bis das erste Mal ein Bild oder ein
    // Hintergrund gesetzt wird (siehe ProjectManager, das `Pinboard()` bei
    // Bedarf lazy anlegt).
    var pinboard: Pinboard? = nil
    // NEU: Rechnungen dieses Kunden (siehe Invoice.swift), analog zu
    // `projects` in derselben Kunden-Datei gespeichert (siehe
    // ProjectDatabaseStore.ClientProjectsFile). Default `[]` – gleiches
    // Abwärtskompatibilitäts-Muster wie überall sonst in diesem Projekt:
    // alte gespeicherte Kunden ohne diesen Schlüssel laden weiterhin
    // klaglos, einfach ohne Rechnungen.
    var invoices: [Invoice] = []
    // GEÄNDERT (Adressbuch-Feature): War vorher ein einzelner freitextiger
    // `invoiceRecipientAddress: String?`. Jetzt strukturiert in
    // Straße/PLZ/Ort aufgeteilt (siehe `SavedAddress` in
    // InvoiceSettings.swift), damit `InvoiceEditorView` beim nächsten Mal
    // für diesen Kunden exakt dieselben Felder vorbelegen kann, die auch
    // das globale Adressbuch verwendet. Wird nach jeder erstellten
    // Rechnung aktualisiert (siehe ProjectManager.createInvoice). Optional
    // mit Default `nil`, gleiches Muster wie `iconPath`/`pinboard`.
    var invoiceRecipientStreet: String? = nil
    var invoiceRecipientPostalCode: String? = nil
    var invoiceRecipientCity: String? = nil
    // NEU: Der auf der Rechnung tatsächlich zu verwendende (bürgerliche/
    // rechtliche) Name dieses Kunden – kann vom internen, in der App
    // verwendeten `name` (z.B. einem Spitz- oder Projektnamen) abweichen.
    // Wird, genau wie `invoiceRecipientStreet` etc., nach jeder erstellten
    // Rechnung aktualisiert (siehe ProjectManager.createInvoice) und dient
    // dort als Vorbelegung für `InvoiceEditorView.recipientName`, statt
    // wie bisher einfach `client.name` zu übernehmen. Optional mit Default
    // `nil` – solange für einen Kunden noch nie eine Rechnung erstellt
    // wurde, fällt `InvoiceEditorView` weiterhin auf `client.name` zurück.
    var invoiceRecipientName: String? = nil
    // NEU (Stammdateien-Feature): Clientweiter Baum aus Stammasset-
    // Referenzen und virtuellen Stammordnern (siehe MasterAsset.swift).
    // Bewusst NICHT projektweit – ein Asset bleibt physisch in genau einem
    // Projektordner liegen, dieser Baum enthält nur Metadaten-Referenzen
    // darauf und wird in JEDEM Projekt dieses Kunden identisch angezeigt
    // (siehe Feature-Plan Abschnitt 0). Default `[]` – gleiches
    // Abwärtskompatibilitäts-Muster wie `invoices`/`tags`: alte
    // gespeicherte Kunden ohne diesen Schlüssel laden weiterhin klaglos,
    // einfach ohne Stammassets.
    var masterAssetItems: [MasterAssetItem] = []

    // NEU (Geld-eintragen-Feature): Beträge dieses Kunden, die OHNE
    // Rechnung eingenommen wurden – Fiverr-Aufträge (in US-Dollar) und
    // Bargeld (in Euro). Siehe MoneyEntry.swift für die Begründung, warum
    // die beiden Währungen getrennt geführt werden. Default `[]` –
    // gleiches Abwärtskompatibilitäts-Muster wie `invoices`/`tags`: alte
    // gespeicherte Kunden ohne diesen Schlüssel laden weiterhin klaglos,
    // einfach ohne Einträge.
    var moneyEntries: [MoneyEntry] = []

    // NEU: Rein berechnet, NICHT gespeichert – im Gegensatz zu den
    // manuellen `tags` (siehe oben) hängt dieser Wert bei jedem Zugriff
    // live davon ab, ob IRGENDEINES der Projekte dieses Kunden gerade
    // aktiv ist (`effectiveIsActive`, siehe Project.swift). Dient
    // `SidebarView.ClientCardRow` als Grundlage für den automatischen
    // grünen "aktiv"-Punkt: Wird das letzte aktive Projekt eines Kunden
    // deaktiviert (oder gelöscht), verschwindet der Punkt von selbst
    // beim nächsten Render – es muss also nirgends explizit "aufgeräumt"
    // werden.
    var hasActiveProject: Bool {
        projects.contains { $0.effectiveIsActive }
    }
    
    init(id: UUID = UUID(), name: String, projects: [Project] = [], tags: [ClientTagColor] = [], iconPath: String? = nil, pinboard: Pinboard? = nil, invoices: [Invoice] = [], invoiceRecipientStreet: String? = nil, invoiceRecipientPostalCode: String? = nil, invoiceRecipientCity: String? = nil, invoiceRecipientName: String? = nil, masterAssetItems: [MasterAssetItem] = [], moneyEntries: [MoneyEntry] = []) {
        self.id = id
        self.name = name
        self.projects = projects
        self.tags = tags
        self.iconPath = iconPath
        self.pinboard = pinboard
        self.invoices = invoices
        self.invoiceRecipientStreet = invoiceRecipientStreet
        self.invoiceRecipientPostalCode = invoiceRecipientPostalCode
        self.invoiceRecipientCity = invoiceRecipientCity
        self.invoiceRecipientName = invoiceRecipientName
        self.masterAssetItems = masterAssetItems
        self.moneyEntries = moneyEntries
    }
    
    // BUGFIX (Import alter Backups): Gleiches Problem wie in
    // `Project.init(from:)` (siehe dortiger Kommentar) – `= []`-Defaults
    // bei nicht-optionalen Properties (`projects`, `tags`) werden von der
    // synthetisierten `Decodable`-Konformität ignoriert. Fehlt einer
    // dieser Keys in einem älteren Backup, würde `[Client].self` sonst mit
    // `keyNotFound` scheitern. Manueller `init(from:)` mit
    // `decodeIfPresent(...) ?? Default` für alle potenziell fehlenden
    // Felder.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        projects = try container.decodeIfPresent([Project].self, forKey: .projects) ?? []
        tags = try container.decodeIfPresent([ClientTagColor].self, forKey: .tags) ?? []
        iconPath = try container.decodeIfPresent(String.self, forKey: .iconPath)
        pinboard = try container.decodeIfPresent(Pinboard.self, forKey: .pinboard)
        invoices = try container.decodeIfPresent([Invoice].self, forKey: .invoices) ?? []
        invoiceRecipientStreet = try container.decodeIfPresent(String.self, forKey: .invoiceRecipientStreet)
        invoiceRecipientPostalCode = try container.decodeIfPresent(String.self, forKey: .invoiceRecipientPostalCode)
        invoiceRecipientCity = try container.decodeIfPresent(String.self, forKey: .invoiceRecipientCity)
        invoiceRecipientName = try container.decodeIfPresent(String.self, forKey: .invoiceRecipientName)
        masterAssetItems = try container.decodeIfPresent([MasterAssetItem].self, forKey: .masterAssetItems) ?? []
        moneyEntries = try container.decodeIfPresent([MoneyEntry].self, forKey: .moneyEntries) ?? []

        // MIGRATION: altes einzeiliges `invoiceRecipientAddress`-Feld
        // (siehe splitLegacyAddress in Invoice.swift). Nur anfassen, wenn
        // die neuen strukturierten Felder komplett fehlen.
        if invoiceRecipientStreet == nil, invoiceRecipientPostalCode == nil, invoiceRecipientCity == nil,
           let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self) {
            let legacyAddress = (try? legacy.decodeIfPresent(String.self, forKey: .invoiceRecipientAddress)) ?? nil
            if let legacyAddress, !legacyAddress.isEmpty {
                let split = splitLegacyAddress(legacyAddress)
                invoiceRecipientStreet = split.street
                invoiceRecipientPostalCode = split.postalCode
                invoiceRecipientCity = split.city
            }
        }
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case invoiceRecipientAddress
    }
}
