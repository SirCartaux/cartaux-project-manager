//
//  DownloadsWatchButton.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30 (Download-Wächter): Der Knopf neben dem Projekttitel und
//  die kleine Statusanzeige daneben.
//

import AppKit
import SwiftUI

/// Der Schalter neben dem Projekttitel.
///
/// AUS (Standard): ein durchgestrichenes Symbol in einem dunklen Grau.
/// AN: dasselbe Symbol in Grün, ohne Strich – und mit einem grünen Schein.
///
/// Es gibt ihn ZWEIMAL (NEU, Wunsch 2026-10-03): einmal für den Download-Ordner
/// und einmal für den Bilder-Ordner. Welches Symbol und welcher Text gilt, kommt
/// aus `watch.source` – die Form bleibt für beide gleich, damit sie wie eine
/// Reihe wirken und nicht wie zwei zufällig benachbarte Zeichen.
///
/// Die Größe ist bewusst die des transfer.it-Symbols daneben
/// (`.font(.system(size: 15, weight: .semibold))`). Bei AN verschwindet der
/// Strich, das Symbol wird grün und der Abstand bleibt: Die Zeile darf beim
/// Umschalten nicht springen.
struct DownloadsWatchButton: View {

    /// NEU (Wunsch 2026-10-03): WELCHER Ordner überwacht wird – der Dienst
    /// trägt die Quelle (Downloads oder Bilder) in sich.
    let watch: DownloadsWatchService
    let projectID: UUID
    /// Werden zum Zeitpunkt des Einschaltens gebraucht, um den Projektordner
    /// zu finden – siehe `DownloadsWatchService.activate`.
    let clientName: String
    let projectName: String
    /// Abstand nach LINKS in Punkt.
    ///
    /// ⚠️ WARUM EINSTELLBAR (Wunsch 2026-10-03): Der erste Knopf sitzt mit
    /// 10 pt direkt am Projekttitel – das ist der Abstand zu einer SCHRIFT. Der
    /// zweite steht neben einem SYMBOL und gehört enger heran (4 pt), sonst
    /// liest man zwei einzelne Zeichen statt eines Paares.
    let addLatest: () async -> Void
    var leadingPadding: CGFloat = 10

    @State private var isHovering = false

    private var isActive: Bool { watch.isActive(for: projectID) }

    /// Farbe im AUS-Zustand.
    ///
    /// GEÄNDERT (Wunsch 2026-10-03): Vorher `.secondary` – auf dem hellen Kopf
    /// war das Symbol damit kaum zu sehen („noch etwas dunkler“).
    ///
    /// ⚠️ Bewusst `primary` MIT DECKKRAFT statt einer festen Graustufe: So
    /// stimmt der Ton im dunklen Erscheinungsbild genauso wie im hellen, während
    /// eine feste Farbe dort plötzlich heller wäre als die Schrift daneben.
    private var inactiveColor: Color { Color.primary.opacity(0.55) }

    var body: some View {
        Image(systemName: watch.source.symbolName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isActive ? Color.green : inactiveColor)
            .overlay {
                // Der Durchstrich im Aus-Zustand: schräg von links unten
                // nach rechts oben. Ein negativer Winkel dreht gegen den
                // Uhrzeigersinn (SwiftUI zählt im y-nach-unten-System im
                // Uhrzeigersinn), das rechte Ende wandert also nach oben.
                //
                // ⚠️ Dieselbe Farbe wie das Symbol: Ein hellerer Strich auf
                // einem dunkleren Symbol sähe aus wie zwei Zeichen.
                if !isActive {
                    Capsule()
                        .fill(inactiveColor)
                        .frame(width: 19, height: 1.5)
                        .rotationEffect(.degrees(-45))
                }
            }
            // NEU (Wunsch 2026-10-03): Im AN-Zustand leuchtet das Symbol grün.
            // ZWEI Lagen, weil eine einzelne entweder hart oder verwaschen
            // aussieht: eine enge, kräftige für den Rand und eine weite,
            // schwache für den Schein drumherum.
            .shadow(color: Color.green.opacity(isActive ? 0.75 : 0), radius: isActive ? 2.5 : 0)
            .shadow(color: Color.green.opacity(isActive ? 0.35 : 0), radius: isActive ? 7 : 0)
            .scaleEffect(isHovering ? 1.12 : 1)
            // Zwei getrennte Animationen: Der Hover ist eine federnde
            // Bewegung, das Ein-/Ausschalten ein ruhiger Farbwechsel. Eine
            // gemeinsame Feder würde den Farbwechsel „wackeln“ lassen.
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovering)
            .animation(.easeOut(duration: 0.2), value: isActive)
            .padding(.leading, leadingPadding)
            .contentShape(Rectangle())
            .onTapGesture {
                watch.toggle(projectID: projectID, clientName: clientName, projectName: projectName)
            }
            .contextMenu {
                Button("Neueste Datei hinzufügen") { Task { await addLatest() } }
                    .disabled(watch.isAddingLatest)
            }
            .onHover { hovering in
                isHovering = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .help(helpText + "\nRechtsklick: Neueste fertige Datei einmalig ins Projekt kopieren.")
    }

    private var helpText: String {
        if isActive {
            return """
            \(watch.source.title) ist AN.
            Neu angekommene Dateien aus dem \(watch.source.folderName) werden automatisch \
            in diesen Projektordner VERSCHOBEN (im \(watch.source.folderName) sind sie \
            danach weg).

            Es zählt nur, was NACH dem Einschalten fertig wird – was vorher \
            schon im \(watch.source.folderName) lag, bleibt unangetastet.
            Anklicken schaltet wieder aus.
            """
        }
        return """
        \(watch.source.title) ist AUS.
        Anklicken: Neu angekommene Dateien aus dem \(watch.source.folderName) werden \
        automatisch in diesen Projektordner VERSCHOBEN.

        Je Ordner kann immer nur EIN Projekt gleichzeitig überwachen – der \
        Download- und der Bilder-Schalter sind unabhängig voneinander und \
        dürfen auf verschiedene Projekte zeigen.
        """
    }
}

/// Die kleine Zeile direkt rechts vom Knopf: läuft gerade etwas, wurde eben
/// etwas übernommen, oder gibt es ein Problem?
///
/// ⚠️ WICHTIG (Performance): Diese Anzeige liegt in einer EIGENEN, kleinen
/// View und liest die Werte des Dienstes genau hier. Würde
/// `ProjectDetailView` selbst `runningDownloads` lesen, würde sie ihren
/// kompletten Body neu auswerten – bei jedem Download-Fortschritt, also
/// einmal pro Sekunde. Der Kopf der Projektansicht ist groß; das wäre genau
/// die Art von Ruckeln, die in diesem Projekt schon mehrfach beseitigt
/// werden musste.
struct DownloadsWatchStatusView: View {

    let projectID: UUID
    /// NEU (Wunsch 2026-10-03): Welcher Dienst beobachtet wird. Auch die
    /// Statuszeile gibt es jetzt zweimal (Downloads und Bilder).
    let watch: DownloadsWatchService

    // MARK: - Lebenslauf des Übernommen-Hinweises

    /// So lange bleibt der Hinweis VOLL sichtbar.
    static let noticeHoldSeconds: TimeInterval = 5
    /// So lange verblasst er danach – insgesamt also 10 s.
    static let noticeFadeSeconds: TimeInterval = 5

    /// Deckkraft des Hinweises: 1 = voll sichtbar, 0 = ausgeblendet.
    @State private var noticeOpacity: Double = 1

    /// Ob der Hinweis überhaupt im Baum steht.
    ///
    /// Wichtig: Er wird erst NACH dem Verblassen entfernt und nicht
    /// gleichzeitig mit ihm. Ein `.opacity(0)` belegt sonst weiterhin Platz
    /// in der Kopfzeile (SwiftUI lässt ausgeblendete Views im Layout
    /// stehen), und ein sofortiges Entfernen würde den Text mitten im
    /// Verblassen aus der Zeile springen lassen.
    @State private var noticeVisible = false

    var body: some View {
        // Alle drei Werte werden bewusst IMMER gelesen, auch wenn gerade
        // nichts angezeigt wird: Ein Wert, der nur im Inneren eines `if`
        // gelesen wird, erzeugt die Abhängigkeit erst, wenn die Bedingung
        // zutrifft. Der Hinweis würde dann nicht aufwachen, wenn ein
        // Download fertig wird, solange gerade keiner zu sehen ist.
        let newest = watch.completedDownloads.first
        let isRunning = !watch.runningDownloads.isEmpty
        let isMoving = !watch.movingDownloads.isEmpty
        let message = watch.statusMessage

        return Group {
            if watch.isActive(for: projectID) {
                if isMoving {
                    movingIndicator
                } else if isRunning {
                    runningIndicator
                } else if noticeVisible, let newest {
                    completedIndicator(newest)
                        .opacity(noticeOpacity)
                } else if let message {
                    problemIndicator(message)
                }
            }
        }
        // Der Hinweis bekommt seinen Ablauf in einer eigenen Aufgabe.
        // `.task(id:)` bricht den vorigen Durchlauf von selbst ab – wird
        // also ein zweiter Download übernommen, während der erste noch
        // verblasst, beginnt die Anzeige beim neuen Hinweis von vorn.
        .task(id: newest?.id) {
            await runNoticeLifecycle()
        }
    }

    // MARK: - Die drei Zustände

    /// Läuft GERADE ein Verschieben? Das kann bei großen Dateien dauern –
    /// über Laufwerksgrenzen hinweg (Download-Ordner auf der Systemplatte,
    /// Projektordner auf einer externen SSD) sind das schnell mehrere
    /// Gigabyte. Deshalb wird es hier ausdrücklich gezeigt und nicht nur
    /// still im Hintergrund erledigt.
    private var movingIndicator: some View {
        let names = watch.movingDownloads

        return HStack(spacing: 5) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
            Text(
                names.count == 1
                    ? "verschiebt · \(names[0])"
                    : "\(names.count) Dateien werden verschoben"
            )
            .font(.appFont(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .padding(.leading, 8)
        .help(detailsText)
    }

    private var runningIndicator: some View {
        let downloads = watch.runningDownloads
        let totalBytes = downloads.reduce(Int64(0)) { $0 + $1.bytes }
        let stalled = downloads.allSatisfy(\.isStalled)

        return HStack(spacing: 5) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
            Text(summaryText(for: downloads, totalBytes: totalBytes, stalled: stalled))
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 8)
        .help(detailsText)
    }

    private func completedIndicator(_ completed: CompletedDownload) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.green)
            Text("übernommen: \(completed.fileName)")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 8)
        .help(detailsText)
    }

    private func problemIndicator(_ message: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.orange)
            Text(message)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.leading, 8)
    }

    // MARK: - Texte

    private func summaryText(
        for downloads: [RunningDownload],
        totalBytes: Int64,
        stalled: Bool
    ) -> String {
        let size = DownloadsWatchService.formatBytes(totalBytes)
        let base: String
        if downloads.count == 1 {
            base = "\(downloads[0].displayName) · \(size)"
        } else {
            base = "\(downloads.count) Downloads · \(size)"
        }
        // „wartet“ statt „lädt“: Wenn acht Sekunden nichts dazukam, ist
        // „lädt gerade“ eine Behauptung, die die Zahlen nicht hergeben.
        return stalled ? "wartet · \(base)" : "lädt · \(base)"
    }

    /// Was im Tooltip steht – hier ist Platz für alle Einzelheiten, die in
    /// der Kopfzeile keinen haben.
    private var detailsText: String {
        var lines: [String] = []
        let moving = watch.movingDownloads
        if !moving.isEmpty {
            lines.append(moving.count == 1 ? "Wird verschoben:" : "Werden verschoben:")
            for name in moving {
                lines.append("  \(name)")
            }
            lines.append(
                "\nDas kann bei großen Dateien dauern – der Projektordner "
                + "liegt womöglich auf einem anderen Laufwerk."
            )
        }
        let downloads = watch.runningDownloads
        if !downloads.isEmpty {
            lines.append(downloads.count == 1 ? "Läuft gerade:" : "Laufen gerade:")
            for download in downloads {
                let state = download.isStalled ? "wartet" : "lädt"
                lines.append(
                    "  \(download.displayName) – \(state), "
                    + "\(DownloadsWatchService.formatBytes(download.bytes)) geladen"
                )
            }
            lines.append(
                "\nDie Endgröße ist während des Downloads nicht bekannt, "
                + "deshalb wird die bereits geladene Menge gezeigt."
            )
        }
        if !watch.completedDownloads.isEmpty {
            lines.append("\nÜbernommen:")
            for completed in watch.completedDownloads.prefix(8) {
                lines.append(
                    "  \(completed.storedAsName) "
                    + "(\(DownloadsWatchService.formatBytes(completed.bytes)))"
                )
            }
        }
        if let message = watch.statusMessage {
            lines.append("\nHinweis: \(message)")
        }
        return lines.joined(separator: "\n")
    }

    /// Hält den Hinweis und blendet ihn danach weich aus – siehe die beiden
    /// Dauern oben.
    ///
    /// Die Restzeit wird aus dem ÜBERNAHMEZEITPUNKT gerechnet und nicht
    /// einfach als „5 s warten“ umgesetzt. Das ist der Unterschied zwischen
    /// richtig und falsch, sobald die Ansicht später dazukommt (z. B. beim
    /// Wechsel zwischen Projekten): So wird mitten im Verblassen an der
    /// richtigen Stelle weitergemacht, statt den Hinweis noch einmal voll
    /// aufleuchten zu lassen.
    private func runNoticeLifecycle() async {
        guard let newest = watch.completedDownloads.first else {
            noticeVisible = false
            noticeOpacity = 1
            return
        }

        let hold = Self.noticeHoldSeconds
        let fade = Self.noticeFadeSeconds
        let elapsed = Date().timeIntervalSince(newest.copiedAt)

        // Schon vorbei (die Ansicht wurde erst danach geöffnet)?
        if elapsed >= hold + fade {
            noticeVisible = false
            return
        }

        noticeVisible = true
        if elapsed < hold {
            noticeOpacity = 1
            try? await Task.sleep(for: .seconds(hold - elapsed))
            guard !Task.isCancelled else { return }
        } else {
            // Mitten im Verblassen: erreichte Deckkraft ohne Animation
            // setzen, damit es nicht zurückspringt.
            noticeOpacity = 1 - (elapsed - hold) / fade
        }

        let remainingFade = max(0, hold + fade - Date().timeIntervalSince(newest.copiedAt))
        // `.linear` und nicht die sonst übliche Feder: Ein Verblassen soll
        // gleichmäßig verschwinden, nicht am Ende noch ausschwingen.
        withAnimation(.linear(duration: remainingFade)) {
            noticeOpacity = 0
        }
        try? await Task.sleep(for: .seconds(remainingFade))
        guard !Task.isCancelled else { return }

        // Erst jetzt aus dem Baum nehmen – dann gibt die Kopfzeile den Platz
        // wieder frei.
        noticeVisible = false
    }
}
