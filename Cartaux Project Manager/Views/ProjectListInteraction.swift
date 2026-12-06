import Foundation
import AppKit

/// Nicht beobachtbarer Aktions-Controller der Projektliste.
///
/// Zwei Aufgaben:
/// 1. Er hält die Doppelklick-Erkennung (`ClickSequenceDetector`) WEITERHIN
///    ZENTRAL. Das ist Absicht: Zwei schnelle Klicks auf VERSCHIEDENE Zeilen
///    sind kein Doppelklick, und genau diese Entscheidung braucht den
///    gemeinsamen Zustand aller Zeilen. Wanderte der Detektor in die
///    einzelnen Zeilen, würde jeder Zeilenwechsel die Erkennung
///    zurücksetzen.
/// 2. Er ist ein Referenztyp ohne `@Observable`. Ein Klick aktualisiert
///    damit KEIN beobachtetes Property der Liste; den sichtbaren Puls
///    besitzt jede Zeile selbst (`@State` in `ProjectCardRow`).
@MainActor
final class ProjectListInteractionController {

    private var clicks = ClickSequenceDetector()

    /// Nimmt einen Zeilenklick entgegen. Der Rückgabewert entscheidet, ob
    /// die Zeile ihren eigenen Puls erhöht – die Liste liest ihn nie.
    func registerClick(target: UUID) -> ClickSequenceDetector.Outcome {
        clicks.register(target: target)
    }
}
