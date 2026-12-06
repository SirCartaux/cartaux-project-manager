//
//  ImageEditorTool.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Werkzeuge der linken Leiste.
//

import Foundation

enum ImageEditorTool: String, CaseIterable, Identifiable, Sendable {

    /// Auswählen, verschieben, skalieren, drehen.
    case select
    /// Zuschneiden.
    case crop
    /// Freistellen per Farbe („Zauberstab").
    case magicWand
    /// In die Freistellungsmaske malen (wegräumen).
    case eraser
    /// Die Freistellungsmaske wieder herstellen („Radiergummi zurück").
    case restore
    /// Text setzen.
    case text
    /// Formen zeichnen.
    case shape
    /// Pfad mit bearbeitbaren Stützpunkten zeichnen (Stift).
    case pen
    /// Farbe aus dem Bild aufnehmen.
    case eyedropper

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Auswählen und verschieben"
        case .crop: return "Zuschneiden"
        case .magicWand: return "Zauberstab – Hintergrund per Farbe entfernen"
        case .eraser: return "Freistellen: wegräumen"
        case .restore: return "Freistellen: wiederherstellen"
        case .text: return "Text"
        case .shape: return "Form"
        case .pen: return "Stift – Pfad mit Stützpunkten"
        case .eyedropper: return "Farbe aufnehmen"
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "arrow.up.left.and.arrow.down.right"
        case .crop: return "crop"
        case .magicWand: return "wand.and.stars"
        case .eraser: return "eraser"
        case .restore: return "arrow.uturn.backward.square"
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .pen: return "pencil.tip"
        case .eyedropper: return "eyedropper"
        }
    }

    /// Tastenkürzel wie in Photoshop – wer die kennt, findet sich sofort
    /// zurecht. (Umsetzung siehe `ImageEditorWindowView.installKeyMonitor`.)
    var shortcut: Character? {
        switch self {
        case .select: return "v"
        case .crop: return "c"
        case .magicWand: return "w"
        case .eraser: return "e"
        case .restore: return "r"
        case .text: return "t"
        case .shape: return "u"
        case .pen: return "p"
        case .eyedropper: return "i"
        }
    }

    /// Braucht dieses Werkzeug eine ausgewählte Ebene, auf die es wirkt?
    var operatesOnSelectedLayer: Bool {
        switch self {
        case .magicWand, .eraser, .restore: return true
        default: return false
        }
    }
}

/// Welcher Teil eines Stift-Stützpunkts gerade bewegt wird.
///
/// ⚠️ Ein Stützpunkt hat drei greifbare Teile: den Anker selbst und zwei
/// Ausgleichspunkte (für die Kurven davor und danach). Ohne diese Angabe
/// wüsste das Ziehen nicht, welchen der drei man meint – die Ausgleichspunkte
/// liegen bei einem kurzen Stützpunktabstand nur wenige Punkte vom Anker
/// entfernt.
enum ImageEditorPenHandle: String, Sendable {

    case point
    case controlIn
    case controlOut

    var title: String {
        switch self {
        case .point: return "Stützpunkt"
        case .controlIn: return "Ausgleichspunkt (davor)"
        case .controlOut: return "Ausgleichspunkt (danach)"
        }
    }
}
