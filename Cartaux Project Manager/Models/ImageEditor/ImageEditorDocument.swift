//
//  ImageEditorDocument.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Das Dokument – Leinwand und Ebenenstapel.
//
//  ⚠️ WARUM ALLES EIN REINER WERTTYP IST:
//  Der Rücknahme-Stapel (⌘Z) legt Momentaufnahmen des ganzen Dokuments ab
//  (siehe `ImageEditorHistory`). Bei einem Werttyp teilen sich aufeinander
//  folgende Fassungen automatisch den unveränderten Speicher (Copy-on-Write)
//  – eine Momentaufnahme kostet deshalb fast nichts. Wären Ebenen Klassen,
//  würde eine Rücknahme entweder nicht greifen (dieselbe Instanz) oder
//  müsste jeden Schritt von Hand zurückrechnen (fehleranfällig).
//

import Foundation
import CoreGraphics

// MARK: - Rolle einer Ebene

/// Wofür eine Ebene im Zusammenhang mit VORLAGEN steht. Eine normale
/// Overlay-Vorlage besteht fast immer aus festen Zierteilen und ein paar
/// Stellen, die sich pro Einsatz ändern: der Text und das Bild im Rahmen.
nonisolated enum ImageEditorRole: String, Codable, CaseIterable, Identifiable, Sendable {

    case normal
    /// Text, der bei jeder Wiederverwendung ausgetauscht wird – erscheint
    /// gesammelt im Feld „Platzhalter" über der Zeichenfläche.
    case textPlaceholder
    /// Bild, das ausgetauscht wird – nimmt ein neues Bild per Knopf oder
    /// Ziehen entgegen, ohne dass die Ebene neu aufgebaut wird.
    case imageSlot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .textPlaceholder: return "Platzhalter (Text)"
        case .imageSlot: return "Bildplatz"
        }
    }

    var symbolName: String {
        switch self {
        case .normal: return "square.dashed"
        case .textPlaceholder: return "text.cursor"
        case .imageSlot: return "photo.badge.plus"
        }
    }

    var isPlaceholder: Bool { self != .normal }
}

// MARK: - Die Ebene

nonisolated struct ImageEditorLayer: Identifiable, Codable, Hashable, Sendable {

    var id: UUID = UUID()
    var name: String = "Ebene"
    var isVisible: Bool = true
    var isLocked: Bool = false
    var opacity: Double = 1
    var blendMode: ImageEditorBlendMode = .normal

    /// Mittelpunkt der Ebene im Dokumentraum (Ursprung links oben, y nach
    /// unten – dieselbe Richtung wie in der Oberfläche, siehe
    /// `ImageEditorRenderEngine`).
    var center: CGPoint
    /// Größe der Box VOR Rotation, in Dokumentpixeln.
    var size: CGSize
    /// Drehung in Grad, im Uhrzeigersinn.
    var rotation: Double = 0
    var isFlippedHorizontally: Bool = false
    var isFlippedVertically: Bool = false

    var effects: ImageEditorEffects = .none
    var content: ImageEditorLayerContent
    var role: ImageEditorRole = .normal

    init(
        id: UUID = UUID(),
        name: String? = nil,
        center: CGPoint,
        size: CGSize,
        content: ImageEditorLayerContent,
        role: ImageEditorRole = .normal
    ) {
        self.id = id
        self.content = content
        self.role = role
        self.center = center
        self.size = size
        self.name = name ?? content.defaultName
    }
}

// MARK: - Geometrie der Ebene

extension ImageEditorLayer {

    /// Die vier Ecken der (gedrehten) Box im Dokumentraum – im
    /// Uhrzeigersinn ab links oben.
    var corners: [CGPoint] {
        let halfWidth = size.width / 2
        let halfHeight = size.height / 2
        let localCorners = [
            CGPoint(x: -halfWidth, y: -halfHeight),
            CGPoint(x: halfWidth, y: -halfHeight),
            CGPoint(x: halfWidth, y: halfHeight),
            CGPoint(x: -halfWidth, y: halfHeight)
        ]
        return localCorners.map { documentPoint(fromLocal: $0) }
    }

    /// Die kleinste achsenparallele Box um die gedrehte Ebene – die einzige
    /// Form, die für Treffer in einem Rechteck- und Rastervergleich (`CGRect`)
    /// gebraucht wird (Ebenenliste, Zuschneiden, Export-Beschnitt).
    var boundingBox: CGRect {
        let points = corners
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Rechnet einen Punkt des Dokumentraums in die lokale Ebene um (Ursprung
    /// = Mittelpunkt, ungedreht) – die Gegenrichtung zu `documentPoint`.
    func localPoint(fromDocument point: CGPoint) -> CGPoint {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let radians = -rotation * .pi / 180
        let rotatedX = dx * cos(radians) - dy * sin(radians)
        let rotatedY = dx * sin(radians) + dy * cos(radians)
        return CGPoint(
            x: isFlippedHorizontally ? -rotatedX : rotatedX,
            y: isFlippedVertically ? -rotatedY : rotatedY
        )
    }

    /// Rechnet einen lokalen Punkt der Ebene in den Dokumentraum um.
    func documentPoint(fromLocal point: CGPoint) -> CGPoint {
        let x = isFlippedHorizontally ? -point.x : point.x
        let y = isFlippedVertically ? -point.y : point.y
        let radians = rotation * .pi / 180
        let rotatedX = x * cos(radians) - y * sin(radians)
        let rotatedY = x * sin(radians) + y * cos(radians)
        return CGPoint(x: center.x + rotatedX, y: center.y + rotatedY)
    }

    /// Liegt `point` (Dokumentraum) innerhalb der Ebenenbox?
    func contains(documentPoint point: CGPoint) -> Bool {
        let local = localPoint(fromDocument: point)
        return abs(local.x) <= size.width / 2 && abs(local.y) <= size.height / 2
    }

    /// Liegt `point` innerhalb der Box, mit einem zusätzlichen Rand in
    /// Dokumentpixeln? Für Anfasserpunkte, die etwas außerhalb sitzen
    /// dürfen (weil sie auf der Kante liegen und sonst nur halb greifbar
    /// wären).
    func contains(documentPoint point: CGPoint, tolerance: CGFloat) -> Bool {
        let local = localPoint(fromDocument: point)
        return abs(local.x) <= size.width / 2 + tolerance
            && abs(local.y) <= size.height / 2 + tolerance
    }
}

// MARK: - Das Dokument

nonisolated struct ImageEditorDocument: Codable, Hashable, Sendable {

    /// Maße der Leinwand in Pixeln.
    var canvasSize: CGSize
    /// Hintergrund der Leinwand. `.none` lässt durchscheinen – die
    /// Schachbrettfläche in der Oberfläche zeigt das Transparente an.
    var canvasBackground: ImageEditorFill = .none
    /// Reihenfolge von UNTEN nach OBEN: Index 0 liegt zuunterst.
    var layers: [ImageEditorLayer] = []
    var title: String = "Unbenannt"

    init(canvasSize: CGSize, canvasBackground: ImageEditorFill = .none, layers: [ImageEditorLayer] = [], title: String = "Unbenannt") {
        self.canvasSize = canvasSize
        self.canvasBackground = canvasBackground
        self.layers = layers
        self.title = title
    }

    static let defaultCanvasSize = CGSize(width: 1920, height: 1080)

    /// Ein leeres Dokument in der Standardgröße für Overlays (16:9).
    static func empty(width: Double = 1920, height: Double = 1080) -> ImageEditorDocument {
        ImageEditorDocument(canvasSize: CGSize(width: width, height: height))
    }

    var isEmpty: Bool { layers.isEmpty }

    var canvasRect: CGRect {
        CGRect(origin: .zero, size: canvasSize)
    }

    var pixelWidth: Int { max(1, Int(canvasSize.width.rounded())) }
    var pixelHeight: Int { max(1, Int(canvasSize.height.rounded())) }

    // MARK: Zugriff auf Ebenen

    func layer(withID id: UUID) -> ImageEditorLayer? {
        layers.first { $0.id == id }
    }

    func index(ofLayerWithID id: UUID) -> Int? {
        layers.firstIndex { $0.id == id }
    }

    /// Die oberste Ebene, die `point` trifft – die, die der Nutzer mit einem
    /// Klick meint (wie in Photoshop). Gesperrte und unsichtbare Ebenen
    /// zählen nicht mit.
    @MainActor func topmostLayer(at point: CGPoint) -> ImageEditorLayer? {
        layers.reversed().first { layer in
            guard layer.isVisible, !layer.isLocked else { return false }
            return layer.contains(documentPoint: point)
        }
    }

    /// Alle Ebenen mit einer der Rollen – die Grundlage der
    /// Platzhalter-Liste (siehe `ImageEditorPlaceholderPanel`).
    func layers(matching role: ImageEditorRole) -> [ImageEditorLayer] {
        layers.filter { $0.role == role }
    }

    var placeholderLayers: [ImageEditorLayer] {
        layers.filter { $0.role.isPlaceholder }
    }

    // MARK: Veränderungen

    /// Setzt eine Ebene neu ein. Der Aufrufer arbeitet danach bewusst mit
    /// dem ZURÜCKGEGEBENEN Kennzeichen, damit er bei einem Treffer nicht
    /// versehentlich „nichts passiert" annimmt.
    @discardableResult
    mutating func update(_ layer: ImageEditorLayer) -> Bool {
        guard let index = index(ofLayerWithID: layer.id) else { return false }
        layers[index] = layer
        return true
    }

    mutating func removeLayer(id: UUID) {
        layers.removeAll { $0.id == id }
    }

    /// Fügt eine Ebene ganz oben ein.
    mutating func append(_ layer: ImageEditorLayer) {
        layers.append(layer)
    }

    /// Legt eine Kopie direkt über dem Original ab – mit neuem Namen und
    /// leichtem Versatz, damit man sieht, dass es eine Kopie ist (⌘D).
    mutating func duplicateLayer(id: UUID) -> UUID? {
        guard let index = index(ofLayerWithID: id) else { return nil }
        var copy = layers[index]
        copy.id = UUID()
        copy.name = "\(copy.name) Kopie"
        copy.center = CGPoint(x: copy.center.x + 20, y: copy.center.y + 20)
        layers.insert(copy, at: index + 1)
        return copy.id
    }

    /// Verschiebt eine Ebene innerhalb des Stapels. `offset` ist die Zahl
    /// der Plätze nach OBEN (positiv) bzw. unten (negativ).
    mutating func moveLayer(id: UUID, by offset: Int) {
        guard let index = index(ofLayerWithID: id) else { return }
        let target = min(max(0, index + offset), layers.count - 1)
        guard target != index else { return }
        let layer = layers.remove(at: index)
        layers.insert(layer, at: target)
    }

    /// Zentriert alle Ebenen auf der Leinwandmitte – für den Fall, dass die
    /// Leinwand nachträglich zugeschnitten wurde.
    mutating func centerAllLayers() {
        let mid = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        for index in layers.indices {
            layers[index].center = mid
        }
    }

    /// Zuschneiden: Die Leinwand wird kleiner, alle Ebenen wandern um den
    /// Beschnitt mit. Bewusst in EINER Funktion, weil beides zusammen
    /// passieren muss – ein Zuschnitt ohne das Verschieben der Ebenen
    /// schneidet die Zeichnung falsch an.
    mutating func crop(to rect: CGRect) {
        let clamped = rect.intersection(canvasRect)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { return }
        canvasSize = CGSize(width: clamped.width.rounded(), height: clamped.height.rounded())
        for index in layers.indices {
            layers[index].center = CGPoint(
                x: layers[index].center.x - clamped.origin.x,
                y: layers[index].center.y - clamped.origin.y
            )
        }
    }
}
