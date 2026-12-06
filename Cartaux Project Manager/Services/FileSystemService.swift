import Foundation
import CryptoKit
import AppKit

class FileSystemService {
    static let shared = FileSystemService()
    private init() {}

    // NEU ("Im Finder anzeigen"-Feature): Bündelt die Pfad-Konstruktion für
    // den Ordner EINES Kunden bzw. EINES Projekts an einer Stelle, statt sie
    // (wie bisher an >5 Stellen in dieser Datei) jedes Mal einzeln über
    // `overallURL.appendingPathComponent(...)` nachzubauen. Wird ab jetzt
    // zusätzlich zu den bestehenden Rename/Delete-Funktionen auch von den
    // neuen "Im Finder anzeigen"-Kontextmenü-Einträgen genutzt (siehe
    // SidebarView/ProjectListView).
    func clientFolderURL(clientName: String) -> URL? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        return overallURL.appendingPathComponent(clientName, isDirectory: true)
    }

    func projectFolderURL(clientName: String, projectName: String) -> URL? {
        guard let clientURL = clientFolderURL(clientName: clientName) else { return nil }
        return clientURL.appendingPathComponent(projectName, isDirectory: true)
    }

    /// NEU (Wunsch 2026-10-03): Die Premiere-Pro-Projektdatei (`.prproj`) eines
    /// Projekts – oder `nil`, wenn keine da ist.
    ///
    /// ⚠️ WARUM HIER UND NICHT IN DER ANSICHT: Seit es ZWEI Wege gibt, ein
    /// Projekt zu öffnen (⌘O bzw. das Logo in der Detailansicht UND der
    /// Doppelklick in der Projektliste), muss beide Male DASSELBE gefunden
    /// werden. Vorher stand die Suche nur in `ProjectDetailView`.
    ///
    /// Gesucht wird in der OBERSTEN Ebene des Projektordners (dort legt Premiere
    /// sie ab); die Endung wird ohne Rücksicht auf Groß-/Kleinschreibung
    /// verglichen – Adobe schreibt sie je nach Version anders.
    func premiereProjectURL(clientName: String, projectName: String) -> URL? {
        guard let overallURL = BookmarkService.shared.overallFolderURL,
              let folderURL = projectFolderURL(clientName: clientName, projectName: projectName) else {
            return nil
        }
        // Der Projektordner liegt außerhalb des App-Bereichs – ohne Sandbox
        // meldet der Aufruf `false`, der Zugriff ist dann ohnehin frei.
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil
        ) else { return nil }

        return entries.first { $0.pathExtension.lowercased() == "prproj" }
    }

    /// NEU (Startup-Preload, 2026-09-29): Die Datei-URL EINES Assets – die
    /// EINZIGE richtige Auflösung.
    ///
    /// ⚠️ WICHTIG, hier stand ein echter Fehler im Weg:
    /// `ProjectAsset.pathOrURL` enthält bei Dateien NUR DEN DATEINAMEN bzw.
    /// einen Pfad RELATIV ZUM PROJEKTORDNER – KEINEN absoluten Pfad.
    /// Nachgemessen an der echten Datenbank: ALLE 1791 Datei-Assets
    /// bestehen ausschließlich aus dem Dateinamen.
    ///
    /// Die vollständige URL entsteht deshalb erst hier:
    /// `OverallFolder/<Kundenname>/<Projektname>/<pathOrURL>`.
    ///
    /// `ProjectAsset.resolvedURL` (im Modell) macht dagegen
    /// `URL(fileURLWithPath: pathOrURL)` und landet bei einem reinen
    /// Dateinamen im ARBEITSVERZEICHNIS des Prozesses – bei einer
    /// sandboxed App ist das der eigene App-Container
    /// (`~/Library/Containers/<Bundle-ID>/Data/`). Genau daran sind die
    /// Thumbnail-Anfragen des `StartupPreloaders` gescheitert
    /// („Kein Thumbnail für ges2.png (Media-Scope: offen)“ mit einer URL im
    /// App-Container), bis er diese Funktion benutzt hat.
    ///
    /// MERKSATZ: Wer ein Asset in eine URL verwandeln will, benutzt IMMER
    /// diese Funktion – `ProjectDetailView.getURLForAsset` delegiert
    /// inzwischen ebenfalls hierher, damit es nur EINE Regel gibt.
    ///
    /// `nil` bei Ordnern (rein virtuell, `pathOrURL == ""`) und ohne
    /// gesetzten Overall Folder.
    func assetURL(for asset: ProjectAsset, clientName: String, projectName: String) -> URL? {
        // Ordner sind rein virtuell und haben (pathOrURL == "") keine
        // eigene Datei-URL. Ohne diesen Guard käme unten der Projektordner
        // selbst heraus.
        guard asset.type != .folder else { return nil }

        if asset.type == .link {
            var urlString = asset.pathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlString.lowercased().hasPrefix("http://"),
               !urlString.lowercased().hasPrefix("https://") {
                urlString = "https://" + urlString
            }
            return URL(string: urlString)
        }

        guard let folderURL = projectFolderURL(clientName: clientName, projectName: projectName) else {
            return nil
        }
        return folderURL.appendingPathComponent(asset.pathOrURL)
    }

    // NEU ("Im Finder anzeigen"-Feature): Zentrale Stelle für alle vier
    // "Im Finder anzeigen"-Kontextmenü-Einträge (Kunde/Projekt/Asset/
    // Bibliothek). Prüft vorher, ob mindestens eine der übergebenen URLs
    // noch tatsächlich existiert – ohne diesen Check würde
    // `activateFileViewerSelecting` bei einem inzwischen verschobenen/
    // gelöschten, aber in der App noch bekannten Pfad kommentarlos
    // fehlschlagen (Finder öffnet sich entweder gar nicht oder zeigt ein
    // component-loses Elternverzeichnis ohne jede Selektion). Der
    // Security-Scope für den jeweiligen Wurzelordner (Overall/Media Folder)
    // muss VOM AUFRUFER bereits geöffnet sein, siehe die einzelnen
    // Call-Sites – dieser Funktion kennt bewusst keinen der beiden
    // Wurzelordner selbst.
    func revealInFinder(urls: [URL]) {
        let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingURLs.isEmpty else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            return
        }
        ExternalOpener.revealInFinder(existingURLs)
    }
    
    func createClientFolder(clientName: String) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return false }
        
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }
        
        let clientFolderURL = overallURL.appendingPathComponent(clientName, isDirectory: true)
        
        do {
            if !FileManager.default.fileExists(atPath: clientFolderURL.path) {
                try FileManager.default.createDirectory(at: clientFolderURL, withIntermediateDirectories: true, attributes: nil)
            }
            return true
        } catch {
            print("Fehler beim Erstellen des Kundenordners: \(error)")
            return false
        }
    }
    
    /// GEÄNDERT (Einstellungen-Ausbau): `copyTemplate` erlaubt es, nur den
    /// leeren Projektordner anzulegen (siehe
    /// `ProjectSettings.copyTemplateOnCreate`). Vorher war das Kopieren
    /// fest eingebaut, und ohne gewähltes Template schlug die ganze
    /// Funktion fehl – man konnte also gar kein Projekt anlegen, bevor ein
    /// Template gesetzt war.
    func createProjectAndCopyTemplate(clientName: String, projectName: String, copyTemplate: Bool = true) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else {
            print("Overall Folder fehlt in den Einstellungen.")
            return false
        }

        // Das Template wird nur gebraucht, wenn tatsächlich kopiert werden
        // soll – die Prüfung steht deshalb bewusst INNERHALB dieses Zweigs.
        let templateURL = copyTemplate ? BookmarkService.shared.templateURL : nil
        if copyTemplate, templateURL == nil {
            print("Kein Premiere-Template in den Einstellungen gewählt.")
            return false
        }

        let overallAccess = overallURL.startAccessingSecurityScopedResource()
        let templateAccess = templateURL?.startAccessingSecurityScopedResource() ?? false

        defer {
            if overallAccess { overallURL.stopAccessingSecurityScopedResource() }
            if templateAccess, let templateURL { templateURL.stopAccessingSecurityScopedResource() }
        }

        let projectFolderURL = overallURL
            .appendingPathComponent(clientName, isDirectory: true)
            .appendingPathComponent(projectName, isDirectory: true)

        do {
            if !FileManager.default.fileExists(atPath: projectFolderURL.path) {
                try FileManager.default.createDirectory(at: projectFolderURL, withIntermediateDirectories: true, attributes: nil)
            }

            if let templateURL {
                let fileExtension = templateURL.pathExtension
                let destinationFileURL = projectFolderURL.appendingPathComponent("\(projectName).\(fileExtension)")

                if !FileManager.default.fileExists(atPath: destinationFileURL.path) {
                    try FileManager.default.copyItem(at: templateURL, to: destinationFileURL)
                    print("Projektordner erstellt und Template kopiert: \(destinationFileURL.path)")
                }
            }
            return true
        } catch {
            print("Fehler beim Erstellen des Projekts: \(error)")
            return false
        }
    }
    
    func copyAssetIntoProject(clientName: String, projectName: String, sourceURL: URL) -> String? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        
        defer {
            if accessGranted { overallURL.stopAccessingSecurityScopedResource() }
            if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }
        
        let projectFolderURL = overallURL
            .appendingPathComponent(clientName, isDirectory: true)
            .appendingPathComponent(projectName, isDirectory: true)
        
        let destinationURL = projectFolderURL.appendingPathComponent(sourceURL.lastPathComponent)
        
        do {

            try FileTransferBatch.perform([FileTransfer(source: sourceURL, destination: destinationURL)], move: false)
            print("Asset erfolgreich kopiert nach: \(destinationURL.path)")
            return sourceURL.lastPathComponent
        } catch {
            print("Fehler beim Kopieren des Assets: \(error)")
            return nil
        }
    }
    
    // NEU (Stammdateien-Feature, Punkt 4 des Feature-Plans): Verschiebt eine
    // physische Asset-Datei vom Projektordner `fromProjectName` in den
    // Projektordner `toProjectName` DESSELBEN Kunden ("In dieses Projekt
    // verschieben" für ein Stammasset, siehe
    // ProjectManager.moveMasterAssetIntoProject). ANDERS als
    // `copyAssetIntoProject` oben (kopiert und lässt das Original stehen):
    // ECHTES `moveItem` – die Datei existiert danach nur noch im
    // Zielordner, das Ursprungsprojekt verliert sie also.
    //
    // `newFileName` erlaubt dem Aufrufer, vorher per `uniqueFileName(...)`
    // einen kollisionsfreien Namen zu ermitteln und die Datei dabei direkt
    // umzubenennen (z.B. "Logo.png" -> "Logo (2).png", falls im Zielordner
    // bereits eine gleichnamige Datei liegt) – `nil` behält den
    // ursprünglichen Namen bei.
    func moveAssetFile(
        clientName: String,
        fromProjectName: String,
        toProjectName: String,
        fileName: String,
        newFileName: String? = nil
    ) -> String? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }

        guard let sourceFolderURL = projectFolderURL(clientName: clientName, projectName: fromProjectName),
              let destinationFolderURL = projectFolderURL(clientName: clientName, projectName: toProjectName) else {
            return nil
        }

        let sourceURL = sourceFolderURL.appendingPathComponent(fileName)
        let finalFileName = newFileName ?? fileName
        let destinationURL = destinationFolderURL.appendingPathComponent(finalFileName)

        do {
            try FileManager.default.createDirectory(at: destinationFolderURL, withIntermediateDirectories: true)

            try FileTransferBatch.perform([FileTransfer(source: sourceURL, destination: destinationURL)], move: true)
            return finalFileName
        } catch {
            print("Fehler beim Verschieben des Stammassets: \(error)")
            return nil
        }
    }

    // NEU ("In dieses Projekt kopieren"-Feature): Kopiert eine physische
    // Asset-Datei vom Projektordner `fromProjectName` in den Projektordner
    // `toProjectName` DESSELBEN Kunden ("Datei/Ordner in dieses Projekt
    // kopieren" für ein Stammasset, siehe
    // ProjectManager.copyMasterAssetIntoProject). ANDERS als
    // `moveAssetFile` oben (echtes `moveItem`, Original verschwindet):
    // `copyItem` – die Datei existiert danach in BEIDEN Projektordnern.
    // Exakt dasselbe `newFileName`-Kollisions-Muster wie bei
    // `moveAssetFile` (siehe dort, i.d.R. vorher per `uniqueFileName(...)`
    // ermittelt).
    func copyAssetFile(
        clientName: String,
        fromProjectName: String,
        toProjectName: String,
        fileName: String,
        newFileName: String? = nil
    ) -> String? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }

        guard let sourceFolderURL = projectFolderURL(clientName: clientName, projectName: fromProjectName),
              let destinationFolderURL = projectFolderURL(clientName: clientName, projectName: toProjectName) else {
            return nil
        }

        let sourceURL = sourceFolderURL.appendingPathComponent(fileName)
        let finalFileName = newFileName ?? fileName
        let destinationURL = destinationFolderURL.appendingPathComponent(finalFileName)

        do {
            try FileManager.default.createDirectory(at: destinationFolderURL, withIntermediateDirectories: true)

            try FileTransferBatch.perform([FileTransfer(source: sourceURL, destination: destinationURL)], move: false)
            return finalFileName
        } catch {
            print("Fehler beim Kopieren des Stammassets: \(error)")
            return nil
        }
    }

    // NEU (Stammdateien-Feature): Findet einen im Zielprojektordner noch
    // unbenutzten Dateinamen – bei Namenskollision nach dem Muster
    // „Baum [1]“, „Baum [2]“ … Wird VOR `moveAssetFile(...)` aufgerufen,
    // dessen `newFileName`-Parameter das Ergebnis hier entgegennimmt.
    //
    // GEÄNDERT (Wunsch 2026-10-06): Vorher „Baum (2)“, „Baum (3)“. Auf
    // ausdrücklichen Wunsch jetzt mit eckigen Klammern und bei 1 beginnend –
    // so heißt eine eingefügte Kopie wie erwartet „Baum [1]“ und nicht
    // „Baum (2)“ (die „(2)“ zählte mit, obwohl es die ERSTE Kopie ist).
    // Bewusst hier und nicht im neuen Einfügen-Befehl: Es gibt nur EINE Stelle,
    // die Namen bei Kollision vergibt – sonst hieße dieselbe Sache an zwei
    // Stellen anders.
    func uniqueFileName(_ fileName: String, inProjectFolder clientName: String, projectName: String) -> String {
        guard let overallURL = BookmarkService.shared.overallFolderURL,
              let folderURL = projectFolderURL(clientName: clientName, projectName: projectName) else {
            return fileName
        }
        let accessGranted = overallURL.startAccessingSecurityScopedResource()
        defer { if accessGranted { overallURL.stopAccessingSecurityScopedResource() } }

        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = fileName
        var counter = 1
        while FileManager.default.fileExists(atPath: folderURL.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) [\(counter)]" : "\(base) [\(counter)].\(ext)"
            counter += 1
        }
        return candidate
    }

    // NEU: Speichert ein vom Nutzer ausgewähltes PNG als Kunden-Icon.
    //
    // Bewusst NICHT im "Overall Folder" abgelegt (dort läge es unter einem
    // Security-Scoped-Bookmark, das man beim reinen Anzeigen jedes Mal neu
    // aktivieren müsste) – stattdessen im App-Support-Verzeichnis der App
    // selbst, wo unser Sandbox-Zugriff immer uneingeschränkt gilt. Der Name
    // ist an die Kunden-UUID gebunden, ein erneutes Setzen ersetzt also
    // einfach die vorhandene Datei.
    func saveClientIcon(sourceURL: URL, clientId: UUID) -> String? {
        let fileManager = FileManager.default
        guard let appSupportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        
        let iconsFolderURL = appSupportURL.appendingPathComponent("ClientIcons", isDirectory: true)
        let destinationURL = iconsFolderURL.appendingPathComponent("\(clientId.uuidString).png")
        
        // Die Quelldatei kommt aus einem NSOpenPanel und kann außerhalb des
        // Overall Folders liegen -> eigener, kurzlebiger Security-Scope nur
        // für den Kopiervorgang.
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        
        do {
            if !fileManager.fileExists(atPath: iconsFolderURL.path) {
                try fileManager.createDirectory(at: iconsFolderURL, withIntermediateDirectories: true, attributes: nil)
            }
            
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return destinationURL.path
        } catch {
            print("Fehler beim Speichern des Kunden-Icons: \(error)")
            return nil
        }
    }
    
    // NEU: Entfernt ein zuvor gesetztes Kunden-Icon wieder von der Platte.
    @discardableResult
    func deleteClientIcon(clientId: UUID) -> Bool {
        let fileManager = FileManager.default
        guard let appSupportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return false
        }
        
        let iconURL = appSupportURL
            .appendingPathComponent("ClientIcons", isDirectory: true)
            .appendingPathComponent("\(clientId.uuidString).png")
        
        do {
            if fileManager.fileExists(atPath: iconURL.path) {
                try fileManager.removeItem(at: iconURL)
                // NEU (2026-10-02): Der Kunden-Icon-Datei bleibt keine Datei
                // im Papierkorb – der Klang sagt trotzdem „ist weg", genau wie
                // beim Ablegen im Papierkorb (siehe `AppFeedback.deletionSound`).
                AppFeedback.deletionSound()
            }
            return true
        } catch {
            print("Fehler beim Löschen des Kunden-Icons: \(error)")
            return false
        }
    }
    
    // MARK: - Pinnwand
    //
    // NEU: Analog zu den Kunden-Icons oben liegen auch Pinnwand-Bilder und
    // -Hintergründe NICHT im "Overall Folder" (kein Security-Scope nötig
    // zum Anzeigen), sondern im App-eigenen Application-Support-
    // Verzeichnis – dort allerdings in einem eigenen Unterordner PRO KUNDE
    // (statt einer einzelnen, UUID-benannten Datei wie beim Icon), da ein
    // Kunde beliebig viele Pinnwand-Bilder haben kann. Der Ordner ist nach
    // der Kunden-UUID benannt, nicht nach dem Kundennamen – bewusst, damit
    // ein Umbenennen des Kunden hier (anders als bei den Ordnern im
    // Overall Folder) NICHT zu veralteten/verwaisten Pfaden führen kann.
    
    private func pinboardFolderURL(clientId: UUID) -> URL? {
        guard let appSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupportURL
            .appendingPathComponent("PinboardAssets", isDirectory: true)
            .appendingPathComponent(clientId.uuidString, isDirectory: true)
    }
    
    /// Liefert die vollständige URL zu einer bereits gespeicherten
    /// Pinnwand-Bild- oder Hintergrunddatei, ausgehend vom (in
    /// `PinboardImage.fileName`/`Pinboard.backgroundFileName` gespeicherten)
    /// reinen Dateinamen. Reine Pfadauflösung, prüft NICHT, ob die Datei
    /// tatsächlich existiert – kein Security-Scope nötig, da innerhalb des
    /// eigenen App-Containers (siehe ClientIconView als Vorbild für das
    /// Laden selbst per `NSImage(contentsOfFile:)`).
    func pinboardImageURL(clientId: UUID, fileName: String) -> URL {
        // Fällt bei fehlendem Application-Support-Verzeichnis (praktisch
        // nie der Fall) auf einen offensichtlich ungültigen Pfad zurück,
        // statt optional zu sein – konsistent mit dem Umgang mit
        // "leeren Ordnern" in ProjectDetailView.resolvedAssetURL.
        guard let folderURL = pinboardFolderURL(clientId: clientId) else {
            return URL(fileURLWithPath: "/__pinboard_nicht_verfuegbar__")
        }
        return folderURL.appendingPathComponent(fileName)
    }

    /// NEU (Startup-Preload, 2026-09-29): ALLE Bilddateien einer
    /// Kunden-Pinnwand – der Hintergrund (kundeneigener ODER app-weiter
    /// Standard) plus s‰mtliche Pinnwand-Bilder. Genau die Dateien, die
    /// `ClientPinboardView` beim Aufbau der Leinwand braucht.
    ///
    /// WARUM HIER und nicht in der View: Der `StartupPreloader` braucht
    /// exakt dieselbe Liste, um die Pinnwand der zuletzt besuchten Kunden
    /// vorab in den `PinboardImageCache` zu laden. Zwei Kopien derselben
    /// Auflˆsungs-Reihenfolge (kundeneigener Hintergrund schl‰gt
    /// Standard-Hintergrund) würden garantiert irgendwann auseinanderlaufen
    /// – dann w‰re das Vorgeladene nicht das Angezeigte, und der Nutzer
    /// wartete weiterhin auf dieselben Bilder.
    func pinboardAssetURLs(for client: Client, defaultBackgroundFileName: String?) -> [URL] {
        var urls: [URL] = []

        if let backgroundFileName = client.pinboard?.backgroundFileName {
            urls.append(pinboardImageURL(clientId: client.id, fileName: backgroundFileName))
        } else if let defaultBackgroundFileName {
            urls.append(defaultPinboardBackgroundURL(fileName: defaultBackgroundFileName))
        }

        urls.append(contentsOf: (client.pinboard?.images ?? []).map { image in
            pinboardImageURL(clientId: client.id, fileName: image.fileName)
        })

        return urls
    }
    
    /// NEU: Berechnet einen SHA256-Hash des Dateiinhalts – Grundlage der
    /// Pinnwand-Bild-Deduplizierung (siehe ProjectManager.addPinboardImage).
    /// Bewusst INHALTS- statt pfad-/namensbasiert: erkennt dieselbe Datei
    /// auch dann, wenn sie umbenannt oder aus einem anderen Ordner erneut
    /// hereingezogen wird. Gibt bei nicht lesbarer Quelle `nil` zurück
    /// (Aufrufer behandelt das dann einfach wie "kein Duplikat gefunden").
    ///
    /// ⚠️ `@concurrent` (2026-10-02): Diese Funktion liest die GANZE Datei.
    /// Sie wird u.a. beim Bibliothek-Import für jede importierte Datei
    /// aufgerufen – bis eben auf dem MainActor, weil eine `nonisolated
    /// async`-Funktion in Swift 6.2 auf dem Actor des AUFRUFERS läuft und der
    /// Aufrufer (ein TaskGroup-Kindtask im Import) MainActor-gebunden ist.
    /// Die Oberfläche stand damit für die Dauer des Hashens. `@concurrent`
    /// schickt die Arbeit auf den Nebenläufigkeits-Pool.
    @concurrent
    nonisolated func contentHash(of url: URL) async -> String? {
        Self.hashFile(at: url)
    }

    /// Die eigentliche Rechenarbeit – bewusst `nonisolated` und synchron:
    /// Sie greift auf keinen Akteur-Zustand zu (nur auf das Dateisystem) und
    /// kann deshalb aus jedem Kontext aufgerufen werden, auch aus einem
    /// synchronen MainActor-Pfad (siehe `ProjectManager.addPinboardImage`).
    ///
    /// ⚠️ BLOCKWEISE statt `Data(contentsOf:)`: Der Hash muss über jeden Byte
    /// der Datei laufen, das lässt sich nicht abkürzen. `Data(contentsOf:)`
    /// legt sie dafür aber KOMPLETT im Arbeitsspeicher ab – ein 4-GB-Video
    /// bedeutete 4 GB Speicher für eine Prüfsumme. SHA256 läuft auch
    /// stückweise; deshalb wird hier in 1-MB-Häppchen gelesen.
    nonisolated static func hashFile(at url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                if Task.isCancelled { return nil }
                hasher.update(data: chunk)
            }
        } catch {
            // A partial digest must never be used to discard an import
            // as a duplicate of another unreadable file.
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
    
    /// Kopiert ein vom Nutzer gewähltes Bild in den Pinnwand-Ordner des
    /// Kunden und gibt bei Erfolg den reinen DATEINAMEN zurück (z.B.
    /// "3F2A1B...-4C.jpg"), NICHT den vollen Pfad – siehe Kommentar bei
    /// `PinboardImage.fileName`.
    func savePinboardImage(sourceURL: URL, clientId: UUID) -> String? {
        let fileManager = FileManager.default
        guard let folderURL = pinboardFolderURL(clientId: clientId) else { return nil }
        
        let fileExtension = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension
        let fileName = "\(UUID().uuidString).\(fileExtension)"
        let destinationURL = folderURL.appendingPathComponent(fileName)
        
        // Die Quelldatei kommt aus einem NSOpenPanel oder einem Finder-Drop
        // und kann außerhalb des Overall Folders liegen -> eigener,
        // kurzlebiger Security-Scope nur für den Kopiervorgang (analog zu
        // saveClientIcon oben).
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        
        do {
            if !fileManager.fileExists(atPath: folderURL.path) {
                try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            }
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return fileName
        } catch {
            print("Fehler beim Speichern des Pinnwand-Bilds: \(error)")
            return nil
        }
    }
    
    /// Löscht eine einzelne, zuvor kopierte Pinnwand-Bilddatei wieder.
    @discardableResult
    func deletePinboardImage(clientId: UUID, fileName: String) -> Bool {
        guard let folderURL = pinboardFolderURL(clientId: clientId) else { return false }
        let fileURL = folderURL.appendingPathComponent(fileName)
        
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
                AppFeedback.deletionSound()
            }
            return true
        } catch {
            print("Fehler beim Löschen des Pinnwand-Bilds: \(error)")
            return false
        }
    }
    
    /// Kopiert ein vom Nutzer gewähltes Bild als neuen Pinnwand-Hintergrund
    /// (fester Basisname "background", die Endung folgt der Quelldatei).
    /// Ein vorher gesetzter eigener Hintergrund – ggf. mit ANDERER Endung –
    /// wird zuerst entfernt, damit nicht zwei "background.*"-Dateien
    /// parallel liegen bleiben.
    func savePinboardBackground(sourceURL: URL, clientId: UUID) -> String? {
        let fileManager = FileManager.default
        guard let folderURL = pinboardFolderURL(clientId: clientId) else { return nil }
        
        let fileExtension = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension
        let fileName = "background.\(fileExtension)"
        let destinationURL = folderURL.appendingPathComponent(fileName)
        
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        
        do {
            if !fileManager.fileExists(atPath: folderURL.path) {
                try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            }
            
            removeExistingBackgroundFiles(in: folderURL)
            
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return fileName
        } catch {
            print("Fehler beim Speichern des Pinnwand-Hintergrunds: \(error)")
            return nil
        }
    }
    
    /// Entfernt einen gesetzten eigenen Pinnwand-Hintergrund wieder (die
    /// Pinnwand fällt danach auf die eingebaute Standard-Textur zurück).
    @discardableResult
    func deletePinboardBackground(clientId: UUID) -> Bool {
        guard let folderURL = pinboardFolderURL(clientId: clientId) else { return false }
        removeExistingBackgroundFiles(in: folderURL)
        AppFeedback.deletionSound()
        return true
    }
    
    /// Sucht im übergebenen Pinnwand-Ordner nach Dateien mit dem Präfix
    /// "background." (Endung ist ja variabel, je nach zuletzt gewähltem
    /// Bildformat) und entfernt sie. Genutzt sowohl vor dem Setzen eines
    /// NEUEN Hintergrunds als auch beim expliziten Zurücksetzen.
    private func removeExistingBackgroundFiles(in folderURL: URL) {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil) else { return }
        
        for fileURL in contents where fileURL.lastPathComponent.hasPrefix("background.") {
            try? fileManager.removeItem(at: fileURL)
        }
    }
    
    /// Löscht den KOMPLETTEN Pinnwand-Ordner eines Kunden auf einmal
    /// (alle Bilder + Hintergrund), z.B. wenn der Kunde selbst gelöscht
    /// wird (siehe ProjectManager.deleteClient) – ein einzelner
    /// `removeItem`-Aufruf statt Datei für Datei.
    @discardableResult
    func deleteAllPinboardAssets(clientId: UUID) -> Bool {
        guard let folderURL = pinboardFolderURL(clientId: clientId) else { return false }
        
        do {
            if FileManager.default.fileExists(atPath: folderURL.path) {
                try FileManager.default.removeItem(at: folderURL)
                // ⚠️ Dieser Aufruf läuft beim Löschen eines KUNDEN direkt nach
                // dem Papierkorb-Vorgang des Kundenordners – zwei Aufrufe,
                // ein Ton: genau dafür ist die Drosselung da.
                AppFeedback.deletionSound()
            }
            return true
        } catch {
            print("Fehler beim Löschen der Pinnwand-Daten: \(error)")
            return false
        }
    }
    
    // MARK: - Globaler Standard-Pinnwand-Hintergrund
    
    // NEU: Anders als die obigen Pinnwand-Hintergründe ist dieser NICHT
    // pro Kunde, sondern app-weit – ein einzelner, gemeinsamer Ordner
    // (Geschwister von "PinboardAssets", nicht darunter verschachtelt).
    // Bewusst als eigener Top-Level-Ordner, damit das Löschen eines
    // einzelnen Kunden (deleteAllPinboardAssets/deleteClientFolder) den
    // globalen Standard niemals versehentlich mitreißen kann, selbst wenn
    // das Bild ursprünglich von dessen Pinnwand "befördert" wurde (siehe
    // ProjectManager.setPinboardBackgroundAsDefault – dort wird die Datei
    // in diesen Ordner KOPIERT, nicht referenziert).
    private var defaultPinboardBackgroundFolderURL: URL? {
        guard let appSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupportURL.appendingPathComponent("PinboardDefaultBackground", isDirectory: true)
    }
    
    /// Liefert die vollständige URL zu einer bereits gespeicherten
    /// Standardhintergrund-Datei, ausgehend vom reinen Dateinamen. Reine
    /// Pfadauflösung, analog zu `pinboardImageURL(clientId:fileName:)`.
    func defaultPinboardBackgroundURL(fileName: String) -> URL {
        guard let folderURL = defaultPinboardBackgroundFolderURL else {
            return URL(fileURLWithPath: "/__pinboard_default_nicht_verfuegbar__")
        }
        return folderURL.appendingPathComponent(fileName)
    }
    
    /// Ermittelt, OB gerade ein globaler Standardhintergrund gesetzt ist,
    /// und falls ja, dessen Dateinamen – durch simples Nachsehen im
    /// Dateisystem (kein separates Flag nötig, siehe Konzept). Wird einmal
    /// beim App-Start aufgerufen (ProjectManager.init), um die
    /// `@Observable`-Property `defaultPinboardBackgroundFileName` initial
    /// zu befüllen.
    func currentDefaultPinboardBackgroundFileName() -> String? {
        guard let folderURL = defaultPinboardBackgroundFolderURL,
              let contents = try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        return contents.first(where: { $0.lastPathComponent.hasPrefix("background.") })?.lastPathComponent
    }
    
    /// Kopiert die übergebene Bilddatei als neuen, app-weiten
    /// Standardhintergrund (fester Basisname "background", Endung folgt
    /// der Quelldatei – exakt dasselbe Muster wie `savePinboardBackground`
    /// pro Kunde). Ein vorher gesetzter Standard – ggf. mit anderer Endung
    /// – wird zuerst entfernt.
    func saveDefaultPinboardBackground(sourceURL: URL) -> String? {
        let fileManager = FileManager.default
        guard let folderURL = defaultPinboardBackgroundFolderURL else { return nil }
        
        let fileExtension = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension
        let fileName = "background.\(fileExtension)"
        let destinationURL = folderURL.appendingPathComponent(fileName)
        
        // Die Quelle ist hier i.d.R. bereits eine App-eigene Datei (aus dem
        // Pinnwand-Ordner EINES Kunden, siehe ProjectManager.setPinboardBackgroundAsDefault),
        // ein Security-Scope schadet als Vorsichtsmaßnahme aber trotzdem
        // nicht (z.B. falls dieser Pfad später auch direkt aus einem
        // NSOpenPanel heraus aufgerufen werden sollte).
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        
        do {
            if !fileManager.fileExists(atPath: folderURL.path) {
                try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            }
            
            removeExistingDefaultBackgroundFiles(in: folderURL)
            
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return fileName
        } catch {
            print("Fehler beim Speichern des Standard-Pinnwand-Hintergrunds: \(error)")
            return nil
        }
    }
    
    /// Entfernt den globalen Standardhintergrund wieder (alle Kunden ohne
    /// eigenen Hintergrund fallen danach wieder auf die eingebaute
    /// Standard-Textur zurück).
    @discardableResult
    func removeDefaultPinboardBackground() -> Bool {
        guard let folderURL = defaultPinboardBackgroundFolderURL else { return false }
        removeExistingDefaultBackgroundFiles(in: folderURL)
        return true
    }
    
    private func removeExistingDefaultBackgroundFiles(in folderURL: URL) {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil) else { return }
        
        for fileURL in contents where fileURL.lastPathComponent.hasPrefix("background.") {
            try? fileManager.removeItem(at: fileURL)
        }
    }
    
    @discardableResult
    func renameClientFolder(oldName: String, newName: String) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return false }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
        
        let oldURL = overallURL.appendingPathComponent(oldName, isDirectory: true)
        let newURL = overallURL.appendingPathComponent(newName, isDirectory: true)
        
        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            return true
        } catch {
            print("Fehler beim Umbenennen des Kundenordners: \(error)")
            return false
        }
    }
    
    /// Legt den Kundenordner in den PAPIERKORB (statt ihn endgültig zu
    /// löschen) und meldet ZURÜCK, wo er gelandet ist.
    ///
    /// GEÄNDERT (⌘Z, 2026-10-02): Vorher lief hier `removeItem` – der komplette
    /// Ordner samt Footage war danach unwiederbringlich weg. Damit ein
    /// versehentlich gelöschter Kunde rücknehmbar ist, muss der Ordner über den
    /// Papierkorb gehen.
    ///
    /// ⚠️ DER PREIS: Der Ordner belegt im Papierkorb weiterhin Platz, bis der
    /// Papierkorb geleert wird. Bei einem Kunden mit sehr viel Material ist das
    /// spürbar – dafür ist nichts mehr endgültig verloren.
    func trashClientFolder(clientName: String) -> TrashedFile? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }

        let clientURL = overallURL.appendingPathComponent(clientName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: clientURL.path) else { return nil }
        return trashing(clientURL)
    }

    @discardableResult
    func deleteClientFolder(clientName: String) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return false }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
        
        let clientURL = overallURL.appendingPathComponent(clientName, isDirectory: true)
        
        do {
            try FileManager.default.removeItem(at: clientURL)
            return true
        } catch {
            print("Fehler beim Löschen des Kundenordners: \(error)")
            return false
        }
    }
    
    @discardableResult
    func renameProjectFolder(clientName: String, oldProjectName: String, newProjectName: String) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return false }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
        
        let oldURL = overallURL.appendingPathComponent(clientName, isDirectory: true).appendingPathComponent(oldProjectName, isDirectory: true)
        let newURL = overallURL.appendingPathComponent(clientName, isDirectory: true).appendingPathComponent(newProjectName, isDirectory: true)
        
        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            // NEU: Der Ordner ist umbenannt, aber die darin liegende
            // Projektdatei (siehe `createProjectAndCopyTemplate`, dort wird
            // sie als "<projectName>.<templateExtension>" angelegt, z.B.
            // "Mein Projekt.prproj") trägt jetzt noch den ALTEN Namen. Wir
            // suchen im neuen Ordner gezielt nach einer Datei, deren
            // Dateiname (ohne Endung) exakt `oldProjectName` entspricht,
            // und benennen NUR diese eine Datei um – andere Assets im
            // Ordner (die ja ganz eigene Namen haben) bleiben unangetastet.
            renameProjectFileIfPresent(in: newURL, oldBaseName: oldProjectName, newBaseName: newProjectName)
            return true
        } catch {
            print("Fehler beim Umbenennen des Projektordners: \(error)")
            return false
        }
    }
    
    /// Sucht direkt im Projektordner (nicht rekursiv, damit z.B. Assets in
    /// Unterordnern nicht versehentlich erfasst werden) nach einer Datei,
    /// deren Name ohne Dateiendung exakt `oldBaseName` entspricht – das ist
    /// die von `createProjectAndCopyTemplate` erzeugte Premiere-Pro-
    /// Projektdatei ("<projectName>.<templateExtension>"). Wird eine
    /// gefunden, wird sie unter dem neuen Namen (gleiche Endung) umbenannt.
    /// Bewusst kein harter Fehler, falls keine solche Datei existiert (z.B.
    /// wenn sie der Nutzer manuell gelöscht hat) – das Umbenennen des
    /// Ordners selbst war ja trotzdem erfolgreich.
    private func renameProjectFileIfPresent(in projectFolderURL: URL, oldBaseName: String, newBaseName: String) {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: projectFolderURL, includingPropertiesForKeys: nil) else { return }
        
        for fileURL in contents {
            guard fileURL.deletingPathExtension().lastPathComponent == oldBaseName else { continue }
            
            let newFileURL = fileURL.deletingLastPathComponent()
                .appendingPathComponent(newBaseName)
                .appendingPathExtension(fileURL.pathExtension)
            
            do {
                try FileManager.default.moveItem(at: fileURL, to: newFileURL)
                print("Projektdatei umbenannt: \(fileURL.lastPathComponent) -> \(newFileURL.lastPathComponent)")
            } catch {
                print("Fehler beim Umbenennen der Projektdatei: \(error)")
            }
        }
    }
    
    /// Legt den Projektordner in den PAPIERKORB – Gegenstück zu
    /// `trashClientFolder`, gleiche Begründung.
    func trashProjectFolder(clientName: String, projectName: String) -> TrashedFile? {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return nil }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }

        let projectURL = overallURL
            .appendingPathComponent(clientName, isDirectory: true)
            .appendingPathComponent(projectName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: projectURL.path) else { return nil }
        return trashing(projectURL)
    }

    @discardableResult
    func deleteProjectFolder(clientName: String, projectName: String) -> Bool {
        guard let overallURL = BookmarkService.shared.overallFolderURL else { return false }
        let access = overallURL.startAccessingSecurityScopedResource()
        defer { if access { overallURL.stopAccessingSecurityScopedResource() } }
        
        let projectURL = overallURL.appendingPathComponent(clientName, isDirectory: true).appendingPathComponent(projectName, isDirectory: true)
        
        do {
            try FileManager.default.removeItem(at: projectURL)
            return true
        } catch {
            print("Fehler beim Löschen des Projektordners: \(error)")
            return false
        }
    }

    // MARK: - Bibliothek (Musik/Soundeffekte/Medien)
    //
    // NEU (Bibliothek-Feature, Phase 5): Der "Media Ordner" liegt – wie der
    // Overall Folder – außerhalb der App-Sandbox (Security-Scoped-
    // Bookmark, siehe BookmarkService.shared.mediaFolderURL). Anders als
    // bei den Pinnwand-Assets weiter oben (App-Support-Verzeichnis, dort
    // gilt unser Sandbox-Zugriff uneingeschränkt) braucht deshalb JEDE
    // Operation hier – auch reines Kopieren/Löschen – einen kurzlebigen
    // Security-Scope auf `mediaFolderURL`. Drei feste Unterordner
    // ("Music"/"SoundEffects"/"Media") halten die drei Bibliothek-Tabs im
    // Finder sauber getrennt und können nie miteinander kollidieren.

    private func mediaSubfolderURL(_ subfolder: String) -> URL? {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else { return nil }
        return mediaFolderURL.appendingPathComponent(subfolder, isDirectory: true)
    }

    private func soundSubfolderName(for category: SoundFileCategory) -> String {
        switch category {
        case .music: return "Music"
        case .soundEffect: return "SoundEffects"
        }
    }

    /// Kopiert eine vom Nutzer gewählte Audiodatei (Musik oder
    /// Soundeffekt, je nach `category`) in den passenden Unterordner des
    /// Media Ordners und gibt bei Erfolg den reinen DATEINAMEN zurück
    /// (nicht den vollen Pfad – siehe Kommentar bei `SoundFile.fileName`).
    ///
    /// Bei einer Namenskollision am Zielort (zwei Quelldateien aus
    /// unterschiedlichen Ordnern heißen zufällig gleich, z.B. zwei
    /// "Track.wav" aus verschiedenen Sample-Packs) wird – ANDERS als bei
    /// `copyAssetIntoProject` weiter oben, das vorhandene Dateien am
    /// Zielort einfach überschreibt – ein UUID-Präfix vorangestellt. Das
    /// ist hier bewusst so, weil zwei Bibliothek-Importe aus komplett
    /// unabhängigen Quellen stammen können; ein stilles Überschreiben
    /// würde sonst unbemerkt einen bereits importierten Track zerstören.
    /// ⚠️ GEÄNDERT (2026-10-02): Das Kopieren selbst ist in `copyFile(_:into:)`
    /// ausgelagert und läuft `@concurrent` – also NICHT auf dem MainActor.
    /// Das Suchen/Erzeugen des Zielordners (wenige Millisekunden, braucht die
    /// Bookmark) bleibt hier. Das Kopieren großer Dateien – bei Videos schnell
    /// hunderte MB – hat vorher die Oberfläche blockiert.
    func copySoundFile(sourceURL: URL, category: SoundFileCategory) async -> String? {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL,
              let folderURL = mediaSubfolderURL(soundSubfolderName(for: category)) else {
            print("Media Ordner ist nicht konfiguriert.")
            return nil
        }

        let mediaAccess = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if mediaAccess { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        return await copyFile(sourceURL: sourceURL, into: folderURL)
    }

    /// Ein Kopiervorgang in einen bereits aufgelösten Zielordner.
    ///
    /// ⚠️ `@concurrent` UND `nonisolated`: Hier wird nur gerechnet und
    /// geschrieben, kein Akteur-Zustand angefasst. Der Zielordner kommt
    /// deshalb als Parameter herein, statt hier aus dem Bookmark gelesen zu
    /// werden – ein Lesezugriff auf das Bookmark wäre MainActor-isoliert und
    /// würde die Arbeit genau dorthin zurückholen, wo sie nicht hingehört.
    ///
    /// Bei einer Namenskollision am Zielort (zwei Quelldateien aus
    /// unterschiedlichen Ordnern heißen zufällig gleich) wird – anders als bei
    /// `copyAssetIntoProject` – ein UUID-Präfix vorangestellt: Ein stilles
    /// Überschreiben würde sonst unbemerkt eine bereits importierte Datei
    /// zerstören.
    @concurrent
    nonisolated func copyFile(sourceURL: URL, into folderURL: URL) async -> String? {
        let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        var fileName = sourceURL.lastPathComponent
        var destinationURL = folderURL.appendingPathComponent(fileName)

        do {
            if !fileManager.fileExists(atPath: folderURL.path) {
                try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            }

            if fileManager.fileExists(atPath: destinationURL.path) {
                fileName = "\(UUID().uuidString)_\(sourceURL.lastPathComponent)"
                destinationURL = folderURL.appendingPathComponent(fileName)
            }

            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return fileName
        } catch {
            // ⚠️ MIT Dateinamen: Bei einem Stapel-Import ist die Meldung sonst
            // nicht zuzuordnen.
            print("Fehler beim Kopieren von \(sourceURL.lastPathComponent): \(error)")
            return nil
        }
    }

    /// Kopiert eine vom Nutzer gewählte Datei (beliebiger Typ) in den
    /// "Media"-Unterordner des Media Ordners – exakt dasselbe
    /// Kollisions-/Rückgabemuster wie `copySoundFile` oben (inkl.
    /// UUID-Präfix bei Namenskollision).
    func copyMediaFile(sourceURL: URL) async -> String? {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL,
              let folderURL = mediaSubfolderURL("Media") else {
            print("Media Ordner ist nicht konfiguriert.")
            return nil
        }

        let mediaAccess = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if mediaAccess { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        return await copyFile(sourceURL: sourceURL, into: folderURL)
    }

    /// Liefert die vollständige URL zu einer bereits importierten
    /// Audiodatei, ausgehend vom (in `SoundFile.fileName` gespeicherten)
    /// reinen Dateinamen. Reine Pfadauflösung, bewusst OHNE eigenen
    /// Security-Scope hier – anders als beim Kopieren oben müssen
    /// Abspielen (`AudioPlaybackService`) und Waveform-Berechnung
    /// (`WaveformGenerator`) den Scope über ihre gesamte, potenziell
    /// länger laufende Operation offen halten, nicht nur für den kurzen
    /// Moment der reinen Pfadbildung hier – der jeweilige Aufrufer
    /// übernimmt das selbst.
    func soundFileURL(fileName: String, category: SoundFileCategory) -> URL {
        guard let folderURL = mediaSubfolderURL(soundSubfolderName(for: category)) else {
            return URL(fileURLWithPath: "/__media_ordner_nicht_verfuegbar__")
        }
        return folderURL.appendingPathComponent(fileName)
    }

    /// Analog zu `soundFileURL(fileName:category:)`, für den
    /// "Medien"-Tab.
    func mediaFileURL(fileName: String) -> URL {
        guard let folderURL = mediaSubfolderURL("Media") else {
            return URL(fileURLWithPath: "/__media_ordner_nicht_verfuegbar__")
        }
        return folderURL.appendingPathComponent(fileName)
    }

    /// NEU (Bugfix „Drag ins Medien-Fenster erzeugt Kopien"): Liegt `url`
    /// schon IM Media Ordner (oder einem seiner Unterordner)?
    ///
    /// Gebraucht wird das, um einen Drag zu erkennen, der aus der
    /// Bibliothek SELBST stammt: Wer eine Kachel im Medien-Tab anfasst und
    /// über demselben Fenster wieder loslässt, hat die Datei nicht „neu",
    /// sondern nur innerhalb der App bewegt. Ohne diese Prüfung lief sie
    /// durch den Import-Handler ein zweites Mal in den Media Ordner – und
    /// weil der Zielname dann schon belegt ist, entstand dort eine Kopie
    /// mit UUID-Präfix. Genau das war das gemeldete Verhalten.
    ///
    /// Reine Pfad-Prüfung, KEIN Dateizugriff: Der Security-Scope des Media
    /// Ordners ist dafür nicht nötig (und es schadet auch nicht, wenn die
    /// Datei inzwischen gar nicht mehr existiert).
    ///
    /// Verglichen wird der normalisierte Pfad, und zwar einmal mit und
    /// einmal ohne Auflösung von Verweisen (Symlinks): Je nachdem, über
    /// welchen Weg dieselbe Datei gezogen wurde (z.B. `/var` gegen
    /// `/private/var`), liefert nur eine der beiden Formen einen Treffer.
    /// Der Schrägstrich im Präfix-Vergleich verhindert, dass ein Ordner
    /// „MediaAlt" fälschlich als innerhalb von „Media" liegend gilt.
    func isInsideMediaFolder(_ url: URL) -> Bool {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else { return false }

        let rootPaths = [
            mediaFolderURL.standardizedFileURL.path,
            mediaFolderURL.standardizedFileURL.resolvingSymlinksInPath().path
        ]
        let candidatePaths = [
            url.standardizedFileURL.path,
            url.standardizedFileURL.resolvingSymlinksInPath().path
        ]

        for root in rootPaths {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            for candidate in candidatePaths where candidate == root || candidate.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    /// Löscht eine einzelne, zuvor importierte Audiodatei wieder von der
    /// Platte (Musik oder Soundeffekt, je nach `category`).
    ///
    /// GEÄNDERT (Löschregel, 2026-09-30): in den PAPIERKORB statt endgültig
    /// (siehe die Begründung bei `moveToTrash`). Bis hierher verschwand die
    /// Datei ohne Rückweg.
    ///
    /// GEÄNDERT (⌘Z, 2026-10-02): heißt jetzt `trashSoundFile` und meldet
    /// ZURÜCK, wo die Datei im Papierkorb gelandet ist – nur damit lässt sie
    /// sich später wieder hervorholen (siehe `restoreFromTrash`).
    /// `nil` heißt: Es wurde keine Datei angefasst (sie fehlte schon, oder
    /// das Verschieben ging schief).
    @discardableResult
    func trashSoundFile(fileName: String, category: SoundFileCategory) -> TrashedFile? {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else { return nil }
        let access = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if access { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        let fileURL = soundFileURL(fileName: fileName, category: category)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return trashing(fileURL)
    }

    /// Analog zu `deleteSoundFile(fileName:category:)`, für den
    /// "Medien"-Tab.
    // MARK: - Löschen: Papierkorb oder endgültig

    /// Ab dieser Größe wird eine Datei NICHT mehr in den Papierkorb gelegt,
    /// sondern – nach ausdrücklicher Vorwarnung – endgültig gelöscht.
    ///
    /// ⚠️ WARUM ÜBERHAUPT EINE GRENZE: Der Papierkorb liegt auf demselben
    /// Laufwerk. Eine Datei dieser Größenordnung belegt dort weiterhin ihren
    /// Platz, bis der Papierkorb geleert wird. Wer ein großes Projekt
    /// aufräumt, will den Platz aber genau jetzt zurück – deshalb oberhalb
    /// dieser Grenze der ehrliche Weg (warnen und endgültig löschen) statt
    /// eines stillen Zwischenlagers, das nichts freigibt.
    static let permanentDeletionThreshold: Int64 = 10 * 1024 * 1024 * 1024

    /// Die Größe einer Datei in Bytes. `nil`, wenn sie nicht (mehr) existiert
    /// oder sich nicht lesen lässt.
    func byteSize(of url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values?.fileSize else { return nil }
        return Int64(size)
    }

    /// Legt eine Datei in den Papierkorb.
    ///
    /// ⚠️ WARUM `trashItem` UND NICHT `removeItem`: `removeItem` löscht
    /// endgültig. Bis hierher hat das Programm die Dateien beim Löschen eines
    /// Eintrags GAR NICHT angefasst (sie blieben liegen) – sie ab jetzt ohne
    /// Rückweg zu entfernen wäre ein Sprung ins Kalte. Der Papierkorb ist der
    /// Rückweg, und der Nutzer hat ihn ausdrücklich so gewünscht.
    @discardableResult
    func moveToTrash(_ url: URL) -> Bool {
        trashing(url) != nil
    }

    // MARK: - Papierkorb mit Rückweg (⌘Z)

    /// Eine Datei, die im Papierkorb liegt – samt dem Ort, an dem sie vorher
    /// lag. Das ist der Rückweg für „⌘Z macht ein Löschen rückgängig".
    struct TrashedFile {
        let trashedURL: URL
        let originalURL: URL

        /// Der Name, den die Datei VOR dem Löschen hatte – daraus findet der
        /// Aufrufer den zugehörigen Modelleintrag wieder.
        var originalFileName: String { originalURL.lastPathComponent }
    }

    /// Legt eine Datei in den Papierkorb und meldet ZURÜCK, wo sie gelandet
    /// ist.
    ///
    /// ⚠️ WARUM DER RÜCKGABEWERT NÖTIG IST: Der Papierkorb vergibt bei einem
    /// belegten Namen einen EIGENEN Namen (gemessen am 2026-10-02: derselbe
    /// Dateiname liegt beim zweiten Mal als „name.txt 17-42-39-335.txt" dort).
    /// Der Zielort lässt sich also nicht aus dem alten Pfad ableiten – er muss
    /// im Moment des Löschens festgehalten werden, sonst findet das
    /// Zurückholen die Datei nicht mehr.
    func trashing(_ url: URL) -> TrashedFile? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            return nil
        }
        guard let trashedURL = resulting as URL? else { return nil }
        // NEU (2026-10-02): Jetzt klingt es wie im Finder. ⚠️ HIER und nicht in
        // den einzelnen `trash…`-Funktionen: Das ist der gemeinsame Kern von
        // ALLEN Papierkorb-Vorgängen (Datei, Ordner, Kunde, Projekt,
        // Bibliothek) – eine Zeile deckt alles ab, und keine künftige
        // Löschfunktion kann vergessen werden. Der Klang ist gedrosselt, damit
        // 30 markierte Dateien EINEN Ton ergeben (siehe
        // `AppFeedback.deletionSound`).
        AppFeedback.deletionSound()
        return TrashedFile(trashedURL: trashedURL, originalURL: url)
    }

    /// Holt eine Datei aus dem Papierkorb an ihren alten Platz zurück.
    ///
    /// RÜCKGABE: die URL, an der die Datei JETZT liegt – oder `nil`, wenn es
    /// nicht ging (Papierkorb inzwischen geleert, Datei verschwunden). Der
    /// Name kann sich vom alten unterscheiden, wenn am alten Platz inzwischen
    /// etwas anderes liegt: Dann wird nicht überschrieben, sondern nach
    /// Finder-Muster „… (2)" danebengelegt – und der Aufrufer muss den neuen
    /// Namen ins Modell übernehmen.
    ///
    /// ⚠️ GEMESSEN (2026-10-02, `/tmp/trashprobe`): `moveItem` wirft, wenn am
    /// Ziel schon etwas liegt („an item with the same name already exists") –
    /// es überschreibt NICHT. Der Rückweg kann also nichts zerstören;
    /// schlimmstenfalls gelingt er nicht.
    ///
    /// ⚠️ FUNKTIONIERT NUR OHNE SANDBOX: `~/.Trash` liegt außerhalb jedes
    /// App-Containers. Seit 2026-09-30 läuft diese App ohne Sandbox (siehe
    /// `SandboxExitMigration`) – deshalb ist der Weg frei. In einer Sandbox
    /// wäre er es nicht, und dann bliebe das Löschen endgültig.
    func restoreFromTrash(_ file: TrashedFile) -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: file.trashedURL.path) else { return nil }

        var destination = file.originalURL
        if fileManager.fileExists(atPath: destination.path) {
            let directory = file.originalURL.deletingLastPathComponent()
            let ext = file.originalURL.pathExtension
            let base = file.originalURL.deletingPathExtension().lastPathComponent
            var counter = 2
            repeat {
                let name = ext.isEmpty
                    ? "\(base) (\(counter))"
                    : "\(base) (\(counter)).\(ext)"
                destination = directory.appendingPathComponent(name)
                counter += 1
            } while fileManager.fileExists(atPath: destination.path)
        }

        do {
            try fileManager.moveItem(at: file.trashedURL, to: destination)
            return destination
        } catch {
            print("Zurückholen aus dem Papierkorb fehlgeschlagen (\(file.trashedURL.lastPathComponent)): \(error)")
            return nil
        }
    }

    /// Löscht eine Datei endgültig. Nur nach Vorwarnung verwenden, wenn die
    /// Datei über `permanentDeletionThreshold` liegt (siehe die Aufrufer in
    /// `ProjectDetailView`).
    @discardableResult
    func deletePermanently(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            // Auch das endgültige Löschen bestätigt sich hörbar – für den
            // Nutzer ist der Unterschied (Papierkorb oder nicht) im Moment des
            // Löschens nicht die Frage, sondern ob es passiert ist.
            AppFeedback.deletionSound()
            return true
        } catch {
            return false
        }
    }

    /// NEU (Umbenennen, 2026-09-30): Benennt eine Datei AN ORT UND STELLE um.
    ///
    /// Der Ordner bleibt derselbe, die Dateiendung bleibt dieselbe, nur der
    /// Basisname ändert sich.
    ///
    /// ⚠️ KOLLISION: Ist der Wunsch _schon belegt, wird der nächste freie
    /// Name nach Finder-Muster angehängt ("Urlaub (2).mov"). Das ist bewusst
    /// so und nicht "dann eben nicht": Der Aufrufer übernimmt den
    /// zurückgegebenen Namen als Titel, dadurch stimmen Listenname und
    /// Dateiname IMMER überein. Ein stiller Fehlschlag würde genau das
    /// auseinanderlaufen lassen, was dieses Feature beheben soll.
    ///
    /// RÜCKGABE: die neue URL, oder `nil`, wenn nichts angefasst wurde
    /// (leerer Name, Fehler). Bei `nil` liegt die Datei unverändert am alten
    /// Platz – der Aufrufer darf dann auch das Modell nicht umschreiben.
    func renameFile(at url: URL, newBaseName: String) -> URL? {
        let base = newBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }

        // Der Overall Folder steckt hinter einem Security-Scoped-Bookmark –
        // ohne das aktive Zugriffsrecht schlägt `moveItem` in der Sandbox
        // fehl (gleiches Muster wie in `uniqueFileName`).
        let overallURL = BookmarkService.shared.overallFolderURL
        let access = overallURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { overallURL?.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        let ext = url.pathExtension
        let directoryURL = url.deletingLastPathComponent()

        func destinationURL(for baseName: String) -> URL {
            // ⚠️ KEINE DOPPELTE ENDUNG: Der Aufrufer darf den Namen MIT Endung
            // übergeben – das tut das Mehrfach-Umbenennen bewusst, damit der
            // Eintrag in der Liste den echten Finder-Namen zeigt (siehe
            // `MultiRenamePlanner`). Steht die Endung schon dran, wird sie
            // nicht noch einmal angehängt – sonst hieße die Datei danach
            // „Urlaub [1].mov.mov".
            let hasExtensionAlready = !ext.isEmpty
                && baseName.lowercased().hasSuffix("." + ext.lowercased())
            let fileName = (ext.isEmpty || hasExtensionAlready) ? baseName : "\(baseName).\(ext)"
            return directoryURL.appendingPathComponent(fileName)
        }

        var newURL = destinationURL(for: base)
        if newURL.standardizedFileURL == url.standardizedFileURL { return url }

        // ⚠️ NUR GROSS-/KLEINSCHREIBUNG: Auf einem Fall-unsensitiven Volume
        // (APFS-Standard) findet `fileExists` die Datei unter ihrem EIGENEN
        // Pfad wieder. Ohne diese Prüfung hieße „urlaub.mov" → „Urlaub.mov"
        // danach „Urlaub (2).mov" – obwohl nur die Schreibweise gemeint war.
        // Verglichen wird deshalb ohne Rücksicht auf Groß-/Kleinschreibung.
        let isCaseOnlyChange = newURL.path.lowercased() == url.path.lowercased()

        if !isCaseOnlyChange {
            var counter = 2
            while fileManager.fileExists(atPath: newURL.path) {
                newURL = destinationURL(for: "\(base) (\(counter))")
                counter += 1
            }
        }

        do {
            try fileManager.moveItem(at: url, to: newURL)
            return newURL
        } catch {
            print("Fehler beim Umbenennen von \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    /// GEÄNDERT (⌘Z, 2026-10-02): heißt jetzt `trashMediaFile` und meldet den
    /// Papierkorb-Ort zurück – gleiche Begründung wie bei `trashSoundFile`.
    @discardableResult
    func trashMediaFile(fileName: String) -> TrashedFile? {
        guard let mediaFolderURL = BookmarkService.shared.mediaFolderURL else { return nil }
        let access = mediaFolderURL.startAccessingSecurityScopedResource()
        defer { if access { mediaFolderURL.stopAccessingSecurityScopedResource() } }

        let fileURL = mediaFileURL(fileName: fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return trashing(fileURL)
    }

    // Hinweis: Die inhaltsbasierte Duplikatserkennung beim Import nutzt
    // die bereits weiter oben vorhandene `contentHash(of:)`-Methode
    // (ursprünglich für die Pinnwand-Bilder eingeführt) – bewusst NICHT
    // hier erneut implementiert, da sie bereits allgemein genug ist
    // (nimmt eine beliebige `URL`, kümmert sich selbst um ihren eigenen
    // Security-Scope) und 1:1 für Musik-/Soundeffekt-/Medien-Dateien
    // wiederverwendet werden kann (siehe MediaLibraryManager.
    // importSoundFiles/importMediaFiles).
}
