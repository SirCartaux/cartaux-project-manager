import Foundation

extension ImageEditorSession {
    enum CanvasAlignment: String, CaseIterable, Identifiable {
        case left, horizontalCenter, right, top, verticalCenter, bottom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .left: return "Links"
            case .horizontalCenter: return "Horizontal zentrieren"
            case .right: return "Rechts"
            case .top: return "Oben"
            case .verticalCenter: return "Vertikal zentrieren"
            case .bottom: return "Unten"
            }
        }
    }

    /// Ein Zug behält den Abstand zwischen Maus und Ebene bei. Alle Ebenen
    /// erhalten dieselbe Verschiebung aus dem Ausgangszustand.
    func moveLayers(from centers: [UUID: CGPoint], dragStart: CGPoint, dragCurrent: CGPoint) {
        guard !centers.isEmpty else { return }
        let dx = dragCurrent.x - dragStart.x
        let dy = dragCurrent.y - dragStart.y
        mutate(name: "Ebenen verschieben", record: false) { document in
            for (id, center) in centers {
                guard var layer = document.layer(withID: id), !layer.isLocked else { continue }
                layer.center = CGPoint(x: center.x + dx, y: center.y + dy)
                document.update(layer)
            }
        }
    }

    /// Die Auswahl bleibt als Gruppe zusammen; auch gedrehte Ebenen werden
    /// anhand ihrer tatsächlich sichtbaren Außenkanten ausgerichtet.
    func alignSelection(to alignment: CanvasAlignment) {
        let layers = selectedLayers.filter { !$0.isLocked }
        let corners = layers.flatMap(\.corners)
        guard let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
              let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max() else { return }
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        switch alignment {
        case .left: dx = -minX
        case .horizontalCenter: dx = (document.canvasSize.width - minX - maxX) / 2
        case .right: dx = document.canvasSize.width - maxX
        case .top: dy = -minY
        case .verticalCenter: dy = (document.canvasSize.height - minY - maxY) / 2
        case .bottom: dy = document.canvasSize.height - maxY
        }
        mutate(name: "Auswahl ausrichten") { document in
            for var layer in layers {
                layer.center.x += dx
                layer.center.y += dy
                document.update(layer)
            }
        }
    }
}
