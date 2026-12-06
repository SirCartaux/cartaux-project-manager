//
//  ImageEditorPlaceholderPanel.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Das Platzhalter-Feld über der Zeichenfläche.
//
//  ⚠️ DAS IST DER KERN DER WIEDERVERWENDUNG.
//  Ein Overlay wird einmal gebaut und danach immer wieder gebraucht – nur
//  Text und Bild sind jedes Mal andere. Deshalb stehen genau diese beiden
//  Dinge hier gesammelt: die Textfelder und die Bildplätze. Man öffnet die
//  Vorlage, tippt den neuen Text, zieht ein neues Bild hinein, speichert –
//  fertig. Ohne dieses Feld müsste man die passende Ebene erst in der Liste
//  suchen und dort anklicken, was bei einem Overlay mit 15 Ebenen mühsam ist.
//
//  Das Feld erscheint NUR, wenn es etwas zu zeigen gibt – ein leeres Band
//  über der Zeichenfläche wäre nur verschenkter Platz.
//

import SwiftUI

struct ImageEditorPlaceholderPanel: View {

    @Bindable var session: ImageEditorSession
    @State private var isExpanded = true

    private var textPlaceholders: [ImageEditorLayer] {
        session.document.layers(matching: .textPlaceholder)
    }

    private var imageSlots: [ImageEditorLayer] {
        session.document.layers(matching: .imageSlot)
    }

    var body: some View {
        if textPlaceholders.isEmpty && imageSlots.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header
                if isExpanded {
                    Divider()
                    content
                }
            }
            .background(.bar)
        }
    }

    private var header: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 10))
                Text("Platzhalter")
                    .font(.appFont(size: 11, weight: .semibold))
                Text("\(textPlaceholders.count + imageSlots.count)")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Text und Bilder der Vorlage austauschen")
    }

    private var content: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(textPlaceholders) { layer in
                    textField(for: layer)
                }
                ForEach(imageSlots) { layer in
                    imageSlotField(for: layer)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxHeight: 84)
    }

    // MARK: Text

    @ViewBuilder
    private func textField(for layer: ImageEditorLayer) -> some View {
        if case .text(let content) = layer.content {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(layer.name)
                        .font(.appFont(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                TextField(
                    "",
                    text: Binding(
                        get: { content.text },
                        set: { session.setPlaceholderText(layerID: layer.id, text: $0, record: false) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.appFont(size: 11))
                .frame(width: 190)
                .onSubmit {
                    session.setPlaceholderText(layerID: layer.id, text: content.text)
                }

                // Mehrzeilige Platzhalter (Zitate, Untertitel) brauchen auch
                // Umbrüche – ein einzeiliges Feld würde sie verschlucken.
                if content.text.contains("\n") || content.text.count > 40 {
                    Text("Mehrzeilig – im Eigenschaftenbereich bearbeiten")
                        .font(.appFont(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(session.selectedLayerIDs.contains(layer.id) ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .onTapGesture { session.selectLayer(id: layer.id) }
        }
    }

    // MARK: Bild

    @ViewBuilder
    private func imageSlotField(for layer: ImageEditorLayer) -> some View {
        if case .image(let content) = layer.content {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(layer.name)
                        .font(.appFont(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if let thumbnail = thumbnailImage(for: content) {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Image(systemName: "photo")
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                    }

                    Button("Bild wählen …") {
                        session.replaceImageWithPanel(layerID: layer.id)
                    }
                    .controlSize(.small)
                }

                Text(content.source.displayName)
                    .font(.appFont(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(session.selectedLayerIDs.contains(layer.id) ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .onTapGesture { session.selectLayer(id: layer.id) }
        }
    }

    /// Ein kleines Vorschaubild der aktuellen Bildebene – damit man beim
    /// Austauschen sofort sieht, WAS man gerade ersetzt.
    private func thumbnailImage(for content: ImageEditorImageContent) -> NSImage? {
        guard let cgImage = session.imageStore.image(for: content.source, projectFolder: session.projectFolder) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
