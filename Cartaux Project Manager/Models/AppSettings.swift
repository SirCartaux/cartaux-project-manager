import Foundation
import SwiftUI
import AppKit

/// NEU (Einstellungen-Ausbau): Alle App-weiten Voreinstellungen an EINER
/// Stelle.
///
/// WARUM EIN EIGENER DATENTYP STATT `@AppStorage`: Die Zahl der
/// Einstellungen liegt im Bereich von mehreren Dutzend. Mit `@AppStorage`
/// läge jede davon als einzelner `UserDefaults`-Schlüssel irgendwo im
/// Quelltext verstreut – niemand könnte auf einen Blick sagen, welche
/// Einstellungen es überhaupt gibt, geschweige denn sie gemeinsam sichern,
/// zurücksetzen oder vergleichen. Hier liegen sie dagegen als EIN
/// zusammenhängender, verschachtelter Wert vor, der als eine kleine
/// JSON-Datei gespeichert wird (siehe `AppSettingsStore`) – exakt dasselbe
/// Prinzip wie `InvoiceSettingsFile` für die Rechnungs-Stammdaten.
///
/// WARUM VERSCHACHTELT (GeneralSettings, AppearanceSettings, ...): In der
/// Oberfläche sind die Einstellungen thematisch gruppiert; diese Struktur
/// hier spiegelt das 1:1 wider. Ein flacher Typ mit 70 Feldern wäre
/// unlesbar, und beim Anlegen einer neuen Kategorie müsste man jedes Mal
/// ein Dutzend Felder in dieselbe Liste einordnen.
///
/// ABWÄRTSKOMPATIBILITÄT (wichtig): Jedes Teil-Struct hat einen eigenen
/// `init(from:)`, der ausschließlich mit `decodeIfPresent(...) ?? Default`
/// arbeitet. Der Grund ist die in diesem Projekt schon mehrfach teuer
/// gelernte Falle: Die synthetisierte `Decodable`-Konformität IGNORIERT
/// `= Default`-Werte bei nicht-optionalen Feldern. Sobald hier später eine
/// neue Einstellung dazukommt (der Normalfall bei Einstellungen!), fehlt
/// dieser Schlüssel in der bereits gespeicherten Datei – das Dekodieren
/// würde mit `keyNotFound` scheitern und der Aufrufer (siehe
/// `AppSettingsStore.load`) würde daraufhin ALLE Einstellungen auf die
/// Standardwerte zurücksetzen. Mit dem manuellen `init(from:)` bleiben
/// alle übrigen Werte erhalten und nur die neue Einstellung startet mit
/// ihrem Default.
struct AppSettingsData: Codable {
    var general = GeneralSettings()
    var appearance = AppearanceSettings()
    var sidebar = SidebarSettings()
    var list = ListSettings()
    var projects = ProjectSettings()
    var timer = TimerSettings()
    var invoices = InvoiceDefaultSettings()
    var money = MoneySettings()
    var library = LibrarySettings()
    var pinboard = PinboardDefaultSettings()
    var files = FileSettings()
    var database = DatabaseSettings()
    var advanced = AdvancedSettings()
    // NEU (Alltagsversüßer): Kritz, der Kritzelgeist, und sein Budget.
    var delight = DelightSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        general = c.appValue(.general, GeneralSettings())
        appearance = c.appValue(.appearance, AppearanceSettings())
        sidebar = c.appValue(.sidebar, SidebarSettings())
        list = c.appValue(.list, ListSettings())
        projects = c.appValue(.projects, ProjectSettings())
        timer = c.appValue(.timer, TimerSettings())
        invoices = c.appValue(.invoices, InvoiceDefaultSettings())
        money = c.appValue(.money, MoneySettings())
        library = c.appValue(.library, LibrarySettings())
        pinboard = c.appValue(.pinboard, PinboardDefaultSettings())
        files = c.appValue(.files, FileSettings())
        database = c.appValue(.database, DatabaseSettings())
        advanced = c.appValue(.advanced, AdvancedSettings())
        delight = c.appValue(.delight, DelightSettings())
    }
}

// MARK: - Allgemein

struct GeneralSettings: Codable {
    /// ⌘⌫ fragt nach, ⇧⌘⌫ löscht sofort. Ist das hier AUS, wird in beiden
    /// Fällen sofort gelöscht.
    var confirmDeletions = true
    /// Assets sind jederzeit wieder hinzuzufügen (sie liegen ja physisch im
    /// Projektordner), deshalb warnen sie standardmäßig NICHT. Wer will,
    /// kann die Warnung hier einschalten.
    var warnBeforeDeletingAssets = false
    /// NEU (Löschregel, 2026-09-30): Der Haken „Nicht mehr fragen" in der
    /// Vorwarnung vor dem ENDGÜLTIGEN Löschen großer Dateien (ab 10 GB,
    /// siehe `FileSystemService.permanentDeletionThreshold`).
    ///
    /// Ist er gesetzt, wird ohne Rückfrage endgültig gelöscht. Weil das die
    /// einzige Stelle ist, an der Dateien ohne Rückweg verschwinden, ist die
    /// Einstellung hier dauerhaft wieder abschaltbar – in der Vorwarnung
    /// selbst lässt sie sich nur setzen, nicht zurücknehmen.
    var skipPermanentDeletionWarning = false
    var warnBeforeDeletingProjects = true
    var warnBeforeDeletingClients = true
    var warnBeforeDeletingInvoices = true
    /// Das graue Start-Overlay mit dem Ladebalken. Ausschalten lohnt, wenn
    /// man die App sehr oft neu startet und das Overlay nur noch als
    /// Verzögerung empfindet.
    var showStartupAnimation = true
    /// Beim nächsten Start wieder den zuletzt ausgewählten Kunden/das
    /// zuletzt ausgewählte Projekt öffnen.
    var rememberLastSelection = true
    /// Kurzer Signalton bei fehlgeschlagenen Aktionen (z.B. „Im Finder
    /// anzeigen" für einen inzwischen verschobenen Ordner).
    var beepOnError = true
    /// NEU (2026-10-02): Der Klang, den macOS beim Ablegen im Papierkorb
    /// spielt – beim Löschen von Dateien, Ordnern, Kunden und Projekten.
    var playDeletionSound = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        confirmDeletions = c.appValue(.confirmDeletions, true)
        warnBeforeDeletingAssets = c.appValue(.warnBeforeDeletingAssets, false)
        skipPermanentDeletionWarning = c.appValue(.skipPermanentDeletionWarning, false)
        warnBeforeDeletingProjects = c.appValue(.warnBeforeDeletingProjects, true)
        warnBeforeDeletingClients = c.appValue(.warnBeforeDeletingClients, true)
        warnBeforeDeletingInvoices = c.appValue(.warnBeforeDeletingInvoices, true)
        showStartupAnimation = c.appValue(.showStartupAnimation, true)
        rememberLastSelection = c.appValue(.rememberLastSelection, true)
        beepOnError = c.appValue(.beepOnError, true)
        playDeletionSound = c.appValue(.playDeletionSound, true)
    }

    // NEU: Zusammengefasste Antworten für die Aufrufstellen – dort steht dann
    // schlicht `if settings.confirmsProjectDeletion`, statt bei jedem
    // Löschvorgang zwei Schalter von Hand zu verknüpfen. Die Doppelung an
    // fünf Stellen wäre eine sichere Quelle für vergessene Fälle.
    var confirmsClientDeletion: Bool { confirmDeletions && warnBeforeDeletingClients }
    var confirmsProjectDeletion: Bool { confirmDeletions && warnBeforeDeletingProjects }
    var confirmsInvoiceDeletion: Bool { confirmDeletions && warnBeforeDeletingInvoices }
    var confirmsAssetDeletion: Bool { confirmDeletions && warnBeforeDeletingAssets }
}

/// NEU: Merkt sich die zuletzt geöffnete Auswahl, damit die App nach einem
/// Neustart dort weitergeht, wo man aufgehört hat (siehe
/// `GeneralSettings.rememberLastSelection`). Bewusst NUR IDs, keine Kopien
/// der Daten – die Objekte werden beim Wiederherstellen frisch aus der
/// Datenbank gesucht.
struct LastSelectionState: Codable {
    var clientID: UUID?
    var projectID: UUID?
    var invoiceID: UUID?
    var moneyEntryID: UUID?
    /// Rohwert von `AppMode` (bzw. `LibraryTab`), als String statt als
    /// Enum – so bleibt das Format stabil, auch wenn die Enums später
    /// erweitert werden.
    var mode = "projectManager"
    var libraryTab = "music"

    /// NEU (Wunsch 2026-10-06): Das zuletzt geöffnete PROJEKT – das Ziel von ⌥P.
    ///
    /// Wofür ein EIGENES Feld, obwohl `clientID`/`projectID` oben doch
    /// bereits auf ein Projekt zeigen können? Weil die drei sich in genau den
    /// Fällen unterscheiden, in denen ⌥P gebraucht wird:
    ///
    ///  * `clientID`/`projectID` werden nur gepflegt, SOLANGE
    ///    `GeneralSettings.rememberLastSelection` an ist (siehe
    ///    `ContentView.persistSelection`) – diese Einstellung steuert aber
    ///    nur das WIEDERHERSTELLEN beim Start und darf das Kürzel nicht
    ///    mitabschalten.
    ///  * Sie zeigen auch auf Rechnungen und Geldeinträge bzw. werden beim
    ///    Wechsel in die Bibliothek umgeschrieben. „Zuletzt geöffnetes
    ///    Projekt" ist dagegen eindeutig: nur Projekte.
    ///
    /// Gespeichert wird zusammen mit der übrigen Auswahl in
    /// `last_selection.json` (siehe `AppSettingsStore.selectionFileURL`) –
    /// deshalb funktioniert ⌥P auch nach dem Schließen des Programms.
    var lastOpenedProject: LastOpenedProjectRecord?

    /// Legacy customer history, kept for decoding older selection files.
    /// New navigation uses the independent pinboard and project lists below.
    var recentVisits: [RecentClientVisit] = []

    // Separate MRU lists: opening several projects for one customer must
    // not replace that customer's last viewed pinboard or the other projects.
    static let recentPinboardLimit = 3
    static let recentProjectLimit = 5
    var recentPinboardIDs: [UUID] = []
    var recentProjects: [RecentProjectVisit] = []

    mutating func recordNavigationVisit(clientID: UUID, projectID: UUID?) {
        if let projectID {
            let visit = RecentProjectVisit(clientID: clientID, projectID: projectID)
            recentProjects.removeAll { $0 == visit }
            recentProjects.insert(visit, at: 0)
            recentProjects = Array(recentProjects.prefix(Self.recentProjectLimit))
        } else {
            recentPinboardIDs.removeAll { $0 == clientID }
            recentPinboardIDs.insert(clientID, at: 0)
            recentPinboardIDs = Array(recentPinboardIDs.prefix(Self.recentPinboardLimit))
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clientID = try? c.decodeIfPresent(UUID.self, forKey: .clientID)
        projectID = try? c.decodeIfPresent(UUID.self, forKey: .projectID)
        invoiceID = try? c.decodeIfPresent(UUID.self, forKey: .invoiceID)
        moneyEntryID = try? c.decodeIfPresent(UUID.self, forKey: .moneyEntryID)
        mode = c.appValue(.mode, "projectManager")
        libraryTab = c.appValue(.libraryTab, "music")
        // `?? nil`: `decodeIfPresent` ist werfend, ein fehlender Schlüssel soll
        // hier aber schlicht „noch nie ein Projekt geöffnet" heißen (alte
        // `last_selection.json` von vor diesem Feature). In den übrigen
        // Dekodier-Funktionen dieser Datei steht dafür `try?` bzw. `appValue`
        // – dieselbe Absicht, nur ohne Wurf.
        lastOpenedProject = (try? c.decodeIfPresent(LastOpenedProjectRecord.self, forKey: .lastOpenedProject)) ?? nil
        recentVisits = (try? c.decodeIfPresent([RecentClientVisit].self, forKey: .recentVisits)) ?? []
        recentPinboardIDs = (try? c.decodeIfPresent([UUID].self, forKey: .recentPinboardIDs)) ?? []
        recentProjects = (try? c.decodeIfPresent([RecentProjectVisit].self, forKey: .recentProjects)) ?? []

        // Migrate only absent fields. An explicitly empty new history stays
        // empty; old files contain at most one remembered project per client.
        if !c.contains(.recentPinboardIDs) {
            var ids = recentVisits.filter { $0.projectID == nil }.map(\.clientID)
            if mode == "projectManager", projectID == nil, invoiceID == nil,
               moneyEntryID == nil, let clientID { ids.insert(clientID, at: 0) }
            var seen = Set<UUID>()
            recentPinboardIDs = Array(ids.filter { seen.insert($0).inserted }.prefix(Self.recentPinboardLimit))
        }
        if !c.contains(.recentProjects) {
            var visits: [RecentProjectVisit] = []
            if let lastOpenedProject {
                visits.append(.init(clientID: lastOpenedProject.clientID, projectID: lastOpenedProject.projectID))
            }
            if let clientID, let projectID { visits.append(.init(clientID: clientID, projectID: projectID)) }
            visits.append(contentsOf: recentVisits.compactMap { visit in
                visit.projectID.map { RecentProjectVisit(clientID: visit.clientID, projectID: $0) }
            })
            var seen = Set<RecentProjectVisit>()
            recentProjects = Array(visits.filter { seen.insert($0).inserted }.prefix(Self.recentProjectLimit))
        }
    }
}

struct RecentProjectVisit: Codable, Hashable {
    let clientID: UUID
    let projectID: UUID
}

/// NEU (Wunsch 2026-10-06): EIN gemerktes Projekt – das Ziel von ⌥P.
///
/// Bewusst mit NAMEN: Der Sprung sucht das Projekt ohnehin frisch in der
/// Datenbank (siehe `ContentView.jumpToLastOpenedProject`), aber für die
/// Rückmeldung „nicht mehr vorhanden, es war »Urlaub« bei »Meier GmbH«“
/// braucht es die Namen genau dann, wenn das Nachschlagen fehlgeschlagen ist
/// – dann gibt es nichts mehr, woraus sie sich lesen ließen.
struct LastOpenedProjectRecord: Codable, Equatable {
    var clientID: UUID
    var projectID: UUID
    var clientName: String
    var projectName: String
    var openedAt: Date
}

/// NEU (Startup-Preload, 2026-09-29): EIN Kundenbesuch – welcher Kunde
/// zuletzt offen war und welches Projekt darin.
///
/// Bewusst nur IDs: Nach einem Neustart sind die eigentlichen Objekte
/// längst neu aus der Datenbank gelesen – die ID benennt eindeutig, WAS
/// gemeint war (exakt dasselbe Prinzip wie bei `LastSelectionState`).
struct RecentClientVisit: Codable, Equatable, Identifiable {
    var clientID: UUID
    /// Das in diesem Kunden zuletzt geöffnete Projekt. `nil`, wenn dort kein
    /// Projekt offen war (Pinnwand/Liste) oder stattdessen eine Rechnung bzw.
    /// eine Geldeintragung gewählt ist.
    var projectID: UUID?
    var visitedAt: Date

    /// `Identifiable` über die Kunden-ID: Die Liste ist pro Kunde
    /// dedupliziert (siehe `AppSettingsStore.recordClientVisit`), ein Kunde
    /// kommt also höchstens einmal darin vor.
    var id: UUID { clientID }

    init(clientID: UUID, projectID: UUID? = nil, visitedAt: Date = Date()) {
        self.clientID = clientID
        self.projectID = projectID
        self.visitedAt = visitedAt
    }

    // Manueller Decoder nach Projekt-Konvention („jedes neue, nicht
    // optionale Feld mit `decodeIfPresent(...) ?? Default`“): Ein später
    // ergänztes Feld darf die Besuchsliste nicht unlesbar machen – sonst
    // verschwindet sie stillschweigend und das Vorladen täte nichts mehr.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clientID = try c.decode(UUID.self, forKey: .clientID)
        projectID = try? c.decodeIfPresent(UUID.self, forKey: .projectID)
        visitedAt = (try? c.decodeIfPresent(Date.self, forKey: .visitedAt)) ?? .distantPast
    }
}

// MARK: - Darstellung

/// NEU: Erscheinungsbild. `.system` folgt weiterhin macOS, die beiden
/// anderen Werte erzwingen dauerhaft hell/dunkel – nützlich, wenn man die
/// App z.B. auf einem zweiten, sehr hellen Monitor betreibt.
enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Wie System"
        case .light: return "Hell"
        case .dark: return "Dunkel"
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// `nil` bedeutet: keine Vorgabe machen und dem System folgen.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// NEU: Akzentfarbe der App (Knöpfe, Auswahl, Schalter). `.system` lässt
/// die vom Nutzer in den macOS-Systemeinstellungen gewählte Farbe gelten –
/// das ist das bisherige Verhalten und deshalb der Standard.
enum AppAccent: String, Codable, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, yellow, green, graphite

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Wie System"
        case .blue: return "Blau"
        case .purple: return "Violett"
        case .pink: return "Pink"
        case .red: return "Rot"
        case .orange: return "Orange"
        case .yellow: return "Gelb"
        case .green: return "Grün"
        case .graphite: return "Graphit"
        }
    }

    /// `nil` = keine Vorgabe (Systemfarbe).
    var color: Color? {
        switch self {
        case .system: return nil
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .graphite: return Color(nsColor: .darkGray)
        }
    }
}

/// NEU: Schriftgröße der gesamten Oberfläche. Wirkt über
/// `Font.appFont(size:weight:)` (siehe AppFont.swift) auf JEDE Schrift der
/// App, ohne dass irgendwo eine feste Größe angefasst werden muss – der
/// Faktor wird dort einfach auf die angeforderte Größe multipliziert.
///
/// Bewusst relativ (Faktor) statt absolut: Der Quelltext enthält hunderte
/// einzelne Schriftgrößen (11, 12, 13, 14 …), deren Verhältnis zueinander
/// die Optik ausmacht. Ein fester Wert würde diese Abstufung zerstören.
enum AppFontScale: String, Codable, CaseIterable, Identifiable {
    case compact, normal, large, extraLarge

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: return "Kompakt"
        case .normal: return "Normal"
        case .large: return "Groß"
        case .extraLarge: return "Sehr groß"
        }
    }

    var multiplier: CGFloat {
        switch self {
        case .compact: return 0.92
        case .normal: return 1.0
        case .large: return 1.08
        case .extraLarge: return 1.18
        }
    }
}

struct AppearanceSettings: Codable {
    var theme: AppTheme = .system
    var accent: AppAccent = .system
    var fontScale: AppFontScale = .normal
    /// Schaltet ALLE dekorativen Bewegungen ab (Hover-Anheben, Buchstaben-
    /// Sprung, Karten-Bounce). Nützlich für alle, die Bewegung als
    /// störend empfinden – und deutlich wirksamer als „Bewegung
    /// reduzieren" in den Systemeinstellungen, weil hier auch die
    /// handgebauten Animationen stillgelegt werden.
    var enableAnimations = true
    /// Nur das Anheben der Karten beim Überfahren (unabhängig von
    /// `enableAnimations` abschaltbar).
    var enableHoverLift = true
    /// Nur der Buchstaben-Sprung beim Klicken einer Kunden-/Projektzeile.
    var enableLetterWave = true
    /// Eckenradius der Karten in Projekt- und Kundenliste.
    var cardCornerRadius = 10.0
    /// Vertikaler Innenabstand der Listenzeilen – „kompakt" zeigt bei
    /// gleicher Fenstergröße deutlich mehr Zeilen.
    var rowDensity: RowDensity = .standard

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = c.appValue(.theme, .system)
        accent = c.appValue(.accent, .system)
        fontScale = c.appValue(.fontScale, .normal)
        enableAnimations = c.appValue(.enableAnimations, true)
        enableHoverLift = c.appValue(.enableHoverLift, true)
        enableLetterWave = c.appValue(.enableLetterWave, true)
        cardCornerRadius = c.appValue(.cardCornerRadius, 10.0)
        rowDensity = c.appValue(.rowDensity, .standard)
    }
}

/// NEU: Zeilenhöhe in den Listen.
enum RowDensity: String, Codable, CaseIterable, Identifiable {
    case compact, standard, relaxed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: return "Kompakt"
        case .standard: return "Standard"
        case .relaxed: return "Luftig"
        }
    }

    /// Zusätzlicher vertikaler Innenabstand gegenüber dem bisherigen
    /// Zustand (der dem Wert 0 entspricht, siehe `.standard`).
    var extraVerticalPadding: CGFloat {
        switch self {
        case .compact: return -2
        case .standard: return 0
        case .relaxed: return 3
        }
    }
}

// MARK: - Seitenleiste

/// NEU: Reihenfolge der Kundenliste. Die manuelle Reihenfolge ist das
/// bisherige Verhalten (Ziehen per Drag & Drop) und bleibt deshalb
/// Standard.
enum ClientSortOrder: String, Codable, CaseIterable, Identifiable {
    case manual, nameAscending, nameDescending, mostProjects

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manual: return "Eigene Reihenfolge"
        case .nameAscending: return "Name (A–Z)"
        case .nameDescending: return "Name (Z–A)"
        case .mostProjects: return "Meiste Projekte zuerst"
        }
    }
}

struct SidebarSettings: Codable {
    var sortOrder: ClientSortOrder = .manual
    /// Breite der Seitenleiste beim Start (ziehbar bleibt sie immer).
    var width = 220.0
    var showClientIcons = true
    var showClientTags = true
    /// Der grüne Punkt, der automatisch erscheint, solange ein Kunde ein
    /// aktives Projekt hat.
    var showActiveIndicator = true
    var showProjectCount = false
    var showInvoiceCount = false
    /// Der „Bibliothek"-Eintrag über der Kundenliste. Wer die Bibliothek
    /// nie benutzt, kann sie damit ausblenden.
    var showLibraryEntry = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sortOrder = c.appValue(.sortOrder, .manual)
        width = c.appValue(.width, 220.0)
        showClientIcons = c.appValue(.showClientIcons, true)
        showClientTags = c.appValue(.showClientTags, true)
        showActiveIndicator = c.appValue(.showActiveIndicator, true)
        showProjectCount = c.appValue(.showProjectCount, false)
        showInvoiceCount = c.appValue(.showInvoiceCount, false)
        showLibraryEntry = c.appValue(.showLibraryEntry, true)
    }
}

// MARK: - Projektliste

/// NEU: Sortierung der Projekte. Die Gruppierung nach Kalendertag (siehe
/// `ProjectListView`) bleibt bestehen – diese Einstellung entscheidet nur,
/// wie innerhalb einer Gruppe und wie die Gruppen selbst geordnet werden.
enum ProjectSortOrder: String, Codable, CaseIterable, Identifiable {
    case dateNewestFirst, dateOldestFirst, nameAscending, nameDescending, mostAssets

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dateNewestFirst: return "Neueste zuerst"
        case .dateOldestFirst: return "Älteste zuerst"
        case .nameAscending: return "Name (A–Z)"
        case .nameDescending: return "Name (Z–A)"
        case .mostAssets: return "Meiste Dateien zuerst"
        }
    }

    /// Alle Sortierungen außer „Älteste zuerst" zeigen die neuesten Tage
    /// oben.
    var showsNewestDayFirst: Bool {
        self != .dateOldestFirst
    }
}

struct ListSettings: Codable {
    var projectSortOrder: ProjectSortOrder = .dateNewestFirst
    /// Die Gruppierung nach Kalendertag („Heute", „Gestern", „12.09.2026").
    /// Ausgeschaltet erscheint eine einzige, flache Liste.
    var groupProjectsByDate = true
    /// Projekte, die per Kontextmenü auf „inaktiv" gestellt wurden,
    /// ausblenden.
    var hideInactiveProjects = false
    var showAssetCount = true
    var showTimerBadge = true
    /// Projektdatum auch dann in der Zeile zeigen, wenn nach Kalendertag
    /// gruppiert wird (dort steht das Datum ohnehin in der
    /// Gruppenüberschrift).
    var showProjectDate = false
    /// Ordner-/Dateisymbole in den Asset-Zeilen unter dem Projektnamen.
    var showAssetIcons = true
    /// Dateiendungen in Asset-Namen ausblenden („clip.mp4" → „clip").
    /// Betrifft nur die Anzeige, niemals den tatsächlichen Dateinamen.
    var hideFileExtensions = false
    /// NEU (Fenstergröße, 2026-10-25): Breite der mittleren Projektliste in
    /// Punkten. Wird beim Ziehen des Trennstegs automatisch nachgeführt und
    /// beim nächsten Start als Idealbreite verwendet. Vorher stand hier fest
    /// 260 pt – nach jedem Neustart war die Liste wieder schmal.
    var projectColumnWidth = 320.0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectSortOrder = c.appValue(.projectSortOrder, .dateNewestFirst)
        groupProjectsByDate = c.appValue(.groupProjectsByDate, true)
        hideInactiveProjects = c.appValue(.hideInactiveProjects, false)
        showAssetCount = c.appValue(.showAssetCount, true)
        showTimerBadge = c.appValue(.showTimerBadge, true)
        showProjectDate = c.appValue(.showProjectDate, false)
        showAssetIcons = c.appValue(.showAssetIcons, true)
        hideFileExtensions = c.appValue(.hideFileExtensions, false)
        projectColumnWidth = min(620, max(220, c.appValue(.projectColumnWidth, 320.0)))
    }
}

/// NEU: Ausblenden der Dateiendung für die ANZEIGE. Bewusst als freie
/// Funktion und nicht als View-Modifier: Sie wird an mehreren Stellen in
/// Textketten gebraucht (Asset-Zeilen, Kacheln, Tooltips) und muss dabei
/// exakt dieselbe Regel anwenden.
func displayFileName(_ name: String, hideExtension: Bool) -> String {
    guard hideExtension else { return name }
    let ext = (name as NSString).pathExtension
    guard !ext.isEmpty else { return name }
    return (name as NSString).deletingPathExtension
}

/// NEU (Einstellungen-Ausbau): Derselbe Gedanke, aber direkt für eine
/// Asset-Kachel – berücksichtigt die Einstellung selbst und lässt Ordner in
/// Ruhe.
///
/// WARUM ORDNER AUSGENOMMEN SIND: Ein Ordnername darf Punkte enthalten
/// („Reels 2.0“), und „0“ ist aus Sicht des Dateisystems eine Endung. Ohne
/// diese Ausnahme würde aus dem Ordnernamen „Reels 2“ – im Gegensatz zu
/// einer echten Datei ist das keine Kürzung derselben Sache, sondern ein
/// falscher Name.
func assetDisplayTitle(_ title: String, isFile: Bool) -> String {
    guard isFile else { return title }
    return displayFileName(title, hideExtension: AppSettingsStore.shared.data.list.hideFileExtensions)
}

// MARK: - Projekte

struct ProjectSettings: Codable {
    /// Neue Projekte sind standardmäßig „aktiv" (grün) – bisheriges
    /// Verhalten.
    var newProjectIsActive = true
    /// Ob die Automatik-Timererkennung (App-Wechsel/Leerlauf) bei neuen
    /// Projekten von Anfang an eingeschaltet ist.
    var newProjectTimerAutomatic = false
    /// Ob das transfer.it-Upload-Panel bei neuen Projekten offen startet.
    var newProjectTransferPanelOpen = false
    /// Ob beim Anlegen eines Projekts das gewählte Premiere-Template in
    /// den neuen Ordner kopiert wird. Ausgeschaltet entsteht ein leerer
    /// Ordner – sinnvoll, wenn man meist mit einer eigenen Projektdatei
    /// arbeitet.
    var copyTemplateOnCreate = true
    /// Ob ein neu angelegtes Projekt direkt geöffnet wird.
    var openNewProjectImmediately = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        newProjectIsActive = c.appValue(.newProjectIsActive, true)
        newProjectTimerAutomatic = c.appValue(.newProjectTimerAutomatic, false)
        newProjectTransferPanelOpen = c.appValue(.newProjectTransferPanelOpen, false)
        copyTemplateOnCreate = c.appValue(.copyTemplateOnCreate, true)
        openNewProjectImmediately = c.appValue(.openNewProjectImmediately, true)
    }
}

// MARK: - Projekt-Timer

/// NEU: Eine einzelne beobachtete App für die Automatik-Erkennung
/// (siehe `AppActivityMonitor`). War vorher eine fest im Quelltext
/// stehende Liste von Bundle-IDs – jetzt frei pflegbar, weil Adobe seine
/// Bundle-IDs zwischen Versionen ändert und man dann bisher auf ein
/// Code-Update warten musste.
struct WatchedApp: Codable, Identifiable, Hashable {
    var id: UUID
    /// Bundle-Identifier, z.B. "com.adobe.PremierePro".
    var bundleID: String
    /// Anzeigename, nur für die Einstellungen.
    var name: String
    var isEnabled: Bool

    init(id: UUID = UUID(), bundleID: String, name: String, isEnabled: Bool = true) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.isEnabled = isEnabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.appValue(.id, UUID())
        bundleID = c.appValue(.bundleID, "")
        name = c.appValue(.name, "")
        isEnabled = c.appValue(.isEnabled, true)
    }

    /// Die Werkseinstellung: genau die vier Apps, die vorher fest im Code
    /// standen.
    static let defaults: [WatchedApp] = [
        WatchedApp(bundleID: "com.adobe.PremierePro", name: "Premiere Pro"),
        WatchedApp(bundleID: "com.adobe.AfterEffects", name: "After Effects"),
        WatchedApp(bundleID: "com.adobe.Photoshop", name: "Photoshop"),
        WatchedApp(bundleID: "company.thebrowser.Browser", name: "Arc")
    ]
}

struct TimerSettings: Codable {
    /// Hauptschalter für die gesamte Automatik (App-Wechsel + Leerlauf).
    /// Die pro Projekt gesetzten Schalter bleiben davon unberührt – dieser
    /// hier ist die globale Notbremse.
    var automaticTimersEnabled = true
    var watchedApps: [WatchedApp] = WatchedApp.defaults
    /// Ab dieser Leerlaufzeit wird ein laufender Timer automatisch
    /// pausiert (Minuten). `0` schaltet die Leerlauf-Erkennung ab – dann wird
    /// nur noch bei einem Programmwechsel pausiert.
    ///
    /// ⚠️ Die Regel gilt AUCH, wenn ein beobachtetes Programm (Premiere Pro …)
    /// weiterhin im Vordergrund ist: Wer 20 Minuten einem Render zusieht, ohne
    /// Maus oder Tastatur anzufassen, zählt diese Zeit nicht als Arbeit mit.
    /// Wer das anders will, stellt hier 0 ein.
    var idlePauseMinutes = 5
    /// NEU (Wunsch 2026-10-02): Karenzzeit, bevor der Wechsel auf ein NICHT
    /// beobachtetes Programm den Timer tatsächlich pausiert (Sekunden).
    ///
    /// ⚠️ WOFÜR: Ein Blick in den Finder, eine kurze Nachricht, ein Griff zum
    /// Browser – jedes Mal entstand bisher eine eigene Sitzung (Pause, dann
    /// wieder Start), und die Zeiterfassung zerfiel in lauter Bruchstücke.
    /// Mit der Karenz läuft der Timer weiter, wenn man innerhalb dieser Zeit
    /// zurückkommt; kommt ein anderes beobachtetes Programm dazwischen, läuft
    /// dieselbe Sitzung sogar ganz ohne Unterbrechung weiter.
    ///
    /// `0` schaltet das ab und pausiert wieder sofort.
    var pauseGraceSeconds = 20
    /// Abstand zwischen zwei Leerlaufprüfungen (Sekunden).
    var idleCheckSeconds = 30
    /// Beim Beenden der App alle noch laufenden Timer pausieren, damit
    /// kein Set entsteht, das über den Programmstart hinaus „weiterläuft".
    var pauseRunningTimersOnQuit = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automaticTimersEnabled = c.appValue(.automaticTimersEnabled, true)
        watchedApps = c.appValue(.watchedApps, WatchedApp.defaults)
        idlePauseMinutes = c.appValue(.idlePauseMinutes, 5)
        pauseGraceSeconds = c.appValue(.pauseGraceSeconds, 20)
        idleCheckSeconds = c.appValue(.idleCheckSeconds, 30)
        pauseRunningTimersOnQuit = c.appValue(.pauseRunningTimersOnQuit, true)

        // ⚠️ KEIN Aufräumen der Liste mehr (2026-10-03): Zwischendurch stand
        // hier ein Filter, der einen Eintrag für das EIGENE Programm beim Laden
        // entfernt hat. Eine Einstellung, die sich selbst löscht, ist aber
        // grundsätzlich eine schlechte Idee – sie widerspricht dem Nutzer
        // kommentarlos. Nötig ist das auch nicht mehr, weil die Rolle des
        // eigenen Programms inzwischen in `AppActivityMonitor` geregelt ist:
        // Es startet nie einen Timer, hält einen laufenden aber am Laufen
        // (`startsTimer(_:)` / `keepsTimerRunning(_:)`). Ein Listeneintrag dafür
        // ist damit wirkungslos – und genau das steht in den Einstellungen.
    }
}

// MARK: - Rechnungen (Voreinstellungen für NEUE Rechnungen)

struct InvoiceDefaultSettings: Codable {
    /// Zahlungsziel in Tagen, das im Rechnungs-Editor vorbelegt ist.
    var dueInDays = 14
    /// Der Hinweis unter der Tabelle („… enthält keine Umsatzsteuer …").
    /// Abschaltbar, weil er nur für Kleinunternehmer gilt.
    var useVatNote = true
    var vatNote = "Der Rechnungsbetrag enthält keine Umsatzsteuer, da die Leistung von einer Privatperson erbracht wurde."
    /// Freitext, der bei neuen Rechnungen im Feld „Hinweise" steht.
    var notes = ""
    /// Zusätzliches Präfix vor der Jahreszahl, z.B. „RE-" → „RE-2026-003".
    var numberPrefix = ""
    /// Anzahl der Ziffern der laufenden Nummer (003 = 3).
    var numberDigits = 3
    /// Trennzeichen zwischen Jahr und laufender Nummer.
    var numberSeparator = "-"
    /// Vorausgewählte Zahlungsmethode im Rechnungs-Editor.
    var defaultPaymentMethodID: UUID?
    /// Ob das Feld „Leistungsdatum" im Rechnungs-Editor angezeigt wird.
    var showServiceDateField = true
    /// NEU: Ob ein neues Rechnungsformular die Empfängeradresse des Kunden
    /// automatisch aus seiner zuletzt geschriebenen Rechnung übernimmt.
    ///
    /// Bisheriges Verhalten (an): Beim Öffnen stehen Straße, PLZ und Ort
    /// bereits drin – man tippt nur, was sich geändert hat. Wer für denselben
    /// Kunden regelmäßig an unterschiedliche Empfänger schreibt, kann das
    /// abschalten und startet dann jedes Mal mit leeren Adressfeldern.
    var prefillRecipientFromLastInvoice = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dueInDays = c.appValue(.dueInDays, 14)
        useVatNote = c.appValue(.useVatNote, true)
        vatNote = c.appValue(.vatNote, "Der Rechnungsbetrag enthält keine Umsatzsteuer, da die Leistung von einer Privatperson erbracht wurde.")
        notes = c.appValue(.notes, "")
        numberPrefix = c.appValue(.numberPrefix, "")
        numberDigits = c.appValue(.numberDigits, 3)
        numberSeparator = c.appValue(.numberSeparator, "-")
        defaultPaymentMethodID = try? c.decodeIfPresent(UUID.self, forKey: .defaultPaymentMethodID)
        showServiceDateField = c.appValue(.showServiceDateField, true)
        prefillRecipientFromLastInvoice = c.appValue(.prefillRecipientFromLastInvoice, true)
    }
}

// MARK: - Geldeintragungen

struct MoneySettings: Codable {
    /// Währung, mit der ein neuer Fiverr-Eintrag startet.
    var fiverrDefaultCurrency: MoneyCurrency = .usDollar
    /// Währung, mit der ein neuer Bargeld-Eintrag startet.
    var cashDefaultCurrency: MoneyCurrency = .euro
    /// Quelle, die im Formular vorausgewählt ist.
    var defaultSource: MoneySource = .cash
    /// Die Vorschauzeile unter dem Betragsfeld: Sie zeigt noch einmal, mit
    /// welchem Wert und in welcher Währung der Betrag verbucht wird – bei
    /// zwei getrennt geführten Währungen die wichtigste Kontrolle vor dem
    /// Speichern. Wer sich sicher ist, kann sie ausblenden.
    var showAmountPreview = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiverrDefaultCurrency = c.appValue(.fiverrDefaultCurrency, .usDollar)
        cashDefaultCurrency = c.appValue(.cashDefaultCurrency, .euro)
        defaultSource = c.appValue(.defaultSource, .cash)
        showAmountPreview = c.appValue(.showAmountPreview, true)
    }

    /// NEU: Die Startwährung für eine Quelle – bisher stand diese Zuordnung
    /// fest im `MoneySource`-Typ (`defaultCurrency`) und war damit nicht
    /// einstellbar. Sie bleibt hier bewusst als eigene Funktion stehen,
    /// damit `MoneyEntryFormView` beim Umschalten der Quelle dieselbe Regel
    /// anwenden kann wie beim Öffnen.
    static func initialCurrency(for source: MoneySource) -> MoneyCurrency {
        let settings = AppSettingsStore.shared.data.money
        switch source {
        case .fiverr: return settings.fiverrDefaultCurrency
        case .cash: return settings.cashDefaultCurrency
        }
    }
}

// MARK: - Bibliothek

/// NEU: Spiegel von `LibraryTab` als persistierbarer Wert. `LibraryTab`
/// selbst ist bewusst nicht `Codable` (es lebt als reiner
/// Laufzeit-Umschalter in `ContentView`) – diese kleine Kopie hier hält
/// das gespeicherte Format davon unabhängig.
enum SettingsLibraryTab: String, Codable, CaseIterable, Identifiable {
    case music, soundEffects, media

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .music: return "Musik"
        case .soundEffects: return "Soundeffekte"
        case .media: return "Medien"
        }
    }

    var libraryTab: LibraryTab {
        switch self {
        case .music: return .music
        case .soundEffects: return .soundEffects
        case .media: return .media
        }
    }
}

struct LibrarySettings: Codable {
    var defaultTab: SettingsLibraryTab = .music
    /// Lautstärke, mit der ein Track startet (0…1).
    var playbackVolume = 0.85
    /// Doppelklick auf eine Zeile/eine Kachel startet die Wiedergabe.
    var autoPlayOnDoubleClick = true
    /// Kleinste Kachelbreite im Medien-Raster; die Spaltenzahl ergibt sich
    /// daraus automatisch aus der Fensterbreite.
    var tileMinWidth = 200.0
    var tileMaxWidth = 320.0
    /// Wellenform in den Musik-/Soundeffekt-Zeilen. Ausschalten spart bei
    /// sehr vielen Tracks spürbar Rechenzeit beim Scrollen.
    var showWaveforms = true
    /// Dateien, die bereits IM Medienordner liegen, beim Import
    /// überspringen (statt eine Kopie mit UUID-Präfix anzulegen).
    var skipDuplicatesOnImport = true
    /// Rückmeldung nach einem Import („3 Dateien hinzugefügt, 1
    /// übersprungen").
    var showImportSummary = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultTab = c.appValue(.defaultTab, .music)
        playbackVolume = c.appValue(.playbackVolume, 0.85)
        autoPlayOnDoubleClick = c.appValue(.autoPlayOnDoubleClick, true)
        tileMinWidth = c.appValue(.tileMinWidth, 200.0)
        tileMaxWidth = c.appValue(.tileMaxWidth, 320.0)
        showWaveforms = c.appValue(.showWaveforms, true)
        skipDuplicatesOnImport = c.appValue(.skipDuplicatesOnImport, true)
        showImportSummary = c.appValue(.showImportSummary, true)
    }
}

// MARK: - Pinnwand

struct PinboardDefaultSettings: Codable {
    /// Stil, mit dem ein NEUER Pinnwand-Text startet. Bisher übernahm ein
    /// neuer Text immer den zuletzt in dieser Sitzung eingestellten Stil –
    /// nach einem Neustart war das weg. Hier lässt sich ein dauerhafter
    /// Startwert festlegen.
    var textSize = 24.0
    var textColor: PinboardTextColor = .black
    var textHasDropShadow = false
    /// Schriftfamilie des Text-Werkzeugs (`nil` = App-Standardschrift).
    var textFontFamily: String?
    /// NEU: Ob ein neuer Text den zuletzt in dieser Sitzung eingestellten
    /// Stil übernimmt (bisheriges Verhalten). Ausgeschaltet startet jeder
    /// neue Text immer mit den Werten oben – vorhersehbarer, wenn man
    /// bewusst mit einem festen Stil arbeitet.
    var newTextAdoptsLastUsedStyle = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        textSize = c.appValue(.textSize, 24.0)
        textColor = c.appValue(.textColor, .black)
        textHasDropShadow = c.appValue(.textHasDropShadow, false)
        textFontFamily = try? c.decodeIfPresent(String.self, forKey: .textFontFamily)
        newTextAdoptsLastUsedStyle = c.appValue(.newTextAdoptsLastUsedStyle, true)
    }
}

// MARK: - Alltagsversüßer

/// NEU: Die Einstellungen von „Kritz, dem Kritzelgeist“.
///
/// Der DeepSeek-Token steht bewusst NICHT hier: Er liegt im
/// macOS-Schlüsselbund (siehe `DeepSeekDelightService`). In dieser Datei
/// landen nur die Entscheidungen, die man auch in der Oberfläche sieht –
/// Häufigkeit, Ton, Typen, Budget und die Schalter für Ton und Fotos.
struct DelightSettings: Codable {
    /// Hauptschalter. Ausgeschaltet passiert gar nichts – auch keine
    /// lokalen Einblendungen.
    var isEnabled = true
    var frequency: DelightFrequency = .normal
    var tone: DelightTone = .pun

    /// Nachtruhe. Zwischen diesen Stunden zeigt Kritz nichts, auch wenn
    /// der Zeitplan gerade feuern würde.
    var quietHoursEnabled = true
    var quietFromHour = 22
    var quietToHour = 8

    /// Beim ersten Start des Tages nach ein paar Sekunden kurz Hallo
    /// sagen. Der einzige Auftritt, der nicht auf den regulären Zufall
    /// wartet.
    var greetOnLaunch = true

    /// Erlaubt das Herunterladen frei lizenzierter Fotos für Memes.
    /// Abschalten spart Netzwerk – die Memes werden dann lokal
    /// illustriert.
    var downloadPhotos = true
    /// Kuratiert (sicher) oder thematisch (Openverse). Standard ist die
    /// sichere Variante – siehe `DelightPhotoSource`.
    var photoSource: DelightPhotoSource = .curated

    /// Leiser Begrüßungston und automatische Melodien. Standardmäßig AUS:
    /// Eine App, die ungefragt Geräusche macht, ist schnell wieder
    /// abgeschaltet.
    var playSounds = false

    /// Monatslimit in Cent. Aus Gründen des Versprechens nie über 5.
    var budgetCents = 5

    /// Abgeschaltete Typen. Bewusst die AUSSCHLÜSSE und nicht die
    /// Auswahl: Kommt später ein neuer Versüßer-Typ dazu, ist er damit
    /// automatisch aktiv, statt bei allen Bestandsnutzern unsichtbar zu
    /// bleiben.
    var disabledKinds: [DelightKind] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = c.appValue(.isEnabled, true)
        frequency = c.appValue(.frequency, .normal)
        tone = c.appValue(.tone, .pun)
        quietHoursEnabled = c.appValue(.quietHoursEnabled, true)
        quietFromHour = min(23, max(0, c.appValue(.quietFromHour, 22)))
        quietToHour = min(23, max(0, c.appValue(.quietToHour, 8)))
        greetOnLaunch = c.appValue(.greetOnLaunch, true)
        downloadPhotos = c.appValue(.downloadPhotos, true)
        photoSource = c.appValue(.photoSource, .curated)
        playSounds = c.appValue(.playSounds, false)
        budgetCents = min(DelightBudgetStore.hardCapCents, max(1, c.appValue(.budgetCents, 5)))
        // Als [String] lesen statt als [DelightKind], damit ein später
        // entfernter oder umbenannter Typ nicht die ganze Einstellung
        // ungültig macht.
        if let raw = try? c.decodeIfPresent([String].self, forKey: .disabledKinds) {
            disabledKinds = raw.compactMap(DelightKind.init(rawValue:))
        } else {
            disabledKinds = []
        }
    }

    /// Ist es gerade Nachtruhe? `quietFromHour == quietToHour` wird als
    /// „keine Ruhezeit“ interpretiert – sonst wäre ein versehentlich
    /// gleicher Wert ein stiller Dauerausschalter.
    func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        guard quietHoursEnabled, quietFromHour != quietToHour else { return false }
        let hour = calendar.component(.hour, from: date)
        if quietFromHour < quietToHour {
            return hour >= quietFromHour && hour < quietToHour
        }
        return hour >= quietFromHour || hour < quietToHour
    }

    var enabledKindCount: Int {
        DelightKind.allCases.filter { !disabledKinds.contains($0) }.count
    }
}

// MARK: - Dateien & Ordner

struct FileSettings: Codable {
    /// Beobachtet den Overall Folder per FSEvents und übernimmt Dateien,
    /// die von außen (z.B. durch einen Export aus Premiere Pro) dort
    /// auftauchen. Ausschalten spart einen dauerhaft laufenden
    /// Dateisystem-Watcher – Dateien erscheinen dann erst nach einem
    /// manuellen Neuladen.
    var watchOverallFolder = true
    /// Versteckte Dateien (beginnend mit „.") ignorieren – bisheriges
    /// Verhalten.
    var ignoreHiddenFiles = true
    /// Nach dem Anlegen eines Projekts dessen Ordner im Finder zeigen.
    var revealNewProjectInFinder = false
    /// Nach dem Export eines ZIP-Archivs den Zielordner im Finder zeigen.
    /// Standardmäßig AUS: Der Finder würde dabei in den Vordergrund treten
    /// und den Arbeitsfluss unterbrechen – das will man selten ungefragt.
    var revealZipInFinder = false
    /// NEU: Verhalten beim Hinzufügen einer Datei, deren Name im
    /// Projektordner bereits vergeben ist.
    ///
    /// `false` (Standard) = die vorhandene Datei wird ERSETZT (bisheriges
    /// Verhalten), `true` = es entsteht eine zweite Datei mit „ (2)“ im
    /// Namen, wie es der Finder bei einer Namenskollision tut.
    ///
    /// Warum das eine echte Verbesserung ist: Das Ersetzen ist von außen
    /// nicht zu erkennen – legt man versehentlich eine gleichnamige Datei ab,
    /// ist die vorige Fassung stillschweigend weg. Wer viel mit Fassungen
    /// arbeitet („_final“), will stattdessen beide behalten.
    var keepBothOnNameClash = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watchOverallFolder = c.appValue(.watchOverallFolder, true)
        ignoreHiddenFiles = c.appValue(.ignoreHiddenFiles, true)
        revealNewProjectInFinder = c.appValue(.revealNewProjectInFinder, false)
        revealZipInFinder = c.appValue(.revealZipInFinder, false)
        keepBothOnNameClash = c.appValue(.keepBothOnNameClash, false)
    }
}

struct DatabaseSettings: Codable {
    /// Beim Beenden automatisch eine Sicherung in
    /// `CartauxDatabase/Backups/` anlegen. Kostet beim Beenden einen
    /// Sekundenbruchteil (die Datenbank ist reines JSON ohne Dateiinhalte)
    /// und ist der einfachste Schutz gegen einen versehentlichen Import
    /// oder ein kaputtes Datenbank-Verzeichnis.
    var autoBackupOnQuit = true
    /// Wie viele automatische Sicherungen aufbewahrt werden. Ältere werden
    /// beim Anlegen einer neuen Sicherung gelöscht.
    var autoBackupKeepCount = 10
    /// Ob „Exportieren…" auch die Bibliothek (Musik/Soundeffekte/Medien)
    /// mitschreibt. Ausgeschaltet enthält die Datei nur Kunden/Projekte –
    /// sinnvoll, wenn man die Bibliothek bewusst getrennt hält.
    var includeLibraryInExport = true
    /// Zeitpunkt der letzten automatischen Sicherung (nur zur Anzeige).
    var lastAutoBackupDate: Date?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoBackupOnQuit = c.appValue(.autoBackupOnQuit, true)
        autoBackupKeepCount = c.appValue(.autoBackupKeepCount, 10)
        includeLibraryInExport = c.appValue(.includeLibraryInExport, true)
        lastAutoBackupDate = try? c.decodeIfPresent(Date.self, forKey: .lastAutoBackupDate)
    }
}

// MARK: - Erweitert

struct AdvancedSettings: Codable {
    /// Wie lange nach der letzten Änderung gewartet wird, bevor die
    /// Datenbank geschrieben wird. Kurz = Änderungen sind bei einem
    /// Programmabsturz sicherer, lang = weniger Schreibzugriffe (relevant
    /// bei sehr vielen Kunden/Projekten).
    var autosaveDelayMilliseconds = 500
    /// Nachfrage, bevor ein Datenbank-Import die aktuellen Daten
    /// unwiderruflich ersetzt.
    var confirmDatabaseImport = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autosaveDelayMilliseconds = c.appValue(.autosaveDelayMilliseconds, 500)
        confirmDatabaseImport = c.appValue(.confirmDatabaseImport, true)
    }
}

// MARK: - Dekodier-Helfer

/// NEU: Kürzt die manuellen `init(from:)`-Rümpfe oben erheblich ab.
///
/// Ohne diesen Helfer stünde in jedem der 14 Teil-Structs für jede
/// Einstellung dieselbe Zeile
/// `feld = (try? c.decodeIfPresent(T.self, forKey: .feld)) ?? default`
/// – rund 70-mal derselbe Fehler-Randfall. Hier steht er genau einmal.
///
/// `try?` statt `try`: Ein einzelner unlesbarer Wert (z.B. eine von Hand
/// verbogene JSON-Datei) soll NUR diese eine Einstellung auf den Default
/// setzen, nicht das komplette Dekodieren abbrechen lassen. Das ist der
/// entscheidende Unterschied zu einem globalen `try?` in
/// `AppSettingsStore.load()` – das würde bei einem einzigen Fehler ALLE
/// Einstellungen verwerfen.
private extension KeyedDecodingContainer {
    func appValue<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - Rückmeldung

/// NEU (Einstellungen-Ausbau): Der Signalton bei fehlgeschlagenen Aktionen
/// (siehe `GeneralSettings.beepOnError`).
///
/// WARUM ALS EIGENER AUFRUF STATT DIREKT `NSSound.beep()`: Der Ton ist an
/// inzwischen acht Stellen im Programm der einzige Hinweis darauf, dass
/// etwas nicht geklappt hat (Datei verschwunden, ZIP beschädigt, Verschieben
/// nicht möglich). Genau solche Töne empfinden viele als störend – sie
/// lassen sich hier abschalten, ohne dass an acht Stellen einzeln geprüft
/// werden muss. Die Sichtbarkeit der Fehlermeldung selbst bleibt davon
/// unberührt: Abgeschaltet wird ausschließlich der Ton.
enum AppFeedback {
    static func errorBeep() {
        guard AppSettingsStore.shared.data.general.beepOnError else { return }
        NSSound.beep()
    }

    /// NEU (2026-10-02): Der Klang beim Löschen – der, den macOS beim Ablegen
    /// in den Papierkorb spielt.
    ///
    /// ⚠️ WARUM DIE DATEI UND NICHT `NSSound(named:)`: Die Finder-Klänge liegen
    /// NICHT in `/System/Library/Sounds` (das sind die 14 Alarmtöne wie „Pop"
    /// oder „Funk"), sondern in den SystemSounds des CoreAudio-Frameworks.
    /// Der Alarmsound klingt anders – und der Nutzer wollte genau diesen
    /// Papierkorb-Klang. Gesucht wird in beiden bekannten Ablagen (die Pfade
    /// haben sich mit macOS 26 verschoben), zur Not bleibt „Funk".
    ///
    /// ⚠️ GEDROSSELT (0,8 s): Das Löschen von 30 markierten Dateien läuft als 30
    /// einzelne `trashing`-Aufrufe – ohne Drosselung gäbe es 30 Töne
    /// hintereinander, also ein Rattern statt eines Signaltons. Der Klang
    /// bestätigt die AKTION, nicht jede einzelne Datei. Die 0,8 s liegen
    /// bewusst unter der Laufzeit des Klangs (gemessen 2,19 s): Ein
    /// `NSSound.play()` auf einem noch laufenden Ton setzt ihn neu an, und das
    /// würde bei jedem weiteren Löschen mitten in den Klang schneiden.
    static func deletionSound() {
        guard AppSettingsStore.shared.data.general.playDeletionSound else { return }

        let now = Date()
        guard now.timeIntervalSince(lastDeletionSoundAt) > 0.8 else { return }
        lastDeletionSoundAt = now

        prepareTrashSoundIfNeeded()
        trashSound?.play()
    }

    /// Wann zuletzt ein Lösch-Klang lief (siehe `deletionSound`).
    private static var lastDeletionSoundAt = Date.distantPast

    /// Der geladene Klang. `loaded == false` heißt noch nicht gesucht.
    /// ⚠️ Einmal geladen und behalten: Ein `NSSound(contentsOf:)` liest die
    /// Datei bei JEDEM Aufruf neu von der Platte – beim Löschen soll der Ton
    /// ohne Verzögerung kommen und nicht vom Dateisystem abhängen.
    private static var trashSound: NSSound?
    private static var hasLookedUpTrashSound = false

    /// Pfade des Papierkorb-Klangs, in der Reihenfolge, in der sie versucht
    /// werden. Der erste ist der auf macOS 26; der zweite die Ablage vorher.
    private static let trashSoundPaths = [
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/finder/move to trash.aif",
        "/System/Library/Components/CoreAudio.component/Contents/Resources/SystemSounds/finder/move to trash.aif"
    ]

    private static func lookUpTrashSound() -> NSSound? {
        for path in trashSoundPaths {
            if let sound = NSSound(contentsOfFile: path, byReference: true) {
                return sound
            }
        }
        // ⚠️ Notnagel: „Funk" ist einer der 14 Systemtöne und liegt in
        // `/System/Library/Sounds` – auf jedem Mac vorhanden. Er klingt nicht
        // wie der Papierkorb, aber ein falscher Ton ist besser als gar keine
        // Rückmeldung, wenn Apple die Pfade abermals verschiebt.
        return NSSound(named: "Funk")
    }

    private static func prepareTrashSoundIfNeeded() {
        guard !hasLookedUpTrashSound else { return }
        hasLookedUpTrashSound = true
        trashSound = lookUpTrashSound()
    }
}

// MARK: - Speicher

/// NEU: Lädt und speichert `AppSettingsData` als eine kleine JSON-Datei im
/// Datenbank-Ordner (siehe `AppStorageLocations`) – neben
/// `manifest.json` und `invoice_settings.json`.
///
/// Warum nicht `UserDefaults`: Siehe Kommentar bei `AppSettingsData`. Hier
/// kommt ein zweiter, praktischer Grund dazu: Der Datenbank-Export/Import
/// kann so später mühelos um die Einstellungen erweitert werden, und ein
/// Umzug auf einen anderen Mac ist ein simples Kopieren eines Ordners statt
/// eines Auslesens der plist im Sandbox-Container.
///
/// WARUM `@Observable`: Die Einstellungen wirken an vielen Stellen im
/// laufenden Betrieb (Thema, Akzentfarbe, Schriftgröße, Zeilendichte …).
/// Als beobachtbarer Wert genügt EINE Änderung an `data`, damit SwiftUI
/// alle betroffenen Ansichten neu zeichnet – ohne Beobachtbarkeit müsste
/// nach jeder Änderung die ganze App neu gestartet werden.
@Observable
final class AppSettingsStore {

    static let shared = AppSettingsStore()

    /// Der komplette Einstellungsstand. Jede Zuweisung – auch an ein
    /// einzelnes Feld tief in der Struktur, z.B.
    /// `store.data.appearance.theme = .dark` – läuft über dieses `didSet`
    /// und wird damit automatisch gespeichert. Genau deshalb ist ein
    /// Wert-Typ hier von Vorteil: Es gibt keinen Weg, eine Einstellung zu
    /// ändern, der die Speicherung umgeht.
    var data: AppSettingsData {
        didSet { scheduleSave() }
    }

    /// NEU: Die zuletzt geöffnete Auswahl (siehe `LastSelectionState`) –
    /// bewusst GETRENNT von `data`. Sie ist kein „Einstellungswert", den
    /// man in der Oberfläche sieht oder zurücksetzt, sondern reiner
    /// Sitzungszustand, der sich bei jedem Klick ändert. Läge sie in
    /// `data`, würde jeder Klick in der Kundenliste einen
    /// Speichervorgang der Einstellungsdatei auslösen.
    var lastSelection = LastSelectionState()

    private var saveTask: Task<Void, Never>?
    private var selectionSaveTask: Task<Void, Never>?

    private var fileURL: URL {
        AppStorageLocations.databaseRootURL.appendingPathComponent("app_settings.json")
    }

    private var selectionFileURL: URL {
        AppStorageLocations.databaseRootURL.appendingPathComponent("last_selection.json")
    }

    private init() {
        // Bewusst synchron im Initializer: Die Datei ist winzig (wenige
        // Kilobyte), und die Einstellungen werden schon beim allerersten
        // Aufbau der Oberfläche gebraucht (Thema, Schriftgröße, …). Ein
        // asynchrones Nachladen würde ein sichtbares Umspringen der
        // gesamten Oberfläche verursachen.
        data = Self.readSettings(from: AppStorageLocations.databaseRootURL.appendingPathComponent("app_settings.json"))
        lastSelection = Self.readSelection(from: AppStorageLocations.databaseRootURL.appendingPathComponent("last_selection.json"))
    }

    // MARK: Lesen

    private static func readSettings(from url: URL) -> AppSettingsData {
        guard let raw = try? Data(contentsOf: url) else { return AppSettingsData() }
        guard let decoded = try? JSONDecoder().decode(AppSettingsData.self, from: raw) else {
            // Nur wenn die Datei komplett unlesbar ist (z.B. abgeschnitten
            // geschrieben), greifen die Standardwerte. Die kaputte Datei
            // wird NICHT gelöscht oder überschrieben, solange der Nutzer
            // nichts ändert – siehe Warnung unten.
            print("⚠️ app_settings.json konnte nicht gelesen werden – es gelten die Standardeinstellungen. Datei: \(url.path)")
            return AppSettingsData()
        }
        return decoded
    }

    private static func readSelection(from url: URL) -> LastSelectionState {
        guard let raw = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LastSelectionState.self, from: raw) else {
            return LastSelectionState()
        }
        return decoded
    }

    private let backgroundWriter = BackgroundJSONWriter()

    // MARK: Schreiben

    /// NEU: Schreibt die Einstellungen erst kurze Zeit nach der letzten
    /// Änderung. Nötig, weil in der Oberfläche viele Änderungen in Folge
    /// entstehen können (z.B. das Ziehen eines Schiebereglers für die
    /// Schriftgröße erzeugt pro Frame einen neuen Wert) – ohne Verzögerung
    /// würde die Datei dutzendfach pro Sekunde geschrieben.
    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = data
        let url = fileURL
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            writeSnapshot(snapshot, to: url, wait: false, label: "Einstellungen")
        }
    }

    /// NEU: Analog zu `scheduleSave`, aber mit längerer Verzögerung – die
    /// Auswahl ändert sich bei jedem Klick, und sie ist im Gegensatz zu den
    /// Einstellungen verzichtbar (schlimmstenfalls steht nach einem
    /// Absturz die vorige Auswahl offen).
    func scheduleSelectionSave() {
        selectionSaveTask?.cancel()
        let snapshot = lastSelection
        let url = selectionFileURL
        selectionSaveTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            writeSnapshot(snapshot, to: url, wait: false, label: "letzte Auswahl")
        }
    }

    /// Records only the displayed pinboard/project, independently of whether
    /// restoring the last selection is enabled. Persisted across app launches.
    func recordNavigationVisit(clientID: UUID, projectID: UUID?) {
        lastSelection.recordNavigationVisit(clientID: clientID, projectID: projectID)
        scheduleSelectionSave()
    }

    /// NEU (Wunsch 2026-10-06): Merkt sich das zuletzt geöffnete Projekt für ⌥P
    /// (siehe `LastOpenedProjectRecord`).
    ///
    /// Läuft wie `recordClientVisit` über `scheduleSelectionSave()` und damit
    /// über dieselbe verzögerte Speicherung (1,5 s). Das genügt trotz der
    /// Anforderung „auch nach dem Schließen": Beim Beenden schreibt
    /// `flush()` beide Dateien sofort (siehe `AppDelegate`), ein im
    /// Verzögerungsfenster liegender Eintrag geht also nicht verloren.
    func recordLastOpenedProject(
        clientID: UUID,
        projectID: UUID,
        clientName: String,
        projectName: String
    ) {
        lastSelection.lastOpenedProject = LastOpenedProjectRecord(
            clientID: clientID,
            projectID: projectID,
            clientName: clientName,
            projectName: projectName,
            openedAt: Date())
        scheduleSelectionSave()
    }

    /// NEU: Erzwingt das sofortige Schreiben beider Dateien. Wird beim
    /// Beenden der App aufgerufen (siehe `AppDelegate`), damit eine
    /// Änderung, die kurz vor dem Beenden gemacht wurde, nicht im
    /// Verzögerungsfenster verloren geht – dasselbe Schutzprinzip wie
    /// `ProjectManager.flushPendingChangesBeforeQuit()`.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        selectionSaveTask?.cancel()
        selectionSaveTask = nil
        writeSnapshot(data, to: fileURL, wait: true, label: "Einstellungen")
        writeSnapshot(lastSelection, to: selectionFileURL, wait: true, label: "letzte Auswahl")
    }

    private func writeSnapshot<T: Encodable>(_ value: T, to url: URL, wait: Bool, label: String) {
        do {
            // These small UI-owned settings are encoded here; directory access
            // and atomic disk writes are serialized on the background queue.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let bytes = try encoder.encode(value)
            if wait { backgroundWriter.flush(bytes, to: url, label: label) }
            else { backgroundWriter.enqueue(bytes, to: url, label: label) }
        } catch {
            print("⚠️ Fehler beim Vorbereiten der \(label): \(error)")
        }
    }

    // MARK: Zurücksetzen

    /// NEU: Setzt ALLE Einstellungen dieses Fensters auf die
    /// Werkseinstellungen zurück. Betrifft ausdrücklich NUR die
    /// Einstellungen – Kunden, Projekte, Assets, Rechnungsstammdaten und
    /// die Bibliothek bleiben unberührt. Ausgelöst über den Knopf im
    /// Bereich „Erweitert", der zur Sicherheit nachfragt.
    func resetToDefaults() {
        data = AppSettingsData()
        flush()
    }

    // MARK: Bequeme Lesezugriffe

    /// Kurzschreibweisen für die Stellen im Programm, die nur einen
    /// einzelnen Wert brauchen. Ohne sie stünde überall
    /// `AppSettingsStore.shared.data.appearance.theme` – und bei einer
    /// späteren Umbenennung einer Kategorie müsste man jede dieser Stellen
    /// einzeln suchen.
    var general: GeneralSettings { data.general }
    var appearance: AppearanceSettings { data.appearance }
    var sidebar: SidebarSettings { data.sidebar }
    var list: ListSettings { data.list }
    var projects: ProjectSettings { data.projects }
    var timer: TimerSettings { data.timer }
    var invoiceDefaults: InvoiceDefaultSettings { data.invoices }
    var money: MoneySettings { data.money }
    var library: LibrarySettings { data.library }
    var pinboardDefaults: PinboardDefaultSettings { data.pinboard }
    var files: FileSettings { data.files }
    var database: DatabaseSettings { data.database }
    var advanced: AdvancedSettings { data.advanced }
    /// NEU (Alltagsversüßer): Die Einstellungen von Kritz.
    var delight: DelightSettings { data.delight }

    /// NEU: Die aktuell aktiven Bundle-IDs für die Timer-Automatik. Wird
    /// bei jedem App-Wechsel abgefragt (siehe `AppActivityMonitor`) –
    /// deshalb als `Set` vorgerechnet, damit dort nicht bei jedem
    /// Tastendruck eine Liste durchlaufen werden muss.
    var enabledWatchedBundleIDs: Set<String> {
        Set(data.timer.watchedApps.filter(\.isEnabled).map(\.bundleID))
    }

    /// NEU: Ob Animationen laufen dürfen. Fasst die beiden Schalter
    /// zusammen, damit die Aufrufstellen nicht jedes Mal beide prüfen
    /// müssen.
    var animationsEnabled: Bool { data.appearance.enableAnimations }
}
