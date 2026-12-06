//
//  ImageEditorInspectorView.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Eigenschaftenleiste am rechten Rand.
//
//  ⚠️ SIE ZEIGT IMMER DAS, WAS GERADE AUSGEWÄHLT IST.
//  Ein eigenes „Werkzeug-Einstellungen"-Fenster wäre eine zweite Wahrheit
//  (dieselbe Schriftgröße an zwei Stellen) und würde beim Wechseln des
//  Werkzeugs auseinanderlaufen. Hier gibt es genau eine Leiste, und ihr
//  Inhalt hängt an der Auswahl: Leinwand → Dokumentgröße, Bild → Austauschen
//  und Freistellen, Text → Schrift und Bündigkeit, Form → Ecken und
//  Füllung, Pfad → Stützpunkte.
//
//  ⚠️ AUFBAU: Die Umschaltung ist eine `@ViewBuilder`-Eigenschaft
//  (`contentInspector`), und jeder Fall ist wieder eine eigene Eigenschaft.
//  Ein einziger, großer `body` würde hier denselben Typ-Prüfer überfordern,
//  an dem `ProjectDetailView` schon einmal gescheitert ist.
//

import SwiftUI

struct ImageEditorInspectorView: View {

    @Bindable var session: ImageEditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.selectedLayerIDs.count > 1 {
                        EmptyStateHint(
                            symbol: "square.on.square",
                            title: "\(session.selectedLayerIDs.count) Ebenen ausgewählt",
                            message: "Gemeinsam verschieben, duplizieren oder über „Ausrichten“ an der Leinwand ausrichten. Mit ⇧- oder ⌘-Klick Ebenen hinzufügen oder entfernen."
                        )
                    } else if let layer = session.selectedLayer {
                        layerHeader(layer).disabled(layer.isLocked)
                        transformSection(layer).disabled(layer.isLocked)
                        contentInspector(layer).disabled(layer.isLocked)
                        // Die Effekte gibt es für JEDE Ebenenart – ein
                        // Schlagschatten unter einem Pfad ist genauso
                        // sinnvoll wie unter einer Schrift.
                        ImageEditorEffectsInspector(session: session).disabled(layer.isLocked)
                    } else {
                        canvasSection
                        EmptyStateHint(
                            symbol: "cursorarrow.rays",
                            title: "Nichts ausgewählt",
                            message: "Klicke eine Ebene auf der Zeichenfläche an oder wähle sie in der Ebenenliste."
                        )
                    }
                }
                .padding(12)
            }
        }
        .frame(minWidth: 268)
    }

    // MARK: - Leinwand (keine Auswahl)

    @ViewBuilder
    private var canvasSection: some View {
        EditorSection("Leinwand") {
            EditorNumberRow(
                label: "Breite",
                value: Binding(
                    get: { session.document.canvasSize.width },
                    set: { newValue in
                        let height = session.document.canvasSize.height
                        session.resizeCanvas(
                            to: CGSize(width: max(16, newValue.rounded()), height: height),
                            keepLayersCentered: false
                        )
                    }
                ),
                range: 16...8000
            )

            EditorNumberRow(
                label: "Höhe",
                value: Binding(
                    get: { session.document.canvasSize.height },
                    set: { newValue in
                        let width = session.document.canvasSize.width
                        session.resizeCanvas(
                            to: CGSize(width: width, height: max(16, newValue.rounded())),
                            keepLayersCentered: false
                        )
                    }
                ),
                range: 16...8000
            )

            EditorFillField(
                label: "Hintergrund",
                fill: Binding(
                    get: { session.document.canvasBackground },
                    set: { newValue in
                        session.mutate(name: "Hintergrund ändern") { document in
                            document.canvasBackground = newValue
                        }
                    }
                )
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Gängige Formate")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(Self.presetSizes, id: \.1) { preset in
                        Button(preset.0) {
                            session.rescaleDocument(to: CGSize(width: preset.2, height: preset.3))
                        }
                        .controlSize(.small)
                        .help("\(Int(preset.2)) × \(Int(preset.3)) – alle Ebenen werden mit skaliert")
                    }
                }
            }
        }
    }

    private static let presetSizes: [(String, String, Double, Double)] = [
        ("16:9", "1920 × 1080", 1920, 1080),
        ("9:16", "1080 × 1920", 1080, 1920),
        ("1:1", "1080 × 1080", 1080, 1080),
        ("4:5", "1080 × 1350", 1080, 1350)
    ]

    // MARK: - Kopf der gewählten Ebene

    private func layerHeader(_ layer: ImageEditorLayer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: layer.content.symbolName)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Text(layer.name)
                    .font(.appFont(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if layer.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help("Diese Ebene ist gesperrt")
                }
            }

            HStack(spacing: 10) {
                EditorRow(label: "Deckkraft", labelWidth: 62) {
                    Slider(
                        value: Binding(
                            get: { layer.opacity },
                            set: { newValue in
                                session.updateSelectedLayer(name: "Deckkraft", record: false) { $0.opacity = newValue }
                            }
                        ),
                        in: 0...1,
                        onEditingChanged: { isEditing in
                            if !isEditing { session.commitCurrentEdit(name: "Deckkraft") }
                        }
                    )
                }
            }

            EditorRow(label: "Modus", labelWidth: 62) {
                Picker(
                    "",
                    selection: Binding(
                        get: { layer.blendMode },
                        set: { newValue in
                            session.updateSelectedLayer(name: "Füllmodus") { $0.blendMode = newValue }
                        }
                    )
                ) {
                    Section("Häufig") {
                        ForEach(ImageEditorBlendMode.common) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Section("Weitere") {
                        ForEach(ImageEditorBlendMode.advanced) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 168)
            }
        }
    }

    // MARK: - Lage und Größe

    @ViewBuilder
    private func transformSection(_ layer: ImageEditorLayer) -> some View {
        EditorSection("Lage und Größe", isInitiallyExpanded: true) {
            HStack(spacing: 8) {
                EditorNumberRow(
                    label: "X",
                    value: Binding(
                        get: { layer.center.x },
                        set: { newValue in
                            session.updateSelectedLayer(name: "Ebene verschieben") { $0.center.x = newValue }
                        }
                    ),
                    range: -4000...8000,
                    labelWidth: 18
                )
                EditorNumberRow(
                    label: "Y",
                    value: Binding(
                        get: { layer.center.y },
                        set: { newValue in
                            session.updateSelectedLayer(name: "Ebene verschieben") { $0.center.y = newValue }
                        }
                    ),
                    range: -4000...8000,
                    labelWidth: 18
                )
            }

            HStack(spacing: 8) {
                EditorNumberRow(
                    label: "B",
                    value: Binding(
                        get: { layer.size.width },
                        set: { newValue in
                            session.updateSelectedLayer(name: "Ebene skalieren") { $0.size.width = max(8, newValue) }
                        }
                    ),
                    range: 8...8000,
                    labelWidth: 18
                )
                EditorNumberRow(
                    label: "H",
                    value: Binding(
                        get: { layer.size.height },
                        set: { newValue in
                            session.updateSelectedLayer(name: "Ebene skalieren") { $0.size.height = max(8, newValue) }
                        }
                    ),
                    range: 8...8000,
                    labelWidth: 18
                )
            }

            EditorSliderRow(
                label: "Drehung",
                value: Binding(
                    get: { layer.rotation },
                    set: { newValue in
                        session.updateSelectedLayer(name: "Ebene drehen", record: false) { $0.rotation = newValue }
                    }
                ),
                range: -180...180,
                format: .degrees,
                onEditingEnd: { session.commitCurrentEdit(name: "Ebene drehen") }
            )

            HStack(spacing: 12) {
                Toggle("Waagerecht spiegeln", isOn: Binding(
                    get: { layer.isFlippedHorizontally },
                    set: { newValue in
                        session.updateSelectedLayer(name: "Ebene spiegeln") { $0.isFlippedHorizontally = newValue }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.appFont(size: 11))

                Toggle("Senkrecht", isOn: Binding(
                    get: { layer.isFlippedVertically },
                    set: { newValue in
                        session.updateSelectedLayer(name: "Ebene spiegeln") { $0.isFlippedVertically = newValue }
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.appFont(size: 11))
            }

            HStack(spacing: 6) {
                Button("Auf Fläche einpassen") {
                    session.updateSelectedLayer(name: "Ebene einpassen") { layer in
                        let canvas = session.document.canvasSize
                        let factor = min(
                            canvas.width * 0.95 / max(1, layer.size.width),
                            canvas.height * 0.95 / max(1, layer.size.height)
                        )
                        layer.size = CGSize(width: layer.size.width * factor, height: layer.size.height * factor)
                        layer.center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                    }
                }
                .controlSize(.small)

                Button("Mitte") {
                    session.updateSelectedLayer(name: "Ebene zentrieren") { layer in
                        layer.center = CGPoint(
                            x: session.document.canvasSize.width / 2,
                            y: session.document.canvasSize.height / 2
                        )
                    }
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Inhalt je Ebenenart

    @ViewBuilder
    private func contentInspector(_ layer: ImageEditorLayer) -> some View {
        switch layer.content {
        case .image:
            ImageInspectorSection(session: session, layer: layer)
        case .text:
            TextInspectorSection(session: session, layer: layer)
        case .shape:
            ShapeInspectorSection(session: session, layer: layer)
        case .pen:
            PenInspectorSection(session: session, layer: layer)
        }
    }
}

// MARK: - Kleiner leerer Hinweis

/// Ein freundlicher Hinweis statt einer leeren Fläche – man soll sehen, dass
/// hier etwas hingehört und wie man es bekommt.
struct EmptyStateHint: View {

    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.appFont(size: 12, weight: .semibold))
            Text(message)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 10)
    }
}
