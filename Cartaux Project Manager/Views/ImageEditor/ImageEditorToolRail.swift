//
//  ImageEditorToolRail.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die schmale Werkzeugleiste am linken Rand.
//
//  ⚠️ BEWUSST NUR SYMBOLE, KEIN TEXT:
//  Die Leiste ist der einzige feste Platzverbrauch des Fensters, und sie
//  soll der Zeichenfläche nichts wegnehmen. Der Name des Werkzeugs erscheint
//  als Kurzhinweis (`.help`), sodass man ihn beim Überfahren erfährt, ohne
//  ihn dauerhaft lesen zu müssen. Die Reihenfolge folgt Photoshop
//  (Auswählen, Zuschneiden, Freistellen, Pinsel, Text, Form, Stift, Pipette),
//  damit die Hand findet, was sie kennt.
//

import SwiftUI

struct ImageEditorToolRail: View {

    @Bindable var session: ImageEditorSession

    var body: some View {
        VStack(spacing: 2) {
            ForEach(ImageEditorTool.allCases) { tool in
                toolButton(tool)
            }

            Spacer(minLength: 8)
            Divider().padding(.horizontal, 6)

            // Die zwei Farbfelder unten entsprechen dem Vorbild: vorn die
            // Farbe für Text/Pfad, dahinter die Füllfarbe für Formen.
            colorWell
        }
        .padding(.vertical, 8)
        .frame(width: 44)
        .background(.bar)
    }

    // MARK: Werkzeugknopf

    private func toolButton(_ tool: ImageEditorTool) -> some View {
        let isActive = session.tool == tool

        return Button {
            session.tool = tool
            // Beim Wechsel des Werkzeugs eine laufende Stift-Skizze
            // abschließen statt sie stillschweigend zu verlieren.
            if tool != .pen, session.isDrawingPenPath {
                session.commitPenDraft()
            }
            if tool == .text {
                session.statusMessage = "Auf die Zeichenfläche klicken, um Text zu setzen."
            }
        } label: {
            Image(systemName: tool.symbolName)
                .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                .frame(width: 30, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isActive ? Color.accentColor.opacity(0.22) : Color.clear)
                )
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(tool.title + (tool.shortcut.map { "  (\($0.uppercased()))" } ?? ""))
    }

    // MARK: Farbfelder

    private var colorWell: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                // Hinteres Feld: Füllfarbe für Formen
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { session.fillColor.color },
                        set: { newValue in
                            if let converted = ImageEditorColor(nsColor: NSColor(newValue)) {
                                session.fillColor = converted
                                session.usesGradientFill = false
                            }
                        }
                    ),
                    supportsOpacity: true
                )
                .labelsHidden()
                .frame(width: 26, height: 26)
                .padding(.leading, 12)
                .padding(.top, 12)
                .help("Füllfarbe für Formen")

                // Vorderes Feld: Farbe für Text und Pfad
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { session.activeColor.color },
                        set: { newValue in
                            if let converted = ImageEditorColor(nsColor: NSColor(newValue)) {
                                session.activeColor = converted
                            }
                        }
                    ),
                    supportsOpacity: true
                )
                .labelsHidden()
                .frame(width: 26, height: 26)
                .help("Farbe für Text und Pfad")
            }
            .frame(width: 40, height: 40)
        }
        .padding(.bottom, 6)
    }
}
