//
//  FinderSidebarService.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30: Aktive Projekte in die Favoriten der Finder-Seitenleiste.
//

import Foundation

/// Bringt die Ordner der AKTIVEN Projekte in die Favoriten der
/// Finder-Seitenleiste und nimmt sie wieder heraus, wenn ein Projekt
/// deaktiviert oder gelöscht wird.
///
/// ⚠️ DIESE FUNKTION BRAUCHT DIE APP-SANDBOX „AUS“.
/// Gemessen (2026-09-30, Messprogramm in `/tmp/sidebarprobe`):
///  * OHNE Sandbox: Einfügen gelingt, Eintrag erscheint in den Favoriten,
///    Entfernen gelingt.
///  * MIT Sandbox: Lesen der Liste geht, **Einfügen scheitert** – macOS
///    lässt eine sandboxed App nicht in die Favoriten schreiben. Der Aufruf
///    gibt dann keinen Fehler, sondern schlicht „nichts eingefügt“ zurück.
/// Deshalb steht in den Build-Einstellungen `ENABLE_APP_SANDBOX = NO`.
///
/// ⚠️ WARUM DIE ARBEIT IN C STEHT (`FinderSidebarShim.c`):
/// Die API ist älter als ARC und arbeitet mit Sonderwerten wie
/// `kLSSharedFileListItemLast`, die keine echten Objekte sind. In Swift
/// versucht die Speicherverwaltung sie trotzdem zu verwalten und das
/// Programm stürzt ab (nachgemessen: Absturz direkt im Einfüge-Aufruf).
/// In C sind es einfach Zeiger – und dort kann das Symbol zusätzlich
/// SCHWACH gebunden werden (`weak_import`), sodass die App auch dann
/// startet, wenn Apple die API in einer künftigen macOS-Fassung entfernt.
final class FinderSidebarService {

    static let shared = FinderSidebarService()

    private init() {}

    /// Ob die Favoriten-Liste in diesem System überhaupt erreichbar ist.
    /// `false`, wenn die (seit 2015 abgekündigte) API fehlt.
    var isAvailable: Bool { cartauxFinderSidebarIsAvailable() }

    /// Ergebnis eines Abgleichs – nur für Meldungen/Diagnose.
    enum SyncResult: Equatable {
        /// Es war schon alles richtig.
        case unchanged
        /// So viele Einträge wurden hinzugefügt bzw. entfernt.
        case changed(Int)
        case unavailable
        case failed(String)
    }

    /// Bringt die Favoriten in Übereinstimmung mit `folders`.
    ///
    /// Es werden nur Einträge angefasst, die von dieser App stammen (sie
    /// tragen eine eigene Markierung). Selbst angelegte Favoriten des
    /// Nutzers bleiben unberührt, und ein Ordner, den der Nutzer selbst in
    /// die Seitenleiste gezogen hat, wird nicht doppelt eingetragen.
    @discardableResult
    func sync(with folders: [URL]) -> SyncResult {
        guard isAvailable else { return .unavailable }

        // C-Strings erzeugen, aufrufen, wieder freigeben. Bewusst hier und
        // nicht im Shim: So bleibt die Speicherverwaltung auf der
        // Swift-Seite, wo sie hingehört.
        var cStrings: [UnsafeMutablePointer<CChar>?] = folders.map { strdup($0.path) }
        defer { cStrings.forEach { free($0) } }

        let result = cStrings.withUnsafeBufferPointer { buffer in
            cartauxFinderSidebarSync(buffer.baseAddress, Int32(cStrings.count))
        }

        switch result {
        case 0: return .unchanged
        case let value where value > 0: return .changed(Int(value))
        case -1: return .unavailable
        default: return .failed("Fehlercode \(result)")
        }
    }
}

// MARK: - Die C-Funktionen

// Die Implementierung steht in `FinderSidebarShim.c`. Sie wird über den
// Namen gebunden und NICHT über eine Brückenkopf-Datei – dadurch braucht das
// Projekt keine weitere Build-Einstellung. Die Namen sind fest; wer sie im
// C-Teil ändert, muss sie hier mitziehen.

/// Siehe `FinderSidebarShim.c` – meldet, ob die API benutzbar ist.
@_silgen_name("CartauxFinderSidebarIsAvailable")
private func cartauxFinderSidebarIsAvailable() -> Bool

/// Siehe `FinderSidebarShim.c`. Rückgabe: Anzahl der Änderungen, 0 = nichts
/// zu tun, negativ = Fehler.
@_silgen_name("CartauxFinderSidebarSync")
private func cartauxFinderSidebarSync(
    _ paths: UnsafePointer<UnsafeMutablePointer<CChar>?>?,
    _ count: Int32
) -> Int32
