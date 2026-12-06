//
//  PendingAssetPlaceholder.swift
//  Cartaux Project Manager
//


import Foundation

/// NEU (Teil 2 – Ladebalken/Platzhalter während ein Export reinläuft):
/// Rein zur Laufzeit gehaltener Platzhalter für eine Datei, die zwar
/// physisch bereits im Projektordner liegt, aber laut
/// `PendingExportTracker` noch wächst (also vermutlich gerade von einem
/// anderen Programm – Premiere, After Effects, etc. – geschrieben wird).
///
/// BEWUSST kein `ProjectAsset`-Feld (z.B. ein `isPending: Bool`) und
/// BEWUSST kein Teil von `Client`/`Project` – ein Platzhalter ist per
/// Definition ein unfertiger, potenziell nie abgeschlossener Zwischen-
/// zustand, der beim Beenden/Neustarten der App ohnehin verloren gehen
/// darf (die Reconcile-Logik in `ProjectManager` erkennt ihn beim
/// nächsten Start einfach erneut). Würde er stattdessen im persistierten
/// Modell mitgeführt, müsste jede `Codable`-Stelle (Export/Import,
/// Backup-Migration) diesen Zwischenzustand mit berücksichtigen, obwohl
/// er inhaltlich nie dauerhaft gültig ist.
struct PendingAssetPlaceholder: Identifiable, Hashable {
    let id: UUID
    /// Volle Datei-URL – dient `PendingExportTracker`/`ProjectManager`
    /// zugleich als eindeutiger Schlüssel für genau DIESE Datei.
    let url: URL
    let clientFolderName: String
    let projectFolderName: String
    let fileName: String
    // GEÄNDERT (Performance, 2026-10-11): Die LIVE MITLAUFENDE Dateigröße
    // steht NICHT mehr hier, sondern in `ProjectManager.pendingExportBytes`
    // (Schlüssel = `id`).
    //
    // ⚠️ WARUM: Diese Struktur wird im `body` von `ProjectDetailView`
    // gelesen – die Platzhalter werden zusammen mit den echten Assets in
    // Zeilen gepackt (`assetFlowEntries` → `assetFlow`). Eine Änderung an
    // dieser Struktur baute deshalb die KOMPLETTE Projektansicht neu auf –
    // und zwar viermal pro Sekunde, solange ein Export läuft (siehe
    // `PendingExportTracker`, 0,25 s). Die wachsende Zahl interessiert aber
    // nur die eine kleine Kachel, die sie anzeigt
    // (`PendingAssetTileView.help`) – dort hängt sie jetzt. Der AUFBAU der
    // Liste (welche Exporte laufen) bleibt dadurch stabil.

    init(url: URL, clientFolderName: String, projectFolderName: String, fileName: String) {
        self.id = UUID()
        self.url = url
        self.clientFolderName = clientFolderName
        self.projectFolderName = projectFolderName
        self.fileName = fileName
    }
}