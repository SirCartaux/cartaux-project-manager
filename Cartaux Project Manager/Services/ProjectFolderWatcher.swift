import Foundation

/// NEU (Teil 1 – "Automatisch hinzufügen, wenn im Finder was in den
/// Projektordner gezogen wird"): Beobachtet den gesamten "Overall Folder"
/// REKURSIV mittels FSEvents und meldet neu aufgetauchte Dateien, die
/// direkt in einem Projektordner liegen (`<Overall>/<Kunde>/<Projekt>/<Datei>`),
/// über den `onFileAppeared`-Callback zurück.
///
/// Bewusst als eigenständige, von `ProjectManager` unabhängige Klasse
/// gehalten (reine Dateisystem-Beobachtung, kennt weder `Client` noch
/// `Project` noch `ProjectAsset`) – `ProjectManager.handleExternalFileAppeared`
/// übernimmt die eigentliche Zuordnung/Deduplizierung im Datenmodell,
/// siehe dort.
///
/// FSEvents (`FSEventStreamCreate`) statt `DispatchSource.makeFileSystem-
/// ObjectSource`, weil Letzteres nur EINEN einzelnen, bereits geöffneten
/// Ordner beobachtet – für rekursives Beobachten (neue Unterordner können
/// jederzeit entstehen, z.B. beim Anlegen eines neuen Kunden/Projekts)
/// müsste man dafür selbst für jeden Unterordner eine eigene Source
/// anlegen und bei neu entstehenden Unterordnern dynamisch nachziehen.
/// FSEvents deckt beliebige Tiefe nativ ab, inkl. `kFSEventStreamCreate-
/// FlagFileEvents` für datei-genaue Create/Rename-Events statt nur
/// "irgendwas hat sich in diesem Baum geändert".
final class ProjectFolderWatcher {

    /// Wird für jede neu aufgetauchte Datei aufgerufen, die EXAKT auf
    /// Projektordner-Ebene liegt (drei Pfad-Ebenen unterhalb des
    /// beobachteten Overall Folders: Kunde/Projekt/Datei). Tiefer
    /// verschachtelte Unterordner-Inhalte werden bewusst NICHT gemeldet –
    /// Teil 1 bildet die physische Ordnerstruktur nicht 1:1 in die
    /// App-internen, verschachtelbaren Ordner-Assets nach.
    ///
    /// IMMER auf dem Main Thread aufgerufen, damit der Empfänger direkt
    /// und ohne eigenes Dispatching an `@Observable`-Properties schreiben
    /// kann (siehe `ProjectManager.startFolderWatcherIfNeeded`).
    var onFileAppeared: ((_ clientFolderName: String, _ projectFolderName: String, _ fileName: String) -> Void)?

    private var streamRef: FSEventStreamRef?
    private var watchedRootURL: URL?
    private var isAccessingSecurityScope = false

    /// NEU (Nebenläufigkeit/Bugfix): `watchedRootURL` und
    /// `isAccessingSecurityScope` werden von ZWEI Threads angefasst – dem
    /// Main Thread (`start()`/`stop()`) und der FSEvents-Queue (siehe
    /// `handleRawEvents`, läuft auf `DispatchQueue.global(qos: .utility)`).
    /// Ohne Synchronisation ist das ein Datenrennen: Der Callback konnte
    /// z. B. eine gerade erst in `stop()` genullte Root-URL noch lesen bzw.
    /// umgekehrt. Kleiner, gezielter `NSLock` ausschließlich um diese
    /// beiden Werte (nicht um die eigentliche Event-Verarbeitung).
    private let stateLock = NSLock()

    deinit {
        stop()
    }

    /// Startet die Beobachtung von `rootURL` (dem "Overall Folder").
    /// No-Op, falls bereits eine Beobachtung läuft – dafür vorher `stop()`
    /// aufrufen (siehe `ProjectManager.restartFolderWatcher`, z.B. nach
    /// Ändern des Overall Folders in den Einstellungen).
    func start(rootURL: URL) {
        guard streamRef == nil else { return }

        // Der Security-Scope muss für die GESAMTE Dauer der Beobachtung
        // offen bleiben – FSEvents liefert sonst keine Events mehr, sobald
        // die Sandbox-Freigabe für den Ordner zwischendurch endet. Analoges
        // Muster wie in `ProjectDetailView.onAppear`/`.onDisappear`.
        isAccessingSecurityScope = rootURL.startAccessingSecurityScopedResource()
        stateLock.lock()
        watchedRootURL = rootURL
        stateLock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let pathsToWatch = [rootURL.path] as CFArray

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { (_, clientCallBackInfo, numEvents, eventPaths, eventFlags, _) in
                guard let clientCallBackInfo else { return }
                let watcher = Unmanaged<ProjectFolderWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
                watcher.handleRawEvents(numEvents: numEvents, eventPaths: eventPaths, eventFlags: eventFlags)
            },
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), // NEU: nur Events AB JETZT – nicht die komplette Historie des Ordners beim Start abarbeiten
            0.5, // Latenz in Sekunden: mehrere Events (z.B. bei einem großen Multi-File-Drop) werden gebündelt statt einzeln zu feuern
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagNoDefer
            )
        ) else {
            print("ProjectFolderWatcher: FSEventStreamCreate fehlgeschlagen.")
            if isAccessingSecurityScope { rootURL.stopAccessingSecurityScopedResource() }
            isAccessingSecurityScope = false
            stateLock.lock()
            watchedRootURL = nil
            stateLock.unlock()
            return
        }

        streamRef = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
    }

    /// Beendet eine laufende Beobachtung wieder (z.B. beim Ändern des
    /// Overall Folders in den Einstellungen oder beim Beenden der App).
    /// No-Op, falls gerade keine Beobachtung läuft.
    func stop() {
        if let streamRef {
            FSEventStreamStop(streamRef)
            FSEventStreamInvalidate(streamRef)
            FSEventStreamRelease(streamRef)
        }
        streamRef = nil

        // Unter dem Lock nur auslesen/zurücksetzen; `stopAccessing...`
        // selbst läuft bewusst außerhalb (ein Aufruf unter einem Lock wäre
        // unnötig und könnte den FSEvents-Callback blockieren).
        stateLock.lock()
        let wasAccessing = isAccessingSecurityScope
        let rootToStop = watchedRootURL
        isAccessingSecurityScope = false
        watchedRootURL = nil
        stateLock.unlock()

        if wasAccessing {
            rootToStop?.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Event-Verarbeitung

    private func handleRawEvents(
        numEvents: Int,
        eventPaths: UnsafeMutableRawPointer,
        eventFlags: UnsafePointer<FSEventStreamEventFlags>
    ) {
        stateLock.lock()
        let rootURL = watchedRootURL
        stateLock.unlock()
        guard let rootURL else { return }

        // `kFSEventStreamCreateFlagUseCFTypes` sorgt dafür, dass
        // `eventPaths` tatsächlich eine `CFArray` von `CFString` ist statt
        // eines rohen `char**` – erst dadurch ist der Cast unten gültig.
        let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
        guard let paths = cfArray as? [String] else { return }

        let rootPath = rootURL.standardizedFileURL.path
        var appearedFiles: [(client: String, project: String, fileName: String)] = []

        for i in 0..<numEvents {
            let flags = eventFlags[i]
            let path = paths[i]

            // Nur echte Dateien interessieren uns hier – ein neu
            // angelegter Unterordner im Finder hat für sich genommen noch
            // keinen sinnvollen Asset-Titel/-Inhalt und wird deshalb NICHT
            // automatisch als Asset übernommen.
            guard flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile) != 0 else { continue }

            // "Aufgetaucht" heißt hier: neu angelegt ODER hierher
            // verschoben/umbenannt – deckt sowohl den direkten Finder-Drop
            // als auch z.B. einen Export ab, der zunächst unter einem
            // temporären Namen schreibt und erst danach umbenennt.
            let appearedFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)
                | FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)
            guard flags & appearedFlags != 0 else { continue }

            // Bei Renamed-Events feuert FSEvents sowohl für den alten
            // (nicht mehr existierenden) als auch für den neuen Pfad – der
            // Existenz-Check filtert den alten Pfad zuverlässig heraus.
            guard FileManager.default.fileExists(atPath: path) else { continue }
            guard path.hasPrefix(rootPath) else { continue }

            let relativePath = String(path.dropFirst(rootPath.count))
            let components = relativePath.split(separator: "/").map(String.init)

            // Nur Dateien EXAKT auf Projektordner-Ebene (Kunde/Projekt/
            // Datei) automatisch übernehmen.
            guard components.count == 3 else { continue }

            let fileName = components[2]
            guard !Self.isIgnoredFileName(fileName) else { continue }

            appearedFiles.append((client: components[0], project: components[1], fileName: fileName))
        }

        guard !appearedFiles.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for file in appearedFiles {
                self.onFileAppeared?(file.client, file.project, file.fileName)
            }
        }
    }

    /// Dateien, die zwar physisch im Projektordner auftauchen, aber nie
    /// als Asset gemeint sind: Finder-Beiwerk (`.DS_Store`), versteckte
    /// Dateien allgemein, Office-Sperrdateien (`~$...`) sowie typische
    /// unfertige Zwischendateien laufender Downloads (`.download`,
    /// `.crdownload`, `.part`).
    ///
    /// Ein noch laufender Export selbst (z.B. eine gerade wachsende
    /// `.mp4`) wird hier bewusst NICHT ausgefiltert – das Erkennen von
    /// "fertig vs. noch am Schreiben" übernimmt `PendingExportTracker`
    /// (Teil 2), nicht dieser Watcher.
    ///
    /// GEÄNDERT (Teil 2): `static`, damit `ProjectManager` beim Reconcile
    /// eines Projektordners (App-Start / Öffnen eines Projekts) exakt
    /// dieselbe Filterregel wiederverwenden kann, statt sie ein zweites
    /// Mal zu pflegen.
    static func isIgnoredFileName(_ fileName: String) -> Bool {
        // GEÄNDERT (Einstellungen-Ausbau): Versteckte Dateien lassen sich
        // über die Einstellungen zulassen (siehe
        // `FileSettings.ignoreHiddenFiles`). `.DS_Store` fällt damit
        // bewusst ebenfalls hierunter – wer versteckte Dateien sehen will,
        // will in aller Regel auch sehen, dass sie da sind.
        if AppSettingsStore.shared.data.files.ignoreHiddenFiles, fileName.hasPrefix(".") { return true }
        if fileName.hasPrefix("~$") { return true }
        let ignoredSuffixes = [".download", ".crdownload", ".part"]
        if ignoredSuffixes.contains(where: { fileName.hasSuffix($0) }) { return true }

        // NEU (Fix "Premiere-Projekt wird dupliziert importiert"): Die
        // eigentliche `.prproj`-Datei wird von `createProjectAndCopyTemplate`
        // automatisch angelegt und ist NIE als eigenständiges Asset gedacht
        // (sie IST das Projekt, nicht ein Asset darin) – weder beim
        // erstmaligen Finder-Drop/Export noch beim Reconcile soll sie
        // deshalb aufgenommen werden. Analog werden zwei weitere,
        // ausschließlich von Premiere selbst neben dem Projekt abgelegte
        // Begleitdateien ignoriert, die für den Nutzer kein eigenständiges
        // Asset darstellen:
        // - `.prin`: Premieres "Media Intelligence"-Suchindex, wird bei
        //   jedem Speichern/Arbeiten am Projekt neu geschrieben.
        // - `.cfa`: Premieres Audio-Preview-/Conform-Dateien.
        // Premiere-Autosaves selbst liegen in einem eigenen Unterordner
        // ("Adobe Premiere Pro Auto-Save") und tauchen wegen der
        // Tiefen-Beschränkung von Watcher/Reconcile ohnehin nie auf
        // Projektordner-Ebene auf – für sie ist über die `.prproj`-Endung
        // hier aber trotzdem zusätzlich abgesichert, falls Premiere doch
        // einmal direkt im Projektordner ablegt.
        let ignoredExtensions: Set<String> = ["prproj", "prin", "cfa"]
        let fileExtension = (fileName as NSString).pathExtension.lowercased()
        if ignoredExtensions.contains(fileExtension) { return true }

        return false
    }
}
