//
//  ImageEditorSession+Editing.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Schreibwege für die Eigenschaftenleiste.
//
//  ⚠️ WARUM DIESE KURZEN HÜLLEN:
//  Die Eigenschaftenleiste hat über hundert Bedienelemente. Jedes müsste
//  sonst selbst „Ebene heraussuchen, auspacken, ändern, einpacken,
//  aufzeichnen" schreiben – das wären hunderte Zeilen fast gleicher Code,
//  und jede vergessene Zeile wäre ein Bedienelement, das nichts tut.
//  Mit diesen Hüllen lautet ein Textfeld: „ändere die Schriftgröße".
//

import Foundation

extension ImageEditorSession {

    // MARK: - Die ganze Ebene

    func updateSelectedLayer(name: String, record: Bool = true, _ change: (inout ImageEditorLayer) -> Void) {
        guard var layer = requireEditableLayer(for: name) else { return }
        change(&layer)
        mutate(name: name, record: record) { document in
            document.update(layer)
        }
    }

    /// Wird beim Loslassen eines Schiebereglers gerufen – siehe
    /// `EditorSliderRow.onEditingEnd`.
    func commitCurrentEdit(name: String) {
        endMutation(name: name)
    }

    // MARK: - Der Inhalt

    /// Verändert den Inhalt, wenn er zur erwarteten Art passt.
    private func updateSelectedContent(
        name: String,
        record: Bool,
        _ change: (inout ImageEditorLayerContent) -> Void
    ) {
        guard var layer = requireEditableLayer(for: name) else { return }
        var content = layer.content
        change(&content)
        layer.content = content
        mutate(name: name, record: record) { document in
            document.update(layer)
        }
    }

    func updateSelectedText(name: String, record: Bool = true, _ change: (inout ImageEditorTextContent) -> Void) {
        updateSelectedContent(name: name, record: record) { content in
            guard case .text(var text) = content else { return }
            change(&text)
            content = .text(text)
        }
    }

    func updateSelectedShape(name: String, record: Bool = true, _ change: (inout ImageEditorShapeContent) -> Void) {
        updateSelectedContent(name: name, record: record) { content in
            guard case .shape(var shape) = content else { return }
            change(&shape)
            content = .shape(shape)
        }
    }

    func updateSelectedPen(name: String, record: Bool = true, _ change: (inout ImageEditorPenContent) -> Void) {
        updateSelectedContent(name: name, record: record) { content in
            guard case .pen(var pen) = content else { return }
            change(&pen)
            content = .pen(pen)
        }
    }

    func updateSelectedImage(name: String, record: Bool = true, _ change: (inout ImageEditorImageContent) -> Void) {
        updateSelectedContent(name: name, record: record) { content in
            guard case .image(var image) = content else { return }
            change(&image)
            content = .image(image)
        }
    }

    /// Die Effekte (in Photoshop „Blending Options") der ausgewählten Ebene.
    func updateSelectedEffects(name: String, record: Bool = true, _ change: (inout ImageEditorEffects) -> Void) {
        guard var layer = requireEditableLayer(for: name) else { return }
        change(&layer.effects)
        mutate(name: name, record: record) { document in
            document.update(layer)
        }
    }

    // MARK: - Abgeleitete Anpassungen

    /// Nach einer Textänderung den automatischen Rahmen nachziehen – aber
    /// nur, wenn er automatisch ist. Ein fester Rahmen bleibt, wie er ist;
    /// sonst würde das Tippen die mühsam eingestellte Textfläche verschieben.
    func refitSelectedTextBox() {
        guard let layer = selectedLayer else { return }
        guard case .text(let content) = layer.content, content.isAutoSizedBox else { return }
        refitTextBox(layerID: layer.id, record: false)
    }
}
