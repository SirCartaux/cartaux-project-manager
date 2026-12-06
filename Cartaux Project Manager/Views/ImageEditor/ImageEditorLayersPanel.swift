//
//  ImageEditorLayersPanel.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Ebenenliste.
//
//  ⚠️ ANGEZEIGT WIRD OBEN NACH UNTEN, GESPEICHERT UNTEN NACH OBEN.
//  Im Dokument liegt Index 0 zuunterst (das ist die natürliche
//  Zeichenreihenfolge). In der Liste steht die oberste Ebene aber ganz oben –
//  so wie in jedem Bildprogramm und so, wie man einen Stapel Papier begreift.
//  Die Umkehrung passiert an genau EINER Stelle (`reversedLayers`), damit sie
//  nicht an fünf Stellen unterschiedlich gehandhabt wird.
//

import SwiftUI
import AppKit

struct ImageEditorLayersPanel: View {

    @Bindable var session: ImageEditorSession
    @State private var renamingLayerID: UUID?
    @State private var renameText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if session.selectedLayerIDs.count > 1 {
                Text("\(session.selectedLayerIDs.count) Ebenen ausgewählt")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            Divider()

            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(reversedLayers) { layer in
                        layerRow(layer)
                    }
                }
                .padding(6)
            }
        }
    }

    /// Die Ebenen in Anzeigereihenfolge (oberste zuerst).
    private var reversedLayers: [ImageEditorLayer] {
        session.document.layers.reversed()
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 6) {
            Text("Ebenen")
                .font(.appFont(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Spacer()

            // Reihenfolge
            Button {
                session.bringSelectionForward()
            } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedLayerIDs.isEmpty)
            .help("Ebene nach oben")

            Button {
                session.sendSelectionBackward()
            } label: {
                Image(systemName: "arrow.down")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedLayerIDs.isEmpty)
            .help("Ebene nach unten")

            Button {
                session.duplicateSelection()
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedLayerIDs.isEmpty)
            .help("Ebene duplizieren (⌘D)")

            Button(role: .destructive) {
                session.deleteSelection()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedLayerIDs.isEmpty)
            .help("Ebene löschen")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: Eine Zeile

    private func layerRow(_ layer: ImageEditorLayer) -> some View {
        let isSelected = session.selectedLayerIDs.contains(layer.id)

        return HStack(spacing: 6) {
            // Sichtbarkeit
            Button {
                session.toggleVisibility(layerID: layer.id)
            } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(layer.isVisible ? Color.primary : Color.secondary.opacity(0.6))
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(layer.isVisible ? "Ausblenden" : "Einblenden")

            // Symbol
            Image(systemName: layer.content.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            // Name – per Doppelklick umbenennbar, wie in der Bildliste
            if renamingLayerID == layer.id {
                TextField("", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(.appFont(size: 11))
                    .onSubmit { commitRename(layer) }
                    .onExitCommand { renamingLayerID = nil }
            } else {
                Text(layer.name)
                    .font(.appFont(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 2)

            // Platzhalter-Kennzeichnung
            if layer.role.isPlaceholder {
                Image(systemName: layer.role.symbolName)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.accentColor)
                    .help(layer.role.title)
            }

            // Effekte
            if layer.effects.enabledCount > 0 {
                Text("fx")
                    .font(.appFont(size: 9, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .help("\(layer.effects.enabledCount) Effekt(e) aktiv")
            }

            // Deckkraft in Kurzform
            if layer.opacity < 0.999 {
                Text("\(Int((layer.opacity * 100).rounded()))%")
                    .font(.appFont(size: 9))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            // Sperre
            Button {
                session.toggleLock(layerID: layer.id)
            } label: {
                Image(systemName: layer.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 10))
                    .foregroundStyle(layer.isLocked ? Color.primary : Color.secondary.opacity(0.5))
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(layer.isLocked ? "Entsperren" : "Sperren")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            let extend = !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty
            session.selectLayer(id: layer.id, extending: extend)
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                renameText = layer.name
                renamingLayerID = layer.id
            }
        )
        .contextMenu {
            Button("Duplizieren") {
                session.selectLayer(id: layer.id)
                session.duplicateSelection()
            }
            Button("Nach oben") {
                session.selectLayer(id: layer.id)
                session.bringSelectionForward()
            }
            Button("Nach unten") {
                session.selectLayer(id: layer.id)
                session.sendSelectionBackward()
            }
            Divider()
            if case .image(let imageContent) = layer.content {
                Button("Bild austauschen …") {
                    session.selectLayer(id: layer.id)
                    session.replaceImageWithPanel(layerID: layer.id)
                }
                if imageContent.hasCutout {
                    Button("Freistellung aufheben") {
                        session.clearCutout(layerID: layer.id)
                    }
                }
            }
            Divider()
            Menu("Rolle") {
                ForEach(ImageEditorRole.allCases) { role in
                    Button {
                        guard !layer.isLocked else { return }
                        var updated = layer
                        updated.role = role
                        session.mutate(name: "Rolle ändern") { document in
                            document.update(updated)
                        }
                    } label: {
                        if layer.role == role {
                            Label(role.title, systemImage: "checkmark")
                        } else {
                            Text(role.title)
                        }
                    }
                }
            }
            Divider()
            Button("Umbenennen …") {
                renameText = layer.name
                renamingLayerID = layer.id
            }
            Button("Löschen", role: .destructive) {
                session.selectLayer(id: layer.id)
                session.deleteSelection()
            }
        }
        .opacity(layer.isVisible ? 1 : 0.55)
    }

    private func commitRename(_ layer: ImageEditorLayer) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingLayerID = nil
        guard !layer.isLocked, !trimmed.isEmpty, trimmed != layer.name else { return }
        var updated = layer
        updated.name = trimmed
        session.mutate(name: "Ebene umbenennen") { document in
            document.update(updated)
        }
    }
}
