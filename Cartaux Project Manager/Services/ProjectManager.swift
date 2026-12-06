import Foundation
import SwiftUI

/// BUGFIX (Teil 2 – Reconcile legt Dateien doppelt an): Der Duplikat-Check
/// beim Reconcile/beim Auto-Hinzufügen hat bisher nur die OBERSTE Ebene der
/// Assets eines Projekts betrachtet (`project.assets.filter { $0.type ==
/// .file }`). Ein Asset, das der Nutzer (rein virtuell, nur innerhalb der
/// App) in einen `.folder`-Asset einsortiert hat, liegt physisch trotzdem
/// weiterhin DIREKT im Projektordner – der virtuelle Ordner existiert nur
/// im Datenmodell, nicht auf der Platte. Reconcile hat solche Dateien daher
/// bei jedem Durchlauf fälschlich als "physisch vorhanden, aber im Modell
/// unbekannt" erkannt und erneut als (jetzt doppeltes) Top-Level-Asset
/// angelegt.
///
/// Diese Extension sammelt deshalb die `pathOrURL`-Werte ALLER
/// `.file`-Assets rekursiv über den GESAMTEN Baum (inkl. beliebig tief
/// verschachtelter virtueller Unterordner), damit der Abgleich mit dem
/// physischen Ordnerinhalt vollständig ist.
extension Array where Element == ProjectAsset {
    func allFilePathOrURLsRecursively() -> Set<String> {
        var result = Set<String>()
        for asset in self {
            if asset.type == .file {
                result.insert(asset.pathOrURL)
            }
            if asset.type == .folder, let children = asset.children {
                result.formUnion(children.allFilePathOrURLsRecursively())
            }
        }
        return result
    }

    /// NEU (Foto-Wurf-Feature, Phase 1 – Kandidaten auswählen): Sammelt
    /// rekursiv (auch aus virtuellen Unterordnern – physisch liegt ohnehin
    /// alles flach im Projektordner, siehe `allFilePathOrURLsRecursively`
    /// oben, exakt derselbe Grund) alle `.file`-Assets mit Bild- oder
    /// Video-Endung, für die `AssetThumbnailProvider`/`QLThumbnailGenerator`
    /// sinnvoll ein Vorschaubild erzeugen können.
    func allMediaAssetsRecursively() -> [ProjectAsset] {
        var result: [ProjectAsset] = []
        for asset in self {
            if asset.type == .file {
                let ext = (asset.pathOrURL as NSString).pathExtension.lowercased()
                if ProjectManager.tossAnimationMediaExtensions.contains(ext) {
                    result.append(asset)
                }
            }
            if asset.type == .folder, let children = asset.children {
                result.append(contentsOf: children.allMediaAssetsRecursively())
            }
        }
        return result
    }
}

@Observable
class ProjectManager {
    /// NEU (Foto-Wurf-Feature, Phase 1): Exakt dieselbe Endungsliste wie
    /// `AssetRowView.iconName(for:)` (dort als "photo"/"film" gruppiert) –
    /// bewusst hier zentral als `static let` definiert, statt sie ein
    /// zweites Mal in `allMediaAssetsRecursively()` (siehe oben) hart zu
    /// kodieren, damit beide Stellen nicht unabhängig voneinander gepflegt
    /// werden müssen.
    static let tossAnimationMediaExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "gif", // Bild
        "mp4", "mov", "m4v" // Video
    ]

    /// NEU (Foto-Wurf-Feature, Phase 1 – Kandidaten auswählen): Liefert die
    /// Auswahl an Bild-/Video-Assets, die als Foto-Stapel auf den Tisch
    /// geworfen werden – aus dem GESAMTEN Asset-Baum von `project` (inkl.
    /// virtueller Unterordner, siehe `allMediaAssetsRecursively()`). Reine
    /// Werte-Funktion ohne Seiteneffekte – verändert weder `clients` noch
    /// löst sie einen Speichervorgang aus.
    ///
    /// GEÄNDERT (Startup-Preload, 2026-09-29): Die Auswahl ist jetzt
    /// DETERMINISTISCH – der „Zufall“ hängt am Seed (Projekt-ID) statt an
    /// `SystemRandomNumberGenerator`. Vorher wurde bei jedem Öffnen eines
    /// Projekts neu gewürfelt.
    ///
    /// WARUM DAS NÖTIG IST: `StartupPreloader` lädt die Thumbnails der
    /// Foto-Kacheln schon während der Start-Animation vor – das kann er nur,
    /// wenn er EXAKT dieselben Dateien bestimmen kann, die später auch
    /// geworfen werden. Mit einem echten Zufallsgenerator wäre jede Vorarbeit
    /// ein Treffer ins Leere gewesen (und die Thumbnails sind mit
    /// Abstand der teuerste Teil: pro Kachel läuft eine QuickLook-Anfrage
    /// bzw. ein `AVAssetImageGenerator`-Standbild).
    ///
    /// Nebeneffekt (gewollt): Ein Projekt zeigt jetzt bei jedem Öffnen
    /// DIESELBEN Fotos – Unterschiedliche Projekte zeigen weiterhin
    /// unterschiedliche Stapel. Wer wieder echten Zufall will: hier wieder
    /// `SystemRandomNumberGenerator` einsetzen und `StartupPreloader` das
    /// Vorladen der Foto-Kacheln überspringen lassen.
    ///
    /// Randfall: Hat das Projekt weniger passende Dateien als gewürfelt,
    /// werden einfach alle genommen (leere Menge eingeschlossen) – kein
    /// Sonderfall nötig, die Wurf-Animation startet dann mit weniger bzw.
    /// gar keinen Kacheln.
    static func tossAnimationAssets(for project: Project) -> [ProjectAsset] {
        let candidates = project.assets.allMediaAssetsRecursively()
        var generator = TossRandomGenerator(seed: tossAnimationSeed(for: project.id))
        let count = Int.random(in: 5...8, using: &generator)
        guard candidates.count > count else { return candidates.shuffled(using: &generator) }
        return Array(candidates.shuffled(using: &generator).prefix(count))
    }

    /// Seed für `tossAnimationAssets(for:)` – ein FNV-1a-Hash über die 16
    /// Bytes der Projekt-ID (dasselbe Verfahren wie
    /// `ProjectDatabaseStore.fingerprint(_:)`). Beliebig, aber stabil: Die
    /// ID ist pro Projekt konstant, der Stapel damit auch.
    private static func tossAnimationSeed(for projectID: UUID) -> UInt64 {
        withUnsafeBytes(of: projectID.uuid) { bytes in
            bytes.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
    }

    /// Kleiner, deterministischer Zufallsgenerator (SplitMix64) für die
    /// Foto-Auswahl des Wurf-Stapels (siehe `tossAnimationAssets(for:)`).
    ///
    /// Bewusst KEIN `SystemRandomNumberGenerator`: Die Auswahl muss bei
    /// gleichem Seed reproduzierbar sein, sonst könnte `StartupPreloader`
    /// die Thumbnails nicht vorladen. Die Qualität reicht für eine
    /// Deko-Auswahl vollkommen aus.
    private struct TossRandomGenerator: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    let globalSearch = GlobalSearchStore()
    private(set) var dataRevision: UInt64 = 0

    var clients: [Client] = [] {
        didSet {
            dataRevision &+= 1
            globalSearch.invalidate()
            // BUGFIX: Vorher wurde HIER bei jeder Zuweisung an `clients` –
            // auch der allerersten, in `init()` beim Laden von der Platte –
            // sofort ein (debounced) Speichervorgang ausgelöst. Schlug das
            // Laden fehl oder lieferte aus irgendeinem Grund eine leere
            // Liste zurück (z.B. weil `ProjectDatabaseStore` das Manifest
            // nicht fand), wurde dieser leere Zustand nach 0,5s klaglos
            // persistiert und damit DAUERHAFT festgeschrieben – die
            // eigentlichen, unangetasteten Daten auf der Platte waren dann
            // effektiv "verloren", obwohl sie physisch noch existierten.
            // `isLoading` unterdrückt genau diesen einen, allerersten
            // Save-Trigger beim Start; jede spätere, echte Nutzeränderung
            // läuft weiterhin normal über `scheduleDebouncedSave()`.
            guard !isLoading else { return }

            // NEU (⌘Z/⌘⇧Z, 2026-10-02): HIER wird jede Änderung an Kunden,
            // Projekten, Assets, Rechnungen, Geldeinträgen, Pinnwand,
            // Stammassets und Timern für „rückgängig" festgehalten – siehe
            // `UndoService` für die Begründung, warum das an der Datenablage
            // passiert und nicht in jeder einzelnen Schreibmethode.
            //
            // ⚠️ `oldValue` ist der Zustand VOR dieser Änderung – genau der,
            // den ⌘Z wiederherstellt.
            //
            // ⚠️ DER VERGLEICH FILTERT LEERE SCHRITTE: Manche Schreibwege
            // setzen einen Wert, der schon so ist. Ohne diese Prüfung
            // entstünde ein Schritt, bei dem ⌘Z sichtbar nichts tut.
            let updated = clients
            UndoService.shared.recordModelChange(
                before: oldValue,
                after: updated,
                summary: { Self.changeSummary(from: oldValue, to: updated) },
                restore: { [weak self] snapshot in self?.clients = snapshot }
            )
            scheduleDebouncedSave()
            // NEU (2026-09-30): Jede Änderung an Kunden/Projekten kann die
            // Menge der AKTIVEN Projekte verändern – und die hängt an den
            // Favoriten der Finder-Seitenleiste. Der Abgleich wird deshalb
            // hier nachgezogen und nicht an jeder der vielen Schreibstellen
            // einzeln (dort wäre er unweigerlich irgendwann vergessen
            // worden).
            scheduleFinderSidebarSync()
        }
    }

    // Siehe Kommentar im `didSet` von `clients` oben. Startet `true`,
    // damit die initiale Zuweisung in `init()` keinen Save auslöst, und
    // wird am Ende von `init()` einmalig auf `false` gesetzt.
    private var isLoading = true
    
    // NEU: Persistenz-Layer, siehe ProjectDatabaseStore.swift für die
    // ausführliche Begründung. Kurzfassung: Statt EINER großen JSON-Datei,
    // die bei JEDER Änderung komplett neu geschrieben wurde, gibt es jetzt
    // pro Kunde eine eigene, kleine Datei; Schreibvorgänge sind debounced
    // und laufen im Hintergrund, damit die App auch bei sehr vielen
    // Kunden/Projekten/Assets nicht ins Stocken gerät.
    private let store = ProjectDatabaseStore()
    
    // Debounce: Mehrere schnelle Änderungen (z.B. beim Umsortieren per
    // Drag, oder eine Kette von Einzel-Edits) lösen zusammen nur EINEN
    // Schreibvorgang aus, statt jede für sich einzeln.
    private var pendingSaveTask: Task<Void, Never>?
    
    // NEU: App-weiter Standard-Pinnwand-Hintergrund (siehe FileSystemService,
    // Abschnitt "Globaler Standard-Pinnwand-Hintergrund"). BEWUSST NICHT
    // Teil von `clients`/ProjectDatabaseStore – das ist eine App-Einstellung,
    // kein Kunden-Datum (analog zu BookmarkService.overallFolderURL), lebt
    // rein als Datei in Application Support und wird synchron (nicht
    // debounced) geschrieben, da Änderungen selten/explizit sind. Als
    // @Observable-Property gehalten, damit bereits offene Pinnwände beim
    // Setzen/Entfernen sofort automatisch neu rendern (siehe ClientPinboardView).
    var defaultPinboardBackgroundFileName: String?

    // NEU (ZIP-Feature): Laufende Pack-/Entpack-Vorgänge, keyed nach der
    // ID des betroffenen Assets (siehe `ZipOperation` in
    // ProjectManager_zip.swift). Rein zur Laufzeit gehalten, bewusst NICHT
    // persistiert – analog zu `folderWatcher` unten: nach einem Neustart
    // gibt es ohnehin keine laufenden Vorgänge mehr. Als @Observable-
    // Property gehalten, damit der Ladebalken in `AssetItemView` bei jedem
    // Fortschritts-Update automatisch neu rendert (siehe
    // `updateZipOperationProgress`).
    var zipOperations: [UUID: ZipOperation] = [:]

    // NEU (ZIP-Feature): IDs von Vorgängen, die der Nutzer während des
    // Packens/Entpackens abgebrochen hat (siehe `cancelZipOperation`). Wird
    // vom jeweiligen Hintergrund-Task über die `isCancelled`-Closure
    // gepollt (siehe `createZipArchive`/`extractZipArchive` in
    // FileSystemService_zip.swift) und beim Beenden des Vorgangs (Erfolg,
    // Fehler ODER Abbruch) wieder entfernt, siehe `finishZipOperation`.
    var cancelledZipOperations: Set<UUID> = []

    /// NEU (Wunsch: aussagekräftige Warnung statt bloßem Fehlerton):
    /// Letzter ZIP-Fehler, den die Oberfläche als Warnung anzeigen soll.
    /// `nil` = keine Warnung. Wird von `ProjectManager+zip.swift` gesetzt,
    /// sobald ein Pack-/Entpackvorgang fehlschlägt, und von der UI nach dem
    /// Bestätigen wieder auf `nil` gesetzt (siehe `ProjectDetailView`).
    /// Früher gab es hier nur einen `NSSound.beep()` – der Nutzer erfuhr
    /// dadurch nicht, ob die Datei beschädigt, verschlüsselt oder schlicht
    /// in einem nicht unterstützten Format vorliegt.
    var zipErrorMessage: String?

    // NEU: Der zuletzt manuell eingestellte Pinnwand-Text-Stil (Schriftart,
    // -größe, Schatten, Farbe) – rein zur Laufzeit im Speicher gehalten
    // (bewusst NICHT Teil von `Pinboard`/`clients`, ähnlich wie
    // `defaultPinboardBackgroundFileName` oben: das ist keine Kunden-
    // spezifische Eigenschaft, sondern eine Arbeits-Voreinstellung für die
    // aktuelle App-Sitzung). Wird bei jeder Stil-Änderung an IRGENDEINEM
    // Text aktualisiert (siehe `setPinboardTextFont` u.a. unten) und beim
    // Anlegen eines neuen Texts als Vorgabe übernommen (siehe
    // `addPinboardText`), damit man nicht nach jedem neuen Text wieder von
    // vorn formatieren muss.
    private var lastUsedPinboardTextStyle = PinboardTextStyle()

    // NEU: Rechnungssteller-Stammdaten, gespeicherte Zahlungsmethoden und
    // Rechnungsnummern-Zähler (siehe InvoiceSettings.swift). App-weite
    // Einstellung, KEIN Kunden-Datum – analog zu
    // `defaultPinboardBackgroundFileName`/`BookmarkService`: selten
    // geändert, synchron (nicht debounced) über `InvoiceSettingsStore`
    // gespeichert, bewusst NICHT Teil von `clients`/ProjectDatabaseStore.
    private var invoiceSettings: InvoiceSettingsFile = InvoiceSettingsStore.shared.load()

    var invoiceIssuerProfile: InvoiceIssuerProfile {
        get { invoiceSettings.issuerProfile }
        set {
            invoiceSettings.issuerProfile = newValue
            InvoiceSettingsStore.shared.save(invoiceSettings)
        }
    }

    var savedPaymentMethods: [SavedPaymentMethod] {
        invoiceSettings.savedPaymentMethods
    }

    // NEU (Adressbuch-Feature): analog zu `savedPaymentMethods` oben.
    var savedAddresses: [SavedAddress] {
        invoiceSettings.savedAddresses
    }
    
    // NEU (Teil 1 – Automatisches Erkennen von Finder-Änderungen): siehe
    // ProjectFolderWatcher.swift. Rein zur Laufzeit gehalten, bewusst
    // NICHT persistiert – wird bei jedem App-Start bzw. nach Ändern des
    // Overall Folders in den Einstellungen neu aufgesetzt.
    private var folderWatcher: ProjectFolderWatcher?

    // NEU (Teil 2 – Ladebalken/Platzhalter während ein Export reinläuft):
    // siehe PendingExportTracker.swift. Ebenfalls rein zur Laufzeit
    // gehalten – ein Pending-Zustand ist per Definition unfertig und darf
    // beim Beenden/Neustarten der App verloren gehen (siehe Doku-Kommentar
    // bei `PendingAssetPlaceholder`).
    private let pendingExportTracker = PendingExportTracker()

    /// NEU (Teil 2): Dateien, die aktuell physisch im Projektordner
    /// liegen, aber noch wachsen. `ProjectDetailView` filtert diese Liste
    /// auf das jeweils offene Projekt und rendert sie zusätzlich zu den
    /// echten Assets als `PendingAssetTileView`. Bewusst `private(set)` –
    /// Mutationen laufen ausschließlich über die Tracker-Callbacks unten,
    /// damit Platzhalter-Liste und `pendingExportTracker` nie
    /// auseinanderlaufen können.
    private(set) var pendingExports: [PendingAssetPlaceholder] = []

    /// NEU (Performance, 2026-10-11): Die LIVE MITLAUFENDE Dateigröße je
    /// Platzhalter (Schlüssel = `PendingAssetPlaceholder.id`), bewusst
    /// GETRENNT von `pendingExports`.
    ///
    /// ⚠️ WARUM GETRENNT – gemessen und nachgewiesen: `pendingExports` wird
    /// im `body` von `ProjectDetailView` gelesen (über
    /// `pendingExportPlaceholders` → `assetFlowEntries` → `assetFlow`), weil
    /// die Platzhalter zusammen mit den echten Assets in Zeilen gepackt
    /// werden. Stand die wachsende Größe IM Platzhalter, änderte JEDE
    /// Fortschrittsmeldung des `PendingExportTracker` (alle **0,25 s**) das
    /// Array – und damit wurde jedes Mal die KOMPLETTE Projektansicht neu
    /// aufgebaut (alle Zeilen, alle Kacheln), viermal pro Sekunde, solange
    /// ein Export lief.
    ///
    /// Hier hängt dagegen nur noch die eine kleine Kachel, die diese Zahl
    /// tatsächlich anzeigt (`PendingAssetTileView`): Sie liest diese Ablage
    /// und ist damit die einzige Ansicht, die bei einem Fortschrittsschritt
    /// neu gezeichnet wird. Der AUFBAU der Liste (welche Exporte laufen)
    /// bleibt stabil – das ist der Unterschied zwischen einer Zahl, die sich
    /// ändert, und einer Liste, die sich ändert.
    private(set) var pendingExportBytes: [UUID: Int64] = [:]

    /// NEU (asynchroner App-Start): `true`, sobald `loadInitialData()`
    /// vollständig durchgelaufen ist – also Kunden geladen, migriert und
    /// alle Hintergrunddienste (Watcher/Reconcile) gestartet sind.
    /// Gegenstück zu `AudioPlaybackService.isAudioEngineReady`: Das graue
    /// Start-Overlay (siehe `AppStartupOverlayView`) bleibt sichtbar, bis
    /// BEIDE Flags `true` sind. Start `false` – die App ist erst
    /// bedienbar, wenn tatsächlich Daten da sind.
    var isDataReady: Bool = false
    var startupErrorMessage: String?

    /// GEÄNDERT (asynchroner App-Start): Dieser Initializer macht jetzt
    /// bewusst NICHTS mehr außer den billigen Standard-Zustand zu setzen.
    ///
    /// Grund: `@State private var projectManager = ProjectManager()` in
    /// `CartauxProjectManagerApp` läuft SYNCHRON, bevor SwiftUI überhaupt
    /// die erste Scene baut – alles, was hier drinstand (Bookmarks
    /// auflösen, Manifest + eine JSON-Datei pro Kunde lesen und
    /// dekodieren, Migration, Reconcile des Stammasset-Baums), hat damit
    /// das Erscheinen des FENSTERS selbst verzögert. Das graue
    /// Start-Overlay konnte in dieser Zeit noch gar nicht existieren, es
    /// überdeckte bisher nur den anschließenden Audio-Warmup.
    ///
    /// Die komplette bisherige Init-Arbeit steckt jetzt in
    /// `loadInitialData()` unten, die von `AppStartupOverlayView.task`
    /// aufgerufen wird – das Fenster (samt Overlay) erscheint dadurch
    /// sofort, das Laden passiert sichtbar dahinter.
    ///
    /// WICHTIG: `isLoading` bleibt bis zum Ende von `loadInitialData()`
    /// `true` (siehe `clients.didSet`), damit der leere Startzustand
    /// niemals versehentlich als "der Nutzer hat keine Kunden" persistiert
    /// wird.
    init(assetImportRoot: (() -> URL?)? = nil) {
        self.assetImportRoot = assetImportRoot ?? { BookmarkService.shared.overallFolderURL }
    }

    /// NEU (asynchroner App-Start): Alles, was früher im Initializer
    /// stand. Muss GENAU EINMAL pro App-Start aufgerufen werden (siehe
    /// `AppStartupOverlayView`); ein zweiter Aufruf ist dank des Guards
    /// unten ein No-Op.
    ///
    /// `@MainActor`, weil `clients` und alle Folgeaufrufe zum
    /// `@Observable`-Zustand gehören – nur das reine Lesen/Dekodieren von
    /// der Platte läuft im Hintergrund (siehe `loadClientsFromDisk()`),
    /// damit der Fortschritts-Spinner des Overlays währenddessen nicht
    /// einfriert.
    @MainActor
    func loadInitialData() async {
        guard !isDataReady else { return }

        startupErrorMessage = nil
        let decodedClients: [Client]
        do {
            decodedClients = try await Self.loadClientsFromDisk()
        } catch {
            startupErrorMessage = "Die Projektdaten konnten nicht geladen werden. \(error.localizedDescription)"
            return
        }
        // Another window may have completed the same load while awaiting.
        guard !isDataReady else { return }
        self.clients = decodedClients
        self.defaultPinboardBackgroundFileName = FileSystemService.shared.currentDefaultPinboardBackgroundFileName()
        // Ab hier ist das initiale Laden abgeschlossen – jede weitere
        // Zuweisung an `clients` (z.B. durch Nutzeraktionen oder
        // `importDatabase`) löst wieder ganz normal einen Save aus.
        isLoading = false
        // NEU (Stammdateien-Feature, Abschnitt 3.5 des Feature-Plans):
        // Einmaliger Reconciliation-Pass für den Stammasset-Baum – schützt
        // gegen Edge-Cases wie selektiven Reimport eines Backups oder
        // manuell bearbeitete JSON-Dateien (verwaiste Referenzen auf
        // inzwischen nicht mehr existierende Projekte/Assets). Bewusst
        // NACH `isLoading = false`, damit eine tatsächliche Bereinigung
        // auch normal (debounced) gespeichert wird.
        reconcileMasterAssetReferences()
        // NEU (Teil 2): Callbacks VOR dem Start des Watchers verdrahten –
        // sonst könnte theoretisch schon das allererste FSEvent
        // (`beginTrackingIfNeeded` -> `pendingExportTracker.track`) auf
        // noch nicht gesetzte Closures treffen.
        configurePendingExportTracker()
        // NEU (Teil 1): Beobachtung startet zusammen mit der App, falls
        // bereits ein Overall Folder konfiguriert ist. No-Op, falls noch
        // keiner gewählt wurde (z.B. beim allerersten Start) – siehe
        // `restartFolderWatcher()`, das nach der Ersteinrichtung in
        // SettingsView aufgerufen wird.
        startFolderWatcherIfNeeded()
        // NEU (Teil 2): Holt Exports nach, die komplett gestartet UND
        // beendet wurden, während die App (bzw. deren Watcher) nicht
        // lief – siehe Doku-Kommentar bei `reconcileAllProjectFolders`.
        reconcileAllProjectFolders()

        isDataReady = true
    }

    /// NEU (asynchroner App-Start): Der teure, rein lesende Teil des
    /// Startvorgangs – ausgelagert auf einen Hintergrund-Thread.
    ///
    /// Enthält bewusst AUCH den ersten Zugriff auf `BookmarkService.shared`:
    /// Dessen `private init` löst beim allerersten Zugriff drei
    /// Security-Scoped-Bookmarks auf (`URL(resolvingBookmarkData:)`), was
    /// je nach Ordner spürbar dauern kann. Bisher passierte das implizit
    /// beim ersten Zugriff irgendwo im UI – also mitten im Aufbau des
    /// Fensters. Hier wird es bewusst vorgezogen, damit es garantiert im
    /// Hintergrund und hinter dem Start-Overlay passiert.
    ///
    /// `withCheckedContinuation` + `DispatchQueue.global` statt
    /// `Task.detached` – dasselbe Muster wie überall sonst in dieser Datei
    /// (siehe `reconcileAllProjectFolders`), damit die Datei nicht zwei
    /// unterschiedliche Nebenläufigkeits-Konventionen mischt.
    private static func loadClientsFromDisk() async throws -> [Client] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = BookmarkService.shared.overallFolderURL
                do {
                    var decodedClients = try ProjectDatabaseStore.loadAllSynchronously()
                    migrateMissingProjectDates(in: &decodedClients)
                    // NEU (Wunsch 2026-10-03): Jeder Programmstart beginnt mit
                    // AUSGESCHALTETER Automatik – bei ALLEN Projekten.
                    disableAllTimerAutomations(in: &decodedClients)
                    // NEU (2026-10-03): Gespeicherte Symbol-Pfade, die auf eine
                    // nicht mehr existierende Stelle zeigen, auf den heutigen Ort
                    // umbiegen – siehe die ausführliche Begründung dort.
                    repairClientIconPaths(in: &decodedClients)
                    continuation.resume(returning: decodedClients)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// NEU (Wunsch 2026-10-03): Beim Start des Programms ist bei ALLEN
    /// Projekten die Timer-Automatik ausgeschaltet.
    ///
    /// ⚠️ WARUM: „Automatik" heißt, dass der Timer von selbst anfängt, sobald
    /// ein beobachtetes Programm (Premiere Pro, Arc, …) im Vordergrund ist.
    /// Ob das für ein Projekt gelten soll, entscheidet man am Anfang einer
    /// Arbeitssitzung – es soll sich NICHT stillschweigend über Programmstarts
    /// hinweg fortsetzen. Genau das war die Ursache der Verwirrung „der Timer
    /// spinnt / startet von allein": Ein einmal gesetztes Häkchen wirkte
    /// tagelang weiter, und beim nächsten Start lief ein Timer an, ohne dass
    /// noch jemand wusste, warum.
    ///
    /// Eingeschaltet wird die Automatik jetzt bewusst und sichtbar:
    ///  * im Projekt über den Timer (Rechtsklick → „Automatik aktivieren"),
    ///  * oder zusammen mit dem Arbeitsablauf per DOPPELKLICK auf ein Projekt
    ///    in der Liste (siehe `ProjectListView.startProjectWorkflow`).
    /// Beides gilt dann für die laufende Sitzung.
    ///
    /// ⚠️ Bewusst HIER (im rein lesenden Hintergrund-Ladeschritt, VOR der
    /// Zuweisung an `clients`) und nicht als eigener Schreibvorgang danach:
    /// So ist es Teil des einen Ladevorgangs – kein zweiter Speichervorgang,
    /// und kein Eintrag im Rückgängig-Stapel (ein „alles wieder einschalten"
    /// wäre ein Schritt, den niemand angefordert hat; während des Ladens
    /// verhindert `isLoading` ohnehin jeden Auto-Save, siehe `clients.didSet`).
    private static func disableAllTimerAutomations(in clients: inout [Client]) {
        for clientIndex in clients.indices {
     

            for projectIndex in clients[clientIndex].projects.indices {
                clients[clientIndex].projects[projectIndex].timerAutomaticEnabled = false
            }
        }
    }

    /// NEU (2026-10-03): Repariert gespeicherte Pfade zu Kundensymbolen, die
    /// ins Leere zeigen.
    ///
    /// ⚠️ DER FALL (gemeldet als „die Kundensymbole sind alle weg, und die
    /// Kunden mit Bild werden schmaler dargestellt"): `Client.iconPath` ist ein
    /// ABSOLUTER Pfad – und die Symbole wurden noch in der Sandbox geschrieben,
    /// also nach
    /// `~/Library/Containers/Laise-Moat.Cartaux-Project-Manager/Data/Library/…`.
    /// Seit dem Verlassen der Sandbox (2026-09-30) liegen sie in
    /// `~/Library/Application Support/ClientIcons/`, wohin der Datenumzug sie
    /// kopiert hat. Die 7 gespeicherten Pfade zeigten weiter in den Container,
    /// dort liegt die Datei nicht mehr (gemessen an der echten Datenbank: genau
    /// 7 Einträge, alle im Feld `iconPath`).
    ///
    /// Zusätzlich war das einer der Auslöser der macOS-Nachfragen „möchte auf
    /// Daten von anderen Programmen zugreifen": Der alte Container gilt jetzt
    /// als Daten eines ANDEREN Programms (siehe `AppActivityMonitor`-Umfeld).
    ///
    /// Warum hier und nicht in der Ansicht: Der Pfad ist MODEL-Daten – er muss
    /// einmal geradegerückt werden, nicht bei jedem Zeichnen erneut geprüft.
    /// Die Regel ist bewusst allgemein gehalten („Datei nicht da ⇒ am heutigen
    /// Ort nachsehen") und heilt damit auch jeden anderen veralteten Pfad:
    ///  * Datei existiert → Pfad bleibt.
    ///  * Datei fehlt, aber das gleichnamige Symbol am heutigen Ort existiert →
    ///    Pfad wird auf den heutigen Ort umgeschrieben.
    ///  * beides fehlt → `nil` (die Ansicht zeigt dann den Anfangsbuchstaben,
    ///    siehe `ClientIconView.fallbackLetter`).
    private static func repairClientIconPaths(in clients: inout [Client]) {
        guard let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = appSupport.appendingPathComponent("ClientIcons", isDirectory: true)
        let fileManager = FileManager.default

        for index in clients.indices {
            guard let stored = clients[index].iconPath, !stored.isEmpty else { continue }
            if fileManager.fileExists(atPath: stored) { continue }

            // Das Symbol einer Kunden-ID heißt immer <id>.png (siehe
            // `FileSystemService.saveClientIcon`) – der Dateiname allein reicht
            // also, um den heutigen Ort zu finden.
            let canonical = folder.appendingPathComponent("\(clients[index].id.uuidString).png")
            clients[index].iconPath = fileManager.fileExists(atPath: canonical.path) ? canonical.path : nil
        }
    }

    // MARK: - Automatisches Erkennen von Finder-Änderungen (Teil 1)

    /// Startet die Beobachtung des aktuell in den Einstellungen
    /// hinterlegten Overall Folders. No-Op, falls bereits eine Beobachtung
    /// läuft ODER kein Overall Folder konfiguriert ist.
    /// NEU (2026-09-30): Wie lange nach der letzten Änderung gewartet wird,
    /// bevor die Finder-Favoriten nachgezogen werden. Kurz, aber lang genug,
    /// dass ein Umbenennen (das pro getipptem Zeichen eine Änderung auslöst)
    /// nicht bei jedem Buchstaben eine Dateisystem-Abfrage im Finder
    /// auslöst.
    @ObservationIgnored private var pendingFinderSidebarSync: Task<Void, Never>?
    @ObservationIgnored private var requestedFinderFolders: [URL]?

    private func scheduleFinderSidebarSync(delay: Duration = .seconds(1.5), force: Bool = false) {
        let folders = FinderSidebarPlan.folders(in: clients, root: BookmarkService.shared.overallFolderURL)
        guard force || folders != requestedFinderFolders else { return }
        requestedFinderFolders = folders
        pendingFinderSidebarSync?.cancel()
        pendingFinderSidebarSync = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                // Disk/network-volume checks used to block the UI after every
                // model edit. Only path changes require this background work.
                let existing = try await FinderSidebarPlan.existingFolders(folders)
                try Task.checkCancellation()
                guard let self, self.requestedFinderFolders == folders else { return }
                let result = FinderSidebarService.shared.sync(with: existing)
                if case let .failed(reason) = result {
                    self.requestedFinderFolders = nil
                    print("FinderSidebarService: Abgleich fehlgeschlagen – \(reason)")
                } else if existing.count != folders.count {
                    // Retry missing folders on a later edit (e.g. after a drive reconnects).
                    self.requestedFinderFolders = nil
                }
            } catch { /* superseded request */ }
        }
    }

    func syncFinderSidebarFavorites() {
        scheduleFinderSidebarSync(delay: .zero, force: true)
    }

    func startFolderWatcherIfNeeded() {
        // GEÄNDERT (Einstellungen-Ausbau): Die Überwachung ist abschaltbar
        // (siehe `FileSettings.watchOverallFolder`). Sie hält dauerhaft einen
        // FSEvents-Stream offen; wer ihn nicht braucht, kann ihn hier
        // stilllegen. Die Erkennung von Dateien, die während einer
        // geschlossenen App dort abgelegt wurden, läuft unabhängig davon
        // weiterhin beim Start (siehe `reconcileAllProjectFolders`).
        guard AppSettingsStore.shared.data.files.watchOverallFolder else {
            folderWatcher?.stop()
            folderWatcher = nil
            return
        }
        guard folderWatcher == nil, let overallURL = BookmarkService.shared.overallFolderURL else { return }
        let watcher = ProjectFolderWatcher()
        // GEÄNDERT (Teil 2): Vorher wurde hier direkt `handleExternalFileAppeared`
        // aufgerufen (Datei sofort als fertiges Asset übernommen). Jetzt
        // startet eine neu aufgetauchte Datei erstmal nur einen
        // Pending-Platzhalter – `finalizePendingExport` unten ruft
        // `handleExternalFileAppeared` dann auf, SOBALD die Größe stabil
        // geblieben ist.
        watcher.onFileAppeared = { [weak self] clientFolderName, projectFolderName, fileName in
            self?.beginTrackingIfNeeded(clientFolderName: clientFolderName, projectFolderName: projectFolderName, fileName: fileName)
        }
        watcher.start(rootURL: overallURL)
        folderWatcher = watcher
    }

    /// Beendet eine eventuell laufende Beobachtung und startet sie mit dem
    /// (ggf. neuen) Overall Folder neu. Wird von `SettingsView` direkt
    /// nach `BookmarkService.shared.saveOverallFolder(url:)` aufgerufen,
    /// damit ein Wechsel des Overall Folders ohne App-Neustart wirksam
    /// wird.
    func restartFolderWatcher() {
        folderWatcher?.stop()
        folderWatcher = nil
        startFolderWatcherIfNeeded()
        // NEU (Teil 2): Ein Ordnerwechsel macht alte Platzhalter (sie
        // zeigen auf Pfade unterhalb des VORHERIGEN Overall Folders)
        // ungültig; der neue Ordner wird stattdessen frisch reconciled.
        pendingExports.removeAll()
        pendingExportBytes.removeAll()
        reconcileAllProjectFolders()
    }

    /// Wird vom `ProjectFolderWatcher` aufgerufen, sobald eine neue Datei
    /// direkt in einem Projektordner auftaucht (z.B. per Finder-Drag oder
    /// als fertiger Export aus einem NLE). Bildet dieselbe Dedup-Regel ab
    /// wie `addFileAsset`/`insertExternalAssets` (Vergleich über
    /// `pathOrURL`, nur oberste Ebene – Assets in Unterordnern werden
    /// hier bewusst nicht durchsucht) und hängt das neue Asset ans Ende
    /// der Liste an.
    ///
    /// GEÄNDERT (Teil 2): Wird jetzt NICHT mehr direkt vom Watcher
    /// aufgerufen, sondern erst von `finalizePendingExport`, NACHDEM
    /// `pendingExportTracker` die Datei als fertig erkannt hat (siehe
    /// `beginTrackingIfNeeded`). Die eigentliche Logik ist unverändert
    /// gegenüber Teil 1.
    ///
    /// IMMER auf dem Main Thread aufgerufen, daher hier keine eigene
    /// Thread-Synchronisation nötig. Die Datei liegt zu diesem Zeitpunkt
    /// bereits physisch im Projektordner – anders als bei
    /// `insertExternalAssets` wird hier NICHTS mehr kopiert.
    private func handleExternalFileAppeared(clientFolderName: String, projectFolderName: String, fileName: String) {
        guard let clientIndex = clients.firstIndex(where: { $0.name == clientFolderName }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.name == projectFolderName }) else {
            return
        }

        // BUGFIX: War vorher `existingAssets.contains(where: { $0.pathOrURL
        // == fileName })` – hat nur die oberste Ebene geprüft und Dateien,
        // die (rein virtuell) in einem `.folder`-Asset stecken, fälschlich
        // als "unbekannt" durchgelassen -> Duplikat. Siehe
        // `allFilePathOrURLsRecursively()` oben.
        let existingAssets = clients[clientIndex].projects[projectIndex].assets
        guard !existingAssets.allFilePathOrURLsRecursively().contains(fileName) else { return }

        // ⚠️ `pathOrURL` bleibt NUR DER DATEINAME – das ist die Projekt-Konvention
        // (die Datei liegt direkt im Projektordner), und der Ordnerabgleich
        // vergleicht `allFilePathOrURLsRecursively()` mit den Dateinamen im
        // Ordner. Wer hier einen absoluten Pfad einträgt, bricht diesen
        // Vergleich und erzeugt beim nächsten Abgleich ein Duplikat.
        let newAsset = ProjectAsset(title: fileName, type: .file, pathOrURL: fileName)

        // ⚠️ OHNE AUFZEICHNUNG (2026-10-02): Das ist ein automatischer Import,
        // keine Entscheidung des Nutzers – ein ⌘Z soll ihn nicht zurücknehmen
        // und dabei die Wiederholen-Kette des Nutzers verwerfen. Bewusst HIER
        // und nicht mehr um den ganzen (langen) Ordnerabgleich herum: siehe
        // `reconcileFolder`.
        UndoService.shared.withoutRecording {
            clients[clientIndex].projects[projectIndex].assets.append(newAsset)
        }
    }

    // MARK: - Ladebalken/Platzhalter während ein Export reinläuft (Teil 2)

    /// Verdrahtet `pendingExportTracker` einmalig mit den drei Methoden
    /// unten, die `pendingExports` synchron zu den Tracker-Ereignissen
    /// halten.
    private func configurePendingExportTracker() {
        pendingExportTracker.onProgressUpdate = { [weak self] url, sizeBytes in
            self?.updatePendingPlaceholderSize(url: url, sizeBytes: sizeBytes)
        }
        pendingExportTracker.onFinalized = { [weak self] url in
            self?.finalizePendingExport(url: url)
        }
        pendingExportTracker.onCancelled = { [weak self] url in
            self?.cancelPendingExport(url: url)
        }
    }

    /// Legt bei Bedarf einen neuen Pending-Platzhalter an und startet
    /// dessen Größen-Beobachtung. Wird sowohl vom laufenden
    /// `ProjectFolderWatcher` (frisch aufgetauchte Datei) als auch von
    /// `reconcileFolder` (App-Start / Öffnen eines Projekts, Datei wuchs
    /// beim Stabilitäts-Check noch) aufgerufen.
    private func beginTrackingIfNeeded(clientFolderName: String, projectFolderName: String, fileName: String) {
        guard let clientIndex = clients.firstIndex(where: { $0.name == clientFolderName }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.name == projectFolderName }),
              let overallURL = BookmarkService.shared.overallFolderURL else {
            return
        }

        // Bereits als fertiges Asset bekannt (z.B. Race mit einem
        // parallel laufenden internen Kopiervorgang, siehe
        // `insertExternalAssets`) -> nichts zu tun, kein Platzhalter nötig.
        // BUGFIX: Auch hier jetzt rekursiv über den gesamten Asset-Baum
        // prüfen statt nur die oberste Ebene – siehe
        // `allFilePathOrURLsRecursively()` oben und `handleExternalFileAppeared`.
        let existingAssets = clients[clientIndex].projects[projectIndex].assets
        guard !existingAssets.allFilePathOrURLsRecursively().contains(fileName) else { return }

        let fileURL = overallURL
            .appendingPathComponent(clientFolderName, isDirectory: true)
            .appendingPathComponent(projectFolderName, isDirectory: true)
            .appendingPathComponent(fileName)

        // Bereits als Pending-Platzhalter bekannt (z.B. doppeltes FSEvent
        // für dieselbe Datei) -> nichts zu tun.
        guard !pendingExports.contains(where: { $0.url == fileURL }) else { return }

        pendingExports.append(PendingAssetPlaceholder(
            url: fileURL,
            clientFolderName: clientFolderName,
            projectFolderName: projectFolderName,
            fileName: fileName
        ))
        pendingExportTracker.track(url: fileURL)
    }

    /// Aktualisiert die live mitlaufende Größe eines bestehenden
    /// Platzhalters (siehe `PendingExportTracker.onProgressUpdate`).
    ///
    /// GEÄNDERT (Performance, 2026-10-11): Schreibt in die SEPARATE Ablage
    /// `pendingExportBytes` statt in den Platzhalter selbst – siehe die
    /// ausführliche Begründung dort. Ein Fortschrittsschritt kostet damit nur
    /// noch die Neuzeichnung der kleinen Platzhalter-Kachel statt der ganzen
    /// Projektansicht.
    private func updatePendingPlaceholderSize(url: URL, sizeBytes: Int64) {
        guard let placeholder = pendingExports.first(where: { $0.url == url }) else { return }
        pendingExportBytes[placeholder.id] = sizeBytes
    }

    /// Export gilt laut `pendingExportTracker` als fertig geschrieben:
    /// Platzhalter entfernen und die Datei ganz regulär über
    /// `handleExternalFileAppeared` als echtes Asset übernehmen.
    private func finalizePendingExport(url: URL) {
        guard let index = pendingExports.firstIndex(where: { $0.url == url }) else { return }
        let placeholder = pendingExports.remove(at: index)
        // Die gemessene Größe hat mit dem Platzhalter nichts mehr zu tun
        // (siehe `pendingExportBytes`) – sonst wüchse das Wörterbuch bei
        // jedem Export weiter.
        pendingExportBytes[placeholder.id] = nil
        handleExternalFileAppeared(
            clientFolderName: placeholder.clientFolderName,
            projectFolderName: placeholder.projectFolderName,
            fileName: placeholder.fileName
        )
    }

    /// Die beobachtete Datei ist zwischenzeitlich verschwunden (Export
    /// abgebrochen, Datei verschoben/gelöscht) -> Platzhalter kommentarlos
    /// verwerfen, OHNE ein Asset anzulegen.
    private func cancelPendingExport(url: URL) {
        for placeholder in pendingExports where placeholder.url == url {
            pendingExportBytes[placeholder.id] = nil
        }
        pendingExports.removeAll { $0.url == url }
    }

    /// NEU (Teil 2): Wird einmalig beim App-Start (siehe `init()`) sowie
    /// nach jedem Wechsel des Overall Folders (`restartFolderWatcher`)
    /// aufgerufen. Geht JEDEN bekannten Projektordner durch und behandelt
    /// jede physisch vorhandene, aber im Modell noch unbekannte Datei
    /// genauso, wie es der laufende `ProjectFolderWatcher` normalerweise
    /// selbst tun würde – nötig, weil FSEvents nur Änderungen AB dem
    /// Start der Beobachtung meldet (`kFSEventStreamEventIdSinceNow`):
    /// Ein Export, der komplett gestartet UND beendet wurde, während die
    /// App nicht lief, würde sonst nie gemeldet.
    ///
    /// Das eigentliche Auflisten der Projektordner läuft in einem
    /// Hintergrund-Task, da es bei sehr vielen Kunden/Projekten spürbar
    /// dauern kann; alle Modell-Änderungen selbst laufen aber (über
    /// `beginTrackingIfNeeded`/`handleExternalFileAppeared`) synchron auf
    /// dem Main Thread, genau wie beim laufenden Watcher.
    private func reconcileAllProjectFolders() {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return }

        // Value-Typ-Snapshot: sicher an den Hintergrund-Task zu übergeben,
        // ohne `clients` selbst von einem Hintergrund-Thread aus zu lesen.
        // BUGFIX: War vorher `Set(project.assets.filter { $0.type == .file
        // }.map { $0.pathOrURL })` – hat nur die oberste Ebene der Assets
        // erfasst. Dateien, die (rein virtuell) in einem `.folder`-Asset
        // einsortiert sind, liegen physisch trotzdem direkt im
        // Projektordner und wurden dadurch bei JEDEM Reconcile fälschlich
        // erneut als "neu" erkannt -> Duplikat. Jetzt rekursiv über den
        // gesamten Asset-Baum (siehe `allFilePathOrURLsRecursively()`).
        let projectsToCheck: [(client: String, project: String, knownFileNames: Set<String>)] = clients.flatMap { client in
            client.projects.map { project in
                (client.name, project.name, project.assets.allFilePathOrURLsRecursively())
            }
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            for entry in projectsToCheck {
                self?.reconcileFolder(
                    overallURL: overallURL,
                    clientFolderName: entry.client,
                    projectFolderName: entry.project,
                    knownFileNames: entry.knownFileNames
                )
            }
        }
    }

    /// NEU (Teil 2): Leichtgewichtige Variante von
    /// `reconcileAllProjectFolders()` für GENAU EIN Projekt – wird von
    /// `ProjectDetailView.onAppear` aufgerufen. Fängt den Fall ab, dass
    /// ein Export für dieses Projekt erst NACH dem letzten vollständigen
    /// Reconcile, aber vor dem jetzigen Öffnen fertig wurde und aus
    /// irgendeinem Grund kein FSEvent dafür ankam (z.B. kurz nach dem
    /// Aufwachen aus dem Ruhezustand).
    func reconcileProjectFolder(client: Client, project: Project) {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return }
        // BUGFIX: siehe Kommentar in `reconcileAllProjectFolders` – jetzt
        // ebenfalls rekursiv über den gesamten Asset-Baum statt nur die
        // oberste Ebene.
        let knownFileNames = project.assets.allFilePathOrURLsRecursively()
        let clientFolderName = client.name
        let projectFolderName = project.name

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.reconcileFolder(
                overallURL: overallURL,
                clientFolderName: clientFolderName,
                projectFolderName: projectFolderName,
                knownFileNames: knownFileNames
            )
        }
    }

    /// Prüft EINEN Projektordner auf physisch vorhandene, aber im Modell
    /// unbekannte Dateien. Läuft auf einem Hintergrund-Thread (siehe
    /// Aufrufer `reconcileAllProjectFolders`/`reconcileProjectFolder`).
    ///
    /// Für jede unbekannte Datei: kurzer Stabilitäts-Check (zwei
    /// Größen-Snapshots im Abstand von 300ms) statt sofortiger Übernahme
    /// – genau JETZT könnte noch ein Export laufen, der die Datei bereits
    /// angelegt, aber noch nicht fertig geschrieben hat. Ist die Größe
    /// dabei stabil, wird die Datei direkt als fertiges Asset übernommen;
    /// wächst sie noch, startet ein ganz normaler Pending-Platzhalter,
    /// dessen weiteres Schicksal danach wieder `pendingExportTracker`
    /// übernimmt.
    private func reconcileFolder(overallURL: URL, clientFolderName: String, projectFolderName: String, knownFileNames: Set<String>) {
        // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Hier stand der GANZE Abgleich in
        // `UndoService.withoutRecording { … }`.
        //
        // Das war ein ernster Fehler: `withoutRecording` setzt einen EINZIGEN
        // Schalter im `UndoService` – und dieser Abgleich läuft im Hintergrund
        // und dauert (pro unbekannter Datei ein Stabilitäts-Check von 0,3 s,
        // über ALLE Projekte). In dieser ganzen Zeit wurden nicht nur die
        // eigenen automatischen Importe nicht aufgezeichnet, sondern JEDE
        // Nutzeraktion auf dem Hauptthread – gelöschte Assets, verschobene
        // Dateien, alles. Ein danach gedrücktes ⌘Z holte dann einen Schritt, der
        // nichts mehr zu tun hatte: Der Hinweis sagte „rückgängig gemacht",
        // passiert ist nichts.
        //
        // Jetzt wird nur noch der eine Schreibvorgang unterdrückt, um den es
        // eigentlich geht – siehe `handleExternalFileAppeared`. Der Abgleich
        // selbst darf dafür beliebig lange laufen.
        performReconcile(overallURL: overallURL, clientFolderName: clientFolderName, projectFolderName: projectFolderName, knownFileNames: knownFileNames)
    }

    private func performReconcile(overallURL: URL, clientFolderName: String, projectFolderName: String, knownFileNames: Set<String>) {
        let folderURL = overallURL
            .appendingPathComponent(clientFolderName, isDirectory: true)
            .appendingPathComponent(projectFolderName, isDirectory: true)

        // GEÄNDERT (Einstellungen-Ausbau): Versteckte Dateien werden nur
        // dann schon auf Dateisystem-Ebene ausgefiltert, wenn die
        // Einstellung das verlangt (siehe `FileSettings.ignoreHiddenFiles`).
        // Andernfalls entscheidet allein die gemeinsame Filterregel
        // `isIgnoredFileName` unten – die prüft dieselbe Einstellung und
        // hält Watcher und Reconcile dadurch deckungsgleich.
        var directoryOptions: FileManager.DirectoryEnumerationOptions = []
        if AppSettingsStore.shared.data.files.ignoreHiddenFiles {
            directoryOptions.insert(.skipsHiddenFiles)
        }

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: directoryOptions
        ) else {
            return
        }

        for fileURL in entries {
            let fileName = fileURL.lastPathComponent
            guard !knownFileNames.contains(fileName) else { continue }
            guard !ProjectFolderWatcher.isIgnoredFileName(fileName) else { continue }

            let isDirectory = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard !isDirectory else { continue }

            let firstSize = reconcileFileSize(at: fileURL)
            Thread.sleep(forTimeInterval: 0.3)
            let secondSize = reconcileFileSize(at: fileURL)

            // Datei ist zwischen den beiden Snapshots verschwunden (z.B.
            // gerade erst als Temp-Datei angelegt und sofort wieder
            // umbenannt) -> beim nächsten regulären FSEvent bzw. beim
            // nächsten Reconcile erneut betrachten, statt hier zu raten.
            guard let secondSize else { continue }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if firstSize == secondSize {
                    self.handleExternalFileAppeared(clientFolderName: clientFolderName, projectFolderName: projectFolderName, fileName: fileName)
                } else {
                    self.beginTrackingIfNeeded(clientFolderName: clientFolderName, projectFolderName: projectFolderName, fileName: fileName)
                }
            }
        }
    }

    private func reconcileFileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }
    
    private func scheduleDebouncedSave() {
        pendingSaveTask?.cancel()
        let snapshot = clients // Wert-Typ – sicher für den Hintergrund-Task
        let store = store
        // GEÄNDERT (Einstellungen-Ausbau): Die Wartezeit ist jetzt
        // einstellbar (siehe `AdvancedSettings.autosaveDelayMilliseconds`).
        // Vorher waren hier 500 ms fest verdrahtet.
        let delayMilliseconds = max(0, AppSettingsStore.shared.data.advanced.autosaveDelayMilliseconds)
        pendingSaveTask = Task {
            if delayMilliseconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delayMilliseconds) * 1_000_000)
            }
            guard !Task.isCancelled else { return }
            await store.persist(clients: snapshot)
        }
    }
    
    /// NEU: Erzwingt einen sofortigen Abschluss eines eventuell noch
    /// ausstehenden Speichervorgangs. Wird beim Beenden der App
    /// aufgerufen (siehe AppDelegate.applicationShouldTerminate), damit
    /// die letzten Änderungen NICHT verloren gehen, nur weil der
    /// Debounce-Timer beim Quit noch nicht abgelaufen war.
    func flushPendingChangesBeforeQuit() async {
        guard isDataReady else { return }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        await store.persist(clients: clients)
    }
    
    // MARK: - Datenbank Export / Import (siehe SettingsView)
    
    // GEÄNDERT (Bibliothek-Feature): `exportDatabase`/`importDatabase`
    // decken jetzt zusätzlich die Sound-/Media-Bibliothek (Musik/
    // Soundeffekte/Medien inkl. Genres/Stimmungen/BPM etc. pro Track) mit
    // ab – vorher exportierte "Datenbank exportieren" ausschließlich
    // `clients`, obwohl die Bibliothek längst im selben Datenbank-Ordner
    // liegt (siehe `MediaLibraryStore`). `ProjectManager` bleibt dabei
    // bewusst UNABHÄNGIG von `MediaLibraryManager` (siehe dessen
    // Dokumentation, "komplett unabhängig") – statt hier eine Referenz
    // auf `MediaLibraryManager` zu halten, nimmt `exportDatabase` die
    // aktuelle Bibliothek als Parameter entgegen und `importDatabase`
    // gibt die importierte Bibliothek einfach zurück. Der Aufrufer (siehe
    // SettingsView) kennt beide Manager bereits und verdrahtet das:
    //
    //     try projectManager.exportDatabase(mediaLibrary: mediaLibraryManager.library, to: url)
    //     if let importedLibrary = try projectManager.importDatabase(from: url) {
    //         mediaLibraryManager.library = importedLibrary
    //     }
    
    /// Exportiert die komplette Datenbank (alle Kunden, Projekte, Assets
    /// UND die übergebene Sound-/Media-Bibliothek) als EINE JSON-Datei an
    /// die vom Nutzer gewählte Stelle. Enthält NUR Metadaten und
    /// Pfade/URLs (`ProjectAsset.pathOrURL`, `SoundFile.fileName` etc.) –
    /// keine tatsächlichen Dateiinhalte.
    /// GEÄNDERT (Einstellungen-Ausbau): `mediaLibrary` ist jetzt optional –
    /// in den Einstellungen lässt sich wählen, ob die Bibliothek beim
    /// Export mitgeschrieben wird (siehe `DatabaseSettings.includeLibraryInExport`).
    /// `nil` bedeutet: nur Kunden, Projekte und Rechnungen.
    func exportDatabase(mediaLibrary: MediaLibrary?, to destinationURL: URL) throws {
        try ProjectDatabaseStore.exportDatabase(clients: clients, mediaLibrary: mediaLibrary, to: destinationURL)
    }
    
    /// Importiert eine zuvor exportierte Datenbank-JSON-Datei und ERSETZT
    /// die aktuelle Datenbank (Kunden/Projekte) vollständig damit
    /// (Bestätigung dafür liegt in SettingsView, per Alert). Die normale,
    /// debounced Speicherlogik übernimmt danach automatisch, die neuen
    /// Daten in die aufgeteilte Datenbank zu persistieren (inkl. Löschen
    /// der Dateien nicht mehr vorhandener Kunden).
    ///
    /// Gibt die im Backup enthaltene Bibliothek zurück, damit der
    /// Aufrufer sie in `MediaLibraryManager.library` übernehmen kann.
    /// `nil` bedeutet: entweder ein Backup von VOR diesem Feature (rein
    /// `[Client]`-Array, ohne Bibliotheksdaten) – in dem Fall sollte der
    /// Aufrufer die aktuell gespeicherte Bibliothek unangetastet lassen,
    /// statt sie durch eine leere zu ersetzen.
    @discardableResult
    func importDatabase(from sourceURL: URL) throws -> MediaLibrary? {
        let (decodedClients, importedLibrary) = try ProjectDatabaseStore.decodeExportedDatabase(from: sourceURL)
        var importedClients = decodedClients
        Self.migrateMissingProjectDates(in: &importedClients)
        self.clients = importedClients
        return importedLibrary
    }
    
    // NEU: Migration für Projekte aus alten, vor der Datums-Funktion
    // gespeicherten JSON-Dateien, die noch kein `projectDate` haben.
    // Vergibt einmalig synthetische, absteigende Zeitstempel basierend auf
    // der bisherigen Array-Reihenfolge (erstes Projekt = "jetzt", zweites =
    // "jetzt minus 1 Sekunde", usw.) – dadurch bleibt die bisher manuell
    // einsortierte Reihenfolge nach der Umstellung auf die
    // Kalendertag-Gruppierung (siehe ProjectListView.groupedProjects) exakt
    // erhalten, statt beim ersten Start durcheinandergewürfelt zu werden.
    // Läuft VOR der Zuweisung an `self.clients`, damit `didSet` die
    // migrierten Daten mit abspeichert, sobald `clients` das erste Mal
    // gesetzt wird.
    // GEÄNDERT (asynchroner App-Start): `static` statt einer Instanz-
    // methode, damit sie vom Hintergrund-Thread aus aufgerufen werden
    // kann (siehe `loadClientsFromDisk()`), ohne dafür auf die noch gar
    // nicht fertig initialisierte `ProjectManager`-Instanz zugreifen zu
    // müssen. Die Logik selbst ist unverändert und war ohnehin schon rein
    // funktional (arbeitet ausschließlich auf dem `inout`-Parameter).
    private static func migrateMissingProjectDates(in clients: inout [Client]) {
        let now = Date()
        for clientIndex in clients.indices {
            for projectIndex in clients[clientIndex].projects.indices {
                guard clients[clientIndex].projects[projectIndex].projectDate == nil else { continue }
                clients[clientIndex].projects[projectIndex].projectDate = now.addingTimeInterval(-Double(projectIndex))
            }
        }
    }
    
    @discardableResult
        func addClient(name: String) -> Client? {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { return nil }
            
            if let existing = clients.first(where: { $0.name.lowercased() == trimmedName.lowercased() }) {
                return existing
            }
            
            if FileSystemService.shared.createClientFolder(clientName: trimmedName) {
                let newClient = Client(name: trimmedName)
                clients.append(newClient)
                return newClient
            }
            return nil
        }
        
        @discardableResult
        func addProject(name: String, to client: Client) -> Project? {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { return nil }
            
            if let clientIndex = clients.firstIndex(where: { $0.id == client.id }) {
                // BUGFIX: Vorher wurde hier `client.name` (der beim Aufruf
                // übergebene, potenziell VERALTETE Struct-Wert) verwendet.
                // Wurde der Kunde zwischenzeitlich umbenannt (Ordner auf der
                // Festplatte trägt bereits den neuen Namen), landete das neue
                // Projekt fälschlich in einem frisch angelegten, verwaisten
                // Ordner mit dem ALTEN Kundennamen. Jetzt wird der aktuell
                // gültige Name direkt aus dem Array gelesen.
                let currentClientName = clients[clientIndex].name
                
                if let existingProject = clients[clientIndex].projects.first(where: { $0.name.lowercased() == trimmedName.lowercased() }) {
                    return existingProject
                }
                
                // GEÄNDERT (Einstellungen-Ausbau): Ob das Template kopiert
                // wird und ob das Projekt als aktiv gilt, folgt jetzt den
                // Einstellungen unter „Neue Projekte“ (siehe
                // `ProjectSettings`).
                let projectSettings = AppSettingsStore.shared.data.projects
                if FileSystemService.shared.createProjectAndCopyTemplate(
                    clientName: currentClientName,
                    projectName: trimmedName,
                    copyTemplate: projectSettings.copyTemplateOnCreate
                ) {
                    // NEU: Neue Projekte bekommen sofort das aktuelle Datum,
                    // damit sie in der nach Kalendertag gruppierten Liste
                    // ganz oben erscheinen ("je neuer, desto weiter oben").
                    // Zwei Werte waren vorher fest verdrahtet (`isActive:
                    // true`, Automatik aus) – jetzt kommen sie aus den
                    // Einstellungen. `timerAutomaticEnabled` wird dabei nur
                    // gesetzt, wenn die Automatik gewünscht ist: `nil`
                    // bedeutet ohnehin „aus“ (siehe
                    // `Project.effectiveTimerAutomaticEnabled`), so bleibt
                    // die gespeicherte Datei schlanker.
                    let newProject = Project(
                        name: trimmedName,
                        projectDate: Date(),
                        isActive: projectSettings.newProjectIsActive,
                        timerAutomaticEnabled: projectSettings.newProjectTimerAutomatic ? true : nil,
                        transferPanelOpen: projectSettings.newProjectTransferPanelOpen
                    )
                    clients[clientIndex].projects.append(newProject)

                    // NEU (Einstellungen-Ausbau): Den frisch erstellten
                    // Projektordner im Finder zeigen (siehe
                    // `FileSettings.revealNewProjectInFinder`).
                    if AppSettingsStore.shared.data.files.revealNewProjectInFinder,
                       let folderURL = FileSystemService.shared.projectFolderURL(clientName: currentClientName, projectName: trimmedName),
                       let overallURL = BookmarkService.shared.overallFolderURL {
                        let access = overallURL.startAccessingSecurityScopedResource()
                        FileSystemService.shared.revealInFinder(urls: [folderURL])
                        if access { overallURL.stopAccessingSecurityScopedResource() }
                    }

                    // NEU: Der Kunde, für den gerade ein neues Projekt
                    // angelegt wurde, rutscht in der Sidebar an die
                    // allererste Stelle – analog zum manuellen Umsortieren
                    // per Drag (siehe `moveClients`), nur automatisch
                    // ausgelöst. `clientIndex` bezieht sich noch auf die
                    // Position VOR dem Verschieben, daher hier erneut aus
                    // dem (inzwischen mit dem neuen Projekt aktualisierten)
                    // Array entfernen und vorne wieder einfügen.
                    if clientIndex != 0 {
                        let movedClient = clients.remove(at: clientIndex)
                        clients.insert(movedClient, at: 0)
                    }

                    return newProject
                }
            }
            return nil
        }
    
    func addLinkAsset(url: String, title: String, to project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }
        // Vorher: let newAsset = ProjectAsset(title: title.isEmpty ? url : title, pathOrURL: url, type: .link)
        let newAsset = ProjectAsset(title: title.isEmpty ? url : title, type: .link, pathOrURL: url)
        clients[clientIndex].projects[projectIndex].assets.append(newAsset)
    }
    
    func addFileAsset(sourceURL: URL, to project: Project, in client: Client) {
        insertExternalAssets(urls: [sourceURL], target: .end, in: project, in: client)
    }

    private let assetImportRoot: () -> URL?
    @ObservationIgnored private var assetImportTask: Task<Void, Never>?
    private(set) var assetImportCounts: [UUID: Int] = [:]
    var assetImportErrorMessage: String?

    // NEU (externes Drag & Drop, Schritt 4): Zielposition für Assets, die
    // von außerhalb der App (z.B. per Finder-Drag) importiert werden, siehe
    // `insertExternalAssets(...)` unten. Wird von `ProjectDetailView`
    // anhand der Ablage-Zone (freie Fläche / Asset-Kante / Ordner-Mitte)
    // bestimmt.
    enum AssetInsertionTarget {
        case end
        case beside(assetID: UUID, edge: AssetReorderEdge)
        case insideFolder(folderID: UUID)
    }

    /// All external drops share one import path, including nested folders.
    /// Imports are queued so drops retain their order and cannot claim the
    /// same file name. Switching projects does not cancel an accepted import.
    @discardableResult
    func insertExternalAssets(urls: [URL], target: AssetInsertionTarget, in project: Project,
                              in client: Client, onImported: (() -> Void)? = nil) -> Task<Void, Never>? {
        guard !urls.isEmpty,
              clients.contains(where: { $0.id == client.id && $0.projects.contains(where: { $0.id == project.id }) })
        else { return nil }
        let previous = assetImportTask
        assetImportCounts[project.id, default: 0] += 1
        let task = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            defer {
                let remaining = (self.assetImportCounts[project.id] ?? 1) - 1
                self.assetImportCounts[project.id] = remaining > 0 ? remaining : nil
            }
            do {
                if urls.allSatisfy({ !$0.isFileURL }) {
                    let links = urls.map { ProjectAsset(title: $0.host ?? "Web Link", type: .link, pathOrURL: $0.absoluteString) }
                    self.insertPreparedExternalAssets(links, target: target, in: project, in: client)
                    return
                }
                guard let overallURL = self.assetImportRoot() else {
                    throw ProjectAssetImporter.ImportError.missingProjectFolder
                }
                let access = overallURL.startAccessingSecurityScopedResource()
                defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
                guard let sourceClient = self.clients.first(where: { $0.id == client.id }),
                      let sourceProject = sourceClient.projects.first(where: { $0.id == project.id }) else {
                    throw ProjectAssetImporter.ImportError.missingProject
                }
                let initialDestination = overallURL.appendingPathComponent(sourceClient.name, isDirectory: true)
                    .appendingPathComponent(sourceProject.name, isDirectory: true)
                var importURLs = urls
                if case .end = target {
                    // Dropping an already registered project file back onto
                    // the free area remains a no-op (including virtual children).
                    let known = sourceProject.assets.allFilePathOrURLsRecursively()
                    importURLs.removeAll { url in
                        url.isFileURL && known.contains(url.lastPathComponent)
                            && url.deletingLastPathComponent().standardizedFileURL == initialDestination.standardizedFileURL
                    }
                }
                guard !importURLs.isEmpty else { return }
                let staged = try await ProjectAssetImporter.stage(urls: importURLs, destination: initialDestination)
                defer { staged.discard() }

                // Resolve again after copying: edits/renames made while the
                // import ran must not be lost, or send files to an old folder.
                guard let currentClient = self.clients.first(where: { $0.id == client.id }),
                      let currentProject = currentClient.projects.first(where: { $0.id == project.id }) else {
                    throw ProjectAssetImporter.ImportError.missingProject
                }
                guard self.assetImportRoot() == overallURL else {
                    throw ProjectAssetImporter.ImportError.destinationChanged
                }
                let destination = overallURL.appendingPathComponent(currentClient.name, isDirectory: true)
                    .appendingPathComponent(currentProject.name, isDirectory: true)
                let assets = try ProjectAssetImporter.commit(staged, to: destination,
                    reservedNames: currentProject.assets.allFilePathOrURLsRecursively())
                // No suspension between publishing files and inserting the
                // tree: file-watcher callbacks see the complete virtual tree.
                self.insertPreparedExternalAssets(assets, target: target, in: currentProject, in: currentClient)
                onImported?()
            } catch {
                self.assetImportErrorMessage = "Import in „\(project.name)“ fehlgeschlagen: \(error.localizedDescription)"
            }
        }
        assetImportTask = task
        return task
    }

    func insertPreparedExternalAssets(_ newAssets: [ProjectAsset], target: AssetInsertionTarget,
                                      in project: Project, in client: Client) {
        guard !newAssets.isEmpty,
              let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }

        var rootAssets = clients[clientIndex].projects[projectIndex].assets

        switch target {
        case .end:
            rootAssets.append(contentsOf: newAssets)

        case .beside(let assetID, let edge):
            // Rekursive Suche nach `assetID` über alle
            // Verschachtelungsebenen hinweg – identisches Muster wie
            // `insertRecursively` in `moveAssets(...edge:...)` oben.
            func insertRecursively(_ items: [ProjectAsset], into assets: inout [ProjectAsset]) -> Bool {
                if let targetIndex = assets.firstIndex(where: { $0.id == assetID }) {
                    let insertionIndex = edge == .leading ? targetIndex : targetIndex + 1
                    assets.insert(contentsOf: items, at: insertionIndex)
                    return true
                }
                for i in assets.indices {
                    if assets[i].type == .folder, assets[i].children != nil {
                        if insertRecursively(items, into: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }
            // ANDERS als bei `moveAssets` (dort ist ein Verwerfen bei
            // fehlendem Ziel unproblematisch, die Assets existierten ja
            // bereits irgendwo): Hier wurden für Dateien evtl. bereits
            // frische Kopien im Projektordner angelegt. Wird das Zielasset
            // nicht mehr gefunden (z.B. inzwischen gelöscht), landen die
            // neuen Assets deshalb ersatzweise am Ende, statt komplett zu
            // verschwinden.
            if !insertRecursively(newAssets, into: &rootAssets) {
                rootAssets.append(contentsOf: newAssets)
            }

        case .insideFolder(let folderID):
            func insertIntoFolderRecursively(_ items: [ProjectAsset], assets: inout [ProjectAsset]) -> Bool {
                for i in assets.indices {
                    if assets[i].id == folderID, assets[i].type == .folder {
                        var children = assets[i].children ?? []
                        children.append(contentsOf: items)
                        assets[i].children = children
                        return true
                    }
                    if assets[i].type == .folder, assets[i].children != nil {
                        if insertIntoFolderRecursively(items, assets: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }
            // Gleicher Fallback-Gedanke wie bei `.beside` oben.
            if !insertIntoFolderRecursively(newAssets, assets: &rootAssets) {
                rootAssets.append(contentsOf: newAssets)
            }
        }

        clients[clientIndex].projects[projectIndex].assets = rootAssets
    }
    
    // NEU: Asset umbenennen (ändert nur den Titel im Programm)
        func updateAssetTitle(assetID: UUID, newTitle: String, in project: Project, client: Client) {
            let trimmedTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty else { return }
            
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
                  let assetIndex = clients[clientIndex].projects[projectIndex].assets.firstIndex(where: { $0.id == assetID }) else { return }
            
            clients[clientIndex].projects[projectIndex].assets[assetIndex].title = trimmedTitle
        }

    // NEU (Umbenennen mit echter Datei, 2026-09-30): Benennt ein Asset um –
    // Titel UND die physische Datei auf der Platte.
    //
    // ⚠️ WARUM NICHT `updateAssetTitle`: Das setzte nur den Titel, die Datei
    // im Projektordner behielt ihren Namen. Sichtbar wurde das beim
    // Mehrfach-Umbenennen („Urlaub [1]“ in der Liste, „Urlaub.mov“ im Finder).
    // Beim Löschen ist die Regel längst die umgekehrte (die Dateien werden
    // wirklich angefasst) – jetzt sind beide Wege echt.
    //
    // REGELN:
    // - Nur `AssetType.file` mit auflösbarem Pfad wird bewegt. Ordner sind
    //   reine Gruppierungen im Programm, Links zeigen ins Netz – beide
    //   bekommen weiterhin nur einen neuen Titel.
    // - Die Dateiendung bleibt erhalten: Sie steuert Symbol, ZIP-Erkennung
    //   und womit die Datei geöffnet wird. Sie ist nicht Teil des Namens,
    //   den der Nutzer tippt (siehe `MultiRenamePlanner`).
    // - Belegter Zielname → " (2)", " (3)" … (siehe `FileSystemService.renameFile`),
    //   und der zurückgegebene Name wird zum Titel. So stimmen Listenname und
    //   Dateiname immer überein.
    // - `pathOrURL` zieht mit. Ohne das fände der nächste Ordnerabgleich
    //   (`reconcileFolder`/`ProjectFolderWatcher`) die Datei nicht mehr und
    //   legte ein Duplikat-Asset an.
    // - Erst die Datei, dann das Modell: Geht das Bewegen schief, bleibt
    //   alles, wie es war – statt eines Titels, der auf nichts zeigt.
    //
    // RÜCKGABE: der Dateiname, der jetzt tatsächlich gilt (er kann sich durch
    // die Kollisionsauflösung vom Wunsch unterscheiden), oder `nil`.
    @discardableResult
    func renameAsset(assetID: UUID, newName: String, in project: Project, client: Client) -> String? {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return nil
        }

        var renamedFileName: String?
        var renamedRelativePath: String?
        var renamedAbsoluteURL: URL?
        var oldURLOfRenamedFile: URL?
        // NEU (⌘Z, 2026-10-02): Der Zustand VOR dem Umbenennen – Titel UND
        // Pfad, weil beide zusammen geändert werden.
        let before = findAsset(by: assetID, in: clients[clientIndex].projects[projectIndex].assets)

        // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Hier stand `asset.resolvedURL`.
        // `pathOrURL` ist bei Projektdateien ein Pfad RELATIV zum Projektordner –
        // in der echten Datenbank sind ALLE 19.912 Datei-Einträge so
        // gespeichert, kein einziger absolut. `resolvedURL` macht daraus
        // `URL(fileURLWithPath: "clip.mov")`, also `/clip.mov` bezogen auf das
        // Arbeitsverzeichnis des Prozesses. `renameFile` fand dort nichts, gab
        // `nil` zurück, und die Datei auf der Platte wurde NIE umbenannt – nur
        // der Titel in der Liste änderte sich. Dieselbe Ursache wie beim Löschen
        // (siehe `ProjectDetailView.fileURLs(for:clientName:projectName:)`).
        if let asset = before,
           asset.type == .file,
           let oldURL = FileSystemService.shared.assetURL(for: asset, clientName: client.name, projectName: project.name),
           let newURL = FileSystemService.shared.renameFile(at: oldURL, newBaseName: trimmedName) {
            renamedFileName = newURL.lastPathComponent
            // ⚠️ RELATIV BLEIBEN: `newURL.path` wäre ein absoluter Pfad und
            // würde den Ordnerabgleich brechen – `allFilePathOrURLsRecursively()`
            // vergleicht die Einträge mit den DATEINAMEN im Ordner, beim
            // nächsten Abgleich entstünde ein Duplikat-Asset.
            renamedRelativePath = Self.replacingFileName(in: asset.pathOrURL, with: newURL.lastPathComponent)
            renamedAbsoluteURL = newURL
            if newURL.lastPathComponent != oldURL.lastPathComponent {
                oldURLOfRenamedFile = oldURL
            }
        }

        let finalTitle = renamedFileName ?? trimmedName
        let didChange = mutateAsset(id: assetID, in: &clients[clientIndex].projects[projectIndex].assets) { asset in
            asset.title = finalTitle
            if let renamedRelativePath { asset.pathOrURL = renamedRelativePath }
        }

        // NEU (⌘Z): Den Weg zurück anmelden – ein Umbenennen ist der
        // Musterfall für „das war keine Absicht".
        if didChange, let before {
            let clientID = clients[clientIndex].id
            let projectID = clients[clientIndex].projects[projectIndex].id
            let renamedURL = renamedAbsoluteURL

            // NEU (⌘Z/⌘⇧Z, 2026-10-02): Das MODELL zeichnet sich selbst auf
            // (siehe `clients.didSet`) – hier kommt nur noch der Datei-Teil
            // dazu, plus der Titel für den Stapel.
            UndoService.shared.describe("Umbenennen „\(before.title)" + "“")

            if let oldURLOfRenamedFile, let renamedURL {
                var restoredName: String?
                UndoService.shared.attachFileUndo(undo: {
                    guard let target = FileSystemService.shared.renameFile(
                        at: renamedURL,
                        newBaseName: oldURLOfRenamedFile.lastPathComponent
                    ) else {
                        // Ohne die Datei darf auch das Modell nicht zurück – sonst
                        // zeigte der Eintrag auf einen Namen, den es nicht gibt.
                        return .failed("Die Datei ließ sich nicht zurückbenennen – der Eintrag bleibt daher, wie er ist.")
                    }
                    restoredName = target.lastPathComponent
                    if target.lastPathComponent != oldURLOfRenamedFile.lastPathComponent {
                        return .partial("Der alte Name war inzwischen belegt – die Datei heißt jetzt „\(target.lastPathComponent)" + "“.")
                    }
                    return .done
                }, redo: { [weak self] in
                    // Erneut umbenennen – der Aufruf meldet sich selbst wieder
                    // als frischer Schritt an.
                    guard let self else { return .failed("Nicht mehr erreichbar.") }
                    guard self.renameAsset(assetID: assetID, newName: trimmedName, in: project, client: client) != nil else {
                        return .failed("Die Datei ließ sich nicht erneut umbenennen.")
                    }
                    return .done
                }, patchAfterUndo: { [weak self] in
                    // ⚠️ NACH dem Modell: Kam die Datei unter einem anderen
                    // Namen zurück, hat das Zurückschreiben gerade den alten
                    // eingesetzt – hier wird der echte eingetragen.
                    guard let self,
                          let name = restoredName,
                          name != oldURLOfRenamedFile.lastPathComponent else { return }
                    self.patchAssetFileName(assetID: assetID, projectID: projectID, clientID: clientID, fileName: name)
                })
            }
        }
        return didChange ? finalTitle : nil
    }

    /// Wendet eine Änderung auf genau das Asset mit dieser ID an – auch wenn
    /// es in einem Ordner-Unterbaum liegt.
    ///
    /// ⚠️ WARUM NÖTIG: `updateAssetTitle` suchte mit `assets.firstIndex` nur
    /// in der OBERSTEN Ebene. Assets in gruppierten Ordnern ließen sich damit
    /// gar nicht umbenennen. Hier läuft die Suche rekursiv und schreibt den
    /// geänderten Kindbaum zurück.
    ///
    /// RÜCKGABE: `true`, wenn das Asset gefunden und geändert wurde.
    @discardableResult
    private func mutateAsset(id: UUID, in assets: inout [ProjectAsset], _ change: (inout ProjectAsset) -> Void) -> Bool {
        for index in assets.indices {
            if assets[index].id == id {
                change(&assets[index])
                return true
            }
            if assets[index].type == .folder, var children = assets[index].children {
                if mutateAsset(id: id, in: &children, change) {
                    assets[index].children = children
                    return true
                }
            }
        }
        return false
    }
        
        // NEU: Asset aus der Liste löschen (rückt automatisch nach)
        func deleteAsset(assetID: UUID, from project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
                  let assetIndex = clients[clientIndex].projects[projectIndex].assets.firstIndex(where: { $0.id == assetID }) else { return }
            
            clients[clientIndex].projects[projectIndex].assets.remove(at: assetIndex)
            // NEU (Stammdateien-Feature, GC-Hook): Falls dieses Asset ein
            // Stammasset war, muss auch die Referenz mit aufgeräumt werden
            // – sonst zeigt sie danach ins Leere (siehe MasterAsset.swift).
            removeAssetFromMasterAssets(assetID: assetID, client: clients[clientIndex])
        }
    
    // --- KUNDEN BEFEHLE ---
        
        func renameClient(client: Client, newName: String) {
            let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let index = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            // BUGFIX: `oldName` jetzt aus `clients[index].name` statt aus dem
            // übergebenen (ggf. veralteten) `client.name` – siehe Kommentar
            // bei `addFileAsset` für die ausführliche Begründung. Betrifft
            // hier den Fall, dass der Kunde zwischen dem Öffnen des
            // Umbenennen-Dialogs und dem Bestätigen anderweitig umbenannt
            // wurde; ohne diesen Fix würde nach dem echten, aktuellen Namen
            // gesucht, aber der alte, überholte Name als "oldName" übergeben.
            let currentName = clients[index].name
            guard !trimmedName.isEmpty, trimmedName != currentName else { return }
            
            // Ordner im Dateisystem umbenennen (über FileSystemService)
            if FileSystemService.shared.renameClientFolder(oldName: currentName, newName: trimmedName) {
                clients[index].name = trimmedName
            }
        }
        
        func deleteClient(client: Client) {
            guard let index = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            // BUGFIX: Aktueller Name statt des ggf. veralteten `client.name`
            // (siehe `addFileAsset`) – sonst würde bei zwischenzeitlicher
            // Umbenennung versucht, einen bereits nicht mehr existierenden
            // Ordner zu löschen (stiller No-Op, Kunde bliebe im Programm
            // stehen, obwohl "Löschen" bestätigt wurde).
            let currentName = clients[index].name
            let clientId = clients[index].id

            // GEÄNDERT (⌘Z, 2026-10-02): in den PAPIERKORB statt endgültig.
            // Vorher lief hier `removeItem` – der ganze Kundenordner samt
            // Footage war danach unwiederbringlich weg. Ein `nil` heißt: Es
            // wurde nichts angefasst, der Kunde bleibt also stehen.
            guard let trashedFolder = FileSystemService.shared.trashClientFolder(clientName: currentName) else { return }

            // Icon und Pinnwand-Daten liegen UUID-basiert in Application
            // Support. Sie werden weiterhin entfernt – sie sind Beiwerk, und
            // ohne diese Aufräumarbeit blieben verwaiste Dateien zurück, die
            // nie wieder erreichbar wären (die clientId taucht ja nirgends
            // mehr in `clients` auf).
            FileSystemService.shared.deleteClientIcon(clientId: clientId)
            FileSystemService.shared.deleteAllPinboardAssets(clientId: clientId)

            UndoService.shared.describe("Kunde »\(currentName)« löschen")

            // Der DATEI-Teil. Das Modell zeichnet sich selbst auf
            // (siehe `clients.didSet`) – der Kunde kommt also mit allen
            // Projekten, Rechnungen und Einträgen zurück.
            UndoService.shared.attachFileUndo(undo: {
                guard let restored = FileSystemService.shared.restoreFromTrash(trashedFolder) else {
                    return .failed("Der Kundenordner war nicht mehr im Papierkorb.")
                }
                // ⚠️ Der Ordnername MUSS dem Kundennamen entsprechen – daraus
                // bildet die App alle Pfade. Kam er unter anderem Namen zurück
                // (der Platz war belegt), wird er zurückbenannt.
                if restored.lastPathComponent != currentName {
                    guard FileSystemService.shared.renameFile(at: restored, newBaseName: currentName) != nil else {
                        return .failed("Der Kundenordner kam unter anderem Namen zurück und ließ sich nicht umbenennen.")
                    }
                    return .partial("Der Ordner im Papierkorb hieß anders und wurde wieder auf »\(currentName)« umbenannt.")
                }
                return .done
            }, redo: { [weak self] in
                guard let self else { return .failed("Nicht mehr erreichbar.") }
                // ⚠️ VOLLSTÄNDIG WIEDERHOLEN (Dateien UND Modell): Nur so
                // entsteht ein frischer Schritt mit dem neuen Papierkorb-Ort.
                guard FileSystemService.shared.trashClientFolder(clientName: currentName) != nil else {
                    return .failed("Der Kundenordner ließ sich nicht erneut in den Papierkorb legen.")
                }
                guard let index = self.clients.firstIndex(where: { $0.id == clientId }) else {
                    return .failed("Der Kunde steht nicht mehr in der Liste.")
                }
                self.clients.remove(at: index)
                return .done
            })

            clients.remove(at: index)
        }
        
        // NEU: Schaltet einen Tag (Farbe) für einen Kunden an/aus (Mehrfachauswahl möglich)
        func toggleClientTag(client: Client, tag: ClientTagColor) {
            guard let index = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            if let tagIndex = clients[index].tags.firstIndex(of: tag) {
                clients[index].tags.remove(at: tagIndex)
            } else {
                clients[index].tags.append(tag)
            }
        }
        
        // NEU: Setzt (oder ersetzt) das PNG-Icon eines Kunden. Kopiert die
        // ausgewählte Datei zunächst über FileSystemService in den
        // App-eigenen Speicherort und merkt sich danach nur noch den
        // resultierenden Pfad im Modell.
        func setClientIcon(client: Client, sourceURL: URL) {
            guard let index = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            if let savedPath = FileSystemService.shared.saveClientIcon(sourceURL: sourceURL, clientId: client.id) {
                clients[index].iconPath = savedPath
            }
        }
        
        // NEU: Entfernt ein gesetztes Kunden-Icon wieder.
        func removeClientIcon(client: Client) {
            guard let index = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            FileSystemService.shared.deleteClientIcon(clientId: client.id)
            clients[index].iconPath = nil
        }
        
        // --- PINNWAND BEFEHLE ---
        //
        // NEU: Alle Methoden hier legen `clients[clientIndex].pinboard`
        // "lazy" an (`?? Pinboard()`), falls der Kunde noch keine Pinnwand-
        // Daten hat – analog dazu, wie `tags`/`iconPath` erst beim ersten
        // tatsächlichen Setzen befüllt werden, statt jedem neuen Client von
        // vornherein ein leeres Pinboard-Objekt mitzugeben.
        
        /// Fügt ein neues Bild zur Pinnwand hinzu. `dropLocation` ist
        /// optional die Position (im Pinnwand-Koordinatenraum, siehe
        /// `Pinboard.canvasSize`), an der per Drag & Drop fallengelassen
        /// wurde; bei `nil` (z.B. Auswahl über den Dateidialog) wird eine
        /// Kaskaden-Position berechnet, die neue Bilder nicht alle exakt
        /// übereinander stapelt.
        @discardableResult
        func addPinboardImage(sourceURL: URL, to client: Client, at dropLocation: CGPoint? = nil) -> PinboardImage? {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }
            
            var pinboard = clients[clientIndex].pinboard ?? Pinboard()
            
            // NEU: Deduplizierung anhand des Dateiinhalts. Zieht man
            // dieselbe Datei mehrfach herein (auch unter anderem Namen
            // oder aus einem anderen Ordner), wird sie NICHT erneut
            // kopiert – der neue Pin referenziert stattdessen einfach den
            // `fileName` des bereits vorhandenen Treffers. Bilder ohne
            // Hash (ältere, vor diesem Feature gespeicherte Pins) werden
            // dabei stillschweigend übersprungen, nicht als Treffer
            // gewertet.
            // ⚠️ Der Hash läuft hier SYNCHRON und damit auf dem MainActor –
            // bewusst: Diese Funktion ist ein Aufruf aus einer Drop-Geste und
            // gibt es einen Wert zurück; ein `await` würde daraus einen
            // asynchronen Ablauf machen, der einen Pin erst später erscheinen
            // lässt. Bei Bildern (wenige MB) ist das vertretbar. Der Hash
            // selbst liest die Datei blockweise (`FileSystemService.hashFile`),
            // damit dabei kein zweites Mal der komplette Inhalt im Speicher
            // landet.
            let hash = FileSystemService.hashFile(at: sourceURL)
            let existingFileName = hash.flatMap { hashValue in
                pinboard.images.first(where: { $0.contentHash == hashValue })?.fileName
            }
            
            let fileName: String
            if let existingFileName {
                fileName = existingFileName
            } else {
                guard let savedFileName = FileSystemService.shared.savePinboardImage(sourceURL: sourceURL, clientId: clients[clientIndex].id) else {
                    return nil
                }
                fileName = savedFileName
            }
            
            let position: CGPoint
            if let dropLocation {
                position = dropLocation
            } else {
                // Kaskade: jedes weitere ohne Drop-Position hinzugefügte
                // Bild rückt etwas nach rechts unten, damit Nutzer beim
                // Hinzufügen mehrerer Bilder über den Dateidialog nicht
                // einen Stapel exakt übereinanderliegender Bilder bekommen.
                // Ab dem 6. Bild beginnt der Versatz wieder von vorn
                // (Modulo), sonst würde er bei sehr vielen Bildern
                // irgendwann aus der Leinwand herauswandern.
                let cascadeStep = CGFloat(pinboard.images.count % 6) * 32
                position = CGPoint(
                    x: Pinboard.canvasSize.width / 2 + cascadeStep,
                    y: Pinboard.canvasSize.height / 2 + cascadeStep
                )
            }
            
            let newImage = PinboardImage(fileName: fileName, x: position.x, y: position.y, contentHash: hash)
            pinboard.images.append(newImage)
            clients[clientIndex].pinboard = pinboard
            return newImage
        }
        
        /// Setzt die Position eines vorhandenen Pinnwand-Bilds. Wird beim
        /// Loslassen der Drag-Geste aufgerufen (NICHT bei jedem
        /// Zwischenschritt der Geste – das übernimmt in der View ein rein
        /// lokaler `@State`-Offset, siehe ClientPinboardView), damit nicht
        /// pro Frame ein Debounced-Save neu angestoßen wird.
        func movePinboardImage(imageID: UUID, to newPosition: CGPoint, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let imageIndex = pinboard.images.firstIndex(where: { $0.id == imageID }) else {
                return
            }
            
            pinboard.images[imageIndex].x = newPosition.x
            pinboard.images[imageIndex].y = newPosition.y
            clients[clientIndex].pinboard = pinboard
        }
        
        /// Entfernt ein Pinnwand-Bild – sowohl aus dem Modell als auch die
        /// zuvor kopierte Datei in Application Support.
        func deletePinboardImage(imageID: UUID, from client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let imageIndex = pinboard.images.firstIndex(where: { $0.id == imageID }) else {
                return
            }
            
            let fileName = pinboard.images[imageIndex].fileName
            pinboard.images.remove(at: imageIndex)
            clients[clientIndex].pinboard = pinboard
            
            // NEU: Seit der Deduplizierung (siehe addPinboardImage) können
            // mehrere Pins dieselbe physische Datei referenzieren – die
            // Datei darf deshalb nur gelöscht werden, wenn nach dem
            // Entfernen dieses Pins KEIN anderer mehr denselben `fileName`
            // trägt.
            let stillReferenced = pinboard.images.contains(where: { $0.fileName == fileName })
            if !stillReferenced {
                // NEU: Cache-Eintrag mit entfernen (siehe PinboardImageCache),
                // sonst hält NSCache das Bild unnötig im Speicher, obwohl die
                // Datei bereits von der Platte verschwunden ist.
                PinboardImageCache.shared.invalidate(url: FileSystemService.shared.pinboardImageURL(clientId: clients[clientIndex].id, fileName: fileName))
                FileSystemService.shared.deletePinboardImage(clientId: clients[clientIndex].id, fileName: fileName)
            }
        }
        
        /// NEU: Dreht ein Pinnwand-Bild um `delta` Grad (additiv zum
        /// aktuellen Wert – Rotation ist unbegrenzt, ein Wrap-around ist
        /// unproblematisch). Wird bei jedem Scrollrad-Tick über
        /// PinboardImageInteractionView aufgerufen.
        func adjustPinboardImageRotation(imageID: UUID, delta: Double, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let imageIndex = pinboard.images.firstIndex(where: { $0.id == imageID }) else {
                return
            }
            
            let current = pinboard.images[imageIndex].effectiveRotationDegrees
            pinboard.images[imageIndex].rotationDegrees = current + delta
            clients[clientIndex].pinboard = pinboard
        }
        
        /// NEU: Skaliert ein Pinnwand-Bild um den Faktor `factor`
        /// (multiplikativ, z.B. 1.02 für "etwas größer"). Auf 0.3–3.0
        /// geklemmt, damit Bilder weder auf der Leinwand verschwinden
        /// noch ins Uferlose wachsen können.
    func adjustPinboardImageScale(imageID: UUID, factor: Double, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let imageIndex = pinboard.images.firstIndex(where: { $0.id == imageID }) else {
                return
            }
            
            let current = pinboard.images[imageIndex].effectiveScale
            // Erhöht auf 30.0 (oder z.B. 50.0 für gigantische Poster-Größen)
            let newScale = min(max(current * factor, 0.3), 30.0)
            pinboard.images[imageIndex].scale = newScale
            clients[clientIndex].pinboard = pinboard
        }
        /// NEU: Bringt ein Pinnwand-Bild "nach ganz oben" (vor alle anderen
        /// Bilder). Kein neues Feld nötig – die Stapel-Reihenfolge in
        /// `PinboardImageView`s ZStack (siehe ClientPinboardView) ergibt
        /// sich bereits aus der Array-Reihenfolge (später im Array = weiter
        /// vorne), analog zum bestehenden `moveAssets`-Prinzip bei
        /// Projekt-Assets. Ist das Bild bereits das letzte im Array, ist
        /// dies ein No-Op (entfernen + am Ende wieder einfügen ergibt
        /// dasselbe Array), der Diff-basierte Store schreibt in dem Fall
        /// dann auch nichts unnötig neu.
        func bringPinboardImageToFront(imageID: UUID, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let imageIndex = pinboard.images.firstIndex(where: { $0.id == imageID }) else {
                return
            }
            
            let image = pinboard.images.remove(at: imageIndex)
            pinboard.images.append(image)
            clients[clientIndex].pinboard = pinboard
        }
        
        // --- PINNWAND-TEXT BEFEHLE ---
        //
        // NEU: Gleiches "lazy anlegen"-Prinzip wie bei den Bild-Methoden
        // oben (`?? Pinboard()`). Jede Mutation von `clients` löst über
        // `didSet` automatisch einen debounced Save aus (siehe Kopf dieser
        // Datei) – hier ist nichts zusätzlich nötig, damit nichts verloren
        // geht.

        /// Fügt einen neuen, leeren Text an EXAKT der übergebenen Position
        /// (Pinnwand-Koordinatenraum) hinzu. Der Aufrufer (ClientPinboardView)
        /// versetzt den neuen Text direkt danach in den Bearbeitungsmodus –
        /// bleibt er dabei komplett leer, löscht `updatePinboardTextContent`
        /// ihn beim Verlassen des Bearbeitungsmodus automatisch wieder (kein
        /// unsichtbares Geister-Element).
        @discardableResult
        func addPinboardText(at position: CGPoint, to client: Client) -> PinboardText? {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }

            var pinboard = clients[clientIndex].pinboard ?? Pinboard()
            // NEU: Statt immer mit den App-Standardwerten zu starten,
            // übernimmt ein neuer Text den zuletzt vom Nutzer eingestellten
            // Stil (Schriftart/-größe/Schatten/Farbe) – siehe
            // `lastUsedPinboardTextStyle` weiter unten, das bei jeder
            // Stil-Änderung an IRGENDEINEM Text aktualisiert wird.
            //
            // GEÄNDERT (Einstellungen-Ausbau): Dieses Verhalten lässt sich
            // abschalten, und der Startstil ist einstellbar (siehe
            // `PinboardDefaultSettings`). Beides war vorher fest verdrahtet:
            // Es gab nur „übernimmt den zuletzt benutzten Stil", und der
            // ging bei jedem App-Neustart verloren, weil er nur im Speicher
            // lag – nach einem Neustart startete ein neuer Text also wieder
            // mit den hartcodierten Standardwerten.
            let pinboardDefaults = AppSettingsStore.shared.data.pinboard
            let style: PinboardTextStyle
            if pinboardDefaults.newTextAdoptsLastUsedStyle {
                style = lastUsedPinboardTextStyle
            } else {
                style = PinboardTextStyle(
                    fontChoice: PinboardFontChoice(familyName: pinboardDefaults.textFontFamily),
                    fontSize: pinboardDefaults.textSize,
                    hasDropShadow: pinboardDefaults.textHasDropShadow,
                    color: pinboardDefaults.textColor
                )
            }
            let newText = PinboardText(
                content: "",
                x: position.x,
                y: position.y,
                fontChoice: style.fontChoice,
                fontSize: style.fontSize,
                hasDropShadow: style.hasDropShadow,
                color: style.color
            )
            pinboard.texts.append(newText)
            clients[clientIndex].pinboard = pinboard
            return newText
        }

        /// Setzt den Inhalt eines Texts. Wird NUR beim Verlassen des
        /// Bearbeitungsmodus aufgerufen (Return oder Fokusverlust), NICHT bei
        /// jedem Tastendruck – gleiches Commit-Prinzip wie
        /// `movePinboardImage`/PinboardImageInteractionNSView.mouseUp, damit
        /// nicht jeder Buchstabe einen eigenen Debounced-Save anstößt. Ist
        /// der getrimmte Inhalt leer, wird der Text stattdessen gelöscht.
        func updatePinboardTextContent(textID: UUID, newContent: String, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            let trimmed = newContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                pinboard.texts.remove(at: textIndex)
            } else {
                pinboard.texts[textIndex].content = newContent
            }
            clients[clientIndex].pinboard = pinboard
        }

        /// Setzt die Position eines Texts – wird beim Loslassen der
        /// Verschiebe-Geste aufgerufen, analog zu `movePinboardImage`.
        func movePinboardText(textID: UUID, to newPosition: CGPoint, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            pinboard.texts[textIndex].x = newPosition.x
            pinboard.texts[textIndex].y = newPosition.y
            clients[clientIndex].pinboard = pinboard
        }

        /// Entfernt einen Pinnwand-Text. Anders als bei Bildern gibt es hier
        /// keine Datei auf der Platte aufzuräumen (Text lebt komplett im
        /// JSON) – siehe Feature-Plan.
        func deletePinboardText(textID: UUID, from client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            pinboard.texts.remove(at: textIndex)
            clients[clientIndex].pinboard = pinboard
        }

        /// NEU: Dreht einen Pinnwand-Text additiv um `delta` Grad (Scrollrad
        /// OHNE Shift, siehe PinboardTextInteractionView) – identisches
        /// Prinzip wie `adjustPinboardImageRotation` oben, bewusst OHNE
        /// Clamping (Rotation ist zyklisch, ein Wert >360° sieht optisch
        /// identisch zu seinem Modulo-Rest aus, muss also nicht begrenzt
        /// werden).
        func adjustPinboardTextRotation(textID: UUID, delta: Double, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            let current = pinboard.texts[textIndex].effectiveRotationDegrees
            pinboard.texts[textIndex].rotationDegrees = current + delta
            clients[clientIndex].pinboard = pinboard
        }

        /// NEU: Schriftgröße per Scrollrad – additiv zum aktuellen Wert
        /// (analog zu `adjustPinboardImageRotation`), auf 10–300pt geklemmt,
        /// damit Text weder verschwindet noch die Leinwand sprengt.
        func adjustPinboardTextFontSize(textID: UUID, delta: Double, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            let current = pinboard.texts[textIndex].fontSize
            let newFontSize = min(max(current + delta, 10), 300)
            pinboard.texts[textIndex].fontSize = newFontSize
            clients[clientIndex].pinboard = pinboard
            lastUsedPinboardTextStyle.fontSize = newFontSize
        }

        /// Setzt die Schriftart – seit der Umstellung auf beliebige
        /// System-Schriftarten (siehe `PinboardFontChoice`) nicht mehr aus
        /// einer festen Liste, sondern ein beliebiger installierter Font.
        func setPinboardTextFont(textID: UUID, font: PinboardFontChoice, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            pinboard.texts[textIndex].fontChoice = font
            clients[clientIndex].pinboard = pinboard
            lastUsedPinboardTextStyle.fontChoice = font
        }

        /// NEU (Bonus-Feature): Setzt die Textfarbe aus der kuratierten
        /// `PinboardTextColor`-Liste.
        func setPinboardTextColor(textID: UUID, color: PinboardTextColor, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            pinboard.texts[textIndex].color = color
            clients[clientIndex].pinboard = pinboard
            lastUsedPinboardTextStyle.color = color
        }

        /// Schaltet den Schlagschatten eines Texts an/aus.
        func togglePinboardTextDropShadow(textID: UUID, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let textIndex = pinboard.texts.firstIndex(where: { $0.id == textID }) else {
                return
            }

            pinboard.texts[textIndex].hasDropShadow.toggle()
            let newHasDropShadow = pinboard.texts[textIndex].hasDropShadow
            clients[clientIndex].pinboard = pinboard
            lastUsedPinboardTextStyle.hasDropShadow = newHasDropShadow
        }

        // MARK: - Pinnwand-Zonen

        /// NEU (Zonen-Feature): Legt eine neue Zone mit dem übergebenen
        /// Rechteck (Canvas-Koordinatenraum, siehe Pinboard.canvasSize) und
        /// Linkziel an. `rect` wird VOR dem Speichern normalisiert (siehe
        /// `PinboardZone.normalized(_:)`), da beim Aufziehen per Maus
        /// (mouseDown -> mouseDragged -> mouseUp) in jede Richtung gezogen
        /// werden kann – negative Breiten/Höhen dürfen niemals im Modell
        /// landen.
        ///
        /// `colorIndex` wird bewusst EINMALIG hier aus der aktuellen
        /// Zonenanzahl berechnet und danach fest im Modell gespeichert
        /// (nicht dynamisch aus der Array-Position abgeleitet) – sonst
        /// würden beim Löschen einer Zone alle nachfolgenden Zonen beim
        /// nächsten Rendern plötzlich die Farbe wechseln.
        @discardableResult
        func addPinboardZone(rect: CGRect, link: PinboardZoneLink, to client: Client) -> PinboardZone? {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }

            var pinboard = clients[clientIndex].pinboard ?? Pinboard()
            let normalizedRect = PinboardZone.normalized(rect)
            let colorIndex = pinboard.zones.count % PinboardZoneColor.allCases.count
            let newZone = PinboardZone(
                x: normalizedRect.minX,
                y: normalizedRect.minY,
                width: normalizedRect.width,
                height: normalizedRect.height,
                colorIndex: colorIndex,
                link: link
            )
            pinboard.zones.append(newZone)
            clients[clientIndex].pinboard = pinboard
            return newZone
        }

        /// NEU (Zonen-Feature): Verschiebt eine bestehende Zone an eine neue
        /// obere-linke Ecke (`newOrigin`), Breite/Höhe bleiben unverändert.
        /// Aufgerufen aus dem Übersichtsmodus (Taste "Z" gehalten), analog
        /// zu `movePinboardImage`/`movePinboardText` oben.
        func movePinboardZone(zoneID: UUID, to newOrigin: CGPoint, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let zoneIndex = pinboard.zones.firstIndex(where: { $0.id == zoneID }) else {
                return
            }

            pinboard.zones[zoneIndex].x = newOrigin.x
            pinboard.zones[zoneIndex].y = newOrigin.y
            clients[clientIndex].pinboard = pinboard
        }

        /// NEU (Zonen-Feature): Setzt Position UND Größe einer Zone auf
        /// `newRect`, z.B. beim Ziehen an einem der vier Resize-Handles im
        /// Übersichtsmodus. `newRect` wird normalisiert UND auf eine
        /// Mindestgröße geklemmt (`PinboardZone.minimumSize`), damit eine
        /// Zone beim Ziehen nicht auf 0 schrumpfen und dadurch praktisch
        /// unauffindbar werden kann.
        func resizePinboardZone(zoneID: UUID, to newRect: CGRect, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let zoneIndex = pinboard.zones.firstIndex(where: { $0.id == zoneID }) else {
                return
            }

            let normalizedRect = PinboardZone.normalized(newRect)
            let clampedWidth = max(normalizedRect.width, PinboardZone.minimumSize)
            let clampedHeight = max(normalizedRect.height, PinboardZone.minimumSize)

            pinboard.zones[zoneIndex].x = normalizedRect.minX
            pinboard.zones[zoneIndex].y = normalizedRect.minY
            pinboard.zones[zoneIndex].width = clampedWidth
            pinboard.zones[zoneIndex].height = clampedHeight
            clients[clientIndex].pinboard = pinboard
        }

        /// NEU (Zonen-Feature): Löscht eine Zone unwiderruflich. Anders als
        /// bei Pinnwand-Bildern gibt es hier keine Datei zu löschen (Zonen
        /// sind reine Metadaten innerhalb von `Pinboard`, siehe
        /// Pinboard.swift) – ein einfaches Entfernen aus dem Array genügt.
        func deletePinboardZone(zoneID: UUID, from client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  var pinboard = clients[clientIndex].pinboard,
                  let zoneIndex = pinboard.zones.firstIndex(where: { $0.id == zoneID }) else {
                return
            }

            pinboard.zones.remove(at: zoneIndex)
            clients[clientIndex].pinboard = pinboard
        }

        /// Setzt (oder ersetzt) den eigenen Pinnwand-Hintergrund. Ein
        /// vorheriger eigener Hintergrund wird von FileSystemService
        /// automatisch ersetzt (siehe dort), hier muss nur der neue
        /// Dateiname im Modell hinterlegt werden.
        func setPinboardBackground(sourceURL: URL, for client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
            
            // NEU (Bugfix Cache): Der Hintergrund-Dateiname ist fest
            // ("background.<ext>", siehe FileSystemService.savePinboardBackground)
            // – bei gleicher Dateiendung wie zuvor würde der NEUE Hintergrund
            // exakt denselben Pfad wie der alte bekommen. Ohne diese
            // Invalidierung würde PinboardImageCache unter diesem Pfad
            // weiterhin das ALTE, bereits überschriebene Bild zurückgeben.
            if let oldFileName = clients[clientIndex].pinboard?.backgroundFileName {
                PinboardImageCache.shared.invalidate(url: FileSystemService.shared.pinboardImageURL(clientId: clients[clientIndex].id, fileName: oldFileName))
            }
            
            guard let fileName = FileSystemService.shared.savePinboardBackground(sourceURL: sourceURL, clientId: clients[clientIndex].id) else {
                return
            }
            // Sicherheitshalber auch den NEUEN Pfad invalidieren (deckt den
            // Fall ab, dass irgendwo zwischenzeitlich schon unter diesem
            // Namen gecacht wurde).
            PinboardImageCache.shared.invalidate(url: FileSystemService.shared.pinboardImageURL(clientId: clients[clientIndex].id, fileName: fileName))
            
            var pinboard = clients[clientIndex].pinboard ?? Pinboard()
            pinboard.backgroundFileName = fileName
            clients[clientIndex].pinboard = pinboard
        }
        
        /// Entfernt einen gesetzten eigenen Pinnwand-Hintergrund wieder –
        /// die Pinnwand fällt danach auf die eingebaute, programmatisch
        /// gezeichnete Standard-Textur zurück.
        func resetPinboardBackground(for client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let oldFileName = clients[clientIndex].pinboard?.backgroundFileName else {
                return
            }
            
            // NEU: siehe Kommentar in setPinboardBackground – Cache muss
            // auch beim Zurücksetzen bereinigt werden.
            PinboardImageCache.shared.invalidate(url: FileSystemService.shared.pinboardImageURL(clientId: clients[clientIndex].id, fileName: oldFileName))
            
            FileSystemService.shared.deletePinboardBackground(clientId: clients[clientIndex].id)
            clients[clientIndex].pinboard?.backgroundFileName = nil
        }
        
        /// NEU: Befördert den AKTUELL gesetzten eigenen Hintergrund des
        /// übergebenen Kunden zum app-weiten Standardhintergrund. Kopiert
        /// die Bilddatei (nicht referenzieren – konsistent mit dem
        /// "immer kopieren"-Prinzip, das auch sonst überall in der App
        /// gilt) in den globalen, kundenunabhängigen Ordner, damit der
        /// Standard unabhängig vom Ursprungs-Kunden weiterlebt (auch wenn
        /// dieser später gelöscht wird oder seinen eigenen Hintergrund
        /// ändert).
        ///
        /// Bewusst KEIN Schreibzugriff auf `clients` hier – alle Kunden
        /// OHNE eigenen Hintergrund (`backgroundFileName == nil`) übernehmen
        /// den neuen Standard automatisch, rein durch die erweiterte
        /// Anzeige-Auflösung in `ClientPinboardView.backgroundView`. Das
        /// vermeidet jedes Risiko, beim "auf alle anwenden" versehentlich
        /// Kunden-Daten zu beschädigen oder mit dem Debounced-Save-System
        /// zu kollidieren.
        func setPinboardBackgroundAsDefault(for client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let backgroundFileName = clients[clientIndex].pinboard?.backgroundFileName else {
                return
            }
            
            // NEU (Bugfix Cache): gleicher Grund wie in setPinboardBackground
            // – auch der globale Standardhintergrund hat einen festen
            // Dateinamen ("background.<ext>") und kann bei erneutem
            // "Als Standard festlegen" denselben Pfad wie zuvor bekommen.
            if let oldDefaultFileName = defaultPinboardBackgroundFileName {
                PinboardImageCache.shared.invalidate(url: FileSystemService.shared.defaultPinboardBackgroundURL(fileName: oldDefaultFileName))
            }
            
            let sourceURL = FileSystemService.shared.pinboardImageURL(clientId: clients[clientIndex].id, fileName: backgroundFileName)
            guard let newFileName = FileSystemService.shared.saveDefaultPinboardBackground(sourceURL: sourceURL) else {
                return
            }
            PinboardImageCache.shared.invalidate(url: FileSystemService.shared.defaultPinboardBackgroundURL(fileName: newFileName))
            
            defaultPinboardBackgroundFileName = newFileName
        }
        
        /// NEU: Entfernt den app-weiten Standardhintergrund wieder. Alle
        /// Kunden ohne eigenen Hintergrund fallen danach automatisch auf
        /// die eingebaute Standard-Textur zurück (wieder rein über die
        /// Anzeige-Auflösung, keine Kunden-Daten betroffen).
        func removeDefaultPinboardBackground() {
            guard let oldDefaultFileName = defaultPinboardBackgroundFileName else { return }
            // NEU: siehe Kommentar in setPinboardBackgroundAsDefault.
            PinboardImageCache.shared.invalidate(url: FileSystemService.shared.defaultPinboardBackgroundURL(fileName: oldDefaultFileName))
            FileSystemService.shared.removeDefaultPinboardBackground()
            defaultPinboardBackgroundFileName = nil
        }
        
        // --- PROJEKT BEFEHLE ---
        
        func renameProject(project: Project, in client: Client, newName: String) {
            let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }
            
            // BUGFIX: `client.name`/`project.name` waren hier die ggf.
            // VERALTETEN, beim Aufruf übergebenen Struct-Werte. Wurde der
            // Kunde oder das Projekt zwischenzeitlich bereits umbenannt (der
            // Ordner auf der Festplatte trägt also schon einen anderen
            // Namen), suchte `renameProjectFolder` unter dem falschen, alten
            // Pfad – ein stiller No-Op, der Projektname im Programm hätte
            // sich trotzdem geändert, der Ordner auf der Festplatte aber
            // NICHT. Jetzt werden beide Namen frisch aus `clients` gelesen.
            let currentClientName = clients[clientIndex].name
            let currentProjectName = clients[clientIndex].projects[projectIndex].name
            
            guard !trimmedName.isEmpty, trimmedName != currentProjectName else { return }
            
            if FileSystemService.shared.renameProjectFolder(clientName: currentClientName, oldProjectName: currentProjectName, newProjectName: trimmedName) {
                clients[clientIndex].projects[projectIndex].name = trimmedName
            }
        }
        
        func deleteProject(project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }
            
            // BUGFIX: Aktuelle Namen statt der ggf. veralteten Struct-Werte
            // (siehe `renameProject`) – sonst würde bei zwischenzeitlicher
            // Umbenennung versucht, einen bereits nicht mehr existierenden
            // Projektordner zu löschen (stiller No-Op).
            let currentClientName = clients[clientIndex].name
            let currentProjectName = clients[clientIndex].projects[projectIndex].name
            let projectID = clients[clientIndex].projects[projectIndex].id
            let clientID = clients[clientIndex].id

            // GEÄNDERT (⌘Z, 2026-10-02): in den PAPIERKORB statt endgültig –
            // gleiche Begründung wie bei `deleteClient`. `nil` heißt: nichts
            // angefasst, das Projekt bleibt also stehen.
            guard let trashedFolder = FileSystemService.shared.trashProjectFolder(
                clientName: currentClientName,
                projectName: currentProjectName
            ) else { return }

            UndoService.shared.describe("Projekt »\(currentProjectName)« löschen")

            UndoService.shared.attachFileUndo(undo: {
                guard let restored = FileSystemService.shared.restoreFromTrash(trashedFolder) else {
                    return .failed("Der Projektordner war nicht mehr im Papierkorb.")
                }
                // ⚠️ Der Ordnername MUSS dem Projektnamen entsprechen.
                if restored.lastPathComponent != currentProjectName {
                    guard FileSystemService.shared.renameFile(at: restored, newBaseName: currentProjectName) != nil else {
                        return .failed("Der Projektordner kam unter anderem Namen zurück und ließ sich nicht umbenennen.")
                    }
                    return .partial("Der Ordner im Papierkorb hieß anders und wurde wieder auf »\(currentProjectName)« umbenannt.")
                }
                return .done
            }, redo: { [weak self] in
                guard let self else { return .failed("Nicht mehr erreichbar.") }
                guard FileSystemService.shared.trashProjectFolder(clientName: currentClientName, projectName: currentProjectName) != nil else {
                    return .failed("Der Projektordner ließ sich nicht erneut in den Papierkorb legen.")
                }
                guard let ci = self.clients.firstIndex(where: { $0.id == clientID }),
                      let pi = self.clients[ci].projects.firstIndex(where: { $0.id == projectID }) else {
                    return .failed("Das Projekt steht nicht mehr in der Liste.")
                }
                self.clients[ci].projects.remove(at: pi)
                self.removeMasterReferencesForProject(projectID: projectID, client: self.clients[ci])
                return .done
            })

            clients[clientIndex].projects.remove(at: projectIndex)
            // NEU (Stammdateien-Feature, GC-Hook): Alle Stammasset-
            // Referenzen, die auf DIESES Projekt zeigten, entfernen –
            // dessen komplette Dateien verschwinden ja mit dem
            // Projektordner (siehe MasterAsset.swift).
            removeMasterReferencesForProject(projectID: project.id, client: clients[clientIndex])
        }
        
        // NEU: Ändert das Datum eines Projekts (Grundlage für die
        // Kalendertag-Gruppierung/Sortierung in ProjectListView.groupedProjects).
        // Gleiches Muster wie `renameProject` – anders als dort aber KEINE
        // FileSystemService-Interaktion nötig, da das Datum nichts mit dem
        // Ordnernamen auf der Festplatte zu tun hat.
        func updateProjectDate(project: Project, in client: Client, newDate: Date) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }
            
            clients[clientIndex].projects[projectIndex].projectDate = newDate
        }
        
        // NEU: Schaltet den "Aktiv"-Status eines Projekts um (grüner
        // Hintergrund in ProjectListView). Ausgangspunkt ist bewusst
        // `effectiveIsActive` statt des rohen `isActive`-Felds, damit auch
        // ein bisher `nil` gesetztes (also implizit aktives) Projekt beim
        // ersten Klick korrekt auf `false` umschaltet, statt `nil -> true`
        // stehen zu bleiben.
        func toggleProjectActive(project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }
            
            let currentlyActive = clients[clientIndex].projects[projectIndex].effectiveIsActive
            clients[clientIndex].projects[projectIndex].isActive = !currentlyActive
        }

        // NEU (transfer.it-Upload-Feature): Persistiert den auf/zu-Zustand
        // des Upload-Panels (siehe `Project.transferPanelOpen`). Setzt
        // bewusst einen EXPLIZITEN Wert statt zu togglen: Die Wahrheit über
        // "offen/zu" liegt im laufenden Betrieb beim In-Memory-Service
        // (`TransferUploadManager`), hier wird nur nachgezogen. Der
        // Gleichheits-Guard verhindert überflüssige Schreibvorgänge – jede
        // Zuweisung an `clients` löst sonst den debounced Save aus.
        func setTransferPanelOpen(_ isOpen: Bool, project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else { return }

            guard clients[clientIndex].projects[projectIndex].transferPanelOpen != isOpen else { return }
            clients[clientIndex].projects[projectIndex].transferPanelOpen = isOpen
        }

        // NEU: Kunden per Drag & Drop in der Sidebar umsortieren
        // (angebunden über `.onMove` in SidebarView; SwiftUI übernimmt hier
        // bereits die komplette Drag-Erkennung, wir müssen nur noch das
        // Array umsortieren).
        func moveClients(fromOffsets: IndexSet, toOffset: Int) {
            clients.move(fromOffsets: fromOffsets, toOffset: toOffset)
        }

        // TOTER CODE (bewusst nicht gelöscht, siehe Kommentar bei
        // AssetRowView.swift für das analoge Muster): Seit der Umstellung
        // auf automatische Kalendertag-Gruppierung/-Sortierung nach
        // `projectDate` (siehe ProjectListView.groupedProjects) hat
        // manuelles Verschieben keinen sichtbaren Effekt mehr – die Liste
        // würde sich beim nächsten Render sofort wieder nach Datum
        // sortieren. Der zugehörige `.onMove`-Aufruf in ProjectListView
        // wurde entfernt; diese Funktion bleibt unbenutzt stehen, falls die
        // manuelle Sortierung doch mal wieder gebraucht wird.
        func moveProjects(in client: Client, fromOffsets: IndexSet, toOffset: Int) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
            clients[clientIndex].projects.move(fromOffsets: fromOffsets, toOffset: toOffset)
        }
    
    /// Gruppiert die angegebenen Asset-IDs in einen neuen Ordner.
        ///
        /// BUG 4 FIX: Arbeitet jetzt rekursiv (analog zu `deleteAssets`/
        /// `toggleFolderExpanded`) statt nur auf der obersten Ebene. Die
        /// `assetIDs` werden auf DERSELBEN Verschachtelungsebene gesucht:
        /// Sobald mindestens eine ID auf einer Ebene gefunden wird, wird
        /// AUSSCHLIESSLICH auf dieser Ebene gruppiert (die übrigen, dort
        /// nicht vorhandenen IDs werden ignoriert) und die Rekursion stoppt.
        /// Liegen IDs auf unterschiedlichen Ebenen verteilt, wird nur die
        /// zuerst gefundene (oberste) Ebene berücksichtigt — das entspricht
        /// dem in der UI ohnehin nur pro Ebene möglichen Auswahlverhalten
        /// (siehe Bug 5 Fix in ProjectDetailView).
        /// GEÄNDERT: Gibt jetzt die ID des neu erstellten Ordners zurück (statt
        /// `Void`), bzw. `nil`, falls nicht gruppiert werden konnte (z.B. Kunde/
        /// Projekt nicht mehr gefunden, oder keine der `assetIDs` mehr vorhanden).
        /// Der Aufrufer (siehe `ProjectDetailView.onGroup`) nutzt das, um direkt
        /// nach dem Erstellen automatisch den Umbenennen-Alert für den neuen
        /// Ordner zu öffnen.
        @discardableResult
        func groupAssetsIntoFolder(assetIDs: Set<UUID>, in project: Project, in client: Client) -> UUID? {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return nil
            }

            // NEU: Zufällige, im gesamten Projekt noch nicht verwendete
            // Ordnerfarbe für den neu entstehenden Ordner ermitteln – bewusst
            // vor der Rekursion einmalig berechnet, damit "bereits verwendet"
            // sich auf den kompletten Asset-Baum des Projekts bezieht (nicht
            // nur auf die Ebene, auf der gruppiert wird).
            let assignedColor = randomUnusedFolderColor(
                in: clients[clientIndex].projects[projectIndex].assets
            )

            // GEÄNDERT: Gibt jetzt die ID des neu erstellten Ordners zurück
            // (statt `Bool`), bzw. `nil`, falls auf keiner Ebene gruppiert wurde.
            func groupRecursively(in assets: inout [ProjectAsset]) -> UUID? {
                // 1. Prüfen, ob (mindestens einige) assetIDs auf dieser Ebene liegen
                let matchesHere = assets.filter { assetIDs.contains($0.id) }

                if !matchesHere.isEmpty {
                    // 2. Ersten Index ermitteln, um den neuen Ordner an dieser Stelle einzufügen
                    let firstIndex = assets.firstIndex(where: { assetIDs.contains($0.id) }) ?? 0

                    // 3. Name des Ordners = Titel des ersten Elements
                    let folderTitle = "\(matchesHere.first?.title ?? "Neuer") Ordner"

                    // 4. Ordner-Asset erstellen
                    let newFolder = ProjectAsset(
                        title: folderTitle,
                        type: .folder,
                        pathOrURL: "",
                        children: matchesHere,
                        isExpanded: true,
                        folderColor: assignedColor
                    )

                    // 5. Einzelne Assets aus dieser Ebene entfernen
                    assets.removeAll { assetIDs.contains($0.id) }

                    // 6. Ordner an der ursprünglichen Stelle einfügen
                    let safeInsertIndex = min(firstIndex, assets.count)
                    assets.insert(newFolder, at: safeInsertIndex)

                    return newFolder.id
                }

                // 7. Sonst in Kind-Ordnern rekursiv suchen
                for i in assets.indices {
                    if assets[i].type == .folder, assets[i].children != nil {
                        if let foundID = groupRecursively(in: &assets[i].children!) {
                            return foundID
                        }
                    }
                }
                return nil
            }

            return groupRecursively(in: &clients[clientIndex].projects[projectIndex].assets)
        }

        /// NEU: Sammelt rekursiv alle bereits vergebenen `folderColor`-Werte
        /// im übergebenen Asset-Baum ein (projekt-, nicht kunden- oder
        /// app-weit – der Aufrufer übergibt bewusst nur den Baum EINES
        /// Projekts).
        private func collectUsedFolderColors(in assets: [ProjectAsset]) -> Set<FolderColor> {
            var used: Set<FolderColor> = []
            for asset in assets {
                guard asset.type == .folder else { continue }
                if let color = asset.folderColor {
                    used.insert(color)
                }
                if let children = asset.children {
                    used.formUnion(collectUsedFolderColors(in: children))
                }
            }
            return used
        }

        /// NEU: Zieht eine zufällige, im übergebenen Asset-Baum noch nicht
        /// verwendete Ordnerfarbe aus der `FolderColor`-Palette. Ist die
        /// Palette bereits vollständig ausgeschöpft (mehr Ordner als
        /// Palettenfarben), wird stattdessen aus der kompletten Palette
        /// gezogen – Wiederholungen sind dann möglich, fallen aber bei so
        /// vielen Ordnern kaum noch auf.
        private func randomUnusedFolderColor(in assets: [ProjectAsset]) -> FolderColor {
            let used = collectUsedFolderColors(in: assets)
            let available = FolderColor.allCases.filter { !used.contains($0) }
            let pool = available.isEmpty ? FolderColor.allCases : available
            // Kann nur dann nil sein, wenn FolderColor.allCases leer wäre.
            return pool.randomElement() ?? .blue
        }

        /// Löst einen Ordner auf und schüttet die enthaltenen Assets an seiner Stelle aus.
        ///
        /// BUG 4 FIX: Arbeitet jetzt rekursiv, sodass auch verschachtelte
        /// Ordner (Ordner-in-Ordner) aufgelöst werden können, nicht nur
        /// solche auf der obersten Ebene.
        func ungroupFolder(folderID: UUID, in project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            func ungroupRecursively(in assets: inout [ProjectAsset]) -> Bool {
                if let folderIndex = assets.firstIndex(where: { $0.id == folderID }),
                   let children = assets[folderIndex].children {
                    // Ordner entfernen und Kinder an gleicher Stelle einfügen
                    assets.remove(at: folderIndex)
                    assets.insert(contentsOf: children, at: folderIndex)
                    return true
                }

                for i in assets.indices {
                    if assets[i].type == .folder, assets[i].children != nil {
                        if ungroupRecursively(in: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }

            _ = ungroupRecursively(in: &clients[clientIndex].projects[projectIndex].assets)
        }

        /// NEU: Sortiert den Inhalt (`children`) EINES Ordners – gefunden per
        /// `folderID`, egal auf welcher Verschachtelungstiefe – nach Namen
        /// oder nach Erstellungsdatum. Wird über das Kontextmenü eines
        /// Ordners in ProjectDetailView ausgelöst ("Nach Namen sortieren" /
        /// "Nach Erstellungsdatum sortieren", siehe MultiFileDragHelper).
        ///
        /// Rekursiv nach demselben Muster wie `ungroupFolder`/`groupRecursively`
        /// oben: Sucht den Ordner mit `folderID` auf jeder Ebene, sortiert bei
        /// Fund nur DESSEN direkte Kinder (nicht rekursiv in Unter-Ordner
        /// hinein – ein Unterordner bleibt also an seiner Position stehen,
        /// nur seine eigenen Kinder werden separat sortiert, falls man das
        /// Kontextmenü auch dort aufruft).
        ///
        /// - Namen: alphabetisch aufsteigend (A→Z), über
        ///   `localizedStandardCompare` – das entspricht der "natürlichen"
        ///   Finder-Sortierung (z.B. "Take 2" vor "Take 10").
        /// - Erstellungsdatum: neueste zuerst (Assets ohne Datum, siehe
        ///   `effectiveDateAdded`, landen konsequent am Ende).
        func sortFolderChildren(folderID: UUID, by sortType: AssetSortType, in project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            func sortRecursively(in assets: inout [ProjectAsset]) -> Bool {
                if let folderIndex = assets.firstIndex(where: { $0.id == folderID }),
                   assets[folderIndex].children != nil {
                    switch sortType {
                    case .name:
                        assets[folderIndex].children!.sort {
                            $0.title.localizedStandardCompare($1.title) == .orderedAscending
                        }
                    case .dateAdded:
                        assets[folderIndex].children!.sort {
                            $0.effectiveDateAdded > $1.effectiveDateAdded
                        }
                    }
                    return true
                }

                for i in assets.indices {
                    if assets[i].type == .folder, assets[i].children != nil {
                        if sortRecursively(in: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }

            _ = sortRecursively(in: &clients[clientIndex].projects[projectIndex].assets)
        }

        /// Schaltet den Einklapp-Zustand eines Ordners um
        func toggleFolderExpanded(folderID: UUID, in project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            func toggleRecursively(assets: inout [ProjectAsset]) -> Bool {
                for index in assets.indices {
                    if assets[index].id == folderID {
                        let currentState = assets[index].isExpanded ?? true
                        assets[index].isExpanded = !currentState
                        return true
                    }
                    if assets[index].type == .folder, assets[index].children != nil {
                        if toggleRecursively(assets: &assets[index].children!) {
                            return true
                        }
                    }
                }
                return false
            }

            _ = toggleRecursively(assets: &clients[clientIndex].projects[projectIndex].assets)
        }

        /// NEU: Verschiebt die angegebenen Assets an eine neue Position,
        /// direkt vor (`edge == .leading`) oder nach (`.trailing`) das
        /// Asset mit `targetAssetID`.
        ///
        /// Funktioniert über ALLE Verschachtelungsebenen hinweg: Die
        /// gezogenen Assets werden zunächst aus ihrer aktuellen Position
        /// entfernt (egal ob oberste Ebene oder tief in einem Ordner) und
        /// danach exakt auf der Ebene neu eingefügt, auf der sich
        /// `targetAssetID` befindet. Zieht man also z.B. ein Asset aus
        /// einem Ordner heraus und lässt es zwischen zwei Assets auf der
        /// obersten Ebene los, wandert es tatsächlich aus dem Ordner heraus.
        ///
        /// Bewusst als reine Model-Mutation gehalten (kein Drag-Kontext
        /// hier) – der Aufrufer (ProjectDetailView) entscheidet anhand des
        /// 1-Sekunden-Hover-Timers in MultiFileDragHelper, WANN diese
        /// Funktion aufgerufen wird.
        func moveAssets(assetIDs: Set<UUID>, targetAssetID: UUID, edge: AssetReorderEdge, in project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            // Ziel darf nicht Teil der zu verschiebenden Auswahl sein
            // (macht ohnehin keinen Sinn: "vor/nach sich selbst" einfügen).
            guard !assetIDs.contains(targetAssetID) else { return }

            // NEU (⌘Z, 2026-10-02): Verschieben ändert nur das Modell – der
            // Eintrag entsteht automatisch, hier nur der Titel.
            UndoService.shared.describe("Verschieben (\(assetIDs.count) \(assetIDs.count == 1 ? "Objekt" : "Objekte"))")

            // 1. Die zu verschiebenden Assets (inkl. eigener Kinder, falls
            // Ordner) rekursiv aus dem GESAMTEN Baum entfernen und dabei in
            // Baum-Traversierungsreihenfolge sammeln.
            func extractRecursively(from assets: inout [ProjectAsset]) -> [ProjectAsset] {
                var extracted: [ProjectAsset] = []
                var remaining: [ProjectAsset] = []

                for var asset in assets {
                    if assetIDs.contains(asset.id) {
                        extracted.append(asset)
                    } else {
                        if asset.type == .folder, asset.children != nil {
                            extracted.append(contentsOf: extractRecursively(from: &asset.children!))
                        }
                        remaining.append(asset)
                    }
                }

                assets = remaining
                return extracted
            }

            var rootAssets = clients[clientIndex].projects[projectIndex].assets
            let extractedAssets = extractRecursively(from: &rootAssets)

            guard !extractedAssets.isEmpty else { return }

            // 2. Ziel-Ebene (das Array, das targetAssetID enthält) finden
            // und die extrahierten Assets dort einfügen. Wichtig: Diese
            // Suche läuft auf `rootAssets` NACH der Entfernung, damit der
            // gefundene Index bereits die korrekte, bereinigte Position ist.
            func insertRecursively(_ items: [ProjectAsset], into assets: inout [ProjectAsset]) -> Bool {
                if let targetIndex = assets.firstIndex(where: { $0.id == targetAssetID }) {
                    let insertionIndex = edge == .leading ? targetIndex : targetIndex + 1
                    assets.insert(contentsOf: items, at: insertionIndex)
                    return true
                }

                for i in assets.indices {
                    if assets[i].type == .folder, assets[i].children != nil {
                        if insertRecursively(items, into: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }

            // Falls das Ziel nicht mehr gefunden wird (z.B. inzwischen
            // gelöscht), NICHTS verändern statt die Assets stillschweigend
            // zu verlieren.
            guard insertRecursively(extractedAssets, into: &rootAssets) else { return }

            clients[clientIndex].projects[projectIndex].assets = rootAssets
        }

        // NEU (Drag & Drop "in Ordner verschieben"): Analog zu
        // `moveAssets(...edge:...)` oben, fügt die extrahierten Assets aber
        // ans ENDE der `children` des Ziel-Ordners ein statt davor/danach in
        // dessen Elternebene. Wird von `MultiFileDragHelper` aufgerufen,
        // sobald beim internen Umsortieren die MITTLERE Zone einer
        // Ordner-Zeile getroffen wird (`AssetReorderEdge.into`).
        func moveAssets(assetIDs: Set<UUID>, intoFolderID: UUID, in project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            // Ziel-Ordner darf nicht Teil der zu verschiebenden Auswahl sein
            // ("in sich selbst rein" ergibt keinen Sinn).
            guard !assetIDs.contains(intoFolderID) else { return }

            // NEU (⌘Z, 2026-10-02): siehe `moveAssets(assetIDs:targetAssetID:edge:…)`.
            UndoService.shared.describe("In Ordner verschieben (\(assetIDs.count) \(assetIDs.count == 1 ? "Objekt" : "Objekte"))")

            // ZYKLUS-SCHUTZ: Der Ziel-Ordner darf auch kein NACHKOMME eines
            // der gezogenen Ordner sein – sonst würde ein Ordner in einen
            // seiner eigenen Unterordner verschoben, was einen zyklischen
            // (und damit beim Rendern/Speichern potenziell unendlichen) Baum
            // erzeugen würde. Sammelt dafür rekursiv alle IDs innerhalb der
            // gezogenen Auswahl (inkl. der Auswahl selbst) und bricht ab,
            // falls `intoFolderID` darunter auftaucht.
            func collectIDs(of assets: [ProjectAsset]) -> Set<UUID> {
                var result: Set<UUID> = []
                for asset in assets {
                    result.insert(asset.id)
                    if asset.type == .folder, let children = asset.children {
                        result.formUnion(collectIDs(of: children))
                    }
                }
                return result
            }

            func findAssets(withIDs ids: Set<UUID>, in assets: [ProjectAsset]) -> [ProjectAsset] {
                var found: [ProjectAsset] = []
                for asset in assets {
                    if ids.contains(asset.id) {
                        found.append(asset)
                    } else if asset.type == .folder, let children = asset.children {
                        found.append(contentsOf: findAssets(withIDs: ids, in: children))
                    }
                }
                return found
            }

            let draggedAssets = findAssets(withIDs: assetIDs, in: clients[clientIndex].projects[projectIndex].assets)
            let forbiddenIDs = collectIDs(of: draggedAssets)
            guard !forbiddenIDs.contains(intoFolderID) else { return }

            // 1. Die zu verschiebenden Assets rekursiv aus dem GESAMTEN Baum
            // entfernen (identische Hilfsfunktion wie in
            // `moveAssets(...edge:...)` oben).
            func extractRecursively(from assets: inout [ProjectAsset]) -> [ProjectAsset] {
                var extracted: [ProjectAsset] = []
                var remaining: [ProjectAsset] = []

                for var asset in assets {
                    if assetIDs.contains(asset.id) {
                        extracted.append(asset)
                    } else {
                        if asset.type == .folder, asset.children != nil {
                            extracted.append(contentsOf: extractRecursively(from: &asset.children!))
                        }
                        remaining.append(asset)
                    }
                }

                assets = remaining
                return extracted
            }

            var rootAssets = clients[clientIndex].projects[projectIndex].assets
            let extractedAssets = extractRecursively(from: &rootAssets)

            guard !extractedAssets.isEmpty else { return }

            // 2. Ziel-Ordner suchen und die extrahierten Assets ans Ende
            // seiner `children` anhängen. Läuft wie bei `insertRecursively`
            // oben NACH der Entfernung, damit ein Ordner, der selbst
            // innerhalb der Auswahl lag, hier gar nicht mehr gefunden werden
            // kann (durch den Guard oben ohnehin ausgeschlossen, aber so
            // bleibt die Reihenfolge konsistent mit `moveAssets(...edge:...)`).
            func insertIntoFolderRecursively(_ items: [ProjectAsset], assets: inout [ProjectAsset]) -> Bool {
                for i in assets.indices {
                    if assets[i].id == intoFolderID, assets[i].type == .folder {
                        var children = assets[i].children ?? []
                        children.append(contentsOf: items)
                        assets[i].children = children
                        return true
                    }
                    if assets[i].type == .folder, assets[i].children != nil {
                        if insertIntoFolderRecursively(items, assets: &assets[i].children!) {
                            return true
                        }
                    }
                }
                return false
            }

            // Falls der Ziel-Ordner nicht mehr gefunden wird (z.B.
            // inzwischen gelöscht/aufgelöst), NICHTS verändern statt die
            // Assets stillschweigend zu verlieren.
            guard insertIntoFolderRecursively(extractedAssets, assets: &rootAssets) else { return }

            clients[clientIndex].projects[projectIndex].assets = rootAssets
        }

        /// Löscht Assets oder geschachtelte Assets rekursiv anhand einer Liste von IDs
        func deleteAssets(assetIDs: Set<UUID>, from project: Project, in client: Client) {
            guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
                  let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
                return
            }

            // NEU (Stammdateien-Feature, GC-Hook): Sammelt VORHER rekursiv
            // ALLE IDs, die durch diese Löschung tatsächlich verschwinden –
            // inkl. der Kinder gelöschter Ordner, die selbst nicht in
            // `assetIDs` stehen, aber trotzdem mit entfernt werden.
            // Stammasset-Referenzen auf jede dieser IDs müssen mit
            // aufgeräumt werden (siehe MasterAsset.swift), sonst zeigen sie
            // danach ins Leere.
            let removedIDs = allAssetIDsIncludingDescendants(matching: assetIDs, in: clients[clientIndex].projects[projectIndex].assets)

            func removeRecursively(assets: inout [ProjectAsset]) {
                assets.removeAll { assetIDs.contains($0.id) }
                for index in assets.indices {
                    if assets[index].type == .folder, assets[index].children != nil {
                        removeRecursively(assets: &assets[index].children!)
                    }
                }
            }

            removeRecursively(assets: &clients[clientIndex].projects[projectIndex].assets)

            for removedID in removedIDs {
                removeAssetFromMasterAssets(assetID: removedID, client: clients[clientIndex])
            }
        }
}


extension ProjectManager {
    
    /// Wandelt eine Menge von Asset-IDs (Dateien, Links, Ordner) in eine flache Liste aller physischen Datei-URLs um.
    /// Nützlich für QuickLook oder Finder-Exporte.
    func resolveFileURLs(for assetIDs: Set<UUID>, in assets: [ProjectAsset]) -> [URL] {
        var urls: [URL] = []
        
        func collect(from list: [ProjectAsset]) {
            for asset in list {
                if assetIDs.contains(asset.id) {
                    // Falls die ID ein Ordner ist, holen wir alle geschachtelten URLs
                    urls.append(contentsOf: asset.allNestedFileURLs)
                } else if asset.type == .folder, let children = asset.children {
                    // Ordner selbst ist nicht markiert, aber evtl. ein Kind darin
                    collect(from: children)
                }
            }
        }
        
        collect(from: assets)
        return urls
    }

    /// Hilfsmethode, um ein einzelnes Asset anhand seiner ID tief im Baum zu finden
    func findAsset(by id: UUID, in assets: [ProjectAsset]) -> ProjectAsset? {
        for asset in assets {
            if asset.id == id { return asset }
            if asset.type == .folder, let children = asset.children {
                if let found = findAsset(by: id, in: children) {
                    return found
                }
            }
        }
        return nil
    }

    // NEU (Stammdateien-Feature, GC-Hook für `deleteAssets`): Ermittelt ALLE
    // Asset-IDs, die tatsächlich verschwinden, wenn jedes Asset mit einer ID
    // aus `ids` (und, falls es ein Ordner ist, rekursiv all seine Kinder)
    // aus `assets` entfernt wird – bildet exakt dieselbe Lösch-Logik ab wie
    // `deleteAssets.removeRecursively(...)`, nur als reine Lese-Funktion,
    // damit Stammasset-Referenzen VOR dem eigentlichen Löschen ermittelt
    // werden können.
    func allAssetIDsIncludingDescendants(matching ids: Set<UUID>, in assets: [ProjectAsset]) -> Set<UUID> {
        var result = Set<UUID>()

        func collectAllIDs(_ assets: [ProjectAsset]) {
            for asset in assets {
                result.insert(asset.id)
                if asset.type == .folder, let children = asset.children {
                    collectAllIDs(children)
                }
            }
        }

        func walk(_ assets: [ProjectAsset]) {
            for asset in assets {
                if ids.contains(asset.id) {
                    result.insert(asset.id)
                    if asset.type == .folder, let children = asset.children {
                        collectAllIDs(children)
                    }
                } else if asset.type == .folder, let children = asset.children {
                    walk(children)
                }
            }
        }

        walk(assets)
        return result
    }
}

// MARK: - Rechnungen (siehe Invoice.swift/InvoiceSettings.swift)

extension ProjectManager {

    // MARK: Zahlungsmethoden (Stammdaten)

    @discardableResult
    func addPaymentMethod(_ method: SavedPaymentMethod) -> SavedPaymentMethod {
        invoiceSettings.savedPaymentMethods.append(method)
        InvoiceSettingsStore.shared.save(invoiceSettings)
        return method
    }

    func updatePaymentMethod(_ method: SavedPaymentMethod) {
        guard let idx = invoiceSettings.savedPaymentMethods.firstIndex(where: { $0.id == method.id }) else { return }
        invoiceSettings.savedPaymentMethods[idx] = method
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    func deletePaymentMethod(_ method: SavedPaymentMethod) {
        invoiceSettings.savedPaymentMethods.removeAll { $0.id == method.id }
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    // MARK: Adressbuch (Stammdaten)
    // NEU: Exakt analog zu den Zahlungsmethoden-Methoden oben, nur eben
    // für das globale Adressbuch (`SavedAddress`).

    @discardableResult
    func addAddress(_ address: SavedAddress) -> SavedAddress {
        invoiceSettings.savedAddresses.append(address)
        InvoiceSettingsStore.shared.save(invoiceSettings)
        return address
    }

    func updateAddress(_ address: SavedAddress) {
        guard let idx = invoiceSettings.savedAddresses.firstIndex(where: { $0.id == address.id }) else { return }
        invoiceSettings.savedAddresses[idx] = address
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    func deleteAddress(_ address: SavedAddress) {
        invoiceSettings.savedAddresses.removeAll { $0.id == address.id }
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    // MARK: Rechnungsnummern

    // NEU: Global fortlaufend (über alle Kunden hinweg), Zähler startet
    // pro Jahr neu bei 1 (siehe Architektur-Entscheidung 3 im Feature-Plan).
    // Format: "JAHR-NNN", z.B. "2026-003".
    //
    // GEÄNDERT (Einstellungen, Abschnitt "Rechnungsnummern"): Das Jahr kommt
    // jetzt aus `invoiceNumberYear(for:)` und kann in den Einstellungen fest
    // vorgegeben werden – vorher war es immer das Kalenderjahr des
    // Rechnungsdatums.
    private func nextInvoiceNumber(referenceDate: Date) -> String {
        let year = invoiceNumberYear(for: referenceDate)
        let next = (invoiceSettings.invoiceCounters[year] ?? 0) + 1
        invoiceSettings.invoiceCounters[year] = next
        InvoiceSettingsStore.shared.save(invoiceSettings)
        return Self.formattedInvoiceNumber(year: year, counter: next)
    }

    /// "JAHR-NNN", z.B. "2026-003". Ausgelagert, damit Vorschau und echte
    /// Nummernvergabe nicht auseinanderlaufen können.
    ///
    /// GEÄNDERT (Einstellungen-Ausbau): Präfix, Stellenzahl und
    /// Trennzeichen kommen jetzt aus den Einstellungen (siehe
    /// `InvoiceDefaultSettings`). Vorher war das Format mit „%-03d“ und
    /// dem Bindestrich fest verdrahtet – wer z.B. „RE-2026-0003“ brauchte,
    /// hatte keine Möglichkeit dazu.
    ///
    /// Wichtig: Diese Umstellung gilt nur für NEU vergebene Nummern.
    /// Bereits gespeicherte Rechnungen behalten ihre Nummer unverändert –
    /// sonst würden nachträglich zwei Rechnungen dieselbe Nummer tragen.
    private static func formattedInvoiceNumber(year: String, counter: Int) -> String {
        let settings = AppSettingsStore.shared.data.invoices
        let digits = min(max(settings.numberDigits, 1), 8)
        let number = String(format: "%0\(digits)d", counter)
        return "\(settings.numberPrefix)\(year)\(settings.numberSeparator)\(number)"
    }

    // MARK: Rechnungsnummern (Einstellungen)

    /// Das Jahr, unter dem eine Rechnung mit diesem Datum nummeriert wird:
    /// das in den Einstellungen festgelegte Jahr, sonst das Kalenderjahr des
    /// Rechnungsdatums. Ein festgelegtes Jahr gilt bewusst auch dann, wenn das
    /// Rechnungsdatum in einem anderen Jahr liegt – genau dafür ist die
    /// Einstellung da (z.B. im Dezember schon Rechnungen für Januar schreiben).
    ///
    /// Bewusst als ZEICHENKETTE (nicht als Zahl): Sie ist gleichzeitig der
    /// Schlüssel des Zählers und das Präfix der Nummer – so können die beiden
    /// grundsätzlich nicht auseinanderlaufen.
    private func invoiceNumberYear(for referenceDate: Date) -> String {
        let manual = invoiceSettings.manualInvoiceYear
        if manual.count == 4, manual.allSatisfy(\.isNumber) { return manual }
        return String(Calendar.current.component(.year, from: referenceDate))
    }

    /// Das Jahr, unter dem GERADE nummeriert wird (für die Einstellungen und
    /// die dortige Vorschau).
    var invoiceNumberYear: String {
        invoiceNumberYear(for: Date())
    }

    /// Das fest eingestellte Jahr, leer wenn "automatisch".
    var manualInvoiceNumberYear: String {
        invoiceSettings.manualInvoiceYear
    }

    /// Jahr für die Nummerierung festlegen. Erwartet vier Ziffern – alles
    /// andere (auch ein leeres Feld) bedeutet "automatisch aus dem
    /// Rechnungsdatum". Die Prüfung sitzt bewusst HIER und nicht in der
    /// Ansicht: So kann kein unbrauchbares Jahr in die gespeicherten
    /// Einstellungen geraten, egal über welchen Weg es gesetzt wird.
    func setManualInvoiceNumberYear(_ rawValue: String) {
        let digits = rawValue.trimmingCharacters(in: .whitespaces).filter(\.isNumber)
        invoiceSettings.manualInvoiceYear = digits.count == 4 ? digits : ""
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    /// Zählerstand des Jahres. 0 bedeutet: Die nächste Rechnung bekommt 001.
    func invoiceCounter(forYear year: String) -> Int {
        invoiceSettings.invoiceCounters[year] ?? 0
    }

    /// Setzt den Zählerstand eines Jahres (0 = wieder bei 001 anfangen).
    /// Zählt NICHT selbst und legt keine Rechnung an – reine Einstellung.
    func setInvoiceCounter(_ value: Int, forYear year: String) {
        invoiceSettings.invoiceCounters[year] = max(0, value)
        InvoiceSettingsStore.shared.save(invoiceSettings)
    }

    /// Die Nummer, die als NÄCHSTE vergeben würde – reine Vorschau für die
    /// Einstellungen. Verändert nichts und speichert nichts.
    func previewNextInvoiceNumber() -> String {
        let year = invoiceNumberYear(for: Date())
        let next = (invoiceSettings.invoiceCounters[year] ?? 0) + 1
        return Self.formattedInvoiceNumber(year: year, counter: next)
    }

    // MARK: Rechnungen erstellen/löschen

    /// Erstellt eine neue Rechnung für `client`. Absender- und
    /// Zahlungsdaten werden als Snapshot übernommen (siehe
    /// Architektur-Entscheidung 2 im Feature-Plan) – spätere Änderungen an
    /// den Stammdaten oder der gewählten Zahlungsmethode wirken sich NICHT
    /// mehr auf bereits erstellte Rechnungen aus. `nil` bei leeren
    /// `lineItems` oder unbekanntem Kunden (z.B. zwischenzeitlich
    /// gelöscht).
    // GEÄNDERT (Adressbuch-Feature): `recipientAddress: String` durch die
    // drei strukturierten Felder ersetzt (siehe Invoice.swift/
    // InvoiceEditorView) – egal ob der Aufrufer sie manuell eingetippt
    // oder aus dem Adressbuch (`SavedAddress`) übernommen hat, hier kommt
    // in beiden Fällen einfach der aktuelle Inhalt der drei Textfelder an.
    @discardableResult
    func createInvoice(
        for client: Client,
        date: Date = Date(),
        serviceDate: Date?,
        recipientName: String,
        recipientStreet: String,
        recipientPostalCode: String,
        recipientCity: String,
        lineItems: [InvoiceLineItem],
        paymentMethod: SavedPaymentMethod,
        dueInDays: Int = 14,
        notes: String? = nil
    ) -> Invoice? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }
        guard !lineItems.isEmpty else { return nil }

        let invoice = Invoice(
            number: nextInvoiceNumber(referenceDate: date),
            date: date,
            serviceDate: serviceDate,
            recipientName: recipientName,
            recipientStreet: recipientStreet,
            recipientPostalCode: recipientPostalCode,
            recipientCity: recipientCity,
            issuerName: invoiceIssuerProfile.name,
            issuerStreet: invoiceIssuerProfile.street,
            issuerPostalCode: invoiceIssuerProfile.postalCode,
            issuerCity: invoiceIssuerProfile.city,
            lineItems: lineItems,
            paymentDetails: paymentMethod.asInvoicePaymentDetails,
            dueInDays: dueInDays,
            // NEU (Einstellungen-Ausbau): Der Umsatzsteuer-Hinweis kommt aus
            // den Einstellungen (siehe `InvoiceDefaultSettings.useVatNote`/
            // `.vatNote`) – vorher war hier immer der im Modell hinterlegte
            // Standardtext aktiv, ohne jede Möglichkeit, ihn abzuschalten
            // (für umsatzsteuerpflichtige Rechnungen war das schlicht
            // falsch).
            vatNote: AppSettingsStore.shared.data.invoices.useVatNote
                ? AppSettingsStore.shared.data.invoices.vatNote
                : nil,
            notes: notes
        )

        clients[clientIndex].invoices.append(invoice)
        // Für die nächste Rechnung dieses Kunden merken (siehe
        // Client.invoiceRecipientStreet etc.).
        clients[clientIndex].invoiceRecipientStreet = recipientStreet
        clients[clientIndex].invoiceRecipientPostalCode = recipientPostalCode
        clients[clientIndex].invoiceRecipientCity = recipientCity
        // NEU: Genauso den verwendeten Namen merken (siehe
        // Client.invoiceRecipientName) – damit `InvoiceEditorView` beim
        // nächsten Mal für diesen Kunden nicht wieder auf `client.name`
        // zurückfällt, falls der zuletzt tatsächlich verwendete
        // (bürgerliche) Name davon abweicht.
        clients[clientIndex].invoiceRecipientName = recipientName
        return invoice
    }

    /// NEU (Bezahlt-Status, 2026-10-02): Setzt den Bezahlt-Zustand einer
    /// Rechnung – und damit die Farbe in der Projektliste (rot = offen).
    ///
    /// Das ist ein ganz normaler Modellschreibvorgang: `clients.didSet`
    /// zeichnet ihn auf, ⌘Z nimmt ihn zurück.
    func setInvoicePaid(_ isPaid: Bool, invoice: Invoice, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let invoiceIndex = clients[clientIndex].invoices.firstIndex(where: { $0.id == invoice.id }),
              clients[clientIndex].invoices[invoiceIndex].isPaid != isPaid else { return }

        UndoService.shared.describe(isPaid ? "Rechnung \(invoice.number) als bezahlt" : "Rechnung \(invoice.number) als offen")
        clients[clientIndex].invoices[invoiceIndex].isPaid = isPaid
    }

    func deleteInvoice(invoice: Invoice, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        guard clients[clientIndex].invoices.contains(where: { $0.id == invoice.id }) else { return }
        clients[clientIndex].invoices.removeAll { $0.id == invoice.id }

        // NEU (⌘Z, 2026-10-02): Eine Rechnung ist nichts, was man aus Versehen
        // verlieren will. Das Modell zeichnet sich selbst auf
        // (siehe `clients.didSet`) – hier nur der Titel und der Hinweis.
        UndoService.shared.describe("Rechnung \(invoice.number) löschen")
        UndoService.shared.noteUndoAvailable("1 Rechnung gelöscht")
    }

    // MARK: Einnahmen OHNE Rechnung (siehe MoneyEntry.swift)

    /// NEU (Geld-eintragen-Feature): Erfasst einen Betrag, der ohne
    /// Rechnung eingenommen wurde (Fiverr bzw. Bargeld) – fest gebunden an
    /// sein Datum.
    ///
    /// GEÄNDERT: Die Währung ist jetzt ein eigener Parameter. Ohne Angabe
    /// gilt der Standard der Quelle (`MoneySource.defaultCurrency`), sie
    /// kann aber frei umgestellt werden – Quelle und Währung sind
    /// voneinander unabhängig. Getrennt gerechnet wird trotzdem: Maßgeblich
    /// ist immer `currency` (siehe `EarningsSummary.add(_:)`), es findet
    /// weiterhin KEINE Umrechnung statt.
    ///
    /// Rückgabe `nil` bei unbekanntem Kunden oder unbrauchbarem Betrag
    /// (≤ 0) – dieselbe "lieber nichts tun als etwas Falsches speichern"-
    /// Haltung wie in `createInvoice`.
    @discardableResult
    func addMoneyEntry(
        to client: Client,
        date: Date,
        amount: Double,
        source: MoneySource,
        currency: MoneyCurrency? = nil,
        note: String? = nil
    ) -> MoneyEntry? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }
        guard amount > 0, amount.isFinite else { return nil }

        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = MoneyEntry(
            date: date,
            amount: amount,
            source: source,
            currency: currency ?? source.defaultCurrency,
            note: (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote
        )
        clients[clientIndex].moneyEntries.append(entry)
        return entry
    }

    /// NEU: Ersetzt einen bereits erfassten Eintrag (z.B. um ein falsches
    /// Datum, einen falschen Betrag oder die falsche Währung zu korrigieren).
    /// Quelle und Währung werden beide übernommen – eine bewusst in Euro
    /// erfasste Fiverr-Einnahme bleibt also auch beim Bearbeiten in Euro.
    func updateMoneyEntry(
        _ entry: MoneyEntry,
        in client: Client,
        date: Date,
        amount: Double,
        source: MoneySource,
        currency: MoneyCurrency,
        note: String?
    ) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let entryIndex = clients[clientIndex].moneyEntries.firstIndex(where: { $0.id == entry.id }),
              amount > 0, amount.isFinite else { return }

        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        clients[clientIndex].moneyEntries[entryIndex].date = date
        clients[clientIndex].moneyEntries[entryIndex].amount = amount
        clients[clientIndex].moneyEntries[entryIndex].source = source
        clients[clientIndex].moneyEntries[entryIndex].currency = currency
        clients[clientIndex].moneyEntries[entryIndex].note = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote
    }

    func deleteMoneyEntry(_ entry: MoneyEntry, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        guard clients[clientIndex].moneyEntries.contains(where: { $0.id == entry.id }) else { return }
        clients[clientIndex].moneyEntries.removeAll { $0.id == entry.id }

        // NEU (⌘Z, 2026-10-02): gleicher Weg wie bei der Rechnung – das Modell
        // zeichnet sich selbst auf.
        UndoService.shared.describe("Geldeintrag löschen")
        UndoService.shared.noteUndoAvailable("1 Geldeintrag gelöscht")
    }
}

// MARK: - Projekt-Timer (siehe ProjectTimerSet.swift + ProjectTimerView)

extension ProjectManager {

    /// Startet den Timer eines Projekts (setzt `timerRunningSince` auf jetzt).
    /// No-Op, falls der Timer bereits läuft – verhindert, dass ein
    /// versehentlicher Doppel-Klick auf "Start" den Startzeitpunkt
    /// überschreibt und dadurch bereits verstrichene Zeit verloren geht.
    func startTimer(project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
              clients[clientIndex].projects[projectIndex].timerRunningSince == nil else {
            return
        }
        clients[clientIndex].projects[projectIndex].timerRunningSince = Date()
        // NEU (2026-10-03): Ein laufender Timer ist nie „von der Automatik
        // angehalten“ – siehe `Project.timerPausedByAutomation`. Wird auch
        // beim VON HAND gestarteten Timer gelöscht, damit die Automatik ihn
        // nicht später für ihre eigene Pause hält und wieder anwirft.
        clients[clientIndex].projects[projectIndex].timerPausedByAutomation = false
    }

    /// Pausiert den laufenden Timer eines Projekts: Das aktuell offene
    /// Zeitfenster (`timerRunningSince` bis jetzt) wird als fertiges
    /// `ProjectTimerSet` an `timerSets` angehängt, danach wird
    /// `timerRunningSince` wieder auf `nil` gesetzt. No-Op, falls der Timer
    /// gar nicht läuft.
    ///
    /// Sets unter 1 Sekunde Dauer (z.B. versehentlicher Start-Pause-Doppelklick)
    /// werden bewusst NICHT gespeichert, um die "Sets anzeigen"-Liste nicht
    /// mit bedeutungslosen Mini-Einträgen zu füllen.
    ///
    /// - Parameter byAutomation: NEU (2026-10-03): `true`, wenn die
    ///   Automatik-Erkennung anhält (Leerlauf oder Wechsel in ein
    ///   unbeobachtetes Programm) – nur dann darf sie die Sitzung später von
    ///   selbst fortsetzen (siehe `Project.timerPausedByAutomation`).
    func pauseTimer(project: Project, in client: Client, byAutomation: Bool = false) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
              let runningSince = clients[clientIndex].projects[projectIndex].timerRunningSince else {
            return
        }
        let newSet = ProjectTimerSet(start: runningSince, end: Date())
        if newSet.duration >= 1 {
            clients[clientIndex].projects[projectIndex].timerSets.append(newSet)
        }
        clients[clientIndex].projects[projectIndex].timerRunningSince = nil
        clients[clientIndex].projects[projectIndex].timerPausedByAutomation = byAutomation
    }

    /// NEU (Wunsch 2026-10-12): Ein MANUELLES Startsignal für einen Projekt-Timer
    /// – und die Automatik wird dabei wieder EINGESCHALTET.
    ///
    /// ⚠️ DIE REGEL, die hier umgesetzt ist (so gewünscht):
    ///  * Ein manueller Start (Klick auf den Timer, Kontextmenü „Start“, der
    ///    Doppelklick auf ein Projekt in der Liste) heißt: „jetzt wird an diesem
    ///    Projekt gearbeitet" – die Automatik gehört dazu und wird angeschaltet.
    ///  * Ein manuelles Anhalten (`pauseTimerManually`) schaltet sie dagegen AUS.
    ///  * Die Automatik SELBST ruft diese Funktionen nie auf: Sie startet und
    ///    pausiert über `startTimer`/`pauseTimer(byAutomation: true)` und lässt
    ///    die Einstellung damit unberührt – sonst würde sie sich beim ersten
    ///    Programmwechsel selbst abschalten.
    ///  * Der Doppelklick auf ein Projekt läuft über `startProjectWorkflow` und
    ///    schaltet die Automatik ebenfalls an (dieselbe Absicht, anderer Weg).
    func startTimerManually(project: Project, in client: Client) {
        startTimer(project: project, in: client)
        setTimerAutomatic(true, project: project, in: client)
    }

    /// NEU (Wunsch 2026-10-12): Ein MANUELLES Anhalten – und die Automatik wird
    /// dabei AUSGESCHALTET (siehe `startTimerManually` für die ganze Regel).
    ///
    /// WOFÜR: Wer den laufenden Timer von Hand anhält (Klick auf den Timer,
    /// Kontextmenü „Pause", „Timer stoppen" im Menüleisten-Symbol), der sagt
    /// damit „für dieses Projekt läuft die Automatik jetzt nicht mehr" – ohne
    /// diesen Schritt hätte die Automatik den Timer beim nächsten
    /// Programmwechsel sofort wieder gestartet, und das Anhalten wäre wirkungslos.
    ///
    /// Die Einstellung bleibt danach aus, bis der Nutzer den Timer wieder
    /// startet (siehe `startTimerManually`) – sie wird auch nicht beim
    /// Programmstart zurückgesetzt, weil dort ohnehin ALLE Automatiken
    /// abgeschaltet werden (`disableAllTimerAutomations`).
    func pauseTimerManually(project: Project, in client: Client) {
        pauseTimer(project: project, in: client)
        setTimerAutomatic(false, project: project, in: client)
    }

    /// NEU (Einstellungen-Ausbau): Hält ALLE gerade laufenden Projekt-Timer
    /// an. Wird beim Beenden der App aufgerufen (siehe `AppDelegate`), wenn
    /// die zugehörige Einstellung eingeschaltet ist.
    ///
    /// WARUM DAS NÖTIG IST: Ein laufender Timer speichert nur seinen
    /// STARTZEITPUNKT (`timerRunningSince`), nicht die verstrichene Zeit –
    /// die wird bei jeder Anzeige bis „jetzt" nachgerechnet. Ohne dieses
    /// Anhalten würde ein Timer nach einem Neustart die gesamte Zwischenzeit
    /// mitzählen, in der die App gar nicht lief. Der Fehler fiele erst Tage
    /// später auf, und die Zeit ließe sich dann nicht mehr rekonstruieren.
    ///
    /// Bewusst zuerst alle betroffenen Paare EINSAMMELN und dann anhalten:
    /// `pauseTimer` verändert selbst `clients`. Die Indizes bleiben dabei
    /// zwar gültig (es wird nur innerhalb des Projekts geschrieben, nichts
    /// eingefügt oder entfernt), aber sich darauf zu verlassen wäre eine
    /// unnötige Kopplung an das Innenleben von `pauseTimer`.
    func pauseAllRunningTimers() {
        let running: [(client: Client, project: Project)] = clients.flatMap { client in
            client.projects
                .filter(\.isTimerRunning)
                .map { (client: client, project: $0) }
        }
        for entry in running {
            pauseTimer(project: entry.project, in: entry.client)
        }
    }

    /// Setzt den Timer eines Projekts komplett zurück: löscht alle
    /// abgeschlossenen Sets UND beendet ein eventuell gerade laufendes Set
    /// ersatzlos (ohne es vorher noch zu speichern). Die Warn-Bestätigung
    /// dafür gehört in die View (siehe ProjectTimerView, analog zum
    /// bestehenden Lösch-Alert in ProjectListView) – diese Methode führt den
    /// Reset ohne weitere Rückfrage aus.
    func resetTimer(project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return
        }
        clients[clientIndex].projects[projectIndex].timerSets.removeAll()
        clients[clientIndex].projects[projectIndex].timerRunningSince = nil
    }

    /// Schaltet die Automatik-Erkennung für dieses Projekt an/aus (siehe
    /// `Project.timerAutomaticEnabled`/`.effectiveTimerAutomaticEnabled`).
    func toggleTimerAutomatic(project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return
        }
        let current = clients[clientIndex].projects[projectIndex].effectiveTimerAutomaticEnabled
        setTimerAutomatic(!current, project: project, in: client)
    }

    /// NEU (Wunsch 2026-10-03): Setzt die Automatik AUSDRÜCKLICH auf AN oder AUS.
    ///
    /// ⚠️ WARUM ES DAS ZUSÄTZLICH ZUM UMSCHALTER GIBT: Ein Ablauf wie der
    /// Doppelklick in der Projektliste will sie nur EINSCHALTEN – er weiß nicht,
    /// wie sie gerade steht, und ein „Umschalten“ würde sie in einem bereits
    /// vorbereiteten Projekt versehentlich abdrehen.
    func setTimerAutomatic(_ enabled: Bool, project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return
        }
        // Nur schreiben, wenn sich wirklich etwas ändert: Sonst entstünde im
        // Rückgängig-Stapel ein Schritt ohne Inhalt (siehe `UndoService`).
        guard clients[clientIndex].projects[projectIndex].timerAutomaticEnabled != enabled else { return }
        clients[clientIndex].projects[projectIndex].timerAutomaticEnabled = enabled
    }

    /// Löscht ein einzelnes, bereits abgeschlossenes Set (siehe
    /// "Sets anzeigen"-Feature) – z.B. wenn der Timer versehentlich gestartet
    /// wurde und man sich in dieser Zeitspanne nachweislich nicht mit dem
    /// Projekt beschäftigt hat.
    func deleteTimerSet(setID: UUID, from project: Project, in client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return
        }
        clients[clientIndex].projects[projectIndex].timerSets.removeAll { $0.id == setID }
    }

    /// NEU: Verändert Start- und Endzeit eines bereits abgeschlossenen Sets
    /// nachträglich (siehe "Sets anzeigen" -> "Bearbeiten...",
    /// `TimerSetEditorView`). Anders als `deleteTimerSet` gibt es hier eine
    /// Validierung: `newEnd` muss NACH `newStart` liegen, sonst wird die
    /// Änderung ignoriert (No-Op) – ein Set mit negativer/Null-Dauer würde
    /// `ProjectTimerSet.duration` und darauf aufbauend
    /// `Project.timerTotalDuration` verfälschen. Die eigentliche
    /// UI-Validierung (Speichern-Button deaktivieren) übernimmt
    /// `TimerSetEditorView`; diese Methode validiert zusätzlich selbst,
    /// falls sie je von anderer Stelle aus aufgerufen werden sollte.
    func updateTimerSet(setID: UUID, in project: Project, client: Client, newStart: Date, newEnd: Date) {
        guard newEnd > newStart,
              let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
              let setIndex = clients[clientIndex].projects[projectIndex].timerSets.firstIndex(where: { $0.id == setID }) else {
            return
        }
        clients[clientIndex].projects[projectIndex].timerSets[setIndex].start = newStart
        clients[clientIndex].projects[projectIndex].timerSets[setIndex].end = newEnd
    }
}

// MARK: - Stammdateien (clientweite Referenz-Assets, siehe MasterAsset.swift)

// NEU (Stammdateien-Feature, Punkt 2 des Feature-Plans): Reine
// Lesefunktionen auf `client.masterAssetItems` – ohne UI isoliert testbar.
// Mutationen (Hinzufügen/Entfernen/Verschieben/GC) folgen als eigener
// Schritt (Abschnitt 3 des Feature-Plans), bewusst noch nicht Teil dieser
// Extension.
extension ProjectManager {

    /// Ob `assetID` irgendwo im clientweiten Stammasset-Baum referenziert
    /// wird (Wurzel-Ebene oder beliebig tief in virtuellen Stammordnern).
    /// Rekursiv nach demselben Muster wie `findAsset(by:in:)` oben, nur auf
    /// `[MasterAssetItem]` statt `[ProjectAsset]`.
    func isMasterAsset(_ assetID: UUID, in client: Client) -> Bool {
        func search(_ items: [MasterAssetItem]) -> Bool {
            for item in items {
                switch item {
                case .reference(let ref):
                    if ref.assetId == assetID { return true }
                case .folder(let folder):
                    if search(folder.items) { return true }
                }
            }
            return false
        }
        return search(client.masterAssetItems)
    }

    /// Löst eine Referenz zum tatsächlichen `ProjectAsset` auf. Gibt `nil`
    /// zurück, falls Ursprungsprojekt oder -asset zwischenzeitlich gelöscht
    /// wurden (siehe geplante Garbage Collection, Abschnitt 3.5 des
    /// Feature-Plans – tritt im Normalbetrieb praktisch nie auf, hier
    /// defensiv behandelt statt force-unwrapped, damit die UI später
    /// verwaiste Referenzen sauber grau/durchgestrichen darstellen kann
    /// statt abzustürzen).
    func resolvedMasterAsset(for reference: MasterAssetReference, in client: Client) -> ProjectAsset? {
        guard let originProject = client.projects.first(where: { $0.id == reference.projectId }) else {
            return nil
        }
        return findAsset(by: reference.assetId, in: originProject.assets)
    }

    /// Alle Asset-IDs, die irgendwo im Stammasset-Baum referenziert sind –
    /// wird künftig von `ProjectDetailView.displayedAssets(currentProject:)`
    /// benutzt, um diese Assets aus der normalen Anzeige herauszufiltern
    /// (sie erscheinen dann nur noch im Stammasset-Bereich). Als `Set`
    /// statt Einzel-Lookups über `isMasterAsset`, da `displayedAssets` bei
    /// jedem `body`-Durchlauf aufgerufen wird und ein einzelner
    /// Set-Vergleich pro Asset günstiger ist als N rekursive Baum-Suchen.
    func allMasterAssetIDs(in client: Client) -> Set<UUID> {
        func collect(_ items: [MasterAssetItem]) -> Set<UUID> {
            items.reduce(into: Set<UUID>()) { result, item in
                switch item {
                case .reference(let ref):
                    result.insert(ref.assetId)
                case .folder(let folder):
                    result.formUnion(collect(folder.items))
                }
            }
        }
        return collect(client.masterAssetItems)
    }
}

// MARK: - Stammdateien (Mutationen, siehe Feature-Plan Abschnitt 3)

// NEU (Stammdateien-Feature, Punkt 3 des Feature-Plans): Alle Mutationen
// folgen dem bestehenden Muster: `clients`-Array direkt mutieren (löst über
// `didSet` automatisch den debounced Save aus, siehe Kopf der Datei – KEIN
// manueller Save-Aufruf nötig).
extension ProjectManager {

    // MARK: 3.1 Einzelne Referenz hinzufügen/entfernen

    func addAssetToMasterAssets(assetID: UUID, project: Project, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              !isMasterAsset(assetID, in: clients[clientIndex]) else { return }
        clients[clientIndex].masterAssetItems.append(
            .reference(MasterAssetReference(projectId: project.id, assetId: assetID))
        )
    }

    /// Entfernt NUR die Referenz – die physische Datei und ihr
    /// `ProjectAsset`-Eintrag im Ursprungsprojekt bleiben unangetastet.
    /// Wird auch von den Garbage-Collection-Hooks (Abschnitt 3.5) benutzt,
    /// wenn das referenzierte Asset selbst gelöscht wird.
    func removeAssetFromMasterAssets(assetID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        removeMasterReferenceRecursively(assetID: assetID, from: &clients[clientIndex].masterAssetItems)
    }

    private func removeMasterReferenceRecursively(assetID: UUID, from items: inout [MasterAssetItem]) {
        items.removeAll {
            if case .reference(let ref) = $0 { return ref.assetId == assetID }
            return false
        }
        for i in items.indices {
            if case .folder(var folder) = items[i] {
                removeMasterReferenceRecursively(assetID: assetID, from: &folder.items)
                items[i] = .folder(folder)
            }
        }
    }

    // MARK: 3.2 Virtuelle Stammordner

    func createMasterAssetFolder(name: String, client: Client) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        clients[clientIndex].masterAssetItems.append(.folder(MasterAssetFolder(name: trimmedName)))
    }

    func renameMasterAssetFolder(folderID: UUID, newName: String, client: Client) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }

        // NEU (⌘Z, 2026-10-02): Ein Stammasset-Ordner ist eine reine
        // Bezeichnung – es wird keine Datei angefasst, das Modell zeichnet sich
        // selbst auf (siehe `clients.didSet`). Hier nur der Titel.
        UndoService.shared.describe("Stammasset-Ordner umbenennen")
        _ = renameMasterAssetFolderRecursively(folderID: folderID, newName: trimmedName, in: &clients[clientIndex].masterAssetItems)
    }

    /// Was sich geändert hat, in Worten – der Titel des Rückgängig-Schritts,
    /// wenn die auslösende Funktion keinen eigenen gesetzt hat (`describe`).
    ///
    /// ⚠️ BEWUSST GROB UND NUR BEI BEDARF GERECHNET: Der Vergleich läuft erst,
    /// wenn der Titel wirklich gebraucht wird (siehe
    /// `UndoService.ModelChange.summary`), und er sucht die ERSTE erkennbare
    /// Änderung, nicht alle. Für die Anzeige genügt „Projekt »Urlaub« angelegt"
    /// – die vollständigen Daten stecken ohnehin im Schritt selbst.
    static func changeSummary(from old: [Client], to new: [Client]) -> String {
        // 1. Kunde angelegt oder gelöscht?
        if new.count > old.count,
           let added = new.first(where: { candidate in !old.contains(where: { $0.id == candidate.id }) }) {
            return "Kunde »\(added.name)« angelegt"
        }
        if new.count < old.count,
           let gone = old.first(where: { candidate in !new.contains(where: { $0.id == candidate.id }) }) {
            return "Kunde »\(gone.name)« gelöscht"
        }

        // 2. Projekt angelegt oder gelöscht?
        for client in new {
            guard let oldClient = old.first(where: { $0.id == client.id }) else { continue }
            if client.projects.count > oldClient.projects.count,
               let added = client.projects.first(where: { candidate in !oldClient.projects.contains(where: { $0.id == candidate.id }) }) {
                return "Projekt »\(added.name)« angelegt"
            }
            if client.projects.count < oldClient.projects.count,
               let gone = oldClient.projects.first(where: { candidate in !client.projects.contains(where: { $0.id == candidate.id }) }) {
                return "Projekt »\(gone.name)« gelöscht"
            }
        }

        // 3. Innerhalb eines Projekts: Dateien, Arbeitszeiten, Reihenfolge.
        for client in new {
            guard let oldClient = old.first(where: { $0.id == client.id }) else { continue }
            for project in client.projects {
                guard let oldProject = oldClient.projects.first(where: { $0.id == project.id }) else { continue }
                let newCount = assetCount(in: project.assets)
                let oldCount = assetCount(in: oldProject.assets)
                if newCount != oldCount {
                    let difference = abs(newCount - oldCount)
                    return "\(project.name): \(difference) Datei\(difference == 1 ? "" : "en") \(newCount > oldCount ? "hinzugefügt" : "entfernt")"
                }
                if project.timerSets.count != oldProject.timerSets.count { return "Arbeitszeit in »\(project.name)«" }
                if project.assets != oldProject.assets { return "»\(project.name)« umsortiert" }
            }

            // 4. Rechnungen, Geldeinträge, Stammassets, Pinnwand, Name.
            if client.invoices.count != oldClient.invoices.count {
                return client.invoices.count > oldClient.invoices.count ? "Rechnung angelegt" : "Rechnung gelöscht"
            }
            if client.moneyEntries.count != oldClient.moneyEntries.count {
                return client.moneyEntries.count > oldClient.moneyEntries.count ? "Geldeintrag angelegt" : "Geldeintrag gelöscht"
            }
            if client.masterAssetItems.count != oldClient.masterAssetItems.count { return "Stammassets" }
            if client.pinboard != oldClient.pinboard { return "Pinnwand von »\(client.name)«" }
            if client.name != oldClient.name { return "Kunde umbenannt" }
            if client.invoices != oldClient.invoices { return "Rechnung bearbeitet" }
            if client.moneyEntries != oldClient.moneyEntries { return "Geldeintrag bearbeitet" }
            if client.masterAssetItems != oldClient.masterAssetItems { return "Stammassets" }
            if client.tags != oldClient.tags { return "Kunde »\(client.name)«" }
            if client.iconPath != oldClient.iconPath { return "Kundensymbol »\(client.name)«" }
        }
        return "Änderung"
    }

    /// Anzahl aller Assets eines Baums (auch die in Ordnern).
    private static func assetCount(in assets: [ProjectAsset]) -> Int {
        assets.reduce(0) { total, asset in
            total + 1 + assetCount(in: asset.children ?? [])
        }
    }

    /// Der AKTUELLE Asset-Baum eines Projekts (oder `nil`).
    func assets(projectID: UUID, clientID: UUID) -> [ProjectAsset]? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == clientID }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == projectID }) else {
            return nil
        }
        return clients[clientIndex].projects[projectIndex].assets
    }

    /// Setzt Pfad und Titel eines DATEI-Assets neu – für die Rücknahme, wenn
    /// eine aus dem Papierkorb geholte Datei unter einem anderen Namen liegt
    /// (der alte Platz war belegt) oder beim Umbenennen einen anderen Namen
    /// bekommen hat.
    ///
    /// ⚠️ `pathOrURL` bleibt RELATIV (der Ordneranteil des bisherigen Eintrags
    /// wird übernommen, nur der Dateiname wird ersetzt) – siehe die ausführliche
    /// Begründung in `renameAsset`.
    func patchAssetFileName(assetID: UUID, projectID: UUID, clientID: UUID, fileName: String) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == clientID }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == projectID }) else {
            return
        }
        // ⚠️ GEÄNDERT (Bugfix 2026-10-02): Vorher wurde der Pfad über
        // `resolvedURL` gebaut und als VOLLER Pfad gespeichert. Bei einem
        // relativen `pathOrURL` entstand daraus `/newname.mov` (Wurzel des
        // Dateisystems statt Projektordner) – der Eintrag zeigte danach
        // nirgends hin, und der Ordnerabgleich hätte die Datei als „unbekannt"
        // ein zweites Mal angelegt.
        let oldPath = findAsset(by: assetID, in: clients[clientIndex].projects[projectIndex].assets)?.pathOrURL
        let newPath = oldPath.map { Self.replacingFileName(in: $0, with: fileName) }

        _ = mutateAsset(id: assetID, in: &clients[clientIndex].projects[projectIndex].assets) { asset in
            if let newPath { asset.pathOrURL = newPath }
            // ⚠️ Der TITEL folgt dem echten Dateinamen – die Regel „Listenname
            // = Dateiname" gilt auch nach einem Rückgängigmachen.
            asset.title = (fileName as NSString).deletingPathExtension
        }
    }

    /// Ersetzt in einem Asset-Pfad (`pathOrURL`, immer relativ zum Projektordner)
    /// NUR den Dateinamen – der Ordneranteil bleibt, wie er war.
    ///
    /// ⚠️ WARUM ES DIESEN HELFER GIBT: Ein Umbenennen darf `pathOrURL` NICHT in
    /// einen absoluten Pfad verwandeln. Der Ordnerabgleich vergleicht
    /// `allFilePathOrURLsRecursively()` (also die `pathOrURL`-Werte) mit den
    /// DATEINAMEN im Projektordner – ein absoluter Pfad passt auf keinen davon
    /// und die Datei würde beim nächsten Abgleich als „neu" ein zweites Mal
    /// eingetragen (Duplikat-Asset).
    private static func replacingFileName(in pathOrURL: String, with fileName: String) -> String {
        let directoryPart = (pathOrURL as NSString).deletingLastPathComponent
        return directoryPart.isEmpty ? fileName : "\(directoryPart)/\(fileName)"
    }

    @discardableResult
    private func renameMasterAssetFolderRecursively(folderID: UUID, newName: String, in items: inout [MasterAssetItem]) -> Bool {
        for i in items.indices {
            if case .folder(var folder) = items[i], folder.id == folderID {
                folder.name = newName
                items[i] = .folder(folder)
                return true
            }
            if case .folder(var folder) = items[i] {
                if renameMasterAssetFolderRecursively(folderID: folderID, newName: newName, in: &folder.items) {
                    items[i] = .folder(folder)
                    return true
                }
            }
        }
        return false
    }

    /// Löscht NUR den virtuellen Ordner + seine Referenzen (rekursiv) – die
    /// referenzierten echten Dateien bleiben in ihren Ursprungsprojekten
    /// erhalten. Der Bestätigungsdialog in der UI muss das explizit
    /// klarstellen (siehe Feature-Plan Abschnitt 5.4c), sonst befürchtet
    /// der Nutzer fälschlich einen Datenverlust.
    func deleteMasterAssetFolder(folderID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        removeMasterFolderRecursively(folderID: folderID, from: &clients[clientIndex].masterAssetItems)
    }

    private func removeMasterFolderRecursively(folderID: UUID, from items: inout [MasterAssetItem]) {
        items.removeAll {
            if case .folder(let folder) = $0 { return folder.id == folderID }
            return false
        }
        for i in items.indices {
            if case .folder(var folder) = items[i] {
                removeMasterFolderRecursively(folderID: folderID, from: &folder.items)
                items[i] = .folder(folder)
            }
        }
    }

    /// NEU (Ein-/Ausklappen von Stammordnern): Schaltet den Einklapp-
    /// Zustand EINES Stammordners um – exaktes Gegenstück zu
    /// `toggleFolderExpanded(folderID:in:in:)` oben, nur eben auf dem
    /// clientweiten `masterAssetItems`-Baum statt auf `Project.assets`
    /// (kein `project`-Parameter nötig, der Stammasset-Baum ist ja pro
    /// Client global statt pro Projekt).
    func toggleMasterAssetFolderExpanded(folderID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        _ = toggleMasterAssetFolderExpandedRecursively(folderID: folderID, in: &clients[clientIndex].masterAssetItems)
    }

    @discardableResult
    private func toggleMasterAssetFolderExpandedRecursively(folderID: UUID, in items: inout [MasterAssetItem]) -> Bool {
        for i in items.indices {
            if case .folder(var folder) = items[i], folder.id == folderID {
                let currentState = folder.isExpanded ?? true
                folder.isExpanded = !currentState
                items[i] = .folder(folder)
                return true
            }
            if case .folder(var folder) = items[i] {
                if toggleMasterAssetFolderExpandedRecursively(folderID: folderID, in: &folder.items) {
                    items[i] = .folder(folder)
                    return true
                }
            }
        }
        return false
    }

    // MARK: Interne Such-/Update-Helfer (für 3.3/3.4)

    private func findMasterFolder(_ folderID: UUID, in items: [MasterAssetItem]) -> MasterAssetFolder? {
        for item in items {
            switch item {
            case .folder(let folder):
                if folder.id == folderID { return folder }
                if let found = findMasterFolder(folderID, in: folder.items) { return found }
            case .reference:
                continue
            }
        }
        return nil
    }

    private func findMasterReference(assetID: UUID, in items: [MasterAssetItem]) -> MasterAssetReference? {
        for item in items {
            switch item {
            case .reference(let ref):
                if ref.assetId == assetID { return ref }
            case .folder(let folder):
                if let found = findMasterReference(assetID: assetID, in: folder.items) { return found }
            }
        }
        return nil
    }

    private func updateMasterReference(assetID: UUID, in items: inout [MasterAssetItem], _ update: (inout MasterAssetReference) -> Void) {
        for i in items.indices {
            switch items[i] {
            case .reference(var ref):
                if ref.assetId == assetID {
                    update(&ref)
                    items[i] = .reference(ref)
                    return
                }
            case .folder(var folder):
                updateMasterReference(assetID: assetID, in: &folder.items, update)
                items[i] = .folder(folder)
            }
        }
    }

    /// Entfernt ein Asset rekursiv aus einem Projekt-Asset-Baum – identisches
    /// Muster wie `deleteAssets.removeRecursively(...)` oben, nur für genau
    /// EINE ID statt eines ganzen `Set`.
    private func removeAssetRecursively(assetID: UUID, from assets: inout [ProjectAsset]) {
        assets.removeAll { $0.id == assetID }
        for i in assets.indices {
            if assets[i].type == .folder, assets[i].children != nil {
                removeAssetRecursively(assetID: assetID, from: &assets[i].children!)
            }
        }
    }

    /// Verschiebt die physische(n) Datei(en) EINES Assets von
    /// `fromProjectName` nach `toProjectName` und gibt die aktualisierte
    /// Kopie zurück (`nil` bei einem Disk-Fehler). `.link`-Assets sind reine
    /// Metadaten und werden unverändert durchgereicht. `.folder`-Assets sind
    /// selbst rein virtuell (siehe `ProjectFolderWatcher`-Kommentare) – ihre
    /// physischen Datei-Kinder liegen trotzdem direkt im Projektordner und
    /// müssen deshalb rekursiv mitverschoben werden, sonst blieben sie im
    /// alten Projektordner zurück, während der virtuelle Ordner im Modell
    /// bereits im neuen Projekt "ankommt".
    private func transferAssetFiles(_ asset: ProjectAsset, clientName: String,
                                    fromProjectName: String, toProjectName: String,
                                    move: Bool) -> (asset: ProjectAsset, transfers: [FileTransfer])? {
        guard let root = BookmarkService.shared.overallFolderURL,
              let source = FileSystemService.shared.projectFolderURL(clientName: clientName, projectName: fromProjectName),
              let destination = FileSystemService.shared.projectFolderURL(clientName: clientName, projectName: toProjectName)
        else { return nil }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            let plan = try AssetFileTransferPlan.prepare(asset, source: source, destination: destination, move: move)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try FileTransferBatch.perform(plan.transfers, move: move)
            return plan
        } catch {
            UndoService.shared.noteHint("Dateiübertragung fehlgeschlagen", detail: error.localizedDescription)
            return nil
        }
    }

    // MARK: 3.3 "In dieses Projekt verschieben" (Einzel-Asset)

    /// Verschiebt ein Stammasset physisch vom Ursprungsprojekt in
    /// `targetProject` und aktualisiert die Referenz entsprechend. Ab jetzt
    /// ist `targetProject` das neue Ursprungsprojekt – künftige neue
    /// Projekte dieses Kunden verlinken automatisch dorthin (da
    /// `masterAssetItems` unverändert überall gleich angezeigt wird, siehe
    /// Feature-Plan Abschnitt 0).
    /// GEÄNDERT (Feature "Asset per Drag & Drop in ein anderes Projekt
    /// verschieben"): Die komplette Verschiebe-Logik steckt jetzt in der
    /// generalisierten `moveAssets(assetIDs:fromProject:toProject:client:)`
    /// weiter unten – diese Funktion hier ist nur noch der schmale
    /// Stammasset-Einstieg darauf (sie kennt als Einzige den Weg von einer
    /// `MasterAssetReference` zum Quellprojekt). Dadurch existiert die
    /// Logik exakt EINMAL, statt in zwei Varianten gepflegt werden zu
    /// müssen. Das Aktualisieren der Referenz selbst übernimmt ebenfalls
    /// `moveAssets(...)` (dort für ALLE rekursiv enthaltenen Asset-IDs,
    /// nicht nur für die oberste – siehe dortiger Kommentar).
    func moveMasterAssetIntoProject(assetID: UUID, targetProject: Project, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let reference = findMasterReference(assetID: assetID, in: clients[clientIndex].masterAssetItems),
              reference.projectId != targetProject.id, // bereits hier
              let sourceProject = clients[clientIndex].projects.first(where: { $0.id == reference.projectId })
        else { return }

        moveAssets(
            assetIDs: [assetID],
            fromProject: sourceProject,
            toProject: targetProject,
            client: client
        )
    }

    // MARK: 3.3a Assets zwischen Projekten verschieben (generalisiert)

    /// NEU (Feature "Asset per Drag & Drop in ein anderes Projekt
    /// verschieben"): Verschiebt beliebige Assets – Dateien, Links UND
    /// ganze (virtuelle) Ordner inkl. aller Kinder – physisch UND im
    /// Modell von `fromProject` nach `toProject`. Setzt, anders als
    /// `moveMasterAssetIntoProject` oben, NICHT voraus, dass für die
    /// Assets bereits eine `MasterAssetReference` existiert.
    ///
    /// Quell- und Zielprojekt müssen zum SELBEN Kunden gehören: Das ist
    /// nicht nur eine Produktentscheidung, sondern auch technisch bedingt –
    /// `FileSystemService.moveAssetFile` kennt genau EINEN `clientName`
    /// für Quelle und Ziel gemeinsam. Kundenübergreifendes Verschieben
    /// wäre ein eigenes, größeres Thema und ist hier bewusst nicht
    /// vorgesehen.
    ///
    /// Drop auf das eigene Projekt (`fromProject == toProject`) ist ein
    /// No-Op. Ein Disk-Fehler bei einem einzelnen Asset überspringt genau
    /// dieses Asset und lässt dessen Modell-Eintrag unangetastet (gleiches
    /// defensives Muster wie bisher in `moveMasterAssetIntoProject`), die
    /// übrigen Assets der Auswahl wandern trotzdem.
    ///
    /// Speichern muss hier NICHT angestoßen werden – die Mutation von
    /// `clients` löst über dessen `didSet` automatisch den debounced Save
    /// aus (siehe Kopf der Datei).
    func moveAssets(assetIDs: [UUID], fromProject: Project, toProject: Project, client: Client) {
        let result = performAssetMove(assetIDs: assetIDs, fromProject: fromProject, toProject: toProject, client: client)
        registerFileMoveUndo(result.transfers) { [weak self] in
            guard let self else { return .failed("Das Projekt ist nicht mehr geöffnet.") }
            self.moveAssets(assetIDs: result.ids, fromProject: fromProject, toProject: toProject, client: client)
            return self.moveOutcome(assetIDs: result.ids, targetProjectID: toProject.id, clientID: client.id)
        }
    }

    private func moveOutcome(assetIDs: [UUID], targetProjectID: UUID, clientID: UUID) -> UndoService.Outcome {
        guard let client = clients.first(where: { $0.id == clientID }),
              let target = client.projects.first(where: { $0.id == targetProjectID }) else {
            return .failed("Das Zielprojekt ist nicht mehr vorhanden.")
        }
        let count = assetIDs.filter { findAsset(by: $0, in: target.assets) != nil }.count
        if count == assetIDs.count { return .done }
        return count == 0 ? .failed("Die Dateien konnten nicht verschoben werden.")
            : .partial("Nicht alle Dateien konnten verschoben werden.")
    }

    private func registerFileMoveUndo(_ transfers: [FileTransfer], redo: @escaping () -> UndoService.Outcome) {
        guard !transfers.isEmpty else { return }
        UndoService.shared.attachFileUndo(undo: {
            let root = BookmarkService.shared.overallFolderURL
            let access = root?.startAccessingSecurityScopedResource() ?? false
            defer { if access { root?.stopAccessingSecurityScopedResource() } }
            do {
                try FileTransferBatch.perform(transfers.reversed().map(\.reversed), move: true)
                return .done
            } catch { return .failed(error.localizedDescription) }
        }, redo: redo)
    }

    private func performAssetMove(assetIDs: [UUID], fromProject: Project, toProject: Project, client: Client) -> (transfers: [FileTransfer], ids: [UUID]) {
        guard !assetIDs.isEmpty, fromProject.id != toProject.id else { return ([], []) }

        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let sourceProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == fromProject.id }),
              let targetProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == toProject.id })
        else { return ([], []) }

        // NEU (⌘Z, 2026-10-02): Auch das Verschieben in ein anderes Projekt ist
        // rücknehmbar – das Modell zeichnet sich selbst auf, hier nur der
        // Titel. (Die Dateien wandern dabei mit, siehe
        // `moveAssetFilesRecursively`; das Zurücknehmen stellt die alten Pfade
        // im Modell wieder her, weil der gemerkte Stand sie enthält.)
        UndoService.shared.describe("In anderes Projekt verschieben (\(assetIDs.count) \(assetIDs.count == 1 ? "Objekt" : "Objekte"))")

        let clientName = clients[clientIndex].name
        let sourceProjectName = clients[clientIndex].projects[sourceProjectIndex].name
        let targetProjectName = clients[clientIndex].projects[targetProjectIndex].name

        var completedTransfers: [FileTransfer] = []
        var movedAssetIDs: [UUID] = []
        for assetID in assetIDs {
            // Rekursiv suchen: Das gezogene Asset kann auch in einem
            // virtuellen Unterordner des Quellprojekts liegen.
            guard let asset = findAsset(by: assetID, in: clients[clientIndex].projects[sourceProjectIndex].assets) else { continue }

            guard let transfer = transferAssetFiles(
                asset, clientName: clientName, fromProjectName: sourceProjectName,
                toProjectName: targetProjectName, move: true
            ) else {
                continue // Disk-Fehler -> dieses Asset im Modell bewusst NICHT anfassen
            }

            let movedAsset = transfer.asset
            completedTransfers.append(contentsOf: transfer.transfers)
            movedAssetIDs.append(assetID)

            // Asset-Baum: aus dem Quellprojekt entfernen (rekursiv), im
            // Zielprojekt am ENDE anhängen. Eine genauere Einfügeposition
            // gibt es hier bewusst nicht – Drop-Ziel ist eine ganze
            // Projekt-Zeile, kein einzelnes Ziel-Asset (gleiches Verhalten
            // wie bisher schon beim Stammasset-Verschieben).
            removeAssetRecursively(assetID: assetID, from: &clients[clientIndex].projects[sourceProjectIndex].assets)
            clients[clientIndex].projects[targetProjectIndex].assets.append(movedAsset)

            // WICHTIG: Nicht nur das Top-Level-Asset, sondern ALLE rekursiv
            // enthaltenen Asset-IDs auf eine eventuell bestehende
            // Stammasset-Referenz prüfen und deren `projectId` mitziehen.
            // Sonst würde z.B. eine Datei, die tief in einem verschobenen
            // Ordner liegt und zufällig auch Stammasset ist, eine kaputte
            // Referenz auf das alte Projekt hinterlassen (die Datei liegt
            // dann physisch woanders als die Referenz behauptet, siehe
            // `resolvedMasterAsset(for:in:)` -> `nil`).
            for containedID in Self.allContainedAssetIDs(of: movedAsset) {
                guard isMasterAsset(containedID, in: clients[clientIndex]) else { continue }
                updateMasterReference(assetID: containedID, in: &clients[clientIndex].masterAssetItems) { ref in
                    ref.projectId = toProject.id
                }
            }
        }
        return (completedTransfers, movedAssetIDs)
    }

    /// Alle Asset-IDs eines Teilbaums (das Asset selbst + rekursiv alle
    /// Kinder). `static`, da rein funktional und ohne Zugriff auf
    /// `clients` – so bleibt oben im Schleifenrumpf klar erkennbar, dass
    /// hier kein weiterer Modell-Zustand gelesen wird.
    private static func allContainedAssetIDs(of asset: ProjectAsset) -> [UUID] {
        var result: [UUID] = [asset.id]
        for child in asset.children ?? [] {
            result.append(contentsOf: allContainedAssetIDs(of: child))
        }
        return result
    }

    // MARK: 3.4 "Ganzen Ordner in dieses Projekt verschieben"

    func moveMasterAssetFolderIntoProject(folderID: UUID, targetProject: Project, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let folder = findMasterFolder(folderID, in: clients[clientIndex].masterAssetItems) else { return }

        func allReferencedAssetIDs(_ items: [MasterAssetItem]) -> [UUID] {
            items.flatMap { item -> [UUID] in
                switch item {
                case .reference(let ref): return [ref.assetId]
                case .folder(let f): return allReferencedAssetIDs(f.items)
                }
            }
        }

        // Jedes Element EINZELN verschieben (Assets, die bereits im
        // Zielprojekt liegen, werden dabei automatisch übersprungen, siehe
        // Guard in `moveMasterAssetIntoProject` oben) – der virtuelle
        // Ordner selbst bleibt unverändert bestehen, gruppiert danach
        // einfach nur "lokale" statt fremder Referenzen.
        let ids = Set(allReferencedAssetIDs(folder.items))
        var transfers: [FileTransfer] = []
        var movedIDs: [UUID] = []
        for project in clients[clientIndex].projects where project.id != targetProject.id {
            let contained = ids.filter { findAsset(by: $0, in: project.assets) != nil }
            if !contained.isEmpty {
                let result = performAssetMove(assetIDs: Array(contained), fromProject: project, toProject: targetProject, client: client)
                transfers.append(contentsOf: result.transfers)
                movedIDs.append(contentsOf: result.ids)
            }
        }
        let completedIDs = movedIDs
        registerFileMoveUndo(transfers) { [weak self] in
            guard let self else { return .failed("Das Projekt ist nicht mehr geöffnet.") }
            self.moveMasterAssetFolderIntoProject(folderID: folderID, targetProject: targetProject, client: client)
            return self.moveOutcome(assetIDs: completedIDs, targetProjectID: targetProject.id, clientID: client.id)
        }
    }

    // MARK: 3.3b "In dieses Projekt kopieren" (Einzel-Asset)

    /// GEGENSTÜCK zu `moveAssetFilesRecursively` oben, aber KOPIEREND statt
    /// verschiebend: Das Original bleibt in `fromProjectName` unangetastet,
    /// im Zielordner entsteht eine physische Zweitdatei. Anders als beim
    /// Verschieben bekommt das Ergebnis zusätzlich rekursiv FRISCHE `id`s
    /// (inkl. `dateAdded: Date()`) – es entsteht dadurch ein komplett
    /// eigenständiges `ProjectAsset` (bzw. bei einem Ordner: ein
    /// eigenständiger Teilbaum), das NICHT mehr dieselbe Identität wie das
    /// Original teilt. Das ist hier bewusst so, weil die Kopie im
    /// Zielprojekt als ganz normales, unabhängiges Asset weiterlebt – sie
    /// ist selbst KEIN Stammasset (siehe `copyMasterAssetIntoProject`
    /// unten, das die Stammasset-Referenz explizit unverändert lässt).
    private func copyAssetFilesRecursively(_ asset: ProjectAsset, clientName: String, fromProjectName: String, toProjectName: String) -> ProjectAsset? {
        transferAssetFiles(asset, clientName: clientName, fromProjectName: fromProjectName,
                           toProjectName: toProjectName, move: false)?.asset
    }

    /// Was beim Kopieren auf der PLATTE entstanden ist – Grundlage für den
    /// Datei-Teil des ⌘Z (siehe `ProjectDetailView.pasteAssets`).
    struct AssetCopyResult {
        /// Die IDs der neu angelegten Einträge (für die Auswahl danach).
        var newAssetIDs: [UUID] = []
        /// Die Dateinamen der Kopien IM ZIELPROJEKT – ohne sie könnte ⌘Z nur den
        /// Eintrag entfernen, und der Ordnerabgleich würde die liegen gebliebene
        /// Datei Sekunden später als NEUES Asset wieder aufnehmen (ein ⌘Z, das
        /// nicht wirkt).
        var copiedFileNames: [String] = []

        var copiedCount: Int { newAssetIDs.count }
    }

    /// NEU (Wunsch 2026-10-06): Kopiert Assets in ein anderes Projekt ODER in
    /// dasselbe – die Grundlage für ⌘C/⌘V im Asset-Bereich (siehe
    /// `AssetClipboard`).
    ///
    /// ⚠️ ANDERS ALS `moveAssets`: Hier ist `fromProject == toProject`
    /// AUSDRÜCKLICH erlaubt (Finder-Regel: eine Kopie im selben Projekt ist der
    /// Normalfall) – die physischen Dateien bekommen dann vom
    /// Kollisions-Namen (`FileSystemService.uniqueFileName`, „Baum [1]") einen
    /// neuen Namen, so dass nichts überschrieben wird.
    ///
    /// Ordner-Assets sind VIRTUELL (siehe `groupAssetsIntoFolder`: die Kinder
    /// liegen flach im Projektordner, der Ordner ist nur die Gruppierung) –
    /// deswegen genügt es, die Kinder rekursiv zu kopieren und die Gruppierung
    /// nachzubauen; genau das macht `copyAssetFilesRecursively`.
    ///
    /// Kundenübergreifendes Kopieren ist wie beim Verschieben nicht vorgesehen
    /// (`copyAssetFilesRecursively` kennt nur EINEN `clientName`) – der Aufrufer
    /// prüft das vorher.
    ///
    /// Ein Disk-Fehler bei einem einzelnen Asset überspringt genau dieses und
    /// lässt die übrigen durchlaufen – gleiches defensives Muster wie in
    /// `moveAssets`.
    func copyAssets(assetIDs: [UUID], fromProject: Project, toProject: Project, client: Client) -> AssetCopyResult {
        var result = AssetCopyResult()
        guard !assetIDs.isEmpty else { return result }
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let sourceProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == fromProject.id }),
              let targetProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == toProject.id })
        else { return result }

        UndoService.shared.describe(
            "Kopiert (\(assetIDs.count) \(assetIDs.count == 1 ? "Objekt" : "Objekte"))"
        )

        let clientName = clients[clientIndex].name
        let sourceProjectName = clients[clientIndex].projects[sourceProjectIndex].name
        let targetProjectName = clients[clientIndex].projects[targetProjectIndex].name

        for assetID in assetIDs {
            // Rekursiv suchen – das Asset kann auch in einem (virtuellen)
            // Ordner des Quellprojekts liegen.
            guard let asset = findAsset(by: assetID, in: clients[clientIndex].projects[sourceProjectIndex].assets) else { continue }

            guard let copiedAsset = copyAssetFilesRecursively(
                asset,
                clientName: clientName,
                fromProjectName: sourceProjectName,
                toProjectName: targetProjectName
            ) else {
                continue // Disk-Fehler -> dieses Asset im Modell bewusst NICHT anfassen
            }

            clients[clientIndex].projects[targetProjectIndex].assets.append(copiedAsset)
            result.newAssetIDs.append(copiedAsset.id)
            result.copiedFileNames.append(contentsOf: Self.fileNames(in: copiedAsset))
        }

        return result
    }

    /// Alle Dateinamen eines Teilbaums (Ordner rekursiv, Links liefern nichts).
    /// `static` und rein funktional – gleiches Muster wie
    /// `allContainedAssetIDs`.
    private static func fileNames(in asset: ProjectAsset) -> [String] {
        switch asset.type {
        case .file:
            return [asset.pathOrURL]
        case .folder:
            return (asset.children ?? []).flatMap { fileNames(in: $0) }
        case .link:
            return []
        }
    }

    /// Kopiert ein Stammasset physisch vom Ursprungsprojekt zusätzlich in
    /// `targetProject` – ANDERS als `moveMasterAssetIntoProject`: Das
    /// Original bleibt im Ursprungsprojekt unangetastet UND die
    /// Stammasset-Referenz (`MasterAssetReference.projectId`) bleibt
    /// unverändert weiterhin auf das Ursprungsprojekt zeigen. Die Kopie
    /// landet als ganz normales, eigenständiges Asset im Zielprojekt – sie
    /// ist selbst KEIN Stammasset und taucht im `masterAssetItems`-Baum
    /// nicht auf.
    ///
    /// Sinn: Bevor ein altes Projekt archiviert wird (Datei physisch aus
    /// dem "Overall Folder" entfernt/verschoben), kann so vorab in jedem
    /// Projekt, das die Datei aktuell noch braucht, eine unabhängige lokale
    /// Kopie angelegt werden – der Stammasset-Bereich selbst bleibt dabei
    /// für ALLE anderen Projekte unverändert nutzbar, da die Referenz nicht
    /// angefasst wird.
    func copyMasterAssetIntoProject(assetID: UUID, targetProject: Project, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        guard let reference = findMasterReference(assetID: assetID, in: clients[clientIndex].masterAssetItems) else { return }

        guard let sourceProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == reference.projectId }),
              let targetProjectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == targetProject.id }),
              let asset = findAsset(by: assetID, in: clients[clientIndex].projects[sourceProjectIndex].assets) else { return }

        let clientName = clients[clientIndex].name
        let sourceProjectName = clients[clientIndex].projects[sourceProjectIndex].name
        let targetProjectName = clients[clientIndex].projects[targetProjectIndex].name

        guard let copiedAsset = copyAssetFilesRecursively(asset, clientName: clientName, fromProjectName: sourceProjectName, toProjectName: targetProjectName) else {
            return // Disk-Fehler -> Modell bewusst NICHT anfassen
        }

        // Nur im Zielprojekt anhängen – Quellprojekt UND Stammasset-Referenz
        // bleiben komplett unverändert (siehe Dokumentation oben).
        clients[clientIndex].projects[targetProjectIndex].assets.append(copiedAsset)
    }

    // MARK: 3.4b "Ganzen Ordner in dieses Projekt kopieren"

    /// Kopiert alle in `folderID` (rekursiv) referenzierten Stammassets
    /// zusätzlich physisch in `targetProject` – Pendant zu
    /// `moveMasterAssetFolderIntoProject`, aber kopierend statt
    /// verschiebend (siehe `copyMasterAssetIntoProject` oben). Wie beim
    /// Verschieben werden die Elemente flach angehängt (die virtuelle
    /// Ordnergruppierung des Stammasset-Baums wird im Zielprojekt NICHT
    /// nachgebildet, da ein virtueller Stammordner Referenzen aus mehreren
    /// unterschiedlichen Ursprungsprojekten enthalten kann).
    func copyMasterAssetFolderIntoProject(folderID: UUID, targetProject: Project, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let folder = findMasterFolder(folderID, in: clients[clientIndex].masterAssetItems) else { return }

        func allReferencedAssetIDs(_ items: [MasterAssetItem]) -> [UUID] {
            items.flatMap { item -> [UUID] in
                switch item {
                case .reference(let ref): return [ref.assetId]
                case .folder(let f): return allReferencedAssetIDs(f.items)
                }
            }
        }

        for assetID in allReferencedAssetIDs(folder.items) {
            copyMasterAssetIntoProject(assetID: assetID, targetProject: targetProject, client: client)
        }
    }

    // MARK: 3.5 Garbage Collection (verwaiste Referenzen)

    /// GC-Hook für `deleteProject`: entfernt alle `MasterAssetReference`s,
    /// die auf `projectID` zeigten – dessen komplette Dateien verschwinden
    /// ja mit dem Projektordner.
    func removeMasterReferencesForProject(projectID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        removeMasterReferencesForProjectRecursively(projectID: projectID, from: &clients[clientIndex].masterAssetItems)
    }

    private func removeMasterReferencesForProjectRecursively(projectID: UUID, from items: inout [MasterAssetItem]) {
        items.removeAll {
            if case .reference(let ref) = $0 { return ref.projectId == projectID }
            return false
        }
        for i in items.indices {
            if case .folder(var folder) = items[i] {
                removeMasterReferencesForProjectRecursively(projectID: projectID, from: &folder.items)
                items[i] = .folder(folder)
            }
        }
    }

    /// Einmaliger Reconciliation-Pass beim App-Start (siehe `init()`):
    /// prüft jede Referenz gegen `resolvedMasterAsset(for:in:)` und entfernt
    /// verwaiste Einträge (Ursprungsprojekt ODER -asset existiert nicht
    /// mehr). Schützt gegen Edge-Cases wie selektiven Reimport eines
    /// Backups oder manuell bearbeitete JSON-Dateien, ohne dass die UI
    /// jemals mit einer toten Referenz umgehen müsste. Mutiert einen Kunden
    /// nur dann tatsächlich, wenn wirklich etwas entfernt wurde – vermeidet
    /// unnötige `didSet`-Save-Trigger für unveränderte Kunden bei jedem
    /// App-Start.
    func reconcileMasterAssetReferences() {
        for clientIndex in clients.indices {
            let client = clients[clientIndex]
            var items = client.masterAssetItems
            guard pruneOrphanedMasterReferences(in: &items, client: client) else { continue }
            clients[clientIndex].masterAssetItems = items
        }
    }

    @discardableResult
    private func pruneOrphanedMasterReferences(in items: inout [MasterAssetItem], client: Client) -> Bool {
        var changed = false
        items.removeAll { item in
            if case .reference(let ref) = item, resolvedMasterAsset(for: ref, in: client) == nil {
                changed = true
                return true
            }
            return false
        }
        for i in items.indices {
            if case .folder(var folder) = items[i] {
                if pruneOrphanedMasterReferences(in: &folder.items, client: client) {
                    changed = true
                    items[i] = .folder(folder)
                }
            }
        }
        return changed
    }
}

// MARK: - Stammdateien (Mehrfachauswahl-Aktionen: Gruppieren/Auflösen/Entfernen/Umsortieren)

// NEU (Stammdateien-Feature, Drag&Drop-Angleichung an normale Assets):
// Diese Funktionen bringen dem clientweiten Stammasset-Baum exakt dieselben
// Bedienmöglichkeiten wie dem normalen `ProjectAsset`-Baum (siehe
// `groupAssetsIntoFolder`/`ungroupFolder`/`moveAssets`/`sortFolderChildren`
// weiter oben in dieser Datei) – nur eben auf `[MasterAssetItem]` statt
// `[ProjectAsset]`. WICHTIG: `MasterAssetItem.folder` transportiert einen
// `MasterAssetFolder`-STRUCT als Associated Value (kein `inout`-fähiges
// Property wie `ProjectAsset.children`). Jede rekursive Mutation folgt
// deshalb demselben, bereits in Abschnitt 3 etablierten Muster: Case
// auspacken -> `var folder = ...` -> `folder.items` verändern ->
// `items[i] = .folder(folder)` explizit zurückschreiben.
extension ProjectManager {

    // MARK: Gruppieren ("mehrere Stammassets zu einem Ordner zusammenführen")

    /// Analog zu `groupAssetsIntoFolder`: sucht die Ebene (Wurzel-Ebene oder
    /// `items` eines Unterordners), auf der (mindestens einige der)
    /// `itemIDs` liegen, fasst GENAU diese zu einem neuen `MasterAssetFolder`
    /// an der ursprünglichen Position zusammen. Liegen IDs auf
    /// unterschiedlichen Ebenen verteilt, wird nur die zuerst gefundene
    /// (oberste) Ebene berücksichtigt – entspricht dem in der UI ohnehin nur
    /// pro Ebene möglichen Auswahlverhalten (siehe Bug 5 Fix bei den
    /// normalen Assets). Gibt die ID des neuen Ordners zurück (für den
    /// automatischen Umbenennen-Alert danach, siehe ProjectDetailView), bzw.
    /// `nil`, falls auf keiner Ebene gruppiert werden konnte.
    @discardableResult
    func groupMasterAssetItems(itemIDs: Set<UUID>, client: Client) -> UUID? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return nil }
        let resolvingClient = clients[clientIndex]

        func groupRecursively(in items: inout [MasterAssetItem]) -> UUID? {
            let matchesHere = items.filter { itemIDs.contains($0.id) }

            if !matchesHere.isEmpty {
                let firstIndex = items.firstIndex(where: { itemIDs.contains($0.id) }) ?? 0
                let folderTitle = "\(masterItemTitle(matchesHere.first!, in: resolvingClient)) Ordner"

                let newFolder = MasterAssetFolder(name: folderTitle, items: matchesHere)

                items.removeAll { itemIDs.contains($0.id) }

                let safeInsertIndex = min(firstIndex, items.count)
                items.insert(.folder(newFolder), at: safeInsertIndex)

                return newFolder.id
            }

            for i in items.indices {
                if case .folder(var folder) = items[i] {
                    if let foundID = groupRecursively(in: &folder.items) {
                        items[i] = .folder(folder)
                        return foundID
                    }
                }
            }
            return nil
        }

        return groupRecursively(in: &clients[clientIndex].masterAssetItems)
    }

    /// Anzeigename EINES Stammasset-Items, wie er auch in
    /// `MasterAssetItemView` gerendert wird (Referenz -> Titel des
    /// aufgelösten Assets bzw. Platzhalter, falls verwaist; Ordner ->
    /// eigener Name). Wird für den automatisch generierten Namen des neuen
    /// Gruppierungs-Ordners (`groupMasterAssetItems`) sowie zum Sortieren
    /// nach Namen (`sortMasterAssetFolderChildren`) gebraucht.
    private func masterItemTitle(_ item: MasterAssetItem, in client: Client) -> String {
        switch item {
        case .reference(let ref):
            return resolvedMasterAsset(for: ref, in: client)?.title ?? "Neuer"
        case .folder(let folder):
            return folder.name
        }
    }

    // MARK: Auflösen ("Ordner auflösen" – nicht-destruktiv, Gegenstück zu deleteMasterAssetFolder)

    /// Löst den Ordner an seiner Position auf und schüttet seine `items` an
    /// gleicher Stelle aus – im Gegensatz zu `deleteMasterAssetFolder` gehen
    /// dabei KEINE Referenzen verloren, nur der virtuelle Gruppierungs-Ordner
    /// selbst verschwindet. Analog zu `ungroupFolder` bei normalen Assets,
    /// rekursiv über alle Verschachtelungstiefen.
    func ungroupMasterAssetFolder(folderID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }

        func ungroupRecursively(in items: inout [MasterAssetItem]) -> Bool {
            if let folderIndex = items.firstIndex(where: { $0.id == folderID }),
               case .folder(let folder) = items[folderIndex] {
                items.remove(at: folderIndex)
                items.insert(contentsOf: folder.items, at: folderIndex)
                return true
            }

            for i in items.indices {
                if case .folder(var folder) = items[i] {
                    if ungroupRecursively(in: &folder.items) {
                        items[i] = .folder(folder)
                        return true
                    }
                }
            }
            return false
        }

        _ = ungroupRecursively(in: &clients[clientIndex].masterAssetItems)
    }

    // MARK: Entfernen (Mehrfachauswahl aus Referenzen UND Ordnern)

    /// Vereinheitlichte Lösch-Funktion für eine (potenziell gemischte)
    /// Mehrfachauswahl aus `.reference`- und `.folder`-Items: entfernt jedes
    /// Item, dessen `id` in `itemIDs` enthalten ist, rekursiv auf JEDER
    /// Ebene (nicht nur der obersten – analog zu `deleteAssets` bei normalen
    /// Assets). Referenzen entfernen dabei wie gehabt nur den Verweis (siehe
    /// `removeAssetFromMasterAssets`), Ordner werden komplett samt Inhalt
    /// entfernt (wie `deleteMasterAssetFolder`) – die physischen
    /// Ursprungsdateien bleiben in beiden Fällen in ihren jeweiligen
    /// Projekten unangetastet.
    func removeMasterAssetItems(itemIDs: Set<UUID>, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        removeMasterItemsRecursively(itemIDs: itemIDs, from: &clients[clientIndex].masterAssetItems)
    }

    private func removeMasterItemsRecursively(itemIDs: Set<UUID>, from items: inout [MasterAssetItem]) {
        items.removeAll { itemIDs.contains($0.id) }
        for i in items.indices {
            if case .folder(var folder) = items[i] {
                removeMasterItemsRecursively(itemIDs: itemIDs, from: &folder.items)
                items[i] = .folder(folder)
            }
        }
    }

    // MARK: Umsortieren per Drag & Drop (davor/danach)

    /// Analog zu `moveAssets(...targetAssetID:edge:...)`: verschiebt die
    /// angegebenen Items ebenenübergreifend an eine neue Position, direkt
    /// vor (`.leading`) oder nach (`.trailing`) das Item mit `targetItemID`.
    /// Die gezogenen Items werden zunächst aus ihrer aktuellen Position
    /// entfernt (egal ob Wurzel-Ebene oder tief in einem virtuellen
    /// Stammordner) und danach exakt auf der Ebene neu eingefügt, auf der
    /// sich `targetItemID` befindet. `edge == .into` wird hier NICHT
    /// behandelt (siehe zweite Funktion unten) – ein solcher Aufruf tut
    /// nichts.
    func moveMasterAssetItems(itemIDs: Set<UUID>, targetItemID: UUID, edge: AssetReorderEdge, client: Client) {
        guard edge != .into else { return }
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        guard !itemIDs.contains(targetItemID) else { return }

        func extractRecursively(from items: inout [MasterAssetItem]) -> [MasterAssetItem] {
            var extracted: [MasterAssetItem] = []
            var remaining: [MasterAssetItem] = []

            for item in items {
                if itemIDs.contains(item.id) {
                    extracted.append(item)
                } else if case .folder(var folder) = item {
                    extracted.append(contentsOf: extractRecursively(from: &folder.items))
                    remaining.append(.folder(folder))
                } else {
                    remaining.append(item)
                }
            }

            items = remaining
            return extracted
        }

        var rootItems = clients[clientIndex].masterAssetItems
        let extractedItems = extractRecursively(from: &rootItems)
        guard !extractedItems.isEmpty else { return }

        func insertRecursively(_ newItems: [MasterAssetItem], into items: inout [MasterAssetItem]) -> Bool {
            if let targetIndex = items.firstIndex(where: { $0.id == targetItemID }) {
                let insertionIndex = edge == .leading ? targetIndex : targetIndex + 1
                items.insert(contentsOf: newItems, at: insertionIndex)
                return true
            }

            for i in items.indices {
                if case .folder(var folder) = items[i] {
                    if insertRecursively(newItems, into: &folder.items) {
                        items[i] = .folder(folder)
                        return true
                    }
                }
            }
            return false
        }

        // Falls das Ziel nicht mehr gefunden wird (z.B. inzwischen
        // gelöscht), NICHTS verändern statt die Items stillschweigend zu
        // verlieren.
        guard insertRecursively(extractedItems, into: &rootItems) else { return }
        clients[clientIndex].masterAssetItems = rootItems
    }

    // MARK: Umsortieren per Drag & Drop (in einen Ordner hinein)

    /// Analog zu `moveAssets(...intoFolderID:...)`: verschiebt die
    /// angegebenen Items ans Ende der `items` des Ziel-Ordners statt
    /// davor/danach in dessen Elternebene. Inkl. Zyklus-Schutz (der
    /// Ziel-Ordner darf kein Nachkomme eines der gezogenen Ordner sein,
    /// sonst entstünde ein zyklischer Baum).
    func moveMasterAssetItems(itemIDs: Set<UUID>, intoFolderID: UUID, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        guard !itemIDs.contains(intoFolderID) else { return }

        func collectIDs(of items: [MasterAssetItem]) -> Set<UUID> {
            var result: Set<UUID> = []
            for item in items {
                result.insert(item.id)
                if case .folder(let folder) = item {
                    result.formUnion(collectIDs(of: folder.items))
                }
            }
            return result
        }

        func findItems(withIDs ids: Set<UUID>, in items: [MasterAssetItem]) -> [MasterAssetItem] {
            var found: [MasterAssetItem] = []
            for item in items {
                if ids.contains(item.id) {
                    found.append(item)
                } else if case .folder(let folder) = item {
                    found.append(contentsOf: findItems(withIDs: ids, in: folder.items))
                }
            }
            return found
        }

        let draggedItems = findItems(withIDs: itemIDs, in: clients[clientIndex].masterAssetItems)
        let forbiddenIDs = collectIDs(of: draggedItems)
        guard !forbiddenIDs.contains(intoFolderID) else { return }

        func extractRecursively(from items: inout [MasterAssetItem]) -> [MasterAssetItem] {
            var extracted: [MasterAssetItem] = []
            var remaining: [MasterAssetItem] = []

            for item in items {
                if itemIDs.contains(item.id) {
                    extracted.append(item)
                } else if case .folder(var folder) = item {
                    extracted.append(contentsOf: extractRecursively(from: &folder.items))
                    remaining.append(.folder(folder))
                } else {
                    remaining.append(item)
                }
            }

            items = remaining
            return extracted
        }

        var rootItems = clients[clientIndex].masterAssetItems
        let extractedItems = extractRecursively(from: &rootItems)
        guard !extractedItems.isEmpty else { return }

        func insertIntoFolderRecursively(_ newItems: [MasterAssetItem], into items: inout [MasterAssetItem]) -> Bool {
            if let folderIndex = items.firstIndex(where: { $0.id == intoFolderID }),
               case .folder(var folder) = items[folderIndex] {
                folder.items.append(contentsOf: newItems)
                items[folderIndex] = .folder(folder)
                return true
            }

            for i in items.indices {
                if case .folder(var folder) = items[i] {
                    if insertIntoFolderRecursively(newItems, into: &folder.items) {
                        items[i] = .folder(folder)
                        return true
                    }
                }
            }
            return false
        }

        guard insertIntoFolderRecursively(extractedItems, into: &rootItems) else { return }
        clients[clientIndex].masterAssetItems = rootItems
    }

    // MARK: Sortieren des Ordnerinhalts

    /// Analog zu `sortFolderChildren` bei normalen Assets: sortiert die
    /// `items` EINES Stamm-Ordners (gefunden per `folderID`, egal auf
    /// welcher Verschachtelungstiefe) nach Namen oder nach
    /// Erstellungsdatum. GEÄNDERT ggü. `AssetSortType.dateAdded` bei
    /// normalen Assets: `MasterAssetItem` selbst trägt kein eigenes
    /// `dateAdded` – für Referenzen wird stattdessen das
    /// `effectiveDateAdded` des AUFGELÖSTEN Original-Assets herangezogen.
    /// Virtuelle Unterordner gelten (wie überall sonst im Projekt bei
    /// fehlendem Datum, siehe `Project.effectiveDate`/
    /// `ProjectAsset.effectiveDateAdded`) als "undatiert" und rutschen dabei
    /// konsequent ans Ende statt fälschlich nach oben.
    func sortMasterAssetFolderChildren(folderID: UUID, by sortType: AssetSortType, client: Client) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }) else { return }
        let resolvingClient = clients[clientIndex]

        func sortRecursively(in items: inout [MasterAssetItem]) -> Bool {
            if let folderIndex = items.firstIndex(where: { $0.id == folderID }),
               case .folder(var folder) = items[folderIndex] {
                switch sortType {
                case .name:
                    folder.items.sort {
                        masterItemTitle($0, in: resolvingClient)
                            .localizedStandardCompare(masterItemTitle($1, in: resolvingClient)) == .orderedAscending
                    }
                case .dateAdded:
                    folder.items.sort {
                        masterItemEffectiveDate($0, in: resolvingClient) > masterItemEffectiveDate($1, in: resolvingClient)
                    }
                }
                items[folderIndex] = .folder(folder)
                return true
            }

            for i in items.indices {
                if case .folder(var folder) = items[i] {
                    if sortRecursively(in: &folder.items) {
                        items[i] = .folder(folder)
                        return true
                    }
                }
            }
            return false
        }

        _ = sortRecursively(in: &clients[clientIndex].masterAssetItems)
    }

    private func masterItemEffectiveDate(_ item: MasterAssetItem, in client: Client) -> Date {
        switch item {
        case .reference(let ref):
            return resolvedMasterAsset(for: ref, in: client)?.effectiveDateAdded ?? .distantPast
        case .folder:
            return .distantPast
        }
    }
}
