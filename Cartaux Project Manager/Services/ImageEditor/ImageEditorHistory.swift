//
//  ImageEditorHistory.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Rücknahme und Wiederholung im Editor.
//
//  ⚠️ WARUM MOMENTAUFNAHMEN UND NICHT EINZELNE SCHRITTE:
//  Der Editor hat vier sehr unterschiedliche Arten von Änderungen: Verschieben
//  einer Ebene, Tippen in einem Textfeld, Malen in einer Maske, Zuschneiden.
//  Für jede eine eigene Rücknahme-Rechnung zu schreiben, wäre vier Mal
//  dieselbe Arbeit – und beim Malen in der Maske (tausende Pinselstriche)
//  praktisch nicht sauber hinzubekommen.
//
//  Das Dokument ist ein reiner Werttyp (siehe `ImageEditorDocument`), und
//  Swift kopiert ihn beim Verändern nur so weit wie nötig. Eine
//  Momentaufnahme ist damit billig, und die Rücknahme funktioniert für ALLE
//  Änderungsarten automatisch gleich.
//
//  Die Ebenenbilder (eingebettete Bilder, Masken) werden dabei NICHT
//  vervielfacht: Beide Fassungen teilen sich denselben Speicher, solange
//  keiner ihn verändert.
//

import Foundation
import Observation

@Observable
@MainActor
final class ImageEditorHistory {

    /// Ein Schritt: der Name der Aktion (für den Hinweis „Rückgängig: Text
    /// ändern") und der Zustand VOR der Aktion.
    private struct Step {
        let name: String
        let document: ImageEditorDocument
    }

    private var past: [Step] = []
    private var future: [Step] = []
    /// Der zuletzt bestätigte Zustand. Die Rücknahme vergleicht damit, um
    /// „nichts hat sich geändert" zu erkennen.
    private var present: ImageEditorDocument?

    /// Obergrenze des Stapels. 60 Schritte reichen erfahrungsgemäß weit und
    /// kosten bei einem 1080p-Dokument nur wenige Megabyte – bei sehr großen
    /// Bildern mit eingebetteten Daten (eingebettete Bilder teilen sich
    /// allerdings den Speicher) bleibt der Verbrauch dadurch überschaubar.
    private let limit = 60

    // MARK: - Zustand für die Oberfläche

    func hasChanges(_ document: ImageEditorDocument) -> Bool {
        present.map { $0 != document } ?? false
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Name der Aktion, die ⌘Z zurücknehmen würde – für Beschriftung und
    /// Hinweistext.
    var undoTitle: String? { past.last?.name }
    var redoTitle: String? { future.last?.name }

    var depth: Int { past.count }

    // MARK: - Aufzeichnen

    /// Legt den Anfangszustand fest, ohne einen Schritt zu erzeugen. Wird
    /// einmal beim Öffnen des Fensters aufgerufen.
    func reset(to document: ImageEditorDocument) {
        past.removeAll()
        future.removeAll()
        present = document
    }

    /// Bestätigt eine abgeschlossene Änderung.
    ///
    /// ⚠️ Aufrufen erst AM ENDE einer Handlung, nicht währenddessen: Beim
    /// Ziehen einer Ebene soll der ganze Zug EIN Rücknahmeschritt sein und
    /// nicht 200 einzelne. Die Ansichten rufen die Funktion deshalb beim
    /// Loslassen auf, nicht bei jeder Mausbewegung.
    func commit(_ document: ImageEditorDocument, name: String) {
        guard let present else {
            reset(to: document)
            return
        }
        guard document != present else { return }

        past.append(Step(name: name, document: present))
        if past.count > limit {
            past.removeFirst(past.count - limit)
        }
        future.removeAll()
        self.present = document
    }

    /// Änderungen, die NICHT in der Rücknahme erscheinen sollen (z. B. das
    /// Umschalten der Sichtbarkeit einer Hilfslinie). Nur für den Fall, dass
    /// eine Ansicht den Zustand außerhalb einer Handlung anfassen muss.
    func syncWithoutRecording(_ document: ImageEditorDocument) {
        present = document
    }

    // MARK: - Rücknahme / Wiederholung

    /// Gibt das Dokument zurück, das wieder hergestellt werden soll – oder
    /// `nil`, wenn es nichts zurückzunehmen gibt.
    func undo() -> ImageEditorDocument? {
        guard let step = past.popLast(), let present else { return nil }
        future.append(Step(name: step.name, document: present))
        self.present = step.document
        return step.document
    }

    func redo() -> ImageEditorDocument? {
        guard let step = future.popLast(), let present else { return nil }
        past.append(Step(name: step.name, document: present))
        self.present = step.document
        return step.document
    }

    /// Der Name der Aktion, die zur letzten Änderung geführt hat – wird nach
    /// einer Rücknahme als Hinweis angezeigt.
    func nameOfLastStep() -> String? {
        future.last?.name
    }
}
