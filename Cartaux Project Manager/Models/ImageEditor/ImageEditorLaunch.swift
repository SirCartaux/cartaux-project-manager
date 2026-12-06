//
//  ImageEditorLaunch.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Was beim Öffnen eines Editor-Fensters mitgegeben
//  wird.
//
//  ⚠️ WARUM EIN FLACHER WERTTYP UND KEIN ENUM MIT WERTEN:
//  `WindowGroup(id:for:)` verlangt einen `Codable & Hashable`-Wert; SwiftUI
//  vergleicht und serialisiert ihn. Ein Enum mit zugeordneten Werten ist
//  zwar auch kodierbar, aber die erzeugte JSON-Form ist schwer zu lesen und
//  ändert sich bei jeder Umbenennung eines Falls – ein flacher Typ mit
//  `Origin` als Zeichenkette bleibt dagegen stabil und ist beim Suchen im
//  Protokoll sofort verständlich.
//

import Foundation
import CoreGraphics

/// Die Kennung des Editor-Fensters (für `openWindow(id:value:)`).
enum ImageEditorWindow {
    static let sceneID = "imageEditorWindow"
}

struct ImageEditorLaunch: Codable, Hashable, Sendable {

    /// Woher der Inhalt kommt, mit dem das Fenster startet.
    enum Origin: String, Codable, Sendable {

        /// Leere Leinwand – „Neues Bild …" aus dem Plus-Menü.
        case empty
        /// Ein Bild aus dem Projektordner.
        case projectAsset
        /// Ein Bild von außerhalb des Projektordners (Finder-Ziehen, Medien-Bibliothek).
        case externalFile
        /// Eine gespeicherte Vorlage.
        case template

        /// Dateipfad zu einer Vorlage auf der Platte.
        case templateFile
    }

    var origin: Origin = .empty

    /// Dateiname im Projektordner bzw. reiner Dateiname der Vorlage.
    var fileName: String?
    /// Absoluter Pfad (nur bei `.externalFile` / `.templateFile`).
    var externalPath: String?
    /// Sicherheits-Lesezeichen für den externen Pfad.
    var externalBookmark: Data?
    /// Kennung der Vorlage in der Vorlagenablage.
    var templateID: UUID?

    /// Der Projektzusammenhang. Er wird gebraucht, um das fertige Bild
    /// wieder in denselben Projektordner zu schreiben und dort als Asset
    /// einzutragen.
    var clientID: UUID?
    var projectID: UUID?
    var clientName: String?
    var projectName: String?

    /// Startgröße der leeren Leinwand.
    var initialWidth: Int?
    var initialHeight: Int?

    /// Trägt das Fenster einen eigenen Titel?
    var title: String?

    init(origin: Origin = .empty) {
        self.origin = origin
    }

    // MARK: Bequeme Erzeuger

    /// Ein neues, leeres Bild für ein Projekt.
    static func emptyCanvas(
        width: Int,
        height: Int,
        clientID: UUID?,
        projectID: UUID?,
        clientName: String?,
        projectName: String?
    ) -> ImageEditorLaunch {
        var launch = ImageEditorLaunch(origin: .empty)
        launch.initialWidth = width
        launch.initialHeight = height
        launch.clientID = clientID
        launch.projectID = projectID
        launch.clientName = clientName
        launch.projectName = projectName
        return launch
    }

    /// Ein Bild aus dem Projektordner bearbeiten.
    static func projectAsset(_ asset: ProjectAsset, in project: Project, client: Client) -> ImageEditorLaunch {
        var launch = ImageEditorLaunch(origin: .projectAsset)
        launch.fileName = asset.pathOrURL
        launch.clientID = client.id
        launch.projectID = project.id
        launch.clientName = client.name
        launch.projectName = project.name
        return launch
    }

    /// Eine beliebige Datei von außerhalb bearbeiten.
    static func externalFile(url: URL) -> ImageEditorLaunch {
        var launch = ImageEditorLaunch(origin: .externalFile)
        launch.externalPath = url.path
        launch.fileName = url.lastPathComponent
        launch.externalBookmark = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return launch
    }

    /// Eine gespeicherte Vorlage öffnen.
    static func template(id: UUID, title: String) -> ImageEditorLaunch {
        var launch = ImageEditorLaunch(origin: .template)
        launch.templateID = id
        launch.title = title
        return launch
    }

    /// Wird das Ergebnis in einen Projektordner zurückgeschrieben?
    var hasProjectTarget: Bool {
        clientName != nil && projectName != nil
    }
}
