import Foundation
import AppKit

// MARK: - ZIP-Feature: Packen & Entpacken von Assets

/// NEU (ZIP-Feature): Die komplette Modell-Seite des Features.
///
/// GRUNDPRINZIP (siehe Feature-Plan §1): Ein ZIP ist KEIN eigener
/// `AssetType`, sondern ein ganz normales `.file`-Asset, dessen
/// `pathOrURL` auf ".zip" endet (`ProjectAsset.isZipArchive`). Dadurch
/// funktionieren Drag & Drop, QuickLook, Umsortieren, Verschieben/Kopieren
/// in andere Projekte, Stammassets und – der wichtigste Punkt – der
/// Duplikat-Abgleich des `ProjectFolderWatcher`
/// (`allFilePathOrURLsRecursively`) ohne eine einzige Änderung weiter.
///
/// ABLAUF-BESONDERHEIT (Wunsch des Nutzers): Das Ziel-Asset wird SOFORT
/// ins Modell eingefügt und ist damit sichtbar, während die Datei im
/// Hintergrund noch geschrieben/entpackt wird. Darüber läuft in der UI ein
/// Ladebalken mit Prozentanzeige (siehe `zipOperations` und
/// `AssetItemView`), die Kachel ist bis zum Abschluss nicht benutzbar.
/// Angenehmer Nebeneffekt: Weil der Dateiname ab diesem Moment im Modell
/// steht, ignorieren `ProjectFolderWatcher`/`beginTrackingIfNeeded`/
/// `reconcileFolder` die gerade wachsende `.zip`-Datei automatisch und
/// legen weder ein Duplikat noch einen Pending-Platzhalter an.
extension ProjectManager {

    // MARK: - Fortschritts-Typ

    struct ZipOperation: Equatable {
        enum Kind: Equatable {
            case packing
            case extracting
        }

        let kind: Kind
        var fraction: Double   // 0.0 ... 1.0

        // NEU (Ladebalken-UI, `AssetItemView`): Nur bei `.extracting`
        // gesetzt – die ID des ZIP-Assets, aus dem gerade entpackt wird
        // (siehe `unzipAsset` unten). Der neu angelegte Ziel-ORDNER bleibt
        // dabei ganz normal gestylt; der Ladebalken erscheint stattdessen
        // auf DIESEM (dem Quell-ZIP-)Asset – exakt wie der Nutzer es
        // wollte ("Knopf bleibt orange, Ladebalken drüber"). `nil` bei
        // `.packing`, da dort Operation und sichtbares Platzhalter-Asset
        // ohnehin dieselbe ID teilen (`zipOperations[newAsset.id]`).
        var sourceZipAssetID: UUID? = nil
    }

    // MARK: - Quellen für ein Archiv sammeln

    /// Wandelt eine Auswahl von Asset-IDs in die Liste der zu packenden
    /// Einträge um.
    ///
    /// REGELN:
    /// - `.link`-Assets werden ignoriert (reine Metadaten, es gibt keine
    ///   Datei zum Packen).
    /// - Für `.file` wird `pathOrURL` (der ECHTE Dateiname) als Archivname
    ///   verwendet, NICHT `title`: `title` ist frei umbenennbar und hat
    ///   dann womöglich keine Endung mehr – ein Archiv mit endungslosen
    ///   Dateien wäre für den Empfänger unbrauchbar.
    /// - `.folder`-Assets werden rekursiv als Pfad-Prefix abgebildet
    ///   ("Ordnername/Datei.png"), plus je einem eigenen Ordner-Eintrag,
    ///   damit auch LEERE Ordner im Archiv erhalten bleiben.
    /// - `stripSingleFolderPrefix`: wird genau EIN Ordner gezippt, landet
    ///   dessen Name NICHT zusätzlich als Prefix im Archiv – gepackt wird
    ///   dann "der Inhalt des Ordners" (Anforderung), und der Ordnername
    ///   steckt ohnehin schon im Archivnamen.
    func zipEntrySources(
        forAssetIDs ids: Set<UUID>,
        in project: Project,
        client: Client,
        stripSingleFolderPrefix: Bool = false
    ) -> [ZipEntrySource] {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return []
        }

        // BUGFIX-Muster wie bei `addFileAsset`: Namen LIVE aus `clients`
        // lesen, nicht aus den übergebenen (ggf. veralteten) Structs.
        let clientName = clients[clientIndex].name
        let projectName = clients[clientIndex].projects[projectIndex].name

        guard let folderURL = FileSystemService.shared.projectFolderURL(
            clientName: clientName,
            projectName: projectName
        ) else {
            return []
        }

        let assets = clients[clientIndex].projects[projectIndex].assets

        var result: [ZipEntrySource] = []
        var usedPaths = Set<String>()

        func uniqueFilePath(_ path: String) -> String {
            guard usedPaths.contains(path) else {
                usedPaths.insert(path)
                return path
            }
            let nsPath = path as NSString
            let directory = nsPath.deletingLastPathComponent
            let lastComponent = nsPath.lastPathComponent as NSString
            let base = lastComponent.deletingPathExtension
            let ext = lastComponent.pathExtension
            var counter = 2
            while true {
                let name = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                let candidate = directory.isEmpty ? name : "\(directory)/\(name)"
                if !usedPaths.contains(candidate) {
                    usedPaths.insert(candidate)
                    return candidate
                }
                counter += 1
            }
        }

        func uniqueDirectoryPath(_ path: String) -> String {
            var candidate = path
            var counter = 2
            while usedPaths.contains(candidate) {
                let trimmed = String(path.dropLast())   // schließenden "/" entfernen
                candidate = "\(trimmed) (\(counter))/"
                counter += 1
            }
            usedPaths.insert(candidate)
            return candidate
        }

        func add(asset: ProjectAsset, prefix: String) {
            switch asset.type {
            case .link:
                return

            case .file:
                guard !asset.pathOrURL.isEmpty else { return }
                let path = uniqueFilePath(prefix + asset.pathOrURL)
                result.append(ZipEntrySource(
                    relativePath: path,
                    sourceURL: folderURL.appendingPathComponent(asset.pathOrURL)
                ))

            case .folder:
                let children = asset.children ?? []
                let childPrefix: String
                if prefix.isEmpty && stripSingleFolderPrefix {
                    childPrefix = ""
                } else {
                    let directoryPath = uniqueDirectoryPath(prefix + Self.sanitizedPathComponent(asset.title) + "/")
                    result.append(.directory(directoryPath))
                    childPrefix = directoryPath
                }
                for child in children {
                    add(asset: child, prefix: childPrefix)
                }
            }
        }

        // In BAUM-Reihenfolge laufen (nicht in der zufälligen Reihenfolge
        // des `Set`), damit das Archiv dieselbe Sortierung hat wie die
        // Ansicht.
        func walk(_ list: [ProjectAsset]) {
            for asset in list {
                if ids.contains(asset.id) {
                    add(asset: asset, prefix: "")
                } else if asset.type == .folder, let children = asset.children {
                    walk(children)
                }
            }
        }

        walk(assets)
        return result
    }

    // MARK: - Packen

    /// Legt SOFORT ein sichtbares ZIP-Asset an (mit laufendem Ladebalken,
    /// siehe `zipOperations`) und schreibt die Datei danach im Hintergrund.
    ///
    /// - `name`: der im Alert eingegebene Name, OHNE ".zip".
    /// - `insertAfterAssetID`: das rechtsgeklickte Asset – das ZIP landet
    ///   direkt dahinter auf DERSELBEN Ebene (auch innerhalb eines
    ///   Ordners), statt überraschend am Listenende.
    @discardableResult
    func createZipAsset(
        named name: String,
        fromAssetIDs ids: Set<UUID>,
        insertAfterAssetID: UUID?,
        stripSingleFolderPrefix: Bool,
        in project: Project,
        in client: Client
    ) -> UUID? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }) else {
            return nil
        }

        let clientName = clients[clientIndex].name
        let projectName = clients[clientIndex].projects[projectIndex].name

        let entries = zipEntrySources(
            forAssetIDs: ids,
            in: project,
            client: client,
            stripSingleFolderPrefix: stripSingleFolderPrefix
        )
        // Nichts Packbares (z.B. nur Links ausgewählt) -> kein leeres
        // Archiv anlegen. NEU: mit lesbarer Begründung statt nur Ton.
        guard !entries.isEmpty else {
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            AppFeedback.errorBeep()
            zipErrorMessage = "Es gibt nichts zu packen – Links lassen sich nicht in ein Archiv aufnehmen."
            return nil
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmed.isEmpty ? "Archiv" : Self.sanitizedPathComponent(trimmed)
        let fileName = FileSystemService.shared.uniqueFileName(
            "\(baseName).zip",
            inProjectFolder: clientName,
            projectName: projectName
        )

        // `title == pathOrURL` ist bewusst identisch zu allen anderen
        // Datei-Assets (siehe `preparedFileAsset`/`handleExternalFileAppeared`).
        let newAsset = ProjectAsset(title: fileName, type: .file, pathOrURL: fileName)

        var assets = clients[clientIndex].projects[projectIndex].assets
        if !Self.insert(newAsset, after: insertAfterAssetID, in: &assets) {
            assets.append(newAsset)
        }
        clients[clientIndex].projects[projectIndex].assets = assets

        zipOperations[newAsset.id] = ZipOperation(kind: .packing, fraction: 0)

        let assetID = newAsset.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var lastReportedPercent = -1
            var outcome: ZipOutcome = .success

            do {
                try FileSystemService.shared.createZipArchive(
                    clientName: clientName,
                    projectName: projectName,
                    fileName: fileName,
                    entries: entries,
                    progress: { fraction in
                        // Zusätzlich zur Drosselung im Writer noch auf ganze
                        // Prozent runden – sonst löst jeder 256-KiB-Block eine
                        // @Observable-Invalidierung der ganzen Asset-Liste aus.
                        let percent = Int((fraction * 100).rounded())
                        guard percent != lastReportedPercent else { return }
                        lastReportedPercent = percent
                        DispatchQueue.main.async {
                            self?.updateZipProgress(assetID: assetID, fraction: fraction)
                        }
                    },
                    isCancelled: { [weak self] in
                        self?.isZipOperationCancelled(assetID: assetID) ?? false
                    }
                )
            } catch {
                outcome = Self.zipOutcome(for: error)
            }

            DispatchQueue.main.async {
                self?.finishZipOperation(assetID: assetID, outcome: outcome)
            }
        }

        return assetID
    }

    // MARK: - Entpacken

    /// Entpackt ein ZIP-Asset. Legt SOFORT einen sichtbaren, zunächst
    /// leeren Ziel-Ordner direkt hinter dem ZIP-Asset an (mit laufendem
    /// Ladebalken) und füllt ihn, sobald die Dateien geschrieben sind.
    /// Das ZIP-Asset selbst bleibt unangetastet.
    @discardableResult
    func unzipAsset(assetID: UUID, in project: Project, in client: Client) -> UUID? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == client.id }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == project.id }),
              let asset = findAsset(by: assetID, in: clients[clientIndex].projects[projectIndex].assets),
              asset.isZipArchive else {
            return nil
        }

        let clientName = clients[clientIndex].name
        let projectName = clients[clientIndex].projects[projectIndex].name
        let fileName = asset.pathOrURL

        let folderTitle = (fileName as NSString).deletingPathExtension
        let folderAsset = ProjectAsset(
            title: folderTitle.isEmpty ? "Entpackt" : folderTitle,
            type: .folder,
            pathOrURL: "",
            children: [],
            isExpanded: true,
            folderColor: unusedFolderColorForZip(in: clients[clientIndex].projects[projectIndex].assets)
        )

        var assets = clients[clientIndex].projects[projectIndex].assets
        if !Self.insert(folderAsset, after: assetID, in: &assets) {
            assets.append(folderAsset)
        }
        clients[clientIndex].projects[projectIndex].assets = assets

        zipOperations[folderAsset.id] = ZipOperation(kind: .extracting, fraction: 0, sourceZipAssetID: assetID)

        let folderID = folderAsset.id
        let projectID = project.id
        let clientID = client.id

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var lastReportedPercent = -1
            var extracted: [(archivePath: String, physicalFileName: String)]?
            var outcome: ZipOutcome = .success

            do {
                extracted = try FileSystemService.shared.extractZipArchive(
                    clientName: clientName,
                    projectName: projectName,
                    fileName: fileName,
                    progress: { fraction in
                        let percent = Int((fraction * 100).rounded())
                        guard percent != lastReportedPercent else { return }
                        lastReportedPercent = percent
                        DispatchQueue.main.async {
                            self?.updateZipProgress(assetID: folderID, fraction: fraction)
                        }
                    },
                    isCancelled: { [weak self] in
                        self?.isZipOperationCancelled(assetID: folderID) ?? false
                    }
                )
            } catch {
                outcome = Self.zipOutcome(for: error)
            }

            DispatchQueue.main.async {
                guard let self else { return }

                if case .success = outcome {
                    guard let extracted, !extracted.isEmpty else {
                        // Gültiges, aber leeres Archiv: eigener, klarer Text
                        // statt eines generischen Fehlers.
                        self.finishZipOperation(
                            assetID: folderID,
                            outcome: .failure(message: "Das Archiv enthält keine Dateien.")
                        )
                        return
                    }
                    self.applyExtractedEntries(
                        extracted,
                        intoFolderID: folderID,
                        clientID: clientID,
                        projectID: projectID
                    )
                }
                self.finishZipOperation(assetID: folderID, outcome: outcome)
            }
        }

        return folderID
    }

    /// Baut aus den entpackten Einträgen den VIRTUELLEN Ordnerbaum
    /// innerhalb des Ziel-Ordners auf. Physisch liegen alle Dateien flach
    /// im Projektordner (siehe `FileSystemService.extractZipArchive`) –
    /// exakt so, wie es in dieser App für jedes Asset gilt.
    private func applyExtractedEntries(
        _ entries: [(archivePath: String, physicalFileName: String)],
        intoFolderID folderID: UUID,
        clientID: UUID,
        projectID: UUID
    ) {
        guard let clientIndex = clients.firstIndex(where: { $0.id == clientID }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == projectID }) else {
            return
        }

        var children: [ProjectAsset] = []

        /// Legt (bei Bedarf) die Ordnerkette an und liefert den Ziel-Ordner
        /// als Index-Pfad zurück. Bewusst über einen rekursiven
        /// `inout`-Helfer statt über Referenzen – `ProjectAsset` ist ein
        /// Struct.
        func ensureFolder(path: [String], in list: inout [ProjectAsset]) {
            guard let head = path.first else { return }
            let rest = Array(path.dropFirst())

            if let index = list.firstIndex(where: { $0.type == .folder && $0.title == head }) {
                if list[index].children == nil { list[index].children = [] }
                if !rest.isEmpty {
                    ensureFolder(path: rest, in: &list[index].children!)
                }
                return
            }

            var newFolder = ProjectAsset(
                title: head,
                type: .folder,
                pathOrURL: "",
                children: [],
                isExpanded: true,
                folderColor: unusedFolderColorForZip(in: clients[clientIndex].projects[projectIndex].assets)
            )
            if !rest.isEmpty {
                ensureFolder(path: rest, in: &newFolder.children!)
            }
            list.append(newFolder)
        }

        func appendFile(_ fileName: String, path: [String], in list: inout [ProjectAsset]) {
            guard let head = path.first else {
                list.append(ProjectAsset(title: fileName, type: .file, pathOrURL: fileName))
                return
            }
            let rest = Array(path.dropFirst())
            if let index = list.firstIndex(where: { $0.type == .folder && $0.title == head }) {
                if list[index].children == nil { list[index].children = [] }
                appendFile(fileName, path: rest, in: &list[index].children!)
            } else {
                ensureFolder(path: [head], in: &list)
                if let index = list.firstIndex(where: { $0.type == .folder && $0.title == head }) {
                    if list[index].children == nil { list[index].children = [] }
                    appendFile(fileName, path: rest, in: &list[index].children!)
                }
            }
        }

        for entry in entries {
            let components = entry.archivePath
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty }

            if entry.physicalFileName.isEmpty {
                // Reiner Ordner-Eintrag (auch leere Ordner bleiben so erhalten).
                ensureFolder(path: components, in: &children)
            } else {
                appendFile(entry.physicalFileName, path: Array(components.dropLast()), in: &children)
            }
        }

        var assets = clients[clientIndex].projects[projectIndex].assets
        Self.updateFolderChildren(folderID: folderID, children: children, in: &assets)
        clients[clientIndex].projects[projectIndex].assets = assets
    }

    // MARK: - Fortschritt

    func updateZipProgress(assetID: UUID, fraction: Double) {
        guard var operation = zipOperations[assetID] else { return }
        operation.fraction = min(max(fraction, 0), 1)
        zipOperations[assetID] = operation
    }

    func isZipOperationCancelled(assetID: UUID) -> Bool {
        cancelledZipOperations.contains(assetID)
    }

    /// Vorbereitet für einen späteren "Abbrechen"-Menüpunkt – wird in v1
    /// noch von keiner UI aufgerufen (siehe Feature-Plan §10.3).
    func cancelZipOperation(assetID: UUID) {
        guard zipOperations[assetID] != nil else { return }
        cancelledZipOperations.insert(assetID)
    }

    // MARK: - Ergebnis eines Vorgangs

    /// NEU (Wunsch: aussagekräftige Warnung statt bloßem Fehlerton):
    /// Ergebnis eines Pack-/Entpackvorgangs. `.failure` trägt die fertig
    /// formulierte, für den Nutzer lesbare Meldung (siehe
    /// `zipOutcome(for:)`); `.cancelled` ist bewusst KEIN Fehler und
    /// erzeugt weder Ton noch Warnung.
    enum ZipOutcome {
        case success
        case cancelled
        case failure(message: String)
    }

    /// Übersetzt einen aufgetretenen Fehler in ein `ZipOutcome` mit
    /// lesbarer deutscher Meldung. Bündelt Beschreibung, Grund und
    /// Handlungsempfehlung aus `ZipArchiveError` zu einem Textblock.
    static func zipOutcome(for error: Error) -> ZipOutcome {
        if let zipError = error as? ZipArchiveError, case .cancelled = zipError {
            return .cancelled
        }

        guard let zipError = error as? ZipArchiveError else {
            return .failure(message: "Unerwarteter Fehler: \(error.localizedDescription)")
        }

        var text = zipError.errorDescription ?? "Unbekannter Fehler."
        if let reason = zipError.failureReason { text += "\n\n\(reason)" }
        if let suggestion = zipError.recoverySuggestion { text += "\n\n\(suggestion)" }
        return .failure(message: text)
    }

    /// Beendet einen Vorgang. WICHTIG: Der Eintrag in `zipOperations` wird
    /// IMMER entfernt (Erfolg, Fehler, Abbruch) – bliebe er stehen, wäre
    /// die Kachel dauerhaft gesperrt. Bei einem Fehlschlag verschwindet
    /// zusätzlich das Platzhalter-Asset, zu dem es keine Datei gibt.
    ///
    /// GEÄNDERT: Statt nur `NSSound.beep()` wird die Fehlermeldung jetzt
    /// zusätzlich in `zipErrorMessage` hinterlegt, damit die Oberfläche
    /// eine Warnung mit dem konkreten Grund anzeigen kann.
    func finishZipOperation(assetID: UUID, outcome: ZipOutcome) {
        zipOperations.removeValue(forKey: assetID)
        let wasCancelled = cancelledZipOperations.remove(assetID) != nil

        switch outcome {
        case .success:
            // NEU (Einstellungen-Ausbau): Das fertig gepackte Archiv optional
            // im Finder zeigen (siehe `FileSettings.revealZipInFinder`).
            // Bewusst NUR, wenn das Ergebnis eine Datei ist – beim Entpacken
            // ist es ein Ordner, und dort wäre ein aufspringender Finder
            // erst recht unerwünscht.
            revealZipResultInFinderIfWanted(assetID: assetID)
            return

        case .cancelled:
            removeAssetAnywhere(assetID: assetID)

        case .failure(let message):
            removeAssetAnywhere(assetID: assetID)
            // Wurde der Vorgang doch abgebrochen (z. B. während des
            // Aufräumens), ist das kein Fehler -> keine Warnung, kein Ton.
            guard !wasCancelled else { return }
            // GEÄNDERT (Einstellungen-Ausbau): siehe `AppFeedback.errorBeep`.
            // Die Fehlermeldung wird in jedem Fall hinterlegt – abgeschaltet
            // wird ausschließlich der Ton.
            AppFeedback.errorBeep()
            zipErrorMessage = message
        }
    }

    // MARK: - Kleine Baum-Helfer

    /// NEU (Einstellungen-Ausbau): Zeigt das gerade fertig gepackte Archiv im
    /// Finder, sofern die Einstellung das verlangt.
    ///
    /// Die Datei wird über den Asset-Pfad IM Projektordner gesucht (dort
    /// liegt das Archiv physisch) – `asset.pathOrURL` ist bei Dateien der
    /// Dateiname relativ zum Projektordner, siehe `ProjectAsset`.
    ///
    /// Der Security-Scope muss hier ausdrücklich geöffnet werden: Alle
    /// Zugriffe auf den Projektordner außerhalb der Sandbox brauchen ihn,
    /// und der Finder löst den Pfad sonst nicht auf.
    private func revealZipResultInFinderIfWanted(assetID: UUID) {
        guard AppSettingsStore.shared.data.files.revealZipInFinder,
              let overallURL = BookmarkService.shared.overallFolderURL else { return }

        for client in clients {
            for project in client.projects {
                guard let asset = findAsset(by: assetID, in: project.assets),
                      asset.type == .file else { continue }

                let fileURL = overallURL
                    .appendingPathComponent(client.name, isDirectory: true)
                    .appendingPathComponent(project.name, isDirectory: true)
                    .appendingPathComponent(asset.pathOrURL)

                let access = overallURL.startAccessingSecurityScopedResource()
                FileSystemService.shared.revealInFinder(urls: [fileURL])
                if access { overallURL.stopAccessingSecurityScopedResource() }
                return
            }
        }
    }

    /// Entfernt EIN Asset überall im Baum. Bewusst ohne den
    /// Stammasset-GC-Hook aus `deleteAssets` – ein gerade fehlgeschlagenes
    /// Platzhalter-Asset war nie ein Stammasset.
    private func removeAssetAnywhere(assetID: UUID) {
        for clientIndex in clients.indices {
            for projectIndex in clients[clientIndex].projects.indices {
                var assets = clients[clientIndex].projects[projectIndex].assets
                if Self.remove(assetID: assetID, in: &assets) {
                    clients[clientIndex].projects[projectIndex].assets = assets
                    return
                }
            }
        }
    }

    /// Zufällige, im Projekt noch nicht verwendete Ordnerfarbe.
    /// Absichtlich eine eigene Kopie der Logik aus
    /// `randomUnusedFolderColor` – die ist `private` und damit aus dieser
    /// Datei nicht erreichbar (Swift: `private` gilt dateiweit).
    private func unusedFolderColorForZip(in assets: [ProjectAsset]) -> FolderColor {
        func collect(_ list: [ProjectAsset]) -> Set<FolderColor> {
            var used: Set<FolderColor> = []
            for asset in list {
                guard asset.type == .folder else { continue }
                if let color = asset.folderColor { used.insert(color) }
                if let children = asset.children { used.formUnion(collect(children)) }
            }
            return used
        }

        let used = collect(assets)
        let available = FolderColor.allCases.filter { !used.contains($0) }
        let pool = available.isEmpty ? FolderColor.allCases : available
        return pool.randomElement() ?? .blue
    }

    /// Fügt `asset` direkt HINTER dem Asset mit `anchorID` ein – auf
    /// derselben Ebene, auch tief in einem Ordner. Liefert `false`, wenn
    /// der Anker nicht gefunden wurde (Aufrufer hängt dann oben an).
    private static func insert(_ asset: ProjectAsset, after anchorID: UUID?, in list: inout [ProjectAsset]) -> Bool {
        guard let anchorID else { return false }

        if let index = list.firstIndex(where: { $0.id == anchorID }) {
            list.insert(asset, at: min(index + 1, list.count))
            return true
        }
        for index in list.indices {
            if list[index].type == .folder, list[index].children != nil {
                if insert(asset, after: anchorID, in: &list[index].children!) {
                    return true
                }
            }
        }
        return false
    }

    private static func remove(assetID: UUID, in list: inout [ProjectAsset]) -> Bool {
        if let index = list.firstIndex(where: { $0.id == assetID }) {
            list.remove(at: index)
            return true
        }
        for index in list.indices {
            if list[index].type == .folder, list[index].children != nil {
                if remove(assetID: assetID, in: &list[index].children!) {
                    return true
                }
            }
        }
        return false
    }

    private static func updateFolderChildren(folderID: UUID, children: [ProjectAsset], in list: inout [ProjectAsset]) {
        for index in list.indices {
            if list[index].id == folderID, list[index].type == .folder {
                list[index].children = children
                return
            }
            if list[index].type == .folder, list[index].children != nil {
                updateFolderChildren(folderID: folderID, children: children, in: &list[index].children!)
            }
        }
    }

    /// Entfernt Zeichen, die in Datei-/Ordnernamen Probleme machen.
    static func sanitizedPathComponent(_ raw: String) -> String {
        var cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned.isEmpty ? "Archiv" : cleaned
    }
}
