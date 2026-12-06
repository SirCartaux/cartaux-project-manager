//
//  UndoService.swift
//  Cartaux Project Manager
//
//  NEU (⌘Z/⌘⇧Z, 2026-10-02): Rückgängig und Wiederholen – für JEDE
//  Modelländerung, nicht nur für einzelne ausgewählte Funktionen.
//

import Foundation
import AppKit
import SwiftUI

/// Der app-weite Rückgängig-Stapel.
///
/// ⚠️ GRUNDENTSCHEIDUNG: AUTOMATISCH STATT PRO FUNKTION EINZELN.
///
/// Der erste Entwurf hatte für jede Funktion (Löschen, Umbenennen,
/// Metadaten, Verschieben …) einen eigenen Rückweg. Das ist bei drei
/// Funktionen machbar und bei dreißig eine sichere Quelle für Lücken:
/// `ProjectManager` allein hat über fünfzig schreibende Methoden – Kunden,
/// Projekte, Assets, Rechnungen, Geldeinträge, Pinnwand, Stammassets,
/// Timer. Jede einzelne zu bedienen hieße, dass jeder NEUE Schreibweg künftig
/// daran denken muss – und der vergessene Fall wäre genau der, den man
/// braucht.
///
/// Deshalb der umgekehrte Weg: Die beiden Datenablagen melden JEDE Änderung
/// von sich aus hier an (`recordModelChange`, siehe
/// `ProjectManager.clients.didSet` und `MediaLibraryManager.library.didSet`)
/// und legen dabei den Zustand DAVOR und DANACH ab. Damit ist „überall
/// rückgängig" keine Liste, die gepflegt werden muss, sondern eine
/// Eigenschaft der Datenhaltung.
///
/// Was die einzelnen Funktionen zusätzlich beitragen, ist **Erklärung, nicht
/// Mechanik**:
///  * `describe(_:)` – ein guter Titel („Umbenennen »Urlaub«") statt des
///    automatisch ermittelten („Änderung in »Urlaub«").
///  * `addCaveat(_:)` – was NICHT zurückkommt (z. B. endgültig gelöschte
///    Dateien über 10 GB).
///  * `attachFileUndo(undo:redo:)` – der Teil, der NICHT im Modell steht:
///    Papierkorb und Dateinamen auf der Platte.
///
/// ⚠️ WARUM EIN EIGENER STAPEL UND NICHT `UndoManager`: Der Standard-Weg auf
/// dem Mac wäre `UndoManager` über den Responder-Ketten-Anker des Fensters.
/// Dagegen spricht hier dreierlei:
///  * `UndoManager` gehört immer einem Fenster/Dokument. Diese App hat
///    mehrere Zustandsbereiche in EINEM Fenster (Kundenliste, Projektliste,
///    Detailspalte, zwei Bibliothek-Tabs, Sheets) – „rückgängig" ist hier
///    aber eine app-weite Sache, kein Fenster-Zustand.
///  * Die Schritte hier ändern nicht nur Zustand, sondern auch DATEIEN auf
///    der Platte (Papierkorb, Umbenennen). Das muss in EINEM Schritt mit dem
///    Modell passieren.
///  * Der sichtbare Hinweis unten rechts („… · ⌘Z holt es zurück") ist Teil
///    des Features, nicht nur ein Menüpunkt.
///
/// ⚠️ ZUSAMMENFASSEN VON MEHRFACHÄNDERUNGEN: Eine einzige Nutzeraktion kann
/// das Modell mehrfach schreiben (ein neues Projekt wird angehängt und dann
/// in der Liste nach vorn verschoben; ein Mehrfach-Umbenennen schreibt N
/// Einträge). Alles, was in DERSELBEN Runloop-Runde passiert, landet in EINEM
/// Eintrag (siehe `scheduleSeal`) – sonst bräuchte es für eine Aktion mehrere
/// ⌘Z und der Nutzer müsste raten, wie oft.
///
/// ⚠️ WAS NICHT AUFGEZEICHNET WIRD: Abgeleitete Daten, die im Hintergrund
/// entstehen (berechnete Wellenformen, Dauern, Inhalts-Hashes,
/// Ordnerabgleich) – sie sind keine Nutzerentscheidung. Solche Stellen laufen
/// über `withoutRecording` (siehe `ProjectManager`/`MediaLibraryManager`).
@MainActor
@Observable
final class UndoService {

    static let shared = UndoService()

    // MARK: - Ergebnis eines Schritts

    /// Ehrlichkeit statt Erfolgsmeldung: Ein Schritt kann ganz, teilweise
    /// oder gar nicht klappen. „Teilweise" ist der Normalfall, wenn der
    /// Nutzer inzwischen den Papierkorb geleert hat – dann kommt der Eintrag
    /// zurück, die Datei aber nicht.
    enum Outcome {
        case done
        /// Hat geklappt, aber nicht vollständig – mit Begründung für den Hinweis.
        case partial(String)
        /// Gar nicht geklappt – mit Begründung. Beim Rückgängigmachen heißt
        /// das: Das Modell wird NICHT zurückgeschrieben (sonst zeigte ein
        /// Eintrag auf eine Datei, die es nicht gibt).
        case failed(String)
    }

    // MARK: - Ein Eintrag

    /// Eine einzelne Modelländerung (eine Zuweisung an die Datenablage).
    private struct ModelChange {
        /// Was sich geändert hat, in Worten – für den Titel.
        ///
        /// ⚠️ ALS CLOSURE, NICHT ALS FERTIGER TEXT: Ein Vergleich zweier
        /// Modellstände („was ist anders?") würde sonst bei JEDER Änderung
        /// über die ganze Datenbasis laufen. So läuft er nur, wenn der Titel
        /// wirklich gebraucht wird – also beim Hinweis nach einem ⌘Z bzw. bei
        /// der Nachfrage nach dem nächsten Schritt.
        let summary: () -> String
        let restoreBefore: () -> Void
        let restoreAfter: () -> Void
    }

    private struct Entry {
        /// Titel, den die auslösende Funktion gesetzt hat (`describe`).
        var title: String?
        /// Was nicht zurückkommt (`addCaveat`).
        var caveat: String?
        var changes: [ModelChange] = []
        /// Der Teil, der auf der Platte passiert (Papierkorb, Dateinamen).
        var fileUndo: (() -> Outcome)?
        var fileRedo: (() -> Outcome)?
        /// Läuft ganz am Ende des Rückgängigmachens (siehe `attachFileUndo`).
        var patchAfterUndo: (() -> Void)?
        /// Ist dieser Eintrag beim WIEDERHOLEN entstanden? Dann darf sein
        /// Abschluss die restliche Wiederholen-Kette nicht verwerfen – sonst
        /// könnte man nach einem ⌘⇧Z die übrigen Schritte nicht mehr
        /// wiederholen.
        var fromRedo: Bool = false
    }

    private var steps: [Entry] = []

    /// Die Schritte, die mit ⌘⇧Z wiederholt werden können. Wird von jeder
    /// NEUEN Aktion geleert – so wie überall auf dem Mac.
    private var redoSteps: [Entry] = []

    /// Der Eintrag, der gerade entsteht (wird am Ende der Runloop-Runde
    /// abgeschlossen, siehe `scheduleSeal`).
    private var openEntry: Entry?

    /// Ein Titel, der gesetzt wurde, BEVOR der Eintrag existierte – z. B.
    /// `describe("Umbenennen (5 Dateien)")` vor einer Schleife.
    private var pendingTitle: String?

    /// Läuft gerade ein Rückgängigmachen/Wiederholen? Dann dürfen die dabei
    /// entstehenden Modellschreibvorgänge NICHT als neue Schritte aufgezeichnet
    /// werden (sonst nähme sich ⌘Z selbst auf).
    private var isApplying = false

    /// Läuft gerade ein abgeleiteter Schreibvorgang (siehe `withoutRecording`)?
    private var isRecordingSuspended = false

    /// Läuft gerade ein Wiederholen? Dann darf der Wiederholen-Stapel nicht
    /// geleert werden (siehe `push`).
    private var isRedoing = false

    private var sealTask: Task<Void, Never>?

    /// Wie viele Schritte der Stapel höchstens vorhält (Wunsch: 100 – also
    /// 100 Mal ⌘Z).
    ///
    /// ⚠️ BEGRENZT, weil jeder Schritt den Zustand davor UND danach hält. Die
    /// Kosten sind trotzdem gering: Swift-Arrays teilen ihre Speicherung, bis
    /// geschrieben wird – ein gemerkter Zustand ist zunächst nur ein Verweis
    /// auf dieselben Daten.
    private static let limit = 100

    /// Der Schritt, den ⌘Z treffen würde (für Menü/Hinweis).
    var nextTitle: String? { steps.last.map { title(of: $0) } }

    var canUndo: Bool { !steps.isEmpty }

    /// Der Schritt, den ⌘⇧Z wiederholen würde.
    var nextRedoTitle: String? { redoSteps.last.map { title(of: $0) } }

    var canRedo: Bool { !redoSteps.isEmpty }

    // MARK: - Hinweis unten rechts

    enum FeedbackKind {
        /// Etwas wurde gerade rückgängig gemacht.
        case undone
        /// Etwas wurde gerade wiederholt.
        case redone
        /// Ein Rückgängigmachen war nur teilweise möglich.
        case partial
        /// Ein Rückgängigmachen ging schief.
        case failed
        /// Kein Ergebnis, sondern ein Angebot: „das lässt sich mit ⌘Z zurückholen".
        case hint
    }

    struct Feedback: Identifiable, Equatable {
        let id = UUID()
        let kind: FeedbackKind
        let message: String
        let caveat: String?
    }

    private(set) var feedback: Feedback?
    private var feedbackTask: Task<Void, Never>?

    // MARK: - Anmelden

    /// Wird von `ProjectManager`/`MediaLibraryManager` bei JEDER Änderung
    /// gerufen – siehe die Begründung im Typ-Kommentar.
    ///
    /// `restore` schreibt einen Zustand zurück in die Datenablage. Bewusst
    /// eine Closure statt einer Referenz auf die Ablage: So kennt dieser
    /// Dienst weder `ProjectManager` noch `MediaLibraryManager` und bleibt
    /// für beide derselbe.
    func recordModelChange<Value: Equatable>(
        before: Value,
        after: Value,
        summary: @escaping () -> String,
        restore: @escaping (Value) -> Void
    ) {
        // Beim Rückgängigmachen/Wiederholen entstehen genau diese Aufrufe
        // wieder – sie sind Teil der Anwendung, kein neuer Schritt.
        guard !isApplying, !isRecordingSuspended else { return }
        // Compare only changes which can actually become undo steps. Waveform
        // progress and automatic reconciliation must not scan the entire model.
        guard before != after else { return }

        var entry = openEntry ?? Entry(title: pendingTitle, fromRedo: isRedoing)
        entry.changes.append(ModelChange(
            summary: summary,
            restoreBefore: { restore(before) },
            restoreAfter: { restore(after) }
        ))
        openEntry = entry
        pendingTitle = nil
        scheduleSeal()
    }

    /// Führt `body` aus, OHNE dass die Änderungen im Stapel landen.
    ///
    /// ⚠️ NUR FÜR ABGELEITETE DATEN: berechnete Wellenformen, Dauern,
    /// Inhalts-Hashes, der Ordnerabgleich, automatische Importe. Ein ⌘Z soll
    /// nicht die Wellenform einer Datei zurücknehmen – und ein im Hintergrund
    /// gelaufener Abgleich soll nicht den Stapel des Nutzers verstopfen und
    /// dabei dessen Wiederholen-Kette verwerfen.
    func withoutRecording(_ body: () -> Void) {
        if isRecordingSuspended {
            body()
            return
        }
        isRecordingSuspended = true
        body()
        isRecordingSuspended = false
    }

    /// Gibt dem laufenden (oder nächsten) Eintrag einen guten Titel.
    ///
    /// ⚠️ NUR DER TITEL – die Mechanik kommt automatisch. Diese Funktion darf
    /// deshalb auch VOR der ersten Modelländerung gerufen werden (z. B. vor
    /// einer Umbenenn-Schleife); der Titel wird dann für den Eintrag gemerkt,
    /// den die erste Änderung anlegt.
    func describe(_ title: String) {
        if var entry = openEntry {
            entry.title = title
            openEntry = entry
            return
        }
        pendingTitle = title
        // Auch ohne Eintrag abschließen lassen: Gab es zu diesem Titel gar
        // keine Änderung (z. B. „OK" im Editor, ohne etwas anzufassen), muss er
        // wieder verfallen – sonst erbte die nächste, ganz andere Aktion ihn.
        scheduleSeal()
    }

    /// Ergänzt, was beim Rückgängigmachen NICHT zurückkommt.
    func addCaveat(_ text: String) {
        var entry = openEntry ?? Entry(title: pendingTitle)
        entry.caveat = text
        openEntry = entry
    }

    /// Hängt den Teil an, der auf der PLATTE passiert – Papierkorb und
    /// Dateinamen. Muss in derselben Runloop-Runde gerufen werden wie die
    /// Modelländerung, zu der er gehört (in der Praxis: direkt danach).
    ///
    /// ⚠️ REIHENFOLGE BEIM RÜCKGÄNGIGMACHEN: Die Dateien kommen ZUERST zurück,
    /// dann wird das Modell zurückgeschrieben. Der Datei-Teil entscheidet also,
    /// OB das Modell zurückgeschrieben wird (geht er schief, bleibt das Modell
    /// stehen – sonst zeigte ein Eintrag auf eine Datei, die es nicht gibt).
    ///
    /// - `patchAfterUndo`: läuft ganz am Ende, NACH dem Modell. Nötig, wenn
    ///   eine Datei aus dem Papierkorb unter einem ANDEREN Namen zurückkommt
    ///   (der alte Platz war belegt, siehe `FileSystemService.restoreFromTrash`):
    ///   Dann setzt das Zurückschreiben des Modells den alten Namen wieder ein,
    ///   und nur ein Lauf danach kann den tatsächlichen eintragen.
    func attachFileUndo(
        undo: @escaping () -> Outcome,
        redo: @escaping () -> Outcome,
        patchAfterUndo: (() -> Void)? = nil
    ) {
        var entry = openEntry ?? Entry(title: pendingTitle)
        entry.fileUndo = undo
        entry.fileRedo = redo
        entry.patchAfterUndo = patchAfterUndo
        openEntry = entry
        pendingTitle = nil
        scheduleSeal()
    }
    /// Legt einen Schritt auf den Stapel und verwirft dabei die
    /// Wiederholen-Kette.
    private func push(_ entry: Entry) {
        steps.append(entry)
        if steps.count > Self.limit {
            steps.removeFirst()
        }
        // Eine NEUE Aktion macht die Wiederholen-Kette ungültig (Standard auf
        // dem Mac). Beim Wiederholen selbst natürlich nicht – sonst könnte man
        // nicht zwei Mal hintereinander ⌘⇧Z drücken.
        //
        // ⚠️ `fromRedo` ist nötig, weil der Abschluss eines Eintrags in einer
        // eigenen Runloop-Runde passiert: Zu diesem Zeitpunkt ist `isRedoing`
        // längst wieder falsch, obwohl der Eintrag beim Wiederholen entstanden
        // ist.
        if !isRedoing, !entry.fromRedo {
            redoSteps.removeAll()
        }
    }

    /// Schließt den offenen Eintrag am ENDE der laufenden Runloop-Runde ab.
    ///
    /// ⚠️ DAS IST DER KERN DES ZUSAMMENFASSENS: Alles, was eine Nutzeraktion
    /// synchron nacheinander schreibt, gehört zu EINEM Eintrag. Die nächste
    /// Nutzeraktion kommt frühestens mit dem nächsten Ereignis – also nach
    /// dieser Runde.
    private func scheduleSeal() {
        sealTask?.cancel()
        sealTask = Task { [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            self?.seal()
        }
    }

    private func seal() {
        // Ein Titel, zu dem es keine Änderung gab, verfällt hier.
        defer { pendingTitle = nil }
        guard let entry = openEntry else { return }
        openEntry = nil
        // Einträge ohne jede Änderung (nur ein Titel, weil die Aktion nichts
        // bewirkt hat) gehören nicht in den Stapel.
        guard !entry.changes.isEmpty || entry.fileUndo != nil else { return }
        push(entry)
    }

    /// Der Titel eines Eintrags: der von `describe` gesetzte, sonst aus den
    /// einzelnen Änderungen zusammengesetzt.
    private func title(of entry: Entry) -> String {
        if let title = entry.title, !title.isEmpty { return title }

        var unique: [String] = []
        for change in entry.changes {
            let summary = change.summary()
            guard !summary.isEmpty else { continue }
            if !unique.contains(summary) { unique.append(summary) }
        }
        if unique.isEmpty { return "Änderung" }
        // Höchstens zwei Teile: Ein Titel, der vier Dinge aufzählt, ist beim
        // Lesen im Vorbeigehen wertlos.
        return unique.prefix(2).joined(separator: " · ")
    }

    /// Vergisst alle Schritte. Bisher nur für den Fall gedacht, dass die
    /// Datenbasis komplett neu geladen wird – dann würden die alten Schritte
    /// ins Leere greifen.
    func removeAll() {
        steps.removeAll()
        redoSteps.removeAll()
        openEntry = nil
        pendingTitle = nil
        feedback = nil
    }

    // MARK: - Rückgängig (⌘Z)

    @discardableResult
    func undo() -> Bool {
        guard let entry = steps.popLast() else { return false }

        // ⚠️ WÄHREND DES RÜCKGÄNGIGMACHENS WIRD NICHTS AUFGEZEICHNET: Sowohl
        // der Datei-Teil (er zieht geänderte Dateinamen im Modell nach) als
        // auch das Zurückschreiben der Modelle löst `didSet` aus – ohne diese
        // Sperre nähme sich ⌘Z mit jedem Druck selbst auf.
        isApplying = true
        var problems: [String] = []
        var modelMustStay = false

        // 1. Die DATEIEN zuerst (siehe `attachFileUndo`).
        if let fileUndo = entry.fileUndo {
            switch fileUndo() {
            case .done:
                break
            case .partial(let reason):
                problems.append(reason)
            case .failed(let reason):
                // Die Datei ließ sich nicht zurückholen. Dann darf das Modell
                // NICHT zurückgeschrieben werden – der Eintrag zeigte sonst auf
                // einen Dateinamen, den es nicht gibt.
                problems.append(reason)
                modelMustStay = true
            }
        }

        // 2. Dann das Modell – in UMGEKEHRTER Reihenfolge (das Zuletzt
        //    Geänderte zuerst), wie bei einem Stapel Papier.
        if !modelMustStay {
            for change in entry.changes.reversed() {
                change.restoreBefore()
            }
            // 3. Zum Schluss die Korrekturen, die erst jetzt möglich sind
            //    (siehe `attachFileUndo`).
            entry.patchAfterUndo?()
        }
        isApplying = false

        switch (modelMustStay, problems.isEmpty) {
        case (true, _):
            // Keep a failed file undo available for retry (e.g. after a
            // destination collision or a disconnected drive is resolved).
            steps.append(entry)
            // NICHTS passiert – deshalb NICHT auf den Wiederholen-Stapel: Dort
            // gäbe es nichts zu wiederholen.
            show(Feedback(kind: .failed, message: "Nicht rückgängig gemacht: \(title(of: entry))", caveat: problems.joined(separator: " · ")))
        case (false, true):
            redoSteps.append(entry)
            show(Feedback(kind: .undone, message: "Rückgängig gemacht: \(title(of: entry))", caveat: entry.caveat))
        case (false, false):
            // Teilweise passiert = teilweise wiederholbar.
            redoSteps.append(entry)
            let caveat = problems.joined(separator: " · ") + (entry.caveat.map { " · \($0)" } ?? "")
            show(Feedback(kind: .partial, message: "Teilweise rückgängig gemacht: \(title(of: entry))", caveat: caveat))
        }
        return true
    }

    // MARK: - Wiederholen (⌘⇧Z)

    @discardableResult
    func redo() -> Bool {
        guard let entry = redoSteps.popLast() else { return false }

        // ⚠️ WIEDERHOLEN HEISST: DIE AKTION NOCH EINMAL AUSFÜHREN, nicht einen
        // gemerkten Zustand hineinkopieren. Nur so stimmen die Nebenwirkungen
        // auf der Platte (Papierkorb-Orte!) und der neue Schritt, der sich
        // dabei anmeldet. Der Lauf ist deshalb NICHT still – die Aktion darf
        // sich aufzeichnen.
        //
        // Ohne Datei-Teil (reine Modelländerung) genügt das Zurückschreiben
        // des gemerkten Zustands.
        isRedoing = true
        var problems: [String] = []
        var modelMustStay = false

        if let fileRedo = entry.fileRedo {
            switch fileRedo() {
            case .done:
                break
            case .partial(let reason):
                problems.append(reason)
            case .failed(let reason):
                problems.append(reason)
                modelMustStay = true
            }
        } else {
            isApplying = true
            for change in entry.changes {
                change.restoreAfter()
            }
            isApplying = false
        }
        isRedoing = false

        switch (modelMustStay, problems.isEmpty) {
        case (true, _):
            // Es ist nichts passiert – also bleibt der Schritt auf dem
            // Wiederholen-Stapel, damit ein zweiter Versuch möglich ist.
            redoSteps.append(entry)
            show(Feedback(kind: .failed, message: "Nicht wiederholt: \(title(of: entry))", caveat: problems.joined(separator: " · ")))
        case (false, true):
            show(Feedback(kind: .redone, message: "Wiederholt: \(title(of: entry))", caveat: entry.caveat))
        case (false, false):
            show(Feedback(kind: .partial, message: "Teilweise wiederholt: \(title(of: entry))", caveat: problems.joined(separator: " · ")))
        }
        return true
    }

    // MARK: - Hinweise von den Aufrufern

    /// Der Hinweis, der nach einem Löschen erscheint – EINE Formulierung für
    /// alle Bereiche (Projekt-Assets, Bibliothek).
    ///
    /// ⚠️ WARUM DAS ÜBERHAUPT GEZEIGT WIRD: Der Papierkorb ist der Rückweg,
    /// aber niemand sieht ihm an, dass es ihn gibt. Genau in dem Moment, in
    /// dem man etwas gelöscht hat, ist die Information etwas wert – später
    /// nicht mehr. Deshalb EIN Hinweis direkt nach dem Löschen, und danach
    /// nichts mehr.
    ///
    /// `count` = Anzahl der Dateien im PAPIERKORB, `permanentlyDeleted` =
    /// Anzahl der endgültig gelöschten (über 10 GB). Beides zusammen ergibt
    /// den ehrlichen Satz – auch im gemischten Fall.
    func noteDeletion(count: Int, restorable: Bool, permanentlyDeleted: Int = 0) {
        if restorable {
            let what = count == 1 ? "1 Datei" : "\(count) Dateien"
            let caveat: String
            if permanentlyDeleted == 0 {
                caveat = "⌘Z holt sie zurück."
            } else if permanentlyDeleted == 1 {
                caveat = "⌘Z holt sie zurück – außer der einen endgültig gelöschten Datei (über 10 GB)."
            } else {
                caveat = "⌘Z holt sie zurück – außer den \(permanentlyDeleted) endgültig gelöschten Dateien (über 10 GB)."
            }
            show(Feedback(kind: .hint, message: "\(what) in den Papierkorb", caveat: caveat))
            return
        }

        // Nichts im Papierkorb: Dann ist wirklich nichts mehr zu holen.
        guard permanentlyDeleted > 0 else { return }
        show(Feedback(
            kind: .failed,
            message: permanentlyDeleted == 1
                ? "1 Datei endgültig gelöscht"
                : "\(permanentlyDeleted) Dateien endgültig gelöscht",
            caveat: "Über 10 GB – dieser Teil lässt sich nicht zurückholen."
        ))
    }

    /// Ein Hinweis, dass es für die gerade ausgeführte Aktion einen Rückweg
    /// gibt – für Fälle, in denen es nichts auf der Festplatte gibt (z. B.
    /// eine gelöschte Rechnung). Siehe `noteDeletion` für den Datei-Fall.
    ///
    /// ⚠️ NUR FÜR LÖSCHUNGEN VERWENDEN: Bei jedem Umbenennen oder jeder
    /// Metadaten-Änderung einen Hinweis einzublenden, wäre Lärm – dort ist
    /// die Aktion sichtbar und ungefährlich. Ein Löschen ist der Moment, in
    /// dem man den Rückweg kennen muss.
    func noteUndoAvailable(_ message: String) {
        show(Feedback(kind: .hint, message: message, caveat: "⌘Z holt es zurück."))
    }

    /// NEU (2026-10-06): Ein freier Hinweis OHNE Rückgängig-Bezug – für
    /// Momente, in denen die App etwas sagen muss, das nichts mit ⌘Z zu tun
    /// hat (erster Anwendungsfall: „⌘S nimmt die Datei in die Hand, jetzt
    /// Maustaste drücken", siehe `QuickDragService`).
    ///
    /// Bewusst HIER: Der Hinweis unten rechts ist der EINE Kanal, den die App
    /// für solche Einblendungen hat (siehe `UndoHintToastView` in
    /// `ContentView`) – ein zweiter, fast gleicher Kasten für andere Zwecke
    /// wäre nur eine zweite Stelle, die Optik und Einblenddauer pflegt.
    func noteHint(_ message: String, detail: String? = nil) {
        show(Feedback(kind: .hint, message: message, caveat: detail))
    }

    private func show(_ feedback: Feedback) {
        // Mit Animation: Der Hinweis gleitet von unten herein bzw. wieder
        // hinaus (siehe `transition` in `UndoHintToastView`). Ohne eine
        // Animation am Zustandswechsel liefe die Transition ins Leere und der
        // Kasten würde hart erscheinen.
        withAnimation(.easeOut(duration: 0.22)) {
            self.feedback = feedback
        }
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            // 7 s: lang genug, um es zu lesen und ⌘Z zu drücken; kurz genug,
            // dass die Ecke nicht dauerhaft belegt ist.
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.22)) {
                self?.feedback = nil
            }
        }
    }

    // MARK: - Tastenkürzel ⌘Z

    private var shortcutMonitor: Any?

    /// Hängt ⌘Z ein – als Monitor statt als unsichtbarer Knopf (so wie die
    /// übrigen Kürzel der App).
    ///
    /// ⚠️ WARUM NICHT ALS `Button` MIT `.keyboardShortcut`: Dessen Kürzel
    /// gehört dem Fenster und würde einem Textfeld, das gerade bearbeitet
    /// wird, das eigene „Rückgängig" beim Tippen wegnehmen. Der Monitor kann
    /// VORHER prüfen, wer die Taste eigentlich haben will (siehe
    /// `handleShortcut`).
    func installShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleShortcut(event)
        }
    }

    func removeShortcutMonitor() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
        }
        shortcutMonitor = nil
    }

    /// `nil` = Event geschluckt (Kürzel ist erledigt), sonst das Event zurück.
    private func handleShortcut(_ event: NSEvent) -> NSEvent? {
        // ⌘Z bzw. ⌘⇧Z – nicht ⌥⌘Z, ⌃⌘Z.
        guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return event }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isUndo = modifiers == .command
        let isRedo = modifiers == [.command, .shift]
        guard isUndo || isRedo else { return event }

        // Ein Textfeld hat den Fokus: Dort gehört ⌘Z dem Tippen. Wer in einem
        // Umbenennen-Feld etwas getippt und dann ⌘Z drückt, erwartet, dass
        // sein Tippen verschwindet – nicht, dass die App einen Schritt
        // zurückspringt. (`NSTextView` ist der Feld-Editor von `NSTextField`
        // und damit auch von SwiftUI-Textfeldern und Suchfeldern.)
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
            return event
        }

        // Bei offenem Blatt oder Dialog NICHT eingreifen: Deren Inhalt ist
        // aus dem Zustand abgeleitet, den der Schritt gerade ändern würde –
        // das Blatt zeigte danach etwas anderes an, als es gleich speichert.
        if NSApp.modalWindow != nil { return event }
        if let window = NSApp.keyWindow, window.sheetParent != nil { return event }

        // Nichts anzubieten: Das Event NICHT schlucken, damit z. B. das
        // System-Rückgängig eines Textfelds weiterhin funktioniert.
        if isUndo {
            guard canUndo else { return event }
            undo()
            return nil
        }
        guard canRedo else { return event }
        redo()
        return nil
    }
}
