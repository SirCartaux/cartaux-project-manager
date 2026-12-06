//
//  DownloadsWatchService.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30 (Download-Wächter).
//

import AppKit
import Foundation
import Observation

/// Ein Download, der GERADE läuft – also eine Teildatei im Download-Ordner.
///
/// Die Gesamtgröße ist während eines Downloads NICHT bekannt: Die Browser
/// legen beim Start eine leere Datei an und schreiben sie fortlaufend voll.
/// Die erwartete Endgröße steht weder in der Datei noch in ihrem Namen. Aus
/// dem Größenverlauf lässt sich also sagen, WIE VIEL schon da ist, aber kein
/// Prozentwert. Deshalb zeigt die Anzeige die geladene Datenmenge und ob
/// überhaupt noch etwas passiert – keine erfundene Prozentzahl.
struct RunningDownload: Identifiable, Equatable {
    /// Der Dateiname im Download-Ordner (eindeutig, deshalb als ID).
    let id: String
    /// Der Name, den die Datei nach dem Umbenennen tragen wird.
    var displayName: String
    /// Wie viel bereits auf der Platte liegt.
    var bytes: Int64
    /// Wann sich die Größe zuletzt geändert hat.
    var lastGrowth: Date
    /// Ob seit `DownloadsWatchService.stallSeconds` nichts mehr dazukam –
    /// das passiert bei großen Dateien mit langsamem Server oder wenn eine
    /// Wartung nötig ist (z.B. „Virenscan“ im Browser), ist aber kein Fehler.
    var isStalled: Bool
}

/// Ein Download, der fertig war und in den Projektordner übernommen wurde.
struct CompletedDownload: Identifiable, Equatable {
    let id: UUID
    /// Der Name im Download-Ordner.
    var fileName: String
    /// Der Name, unter dem die Datei im Projektordner liegt. Weicht ab, wenn
    /// dort schon eine gleichnamige Datei lag und laut Einstellungen beide
    /// behalten werden sollen.
    var storedAsName: String
    var bytes: Int64
    var copiedAt: Date
}

/// Beobachtet den Download-Ordner und VERSCHIEBT fertige Downloads in den
/// Projektordner EINES Projekts.
///
/// ⚠️ WIE DER DIENST AN DEN ORDNER KOMMT (Sandbox): „Downloads“ ist für eine
/// sandboxed App nur mit der Berechtigung
/// `com.apple.security.files.downloads.read-write` lesbar. Die steht in
/// `Cartaux Project Manager.entitlements` UND wird über
/// `ENABLE_FILE_ACCESS_DOWNLOADS_FOLDER` in den Build-Einstellungen erzeugt
/// (zwei Wege, weil je nach Xcode-Fassung der eine oder der andere greift).
/// Ohne sie sieht der Dienst einen leeren Ordner – dann kommt er gar nicht
/// erst in Frage, siehe `activate`.
///
/// ⚠️ WAS BEWUSST NICHT PASSIERT: Es wird NUR verschoben, was NACH dem
/// Einschalten fertig wird. Alles, was beim Einschalten schon im Ordner lag,
/// bleibt unangetastet (siehe `referenceDate`). Ohne diese Regel würde ein
/// Klick auf den Knopf den kompletten Download-Ordner in das Projekt
/// schütten – ein Datenverlust wäre das nicht, aber ein Chaos.
///
/// ⚠️ UND: Der Zustand lebt NUR zur Laufzeit. Nach einem Neustart ist der
/// Knopf wieder aus. Bewusst so: Eine dauerhaft gespeicherte Überwachung
/// müsste die Projekt- und Kundennamen mit abspeichern, die sich beim
/// Umbenennen ändern – und würde Downloads von gestern in ein Projekt
/// verschieben, an das niemand mehr denkt.
@Observable
final class DownloadsWatchService {

    /// NEU (Wunsch 2026-10-03): Woher die Dateien kommen.
    ///
    /// ⚠️ DER KLASSENNAME IST ÄLTER ALS DIESE UNTERSCHEIDUNG: Der Dienst war
    /// zuerst nur für den Download-Ordner da. Seit es den Bilder-Wächter gibt
    /// (derselbe Mechanismus, anderer Ordner), läuft er ZWEIMAL – einmal je
    /// Quelle. Der Name ist deshalb etwas eng geworden, aber alle Kommentare,
    /// Texte und Einstellungen hängen daran; umbenannt wird er, wenn es einen
    /// dritten Ordner gibt.
    enum Source {
        case downloads
        case pictures

        /// Für die Anzeige: „Download-Überwachung“ / „Bilder-Überwachung“.
        var title: String {
            switch self {
            case .downloads: return "Download-Überwachung"
            case .pictures: return "Bilder-Überwachung"
            }
        }

        /// Für Meldungen und Hilfetexte („kein Zugriff auf den…“).
        var folderName: String {
            switch self {
            case .downloads: return "Download-Ordner"
            case .pictures: return "Bilder-Ordner"
            }
        }

        /// Das Symbol des Schalters. Für die Bilder bewusst `photo` mit
        /// demselben Durchstrich wie beim Download-Symbol – gleiche Form,
        /// damit die beiden wie eine Reihe wirken (siehe
        /// `DownloadsWatchButton`).
        var symbolName: String {
            switch self {
            case .downloads: return "arrow.down.circle"
            case .pictures: return "photo"
            }
        }

        var searchPath: FileManager.SearchPathDirectory {
            switch self {
            case .downloads: return .downloadsDirectory
            case .pictures: return .picturesDirectory
            }
        }

        /// Der Ordnername im Benutzerverzeichnis – Rückfallweg, wenn das
        /// System den Pfad (Sandbox) umbiegt (siehe `sourceFolderURL`).
        var plainFolderName: String {
            switch self {
            case .downloads: return "Downloads"
            case .pictures: return "Pictures"
            }
        }

        /// Kurze Kennung für das Diagnose-Protokoll (`FileDragTrace`).
        var traceTag: String {
            switch self {
            case .downloads: return "DL"
            case .pictures: return "PIC"
            }
        }
    }

    /// Der Download-Wächter (bisheriges Verhalten).
    static let shared = DownloadsWatchService(source: .downloads)

    /// NEU (Wunsch 2026-10-03): Der Bilder-Wächter – verschiebt alles, was ab
    /// dem Einschalten im Bilder-Ordner auftaucht, in das Projekt.
    static let pictures = DownloadsWatchService(source: .pictures)

    /// Woher dieser Instanz die Dateien nimmt – siehe `Source`.
    let source: Source

    // MARK: - Nach außen sichtbarer Zustand

    /// Das Projekt, dessen Knopf grün ist – NUR EINES gleichzeitig.
    private(set) var activeProjectID: UUID?
    private(set) var runningDownloads: [RunningDownload] = []
    /// Die zuletzt übernommenen Dateien, neueste zuerst. Nur zur Anzeige.
    private(set) var completedDownloads: [CompletedDownload] = []
    /// Letzte Meldung (Fehler oder Hinweis) – erscheint als Text am Knopf.
    private(set) var statusMessage: String?

    var isWatching: Bool { activeProjectID != nil }

    func isActive(for projectID: UUID) -> Bool { activeProjectID == projectID }

    // MARK: - Interner Zustand

    @ObservationIgnored private var targetFolderURL: URL?
    @ObservationIgnored private var targetClientName: String?
    @ObservationIgnored private var targetProjectName: String?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchedFolderURL: URL?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var watchGeneration = UUID()
    /// Der Zeitpunkt, ab dem Dateien überhaupt in Frage kommen.
    @ObservationIgnored private var referenceDate = Date()
    /// Zuletzt gesehene Größe je Datei – Grundlage der „ist es fertig?“-Regel.
    @ObservationIgnored private var lastSeenBytes: [String: Int64] = [:]
    /// Wann sich die Größe einer Datei zuletzt geändert hat.
    @ObservationIgnored private var lastSeenChange: [String: Date] = [:]
    /// Was schon übernommen wurde (Name → Änderungsdatum beim Verschieben).
    /// Dadurch wird dieselbe Datei nicht mehrfach verschoben, eine SPÄTERE
    /// Fassung desselben Namens aber sehr wohl.
    @ObservationIgnored private var copiedFingerprints: [String: Date] = [:]
    /// Dateien, deren Verschieben GERADE läuft. Ohne das würde der
    /// Sekundentakt dieselbe Datei ein zweites Mal anfassen.
    @ObservationIgnored private var pendingMoves: Set<String> = []
    /// Wann ein Verschieben zuletzt fehlgeschlagen ist (Name → Zeitpunkt).
    /// Danach wird eine Weile gewartet, statt im Sekundentakt gegen dasselbe
    /// Hindernis anzurennen – aber eben nur eine Weile, damit ein
    /// vorübergehendes Problem sich von selbst löst.
    @ObservationIgnored private var failedMoves: [String: Date] = [:]

    /// Dateinamen, die gerade verschoben werden – NUR zur Anzeige.
    private(set) var movingDownloads: [String] = []

    init(source: Source) { self.source = source }

    // MARK: - Zeitregeln

    /// Wie oft der Ordner angesehen wird. Ein Sekundenraster reicht: Es geht
    /// um „fertig oder nicht“, nicht um Millisekunden – und ein
    /// Verzeichnis-Auslesen mit wenigen Einträgen kostet nichts.
    static let pollInterval: TimeInterval = 1.0
    /// Wie lange eine Datei unverändert bleiben muss, damit sie als fertig
    /// gilt. Browser schreiben in Schüben; ohne diese Wartezeit würde eine
    /// Datei mitten im Download verschoben und wäre im Projektordner
    /// abgeschnitten.
    ///
    /// GEÄNDERT (Wunsch 2026-10-06): von 2,5 auf 1,0 Sekunden – die Datei soll
    /// so früh wie möglich im Projekt liegen. Vertretbar ist das, weil die
    /// eigentliche Absicherung eine andere ist: Laufende Downloads erkennt der
    /// Wächter an ihren TEILDATEI-NAMEN (`.crdownload`, `.download`, `.part`,
    /// siehe `partialSuffixes`) und lässt sie ohnehin liegen. Diese Beruhigung
    /// fängt nur den Rest ab (ein Programm, das eine Datei in Schüben füllt) –
    /// ein Screenshot oder eine Kopie sind nach 1 s lückenlos geschrieben.
    static let settleSeconds: TimeInterval = 1.0
    /// Ab wann ein stockender Download als „wartet“ angezeigt wird.
    static let stallSeconds: TimeInterval = 8
    /// Wie lange nach einem fehlgeschlagenen Verschieben gewartet wird,
    /// bevor es erneut versucht wird.
    static let moveRetryDelay: TimeInterval = 10

    /// Endungen, die Browser für UNFERTIGE Dateien benutzen:
    /// Chrome/Edge `.crdownload`, Safari `.download`, Firefox `.part`,
    /// Opera `.opdownload`, dazu `.tmp`/`.partial` als allgemeine Fälle.
    nonisolated static let partialSuffixes: Set<String> = [
        "download", "crdownload", "opdownload", "part", "partial", "tmp"
    ]

    /// Der beobachtete Ordner des Benutzers (`source`).
    ///
    /// ⚠️ HIER LAUERT EINE SANDBOX-FALLE: Für eine sandboxed App biegt das
    /// System die Benutzerordner auf den App-Container um. Ein
    /// `FileManager.urls(for: .downloadsDirectory)` kann deshalb
    /// `~/Library/Containers/<ID>/Data/Downloads` liefern – einen Ordner,
    /// in dem nie ein Browser etwas ablegt. Von außen sähe alles richtig
    /// aus (der Pfad heisst ja „Downloads“), es würde nur nie etwas
    /// passieren.
    ///
    /// Deshalb werden BEIDE Kandidaten geprüft und der echte Benutzerordner
    /// bevorzugt. `getpwuid` liefert ihn zuverlässig, weil es die
    /// Benutzerdatenbank direkt fragt und von der Pfad-Umbiegung nichts
    /// weiß.
    private var sourceFolderURL: URL? {
        var candidates: [URL] = []
        if let systemURL = FileManager.default.urls(for: source.searchPath, in: .userDomainMask).first {
            candidates.append(systemURL)
        }
        if let realHome = Self.realHomeDirectoryURL() {
            candidates.append(realHome.appendingPathComponent(source.plainFolderName, isDirectory: true))
        }

        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        // Vorrang für den Pfad AUSSERHALB des Containers.
        return existing.first { !$0.path.contains("/Library/Containers/") } ?? existing.first
    }

    /// Der ECHTE Benutzerordner – auch aus einer sandboxed App heraus.
    private static func realHomeDirectoryURL() -> URL? {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    }

    // MARK: - Ein- und Ausschalten

    /// Schaltet die Überwachung für EIN Projekt ein und für jedes andere aus.
    ///
    /// Gibt `false` zurück, wenn nicht überwacht werden kann – dann steht der
    /// Grund in `statusMessage`. Möglich ist das, wenn der Projektordner
    /// nicht existiert oder der Download-Ordner nicht lesbar ist (fehlende
    /// Berechtigung, siehe Typ-Kommentar).
    @discardableResult
    func activate(projectID: UUID, clientName: String, projectName: String) -> Bool {
        deactivate()

        guard let sourceFolder = sourceFolderURL else {
            statusMessage = "\(source.folderName) nicht gefunden"
            return false
        }

        // Der Projektordner liegt außerhalb der Sandbox (Overall Folder) –
        // Scopé kurz öffnen, um seine Existenz zu prüfen.
        guard let overallURL = BookmarkService.shared.overallFolderURL,
              let projectFolder = FileSystemService.shared.projectFolderURL(
                  clientName: clientName,
                  projectName: projectName
              ) else {
            statusMessage = "Projektordner nicht gefunden"
            return false
        }

        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: projectFolder.path) else {
            statusMessage = "Projektordner fehlt auf der Festplatte"
            return false
        }

        // Einmal nachsehen, ob der Quellordner überhaupt lesbar ist.
        // Ohne Berechtigung ist er es nicht – und der Wächter würde
        // stillschweigend nichts tun. Das soll er nicht: Er sagt es.
        guard FileManager.default.isReadableFile(atPath: sourceFolder.path) else {
            statusMessage = "Kein Zugriff auf den \(source.folderName)"
            return false
        }

        watchedFolderURL = sourceFolder
        targetFolderURL = projectFolder
        targetClientName = clientName
        targetProjectName = projectName
        // Alles, was JETZT schon da ist, zählt nicht (siehe Typ-Kommentar) –
        // der Bezugszeitpunkt ist deshalb der Moment des Einschaltens.
        referenceDate = Date()
        lastSeenBytes.removeAll()
        lastSeenChange.removeAll()
        copiedFingerprints.removeAll()
        completedDownloads.removeAll()
        runningDownloads.removeAll()
        statusMessage = nil
        activeProjectID = projectID

        // Erster Durchlauf sofort: damit laufende Downloads (Teildateien)
        // ohne eine Sekunde Verzögerung angezeigt werden. Fertige Dateien
        // sind zu diesem Zeitpunkt noch nicht „beruhigt“, es wird also nichts
        // verschoben.
        scan()

        let newTimer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.scan()
        }
        // `.common` und nicht `.default`: Im Standardmodus ruht der Timer,
        // solange ein Menü offen ist oder gescrollt wird – dann würde die
        // Überwachung genau in den Momenten aussetzen, in denen man hinsieht.
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer

        FileDragTrace.write("\(source.traceTag) aktiv project=\(projectName) ordner=\(sourceFolder.path) -> \(projectFolder.path)")
        return true
    }

    func deactivate() {
        watchGeneration = UUID()
        scanTask?.cancel()
        // Keep the in-flight slot until disk I/O finishes: no overlapping scans.
        watchedFolderURL = nil
        timer?.invalidate()
        timer = nil
        targetFolderURL = nil
        targetClientName = nil
        targetProjectName = nil
        activeProjectID = nil
        runningDownloads = []
        lastSeenBytes.removeAll()
        lastSeenChange.removeAll()
    }

    /// NEU (Wunsch 2026-10-06): Sofort nachsehen, ohne auf den Sekundentakt zu
    /// warten.
    ///
    /// ⚠️ WOFÜR: Wenn die App gerade auf eine frisch angekommene Datei wartet
    /// (⌘S bzw. die globalen Auslöser, siehe `QuickDragService`), sind die bis
    /// zu eine Sekunde bis zum nächsten Timer-Durchlauf verschenkte Zeit – die
    /// Datei liegt ja schon fertig im Ordner. Angestoßen wird von außen
    /// (`QuickDragService.nudgeWatchServices`), die REGELN bleiben unverändert:
    /// Es wird derselbe Durchlauf ausgeführt, den auch der Timer auslöst
    /// (Teildateien, Beruhigungszeit, Verschieben).
    ///
    /// Ohne Wirkung, wenn gar nicht überwacht wird – dann gibt es keinen
    /// Zielordner und der Durchlauf würde sofort abbrechen.
    func checkNow() {
        guard timer != nil else { return }
        scan()
    }

    /// Schaltet um: Ist dieses Projekt aktiv, wird ausgeschaltet, sonst ein.
    @discardableResult
    func toggle(projectID: UUID, clientName: String, projectName: String) -> Bool {
        if isActive(for: projectID) {
            deactivate()
            statusMessage = nil
            return false
        }
        return activate(projectID: projectID, clientName: clientName, projectName: projectName)
    }

    // MARK: - Der Durchlauf

    nonisolated static func newestFinished(in entries: [WatchFolderSnapshot.Entry]) -> WatchFolderSnapshot.Entry? {
        entries.lazy.filter { !isPartialDownloadName($0.url.lastPathComponent) }.max {
            ($0.arrival, $0.modified, $0.url.lastPathComponent) < ($1.arrival, $1.modified, $1.url.lastPathComponent)
        }
    }

    private(set) var isAddingLatest = false

    func addLatestFile(to project: Project, in client: Client, using manager: ProjectManager,
                       from folderOverride: URL? = nil) async {
        guard !isAddingLatest else { return }
        isAddingLatest = true
        defer { isAddingLatest = false }
        guard let folder = folderOverride ?? sourceFolderURL,
              let entries = await BlockingWork.run({ WatchFolderSnapshot.read(folder, includeArrival: true) }) else {
            manager.assetImportErrorMessage = "Der " + source.folderName + " lässt sich nicht lesen."
            return
        }
        guard let entry = Self.newestFinished(in: entries) else {
            manager.assetImportErrorMessage = "Im " + source.folderName + " liegt keine fertige Datei."
            return
        }
        let name = entry.url.lastPathComponent
        // Reserve the source until the import finishes, including against an automatic scan.
        guard pendingMoves.insert(name).inserted else {
            manager.assetImportErrorMessage = "„" + name + "“ wird bereits übernommen."
            return
        }
        defer { pendingMoves.remove(name) }
        do { try await Task.sleep(for: .seconds(Self.settleSeconds)) } catch { return }
        let stable = await BlockingWork.run {
            let fresh = URL(fileURLWithPath: entry.url.path)
            let metadata = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            return metadata?.isRegularFile == true && metadata?.isSymbolicLink != true &&
                metadata?.fileSize.map(Int64.init) == entry.size && metadata?.contentModificationDate == entry.modified
        }
        guard stable else {
            manager.assetImportErrorMessage = "„" + name + "“ wurde verschoben oder wird noch geschrieben. Bitte erneut versuchen."
            return
        }
        guard let task = manager.insertExternalAssets(urls: [entry.url], target: .end, in: project, in: client, onImported: {
            if self.isActive(for: project.id) { self.copiedFingerprints[name] = entry.modified }
        }) else {
            manager.assetImportErrorMessage = "Das Zielprojekt ist nicht mehr verfügbar."
            return
        }
        await task.value
    }

    private func scan() {
        guard scanTask == nil, let folder = watchedFolderURL, targetFolderURL != nil else { return }
        let generation = watchGeneration
        scanTask = Task { [weak self] in
            let entries = await BlockingWork.run { WatchFolderSnapshot.read(folder) }
            guard let self else { return }
            self.scanTask = nil
            guard generation == self.watchGeneration else {
                self.scan() // A newly activated destination needs its own fresh snapshot.
                return
            }
            guard !Task.isCancelled, self.targetFolderURL != nil, let entries else { return }
            self.applyScan(entries)
        }
    }

    private func applyScan(_ entries: [WatchFolderSnapshot.Entry]) {
        let now = Date()
        var inProgress: [RunningDownload] = []

        for entry in entries {
            let url = entry.url
            let fileName = url.lastPathComponent
            let size = entry.size
            let modified = entry.modified

            // (1) Teildatei → der Download läuft noch.
            if Self.isPartialDownloadName(fileName) {
                if lastSeenBytes[fileName] != size {
                    lastSeenBytes[fileName] = size
                    lastSeenChange[fileName] = now
                }
                let changedAt = lastSeenChange[fileName] ?? now
                inProgress.append(
                    RunningDownload(
                        id: fileName,
                        displayName: Self.finalName(forPartialName: fileName),
                        bytes: size,
                        lastGrowth: changedAt,
                        isStalled: now.timeIntervalSince(changedAt) > Self.stallSeconds
                    )
                )
                continue
            }

            // (2) Fertige Datei. Nur, wenn sie nach dem Einschalten entstanden
            //     ist – sonst würde der erste Durchlauf den ganzen Ordner
            //     übernehmen.
            guard modified >= referenceDate else { continue }

            if lastSeenBytes[fileName] != size {
                lastSeenBytes[fileName] = size
                lastSeenChange[fileName] = now
                // Gerade erst aufgetaucht oder gewachsen → beim nächsten
                // Durchlauf noch einmal nachsehen.
                continue
            }
            guard let changedAt = lastSeenChange[fileName],
                  now.timeIntervalSince(changedAt) >= Self.settleSeconds else { continue }

            // Schon übernommen (und seitdem nicht wieder verändert)?
            if let copiedFingerprint = copiedFingerprints[fileName], copiedFingerprint >= modified {
                continue
            }
            // Läuft für diese Datei schon ein Verschieben?
            if pendingMoves.contains(fileName) { continue }
            // Nach einem Fehlschlag eine Weile Ruhe geben.
            if let failedAt = failedMoves[fileName],
               now.timeIntervalSince(failedAt) < Self.moveRetryDelay {
                continue
            }

            // NEU (2026-09-30): VERSCHIEBEN statt kopieren. Das Anstoßen
            // passiert hier, die eigentliche Dateiarbeit läuft im
            // Hintergrund – siehe `startMove`.
            startMove(fileName: fileName, sourceURL: url, bytes: size, modifiedAt: modified)

            // Mehr als eine Datei pro Durchlauf wäre unübersichtlich, und
            // die Anzeige soll den Fortschritt zeigen können – die nächste
            // kommt im nächsten Durchlauf (eine Sekunde später) dran.
            if inProgress != runningDownloads { runningDownloads = inProgress }
            return
        }

        // Nur schreiben, wenn sich wirklich etwas geändert hat: Ein
        // `@Observable`-Wert, der jede Sekunde denselben Wert bekommt, würde
        // die Anzeige trotzdem jede Sekunde neu aufbauen.
        if inProgress != runningDownloads { runningDownloads = inProgress }
    }

    // MARK: - Das Verschieben

    /// Was beim Verschieben herausgekommen ist – über die Thread-Grenze
    /// hinweg, deshalb bewusst ein eigener, einfacher Typ.
    private enum MoveOutcome {
        case moved
        case failed(reason: String)
    }

    /// Stößt das Verschieben einer fertigen Datei an.
    ///
    /// ⚠️ WARUM IM HINTERGRUND: Der Download-Ordner liegt auf der
    /// Systemplatte, der Projektordner oft auf einem anderen Laufwerk (z. B.
    /// der externen SSD). Ein Verschieben über Laufwerksgrenzen hinweg ist
    /// in Wahrheit Kopieren + Löschen – bei einem großen Video sind das
    /// schnell mehrere Gigabyte und damit Sekunden bis Minuten. Auf der
    /// Hauptseite (und nichts anderes ist der Sekundentakt des Wächters)
    /// würde die ganze Oberfläche so lange einfrieren.
    private func startMove(fileName: String, sourceURL: URL, bytes: Int64, modifiedAt: Date) {
        guard let targetFolderURL,
              let clientName = targetClientName,
              let projectName = targetProjectName else { return }

        // Alles, was Hauptseiten-Zustand ist, VOR dem Hintergrund-Teil
        // auslesen und mitgeben – dort drüben ist davon nichts mehr zu sehen.
        let keepBoth = AppSettingsStore.shared.data.files.keepBothOnNameClash
        let overallURL = BookmarkService.shared.overallFolderURL

        // Namenskollision noch hier klären: Das sind nur zwei
        // Dateisystem-Abfragen und erspart dem Hintergrund-Teil jede
        // Abhängigkeit von den Einstellungen.
        let storedAsName: String
        let replacesExisting: Bool
        if FileManager.default.fileExists(atPath: targetFolderURL.appendingPathComponent(fileName).path) {
            if keepBoth {
                storedAsName = FileSystemService.shared.uniqueFileName(
                    fileName,
                    inProjectFolder: clientName,
                    projectName: projectName
                )
                replacesExisting = false
            } else {
                storedAsName = fileName
                replacesExisting = true
            }
        } else {
            storedAsName = fileName
            replacesExisting = false
        }

        let destinationURL = targetFolderURL.appendingPathComponent(storedAsName)
        pendingMoves.insert(fileName)
        movingDownloads.append(fileName)

        Task.detached(priority: .utility) {
            let outcome = Self.performMove(
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                replacesExisting: replacesExisting,
                overallURL: overallURL
            )

            await MainActor.run {
                self.pendingMoves.remove(fileName)
                self.movingDownloads.removeAll { $0 == fileName }

                switch outcome {
                case .moved:
                    self.failedMoves[fileName] = nil
                    self.copiedFingerprints[fileName] = modifiedAt
                    self.completedDownloads.insert(
                        CompletedDownload(
                            id: UUID(),
                            fileName: fileName,
                            storedAsName: storedAsName,
                            bytes: bytes,
                            copiedAt: Date()
                        ),
                        at: 0
                    )
                    // Nur die letzten Einträge behalten – die Liste ist eine
                    // Anzeige, kein Archiv.
                    if self.completedDownloads.count > 20 { self.completedDownloads.removeLast() }
                    self.statusMessage = nil
                    FileDragTrace.write(
                        "\(self.source.traceTag) verschoben \(fileName) → \(storedAsName) (\(Self.formatBytes(bytes)))"
                    )

                case .failed(let reason):
                    self.failedMoves[fileName] = Date()
                    self.statusMessage = "Verschieben fehlgeschlagen: \(fileName)"
                    print("DownloadsWatchService: \(fileName) ließ sich nicht verschieben – \(reason)")
                    FileDragTrace.write("\(self.source.traceTag) FEHLER \(fileName): \(reason)")
                }
            }
        }
    }

    /// Die reine Dateiarbeit – läuft im Hintergrund und fasst deshalb
    /// KEINEN Zustand des Dienstes an.
    private nonisolated static func performMove(
        sourceURL: URL,
        destinationURL: URL,
        replacesExisting: Bool,
        overallURL: URL?
    ) -> MoveOutcome {
        let fileManager = FileManager.default
        // Wie überall in der App: Der Projektordner liegt außerhalb des
        // App-Bereichs, deshalb kurzzeitig der Zugriffsbereich des Overall
        // Folders. Ohne Sandbox meldet der Aufruf `false` – kein Fehler,
        // der Zugriff ist dann ohnehin frei.
        let access = overallURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { overallURL?.stopAccessingSecurityScopedResource() } }

        do {
            if replacesExisting, fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            // VERSCHIEBEN (nicht kopieren): Die Datei ist danach aus dem
            // Download-Ordner weg.
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            return .moved
        } catch {
            return .failed(reason: error.localizedDescription)
        }
    }

    // MARK: - Kleine Helfer

    /// Ob der Name zu einer UNFERTIGEN Datei gehört (siehe `partialSuffixes`).
    nonisolated static func isPartialDownloadName(_ fileName: String) -> Bool {
        partialSuffixes.contains((fileName as NSString).pathExtension.lowercased())
    }

    /// Der Name, den die Datei nach dem Fertigstellen tragen wird:
    /// aus `video.mp4.crdownload` wird `video.mp4`.
    static func finalName(forPartialName fileName: String) -> String {
        guard isPartialDownloadName(fileName) else { return fileName }
        return (fileName as NSString).deletingPathExtension
    }

    /// Größe in der Schreibweise des Systems (z.B. „12,4 MB“).
    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
