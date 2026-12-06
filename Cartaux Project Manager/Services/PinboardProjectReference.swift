//
//  PinboardProjectReference.swift
//  Cartaux Project Manager
//


//
//  PinboardProjectReference.swift
//  Cartaux Project Manager
//

import Foundation
import UniformTypeIdentifiers
import CoreTransferable
// NEU (Bugfix "Drop passiert nichts"): Für den rohen `NSPasteboard.
// PasteboardType`-Konstanten unten.
import AppKit

// MARK: - Pinboard-Projekt-Referenz (Zonen-Feature, Projekt-Drag)

/// NEU (Zonen-Feature, Feature-Plan Abschnitt 6): Leichtgewichtiger
/// `Transferable`-Payload für das Ziehen eines Projekts aus
/// `ProjectListView` auf die Pinnwand eines (ggf. anderen) Kunden, um dort
/// eine neue Projekt-Zone zu erstellen (Nutzerfluss B, Feature-Plan
/// Abschnitt 1).
///
/// BEWUSST der leichtgewichtige SwiftUI-`.draggable(...)`-Weg (siehe
/// `ProjectListView.projectRow`) statt des schwereren, auf Datei-URLs
/// zugeschnittenen AppKit-Wegs aus `MultiFileDragHelper.swift` – siehe
/// Feature-Plan Abschnitt 6 für die ausführliche Begründung sowie den dort
/// beschriebenen AppKit-Fallback, falls sich SwiftUI-`.draggable` und die
/// eigene AppKit-Drop-View (`PinboardDropInteractionRepresentable`) beim
/// Implementieren doch nicht zuverlässig vertragen sollten.
///
/// `projectName` wird bewusst NICHT in `PinboardZoneLink.project`
/// persistiert (dort landet nur `projectId`, siehe Pinboard.swift) –
/// dient hier ausschließlich als sofort verfügbarer Hinweistext fürs
/// Erstellungs-Overlay ("Zone für Projekt „[Name]" auswählen…"), OHNE
/// dass dafür bereits WÄHREND des Drags `ProjectManager` befragt werden
/// müsste (der Ziel-Kunde der Pinnwand kennt das gezogene Projekt ja evtl.
/// gar nicht – es kann von einem ANDEREN Kunden stammen).
struct PinboardProjectReference: Codable, Hashable, Transferable {
    let projectId: UUID
    let projectName: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .cartauxProjectReference)
    }
}

extension UTType {
    /// NEU: Eigener, exportierter Pasteboard-Typ für `PinboardProjectReference`.
    /// WICHTIG beim Implementieren: `UTType(exportedAs:)` braucht einen
    /// passenden Eintrag unter "Exported Type Identifiers" in der
    /// Info.plist/im Package (conformsTo: `public.data`), sonst fällt
    /// dieser UTType zur Laufzeit auf einen generischen Typ zurück und die
    /// gezielte Pasteboard-Registrierung in
    /// `PinboardDropInteractionRepresentable.swift`
    /// (`NSPasteboard.PasteboardType(UTType.cartauxProjectReference.identifier)`)
    /// greift nicht mehr zuverlässig.
    static let cartauxProjectReference = UTType(exportedAs: "com.cartaux.projectReference")
}

// GEÄNDERT (Bugfix "Drop passiert nichts", 2. Anlauf): Die Konsole zeigt
// die eigentliche Ursache schwarz auf weiß: "Cannot find representation
// conforming to type 'dyn.xxxxx…'" – `NSItemProvider.
// registerDataRepresentation(forTypeIdentifier:)` verlangt einen ECHTEN,
// vom System als gültiger UTType erkannten Identifier. Ein rein
// selbstausgedachter String wie `"com.cartaux.projectReference"` (egal ob
// über `UTType(exportedAs:)` oder direkt als literaler
// `NSPasteboard.PasteboardType`-String) wird dafür OHNE einen
// entsprechenden Info.plist-Eintrag NICHT akzeptiert – das System ersetzt
// ihn intern durch einen automatisch generierten `dyn.xxxxx`-Platzhalter,
// dessen Daten-Laden fehlschlägt ("setting empty Data to pasteboard" – die
// Konsolen-Meldung). Ergebnis: Auf der Dropp-Seite kommt zwar der
// RICHTIGE Pasteboard-Typname an, aber mit LEEREN Daten – der
// `JSONDecoder`-Versuch in `projectReference(from:)` schlägt deshalb
// immer fehl, ohne dass sich das als Compile- oder Laufzeitfehler zeigt.
//
// Fix (ohne Info.plist-Änderung): Statt eines eigenen, unerklärten Typs
// den bereits vom System deklarierten Standard-UTType `public.data`
// (`UTType.data`) als reines Transportgefäß verwenden – der ist
// garantiert gültig, ohne jede eigene Deklaration. Die Unterscheidung
// "ist das wirklich unsere Projekt-Referenz (und nicht z.B. zufällig
// auch von einer Bilddatei mitgelieferte generische `public.data`-
// Repräsentation)?" übernimmt weiterhin allein der `JSONDecoder`-Versuch
// in `projectReference(from:)` (`try?` – schlägt der fehl, wird einfach
// zu den bestehenden Bild-/Web-Link-Prüfungen weitergereicht, siehe
// `zoneCreationCandidate(for:)`).
extension NSPasteboard.PasteboardType {
    static let cartauxProjectReference = NSPasteboard.PasteboardType(UTType.data.identifier)
}
