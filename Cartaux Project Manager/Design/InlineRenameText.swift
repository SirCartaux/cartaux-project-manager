//
//  InlineRenameText.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

/// NEU (Inline-Umbenennen): Ein Anzeigetext, der an Ort und Stelle zu einem
/// Eingabefeld wird – statt eines Extra-Fensters (`.alert`).
///
/// WARUM INLINE: Ein Alert reißt den Blick aus der Liste, verdeckt genau die
/// Zeile, um die es geht, und zeigt den Namen in einer anderen Schrift und
/// Größe als der Rest der Oberfläche. Beim Umbenennen geht es aber nur um
/// EINE Kleinigkeit – den Text, den man gerade vor sich hat.
///
/// VERHALTEN (bewusst wie im Finder):
///  * Bestätigen mit ⏎
///  * Abbrechen mit Esc (Änderung verworfen)
///  * Klick daneben (Fokus weg) = bestätigen
///  * Beim Start ist der Name markiert, Tippen ersetzt ihn also
///  * NEU (Wunsch 2026-10-02): Bei einer DATEI ist nur der Name ohne die
///    Dateiendung markiert – siehe `selectsNameWithoutExtension`. Tippen
///    ersetzt dann genau den Text, den man ändern will, und die Endung bleibt
///    stehen.
///  * Ein leerer Name wird verworfen – ein Objekt ganz ohne Namen ließe sich
///    in keiner Liste mehr wiederfinden.
///
/// WICHTIG (Optik): Anzeigetext und Feld benutzen EXAKT dieselbe Schrift,
/// Ausrichtung und Zeilenbegrenzung, sonst springt die Zeile beim Umschalten.
/// Die Umrandung des Feldes liegt über negativem Innenabstand – sie „blutet"
/// also leicht nach außen, ohne das Layout zu verschieben (in einer dichten
/// Liste wäre jede Verschiebung sofort sichtbar).
struct InlineRenameText: View {

    /// Der aktuelle Text (aus dem Modell).
    let text: String
    /// Schrift des Anzeigetexts – wird für das Feld 1:1 übernommen.
    let font: Font
    /// Ausrichtung des Anzeigetexts (z.B. `.center` in der Medien-Kachel).
    var alignment: Alignment = .leading
    /// Wie viele Zeilen der Anzeigetext haben darf (das Feld ist einzeilig).
    var lineLimit: Int = 1
    /// NEU (Wunsch 2026-10-02): Beim Start der Bearbeitung nur den Namen OHNE
    /// Dateiendung markieren (und ohne den Punkt davor).
    ///
    /// ⚠️ OPTIONAL, UND ZWAR NICHT ALS STANDARD: Diese Ansicht wird auch für
    /// Kunden-, Projekt- und Ordnernamen benutzt – die haben keine Dateiendung,
    /// ein Abschneiden am letzten Punkt wäre dort schlicht falsch („2026. Kunde
    /// XY" → markiert würde nur „2026"). Umgeschaltet wird es deshalb nur dort,
    /// wo der Text wirklich ein DATEINAME ist (siehe die Kachel für
    /// Projekt-Dateien).
    ///
    /// Das Abschneiden selbst ist zusätzlich vorsichtig: Es passiert nur, wenn
    /// der Rest hinter dem letzten Punkt auch wie eine Dateiendung AUSSIEHT
    /// (siehe `baseNameLength(of:)`).
    var selectsNameWithoutExtension: Bool = false
    /// Ob ein KLICK auf den Anzeigetext die Bearbeitung startet.
    ///
    /// Standardmäßig `false`, weil die meisten Aufrufer das Umbenennen über
    /// ihr Kontextmenü auslösen – dort würde ein zusätzlicher Klick auf den
    /// Text mit der Auswahl/dem Öffnen des Objekts kollidieren. Für Stellen,
    /// an denen der Text ohnehin schon klickbar ist (z.B. der Projektname in
    /// der Kopfzeile), wird es eingeschaltet.
    ///
    /// WICHTIG: Der Klick hängt dann NUR am Anzeigetext, nicht am ganzen
    /// Feld – sonst würde er beim Tippen dazwischenfunken.
    var isTapToEdit: Bool = false
    /// Ob gerade umbenannt wird. Wird von außen auf `true` gesetzt (der
    /// Kontextmenü-Eintrag „Umbenennen…", ein Klick auf den Titel oder das
    /// Anlegen eines neuen Objekts) und hier wieder auf `false`, wenn der
    /// Vorgang abgeschlossen ist.
    @Binding var isEditing: Bool
    /// Wird mit dem NEUEN Namen gerufen – nur, wenn er sich tatsächlich
    /// ändert und nicht leer ist.
    let onCommit: (String) -> Void
    /// NEU (Buchstaben-Welle): Zähler für die Sprung-Welle des Anzeigetexts –
    /// siehe `LetterWaveText`. `nil` (Standard) = der Text steht still; nur die
    /// Kunden- und Projektzeilen nutzen die Bewegung, überall sonst würde sie
    /// nur stören.
    ///
    /// Bewusst als LETZTER Parameter: So bleibt die Reihenfolge an den
    /// Aufrufstellen die natürliche (Text, Schrift, Bearbeiten, Speichern)
    /// und die Sonderfälle hängen hinten dran.
    var letterJumpPulse: Int? = nil

    @State private var draft: String = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        if isEditing {
            editingField
        } else if isTapToEdit {
            displayText
                .contentShape(Rectangle())
                .onTapGesture { isEditing = true }
        } else {
            // WICHTIG (Bugfix „ein Klick genau auf den Text tut nichts"):
            // Hier hängt bewusst KEINE eigene Geste mehr am Text – auch keine
            // folgenlose.
            //
            // Vorher stand hier immer `.contentShape(...)` + `.onTapGesture`,
            // das nur bei `isTapToEdit == true` etwas tat. Eine Tap-Geste
            // „gewinnt" aber gegen die Geste der umgebenden Zeile, und der
            // Klick wurde damit verschluckt, obwohl die Geste nichts tat:
            // Die Kunden-/Projektzeile ließ sich nur noch neben dem Namen
            // anklicken, nicht auf dem Namen selbst. Ein reiner Text ohne
            // eigene Geste reicht den Klick dagegen normal weiter.
            displayText
        }
    }

    /// Der Anzeigetext – identisch gestylt in allen drei Fällen oben.
    ///
    /// Mit `letterWave` wird daraus die bewegliche Variante
    /// (`LetterWaveText`). Sie sieht ohne laufende Welle genauso aus wie ein
    /// normaler `Text` – trägt aber einen eigenen Text-Renderer mit sich,
    /// deshalb wird sie nur dort eingesetzt, wo die Bewegung auch gewünscht
    /// ist.
    @ViewBuilder
    private var displayText: some View {
        if let letterJumpPulse {
            LetterWaveText(
                text: text,
                font: font,
                lineLimit: lineLimit,
                alignment: textAlignment,
                jumpPulse: letterJumpPulse
            )
        } else {
            Text(text)
                .font(font)
                .lineLimit(lineLimit)
                .multilineTextAlignment(textAlignment)
        }
    }

    /// Das Eingabefeld im Bearbeitungsmodus.
    private var editingField: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(font)
            .multilineTextAlignment(textAlignment)
            .focused($isFieldFocused)
            .onAppear {
                draft = text
                // Fokus erst im nächsten Runloop-Durchlauf: Das Feld muss
                // dafür bereits im Baum stehen, sonst greift `@FocusState`
                // ins Leere.
                DispatchQueue.main.async { isFieldFocused = true }
            }
            .onSubmit { commit() }
            .onExitCommand { cancel() }
            .onChange(of: isFieldFocused) { _, focused in
                if focused {
                    selectTextAtStart()
                } else {
                    // Klick daneben = bestätigen (wie im Finder).
                    commit()
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .padding(.horizontal, -4)
                    .padding(.vertical, -2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                    .padding(.horizontal, -4)
                    .padding(.vertical, -2)
            )
    }

    /// SwiftUIs `multilineTextAlignment` ist nicht identisch mit einer
    /// `Alignment`-Angabe – diese kleine Umrechnung erlaubt es den Aufrufern,
    /// einfach ihre Ausrichtung zu übergeben.
    private var textAlignment: TextAlignment {
        switch alignment {
        case .center: return .center
        case .trailing: return .trailing
        default: return .leading
        }
    }

    /// Markiert den kompletten Text im Feld – wie im Finder, wo man beim
    /// Umbenennen sofort lostippen kann. Das geht nur über den AppKit-
    /// Feldeditor des aktuell fokussierten Feldes; SwiftUI bietet dafür
    /// (noch) keinen eigenen Weg.
    private func selectAllText() {
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }

    /// NEU (Wunsch 2026-10-02): Markiert beim Start entweder alles oder nur den
    /// Namen ohne Dateiendung – je nach `selectsNameWithoutExtension`.
    private func selectTextAtStart() {
        guard selectsNameWithoutExtension else {
            selectAllText()
            return
        }

        let length = Self.baseNameLength(of: draft)
        let total = (draft as NSString).length
        // Nichts abzuschneiden (kein Punkt, versteckte Datei, kein
        // Dateiendungs-Aussehen) oder der ganze Text wäre markiert: dann wie
        // bisher alles.
        guard length > 0, length < total else {
            selectAllText()
            return
        }

        DispatchQueue.main.async {
            // ⚠️ Über den Feldeditor: Nur er kennt die Auswahl im gerade
            // fokussierten Feld. Ist er nicht erreichbar (z.B. Fokus noch nicht
            // gesetzt), wird wie bisher alles markiert – ein Markieren ohne
            // Wirkung wäre schlimmer als das gewohnte Verhalten.
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else {
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                return
            }
            editor.selectedRange = NSRange(location: 0, length: length)
        }
    }

    /// Wie viele Zeichen am Anfang den Namen OHNE Dateiendung ausmachen.
    ///
    /// Liefert die volle Länge, wenn es keine Endung gibt, die man stehen
    /// lassen sollte:
    ///  * kein Punkt im Text („Rechnung_2026"),
    ///  * der Text BEGINNT mit einem Punkt („.gitignore" – da gibt es keinen
    ///    Namen davor),
    ///  * hinter dem letzten Punkt steht etwas, das nicht wie eine Endung
    ///    aussieht („2026. Kunde XY" – dort wäre das Abschneiden falsch).
    private static func baseNameLength(of text: String) -> Int {
        let ns = text as NSString
        let dot = ns.range(of: ".", options: .backwards)
        guard dot.location != NSNotFound, dot.location > 0 else { return ns.length }

        let suffix = ns.substring(from: dot.location + 1)
        // ⚠️ „SIEHT WIE EINE ENDUNG AUS" HEISST: kurz, ohne Leerzeichen, und mit
        // mindestens einem BUCHSTABEN. Der Buchstabe ist der entscheidende Teil:
        // Eine Dateiendung wie „mp4", „png" oder „mov" hat immer einen – eine
        // Zahl nach dem letzten Punkt dagegen ist fast immer ein Name („Remix
        // 2.5" würde sonst zu „Remix 2" verkürzt).
        let looksLikeExtension = !suffix.isEmpty
            && suffix.count <= 8
            && !suffix.contains(" ")
            && suffix.contains { $0.isLetter }
            && suffix.allSatisfy { $0.isLetter || $0.isNumber }

        return looksLikeExtension ? dot.location : ns.length
    }

    private func commit() {
        // Doppelt gerufen (⏎ UND anschließender Fokus-Verlust) ist harmlos –
        // nach dem ersten Durchlauf ist `isEditing` bereits `false`.
        guard isEditing else { return }
        let newName = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        guard !newName.isEmpty, newName != text else { return }
        onCommit(newName)
    }

    private func cancel() {
        isEditing = false
    }
}
