//
//  StartupPreloader.swift
//  Cartaux Project Manager
//

import Foundation

/// NEU (Startup-Preload, 2026-09-29): Lädt während der Start-Animation das
/// in die vorhandenen Zwischenspeicher, was beim Navigieren sonst sichtbar
/// warten lässt.
///
/// WARUM ES DAS GIBT – drei Stellen laden beim Klicken nach, alle aus
/// demselben Grund (die Dateien liegen außerhalb der Sandbox und müssen
/// erst gelesen und dekodiert werden):
/// 1. **Kundenwechsel → Pinnwand.** Dafür gibt es bereits
///    `PinboardImageCache.preload(urls:)` samt Lade-Overlay; das Vorladen
///    beginnt bisher aber erst im Moment des Klicks.
/// 2. **Projekt öffnen → Foto-Stapel.** Pro Kachel eine QuickLook-Anfrage
///    bzw. ein AVFoundation-Standbild (`AssetThumbnailProvider`) – und die
///    Titelbreiten aller Assets (`AssetTitleWidthCache`, Core-Text), die die
///    Zeilenpackung der Asset-Fläche VOR dem ersten Zeichnen braucht.
/// 3. **Erster Aufbau der Projektliste → Formatierer.** `DateFormatter`/
///    `NumberFormatter` und die ICU-Collation der Sortierung entstehen beim
///    ersten Gebrauch – also mitten im ersten Zeichnen der Liste.
///
/// WAS HIER BEWUSST NICHT PASSIERT: Die JSON-Datenbank wird nicht
/// vorgezogen, die liegt schon vollständig im Speicher, bevor dieses Objekt
/// startet (siehe `ProjectManager.loadInitialData`). Und eine SwiftUI-View
/// lässt sich nicht „vorrendern“ – vorgewärmt werden genau die Caches, aus
/// denen sie sich bedient.
///
/// Warms the last three viewed pinboards and the last five opened projects,
/// independently of customer and active/inactive status. The start overlay
/// waits for this work, with a timeout only for stalled files/services.
@MainActor
final class StartupPreloader {

    static let shared = StartupPreloader()

    /// A safety ceiling for unavailable drives/thumbnail services, not an
    /// artificial delay: the overlay proceeds as soon as warming finishes.
    static let maximumStartupWait: Duration = .seconds(15)

    private static let maxClientIcons = 60
    // Every selected project gets its entire visible photo pile (up to 8).
    nonisolated private static let maxTitlesPerProject = 900

    private(set) var isFinished = false
    private var runTask: Task<Void, Never>?
    private var didStart = false
    private(set) var preparedProjectIDs: Set<UUID> = []

    /// NEU (Wunsch 2026-10-12): Welche Projekte schon für das Überfahren
    /// vorbereitet wurden – jedes nur EINMAL pro Programmlauf.
    private var hoverWarmedProjects: Set<UUID> = []
    /// Das Projekt, über dem die Maus ZULETZT stand, und die dazugehörige
    /// Beruhigungs-Task (siehe `scheduleHoverWarm`).
    private var hoverCandidate: (project: Project, clientName: String)?
    private var hoverWarmTask: Task<Void, Never>?

    init() {}

    // MARK: - Vorladen beim Überfahren einer Projektzeile

    /// NEU (Wunsch 2026-10-12): Bereitet EIN Projekt vor, sobald die Maus eine
    /// Weile darauf steht – der Nutzer sieht dann beim Klick sofort das
    /// fertige Bild, statt auf den Aufbau zu warten.
    ///
    /// ⚠️ MIT BERUHIGUNG (250 ms): Wer die Maus nur durch die Liste schiebt,
    /// darf KEINE Vorarbeit auslösen. Das ist nicht nur Kosmetik – der
    /// teuerste Teil sind die Foto-Thumbnails, und jede davon stößt in
    /// QuickLook einen eigenen Prozess an (siehe `AssetThumbnailProvider`).
    /// Ohne Beruhigung würde ein Schwung über zwanzig Zeilen hundertfache
    /// Arbeit nach sich ziehen.
    ///
    /// ⚠️ UND NUR EINMAL JE PROJEKT: Ein zweites Überfahren desselben Projekts
    /// bringt nichts mehr (die Titelbreiten sind gemessen, die Thumbnails
    /// liegen im app-weiten NSCache) – es würde nur erneut QuickLook wecken.
    func scheduleHoverWarm(project: Project, client: Client) {
        guard !hoverWarmedProjects.contains(project.id) else { return }

        hoverCandidate = (project, client.name)
        hoverWarmTask?.cancel()
        hoverWarmTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            guard let candidate = self.hoverCandidate, candidate.project.id == project.id else { return }
            await self.warmForHover(project: candidate.project, clientName: candidate.clientName)
        }
    }

    /// Die eigentliche Vorarbeit für ein Projekt – dieselben Schritte wie im
    /// Start-Vorladen (`warm`), nur für genau ein Projekt und mit derselben
    /// Aufteilung: Rechnen im Hintergrund, nur das Verteilen auf dem Main
    /// Thread.
    private func warmForHover(project: Project, clientName: String) async {
        guard !hoverWarmedProjects.contains(project.id) else { return }
        hoverWarmedProjects.insert(project.id)

        let warmUp = await Self.projectWarmUpData(for: project, titleLimit: Self.maxTitlesPerProject)
        await Self.warmTitleWidths(warmUp.titles)
        await AssetAppIconCache.shared.preload(assets: project.assets)

        for asset in warmUp.tossCandidates {
            guard !Task.isCancelled else { return }
            guard !asset.pathOrURL.isEmpty,
                  let url = FileSystemService.shared.assetURL(
                      for: asset,
                      clientName: clientName,
                      projectName: project.name
                  )
            else { continue }
            // Standardgröße, damit es beim echten Öffnen ein garantiertes
            // Cache-Treffer ist (siehe `warm(targets:)`).
            _ = await AssetThumbnailProvider.shared.thumbnail(for: url)
        }
    }

    // MARK: - Start

    /// Startet das Vorladen genau einmal. `clients` sind die geladenen
    /// Kunden (siehe `ProjectManager.loadInitialData`), `projectManager`
    /// liefert nur den app-weiten Standard-Pinnwand-Hintergrund.
    func start(clients: [Client], projectManager: ProjectManager, selection: LastSelectionState? = nil) {
        guard !didStart else { return }
        didStart = true

        // Alles, was aus dem Modell kommt, wird HIER (auf dem Main Thread)
        // einmal als Wert kopiert – die Wert-Typen sind danach unabhängig
        // vom weiteren Verlauf und können gefahrlos im Hintergrund gelesen
        // werden.
        let history = selection ?? AppSettingsStore.shared.lastSelection
        let defaultBackgroundFileName = projectManager.defaultPinboardBackgroundFileName
        let plan = Self.makePlan(clients: clients, selection: history)
        let searchPreparation = projectManager.globalSearch.prepare(
            clients: clients, revision: projectManager.dataRevision)
        runTask = Task {
            await Self.warmListFormatting()
            _ = try? await searchPreparation.value
            await self.warm(plan: plan, defaultBackgroundFileName: defaultBackgroundFileName)
            await Self.warmClientIcons(clients)
            self.isFinished = true
        }
    }

    /// Finish the selected warm-up before dismissing the startup animation.
    /// On timeout the existing run continues; no duplicate workers are started.
    func waitUntilReady(maximumWait: Duration = StartupPreloader.maximumStartupWait) async {
        guard let runTask, !isFinished else { return }
        _ = await TimeoutRace.run(timeout: maximumWait) {
            await runTask.value
            return true
        }
    }

    struct ProjectTarget {
        let client: Client
        let project: Project
    }

    struct Plan {
        let pinboards: [Client]
        let projects: [ProjectTarget]
    }

    /// Resolve against current data, keeping MRU order and skipping deleted
    /// entries. Pinboards without any projects are valid preload targets.
    static func makePlan(clients: [Client], selection: LastSelectionState) -> Plan {
        let byID = Dictionary(clients.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seenBoards = Set<UUID>()
        let pinboards = selection.recentPinboardIDs.compactMap { id -> Client? in
            guard let client = byID[id], seenBoards.insert(id).inserted else { return nil }
            return client
        }.prefix(LastSelectionState.recentPinboardLimit)

        var seenProjects = Set<RecentProjectVisit>()
        let projects = selection.recentProjects.compactMap { visit -> ProjectTarget? in
            guard let client = byID[visit.clientID],
                  let project = client.projects.first(where: { $0.id == visit.projectID }),
                  seenProjects.insert(visit).inserted else { return nil }
            return ProjectTarget(client: client, project: project)
        }.prefix(LastSelectionState.recentProjectLimit)
        return Plan(pinboards: Array(pinboards), projects: Array(projects))
    }

    private func warm(plan: Plan, defaultBackgroundFileName: String?) async {
        for client in plan.pinboards {
            guard !Task.isCancelled else { return }
            let urls = FileSystemService.shared.pinboardAssetURLs(
                for: client, defaultBackgroundFileName: defaultBackgroundFileName)
            await PinboardImageCache.shared.preload(urls: urls)
        }

        for target in plan.projects {
            guard !Task.isCancelled else { return }
            let project = target.project
            let warmUp = await Self.projectWarmUpData(for: project, titleLimit: Self.maxTitlesPerProject)
            await Self.warmTitleWidths(warmUp.titles)
            await AssetAppIconCache.shared.preload(assets: project.assets)
            for asset in warmUp.tossCandidates {
                guard !Task.isCancelled else { return }
                guard !asset.pathOrURL.isEmpty,
                      let url = FileSystemService.shared.assetURL(
                        for: asset, clientName: target.client.name, projectName: project.name)
                else { continue }
                _ = await AssetThumbnailProvider.shared.thumbnail(for: url)
            }
            preparedProjectIDs.insert(project.id)
            hoverWarmedProjects.insert(project.id)
        }
    }

    // MARK: - Einzelne Vorarbeiten

    /// 1) Formatierer und Sortier-Collation der Projektliste.
    private static func warmListFormatting() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // Beträge der Listenspalte – jede Währung hat ihren eigenen
                // `NumberFormatter` (getrennte Tausender-/Dezimalzeichen).
                _ = MoneyFormatting.amountOnly(0, currency: .euro)
                _ = MoneyFormatting.amountOnly(0, currency: .usDollar)
                // Tages-Überschriften. 1970 liegt garantiert jenseits der
                // „Heute/Gestern/Vor X Tagen“-Grenze (30 Tage) und baut
                // dadurch tatsächlich den `DateFormatter` auf.
                _ = formattedDayHeader(for: Date(timeIntervalSince1970: 0))
                // Die Listensortierung läuft über `localizedStandardCompare`
                // (ICU-Collation) – auch deren Erstbenutzung kostet.
                _ = "a".localizedStandardCompare("b")
                continuation.resume()
            }
        }
    }

    /// 2) Kunden-Icons der Seitenleiste.
    private static func warmClientIcons(_ clients: [Client]) async {
        let paths = clients.compactMap { $0.iconPath }.filter { !$0.isEmpty }
        guard !paths.isEmpty else { return }
        let limited = Array(paths.prefix(maxClientIcons))

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // Ein PNG-Lesevorgang inklusive Dekodieren pro Icon – im
                // Seitenleisten-Aufbau wäre das pro Zeile zu spüren.
                ClientIconView.warmUp(paths: limited)
                continuation.resume()
            }
        }
    }

    private struct ProjectWarmUpData {
        let tossCandidates: [ProjectAsset]
        let titles: [String]
    }

    /// Alles, was für EIN Projekt vorberechnet wird – ausgelagert auf eine
    /// Hintergrund-Queue, weil beide Teile über den KOMPLETTEN Asset-Baum
    /// laufen (rekursiv). Bei einem Projekt mit sehr vielen Assets wäre das
    /// auf dem Main Thread genau die Verzögerung, die hier vermieden werden
    /// soll.
    private static func projectWarmUpData(for project: Project, titleLimit: Int) async -> ProjectWarmUpData {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let candidates = ProjectManager.tossAnimationAssets(for: project)
                var titles: [String] = []
                if titleLimit > 0 {
                    collectTitles(in: project.assets, into: &titles, limit: titleLimit)
                }
                continuation.resume(returning: ProjectWarmUpData(tossCandidates: candidates, titles: titles))
            }
        }
    }

    /// Sammelt die Titel aller Assets (rekursiv) – genau die Zeichenketten,
    /// deren Breite `ProjectDetailView.assetFlowRows` beim Aufbau der
    /// Kachelfläche für JEDES Asset braucht.
    ///
    /// `nonisolated`: Läuft innerhalb der Hintergrund-Queue von
    /// `projectWarmUpData(for:)`. Ohne das würde der Compiler einen
    /// Main-Actor-Aufruf aus einem Nebenläufigkeits-Kontext heraus melden
    /// (in Swift 6 ein Fehler).
    nonisolated private static func collectTitles(in assets: [ProjectAsset], into titles: inout [String], limit: Int) {
        for asset in assets {
            guard titles.count < limit else { return }
            titles.append(asset.title)
            if let children = asset.children {
                collectTitles(in: children, into: &titles, limit: limit)
            }
        }
    }

    /// 3) Titelbreiten in den Core-Text-Zwischenspeicher (der ist
    /// thread-sicher, siehe `AssetTitleWidthCache.lock`).
    private static func warmTitleWidths(_ titles: [String]) async {
        guard !titles.isEmpty else { return }
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                AssetTitleWidthCache.warmUp(titles: titles)
                continuation.resume()
            }
        }
    }
}
