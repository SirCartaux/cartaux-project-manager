//
//  ClickSequenceDetector.swift
//  Cartaux Project Manager
//
//  ERKENNT DEN ZWEITEN KLICK EINES DOPPELKLICKS – und verwirft die zweite
//  Zustellung EIN und DESSELBEN Klicks.
//
//  ⚠️ WARUM ES DIESEN TYP GIBT (gemeldeter Fehler vom 2026-10-03)
//
//  In der Projektliste hat nach dem ersten Benutzen des Doppelklicks ein
//  EINFACHER Klick den kompletten Arbeitsablauf gestartet (Premiere öffnen,
//  Timer starten, Automatik einschalten, beide Wächter aktivieren). Die bis
//  dahin verwendete eigene Zeitmessung konnte das grundsätzlich nicht
//  verhindern – sie vergleicht nur zwei ZEITPUNKTE:
//
//      let isDoubleClick = now.timeIntervalSince(letzterKlick) < NSEvent.doubleClickInterval
//
//  Kommt derselbe physische Klick zweimal als Rückruf an (SwiftUI baut die
//  Zeile während der Behandlung neu auf, und die Zeile hat daneben eine
//  Zieh-Geste), dann liegen diese beiden Ankünfte Bruchteile einer
//  Millisekunde auseinander. Für die Zeitmessung sieht das exakt aus wie ein
//  Doppelklick – und schon startet ein EINZELNER Klick den ganzen Ablauf.
//  Zwei gemessene Fakten stützen das:
//    * `NSEvent.doubleClickInterval` ist auf diesem Rechner **0,5 s**
//      (nachgemessen, `/tmp/dcprobe`) – ein Mensch kann darin nicht zweimal
//      „aus Versehen" klicken, ohne dass es ein Doppelklick IST.
//    * Der Zähler 1 im Ereignis (siehe unten) beweist, dass es EIN Klick war.
//
//  Deshalb fragt dieser Typ zusätzlich APPLE. `NSEvent.clickCount` ist der
//  Zähler, den AppKit für Doppelklicks SELBST führt – das ist genau die
//  Definition des Systems, es gibt keine genauere Auskunft:
//
//    * Zähler 1   → das ist der ERSTE Klick. Punkt. Hier kann nichts mehr
//                   „zweiter Klick" werden – auch nicht, wenn derselbe
//                   Rückruf ein zweites Mal ankommt. **Das ist die Zeile, die
//                   den gemeldeten Fehler unmöglich macht.**
//    * Zähler 2   → AppKit hat den Doppelklick gezählt ⇒ zweiter Klick.
//    * Zähler ≥ 3 → dritter, vierter … Klick derselben Klick-Kette (AppKits
//                   Zähler läuft weiter, solange schnell geklickt wird):
//                   NICHTS tun. Sonst würde ein ungeduldiges Doppel-Doppel-
//                   klick das Premiere-Projekt zweimal öffnen – und ein
//                   weiterer Klick, der die Auswahl wieder umschaltet, würde
//                   die gerade geöffnete Detailansicht gleich wieder
//                   schließen.
//    * keine Auskunft (`currentEvent` ist gerade kein Maus-Loslassen, z. B.
//                   bei Tastatur-Ereignissen) → wie bisher die Zeitmessung,
//                   zusätzlich abgesichert gegen zwei Ankünfte desselben
//                   Klicks (Mindestabstand unten).
//
//  ⚠️ WARUM NICHT `.onTapGesture(count: 2)` DANEBEN: Zwei Gesten auf derselben
//  Fläche löst SwiftUI nicht zuverlässig nacheinander auf – die Einfach-Variante
//  muss auf die Doppelklickzeit WARTEN, bevor sie sich entscheidet („eine halbe
//  Sekunde Verzögerung bis der blaue Rahmen erscheint", siehe
//  `MediaFileTileView.handleClick`). Es bleibt deshalb bei einer einzigen
//  Geste und einer eigenen Entscheidung.
//

import AppKit
import Foundation

/// Entscheidet für einen Klick-Rückruf, ob er der zweite Klick eines
/// Doppelklicks war – oder nur eine Wiederholung desselben Klicks.
///
/// Verwendung (als `@State` in einer View, EINMAL pro Klick-Fläche):
///
/// ```swift
/// switch clicks.register(target: project.id) {
/// case .ignored:     return                       // nichts tun
/// case .singleClick: auswaehlen()                 // normaler Klick
/// case .secondClick: auswaehlen(); arbeitsablauf() // Doppelklick
/// }
/// ```
struct ClickSequenceDetector {

    /// Was dieser Rückruf bedeutet.
    enum Outcome: Equatable {
        /// Erster Klick (oder ein Klick auf ein anderes Ziel): normale
        /// Einzelklick-Behandlung.
        case singleClick
        /// Zweiter Klick innerhalb der System-Doppelklickzeit.
        case secondClick
        /// DERSELBE Klick, ein zweites Mal zugestellt.
        ///
        /// ⚠️ In diesem Fall darf der Aufrufer GAR NICHTS tun – nicht die
        /// Auswahl umschalten (sonst würde ein Klick auswählen UND gleich
        /// wieder abwählen) und keinen Ablauf starten.
        case ignored
    }

    /// Kürzester Abstand, den zwei ECHTE Klicks überhaupt haben können.
    ///
    /// 60 ms ist eine Untergrenze mit sehr viel Luft: Die System-
    /// Doppelklickzeit beträgt hier 0,5 s, und für zwei getrennte Klicks
    /// braucht ein Mensch mindestens etwa 100 ms. Alles, was schneller kommt,
    /// ist keine zweite Maustaste, sondern dieselbe, zweimal zugestellt.
    static let minimumGapBetweenRealClicks: TimeInterval = 0.06

    /// Ziel des letzten Klicks (in der Projektliste die Projekt-ID). Zwei
    /// Klicks auf VERSCHIEDENE Ziele sind nie ein Doppelklick – auch wenn sie
    /// schnell hintereinander kommen.
    private var lastTarget: AnyHashable?
    /// Zeitpunkt des letzten gezählten Klicks. `nil` direkt nach einem
    /// Doppelklick: dann fängt die Zählung wieder von vorn an, sonst würde ein
    /// beliebig späterer Einzelklick noch als „zweiter" durchgehen.
    private var lastClickDate: Date?
    /// Zeitstempel des zuletzt behandelten Maus-Ereignisses. Ein und dasselbe
    /// Ereignis trägt immer denselben Zeitstempel – damit lässt sich eine
    /// zweite Zustellung eindeutig erkennen (zwei getrennte Klicks haben
    /// niemals denselben).
    private var lastEventTimestamp: TimeInterval?

    /// Das Ereignis, das die App gerade verarbeitet.
    ///
    /// ⚠️ NICHT `NSApp.currentEvent` schreiben: `NSApp` ist in Swift ein
    /// „implicitly unwrapped optional", und der direkte Zugriff stürzt ab,
    /// wenn es gar keine Anwendung gibt (gemessen: „trace trap" in einem
    /// Testprogramm außerhalb der App, `/tmp/iso/clickprobe`). Über die
    /// Optionale-Schreibweise passiert das nicht – in der App ist das Ergebnis
    /// dasselbe.
    static var currentEvent: NSEvent? { (NSApp as NSApplication?)?.currentEvent }

    /// Nimmt einen Klick entgegen und sagt, was er bedeutet.
    ///
    /// - Parameters:
    ///   - target: Das angeklickte Objekt (Projekt-ID, Dateiname …).
    ///   - event: Das Ereignis, zu dem der Rückruf gehört. Vorgabe ist das
    ///     gerade verarbeitete Ereignis der App – das ist bei einem Klick das
    ///     Maus-Loslassen, und nur daraus ist `clickCount` zu gebrauchen.
    ///   - now: Zeitpunkt des Rückrufs (für Tests überschreibbar).
    mutating func register(target: AnyHashable,
                           event: NSEvent? = ClickSequenceDetector.currentEvent,
                           now: Date = Date()) -> Outcome {
        // Nur ein Maus-LOSLASSEN sagt etwas über den Klick aus. Alles andere
        // (Tastatur o. Ä. als `currentEvent`) wird wie „keine Auskunft"
        // behandelt, dann entscheidet die Zeitmessung.
        let isMouseUp = event?.type == .leftMouseUp
        let clickCount = isMouseUp ? (event?.clickCount ?? 0) : 0
        let timestamp = isMouseUp ? event?.timestamp : nil

        // (1) Dasselbe Ereignis, ein zweites Mal zugestellt: keine Ausnahme.
        if let timestamp, timestamp == lastEventTimestamp {
            return .ignored
        }

        let isSameTarget = lastTarget == target
        let gap = lastClickDate.map { now.timeIntervalSince($0) }

        // (2) Das Ziel ist dasselbe und der Abstand unmöglich klein (aber ein
        //     anderer Zeitstempel – also eine zweite Zustellung): ebenfalls
        //     verwerfen. Fängt genau den Fall ab, in dem die Ereignis-Auskunft
        //     fehlt.
        if isSameTarget, let gap, gap < Self.minimumGapBetweenRealClicks {
            return .ignored
        }

        var outcome = Outcome.singleClick
        if clickCount == 2 {
            // AppKits eigene Zählung: Das IST der zweite Klick eines
            // Doppelklicks.
            outcome = .secondClick
        } else if clickCount >= 3 {
            // Dritter, vierter … Klick derselben Klick-Kette: nichts tun
            // (siehe Kopf dieser Datei).
            return .ignored
        } else if clickCount == 0, isSameTarget, let gap, gap < NSEvent.doubleClickInterval {
            // Keine Auskunft von AppKit → eigene Zeitmessung (wie bisher).
            outcome = .secondClick
        }

        // ⚠️ Ein Rückruf mit Zähler 1 landet hier bewusst NIE in
        // `secondClick`, egal wie kurz der Abstand ist.
        lastEventTimestamp = timestamp
        lastTarget = target
        lastClickDate = (outcome == .secondClick) ? nil : now

        return outcome
    }
}
