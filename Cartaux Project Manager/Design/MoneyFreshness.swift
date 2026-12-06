import Foundation

/// NEU (Farb-Abstufung der Geldwerte): Bestimmt, wie kräftig die Farbe eines
/// Geldwerts noch ist.
///
/// DIE REGEL: Bezugspunkt ist der HEUTIGE Tag. Ein Geldwert von heute behält
/// die volle Farbe. Je weiter er zurückliegt, desto grauer wird er – und
/// alles, was ein Jahr oder älter ist, ist vollständig grau.
///
/// WARUM ÜBERHAUPT: In der Projektliste stehen Rechnungen und Beträge ohne
/// Rechnung in einer gemeinsamen Zeitleiste. Vorher war jede Zeile gleich
/// kräftig eingefärbt – bei vielen Einträgen war auf einen Blick nicht zu
/// erkennen, was aktuell ist und was längst abgeschlossen. Das Ausblenden der
/// Farbe macht den zeitlichen Verlauf sichtbar, ohne dass man die Daten lesen
/// muss: die frischen Vorgänge leuchten, die alten treten zurück.
///
/// GEÄNDERT: Vorher war der Bezugspunkt die NEUESTE Rechnung des Kunden –
/// der Verlauf verschob sich damit mit jedem neuen Beleg, und bei einem Kunden
/// ohne aktuelle Rechnung blieb alles grau, obwohl heute etwas eingetragen
/// wurde. Der heutige Tag ist der einzige Bezugspunkt, der für alle Kunden
/// gleich ist und sich nicht durch einen einzelnen Beleg verschiebt.
///
/// WARUM NUR DIE SÄTTIGUNG VERÄNDERT WIRD (und nicht die Helligkeit oder die
/// Deckkraft): Die Beträge müssen in jeder Stufe gleich gut lesbar bleiben –
/// es sind Zahlen, die man vergleicht. Ein Ausgrauen über die Sättigung
/// erhält dabei die Helligkeit der Ausgangsfarbe (Blau und Grün werden zu
/// unterschiedlich hellen Grautönen), sodass die Buchhaltungszeile bis zuletzt
/// klar lesbar bleibt und nicht zu einem blassen Fleck wird.
enum MoneyFreshness {

    /// Nach dieser Zeitspanne ist ein Geldwert vollständig grau.
    ///
    /// Bewusst in Sekunden gerechnet und nicht als „ein Kalenderjahr": Bei
    /// einer Kalenderrechnung würde die Grenze je nach Schaltjahr um einen
    /// Tag springen, und der Verlauf soll gleichmäßig sein.
    private static let fadeDuration: TimeInterval = 365.25 * 24 * 60 * 60

    /// Der Farbanteil eines Geldwerts vom übergebenen Datum.
    ///
    /// `1` = volle Farbe (heute oder jünger), `0` = vollständig grau (ein Jahr
    /// oder älter). Dazwischen linear.
    ///
    /// `referenceDate` ist als Parameter geführt und nicht als `Date()` im
    /// Rumpf, damit die Regel prüfbar bleibt und ein Aufrufer sie mit einem
    /// festen Datum nachrechnen kann. Im Betrieb wird der Standardwert benutzt.
    ///
    /// Gerechnet wird ab TAGESBEGINN: Ohne diese Normalisierung würde sich der
    /// Wert im Laufe eines Tages minimal verschieben – sichtbar wäre das
    /// nicht, aber es wäre unnötige Unruhe in einer Anzeige, die sich
    /// ausschließlich nach dem Datum richten soll.
    static func factor(for date: Date, referenceDate: Date = Date()) -> Double {
        let today = Calendar.current.startOfDay(for: referenceDate)

        // Negatives Alter = der Wert liegt in der Zukunft (z. B. eine
        // vordatierte Rechnung) oder ist von heute. Er ist damit der
        // aktuellste Fall und behält die volle Farbe.
        let age = today.timeIntervalSince(date)
        guard age > 0 else { return 1 }

        let progress = min(age / fadeDuration, 1)
        return 1 - progress
    }
}
