//
//  KeyboardActionController.swift
//  Cartaux Project Manager
//

import Foundation
import SwiftUI
import AppKit

/// Verteilt die Tastenkürzel, die den gerade gemeinten BEREICH brauchen, an
/// den jeweils richtigen.
///
/// ⌘⌫  = löschen MIT Rückfrage
/// ⇧⌘⌫ = löschen OHNE Rückfrage, sofort
/// ↩   = das ausgewählte Objekt umbenennen (inline)
///
/// Ausnahme beim Löschen: Projekt-Assets werden in beiden Fällen sofort
/// gelöscht – so war es dort schon immer, und sie sind jederzeit wieder
/// hinzuzufügen.
///
/// WARUM EIN VERTEILER UND NICHT EIN KÜRZEL PRO BEREICH: Auf dem Bildschirm
/// sind mehrere Bereiche GLEICHZEITIG sichtbar – Kundenliste (Seitenleiste),
/// Projektliste (mittlere Spalte) und der Detailbereich mit den Assets. Läge
/// in jedem dieser Bereiche ein eigener unsichtbarer Knopf mit ⌘⌫, wären bei
/// jedem Tastendruck mehrere davon gleichzeitig „aktiv", und welcher gewinnt,
/// wäre dem Zufall überlassen (SwiftUI löst gleiche Kürzel nicht nach einer
/// dokumentierten Reihenfolge auf). Deshalb gibt es genau EINEN Besitzer des
/// Kürzels (`ContentView`) und dieser Verteiler entscheidet, WEN es trifft.
///
/// NEU (Wunsch 2026-10-02): Dasselbe gilt für die Eingabetaste – auch sie
/// meint „das, was ich gerade angeklickt habe", und auch sie darf nur EINEN
/// treffen. Statt eines zweiten Verteilers mit eigener „wer war zuletzt
/// dran"-Buchführung sitzt sie deshalb hier: Die Frage „welcher Bereich ist
/// gemeint" ist EINE Frage, egal welche Taste sie stellt.
///
/// WER GEWINNT: der zuletzt BENUTZTE Bereich, der auch wirklich etwas zu
/// tun hat. „Benutzt" wird von den Bereichen selbst gemeldet – jeder Klick
/// auf eine Zeile oder Kachel (`noteInteraction(in:)`). Damit trifft man
/// immer genau das, was man gerade angeklickt hat, so wie im Finder. Gibt es
/// noch keine Meldung (z. B. direkt nach dem Start), entscheidet eine feste
/// Reihenfolge vom Speziellsten zum Allgemeinsten.
@MainActor
@Observable
final class KeyboardActionController {

    /// Die Bereiche, in denen es etwas zu löschen oder umzubenennen gibt.
    enum Area: CaseIterable {
        /// Assets im geöffneten Projekt (inkl. Stammasset-Auswahl).
        case detail
        /// Dateien im Medien-Raster der Bibliothek.
        case media
        /// Musik/Soundeffekte in der Bibliothek.
        ///
        /// NEU (2026-10-02): eigener Bereich, obwohl er in derselben Spalte
        /// wie das Medien-Raster liegt. Grund: Es sind zwei VERSCHIEDENE
        /// Tabs mit zwei verschiedenen Auswahlen – nur einer davon ist
        /// überhaupt sichtbar und meldet sich an (siehe
        /// `SoundLibraryView.syncDeleteTarget`). Ohne eigenen Bereich würde
        /// der Letzte, der sich meldet, auch nach dem Tab-Wechsel noch für
        /// den anderen antworten.
        case soundLibrary
        /// Der ausgewählte Eintrag der Projektliste (Projekt / Rechnung /
        /// Geldeintragung).
        case list
        /// Der ausgewählte Kunde in der Seitenleiste.
        case sidebar
    }

    /// Was ein Bereich zum Löschen und zum Umbenennen beisteuert.
    private struct Contributor {
        /// Kennung der Anmeldung – nur nötig, wenn sich MEHRERE Ansichten
        /// unter demselben Bereich anmelden (Musik- und Soundeffekt-Tab,
        /// siehe `SoundLibraryView.deleteRegistrationID`).
        let id: UUID?
        /// Wie viele Objekte gerade ausgewählt sind (0 = nichts zu löschen).
        let count: Int
        /// Führt das Löschen aus. `withConfirmation == true` bedeutet ⌘⌫
        /// (also: Rückfrage zeigen), `false` bedeutet ⇧⌘⌫ (sofort löschen).
        ///
        /// Wichtig: Die Rückfrage selbst bleibt im jeweiligen Bereich – der
        /// Verteiler kennt keine Dialoge. Er sagt nur „lösche jetzt, mit oder
        /// ohne Rückfrage".
        let perform: (Bool) -> Void
        /// NEU (Wunsch 2026-10-02): Startet das Umbenennen des ausgewählten
        /// Objekts (Eingabetaste). `nil` heißt: Hier gibt es nichts inline
        /// umzubenennen – dann lässt der Verteiler die Taste durch, statt sie
        /// wirkungslos zu schlucken.
        let rename: (() -> Void)?
        /// NEU (Wunsch 2026-10-06): Kopiert die Auswahl (⌘C). `nil` heißt:
        /// Dieser Bereich kennt kein Kopieren – dann bleibt das Kürzel
        /// unangetastet (und z. B. „Neuer Kunde“ in `ContentView` greift).
        let copy: (() -> Void)?
        /// NEU (Wunsch 2026-10-06): Fügt ein (⌘V), `moving == true` bei ⌥⌘V.
        /// `nil` heißt: Hier wird nichts eingefügt.
        let paste: ((Bool) -> Void)?
    }

    private var contributors: [Area: Contributor] = [:]
    /// Zuletzt benutzter Bereich – siehe Typ-Kommentar.
    private var lastUsed: Area?

    /// Reihenfolge, solange noch nichts benutzt wurde.
    private static let fallbackOrder: [Area] = [.detail, .media, .soundLibrary, .list, .sidebar]

    /// Ein Bereich meldet (bzw. aktualisiert), was er zu löschen hätte.
    /// Wird von jedem Bereich in `onAppear` und bei jeder Änderung seiner
    /// Auswahl gerufen.
    ///
    /// `id` ist nur für Bereiche nötig, die von mehreren Ansichten belegt
    /// werden (siehe `remove`).
    ///
    /// ⚠️ `rename` STEHT VOR `perform` (obwohl es neuer ist): Nur so lässt sich
    /// das Löschen weiterhin als abschließende Closure schreiben, während das
    /// Umbenennen vorneweg benannt wird – genau die Form, in der die fünf
    /// Bereiche ihre Anmeldung hinschreiben. `rename` hat einen Vorgabewert,
    /// damit Bereiche ohne Inline-Umbenennen ihn einfach weglassen können.
    func update(
        _ area: Area,
        id: UUID? = nil,
        count: Int,
        rename: (() -> Void)? = nil,
        copy: (() -> Void)? = nil,
        paste: ((Bool) -> Void)? = nil,
        perform: @escaping (Bool) -> Void
    ) {
        contributors[area] = Contributor(
            id: id,
            count: count,
            perform: perform,
            rename: rename,
            copy: copy,
            paste: paste
        )
    }

    /// Ein Bereich verlässt den Bildschirm und darf nicht mehr getroffen
    /// werden (z. B. Wechsel in die Bibliothek oder in ein anderes Projekt).
    ///
    /// ⚠️ MIT `id` WIRD NUR DIE EIGENE ANMELDUNG ENTFERNT. Das ist für die
    /// beiden Sound-Tabs nötig: Beim Umschalten kann die neue Ansicht ihre
    /// Anmeldung schon gesetzt haben, während die alte gerade verschwindet –
    /// ein bedingungsloses Abmelden würde dann die frische Anmeldung löschen
    /// und ⌘⌫ wäre im neuen Tab wirkungslos.
    func remove(_ area: Area, id: UUID? = nil) {
        if let id, contributors[area]?.id != id { return }
        contributors[area] = nil
        if lastUsed == area { lastUsed = nil }
    }

    /// Meldet, dass in diesem Bereich gerade gearbeitet wurde (Klick auf eine
    /// Zeile/eine Kachel). Das entscheidet, wen ⌘⌫ UND ↩ treffen.
    func noteInteraction(in area: Area) {
        lastUsed = area
    }

    /// Der Bereich, den das Kürzel gerade treffen würde.
    private var target: Contributor? {
        if let lastUsed, let contributor = contributors[lastUsed], contributor.count > 0 {
            return contributor
        }
        for area in Self.fallbackOrder {
            if let contributor = contributors[area], contributor.count > 0 {
                return contributor
            }
        }
        return nil
    }

    /// Kann gerade überhaupt etwas gelöscht werden? Steuert das `disabled`
    /// der unsichtbaren Knöpfe: Ein deaktivierter Knopf löst das Kürzel gar
    /// nicht erst aus (statt es zu schlucken).
    var canDelete: Bool { target != nil }

    /// Kann gerade etwas umbenannt werden (siehe `rename` im `Contributor`)?
    var canRename: Bool { target?.rename != nil }

    /// Kann gerade kopiert bzw. eingefügt werden? Steuert (analog zu
    /// `canDelete`) die Anmeldung im Detailbereich – siehe
    /// `ProjectDetailView.syncDeleteTarget`.
    var canCopy: Bool { targetForCopyOrPaste { $0.copy != nil } != nil }
    var canPaste: Bool { targetForCopyOrPaste { $0.paste != nil } != nil }

    /// Der Bereich, den ein KOPIER-/EINFÜGE-Kürzel treffen würde.
    ///
    /// ⚠️ EIGENE AUFLÖSUNG STATT `target`: Dort zählt „hat etwas ausgewählt“
    /// (`count > 0`). Fürs Kopieren ist die richtige Frage aber „hat dieser
    /// Bereich überhaupt ein Kopieren/Einfügen anzubieten“ – ein Bereich kann
    /// etwas ausgewählt haben und trotzdem kein Kopieren kennen (das
    /// Medien-Raster). Ohne diese Unterscheidung würde ⌘C dort wirkungslos
    /// geschluckt, statt an das vorhandene „Neuer Kunde“ weiterzureichen.
    private func targetForCopyOrPaste(_ wants: (Contributor) -> Bool) -> Contributor? {
        if let lastUsed, let contributor = contributors[lastUsed], wants(contributor) {
            return contributor
        }
        for area in Self.fallbackOrder {
            if let contributor = contributors[area], wants(contributor) {
                return contributor
            }
        }
        return nil
    }

    /// Führt den Löschbefehl aus. Siehe `Contributor.perform`.
    func delete(withConfirmation: Bool) {
        target?.perform(withConfirmation)
    }

    /// Führt das Umbenennen aus (Eingabetaste). Siehe `Contributor.rename`.
    func renameSelected() {
        target?.rename?()
    }

    // MARK: - Eingabetaste (↩)
    /// Der Beobachter für die Eingabetaste – läuft für die LEBENSDAUER der App.
    private var returnKeyMonitor: Any?

    /// NEU (Wunsch 2026-10-02): Die Eingabetaste startet das Umbenennen des
    /// ausgewählten Objekts – wie im Finder. Einmal aufrufen (siehe
    /// `ContentView.onAppear`).
    ///
    /// ⚠️ ALS `NSEvent`-MONITOR UND NICHT ALS UNSICHTBARER KNOPF (wie die
    /// Lösch-Kürzel oben): Ein Tastenkuerzel auf einem Knopf wird VOR dem
    /// Ersthelfer ausgewertet – eine Eingabetaste dort würde damit auch das
    /// BESTÄTIGEN in Textfeldern abfangen (Suchfeld, das Umbenennen-Feld selbst,
    /// Blätter wie „Neuer Kunde"). Der Monitor kann im Augenblick des
    /// Tastendrucks nachsehen, wer gerade tippt, und die Taste in allen anderen
    /// Fällen unverändert durchlassen.
    func installReturnKeyMonitor() {
        guard returnKeyMonitor == nil else { return }
        returnKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Lokale Tastaturereignisse kommen auf dem Haupt-Thread an. Die
            // Prüfung macht das für den Compiler sichtbar UND würde eine
            // Verletzung sofort melden, statt sie zu verschleiern; `nil` heißt
            // „Ereignis ist verbraucht", `event` heißt „unverändert weitergeben".
            MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleReturnKey(event)
            } ? nil : event
        }
    }

    /// Behandelt die Eingabetaste. `true` = verbraucht (Umbenennen gestartet).
    private func handleReturnKey(_ event: NSEvent) -> Bool {
        // Nur die reine Eingabetaste: Mit Zusatztasten hat sie andere Aufgaben
        // (⌘↩, ⇧↩ …). Die Eingabetaste des Nummernblocks (76) soll sich genauso
        // verhalten wie die normale (36).
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }

        // ⚠️ NICHT, WÄHREND GETIPPT WIRD: Ein Textfeld hat Vorrang – das
        // Suchfeld („nicht während der Suche" war die ausdrückliche Bedingung),
        // das Umbenennen-Feld selbst (die Eingabetaste soll dort BESTÄTIGEN und
        // nicht das Umbenennen neu starten) und jedes Eingabefeld in einem Blatt.
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        // Und nicht, solange ein Blatt oder ein Dialog davor liegt: Dort gehört
        // die Eingabetaste dem Standard-Knopf („Speichern", „OK").
        if NSApp.keyWindow?.attachedSheet != nil || NSApp.modalWindow != nil { return false }

        // Nichts zu umbenennen (z. B. eine Rechnung in der Liste, ein Blatt im
        // Medien-Tab): Taste durchlassen – sie wirkungslos zu schlucken würde
        // nur andere Kürzel kaputt machen.
        guard canRename else { return false }

        renameSelected()
        return true
    }

    // MARK: - Kopieren/Einfügen (⌘C / ⌘V / ⌥⌘V)

    /// Der Beobachter für die Kopier-/Einfüge-Kürzel – läuft für die
    /// LEBENSDAUER der App (siehe `ContentView.onAppear`).
    private var copyPasteMonitor: Any?

    /// NEU (Wunsch 2026-10-06): ⌘C / ⌘V / ⌥⌘V nach den Finder-Regeln.
    ///
    /// ⚠️ ALS `NSEvent`-MONITOR, NICHT ALS UNSICHTBARER KNOPF – und zwar aus
    /// einem gemeldeten Grund: ⌘C gab es in diesem Programm schon („Neuer
    /// Kunde“ in `ContentView`). Ein zweiter Knopf mit demselben Kürzel im
    /// Detailbereich war ein Wettrennen: Beim ERSTEN ⌘C nach dem Markieren eines
    /// Assets öffnete sich der Kunden-Dialog, weil der Detailknopf in diesem
    /// Augenblick noch als „deaktiviert“ geführt wurde und deshalb gar nicht
    /// erst antrat (gemeldet 2026-10-06). Der Monitor entscheidet dagegen IM
    /// MOMENT DES DRUCKENS, wer gemeint ist, und lässt das Ereignis in allen
    /// anderen Fällen unverändert weiterlaufen – dann greift das vorhandene
    /// „Neuer Kunde“ wie bisher, ohne Wettrennen.
    func installCopyPasteMonitor() {
        guard copyPasteMonitor == nil else { return }
        copyPasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleCopyPasteKey(event)
            } ? nil : event
        }
    }

    /// `true` = verbraucht (kopiert/eingefügt), `false` = unverändert
    /// weitergeben (z. B. an „Neuer Kunde“).
    private func handleCopyPasteKey(_ event: NSEvent) -> Bool {
        // „c“ = 8, „v“ = 9 (ANSI-Tastencodes).
        let isCopyKey = event.keyCode == 8
        let isPasteKey = event.keyCode == 9
        guard isCopyKey || isPasteKey else { return false }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isMovingPaste = flags == [.command, .option]
        guard isPasteKey ? (flags == [.command] || isMovingPaste) : (flags == [.command]) else { return false }

        // ⚠️ NICHT, WÄHREND GETIPPT WIRD: In einem Textfeld gehören ⌘C/⌘V dem
        // Text (Zeichen kopieren/einfügen) – nicht den Assets. Gleiche Regel
        // wie bei der Eingabetaste oben (siehe `handleReturnKey`).
        //
        // NEU (Dokumenten-Viewer): Dasselbe gilt, wenn der Ersthelfer in
        // einem Viewer liegt (z.B. PDFView mit ausgewähltem Text). ⌘C muss
        // dort den Text kopieren, nicht die Asset-Auswahl dahinter.
        if DocumentViewerInputRouter.shared.viewerIsFirstResponder(in: NSApp.keyWindow) { return false }
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        if NSApp.keyWindow?.attachedSheet != nil || NSApp.modalWindow != nil { return false }

        return isPasteKey ? pasteSelection(moving: isMovingPaste) : copySelection()
    }

    /// Führt das Kopieren aus. `false` = kein Bereich wollte es – dann bleibt
    /// das Kürzel für den vorhandenen „Neuer Kunde“-Befehl übrig.
    @discardableResult
    func copySelection() -> Bool {
        guard let contributor = targetForCopyOrPaste({ $0.copy != nil }),
              let copy = contributor.copy else { return false }
        copy()
        return true
    }

    /// Führt das Einfügen aus (siehe `copySelection`).
    @discardableResult
    func pasteSelection(moving: Bool) -> Bool {
        guard let contributor = targetForCopyOrPaste({ $0.paste != nil }),
              let paste = contributor.paste else { return false }
        paste(moving)
        return true
    }
}
