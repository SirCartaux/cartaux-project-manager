//
//  ImageEditorTemplateGalleryView.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Vorlagenverwaltung.
//
//  ⚠️ DAS IST DER GRUND, WARUM ES DIESEN EDITOR GIBT.
//  Ein Overlay wird einmal gebaut und danach viele Male gebraucht – nur mit
//  anderem Text und anderem Bild. Deshalb liegt hier nicht das fertige Bild,
//  sondern das DOKUMENT (Ebenen, Effekte, Positionen). Wer eine Vorlage
//  öffnet, tippt den neuen Text, wählt ein neues Bild und speichert.
//
//  ⚠️ DIE MINIATUR IST DER SCHLÜSSEL ZUR BRAUCHBARKEIT.
//  Eine Liste aus Namen allein wäre wertlos – nach zwei Wochen weiß niemand
//  mehr, was „Overlay 3" war. Deshalb wird beim Speichern ein kleines Bild
//  mit abgelegt und hier als Raster gezeigt.
//

import SwiftUI

struct ImageEditorTemplateGalleryView: View {

    @Bindable var session: ImageEditorSession
    @Environment(\.dismiss) private var dismiss

    @State private var savingCurrent = false
    @State private var templateName = ""
    @State private var templateToDelete: ImageEditorTemplate?

    private let columns = [GridItem(.adaptive(minimum: 168), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if session.templateStore.templates.isEmpty {
                EmptyStateHint(
                    symbol: "rectangle.on.rectangle.angled",
                    title: "Noch keine Vorlagen",
                    message: "Baue ein Overlay und speichere es als Vorlage – beim nächsten Einsatz tauschst du nur noch Text und Bild aus."
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(session.templateStore.templates) { template in
                            templateCard(template)
                        }
                    }
                    .padding(16)
                }
            }

            if savingCurrent {
                Divider()
                saveBar
            }
        }
        .disabled(session.isBusy)
        .overlay {
            if session.isBusy { ProgressView(session.busyMessage ?? "Bitte warten …").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)) }
        }
        .frame(minWidth: 560, minHeight: 420)
        .alert("Vorlage löschen?", isPresented: Binding(
            get: { templateToDelete != nil },
            set: { if !$0 { templateToDelete = nil } }
        )) {
            Button("Abbrechen", role: .cancel) { templateToDelete = nil }
            Button("Löschen", role: .destructive) {
                if let template = templateToDelete {
                    session.templateStore.delete(id: template.id)
                }
                templateToDelete = nil
            }
        } message: {
            Text("„\(templateToDelete?.name ?? "")" + "“ wird gelöscht.")
        }
    }

    // MARK: Kopf

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .foregroundStyle(Color.accentColor)
            Text("Vorlagen")
                .font(.appFont(size: 13, weight: .semibold))
            Spacer()

            Button {
                templateName = session.document.title
                savingCurrent.toggle()
            } label: {
                Label("Aktuelles als Vorlage", systemImage: "plus")
            }
            .controlSize(.small)

            Button("Schließen") { dismiss() }
                .controlSize(.small)
                .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Speicherleiste

    private var saveBar: some View {
        HStack(spacing: 8) {
            Text("Name")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
            TextField("z. B. Untere Drittel-Bauchbinde", text: $templateName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit { saveCurrent() }

            Button("Speichern") { saveCurrent() }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button("Abbrechen") { savingCurrent = false }
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func saveCurrent() {
        Task {
            guard await session.saveAsTemplate(name: templateName) else { return }
            savingCurrent = false
        }
    }

    // MARK: Karte

    private func templateCard(_ template: ImageEditorTemplate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.12))
                if let data = template.thumbnailPNG, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(height: 108)

            Text(template.name)
                .font(.appFont(size: 12, weight: .semibold))
                .lineLimit(1)

            HStack(spacing: 6) {
                Text(template.sizeLabel)
                if template.layerCount > 0 {
                    Text("· \(template.layerCount) Ebenen")
                }
                if template.placeholderCount > 0 {
                    Text("· \(template.placeholderCount) Platzhalter")
                }
            }
            .font(.appFont(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(1)

            HStack(spacing: 6) {
                Button("Verwenden") {
                    session.applyTemplate(id: template.id)
                    dismiss()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)

                Button("Umbenennen …") {
                    renameTemplate(template)
                }
                .controlSize(.small)

                Spacer()

                Button(role: .destructive) {
                    templateToDelete = template
                } label: {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }

    /// Umbenennen über einen kleinen Systemdialog – für einen einzelnen Namen
    /// braucht es kein eigenes Fenster.
    private func renameTemplate(_ template: ImageEditorTemplate) {
        let alert = NSAlert()
        alert.messageText = "Vorlage umbenennen"
        alert.informativeText = "Neuer Name für „\(template.name)" + "“:"
        alert.addButton(withTitle: "Umbenennen")
        alert.addButton(withTitle: "Abbrechen")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = template.name
        alert.accessoryView = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { return }
        session.templateStore.rename(id: template.id, to: newName)
    }
}
