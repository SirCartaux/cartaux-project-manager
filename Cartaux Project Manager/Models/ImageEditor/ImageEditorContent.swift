//
//  ImageEditorContent.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Der INHALT einer Ebene – Bild, Text, Form oder
//  Pfad. Die Transformation (Lage, Größe, Drehung) steht bewusst NICHT
//  hier, sondern in `ImageEditorLayer.transform`: Sie gilt für jede
//  Inhaltsart gleich und wird vom Zeichenkern an einer einzigen Stelle
//  angewandt.
//

import Foundation
import CoreGraphics

// MARK: - Woher das Bild kommt

/// Verweist auf die Bilddaten einer Bildebene.
///
/// ⚠️ WARUM DREI FÄLLE UND NICHT NUR EIN PFAD:
/// * `.projectFile` – der Normalfall: Das Bild liegt im Projektordner, auf
///   den die App ohnehin Zugriff hat (Sicherheits-Lesezeichen des
///   Gesamtordners). Es wird NICHT kopiert; eine 40-MB-Aufnahme soll nicht
///   ein zweites Mal im Dokument stehen.
/// * `.externalFile` – ein Bild von außerhalb (z. B. aus dem Finder
///   hereingezogen). Der Zugriff läuft über ein eigenes
///   Sicherheits-Lesezeichen, damit er auch nach einem Neustart noch gilt.
/// * `.embedded` – die Daten stecken im Dokument selbst. Das ist der Fall,
///   in den eine VORLAGE (siehe `ImageEditorTemplateStore`) überführt wird:
///   Nur so bleibt eine Vorlage eigenständig und funktioniert auch dann
///   noch, wenn das Ursprungsbild verschoben oder gelöscht wurde.
nonisolated enum ImageEditorImageSource: Codable, Hashable, Sendable {

    case projectFile(fileName: String)
    case externalFile(path: String, bookmark: Data?)
    case embedded(pngData: Data)

    /// Kurzbezeichnung für die Oberfläche („Bild austauschen", Ebenenliste).
    var displayName: String {
        switch self {
        case .projectFile(let fileName):
            return fileName
        case .externalFile(let path, _):
            return (path as NSString).lastPathComponent
        case .embedded:
            return "Eingebettetes Bild"
        }
    }
}

/// Eine Bildebene: das Bild selbst plus die optionale Freistellungsmaske.
nonisolated struct ImageEditorImageContent: Codable, Hashable, Sendable {

    var source: ImageEditorImageSource
    /// Die Pixelmaße des Bildes. Wird beim Laden einmal festgehalten, damit
    /// die Ebene auch dann korrekt angezeigt und skaliert werden kann, wenn
    /// die Datei (noch) nicht gelesen ist.
    var pixelSize: CGSize

    /// Die Freistellungsmaske als PNG mit weißer Farbe und veränderlicher
    /// Deckkraft: Ein Wert von 1 heißt „behalten", 0 heißt „weggerechnet".
    ///
    /// ⚠️ BEWUSST NICHT-DESTRUKTIV: Das Entfernen des Hintergrunds schreibt
    /// nie in das Originalbild, sondern legt (bzw. erweitert) diese Maske.
    /// Damit ist jede Freistellung jederzeit wieder aufhebbar – ein
    /// Radierer, der die Originalpixel überschreibt, wäre eine Einbahnstraße,
    /// und gerade beim Bauen von Overlays probiert man mehrere Wege aus.
    var cutoutMask: Data?

    /// Für Vorlagen: Ersetzen dieses Bildes durch ein anderes, ohne die
    /// Ebene neu aufzubauen.
    var isReplaceable: Bool = true

    var hasCutout: Bool { cutoutMask != nil }
}

// MARK: - Text

/// Die Ausrichtung des Textes innerhalb seines Textrahmens – genau die vier
/// Fälle, die Illustrator unter „Bündigkeit" kennt.
nonisolated enum ImageEditorTextAlignment: String, Codable, CaseIterable, Identifiable, Sendable {

    case leading
    case center
    case trailing
    case justified

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leading: return "Linksbündig"
        case .center: return "Zentriert"
        case .trailing: return "Rechtsbündig"
        case .justified: return "Blocksatz"
        }
    }

    var symbolName: String {
        switch self {
        case .leading: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .trailing: return "text.alignright"
        case .justified: return "text.justify"
        }
    }
}

/// Eine Textebene.
nonisolated struct ImageEditorTextContent: Codable, Hashable, Sendable {

    var text: String = "Text"
    /// PostScript-Name der Schrift. Leer bedeutet: Systemschrift. Ein leerer
    /// Wert ist der ehrlichere Standard – der PostScript-Name einer
    /// Systemschrift ist von macOS-Version zu macOS-Version verschieden.
    var fontName: String = ""
    var fontSize: Double = 96

    /// Laufweite (Buchstabenabstand) in Punkt. Positiv = weiter, negativ =
    /// enger – der „Tracking"-Regler aus Illustrator.
    var tracking: Double = 0
    /// Zeilenabstand als Vielfaches der Schriftgröße (1,2 = 120 %).
    var lineHeight: Double = 1.15

    /// Waagerechte und senkrechte Streckung (Illustrators „Breite/Höhe" der
    /// Buchstaben). 1 = unverzerrt.
    var horizontalScale: Double = 1
    var verticalScale: Double = 1

    var alignment: ImageEditorTextAlignment = .center
    var color: ImageEditorColor = .white
    var isAllCaps: Bool = false
    /// Fett/Kursiv nur, solange die gewählte Schrift sie kennt (siehe
    /// `ImageEditorFontCatalog`).
    var isBold: Bool = false
    var isItalic: Bool = false

    /// Ist der Rahmen automatisch so groß wie der Text? Solange ja, wächst
    /// der Rahmen beim Tippen mit. Zieht der Nutzer an den Anfasserpunkten,
    /// wird daraus ein fester Rahmen (mit Umbruch) – das Textverhalten aus
    /// Illustrator.
    var isAutoSizedBox: Bool = true

    var isPlaceholderText: Bool = false

    /// Der Text, wie er gezeichnet wird (Großbuchstaben-Option angewandt).
    var renderedText: String {
        isAllCaps ? text.uppercased() : text
    }

    static let `default` = ImageEditorTextContent()
}

// MARK: - Form

nonisolated enum ImageEditorShapeKind: String, Codable, CaseIterable, Identifiable, Sendable {

    case rectangle
    case roundedRectangle
    case ellipse
    case triangle
    case polygon
    case star
    case line
    case arrow
    case speechBubble

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rectangle: return "Rechteck"
        case .roundedRectangle: return "Abgerundetes Rechteck"
        case .ellipse: return "Ellipse"
        case .triangle: return "Dreieck"
        case .polygon: return "Vieleck"
        case .star: return "Stern"
        case .line: return "Linie"
        case .arrow: return "Pfeil"
        case .speechBubble: return "Sprechblase"
        }
    }

    var symbolName: String {
        switch self {
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .ellipse: return "circle"
        case .triangle: return "triangle"
        case .polygon: return "hexagon"
        case .star: return "star"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.right"
        case .speechBubble: return "bubble.left"
        }
    }

    /// Formen ohne Fläche – bei ihnen ist nur die Kontur sinnvoll.
    var isLinear: Bool {
        self == .line || self == .arrow
    }
}

/// Eine Formebene. Die Maße stecken in `ImageEditorLayer.transform.size`,
/// die Form selbst ist damit immer auf ihre Box bezogen und bleibt beim
/// Skalieren sauber.
nonisolated struct ImageEditorShapeContent: Codable, Hashable, Sendable {

    var kind: ImageEditorShapeKind = .roundedRectangle
    /// Eckenradius für das abgerundete Rechteck (und die Sprechblase).
    var cornerRadius: Double = 28
    /// Ecken des Vielecks (3 … 24).
    var polygonSides: Int = 6
    /// Zacken des Sterns (3 … 24).
    var starPoints: Int = 5
    /// Wie weit die inneren Zacken nach innen reichen (0,1 … 0,9).
    var starInnerRatio: Double = 0.45
    /// Unten spitz zulaufender „Schwanz" der Sprechblase, als Anteil der
    /// Boxbreite (0 … 0,5).
    var bubbleTailWidth: Double = 0.18

    var fill: ImageEditorFill = .solid(ImageEditorColor.accent)
    var strokeColor: ImageEditorColor = .white
    var strokeWidth: Double = 0

    var hasStroke: Bool { strokeWidth > 0.01 }
}

// MARK: - Pfad (Stift)

/// Ein Stützpunkt des Stift-Werkzeugs.
///
/// ⚠️ Die Koordinaten sind auf 0 … 1 NORMiert und beziehen sich auf die
/// Box der Ebene (`ImageEditorLayer.transform.size`). Damit bleibt ein Pfad
/// beim Skalieren in Form, und die Umrechnung zwischen Dokument- und
/// Pfadkoordinaten ist eine einzige Multiplikation.
nonisolated struct ImageEditorPenNode: Codable, Hashable, Identifiable, Sendable {

    var id: UUID = UUID()
    var point: CGPoint
    /// Ausgleichspunkte als VERSATZ vom Ankerpunkt (ebenfalls 0 … 1).
    /// Beide bei (0,0) heißt: eckiger Stützpunkt.
    var controlIn: CGPoint = .zero
    var controlOut: CGPoint = .zero

    var isCorner: Bool {
        controlIn == .zero && controlOut == .zero
    }

    init(id: UUID = UUID(), point: CGPoint, controlIn: CGPoint = .zero, controlOut: CGPoint = .zero) {
        self.id = id
        self.point = point
        self.controlIn = controlIn
        self.controlOut = controlOut
    }
}

/// Eine mit dem Stift gezeichnete Ebene (Pfad mit bearbeitbaren Stützpunkten).
nonisolated struct ImageEditorPenContent: Codable, Hashable, Sendable {

    var nodes: [ImageEditorPenNode] = []
    var isClosed: Bool = true
    var fill: ImageEditorFill = .solid(ImageEditorColor.accent)
    var strokeColor: ImageEditorColor = .white
    var strokeWidth: Double = 0

    var hasStroke: Bool { strokeWidth > 0.01 }
}

// MARK: - Der Inhalt einer Ebene

nonisolated enum ImageEditorLayerContent: Codable, Hashable, Sendable {

    case image(ImageEditorImageContent)
    case text(ImageEditorTextContent)
    case shape(ImageEditorShapeContent)
    case pen(ImageEditorPenContent)

    /// Kurzbezeichnung für die Ebenenliste, wenn die Ebene keinen eigenen
    /// Namen hat.
    var defaultName: String {
        switch self {
        case .image: return "Bild"
        case .text: return "Text"
        case .shape(let shape): return shape.kind.title
        case .pen: return "Pfad"
        }
    }

    var symbolName: String {
        switch self {
        case .image: return "photo"
        case .text: return "textformat"
        case .shape(let shape): return shape.kind.symbolName
        case .pen: return "scribble"
        }
    }

    var isImage: Bool {
        if case .image = self { return true }
        return false
    }

    var isText: Bool {
        if case .text = self { return true }
        return false
    }
}
