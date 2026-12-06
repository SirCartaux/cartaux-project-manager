//
//  MasterAssetItem.swift
//  Cartaux Project Manager
//


import Foundation

/// NEU (Stammdateien-Feature): Ein Eintrag im clientweiten Stammasset-Baum –
/// entweder eine Referenz auf ein reales Asset (liegt physisch weiterhin in
/// genau einem Projekt) oder ein rein virtueller Ordner zum Gruppieren
/// mehrerer solcher Referenzen/Ordner. Bewusst EIGENER, von `ProjectAsset`
/// komplett losgelöster Typ statt eines neuen `AssetType`-Falls – siehe
/// Begründung in Abschnitt 0 des Feature-Plans: `ProjectAsset` wird an sehr
/// vielen Stellen geswitcht (Icon-Auswahl, Drag & Drop, Pfadauflösung), ein
/// neuer `AssetType`-Fall dort wäre riskant. Der Stammasset-Baum existiert
/// zudem clientweit genau EINMAL (nicht pro Projekt), siehe `Client.masterAssetItems`.
///
/// Kein eigener `id`-CodingKey nötig: Der synthetisierte `Codable` kodiert
/// über die Enum-Cases selbst (assoziierte Werte), `Identifiable` wird unten
/// manuell über die jeweilige `id` des assoziierten Werts implementiert.
enum MasterAssetItem: Codable, Identifiable, Hashable {
    case reference(MasterAssetReference)
    case folder(MasterAssetFolder)

    var id: UUID {
        switch self {
        case .reference(let ref): return ref.id
        case .folder(let folder): return folder.id
        }
    }
}

/// Referenziert ein reales `ProjectAsset` über sein Ursprungsprojekt.
/// `id == assetId`: Ein Asset kann immer nur EINMAL Stammasset sein (kein
/// Duplizieren), die `assetId` selbst ist daher als Identität ausreichend
/// und macht "ist X schon Stammasset?"-Prüfungen trivial (einfacher
/// Set-Vergleich statt einer zweiten UUID, siehe
/// `ProjectManager.allMasterAssetIDs`).
struct MasterAssetReference: Codable, Hashable, Identifiable {
    var id: UUID { assetId }
    var projectId: UUID
    var assetId: UUID
}

/// Virtueller Ordner innerhalb des Stammasset-Baums – rein zum optischen
/// Gruppieren, hat KEINE physische Entsprechung auf der Platte (anders als
/// die `.folder`-Fälle von `ProjectAsset`, die ebenfalls nur virtuell sind,
/// aber Assets desselben Projekts gruppieren).
struct MasterAssetFolder: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    var items: [MasterAssetItem] = []
    // NEU (Ein-/Ausklappen, analog zu `ProjectAsset.isExpanded`): `nil`
    // bedeutet "aufgeklappt" (Standardzustand für neu erzeugte Ordner UND
    // für alle bereits bestehenden, aus älteren Backups geladenen Ordner,
    // siehe `init(from:)` unten) – dasselbe optionale "nil == true"-Muster
    // wie bei `ProjectAsset`, damit ein fehlender Key beim Laden alter
    // Daten nicht extra behandelt werden muss.
    var isExpanded: Bool?

    init(id: UUID = UUID(), name: String, items: [MasterAssetItem] = [], isExpanded: Bool? = nil) {
        self.id = id
        self.name = name
        self.items = items
        self.isExpanded = isExpanded
    }

    // BUGFIX (Import alter Backups, gleiches Muster wie überall sonst in
    // diesem Projekt – siehe z.B. `Project.init(from:)`): Die
    // synthetisierte `Decodable`-Konformität ignoriert `= []`-Defaults bei
    // NICHT-optionalen Properties komplett. Fehlt `items` in einem älteren
    // Backup (z.B. weil ein Stammordner dort noch leer war und der Encoder
    // trotzdem immer den Key schreibt – als zusätzliche Absicherung für
    // künftige Formatänderungen trotzdem hier abgesichert), würde
    // `decode(from:)` sonst mit `keyNotFound` scheitern. Manueller
    // `init(from:)` mit `decodeIfPresent(...) ?? []`.
    //
    // GEÄNDERT (Ein-/Ausklappen): `isExpanded` fehlt in JEDEM bisher
    // gespeicherten Backup komplett (die Property ist brandneu) –
    // `decodeIfPresent` liefert dafür `nil`, was dank des "nil == true"-
    // Musters oben automatisch "aufgeklappt" bedeutet. Bestehende Ordner
    // erscheinen dadurch nach dem Update unverändert aufgeklappt.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        items = try container.decodeIfPresent([MasterAssetItem].self, forKey: .items) ?? []
        isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded)
    }
}
