//
//  RenderProbe.swift
//  Cartaux Project Manager
//
//  ⚠️ TEMPORÄR (Performance-Messung, 2026-10-11)
//
//  DIESE DATEI UND IHRE AUFRUFE SIND NUR FÜR DIE MESSUNG DA – nach dem
//  Auswerten der Logdatei wieder entfernen (`RenderProbe.start()` im
//  `Cartaux_ProjectManagerApp` und die `RenderProbe.bodyEvaluated(...)`-Zeilen
//  in den Views).
//

import Foundation

/// Eine kleine Messhilfe, die zwei Fragen beantwortet, statt sie zu raten:
///
/// 1. **Wie oft wird welcher Teil der Oberfläche neu aufgebaut?** Jede
///    instrumentierte Stelle meldet sich bei jedem `body`-Durchlauf an
///    (`bodyEvaluated`). Einmal pro Sekunde steht die Summe im Protokoll.
///    Damit lässt sich z.B. belegen, dass ein Fortschrittsbalken NICHT mehr
///    die ganze Projektansicht nachzieht.
/// 2. **Wie lange hängt der Main-Thread?** Ein 50-ms-Timer läuft auf dem
///    Main-Runloop und misst den Abstand zwischen zwei Feuerungen. Hängt der
///    Main-Thread (z.B. in einem teuren `body`), kommt er zu spät – genau
///    diese Verspätung IST die Ruckel-Dauer. Sie wird protokolliert, sobald
///    sie über `stallThresholdSeconds` liegt.
///
/// ⚠️ WARUM KEIN ZWEITER THREAD FÜR DIE HÄNGER-MESSUNG: Ein Wächter-Thread wäre
/// die Lehrbuchlösung, aber er müsste während des Hängers in die Protokolldatei
/// schreiben – also genau dann zusätzlich arbeiten, wenn die App schon klemmt.
/// Der verspätete Timer erreicht dasselbe ohne jede Zusatzlast im Hänger.
///
/// Die Datei liegt bewusst SEPARAT (`$TMPDIR/cartaux-render.log`) und nicht im
/// `cartaux-debug.log`: Dort wird von mehreren Stellen ohne Sperre
/// geschrieben; ein zweiter Schreiber könnte Zeilen überschreiben.
@MainActor
enum RenderProbe {

    // Diagnosen nur bei bewusst aktiviertem Profiling, keine Dauerlast im Alltag.
    static let isEnabled = ProcessInfo.processInfo.environment["CPM_RENDER_PROBE"] == "1"

    /// Die Protokolldatei (zum Ablesen von außen, siehe Kopf).
    static let logURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("cartaux-render.log")

    /// Ab dieser Verspätung gilt der Main-Thread als blockiert. 50 ms ist das
    /// Timer-Raster, 120 ms lässt genug Luft für normale Streuung – alles
    /// darüber ist ein sichtbarer Aussetzer (drei verpasste Bilder bei 60 Hz).
    private static let stallThresholdSeconds: TimeInterval = 0.12
    private static let ticksPerSummary = 20   // 20 × 50 ms = 1 s

    private static var counts: [String: Int] = [:]
    private static var ticks = 0
    private static var lastTick = Date()
    /// `DispatchSourceTimer` statt `Timer`: Nur damit lässt sich der Spielraum
    /// (`leeway`) auf 0 setzen – ein normaler Timer dürfte sonst selbst ein
    /// paar Millisekunden zu spät feuern, was hier als Aussetzer erschiene.
    private static var tickTimer: DispatchSourceTimer?
    private static var handle: FileHandle?
    private static var started = false
    /// Größter gemessener Aussetzer seit dem Start – steht in jeder
    /// Zusammenfassung, damit der schlimmste Fall nicht übersehen wird.
    private static var worstStallMs = 0

    /// NEU (2026-10-12): Die letzten paar angemeldeten Aufbauten, jeweils mit
    /// ihrem Startzeitpunkt. Daraus wird beim Hänger eine SPUR gebildet: der
    /// Abstand zwischen zwei Starts enthält auch Leerlauf und andere Arbeit.
    /// Die Spur zeigt nur die Reihenfolge, keine Laufzeit einzelner Views.
    private static var recent: [(name: String, start: Date)] = []
    private static let recentLimit = 6

    /// Wird von jeder instrumentierten `body` aufgerufen. Rückgabe ist die
    /// laufende Nummer (damit sich die Zeile als `let _ = …` in eine
    /// `ViewBuilder`-Closure schreiben lässt, die nur Deklarationen erlaubt).
    @discardableResult
    static func bodyEvaluated(_ name: String) -> Int {
        guard isEnabled else { return 0 }
        recent.append((name, Date()))
        if recent.count > recentLimit { recent.removeFirst(recent.count - recentLimit) }

        let next = (counts[name] ?? 0) + 1
        counts[name] = next
        return next
    }

    static func start() {
        guard isEnabled, !started else { return }
        lastTick = Date()
        started = true

        // Protokoll bei jedem Programmstart neu anfangen – sonst müsste man
        // raten, welcher Abschnitt von welchem Lauf stammt. `write(_:)` unten
        // verlässt sich darauf, dass die Datei bereits existiert.
        try? "".write(to: logURL, atomically: true, encoding: .utf8)
        write("=== RenderProbe gestartet (\(Date())) ===")

        // ⚠️ `leeway: 0` ist hier Pflicht: Der übliche Spielraum, den das
        // System sich für Timer nimmt, würde selbst als Aussetzer erscheinen
        // und die Messung unbrauchbar machen.
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + .milliseconds(50),
                        repeating: .milliseconds(50),
                        leeway: .milliseconds(0))
        source.setEventHandler {
            // Der Handler läuft auf der Main-Queue, ist dem Compiler aber nicht
            // als MainActor-Kontext bekannt – `assumeIsolated` sagt ihm genau
            // das (dasselbe Muster wie in `KeyboardActionController`).
            MainActor.assumeIsolated { tick() }
        }
        source.resume()
        tickTimer = source
    }

    private static func tick() {
        let now = Date()
        let delta = now.timeIntervalSince(lastTick)
        lastTick = now

        if delta > stallThresholdSeconds {
            let ms = Int((delta * 1000).rounded())
            worstStallMs = max(worstStallMs, ms)
            write("[!] Main-Thread \(ms) ms blockiert — Spur: \(buildTrail())")
        }

        ticks += 1
        if ticks >= ticksPerSummary {
            ticks = 0
            writeSummary()
        }
    }

    /// Abstände zwischen Aufrufen, keine exklusiven Ausführungszeiten.
    private static func buildTrail() -> String {
        guard !recent.isEmpty else { return "kein Aufbau gemessen" }
        let now = Date()
        return recent.enumerated().map { index, entry -> String in
            let end = index + 1 < recent.count ? recent[index + 1].start : now
            let ms = Int(end.timeIntervalSince(entry.start) * 1000)
            return "\(entry.name) Abstand=\(ms)ms"
        }.joined(separator: "  ")
    }

    // MARK: - Messung der ⌘F-Suche

    /// NEU (2026-10-12): Misst zwei Dinge, die man sonst nur fühlt: wie lange es
    /// vom Tastendruck ⌘F bis zum sichtbaren Suchfenster dauert, und wie lange
    /// die Trefferrecherche selbst braucht.
    private static var searchRequestedAt: Date?
    private static var lastSearchMs: Double = 0

    /// Wird beim Drücken von ⌘F gerufen (unsichtbarer Knopf in `ContentView`).
    static func markSearchRequested() { if isEnabled { searchRequestedAt = Date() } }

    /// Wie lange die letzte Trefferrecherche gedauert hat (siehe `GlobalSearchView`).
    static func noteSearch(durationMs: Double) { if isEnabled { lastSearchMs = durationMs } }

    /// Wird gerufen, wenn das Suchfenster tatsächlich erschienen ist.
    static func noteSearchSheetAppeared() {
        guard isEnabled else { return }
        let waitMs = searchRequestedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? -1
        write("[suche] ⌘F bis sichtbar: \(waitMs) ms | Trefferrecherche: \(Int(lastSearchMs)) ms")
        searchRequestedAt = nil
    }

    private static func writeSummary() {
        let body = counts.isEmpty
            ? "—"
            : counts
                .sorted { $0.value > $1.value }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "  ")
        counts.removeAll()
        write("[1s] schlimmsterAussetzer=\(worstStallMs)ms  \(body)")
    }

    private static func write(_ line: String) {
        if handle == nil {
            // Die Datei existiert durch die Zeile oben bereits; `forWritingTo`
            // verlangt das.
            handle = try? FileHandle(forWritingTo: logURL)
            _ = try? handle?.seekToEnd()
        }
        guard let data = (line + "\n").data(using: .utf8) else { return }
        try? handle?.write(contentsOf: data)
    }
}
