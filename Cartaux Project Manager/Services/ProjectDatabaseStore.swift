import Foundation

/// NEU: Persistenz-Layer für die komplette "Datenbank" der App (alle
/// Kunden, Projekte und Assets).
///
/// VORHER: Bei JEDER Mutation von `clients` – selbst bei winzigen
/// Änderungen wie "ein Ordner ein-/ausgeklappt" oder "ein Asset
/// umbenannt" – wurde synchron auf dem Hauptthread der KOMPLETTE
/// `[Client]`-Baum (alle Kunden, alle Projekte, alle beliebig tief
/// verschachtelten Assets) neu zu JSON encodiert und in EINER einzigen
/// Datei komplett neu geschrieben. Bei wenigen Kunden/Projekten
/// unmerklich – wird aber mit wachsender Datenmenge (viele Kunden, Jahre
/// an Projekten, tief verschachtelte Ordner) zunehmend spürbar: JEDE
/// Kleinigkeit kostet dann eine komplette Re-Serialisierung ALLER Daten,
/// nicht nur der tatsächlich geänderten – und das blockierend auf dem
/// Hauptthread, also potenziell als UI-Ruckler spürbar.
///
/// NACHHER:
/// 1. Statt EINER großen JSON-Datei gibt es pro Kunde eine eigene, kleine
///    Datei (`clients/<uuid>.json` – enthält nur dessen `projects`) plus
///    ein schlankes `manifest.json` mit nur den für die Seitenleiste
///    nötigen Metadaten (Name, Tags, Icon-Pfad; die Reihenfolge ergibt
///    sich direkt aus der Array-Reihenfolge). Eine Änderung an EINEM
///    Kunden schreibt künftig nur noch dessen eigene Datei neu.
/// 2. Schreibvorgänge sind debounced (siehe `ProjectManager`) und laufen
///    komplett über diesen Actor im Hintergrund – der Hauptthread
///    blockiert dadurch nie mehr, unabhängig von der Datenmenge.
/// 3. Vor jedem Schreiben wird pro Kunde mit dem zuletzt gespeicherten
///    Stand (Byte-Vergleich der JSON-Daten) verglichen – tatsächlich
///    UNVERÄNDERTE Kunden werden gar nicht erst neu geschrieben.
///
/// Bewusste Vereinfachung: Der Diff-Vergleich selbst encodiert bei JEDEM
/// Flush trotzdem ALLE Kunden einmal (um sie mit dem letzten Stand zu
/// vergleichen) – das spart keine CPU-Zeit gegenüber vorher, aber (a)
/// läuft das jetzt debounced und im Hintergrund statt synchron bei jedem
/// Tastendruck, und (b) reduziert es die tatsächliche
/// Festplatten-Schreiblast erheblich, da nur GEÄNDERTE Dateien wirklich
/// neu geschrieben werden. Eine "perfekte" Lösung würde jede Mutation
/// einzeln als "dirty" markieren (kein Re-Encode unveränderter Kunden
/// nötig) – das hätte aber quer durch alle ~20 Mutations-Methoden in
/// `ProjectManager` eingebaut werden müssen und wäre entsprechend
/// fehleranfällig. Der hier gewählte Mittelweg löst das eigentlich
/// spürbare Problem (Hauptthread-Blockierung, unnötige
/// Voll-Schreibvorgänge) bei deutlich geringerem Risiko.
actor ProjectDatabaseStore {

    // MARK: - Speicherorte

    // NEU: Ausgelagert in `AppStorageLocations.databaseRootURL`, damit
    // `InvoiceSettingsStore` denselben Ordner verwenden kann, ohne den Pfad
    // ein zweites Mal hardzucodieren (siehe dortiger Kommentar).
    private static var rootURL: URL {
        AppStorageLocations.databaseRootURL
    }

    private static var manifestURL: URL {
        rootURL.appendingPathComponent("manifest.json")
    }

    private static var clientsFolderURL: URL {
        rootURL.appendingPathComponent("clients", isDirectory: true)
    }

    private static func clientFileURL(for id: UUID) -> URL {
        clientsFolderURL.appendingPathComponent("\(id.uuidString).json")
    }

    // Altes Einzeldatei-Format (vor diesem Refactor) – wird nur für die
    // einmalige Migration beim ersten Start nach dem Update gebraucht.
    //
    // BUGFIX: Vorher stand hier `.documentDirectory`. Das war falsch
    // geraten, statt am tatsächlichen alten Speicherort verifiziert:
    // JEDE andere Stelle in dieser App (siehe FileSystemService.swift –
    // Kunden-Icons, Pinnwand-Bilder/-Hintergründe, Standardhintergrund)
    // verwendet konsequent `.applicationSupportDirectory`, direkt ohne
    // zusätzlichen Wrapper-Ordner. Mit `.documentDirectory` fand die
    // Migration die alte Datenbank-Datei nie, `migrateFromLegacyFileIfNeeded()`
    // gab `nil`/`[]` zurück, und dieser leere Zustand wurde (vor dem
    // zweiten Bugfix in ProjectManager.swift) sofort dauerhaft
    // gespeichert – die eigentlichen Kundendaten blieben dabei
    // unangetastet auf der Platte liegen, nur eben am eigentlich
    // richtigen Ort, an dem hier nie gesucht wurde.
    //
    // Da nicht mit hundertprozentiger Sicherheit rekonstruierbar ist, ob
    // frühere Versionen wirklich IMMER `.applicationSupportDirectory`
    // benutzt haben, wird zusätzlich `legacySingleFileCandidateURLs`
    // unten als Fallback-Liste geprüft (Application Support zuerst, dann
    // Documents als zweiter Versuch), statt sich auf einen einzigen,
    // geratenen Pfad zu verlassen.
    private static var legacySingleFileURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("clients_data.json")
    }

    // NEU: Alle Orte, an denen die alte Einzeldatei-Datenbank plausibel
    // liegen könnte, in Prioritätsreihenfolge. `applicationSupportDirectory`
    // zuerst (siehe Begründung oben), `documentDirectory` als Fallback für
    // den Fall, dass eine noch ältere Version doch dort gespeichert hat.
    private static var legacySingleFileCandidateURLs: [URL] {
        [
            legacySingleFileURL,
            FileManager.default
                .urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("clients_data.json")
        ]
    }

    // MARK: - Schlanke Manifest-Einträge (nur Seitenleisten-Metadaten)

    private struct ClientSummary: Codable {
        var id: UUID
        var name: String
        var tags: [ClientTagColor]
        var iconPath: String?
    }

    private struct ClientProjectsFile: Codable {
        var projects: [Project]
        // NEU: Pinnwand des Kunden (Bilder + Hintergrund) landet in derselben
        // Datei wie seine Projekte, nicht im schlanken manifest.json – siehe
        // Begründung bei ClientSummary weiter oben (Manifest bleibt bewusst
        // klein, Pinnwand-Bilderlisten können beliebig groß werden).
        // Optional mit Default `nil`, damit alte, vor diesem Feature
        // gespeicherte Kundendateien ohne diesen Schlüssel weiterhin
        // klaglos laden (gleiches Abwärtskompatibilitäts-Muster wie überall
        // sonst in diesem Projekt).
        var pinboard: Pinboard? = nil
        // GEÄNDERT (Adressbuch-Feature): Rechnungen + zuletzt verwendete
        // Rechnungsadresse dieses Kunden landen ebenfalls in derselben
        // Datei wie Projekte/Pinnwand (siehe
        // Client.invoices/.invoiceRecipientStreet etc.) – kein
        // Sidebar-relevantes Metadatum, gehört also NICHT ins schlanke
        // manifest.json (ClientSummary). Adresse jetzt strukturiert statt
        // einzelner String, siehe Client.swift für die Begründung.
        var invoices: [Invoice] = []
        var invoiceRecipientStreet: String? = nil
        var invoiceRecipientPostalCode: String? = nil
        var invoiceRecipientCity: String? = nil
        // NEU (Stammdateien-Feature): Landet, wie `pinboard`/`invoices`,
        // zusammen mit den Projekten in derselben Kunden-Datei statt im
        // schlanken manifest.json – kein für die Seitenleiste relevantes
        // Metadatum. Default `[]`, gleiches Abwärtskompatibilitäts-Muster
        // wie überall sonst in dieser Datei.
        var masterAssetItems: [MasterAssetItem] = []
        // NEU (Geld-eintragen-Feature): Beträge ohne Rechnung (Fiverr/Dollar,
        // Bargeld/Euro) gehören wie Rechnungen/Pinnwand in die Kunden-Datei
        // und nicht ins schlanke manifest.json – kein Sidebar-Metadatum.
        // Default `[]`, gleiches Abwärtskompatibilitäts-Muster wie überall
        // sonst in dieser Datei.
        var moneyEntries: [MoneyEntry] = []
        // BUGFIX: `Client.invoiceRecipientName` wurde bisher NIRGENDS
        // gespeichert – weder hier noch in `loadAllSynchronously` wurde das
        // Feld durchgereicht. Der zuletzt für einen Kunden verwendete
        // Rechnungsname ging dadurch bei jedem App-Neustart verloren und
        // `InvoiceEditorView` fiel wieder auf den internen `client.name`
        // zurück. Gleiches decodeIfPresent-Muster wie alle übrigen Felder.
        var invoiceRecipientName: String? = nil

        init(
            projects: [Project],
            pinboard: Pinboard? = nil,
            invoices: [Invoice] = [],
            invoiceRecipientStreet: String? = nil,
            invoiceRecipientPostalCode: String? = nil,
            invoiceRecipientCity: String? = nil,
            masterAssetItems: [MasterAssetItem] = [],
            moneyEntries: [MoneyEntry] = [],
            invoiceRecipientName: String? = nil
        ) {
            self.projects = projects
            self.pinboard = pinboard
            self.invoices = invoices
            self.invoiceRecipientStreet = invoiceRecipientStreet
            self.invoiceRecipientPostalCode = invoiceRecipientPostalCode
            self.invoiceRecipientCity = invoiceRecipientCity
            self.masterAssetItems = masterAssetItems
            self.moneyEntries = moneyEntries
            self.invoiceRecipientName = invoiceRecipientName
        }

        // BUGFIX: Dieser Typ hatte bisher KEINEN manuellen `init(from:)`
        // und verließ sich auf die synthetisierte `Decodable`-Konformität.
        // Das ist hier besonders gefährlich: `loadClientFile(for:)` fängt
        // einen Decode-Fehler mit `try?` ab und gibt dann
        // `ClientProjectsFile(projects: [])` zurück – d.h. fehlte
        // z.B. der `invoices`-Key in einer Kunden-Datei, die VOR
        // Einführung des Rechnungs-Features gespeichert wurde
        // (`= []`-Defaults bei nicht-optionalen Properties werden von der
        // Synthese ignoriert, siehe Client.swift/Invoice.swift für
        // dasselbe Problem), wären dadurch nicht nur die Rechnungen leer
        // gewesen, sondern sämtliche PROJEKTE dieses Kunden beim nächsten
        // Start verschwunden. Behoben nach demselben
        // decodeIfPresent-Muster wie überall sonst im Projekt, plus
        // Migration der alten `invoiceRecipientAddress`.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
            pinboard = try c.decodeIfPresent(Pinboard.self, forKey: .pinboard)
            invoices = try c.decodeIfPresent([Invoice].self, forKey: .invoices) ?? []
            invoiceRecipientStreet = try c.decodeIfPresent(String.self, forKey: .invoiceRecipientStreet)
            invoiceRecipientPostalCode = try c.decodeIfPresent(String.self, forKey: .invoiceRecipientPostalCode)
            invoiceRecipientCity = try c.decodeIfPresent(String.self, forKey: .invoiceRecipientCity)
            masterAssetItems = try c.decodeIfPresent([MasterAssetItem].self, forKey: .masterAssetItems) ?? []
            moneyEntries = try c.decodeIfPresent([MoneyEntry].self, forKey: .moneyEntries) ?? []
            invoiceRecipientName = try c.decodeIfPresent(String.self, forKey: .invoiceRecipientName)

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

    // MARK: - Laden (synchron, beim App-Start)

    /// Lädt die komplette Datenbank synchron beim App-Start. Läuft bewusst
    /// als `static` Funktion (also automatisch NICHT actor-isoliert – kein
    /// gemeinsamer veränderlicher Zustand involviert, reines Lesen von
    /// Platte), damit `ProjectManager.init()` weiterhin ganz normal
    /// synchron `clients` befüllen kann, ohne auf einen Actor-Hop warten
    /// zu müssen.
    static func loadAllSynchronously(from directory: URL? = nil) throws -> [Client] {
        let root = directory ?? rootURL
        let manifest = root.appendingPathComponent("manifest.json")
        let clientsFolder = root.appendingPathComponent("clients", isDirectory: true)
        if !FileManager.default.fileExists(atPath: manifest.path) {
            // A missing manifest with existing client files is damage,
            // not an empty database that may safely be saved over.
            if FileManager.default.fileExists(atPath: clientsFolder.path) {
                let entries = try FileManager.default.contentsOfDirectory(at: clientsFolder, includingPropertiesForKeys: nil)
                if entries.contains(where: { $0.pathExtension == "json" }) {
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: manifest.path])
                }
            }
            if directory == nil, let migrated = try migrateFromLegacyFileIfNeeded() { return migrated }
            return []
        }
        let summaries = try JSONDecoder().decode([ClientSummary].self, from: Data(contentsOf: manifest))
        return try summaries.map { summary in
            let url = clientsFolder.appendingPathComponent("\(summary.id.uuidString).json")
            let file = try JSONDecoder().decode(ClientProjectsFile.self, from: Data(contentsOf: url))
            return Client(
                id: summary.id, name: summary.name, projects: file.projects, tags: summary.tags,
                iconPath: summary.iconPath, pinboard: file.pinboard, invoices: file.invoices,
                invoiceRecipientStreet: file.invoiceRecipientStreet,
                invoiceRecipientPostalCode: file.invoiceRecipientPostalCode,
                invoiceRecipientCity: file.invoiceRecipientCity,
                invoiceRecipientName: file.invoiceRecipientName,
                masterAssetItems: file.masterAssetItems, moneyEntries: file.moneyEntries
            )
        }
    }

    private static func ensureDirectoriesExist() {
        try? FileManager.default.createDirectory(at: clientsFolderURL, withIntermediateDirectories: true)
    }

    /// Einmalige Migration vom alten Einzeldatei-Format
    /// (`clients_data.json`) in die neue, aufgeteilte Datenbank. Die alte
    /// Datei wird danach nicht gelöscht, sondern nur umbenannt – ein
    /// Sicherheitsnetz, falls hier doch mal irgendwas schiefgeht.
    private static func migrateFromLegacyFileIfNeeded() throws -> [Client]? {
        // BUGFIX: Prüft jetzt alle plausiblen Speicherorte (siehe
        // `legacySingleFileCandidateURLs`) statt nur des einen,
        // ursprünglich falsch angenommenen `.documentDirectory`-Pfads.
        guard let foundURL = legacySingleFileCandidateURLs.first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) else { return nil }
        let clients = try JSONDecoder().decode([Client].self, from: Data(contentsOf: foundURL))
        try FileManager.default.createDirectory(at: clientsFolderURL, withIntermediateDirectories: true)

        print("ℹ️ Migriere \(clients.count) Kunde(n) vom alten Einzeldatei-Format (\(foundURL.path)) in die neue, aufgeteilte Datenbank...")

        // Erst-Schreiben passiert hier bewusst synchron (kein Actor-Hop
        // nötig, es existiert ja noch kein ProjectManager, der einen
        // Hash-Cache pflegen könnte) – ein einmaliger Vorgang beim
        // Update, kein Performance-Pfad.
        let encoder = JSONEncoder()
        for client in clients {
            // NEU: `pinboard` mit durchreichen (bei aus dem Legacy-Format
            // decodierten Kunden ohnehin `nil`, da das Feature dort noch
            // nicht existierte – wird hier trotzdem konsistent mit
            // übernommen, statt es implizit auf `nil` zurückzusetzen).
            let file = ClientProjectsFile(projects: client.projects, pinboard: client.pinboard, invoices: client.invoices, invoiceRecipientStreet: client.invoiceRecipientStreet, invoiceRecipientPostalCode: client.invoiceRecipientPostalCode, invoiceRecipientCity: client.invoiceRecipientCity, masterAssetItems: client.masterAssetItems, moneyEntries: client.moneyEntries, invoiceRecipientName: client.invoiceRecipientName)
            let fileData = try encoder.encode(file)
            try fileData.write(to: clientFileURL(for: client.id), options: [.atomic])
        }
        let summaries = clients.map { ClientSummary(id: $0.id, name: $0.name, tags: $0.tags, iconPath: $0.iconPath) }
        let manifestData = try encoder.encode(summaries)
        try manifestData.write(to: manifestURL, options: [.atomic])

        // BUGFIX: Backup/Umbenennen muss am TATSÄCHLICH gefundenen Ort
        // (`foundURL`) passieren, nicht mehr am ursprünglich fest
        // angenommenen `legacySingleFileURL` – sonst würde hier je nach
        // Fallback-Treffer versucht, eine Datei umzubenennen, die an
        // diesem Pfad gar nicht existiert.
        let backupURL = foundURL
            .deletingLastPathComponent()
            .appendingPathComponent("clients_data.legacy-backup.json")
        if !FileManager.default.fileExists(atPath: backupURL.path) {
            try? FileManager.default.moveItem(at: foundURL, to: backupURL)
        }

        return clients
    }

    // MARK: - Speichern (debounced, im Hintergrund, über diesen Actor)

    /// Fingerabdruck des letzten tatsächlich geschriebenen Standes pro
    /// Kunde bzw. des Manifests.
    ///
    /// BUGFIX ("30 GB Arbeitsspeicher beim Entpacken einer 90-GB-ZIP"):
    /// Hier stand vorher `[UUID: Data]` bzw. `Data?` – also der KOMPLETTE
    /// JSON-Inhalt jedes Kunden.
    ///
    /// Warum das ein Problem war: Der Cache wird nie freigegeben (er lebt
    /// so lange wie dieser Actor, also bis zum Beenden der App). Bei einem
    /// Kunden mit sehr vielen Assets – z. B. nach dem Entpacken eines
    /// grossen Archivs, dessen Inhalt als virtuelle Asset-Liste im Modell
    /// landet – kann dieser JSON problemlos mehrere Gigabyte gross sein.
    /// Diese Gigabyte blieben dauerhaft im Speicher, obwohl sie nur für
    /// einen einzigen Vergleich gebraucht werden. Zusätzlich musste bei
    /// JEDEM debounced Speichern der komplette JSON neu encodiert werden
    /// (eine weitere Kopie in voller Grösse, gleichzeitig), und beim
    /// anschliessenden Vergleich lagen beide Fassungen parallel im
    /// Speicher – also ein Vielfaches der eigentlichen Datenmenge.
    ///
    /// Jetzt wird nur noch ein 8-Byte-Fingerabdruck gehalten. Der Vergleich
    /// "unverändert?" funktioniert damit exakt wie vorher (siehe
    /// `fingerprint(_:)`), belegt aber praktisch keinen Speicher.
    private var lastPersistedClientFingerprint: [UUID: UInt64] = [:]
    private var lastPersistedManifestFingerprint: UInt64?

    /// Schneller, nicht-kryptografischer Fingerabdruck (FNV-1a, 64 Bit) in
    /// EINEM Durchlauf über die Bytes – ohne Zusatzspeicher.
    ///
    /// Zweck ist ausschliesslich "hat sich seit dem letzten Schreiben
    /// etwas geändert?". Der Aufwand ist gegenüber dem Encodieren selbst
    /// vernachlässigbar (ein einfacher Byte-Durchlauf statt
    /// JSON-Erzeugung), und die Kollisionswahrscheinlichkeit von 2^-64 ist
    /// für diesen Zweck bedeutungslos.
    private static func fingerprint(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        data.withUnsafeBytes { raw in
            for byte in raw.bindMemory(to: UInt8.self) {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01B3
            }
        }
        return hash
    }

    /// Nimmt einen vollständigen Snapshot von `clients` entgegen (Wert-Typ
    /// – von jedem Thread aus sicher lesbar) und schreibt NUR das, was
    /// sich gegenüber dem zuletzt gespeicherten Stand tatsächlich
    /// geändert hat.
    func persist(clients: [Client]) {
        Self.ensureDirectoriesExist()

        let currentIDs = Set(clients.map(\.id))

        // 1. Gelöschte Kunden: Datei entfernen + aus dem Cache werfen.
        let staleIDs = Set(lastPersistedClientFingerprint.keys).subtracting(currentIDs)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for client in clients {
            // NEU: `pinboard` wird zusammen mit den Projekten in derselben
            // Datei gespeichert – der bestehende Diff-Vergleich unten
            // (`lastPersistedClientData[client.id] == data`) funktioniert
            // dadurch automatisch weiter: Er vergleicht den kompletten
            // encodierten `ClientProjectsFile`-Inhalt, eine reine
            // Pinnwand-Änderung (z.B. Bild verschoben) löst also genauso
            // einen Schreibvorgang aus wie eine Projekt-Änderung, ohne dass
            // hier irgendetwas Zusätzliches nötig wäre.
            let file = ClientProjectsFile(projects: client.projects, pinboard: client.pinboard, invoices: client.invoices, invoiceRecipientStreet: client.invoiceRecipientStreet, invoiceRecipientPostalCode: client.invoiceRecipientPostalCode, invoiceRecipientCity: client.invoiceRecipientCity, masterAssetItems: client.masterAssetItems, moneyEntries: client.moneyEntries, invoiceRecipientName: client.invoiceRecipientName)
            guard let data = try? encoder.encode(file) else { return }

            // BUGFIX: nur den kleinen Fingerabdruck merken/vergleichen –
            // NICHT mehr den kompletten JSON (siehe
            // `lastPersistedClientFingerprint`).
            let fingerprint = Self.fingerprint(data)
            if lastPersistedClientFingerprint[client.id] == fingerprint {
                continue // unverändert -> nichts zu tun
            }

            // Diagnose-Hinweis für extrem grosse Kunden: Solche Dateien
            // brauchen beim Encodieren/Schreiben zwangsweise kurzzeitig
            // Speicher in dieser Grössenordnung (das ist dem JSON-Format
            // geschuldet, `JSONEncoder` liefert immer einen kompletten
            // Datenblock). Der Hinweis macht die Ursache im Log sichtbar,
            // statt dass sie nur als hoher Speicherverbrauch auffällt.
            if data.count > 256 * 1024 * 1024 {
                print("⚠️ Kunde \(client.name): JSON ist \(data.count / 1024 / 1024) MB gross – Speicherspitze beim Speichern.")
            }

            do {
                try data.write(to: Self.clientFileURL(for: client.id), options: [.atomic])
                lastPersistedClientFingerprint[client.id] = fingerprint
            } catch {
                print("⚠️ Fehler beim Speichern von Kunde \(client.name): \(error)")
                return
            }
        }

        // 3. Manifest (Seitenleisten-Metadaten + Reihenfolge) ebenfalls
        // nur bei tatsächlicher Änderung neu schreiben.
        let summaries = clients.map {
            ClientSummary(id: $0.id, name: $0.name, tags: $0.tags, iconPath: $0.iconPath)
        }
        guard let manifestData = try? encoder.encode(summaries) else { return }
        do {
            let fingerprint = Self.fingerprint(manifestData)
            if lastPersistedManifestFingerprint != fingerprint {
                do {
                    try manifestData.write(to: Self.manifestURL, options: [.atomic])
                    lastPersistedManifestFingerprint = fingerprint
                } catch {
                    print("⚠️ Fehler beim Speichern des Datenbank-Manifests: \(error)")
                    return
                }
            }
        }
        for staleID in staleIDs {
            try? FileManager.default.removeItem(at: Self.clientFileURL(for: staleID))
            lastPersistedClientFingerprint.removeValue(forKey: staleID)
        }

    }

    // MARK: - Export / Import (siehe SettingsView + ProjectManager)

    // GEÄNDERT (Bibliothek-Feature): Vorher exportierte diese Datei
    // ausschließlich `[Client]` als rohes JSON-Array. Die Sound-/Media-
    // Bibliothek (Musik/Soundeffekte/Medien inkl. Genres/Stimmungen/BPM
    // etc. pro Track, siehe `MediaLibraryStore`) lag zwar physisch schon
    // im selben Datenbank-Ordner, wurde von "Datenbank exportieren" in
    // den Einstellungen aber schlicht nicht mit erfasst – ein
    // Backup/Restore hätte die Bibliotheksdaten also unbemerkt verloren.
    // `DatabaseExportFile` bündelt jetzt beides in EINER Backup-Datei.
    //
    // `mediaLibrary` ist bewusst optional, damit ein VOR diesem Feature
    // erstelltes Backup (reines `[Client]`-Array, kein umschließendes
    // Objekt) weiterhin importierbar bleibt, siehe Fallback in
    // `decodeExportedDatabase` unten – ein solches altes Backup enthält
    // naturgemäß keine Bibliotheksdaten.
    private struct DatabaseExportFile: Codable {
        var clients: [Client]
        var mediaLibrary: MediaLibrary?
    }

    /// Exportiert die komplette Datenbank (Kunden/Projekte UND die
    /// Sound-/Media-Bibliothek) als EINE lesbare JSON-Datei an die vom
    /// Nutzer gewählte Stelle. Enthält nur Metadaten und Pfade/URLs
    /// (`ProjectAsset.pathOrURL`, `SoundFile.fileName`/`MediaFile.fileName`)
    /// – KEINE Dateiinhalte, exakt wie im laufenden Programm auch schon
    /// (die App kennt an dieser Stelle ohnehin nie mehr als den
    /// Pfad/Dateinamen selbst; die eigentlichen Audio-/Mediendateien
    /// liegen weiterhin im vom Nutzer gewählten Media Ordner, siehe
    /// `BookmarkService.mediaFolderURL`).
    /// GEÄNDERT (Einstellungen-Ausbau): `mediaLibrary` ist jetzt optional.
    /// In den Einstellungen lässt sich wählen, ob die Bibliothek beim
    /// Export mitgeschrieben wird – wer sie bewusst getrennt hält, bekommt
    /// so eine Datei, die nur Kunden, Projekte und Rechnungen enthält.
    /// `DatabaseExportFile` hatte das Feld ohnehin schon optional, es
    /// fehlte nur der Weg dorthin.
    static func exportDatabase(clients: [Client], mediaLibrary: MediaLibrary?, to destinationURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let file = DatabaseExportFile(clients: clients, mediaLibrary: mediaLibrary)
        let data = try encoder.encode(file)
        try data.write(to: destinationURL, options: [.atomic])
    }

    /// Liest eine zuvor exportierte JSON-Datei ein und gibt sowohl die
    /// enthaltenen Kunden als auch (falls vorhanden) die Bibliothek
    /// zurück. Schreibt NICHTS automatisch in die Datenbank – das
    /// übernimmt der Aufrufer (siehe `ProjectManager.importDatabase`).
    ///
    /// Versucht zuerst das neue, kombinierte Format
    /// (`DatabaseExportFile`); schlägt das fehl (z.B. weil es sich um ein
    /// älteres Backup von VOR diesem Feature handelt, das nur ein rohes
    /// `[Client]`-Array ist), wird als Fallback dieses alte Format
    /// versucht – `mediaLibrary` ist dann `nil`, der Aufrufer lässt die
    /// aktuell gespeicherte Bibliothek in diesem Fall unangetastet statt
    /// sie durch eine leere zu ersetzen.
    static func decodeExportedDatabase(from sourceURL: URL) throws -> (clients: [Client], mediaLibrary: MediaLibrary?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: sourceURL)

        if let file = try? decoder.decode(DatabaseExportFile.self, from: data) {
            return (file.clients, file.mediaLibrary)
        }

        // Fallback: altes Einzelarray-Format (vor diesem Feature exportiert).
        let legacyClients = try decoder.decode([Client].self, from: data)
        return (legacyClients, nil)
    }
}
