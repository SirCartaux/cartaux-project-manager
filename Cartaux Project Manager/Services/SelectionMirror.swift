import SwiftUI

/// The authoritative navigation remains in ContentView. Global ID observers
/// (such as SelectionChangeObserver) still see every selection change, while
/// list rows observe only their own stable selection flag.
@MainActor
@Observable
final class SelectionMirror {
    var clientID: UUID? {
        didSet { clientRows.select(clientID) }
    }
    var itemID: UUID? {
        didSet { itemRows.select(itemID) }
    }

    @ObservationIgnored private let clientRows = SelectionRows()
    @ObservationIgnored private let itemRows = SelectionRows()

    func clientRow(for id: UUID) -> SelectionRowState { clientRows.row(for: id) }
    func itemRow(for id: UUID) -> SelectionRowState { itemRows.row(for: id) }
}

@MainActor
@Observable
final class SelectionRowState {
    fileprivate(set) var isSelected: Bool

    fileprivate init(isSelected: Bool) {
        self.isSelected = isSelected
    }
}

/// This registry is deliberately not observable: looking up a row must not
/// subscribe its body to the global ID or to changes in the dictionary.
/// Entries keep a stable identity across navigation, including lazy rows.
@MainActor
private final class SelectionRows {
    private var selectedID: UUID?
    private var rows: [UUID: SelectionRowState] = [:]

    func row(for id: UUID) -> SelectionRowState {
        if let existing = rows[id] { return existing }
        let state = SelectionRowState(isSelected: selectedID == id)
        rows[id] = state
        return state
    }

    func select(_ id: UUID?) {
        guard selectedID != id else { return }
        let previousID = selectedID
        selectedID = id
        if let previousID { rows[previousID]?.isSelected = false }
        if let id { rows[id]?.isSelected = true }
    }
}

/// Ein unsichtbarer Wächter, der eine Änderung der Auswahl MELDET, ohne den
/// umgebenden Body an sie zu binden.
///
/// ⚠️ WARUM ES DAS BRAUCHT: Die Listen registrieren bei jeder Auswahländerung
/// ihren Lösch-Zielbereich neu (`syncDeleteTarget`). Das lief bisher über
/// `.onChange(of: selectedClient?.id)` **direkt im Body der Liste** – und genau
/// diese Zeile machte den Body wieder von der Auswahl abhängig (dieselbe
/// Falle, die der Spiegel gerade beseitigt). Hier liest stattdessen NUR dieser
/// winzige Wächter den Spiegel; sein Body besteht aus einer unsichtbaren
/// Fläche, seine Neuauswertung kostet also nichts.
struct SelectionChangeObserver: View {

    /// Wird gerufen, wenn sich Kunden- ODER Element-Auswahl ändert.
    let onChange: () -> Void

    // ⚠️ Optional (`?`): Ohne eingehängten Spiegel passiert schlicht nichts –
    // ein nicht-optionaler `@Environment`-Wert würde in dem Fall abstürzen.
    @Environment(SelectionMirror.self) private var selection: SelectionMirror?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: selection?.clientID) { _, _ in onChange() }
            .onChange(of: selection?.itemID) { _, _ in onChange() }
    }
}
