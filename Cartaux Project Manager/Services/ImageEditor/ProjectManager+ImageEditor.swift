//
//  ProjectManager+ImageEditor.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Der Weg vom Bildeditor zurück ins Projekt.
//
//  ⚠️ WARUM ALS ERWEITERUNG UND NICHT ALS NEUE METHODE IM MANAGER:
//  `ProjectManager` ist die zentrale Klasse der App und bereits sehr groß.
//  Diese drei Methoden gehören fachlich zusammen („was der Bildeditor zum
//  Arbeiten braucht") und werden ausschließlich vom Editor aufgerufen –
//  in einer eigenen Datei sind sie leichter zu finden als in einem 4000
//  Zeilen langen Nachbarn.
//

import Foundation

extension ProjectManager {

    /// Kunde und Projekt zu ihren Kennungen – die Kennungen sind alles, was
    /// ein Editorfenster aus dem Projektzusammenhang mitbekommt (siehe
    /// `ImageEditorLaunch`).
    func imageEditorProjectContext(
        clientID: UUID,
        projectID: UUID
    ) -> (client: Client, project: Project)? {
        guard let client = clients.first(where: { $0.id == clientID }),
              let project = client.projects.first(where: { $0.id == projectID }) else {
            return nil
        }
        return (client, project)
    }

    /// Die Namen des Projektordners zum Ablegen eines Ergebnisses.
    func imageEditorFolderNames(clientID: UUID, projectID: UUID) -> (clientName: String, projectName: String)? {
        guard let context = imageEditorProjectContext(clientID: clientID, projectID: projectID) else {
            return nil
        }
        return (context.client.name, context.project.name)
    }

    /// Ein Ergebnisbild in den Projektordner schreiben und als Asset
    /// eintragen.
    ///
    /// - Parameters:
    ///   - data: Die zu schreibenden Bilddaten. **`nil`** bedeutet: nicht
    ///     schreiben, sondern nur den Eintrag in der Asset-Liste
    ///     sicherstellen – für Dateien, die bereits im Projektordner liegen
    ///     (z. B. ein Export dorthin).
    ///   - fileName: Der Wunschname. Belegt er einen anderen Platz, wird ein
    ///     Zähler angehängt (`overwriteExisting == false`) oder die Datei
    ///     ersetzt (`true`).
    ///   - insertAfterAssetID: Wenn das Bild aus einem bestehenden Asset
    ///     hervorgegangen ist, landet der neue Eintrag direkt hinter dessen
    ///     Kachel – so bleibt in der Übersicht zusammen, was zusammengehört.
    ///     Ist das Asset selbst überschrieben worden (gleicher Name), wird
    ///     nichts eingetragen.
    /// - Returns: Der endgültige Dateiname – oder `nil`, wenn nichts
    ///   geschrieben werden konnte.
    @discardableResult
    func writeImageEditorResult(
        data: Data?,
        fileName: String,
        clientID: UUID,
        projectID: UUID,
        overwriteExisting: Bool,
        insertAfterAssetID: UUID? = nil
    ) async -> String? {
        guard let clientIndex = clients.firstIndex(where: { $0.id == clientID }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == projectID }) else {
            return nil
        }

        let clientName = clients[clientIndex].name
        let projectName = clients[clientIndex].projects[projectIndex].name

        guard let folderURL = FileSystemService.shared.projectFolderURL(
            clientName: clientName,
            projectName: projectName
        ) else {
            return nil
        }

        let accessURL = BookmarkService.shared.overallFolderURL
        let finalName: String
        do {
            finalName = try await ImageEditorProjectWriter.shared.write(
                data: data, fileName: fileName, folder: folderURL,
                accessURL: accessURL, overwrite: overwriteExisting)
        } catch {
            print("Bild-Werkstatt: Schreiben fehlgeschlagen: \(error)")
            return nil
        }
        // Indices may have changed while writing. Resolve identity again, and
        // never attach a file to a project that was renamed/deleted meanwhile.
        guard let clientIndex = clients.firstIndex(where: { $0.id == clientID && $0.name == clientName }),
              let projectIndex = clients[clientIndex].projects.firstIndex(where: { $0.id == projectID && $0.name == projectName }) else {
            return nil
        }

        // Ist unter diesem Namen bereits ein Asset bekannt, sind wir fertig –
        // das ist der Normalfall beim Überschreiben eines bearbeiteten Bildes.
        let knownPath = finalName
        let isKnown = projectContainsAssetPath(clients[clientIndex].projects[projectIndex].assets, path: knownPath)
        if !isKnown {
            let newAsset = ProjectAsset(title: finalName, type: .file, pathOrURL: finalName)

            if let insertAfterAssetID,
               let index = indexOfAsset(id: insertAfterAssetID, in: clients[clientIndex].projects[projectIndex].assets) {
                clients[clientIndex].projects[projectIndex].assets.insert(newAsset, at: index + 1)
            } else {
                clients[clientIndex].projects[projectIndex].assets.append(newAsset)
            }
        }

        // Die Zuweisung oben hat das Speichern bereits ausgelöst (didSet).
        return finalName
    }

    /// Ist dieser relative Pfad irgendwo im Asset-Baum schon bekannt?
    private func projectContainsAssetPath(_ assets: [ProjectAsset], path: String) -> Bool {
        for asset in assets {
            if asset.type == .file, asset.pathOrURL == path { return true }
            if let children = asset.children, projectContainsAssetPath(children, path: path) { return true }
        }
        return false
    }

    private func indexOfAsset(id: UUID, in assets: [ProjectAsset]) -> Int? {
        assets.firstIndex { $0.id == id }
    }
}
