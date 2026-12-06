//
//  PendingExportTracker.swift
//  Cartaux Project Manager
//


import Foundation

/// NEU (Teil 2 – Ladebalken/Platzhalter während ein Export reinläuft):
/// Beobachtet eine Menge von Datei-URLs per simplem Größen-Polling und
/// entscheidet daraus, ob eine Datei noch geschrieben wird oder fertig
/// ist. Das Dateisystem selbst kennt den echten Fortschritt eines fremden
/// Programms nicht (kein "43%") – der einzige verlässliche Anhaltspunkt
/// ist: "wächst die Datei noch, oder ist sie eine Weile stabil
/// geblieben?" (derselbe Trick, den z.B. auch Downloadmanager ohne
/// Server-Fortschrittswert verwenden).
///
/// Bewusst EIN gemeinsamer, wiederverwendeter Timer für alle aktuell
/// beobachteten Dateien (statt eines Timers pro Datei) – einfacher zu
/// verwalten und unproblematisch, da ein einzelner `fileSize`-Aufruf je Datei
/// und Durchlauf praktisch nichts kostet.
///
/// GEÄNDERT (Wunsch 2026-10-06): Poll-Abstand 1,0 → 0,25 s, und „fertig" heißt
/// jetzt „mindestens `stableSeconds` unverändert" statt „2 gleiche Messungen
/// in Folge" – siehe `TrackedFile.stableSince`. Das ist derselbe
/// Sicherheitsabstand bei deutlich kürzerer Reaktionszeit.
///
/// Kennt weder `ProjectManager` noch `ProjectAsset` – reine
/// Dateisystem-Beobachtung, analog zu `ProjectFolderWatcher`. Braucht
/// KEINEN eigenen Security-Scope: Die beobachteten URLs liegen immer
/// innerhalb des Overall Folders, dessen Scope `ProjectFolderWatcher`
/// bereits für die komplette Laufzeit der Beobachtung offen hält (siehe
/// dort) – dieselbe Zugriffs-Session gilt für beliebige Kind-Pfade mit.
final class PendingExportTracker {

    private struct TrackedFile {
        var lastSizeBytes: Int64
        /// Seit wann die Größe unverändert ist.
        ///
        /// ⚠️ GEÄNDERT (Wunsch 2026-10-06): Vorher wurden „Anzahl gleicher
        /// Messungen in Folge" gezählt. Das koppelte die Erkennung an das
        /// Poll-Raster: Bei 1 s Abstand bedeutete „2 gleiche Messungen" eine
        /// bis zwei Sekunden Stillstand – und ein SCHNELLERES Nachsehen hätte
        /// die Datei fälschlich als fertig erklärt (zwei Messungen 200 ms
        /// auseinander sind kein Beweis). Mit einem ZEITPUNKT ist das Raster
        /// frei wählbar: Es gilt immer „mindestens `stableSeconds` unverändert".
        var stableSince: Date
    }

    /// Aufgerufen bei jeder (auch unveränderten) Größenmessung einer
    /// gerade beobachteten Datei. IMMER auf dem Main Thread.
    var onProgressUpdate: ((_ url: URL, _ sizeBytes: Int64) -> Void)?
    /// Aufgerufen, sobald die Dateigröße über mehrere Checks in Folge
    /// stabil geblieben ist -> gilt als fertig geschrieben. IMMER auf dem
    /// Main Thread.
    var onFinalized: ((_ url: URL) -> Void)?
    /// Aufgerufen, wenn die beobachtete Datei zwischenzeitlich
    /// verschwunden ist (Export abgebrochen, Datei verschoben/gelöscht)
    /// -> Platzhalter ersatzlos verwerfen. IMMER auf dem Main Thread.
    var onCancelled: ((_ url: URL) -> Void)?

    /// Wie lange die Dateigröße unverändert bleiben muss, damit die Datei als
    /// fertig geschrieben gilt.
    ///
    /// 1 Sekunde ist derselbe Wert, den die frühere Regel ergab („2 Checks à
    /// 1 s Poll-Abstand") – der Sicherheitsabstand ist also unverändert, nur
    /// die Reaktionszeit ist kürzer: Mit 0,25 s Poll-Abstand liegt die Datei
    /// nach etwa 1,0–1,25 Sekunden Stillstand in der Hand statt nach 2–3.
    private let stableSeconds: TimeInterval = 1.0
    /// GEÄNDERT (Wunsch 2026-10-06): von 1,0 auf 0,25 Sekunden – vier Mal so
    /// oft nachsehen, weil genau das jetzt gefahrlos möglich ist (siehe
    /// `stableSeconds`). Ein `fileSize`-Aufruf je Datei und Durchlauf kostet
    /// praktisch nichts.
    private let pollInterval: TimeInterval = 0.25

    private var trackedFiles: [URL: TrackedFile] = [:]
    private var timer: Timer?

    deinit {
        timer?.invalidate()
    }

    /// Beginnt die Beobachtung von `url`. No-Op, falls diese Datei
    /// bereits beobachtet wird. Meldet die initiale Größe sofort
    /// (synchron) über `onProgressUpdate`, damit ein frisch angelegter
    /// Platzhalter nicht erst eine volle Poll-Periode lang "0 Bytes"
    /// anzeigt.
    func track(url: URL) {
        guard trackedFiles[url] == nil else { return }
        let initialSize = fileSizeBytes(at: url) ?? 0
        trackedFiles[url] = TrackedFile(lastSizeBytes: initialSize, stableSince: Date())
        onProgressUpdate?(url, initialSize)
        ensureTimerRunning()
    }

    /// Beendet die Beobachtung EINER Datei vorzeitig, ohne `onFinalized`/
    /// `onCancelled` auszulösen – z.B. falls sie anderweitig schon als
    /// fertiges Asset bekannt wurde. Aktuell von `ProjectManager` nicht
    /// gebraucht (der reguläre Weg läuft immer über `onFinalized`/
    /// `onCancelled`), aber als Ausstiegspunkt für künftige Sonderfälle
    /// (z.B. manuelles Löschen eines Platzhalters durch den Nutzer)
    /// bewusst vorgesehen.
    func stopTracking(url: URL) {
        trackedFiles.removeValue(forKey: url)
        stopTimerIfIdle()
    }

    private func ensureTimerRunning() {
        guard timer == nil else { return }
        let newTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.pollAll()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopTimerIfIdle() {
        guard trackedFiles.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    private func pollAll() {
        // Iteration über eine Snapshot-Kopie (Value-Typ `Dictionary`) –
        // Mutationen an `trackedFiles` innerhalb der Schleife (Entfernen
        // bei Cancel/Finalize) sind dadurch unproblematisch.
        for (url, state) in trackedFiles {
            guard FileManager.default.fileExists(atPath: url.path) else {
                trackedFiles.removeValue(forKey: url)
                onCancelled?(url)
                continue
            }

            guard let currentSize = fileSizeBytes(at: url) else {
                // Größe kurzzeitig nicht lesbar (z.B. Datei gerade
                // exklusiv gesperrt) -> einfach beim nächsten Poll erneut
                // versuchen, statt fälschlich abzubrechen.
                continue
            }

            var updatedState = state
            if currentSize != state.lastSizeBytes {
                updatedState.lastSizeBytes = currentSize
                updatedState.stableSince = Date()
                trackedFiles[url] = updatedState
                onProgressUpdate?(url, currentSize)
            } else if Date().timeIntervalSince(state.stableSince) >= stableSeconds {
                // Lange genug unverändert → fertig geschrieben.
                trackedFiles.removeValue(forKey: url)
                onFinalized?(url)
            }
        }
        stopTimerIfIdle()
    }

    private func fileSizeBytes(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }
}