//
//  OrderedSelection.swift
//  Cartaux Project Manager
//
//  NEU (Mehrfachauswahl, 2026-09-30): Eine Auswahl, die sich die REIHENFOLGE
//  des Markierens merkt.
//

import Foundation

/// Eine Auswahl von Elementen, die sich die Reihenfolge des Markierens merkt.
///
/// ⚠️ WARUM NICHT `Set<UUID>`: Ein `Set` ist ausdrücklich UNGEORDNET
/// („unordered collection of unique elements"). Alles, was in der Reihenfolge
/// des Markierens passieren soll – zum Beispiel „umbenennen als `Name [1]`,
/// `Name [2]` …" – lässt sich damit prinzipiell nicht umsetzen, egal wie man
/// den Aufruf schreibt.
///
/// ⚠️ WARUM SIE SICH WIE EIN `Set` VERHÄLT: Die Auswahl wird an über 40
/// Stellen benutzt (Kacheln, ⌘/⇧-Klick, Kontextmenü, Drag & Drop, Löschen).
/// Wäre sie einfach ein `[UUID]`, müsste jede dieser Stellen umgeschrieben
/// werden – jede davon eine Gelegenheit, einen Fehler einzubauen. Diese
/// Struktur bietet deshalb dieselben Aufrufe wie ein `Set` (`contains`,
/// `count`, `isEmpty`, `first`, `insert`, `remove`, `removeAll`, `formUnion`,
/// `= [id]`) und legt die Reihenfolge nur obendrauf.
///
/// Die Reihenfolge ist die des MARKIERENS: „Älteste zuerst". Wer die zuletzt
/// markierte Datei braucht, nimmt `ordered.last`.
struct OrderedSelection<Element: Hashable> {

    /// Die Elemente in Markierungsreihenfolge (älteste zuerst).
    private(set) var ordered: [Element] = []

    /// Für schnelles `contains` – dieselben Elemente, ohne Reihenfolge.
    private var lookup: Set<Element> = []

    init() {}

    init(_ elements: some Sequence<Element>) {
        for element in elements {
            insert(element)
        }
    }

    // MARK: - Wie ein Set

    var isEmpty: Bool { ordered.isEmpty }

    var count: Int { ordered.count }

    var first: Element? { ordered.first }

    func contains(_ element: Element) -> Bool { lookup.contains(element) }

    @discardableResult
    mutating func insert(_ element: Element) -> (inserted: Bool, memberAfterInsert: Element) {
        guard !lookup.contains(element) else {
            return (false, element)
        }
        lookup.insert(element)
        ordered.append(element)
        return (true, element)
    }

    @discardableResult
    mutating func remove(_ element: Element) -> Element? {
        guard lookup.contains(element) else { return nil }
        lookup.remove(element)
        ordered.removeAll { $0 == element }
        return element
    }

    mutating func removeAll() {
        lookup.removeAll()
        ordered.removeAll()
    }

    /// Wie `Set.formUnion` – nur ergänzen, Vorhandenes bleibt stehen.
    ///
    /// Die neue Reihenfolge ist die der Übergabe, soweit sie noch nicht
    /// enthalten war; bereits markierte Elemente behalten ihren alten Platz.
    mutating func formUnion(_ other: some Sequence<Element>) {
        for element in other {
            insert(element)
        }
    }

    /// Wie `Set.subtract` – entfernt alles, was in der Übergabe steht.
    mutating func subtract(_ other: some Sequence<Element>) {
        for element in other {
            remove(element)
        }
    }

    /// Dieselben Elemente ohne Reihenfolge – für Aufrufe, die eine Menge
    /// erwarten (`deleteAssets(assetIDs:)` und Verwandte).
    var asSet: Set<Element> { lookup }

    // MARK: - Markierungsreihenfolge

    /// Das zuletzt markierte Element („der aktuelle Anker").
    var last: Element? { ordered.last }

    /// Markiert ein Element, das die Reihe ANFÜHRT – für den Fall, dass eine
    /// Auswahl ersetzt (nicht ergänzt) wird.
    mutating func replaceAll(with element: Element) {
        removeAll()
        insert(element)
    }
}

// MARK: - Übliche Erweiterungen

extension OrderedSelection: Sequence {

    func makeIterator() -> IndexingIterator<[Element]> {
        ordered.makeIterator()
    }
}

extension OrderedSelection: Equatable {

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.ordered == rhs.ordered
    }
}

// ⚠️ ENTFERNT: `ExpressibleByArrayLiteral`.
//
// Diese Bequemlichkeit (`selected = [eines]`) sah harmlos aus, hatte aber
// eine teure Nebenwirkung: Sie machte JEDES Array-Literal im gesamten Modul
// zu einem möglichen Kandidaten für `OrderedSelection`. `ProjectDetailView`
// ist rund 4600 Zeilen lang und ihr `body` eine einzige verkettete
// SwiftUI-Expression – dort reichte das, um den Compiler auszubremsen:
//
//     error: the compiler is unable to type-check this expression in
//     reasonable time; try breaking up the expression into distinct
//     sub-expressions
//
// Die betroffenen Stellen schreiben jetzt ausdrücklich
// `OrderedSelection([eines])`, damit die Absicht auch ohne Literal-Konvertierung
// klar bleibt.

extension OrderedSelection: CustomStringConvertible {

    var description: String { "OrderedSelection(\(ordered))" }
}
