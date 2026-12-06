import Foundation
import Observation
import AppKit          // NEU: für `NSDataAsset` (lädt den "Success"-Sound aus Assets.xcassets)
import AVFoundation    // NEU: für `AVAudioPlayer` (spielt den Erfolgs-Sound ab)
import UserNotifications // NEU: für die echte macOS-Systembenachrichtigung

/// NEU (transfer.it-Upload-Feature): Zentrale Konstanten, die von MEHREREN
/// Bausteinen des Features gebraucht werden und deshalb bewusst nicht
/// zweimal hart kodiert werden.
///
/// `topEdgeDropZoneHeight` wird an zwei völlig getrennten Stellen benötigt:
/// einmal in `MultiFileDragHelper.swift` (Treffer-Erkennung während der
/// nativen Drag-Session, Screen-Koordinaten) und einmal in
/// `TransferTopEdgeHintView` (visuelle Höhe des von oben hereinrutschenden
/// Hinweises). Driften die beiden auseinander, "lügt" das optische Feedback.
enum TransferUploadConstants {
    /// Höhe der aktiven Zone gemessen von der OBERKANTE DES FENSTERS
    /// (nicht der Detail-Spalte, nicht des Bildschirms) nach unten.
    static let topEdgeDropZoneHeight: CGFloat = 80

    /// Startseite, die in der WebView geladen wird.
    static let transferURL = URL(string: "https://transfer.it")!

    /// Mindestbreite der rechten Hälfte, solange das Panel offen ist.
    static let panelMinWidth: CGFloat = 320
}

/// NEU (transfer.it-Upload-Feature): App-weiter Service, der pro Projekt
/// eine laufende Upload-Session am Leben hält – bewusst UNABHÄNGIG vom
/// Lebenszyklus von `ProjectDetailView`.
///
/// Warum nicht einfach `@State` in `ProjectDetailView`?
/// `ContentView` erzeugt die Detail-View mit `.id(project.id)` (siehe
/// dortiger Kommentar): Bei jedem Projektwechsel wird sie KOMPLETT neu
/// gebaut und ihr gesamter `@State` verworfen. Läge die `WKWebView` dort,
/// wäre der Upload beim ersten Wegklicken abgebrochen – genau das, was das
/// Feature nicht tun darf ("Upload läuft unsichtbar weiter"). Deshalb
/// derselbe Aufbau wie bei `ProjectManager`/`MediaLibraryManager`: ein
/// `@Observable`-Service, der in `Cartaux_Project_ManagerApp.swift` als
/// `.environment(...)` injiziert wird und so lange lebt wie die App.
///
/// `@MainActor`, weil hier ausschließlich AppKit-/WebKit-Objekte
/// (`WKWebView`) verwaltet werden und der Service direkt aus SwiftUI-Views
/// heraus mutiert wird.
@MainActor
@Observable
final class TransferUploadManager {

    /// Alle aktuell lebenden Sessions, Key = `Project.id`.
    ///
    /// ENTSCHEIDUNG (offene Frage 3): Mehrere Projekte dürfen gleichzeitig
    /// eine Session haben – deshalb ein Dictionary statt einer einzelnen
    /// `currentSession`-Property. Kostet pro Session eine eigene
    /// `WKWebView` im Speicher, das ist der bewusst akzeptierte Preis.
    private(set) var sessions: [UUID: TransferUploadSession] = [:]

    /// Ob der Mauszeiger während einer laufenden internen Drag-Session
    /// gerade in der oberen Fensterzone steht (siehe
    /// `TransferUploadConstants.topEdgeDropZoneHeight`). Steuert
    /// AUSSCHLIESSLICH das visuelle Feedback (`TransferTopEdgeHintView`,
    /// eingehängt in `ContentView`) – die eigentliche Treffer-Entscheidung
    /// beim Loslassen fällt unabhängig davon noch einmal in
    /// `MultiFileDragHelper` (siehe dort `draggingSession(_:endedAt:...)`).
    private(set) var isHoveringTopZone: Bool = false

    /// NEU: Eine einzelne, kurzlebige Erfolgsmeldung (z.B. "Datei
    /// hochgeladen! Link kopiert.") – siehe `TransferToastView`,
    /// eingehängt in `ContentView` als App-weites Overlay unten rechts.
    ///
    /// `Identifiable` statt eines reinen `String?`, damit zwei rasch
    /// aufeinanderfolgende Toasts mit demselben Text sich in der
    /// `.id(...)`-gestützten Ein-/Ausblend-Animation der View trotzdem als
    /// zwei unterscheidbare Ereignisse verhalten.
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
    }

    private(set) var toast: Toast? = nil

    /// Blendet den aktuellen Toast automatisch nach einigen Sekunden
    /// wieder aus.
    private var toastDismissTask: Task<Void, Never>?

    /// NEU: Hält den `AVAudioPlayer` für den Erfolgs-Sound am Leben.
    /// MUSS als Property gehalten werden – eine rein lokale Variable würde
    /// noch während des Abspielens deallokiert, der Sound bräche dann
    /// sofort wieder ab.
    private var successSoundPlayer: AVAudioPlayer?

    /// NEU: Eigener, schlanker Delegate für `UNUserNotificationCenter`
    /// (siehe `postSystemNotification`). Ohne ihn unterdrückt macOS lokale
    /// Benachrichtigungen standardmäßig, SOLANGE Cartaux selbst gerade die
    /// aktive App im Vordergrund ist – genau der Fall, der hier am
    /// wichtigsten ist (Nutzer arbeitet in Cartaux weiter, während im
    /// Hintergrund/parallel hochgeladen wird).
    private let notificationDelegate = ForegroundNotificationDelegate()

    init() {
        // NEU: Delegate muss VOR jeder `.add(request)`-Anfrage gesetzt sein.
        UNUserNotificationCenter.current().delegate = notificationDelegate
        // Fragt den Nutzer einmalig nach Erlaubnis für Systembenach-
        // richtigungen. Lehnt er ab, bleibt später nur das Popup aus – der
        // Sound (`playSuccessSound`) läuft davon unabhängig weiter.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: - Abfragen

    func session(for projectID: UUID) -> TransferUploadSession? {
        sessions[projectID]
    }

    /// ENTSCHEIDUNG (offene Frage 2): Pro Projekt ist immer nur EINE
    /// Upload-Session gleichzeitig möglich. Solange eine existiert, wird
    /// ein weiterer Drop auf die Fensterkante schlicht ignoriert – und die
    /// Kacheln melden über diese Abfrage erst gar keine Zonen-Nähe mehr,
    /// sodass auch das Hinweis-Icon nicht erscheint (kein Feedback für
    /// etwas, das danach nicht passiert).
    func canBeginUpload(for projectID: UUID) -> Bool {
        sessions[projectID] == nil
    }

    // MARK: - Session-Lebenszyklus

    /// Startet eine neue Upload-Session für dieses Projekt.
    ///
    /// ENTSCHEIDUNG (offene Frage 1): Bewusst GENAU EINE Datei
    /// (`fileURL`), kein Array. Eine Mehrfachauswahl soll das Feature
    /// (noch) nicht auslösen – die Aufrufer-Seite in `ProjectDetailView`
    /// verdrahtet die Kanten-Callbacks deshalb nur für Datei-Assets, deren
    /// Drag-Session genau ein Element umfasst.
    ///
    /// `@discardableResult`, damit die Aufrufer-Seite nicht zwingend
    /// auswerten muss, ob wirklich gestartet wurde – ein ignorierter
    /// Zweit-Drop (siehe `canBeginUpload`) ist ein völlig normaler,
    /// stiller Fall.
    @discardableResult
    func beginUpload(projectID: UUID, clientID: UUID, fileURL: URL) -> TransferUploadSession? {
        guard canBeginUpload(for: projectID) else { return nil }

        let session = TransferUploadSession(
            projectID: projectID,
            clientID: clientID,
            fileURL: fileURL
        )
        // NEU: Sobald die Session den Link nativ in die Zwischenablage
        // geschrieben hat (siehe `TransferUploadSession.handleProbeMessage`,
        // Fall "linkReady"), zeigt der Manager die App-weite
        // Erfolgsmeldung. Bewusst als Closure statt einer Beobachtung von
        // außen – die Session kennt den Manager sonst gar nicht.
        session.onLinkCopied = { [weak self] _ in
            self?.showToast("Datei hochgeladen! Link kopiert.")
            self?.playSuccessSound()
            self?.postSystemNotification(
                title: "Cartaux Project Manager",
                message: "Datei hochgeladen! Link kopiert."
            )
        }
        sessions[projectID] = session
        session.start()

        // Der Drag ist mit dem Drop beendet – das Hinweis-Icon darf nicht
        // stehen bleiben, auch wenn `endedAt` (siehe MultiFileDragHelper)
        // in seltenen Fällen kein abschließendes `false` mehr liefert.
        isHoveringTopZone = false

        return session
    }

    /// Klappt das Panel nur ZU bzw. AUF. Die Session (und damit die
    /// `WKWebView` samt laufendem Upload) bleibt unangetastet bestehen –
    /// das ist der Kern der Anforderung "Upload läuft unsichtbar weiter".
    func togglePanel(for projectID: UUID) {
        guard let session = sessions[projectID] else { return }
        session.isPanelOpen.toggle()
    }

    func setPanelOpen(_ isOpen: Bool, for projectID: UUID) {
        sessions[projectID]?.isPanelOpen = isOpen
    }

    /// Beendet die Session endgültig (X-Button in der rechten Hälfte).
    /// Erst hier verschwindet auch das Icon neben dem Projekttitel, da die
    /// Header-Anzeige an `session(for:) != nil` hängt.
    func endSession(for projectID: UUID) {
        guard let session = sessions[projectID] else { return }
        session.teardown()
        sessions.removeValue(forKey: projectID)
    }

    /// Räumt alles ab (z.B. beim Beenden der App). Aktuell nicht zwingend
    /// nötig – die App-Beendigung reißt die WebViews ohnehin mit –, aber
    /// symmetrisch zu `endSession` vorhanden, damit ein späterer
    /// "Alle Uploads abbrechen"-Menüpunkt keine Sonderlogik braucht.
    func endAllSessions() {
        for session in sessions.values {
            session.teardown()
        }
        sessions.removeAll()
    }

    // MARK: - Hover-Feedback

    /// Wird von `MultiFileDragHelper` (über `ProjectDetailView`) bei jeder
    /// Zustandsänderung gerufen, NICHT bei jeder Mausbewegung – der Helper
    /// filtert dort bereits auf echte Wechsel, damit hier nicht bei jedem
    /// `movedTo`-Event ein `@Observable`-Update (und damit ein Re-Render
    /// der gesamten `ContentView`) ausgelöst wird.
    func setHoveringTopZone(_ hovering: Bool) {
        guard isHoveringTopZone != hovering else { return }
        isHoveringTopZone = hovering
    }

    // MARK: - Toast

    /// Zeigt eine kurzlebige, grüne Erfolgsmeldung an (siehe
    /// `TransferToastView`). Ein bereits laufender Ausblend-Timer wird
    /// verworfen und neu gestartet, damit ein zweiter Toast kurz nach dem
    /// ersten die volle Anzeigedauer bekommt statt vorzeitig zusammen mit
    /// dem ersten zu verschwinden.
    func showToast(_ message: String) {
        let newToast = Toast(message: message)
        toast = newToast

        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            // Nur ausblenden, wenn in der Zwischenzeit kein NEUERER Toast
            // gesetzt wurde (sonst würde dieser hier verfrüht verschwinden).
            guard self?.toast?.id == newToast.id else { return }
            self?.toast = nil
        }
    }

    // MARK: - Erfolgs-Sound

    /// NEU: Spielt den in Assets.xcassets als Data Set "Success" (WAV)
    /// hinterlegten Sound ab. Ein fehlender/kaputter Asset-Eintrag darf den
    /// Upload-Erfolg nicht sabotieren – dann bleibt es einfach stumm.
    private func playSuccessSound() {
        guard let asset = NSDataAsset(name: "Success") else { return }
        do {
            let player = try AVAudioPlayer(data: asset.data)
            player.prepareToPlay()
            player.play()
            successSoundPlayer = player
        } catch {
            // Bewusst kein `phase = .failed(...)` o.ä. – ein kaputter Sound
            // ist kein Grund, den (bereits erfolgreichen) Upload als
            // fehlgeschlagen darzustellen.
        }
    }

    // MARK: - System-Benachrichtigung

    /// NEU: Zeigt zusätzlich zum App-internen Toast (`TransferToastView`)
    /// eine ECHTE macOS-Systembenachrichtigung. Anders als der Toast ist
    /// die auch sichtbar, wenn Cartaux gerade NICHT im Vordergrund ist –
    /// genau das war der Wunsch ("systemweit", wie man es z.B. von
    /// Premiere Pro nach einem Export kennt).
    ///
    /// ANMERKUNG: Die genaue Bildschirmposition (oben rechts / unten
    /// rechts) legt ausschließlich macOS selbst fest (Systemeinstellungen
    /// → Benachrichtigungen) – das kann eine App nicht erzwingen.
    private func postSystemNotification(title: String, message: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        // Bewusst KEIN `content.sound` hier: Der Erfolgs-Sound läuft schon
        // eigenständig über `playSuccessSound()` – ein zusätzlicher
        // System-Sound wäre doppelt und leicht zeitversetzt zu hören.

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // sofort auslösen
        )
        UNUserNotificationCenter.current().add(request)
    }
}

/// NEU: Ohne gesetzten Delegate zeigt macOS eine lokale Benachrichtigung
/// standardmäßig NICHT als Banner an, solange die auslösende App selbst
/// gerade im Vordergrund ist. Das wollen wir hier explizit nicht – die
/// Meldung soll auch dann als System-Popup erscheinen, wenn Cartaux gerade
/// die aktive App ist.
private final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
