//
//  DraggedAssetReference.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

// MARK: - Drag-Payload

/// NEU (Feature "Asset per Drag & Drop in ein anderes Projekt verschieben"):
/// Zusätzlicher, EIGENER Drag-Payload, den `AssetInteractionNSView`
/// (siehe `MultiFileDragHelper.swift`) neben den echten Datei-URLs mit auf
/// die Pasteboard legt.
///
/// Warum nicht einfach die ohnehin schon mitgezogenen Datei-URLs auf der
/// Empfängerseite auswerten (wie es `ProjectDetailView.findAsset(forDroppedURL:)`
/// für einzelne Dateien tut)? Weil das NUR für einzelne Dateien/Links
/// zuverlässig funktioniert: Beim Ziehen eines (virtuellen) Ordner-Assets
/// landen auf der Pasteboard lediglich die einzelnen Datei-URLs seiner
/// Kinder – ohne jede Information darüber, welche URLs zusammengehören und
/// zu welchem Ordner-Asset sie gehören. Mit diesem Payload wissen wir auf
/// der Empfängerseite dagegen EXAKT, welche Assets (Dateien, Links UND
/// ganze Ordner inkl. aller Kinder) aus welchem Projekt gezogen wurden –
/// ganz ohne Rekonstruktion über Dateipfade.
///
/// Die echten Datei-URLs derselben Drag-Session bleiben davon völlig
/// unberührt: Finder-Drops, der "+"-Button-Drop und das Rausziehen z.B. nach
/// Premiere Pro funktionieren unverändert weiter, sie ignorieren diesen
/// zusätzlichen Pasteboard-Typ schlicht.
struct DraggedAssetReference: Codable, Hashable {
    /// Die TOP-LEVEL-IDs der gezogenen Assets (bei Mehrfachauswahl mehrere).
    /// Kinder eines gezogenen Ordners stehen hier bewusst NICHT drin – sie
    /// hängen im Modell ohnehin am Ordner und werden beim Verschieben
    /// automatisch mitgenommen (siehe `ProjectManager.moveAssets(assetIDs:
    /// fromProject:toProject:client:)`).
    let assetIDs: [UUID]
    /// Projekt, aus dem gezogen wird. Bei Stammasset-Ordnerkindern ist das
    /// das URSPRUNGSPROJEKT, nicht zwangsläufig das gerade geöffnete.
    let sourceProjectID: UUID
    /// Kunde, zu dem Quell- (und zwingend auch Ziel-)Projekt gehören –
    /// siehe Kommentar in `ProjectManager.moveAssets(...)`: Ein
    /// kundenübergreifendes Verschieben ist bewusst NICHT vorgesehen.
    let clientID: UUID
}

extension NSPasteboard.PasteboardType {
    /// Eigener Pasteboard-Typ für `DraggedAssetReference`.
    ///
    /// WICHTIG (gleiche Falle wie bei `NSPasteboard.PasteboardType.cartauxProjectReference`,
    /// siehe dortigen Kommentar in `ProjectListView.onDrag`): Bewusst ein
    /// fest verdrahteter String-Literal statt `UTType(...).identifier` –
    /// ohne Info.plist-Deklaration würde Letzterer zur Laufzeit zu einem
    /// automatisch generierten, NICHT vorhersagbaren "dynamischen"
    /// Identifier, wodurch Zieh- und Dropp-Seite unterschiedliche Werte
    /// vergleichen würden.
    static let cartauxAssetReference = NSPasteboard.PasteboardType("com.cartaux.assetreference")
}

// MARK: - Drop-Ziel (AppKit)

/// NEU: Kleines, unsichtbares AppKit-Drop-Ziel für genau den obigen
/// Pasteboard-Typ – gleiches Prinzip, das die Pinnwand für
/// `PinboardProjectReference` bereits nutzt.
///
/// Warum AppKit statt SwiftUIs `.dropDestination`/`.onDrop`? Der Payload
/// kommt aus einer nativen `NSDraggingSession` (siehe
/// `AssetInteractionNSView.beginDragging`) und liegt dort als ROHE
/// Pasteboard-Daten unter einem selbst deklarierten Typ. SwiftUIs
/// Drop-APIs arbeiten dagegen über `NSItemProvider`-Bridging, das für
/// selbst deklarierte (nicht in der Info.plist registrierte) Typen
/// unzuverlässig ist. `draggingPasteboard.data(forType:)` liest die Daten
/// dagegen unverändert genau so wieder aus, wie sie geschrieben wurden.
///
/// WICHTIG (Platzierung): Diese View wird als `.background { ... }` unter
/// die Karten-Zeile gelegt, NICHT als `.overlay`. Sie überschreibt bewusst
/// KEINE Maus-Methoden – eine `NSView`, die `mouseDown` & Co. nicht selbst
/// implementiert, reicht die Events an die Responder-Kette weiter, sodass
/// das `.onTapGesture`/`.contextMenu`/`.onDrag` der darüberliegenden
/// SwiftUI-Zeile unverändert weiterfunktioniert. (Ein `hitTest`-Override
/// auf `nil` wäre KEINE Alternative: Damit würde AppKit die View auch als
/// Drag-Ziel komplett überspringen.)
struct AssetMoveDropTarget: NSViewRepresentable {
    /// Meldet, ob gerade ein passender Drag über dieser Zeile schwebt –
    /// für das Hover-Highlight der Karte.
    @Binding var isTargeted: Bool
    /// Wird beim tatsächlichen Loslassen mit dem dekodierten Payload
    /// aufgerufen (immer auf dem Main Thread).
    let onDrop: (DraggedAssetReference) -> Void

    func makeNSView(context: Context) -> AssetMoveDropTargetNSView {
        let view = AssetMoveDropTargetNSView()
        view.onTargetedChanged = { targeted in isTargeted = targeted }
        view.onDrop = onDrop
        view.registerForDraggedTypes([.cartauxAssetReference])
        return view
    }

    func updateNSView(_ nsView: AssetMoveDropTargetNSView, context: Context) {
        nsView.onTargetedChanged = { targeted in isTargeted = targeted }
        nsView.onDrop = onDrop
    }
}

final class AssetMoveDropTargetNSView: NSView {

    var onTargetedChanged: ((Bool) -> Void)?
    var onDrop: ((DraggedAssetReference) -> Void)?

    // WICHTIG (`.copy` statt `.move`): `AssetInteractionNSView` meldet als
    // `NSDraggingSource` grundsätzlich `.copy` als erlaubte Operation
    // (siehe `draggingSession(_:sourceOperationMaskFor:)` in
    // `MultiFileDragHelper.swift`). AppKit verschneidet Quell- und
    // Ziel-Maske: Gäbe dieses Ziel `.move` zurück, bliebe von der
    // Schnittmenge NICHTS übrig und der Drop würde schlicht nie
    // akzeptiert. Die Quell-Maske stattdessen auf `[.copy, .move]`
    // aufzubohren wäre die schlechtere Option – sie gilt auch für Drags
    // NACH DRAUSSEN (Finder), wo `.move` dann ein echtes Verschieben der
    // Originaldatei aus dem Projektordner heraus erlauben würde. Die
    // tatsächliche Semantik (verschieben, nicht kopieren) stellt ohnehin
    // `ProjectManager.moveAssets(...)` her, nicht diese Maske.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Self.reference(from: sender) != nil else { return [] }
        onTargetedChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.reference(from: sender) != nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargetedChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargetedChanged?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        Self.reference(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargetedChanged?(false)
        guard let reference = Self.reference(from: sender) else { return false }
        // Asynchron auf dem Main Thread: Der eigentliche Move mutiert das
        // `@Observable`-Modell (und löst damit einen SwiftUI-Update-Zyklus
        // aus) – das soll erst NACH dem Abschluss der Drag-Session
        // passieren, nicht mitten in AppKits Drop-Verarbeitung.
        let handler = onDrop
        DispatchQueue.main.async {
            handler?(reference)
        }
        return true
    }

    /// PERF: Zwischenspeicher für den zuletzt dekodierten Payload.
    /// `draggingEntered`/`draggingUpdated`/`prepareForDragOperation` feuern
    /// in AppKits Drag-Verarbeitung – `draggingUpdated` sogar in
    /// Mausbewegungsrate. Ohne diesen Cache wurde bei JEDEM Event erneut
    /// ein `JSONDecoder` allokiert und der komplette Payload dekodiert.
    ///
    /// Der Cache-Schlüssel besteht aus Pasteboard-Identität +
    /// `changeCount`: Der `changeCount` eines Pasteboards ändert sich nur,
    /// wenn tatsächlich neue Inhalte geschrieben werden, und die
    /// Pasteboard-Identität unterscheidet zwei (ggf. gleichzeitig
    /// vorhandene) Drag-Sessions mit zufällig gleichem `changeCount`.
    /// Solange beide gleich bleiben, ist das Dekodier-Ergebnis garantiert
    /// noch gültig. Zugriff erfolgt ausschließlich aus den
    /// Main-Thread-Drag-Callbacks von AppKit.
    private static var cachedReference: (pasteboard: ObjectIdentifier, changeCount: Int, reference: DraggedAssetReference?)?

    private static func reference(from sender: NSDraggingInfo) -> DraggedAssetReference? {
        let pasteboard = sender.draggingPasteboard
        let pasteboardID = ObjectIdentifier(pasteboard)
        let changeCount = pasteboard.changeCount

        if let cached = cachedReference,
           cached.pasteboard == pasteboardID,
           cached.changeCount == changeCount {
            return cached.reference
        }

        let decoded: DraggedAssetReference?
        if let data = pasteboard.data(forType: .cartauxAssetReference) {
            decoded = try? JSONDecoder().decode(DraggedAssetReference.self, from: data)
        } else {
            decoded = nil
        }
        cachedReference = (pasteboardID, changeCount, decoded)
        return decoded
    }
}