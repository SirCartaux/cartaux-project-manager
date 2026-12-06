import Foundation
import os

/// Abschaltbare Signposts für die Navigationsanalyse.
///
/// Standardmäßig AUS (`CPM_NAV_SIGNPOSTS=1` in der Umgebung aktiviert sie).
/// Damit kostet der Normalbetrieb nur einen Zweig; für eine Messung lassen
/// sich die Intervalle in Instruments (Points of Interest) sehen, ohne dass
/// pro Zeile oder Frame auf dem Main Thread geloggt wird.
nonisolated enum NavigationSignpost {

    static let isEnabled = ProcessInfo.processInfo.environment["CPM_NAV_SIGNPOSTS"] == "1"

    private static let signposter = OSSignposter(
        subsystem: "com.cartaux.CartauxProjectManager", category: "Navigation")

    /// Markiert einen Zeitpunkt (z. B. „Auswahl geschrieben“).
    static func event(_ name: StaticString) {
        guard isEnabled else { return }
        signposter.emitEvent(name)
    }

    static func begin(_ name: StaticString) -> OSSignpostIntervalState? {
        guard isEnabled else { return nil }
        return signposter.beginInterval(name)
    }

    static func end(_ name: StaticString, _ state: OSSignpostIntervalState?) {
        guard let state else { return }
        signposter.endInterval(name, state)
    }

    static func interval<T>(_ name: StaticString, _ body: () -> T) -> T {
        guard isEnabled else { return body() }
        let state = signposter.beginInterval(name)
        defer { signposter.endInterval(name, state) }
        return body()
    }
}
