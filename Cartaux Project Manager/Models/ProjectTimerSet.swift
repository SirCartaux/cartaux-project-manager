import Foundation

/// NEU: Ein abgeschlossenes "Set" des Projekt-Timers – eine zusammenhängende
/// Zeitspanne zwischen einem Start- und einem Pause-Klick (siehe
/// `ProjectManager.startTimer`/`.pauseTimer`). Ein GERADE laufendes,
/// noch nicht pausiertes Set wird NICHT hier gespeichert, sondern separat
/// über `Project.timerRunningSince` gehalten (siehe Kommentar dort) – erst
/// beim Pausieren entsteht daraus ein fertiges `ProjectTimerSet`.
///
/// Die "Sets anzeigen"-Funktion (siehe Feature-Plan) erlaubt es, versehentlich
/// gestartete/liegen gelassene Sets nachträglich einzeln wieder zu entfernen,
/// ohne den kompletten Timer zurücksetzen zu müssen.
struct ProjectTimerSet: Identifiable, Codable, Hashable {
    let id: UUID
    var start: Date
    var end: Date

    init(id: UUID = UUID(), start: Date, end: Date) {
        self.id = id
        self.start = start
        self.end = end
    }

    var duration: TimeInterval {
        end.timeIntervalSince(start)
    }
}
