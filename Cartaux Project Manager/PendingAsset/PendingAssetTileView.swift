//
//  PendingAssetTileView.swift
//  Cartaux Project Manager
//


import SwiftUI

/// NEU (Teil 2 – Ladebalken/Platzhalter während ein Export reinläuft):
/// Rein anzeigende, nicht interaktive Kachel für eine Datei, die laut
/// `ProjectManager.pendingExports` bereits im Projektordner liegt, aber
/// noch wächst.
///
/// Bewusst als eigene, kleine View statt einer Erweiterung von
/// `AssetItemView`: Ein Platzhalter kann weder ausgewählt, umbenannt,
/// gelöscht noch gezogen werden – all das würde in `AssetItemView`
/// zusätzliche Sonderfälle für einen Zustand erzeugen, den es dort
/// inhaltlich gar nicht gibt. Sobald `PendingExportTracker` die Datei als
/// fertig erkennt, verschwindet diese Kachel automatisch wieder (siehe
/// `ProjectManager.finalizePendingExport`) und macht Platz für das dann
/// ganz normal über `AssetItemView` gerenderte, echte Asset.
///
/// BUGFIX (Layout-Sprung beim Fertigwerden): Vorher war dies eine eigene,
/// FEST 120x90 große Kachel mit Spinner-Zeile, Dateiname und einer
/// zusätzlichen Größen-Zeile darunter – eine ganz andere Form als die
/// spätere, kompakte "Chip"-Kachel aus `AssetItemView` (dort: EIN HStack
/// aus Icon + Titel, `.padding(.horizontal, 12).padding(.vertical, 8)`,
/// keine feste Breite/Höhe, Größe ergibt sich rein aus Icon+Text). Sobald
/// der Export fertig war, sprang die Kachel deshalb sichtbar auf ihre
/// (meist kleinere) endgültige Größe.
///
/// Diese View verwendet jetzt BEWUSST exakt dieselbe HStack-Struktur,
/// denselben Spacing- und Padding-Wert sowie dieselbe Schrift/denselben
/// Eckenradius wie `AssetItemView` (siehe dort, `body`). Dadurch hat die
/// Platzhalter-Kachel von Anfang an EXAKT die Größe, die die fertige
/// Asset-Kachel für denselben Dateinamen später haben wird – beim
/// Fertigwerden ändert sich dadurch nur noch der STYLE (gestrichelter ->
/// durchgezogener Rahmen, Spinner verschwindet, volle Deckkraft), nie mehr
/// die Größe/Form der Kachel selbst.
///
/// Der Spinner sowie die live mitlaufende Dateigröße hängen deshalb
/// bewusst NICHT mehr als zusätzliche Zeile IM Layout, sondern als
/// `.overlay` (Spinner) bzw. `.help()`-Tooltip (Größe) daran – beides
/// beeinflusst die von SwiftUI berechnete Größe dieser View nicht.
///
/// Zeigt bewusst KEINEN echten Fortschrittsbalken/Prozentwert – das
/// Dateisystem kennt die Zielgröße eines fremden Exports nicht (siehe
/// Kommentar bei `PendingExportTracker`). Die live mitlaufende
/// Dateigröße dient nur als grober, im Tooltip abrufbarer Anhaltspunkt,
/// dass sich etwas tut.
struct PendingAssetTileView: View {
    let placeholder: PendingAssetPlaceholder

    /// NEU (Performance, 2026-10-11): Wird NUR für die live mitlaufende
    /// Dateigröße gebraucht – und das ist der ganze Punkt: DIESE View liest
    /// `pendingExportBytes` und ist damit die einzige Ansicht im Fenster, die
    /// bei einem Fortschrittsschritt (4×/s) neu gezeichnet wird. Vorher stand
    /// die Zahl im Platzhalter, der im `body` von `ProjectDetailView` gelesen
    /// wird – das kostete jedes Mal die komplette Projektansicht (siehe
    /// `ProjectManager.pendingExportBytes`).
    @Environment(ProjectManager.self) private var projectManager

    var body: some View {
        // ⚠️ TEMPORÄR (Performance-Messung 2026-10-11) – siehe `RenderProbe`:
        // Diese Kachel DARF (während eines Exports) mehrmals pro Sekunde neu
        // gebaut werden – die große Projektansicht daneben aber nicht.
        let _ = RenderProbe.bodyEvaluated("PendingAssetTileView")
        HStack(spacing: 8) {
            // GEÄNDERT (Format-Symbole, 2026-09-29): Der Platzhalter zeigt
            // jetzt DASSELBE endungsabhängige Symbol wie das fertige Asset
            // (`AssetFileIcon`, 18 pt – siehe `AssetItemView`) statt eines
            // festen `doc.fill`. Beide sind quadratisch mit fester Breite,
            // der Kachel-Aufbau bleibt dadurch identisch – es gibt beim
            // Fertigstellen weiterhin keinen Größensprung.
            AssetFileIcon(fileName: placeholder.fileName)

            Text(placeholder.fileName)
                .fontWeight(.medium)
                .lineLimit(1)
        }
        // GEÄNDERT: Identische Paddings wie der Inhalt in `AssetItemView`
        // (siehe dort, innere HStack) – das ist der eigentliche Kern des
        // Fixes, siehe Doku-Kommentar oben.
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            // Gestrichelter statt durchgezogener Rahmen: signalisiert auf
            // den ersten Blick "vorläufig/noch nicht fertig" – EINZIGER
            // optischer Unterschied zur fertigen Kachel, keine
            // Größenänderung.
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        )
        // NEU: Spinner als reines Overlay statt eigener Zeile im Layout –
        // ein `.overlay` beeinflusst die von SwiftUI berechnete Größe der
        // darunterliegenden View nicht, die Kachel wird dadurch NICHT
        // größer als ihr späteres, fertiges Gegenstück.
        .overlay(alignment: .topTrailing) {
            ProgressView()
                .controlSize(.mini)
                .padding(3)
        }
        .opacity(0.75)
        // NEU: Die live mitlaufende Größe erscheint jetzt nur noch als
        // Tooltip beim Verweilen mit der Maus statt als eigene Zeile –
        // dieselbe Stelle, an der `AssetItemView` seinen `.help()`-Text
        // (Ordner-Titel bzw. `pathOrURL`) zeigt.
        .help("\(placeholder.fileName) wird geschrieben … (\(formattedSize))")
    }

    private var formattedSize: String {
        // GEÄNDERT (Performance, 2026-10-11): aus der separaten Ablage statt
        // aus dem Platzhalter – siehe `projectManager` oben. Fehlt der Wert
        // (noch keine Messung eingetroffen), ist 0 richtig: Die erste Messung
        // kommt 0,25 s nach dem Anlegen des Platzhalters.
        let bytes = projectManager.pendingExportBytes[placeholder.id] ?? 0
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
