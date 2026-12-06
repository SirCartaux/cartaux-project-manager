import Foundation

/// NEU (Startup-Preload, 2026-09-29): Der Formatierer für das ausgeschriebene
/// Langdatum wird EINMAL gebaut statt bei jedem Aufruf.
///
/// Vorher stand die `DateFormatter`-Erzeugung direkt in `formattedDayHeader`
/// – bei einer Liste mit vielen Tages-Überschriften wurde also pro
/// Überschrift ein Formatter samt Locale-Daten neu aufgebaut, und zwar
/// mitten im ersten Aufbau der Liste (also genau in dem Moment, in dem der
/// Nutzer auf einen Kunden klickt).
///
/// Thread-Sicherheit: `DateFormatter` darf nach dem Konfigurieren von
/// beliebigen Threads aus zum Formatieren benutzt werden (nur gleichzeitiges
/// ÄNDERN wäre unsicher) – der `StartupPreloader` darf ihn deshalb auch aus
/// dem Hintergrund vorwärmen (siehe `StartupPreloader.warmListFormatting`).
private let longDayHeaderFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.dateStyle = .long
    return formatter
}()

// NEU: Gemeinsame Hilfsfunktion für die Kalendertag-Beschriftung von
// Section-Headern. Wird sowohl von `ProjectListView` (Projekte EINES
// Kunden) als auch von `ActiveProjectsView` (kundenübergreifende Liste
// aller aktiven Projekte) genutzt, damit sich beide Ansichten optisch
// nicht auseinanderentwickeln.
func formattedDayHeader(for day: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(day) {
        return "Heute"
    } else if calendar.isDateInYesterday(day) {
        return "Gestern"
    }

    // NEU: Ab hier (3-29 Tage zurück) "Vor X Tagen" statt sofort auf das
    // ausgeschriebene Langdatum zu springen – "Vorgestern" (genau 2 Tage)
    // ist dabei quasi ein Spezialfall von "Vor 2 Tagen" mit eigenem Namen.
    // `daysAgo` wird über die Differenz der beiden Tagesanfänge berechnet
    // (nicht `Date().timeIntervalSince(day) / 86400`), damit z.B. ein
    // Wechsel der Uhrzeit durch Sommer-/Winterzeit keine Off-by-one-Fehler
    // verursacht. Negative Werte (Termin liegt in der Zukunft) fallen
    // bewusst durch zum Langdatum unten, "Vor -3 Tagen" ergäbe keinen Sinn.
    let startOfDay = calendar.startOfDay(for: day)
    let startOfToday = calendar.startOfDay(for: Date())
    if let daysAgo = calendar.dateComponents([.day], from: startOfDay, to: startOfToday).day,
       daysAgo > 0 {
        if daysAgo == 2 {
            return "Vorgestern"
        } else if daysAgo < 30 {
            return "Vor \(daysAgo) Tagen"
        }
    }

    let formatter = longDayHeaderFormatter
    return formatter.string(from: day)
}
