//
//  AssetClipboard.swift
//  Cartaux Project Manager
//
//  NEU (Wunsch 2026-10-06): „Kopieren/Einfügen" für Assets – nach den
//  Finder-Regeln:
//
//    ⌘C      markierte Assets merken (kopieren)
//    ⌘V      in das offene Projekt einfügen (KOPIE)
//    ⌥⌘V     in das offene Projekt einfügen und dabei VERSCHIEBEN
//            (das ist das „Ausschneiden" bei macOS: man markiert mit ⌘C und
//            fügt mit ⌥⌘V verschiebend ein – einen eigenen Befehl „⌘X" gibt es
//            im Finder für Dateien bewusst nicht)
//
//  ⚠️ WARUM EIN EIGENER „ABLAGE" UND NICHT DIE SYSTEM-ZWISCHENABLAGE: Hier
//  wandern keine Dateiinhalte, sondern ein MERKZETTEL (welches Projekt und
//  welche Asset-IDs). Die System-Zwischenablage bleibt dadurch unberührt – ein
//  kopiertes Asset verdrängt also keinen Text, den man gerade woanders kopiert
//  hat, und umgekehrt kann ein fremd kopierter Text das Einfügen im
//  Projektbereich nicht stören.
//
//  Der Merkzettel überlebt den Projektwechsel (er liegt app-weit), die IDs
//  werden beim Einfügen FRISCH im Modell nachgeschlagen – ein zwischenzeitlich
//  gelöschtes Quell-Asset wird dabei einfach übersprungen.
//
//  ⚠️ NUR INNERHALB EINES KUNDEN: Das physikalische Kopieren
//  (`ProjectManager.copyAssets`) kennt – wie das Verschieben zwischen Projekten
//  – nur EINEN Kundennamen für Quelle und Ziel. Der Aufrufer prüft das und
//  meldet es, statt still nichts zu tun.
//

import Foundation

/// NEU (2026-10-06): Der app-weite Merkzettel für kopierte Assets.
@MainActor
final class AssetClipboard {

    static let shared = AssetClipboard()

    /// Woher die gemerkten Assets stammen. `nil` = nichts kopiert.
    private(set) var clientID: UUID?
    private(set) var projectID: UUID?
    /// Die markierten Assets (in Markierungsreihenfolge – beim Einfügen werden
    /// sie in genau dieser Reihenfolge angelegt, damit die Kopien so sortiert
    /// sind, wie man sie markiert hat).
    private(set) var assetIDs: [UUID] = []

    var isEmpty: Bool { assetIDs.isEmpty }

    private init() {}

    /// Merkt sich die Auswahl (⌘C).
    func copy(clientID: UUID, projectID: UUID, assetIDs: [UUID]) {
        guard !assetIDs.isEmpty else { return }
        self.clientID = clientID
        self.projectID = projectID
        self.assetIDs = assetIDs
    }

    /// Wirft den Merkzettel weg – z.B. wenn das Quellprojekt inzwischen nicht
    /// mehr existiert.
    func clear() {
        clientID = nil
        projectID = nil
        assetIDs = []
    }

    /// Wie viele Assets gemerkt sind (nur für Meldungen).
    var count: Int { assetIDs.count }
}
