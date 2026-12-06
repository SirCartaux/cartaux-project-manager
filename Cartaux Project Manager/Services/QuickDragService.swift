//
//  QuickDragService.swift
//  Cartaux Project Manager
//
//  NEU (Wunsch 2026-10-06): **⌘S legt mir die neu angekommene Datei in die
//  Hand.**
//
//  ABLAUF, wie gewünscht:
//   1. ⌘S im offenen Projekt drücken.
//   2. Gibt es ein Asset, das in den letzten 10 Sekunden dazugekommen ist
//      (egal ob von Hand, aus dem Download-Wächter oder aus dem
//      Bilder-Wächter) → dieses wird sofort „in die Hand genommen".
//   3. Sonst wird bis zu 5 Sekunden gewartet: Sobald eine neue Datei
//      auftaucht UND fertig hinzugefügt ist (also als echtes Asset im
//      Projekt steht – die Lade-Platzhalter aus `PendingExportTracker` sind
//      noch KEINE Assets), geht sie in die Hand.
//   4. Danach: Maus zum Ziel bewegen (Premiere Pro, Timeline, Projektbereich)
//      und EINMAL klicken – das Loslassen beendet den Drag und legt die Datei
//      dort ab. Während des Ziehens gehen die Maustasten-Ereignisse an die
//      Zieh-Steuerung des Systems, das Zielprogramm bekommt also nur den
//      Ablegevorgang und keinen zusätzlichen Klick.
//
//  ⚠️ DIE WICHTIGSTE REGEL DES SYSTEMS (gemessen am 2026-10-06)
//
//  Eine `NSDraggingSession` lebt NUR, solange eine MAUSTASTE GEDRÜCKT ist.
//  Wird sie ohne gedrückte Taste gestartet (weil der Auslöser eine TASTE war),
//  dann beendet das System sie sofort wieder: Das Dateisymbol blitzt an der
//  Zeigerposition auf und ist beim ersten Mausschub weg („verschwindet
//  direkt wieder"). Genau so wurde es gemeldet.
//
//  Deshalb wartet dieser Dienst auf den Mausdruck (siehe `waitForLeftButton`).
//  Damit ist der Ablauf:
//     ⌘S drücken  →  Maustaste drücken und FESTHALTEN  →  zum Ziel ziehen
//     →  loslassen = dort ablegen.
//  Das Festhalten bekommt man also „vom System vorgeschrieben", nicht von
//  dieser App – es ist dieselbe Bewegung wie beim Ziehen einer Datei aus dem
//  Finder, nur dass das Ziel vorher schon feststeht.
//
//  ⚠️ WIE „IN DIE HAND NEHMEN" TECHNISCH GEHT
//
//  Eine App darf einen Drag selbst starten: `NSView.beginDraggingSession(
//  with:event:source:)`. Man braucht dafür DREI Dinge:
//    * eine `NSView`, die in einem FENSTER hängt (eine Drag-Session kann nur
//      von einer View im View-Baum starten) → `QuickDragAnchor`,
//    * einen „Start-Klick" als `NSEvent` – hier ein ERZEUGTES Maus-Ereignis
//      an der aktuellen Zeigerposition (siehe `handOver(_:)`),
//    * einen `NSDraggingSource`, der die erlaubte Operation nennt
//      → `QuickDragSource` (`.copy`, wie beim Ziehen aus den Listen).
//
//  Das ist eine ungewöhnliche, aber zulässige Technik (Werkzeuge wie Yoink
//  oder BetterTouchTool nutzen sie). Zwei Dinge sind dabei bewusst so
//  gebaut:
//
//   * **Zusätzlich in die Zwischenablage.** Dieselbe Datei wird IMMER auch
//     als Datei-URL auf die allgemeine Zwischenablage gelegt. Grund: Sollte
//     die erzeugte Drag-Session auf einem System nicht anlaufen, ist die
//     Datei trotzdem „in der Hand" – dann eben per Klick in Premiere Pro und
//     ⌘V. Das kostet nichts und macht das Feature unabhängig davon, ob der
//     programmatische Drag überall greift.
//   * **Rückmeldung, wenn nichts da ist.** Wird innerhalb der 5 Sekunden
//     nichts gefunden, kommt derselbe leise Signalton wie sonst bei
//     fehlgeschlagenen Aktionen (`AppFeedback.errorBeep`, abschaltbar) –
//     sonst wüsste man nicht, ob ⌘S überhaupt angekommen ist.
//
//  BEWUSST NICHT: den Datei-Scope hier schließen. Der Projektordner liegt
//  unter einem Security-Scoped-Bookmark; das hält bereits `ProjectDetailView`
//  für seine gesamte Lebensdauer offen (siehe dortiges `onAppear`), und die
//  Drag-Session liest die Datei erst, wenn der Empfänger sie annimmt.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// NEU (2026-10-06): Der Verteiler für „⌘S legt mir die Datei in die Hand".
///
/// Als App-weite Einzelinstanz (`shared`) wie `UndoService`/`ExternalOpener`:
/// Der Auslöser sitzt in `ProjectDetailView`, die Drag-Session braucht aber
/// eine View-Anbindung, die länger lebt als ein Tastendruck – siehe
/// `anchorView`.
@MainActor
final class QuickDragService {

    static let shared = QuickDragService()

    /// Wie weit beim Drücken von ⌘S zurückgeschaut wird.
    static let lookBackSeconds: TimeInterval = 10
    /// Wie lange danach auf eine neu eintreffende Datei gewartet wird.
    ///
    /// GEÄNDERT (Wunsch 2026-10-06): von 5 auf 8 Sekunden. Grund: Bei einem
    /// Export aus Premiere Pro dauert es nach dem Drücken von ⌘S oft länger
    /// als 5 Sekunden, bis die Datei fertig geschrieben ist – in der Zeit
    /// wurde die Wartezeit vorher abgebrochen und es kam nur der Signalton.
    static let waitSeconds: TimeInterval = 8
    /// Wie lange auf den MAUSDRUCK gewartet wird, wenn die Datei schon bereit
    /// liegt (siehe `waitForLeftButton`). Etwas kürzer als `waitSeconds`: Wer
    /// die Taste drücken will, tut das sofort – nach vier Sekunden ist der
    /// Wunsch erkennbar erloschen.
    static let pressWaitSeconds: TimeInterval = 4
    /// Abstand zwischen zwei Prüfungen in der Wartezeit.
    ///
    /// GEÄNDERT (Wunsch 2026-10-06): von 200 auf 40 ms – die Datei soll so
    /// früh wie möglich in der Hand liegen. Die Prüfung selbst ist billig (ein
    /// Blick ins Modell, für die Kandidaten zusätzlich ein `fileExists`), das
    /// Raster kostet hier also praktisch nichts.
    private static let pollNanoseconds: UInt64 = 40_000_000

    /// Wie oft während der Wartezeit die WÄCHTER angestoßen werden, die die
    /// Quellordner (Downloads, Bilder) beobachten (siehe `nudgeWatchServices`).
    ///
    /// ⚠️ Bewusst NICHT im 40-ms-Raster: Ein Anstoß liest das ganze Verzeichnis
    /// aus. Sieben Mal pro Sekunde fällt nicht ins Gewicht, fünfundzwanzig Mal
    /// bei einem vollen Download-Ordner schon.
    private static let nudgeInterval: TimeInterval = 0.15

    /// Die unsichtbare Fläche, die der Drag-Session ein Zuhause gibt.
    ///
    /// `weak`, weil sie dem View-Baum gehört (siehe `QuickDragAnchor`) – ein
    /// starker Verweis hier würde sie am Leben halten, nachdem die
    /// Projektansicht längst geschlossen ist.
    weak var anchorView: NSView?

    /// Die laufende Wartezeit (siehe `arm`). Drückt man erneut, bricht die
    /// alte Wartezeit ab – es soll immer nur EINE Datei in die Hand kommen.
    private var pendingTask: Task<Void, Never>?

    // MARK: - Das offene Projekt

    /// Merkt sich, WELCHES Projekt gerade offen ist.
    ///
    /// ⚠️ WOFÜR: Die globalen Auslöser (`QuickTriggerCenter`: Tastenkürzel und
    /// `notifyutil`) feuern, während Premiere Pro vorn ist – sie wissen aber
    /// nicht, welches Projekt der Nutzer in diesem Programm offen hat. Diese
    /// Werte werden deshalb von `QuickDragAnchor` bei jedem Aufbau der
    /// Projektansicht aktuell gehalten; die Auslöser bedienen sich daraus.
    ///
    /// Es werden nur die IDs behalten (nicht die übergebenen `Client`/`Project`
    /// -Werte): Die sind Momentaufnahmen und in Sekunden schon veraltet –
    /// gelesen wird immer frisch aus `projectManager.clients`.
    private weak var projectManager: ProjectManager?
    private var currentClientID: UUID?
    private var currentProjectID: UUID?

    /// Wann die Wächter zuletzt angestoßen wurden (siehe `nudgeWatchServices`).
    private var lastNudgeAt: Date = .distantPast

    private init() {}

    /// Von der Projektansicht bei jedem Rendern aufgerufen – siehe die
    /// Begründung bei `currentClientID`.
    func setCurrentProject(client: Client, project: Project, projectManager: ProjectManager) {
        if currentClientID != client.id || currentProjectID != project.id {
            pendingTask?.cancel()
            pendingTask = nil
        }
        self.projectManager = projectManager
        currentClientID = client.id
        currentProjectID = project.id
    }

    // MARK: - Auslöser

    /// Der Weg über den Tastendruck IM Programm (versteckter ⌘S-Knopf in
    /// `ProjectDetailView`).
    func detachAnchor(_ view: NSView) {
        guard anchorView === view else { return }
        pendingTask?.cancel()
        pendingTask = nil
        anchorView = nil
        currentClientID = nil
        currentProjectID = nil
        projectManager = nil
    }

    func arm(client: Client, project: Project, projectManager: ProjectManager) {
        arm(clientID: client.id, projectID: project.id, projectManager: projectManager)
    }

    /// Der Weg über die GLOBALEN Auslöser (Tastenkürzel ⌃⌥⌘S bzw.
    /// `notifyutil -p com.cartaux.quickdrag`) – siehe `QuickTriggerCenter`.
    ///
    /// Nimmt das zuletzt gemerkte offene Projekt (siehe `setCurrentProject`).
    /// Ist gerade kein Projekt offen, sagt ein Signalton, dass hier nichts zu
    /// holen ist.
    func armCurrentProject() {
        guard let projectManager, let clientID = currentClientID, let projectID = currentProjectID else {
            AppFeedback.errorBeep()
            return
        }
        arm(clientID: clientID, projectID: projectID, projectManager: projectManager)
    }

    /// Nimmt die neueste Datei in die ZWISCHENABLAGE – ohne Drag, ohne
    /// Mausdruck, ohne Vordergrund.
    ///
    /// ⚠️ WOFÜR (Wunsch 2026-10-06): Der Drag braucht zwingend eine gedrückte
    /// Maustaste (siehe Kopf-Kommentar) – wer in Premiere Pro bleiben will,
    /// müsste also dort klicken. Dieser Weg braucht NICHTS davon: Auslösen,
    /// dann in Premiere Pro einfügen (⌘V). In BetterTouchTool ist das eine
    /// Kette aus zwei Aktionen („Shell-Skript" bzw. Kürzel, kurz warten,
    /// dann ⌘V senden) – und Premiere kann keine Datei einfügen, die noch gar
    /// nicht auf der Zwischenablage liegt, deshalb der Hinweis unten.
    func handLatestFileToClipboard() {
        guard let projectManager, let clientID = currentClientID, let projectID = currentProjectID else {
            AppFeedback.errorBeep()
            return
        }

        pendingTask?.cancel()
        pendingTask = Task { @MainActor [weak self] in
            guard let self else { return }

            guard let candidate = await self.waitForNewestFile(
                clientID: clientID,
                projectID: projectID,
                projectManager: projectManager
            ) else {
                guard !Task.isCancelled else { return }
                self.pendingTask = nil
                AppFeedback.errorBeep()
                return
            }

            guard !Task.isCancelled else { return }
            self.pendingTask = nil
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([candidate.url as NSURL])

            UndoService.shared.noteHint(
                "Datei kopiert",
                detail: "In Premiere Pro einfügen (⌘V)."
            )
        }
    }

    /// Die eigentliche Warte-Logik, von beiden Wegen benutzt: erst ein Blick
    /// auf die letzten Sekunden, dann bis zu `waitSeconds` auf eine Datei, die
    /// NACH dem Auslösen fertig hinzugefügt wurde.
    private func waitForNewestFile(
        clientID: UUID,
        projectID: UUID,
        projectManager: ProjectManager
    ) async -> (url: URL, assetID: UUID)? {
        let triggeredAt = Date()

        if let candidate = Self.newestReadyFile(
            in: projectManager,
            clientID: clientID,
            projectID: projectID,
            notOlderThan: triggeredAt.addingTimeInterval(-Self.lookBackSeconds)
        ) {
            return candidate
        }

        let deadline = triggeredAt.addingTimeInterval(Self.waitSeconds)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: Self.pollNanoseconds)
            if Task.isCancelled { return nil }

            // Wunsch 2026-10-06: Die Quellordner werden während der Wartezeit
            // nicht mehr nur im Sekundentakt angesehen, sondern zusätzlich
            // angestoßen – eine Screenshot-Datei liegt damit bis zu einer
            // Sekunde früher im Projekt (und damit in der Hand).
            nudgeWatchServices()

            if let candidate = Self.newestReadyFile(
                in: projectManager,
                clientID: clientID,
                projectID: projectID,
                notOlderThan: triggeredAt
            ) {
                return candidate
            }
        }
        return nil
    }

    /// Stößt die beiden Wächter (Download- und Bilder-Ordner) sofort an.
    ///
    /// ⚠️ WOFÜR: Der Wächter sieht seinen Ordner sonst nur im Sekundentakt an
    /// (siehe `DownloadsWatchService.pollInterval`) – bei einem Projekt, das
    /// gerade zwei Sekunden alt ist, sind das zwei Sekunden, in denen die Datei
    /// schon fertig daliegt, aber noch nicht übernommen wurde. Der Anstoß
    /// ändert NICHTS an den Regeln des Wächters (Beruhigungszeit, Teildateien,
    /// Verschieben) – er sieht nur häufiger nach.
    private func nudgeWatchServices() {
        let now = Date()
        guard now.timeIntervalSince(lastNudgeAt) >= Self.nudgeInterval else { return }
        lastNudgeAt = now
        DownloadsWatchService.shared.checkNow()
        DownloadsWatchService.pictures.checkNow()
    }

    /// Der gemeinsame Kern der beiden Wege: Auslöser merken, Datei holen
    /// (mit Wartezeit), dann übergeben.
    private func arm(clientID: UUID, projectID: UUID, projectManager: ProjectManager) {
        guard !NativeDragSessionGate.shared.isActive else { return }
        pendingTask?.cancel()

        pendingTask = Task { @MainActor [weak self] in
            guard let self else { return }

            guard let candidate = await self.waitForNewestFile(
                clientID: clientID,
                projectID: projectID,
                projectManager: projectManager
            ) else {
                guard !Task.isCancelled else { return }
                self.pendingTask = nil
                AppFeedback.errorBeep()
                return
            }

            guard !Task.isCancelled else { return }
            let ready = await self.waitForLeftButton()
            if Task.isCancelled { return }
            guard ready else {
                guard !Task.isCancelled else { return }
                self.pendingTask = nil
                AppFeedback.errorBeep()
                return
            }

            self.handOver(candidate, clientID: clientID, projectID: projectID)
        }
    }

    // MARK: - Auf den Mausdruck warten

    /// Ist die linke Maustaste gerade gedrückt?
    ///
    /// `NSEvent.pressedMouseButtons` fragt den ECHTEN Hardware-Zustand ab –
    /// genau das, was die Zieh-Steuerung des Systems auswertet (siehe die
    /// Begründung im Kopf dieser Datei).
    private static var isLeftButtonDown: Bool {
        NSEvent.pressedMouseButtons & 0x1 != 0
    }

    /// Wartet darauf, dass die linke Maustaste gedrückt wird – die
    /// Voraussetzung dafür, dass die Drag-Session überhaupt lebt.
    ///
    /// Ist die Taste schon gedrückt (wer sie vor ⌘S festhält), kehrt das hier
    /// sofort mit `true` zurück. Sonst wird gewartet und EINMAL gesagt, was zu
    /// tun ist – ohne diesen Hinweis stünde man vor einer App, die scheinbar
    /// nichts tut. `false` heißt: es kam kein Druck (oder die Wartezeit wurde
    /// abgebrochen) → dann darf KEIN Drag gestartet werden.
    private func waitForLeftButton() async -> Bool {
        if Self.isLeftButtonDown { return true }

        UndoService.shared.noteHint(
            "Datei bereit",
            detail: "Maustaste drücken und festhalten, dann zum Ziel ziehen."
        )

        let deadline = Date().addingTimeInterval(Self.pressWaitSeconds)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: Self.pollNanoseconds)
            if Task.isCancelled { return false }
            if Self.isLeftButtonDown { return true }
        }
        return false
    }

    // MARK: - Die Übergabe

    /// Übergibt die Datei: in die Zwischenablage UND in eine Drag-Session.
    private func handOver(_ candidate: (url: URL, assetID: UUID), clientID: UUID, projectID: UUID) {
        pendingTask = nil
        let url = candidate.url

        // (a) Immer auch in die Zwischenablage – siehe Kopf-Kommentar.
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])

        // (b) Der eigentliche Drag.
        guard let view = anchorView, let window = view.window else {
            AppFeedback.errorBeep()
            return
        }

        // Start-Punkt: die AKTUELLE Zeigerposition. `convertPoint(fromScreen:)`
        // liefert Fenster-, `convert(_:from: nil)` daraus View-Koordinaten –
        // die Drag-Vorschau hängt dadurch genau unter dem Zeiger.
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let inView = view.convert(inWindow, from: nil)

        // ⚠️ ERZEUGTES Maus-Ereignis: `beginDraggingSession` verlangt ein
        // Ereignis, das den Beginn des Ziehens beschreibt. Da hier kein
        // echter Druck vorausgeht (der Nutzer hat eine TASTE gedrückt), wird
        // eines gebaut – an der Zeigerposition, mit dem aktuellen
        // Laufzeit-Zeitstempel.
        guard let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: inWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else {
            AppFeedback.errorBeep()
            return
        }

        let reference = DraggedAssetReference(
            assetIDs: [candidate.assetID], sourceProjectID: projectID, clientID: clientID
        )
        let fileItem = NativeDragPresentation.item(for: url, at: inView, assetReference: reference)

        guard Self.isLeftButtonDown, NativeDragSessionGate.shared.claim() else { return }
        QuickDragSource.shared.activeAnchor = view
        view.beginDraggingSession(with: [fileItem], event: event, source: QuickDragSource.shared)
    }

    // MARK: - Die Datei finden

    /// Die jüngste Datei des Projekts, die NACH `notOlderThan` dazugekommen
    /// und fertig hinzugefügt ist – oder `nil`.
    ///
    /// „Fertig hinzugefügt" heißt hier: Es gibt ein ECHTES `ProjectAsset`.
    /// Die Lade-Platzhalter für laufende Exporte (`ProjectManager.pendingExports`)
    /// sind noch keine Assets – genau darauf wartet der Nutzer mit „kein
    /// Ladesymbol mehr" (siehe `finalizePendingExport`). Zusätzlich wird
    /// geprüft, dass die Datei wirklich auf der Platte liegt (und nicht
    /// gerade noch geschrieben wird, siehe `PendingExportTracker`).
    private static func newestReadyFile(
        in projectManager: ProjectManager,
        clientID: UUID,
        projectID: UUID,
        notOlderThan cutoff: Date
    ) -> (url: URL, assetID: UUID)? {
        guard let client = projectManager.clients.first(where: { $0.id == clientID }),
              let project = client.projects.first(where: { $0.id == projectID }) else { return nil }

        let pendingURLs = Set(projectManager.pendingExports.map(\.url))
        var newest: (date: Date, url: URL, assetID: UUID)?

        for asset in fileAssetsRecursively(in: project.assets) {
            guard asset.type == .file,
                  let added = asset.dateAdded,
                  added >= cutoff,
                  let url = FileSystemService.shared.assetURL(
                      for: asset,
                      clientName: client.name,
                      projectName: project.name
                  ),
                  !pendingURLs.contains(url),
                  FileManager.default.fileExists(atPath: url.path)
            else { continue }

            if newest == nil || added > newest!.date {
                newest = (added, url, asset.id)
            }
        }

        guard let newest else { return nil }
        return (newest.url, newest.assetID)
    }

    /// Auch Dateien in Ordnern zählen mit – ein Asset kann per Ordner-Drop
    /// oder aus einem Ordner heraus dazugekommen sein, und dann steht es
    /// nicht in der obersten Ebene.
    private static func fileAssetsRecursively(in assets: [ProjectAsset]) -> [ProjectAsset] {
        var result: [ProjectAsset] = []
        for asset in assets {
            result.append(asset)
            if let children = asset.children {
                result.append(contentsOf: fileAssetsRecursively(in: children))
            }
        }
        return result
    }
}

// MARK: - Drag-Quelle

/// Die Quelle der erzeugten Drag-Session. `.copy` wie beim Ziehen aus den
/// Listen (siehe `FileDragSource`): Ein Ablegen KOPIERT die Datei, es wird
/// nichts verschoben und nichts gelöscht.
///
/// Als Einzelinstanz, weil die Drag-Session ihren `source` über die gesamte
/// Dauer des Ziehens braucht – ein nur lokal gehaltener Wert könnte
/// zwischendurch freigegeben werden (AppKit hält ihn nicht stark).
final class QuickDragSource: NSObject, NSDraggingSource {

    static let shared = QuickDragSource()
    var activeAnchor: NSView?

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        NativeDragPresentation.configure(session)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        activeAnchor = nil
        NativeDragSessionGate.shared.finish()
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

// MARK: - Der Anker

/// Unsichtbare AppKit-Fläche, an der die erzeugte Drag-Session hängt.
///
/// Sie steht in `ProjectDetailView` (dort, wo auch die versteckten
/// Tastenkürzel-Knöpfe stehen) und meldet zwei Dinge an `QuickDragService`:
/// die eigene View als Aufhängepunkt der Drag-Session UND das gerade offene
/// Projekt – das brauchen die GLOBALEN Auslöser, die selbst nicht wissen
/// können, welches Projekt in `ProjectDetailView` angezeigt wird.
///
/// Null-groß und ohne `mouseDown`-Überschreibungen: Sie darf keinen einzigen
/// Klick abfangen – sie ist nur der Aufhängepunkt im Fenster.
struct QuickDragAnchor: NSViewRepresentable {

    let client: Client
    let project: Project
    let projectManager: ProjectManager

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        QuickDragService.shared.anchorView = view
        QuickDragService.shared.setCurrentProject(
            client: client,
            project: project,
            projectManager: projectManager
        )
        return view
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        QuickDragService.shared.detachAnchor(nsView)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Die Ansicht kann beim Wechsel zwischen Projekten neu entstehen –
        // der Dienst muss dann auf die NEUE Fläche zeigen UND das neue
        // Projekt kennen.
        QuickDragService.shared.anchorView = nsView
        QuickDragService.shared.setCurrentProject(
            client: client,
            project: project,
            projectManager: projectManager
        )
    }
}
