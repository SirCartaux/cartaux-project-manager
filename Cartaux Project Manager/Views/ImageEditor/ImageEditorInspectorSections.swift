//
//  ImageEditorInspectorSections.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Inhalts-Abschnitte der Eigenschaftenleiste –
//  je einer für Bild, Text, Form und Pfad.
//
//  ⚠️ WARUM GETRENNT VON `ImageEditorInspectorView`:
//  Zwei Gründe. Erstens die Länge: Der Textabschnitt allein hat über ein
//  Dutzend Regler. Zweitens – und das ist der wichtigere – der Typ-Prüfer:
//  In diesem Projekt ist genau so ein Aufbau (`ProjectDetailView`) schon an
//  „unable to type-check this expression in reasonable time" gescheitert.
//  Getrennte Typen haben getrennte Prüf-Kontexte.
//

import SwiftUI

// MARK: - Bild

struct ImageInspectorSection: View {

    @Bindable var session: ImageEditorSession
    let layer: ImageEditorLayer

    var body: some View {
        EditorSection("Bild") {
            if case .image(let content) = layer.content {
                EditorRow(label: "Datei", labelWidth: 62) {
                    Text(content.source.displayName)
                        .font(.appFont(size: 11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: 168, alignment: .leading)
                }

                EditorRow(label: "Original", labelWidth: 62) {
                    Text("\(Int(content.pixelSize.width)) × \(Int(content.pixelSize.height)) px")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(spacing: 6) {
                    Button("Bild austauschen …") {
                        session.replaceImageWithPanel(layerID: layer.id)
                    }
                    .controlSize(.small)

                    if content.hasCutout {
                        Button("Freistellung aufheben") {
                            session.clearCutout(layerID: layer.id)
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                Text("Hintergrund entfernen")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)

                Button {
                    Task { await session.removeBackgroundAutomatically(layerID: layer.id) }
                } label: {
                    Label("Motiv automatisch erkennen", systemImage: "wand.and.stars.inverse")
                }
                .controlSize(.small)
                .disabled(layer.isLocked || session.isBusy)
                .help("Erkennt das Hauptmotiv und stellt alles andere frei")

                Text("Erkennt das Hauptmotiv selbst. Für einen einfarbigen Hintergrund ist der Zauberstab (W) meist treffsicherer.")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                // Zauberstab
                EditorSliderRow(
                    label: "Toleranz",
                    value: Binding(
                        get: { session.wandTolerance },
                        set: { session.wandTolerance = $0 }
                    ),
                    range: 0.02...0.9,
                    format: .percent,
                    labelWidth: 62
                )
                Toggle("Nur zusammenhängender Bereich", isOn: Binding(
                    get: { session.wandContiguous },
                    set: { session.wandContiguous = $0 }
                ))
                .toggleStyle(.checkbox)
                .font(.appFont(size: 11))

                Text("Mit dem Zauberstab (W) auf die Fläche klicken, die weg soll. Mehrere Klicks auf verschiedene Flächen sind möglich.")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                // Pinsel
                EditorSliderRow(
                    label: "Pinsel",
                    value: Binding(
                        get: { session.brushRadius },
                        set: { session.brushRadius = $0 }
                    ),
                    range: 8...400,
                    format: .pixels,
                    labelWidth: 62
                )
                EditorSliderRow(
                    label: "Härte",
                    value: Binding(
                        get: { session.brushHardness },
                        set: { session.brushHardness = $0 }
                    ),
                    range: 0...0.98,
                    format: .percent,
                    labelWidth: 62
                )

                Text("E (wegräumen) und R (wiederherstellen) malen in der Freistellung. Beides ist jederzeit umkehrbar – das Originalbild bleibt unangetastet.")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                EditorRow(label: "Als Platzhalter", labelWidth: 62) {
                    Toggle("", isOn: Binding(
                        get: { layer.role == .imageSlot },
                        set: { isOn in
                            session.updateSelectedLayer(name: "Rolle ändern") {
                                $0.role = isOn ? .imageSlot : .normal
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                Text("Bildplätze erscheinen oben im Platzhalter-Feld und lassen sich beim nächsten Einsatz mit einem Klick austauschen.")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Text

struct TextInspectorSection: View {

    @Bindable var session: ImageEditorSession
    let layer: ImageEditorLayer

    var body: some View {
        if case .text(let content) = layer.content {
            EditorSection("Text") {
                // Inhalt
                VStack(alignment: .leading, spacing: 4) {
                    Text("Inhalt")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                    TextEditor(
                        text: Binding(
                            get: { content.text },
                            set: { newValue in
                                session.updateSelectedText(name: "Text ändern", record: false) { $0.text = newValue }
                                session.refitSelectedTextBox()
                                // Siehe `scheduleHistoryCommit`: Die ganze
                                // Tipp-Serie wird EIN Rücknahmeschritt.
                                session.scheduleHistoryCommit(name: "Text ändern")
                            }
                        )
                    )
                    .font(.appFont(size: 12))
                    .frame(height: 68)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                    )
                }

                // Schrift
                EditorRow(label: "Schrift", labelWidth: 62) {
                    Picker(
                        "",
                        selection: Binding(
                            get: { ImageEditorFontCatalog.familyName(forPostScript: content.fontName) },
                            set: { family in
                                let postScript = family == "Systemschrift"
                                    ? ""
                                    : ImageEditorFontCatalog.postScriptName(forFamily: family)
                                session.updateSelectedText(name: "Schrift ändern") { $0.fontName = postScript }
                                session.refitSelectedTextBox()
                            }
                        )
                    ) {
                        Text("Systemschrift").tag("Systemschrift")
                        Divider()
                        ForEach(ImageEditorFontCatalog.families, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }

                HStack(spacing: 6) {
                    Toggle("Fett", isOn: Binding(
                        get: { content.isBold },
                        set: { newValue in
                            session.updateSelectedText(name: "Schriftschnitt ändern") { $0.isBold = newValue }
                            session.refitSelectedTextBox()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Toggle("Kursiv", isOn: Binding(
                        get: { content.isItalic },
                        set: { newValue in
                            session.updateSelectedText(name: "Schriftschnitt ändern") { $0.isItalic = newValue }
                            session.refitSelectedTextBox()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Toggle("GROSS", isOn: Binding(
                        get: { content.isAllCaps },
                        set: { newValue in
                            session.updateSelectedText(name: "Großbuchstaben") { $0.isAllCaps = newValue }
                            session.refitSelectedTextBox()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                }

                // Größe, Laufweite, Zeilenabstand
                EditorNumberRow(
                    label: "Größe",
                    value: Binding(
                        get: { content.fontSize },
                        set: { newValue in
                            session.updateSelectedText(name: "Schriftgröße", record: false) { $0.fontSize = max(1, newValue) }
                            session.refitSelectedTextBox()
                        }
                    ),
                    range: 1...2000,
                    labelWidth: 62
                )

                EditorSliderRow(
                    label: "Laufweite",
                    value: Binding(
                        get: { content.tracking },
                        set: { newValue in
                            session.updateSelectedText(name: "Laufweite", record: false) { $0.tracking = newValue }
                            session.refitSelectedTextBox()
                        }
                    ),
                    range: -30...120,
                    format: .raw,
                    labelWidth: 62,
                    onEditingEnd: {
                        session.commitCurrentEdit(name: "Laufweite")
                        session.refitTextBox(layerID: layer.id)
                    }
                )

                EditorSliderRow(
                    label: "Zeilen",
                    value: Binding(
                        get: { content.lineHeight },
                        set: { newValue in
                            session.updateSelectedText(name: "Zeilenabstand", record: false) { $0.lineHeight = newValue }
                            session.refitSelectedTextBox()
                        }
                    ),
                    range: 0.6...3,
                    format: .percent,
                    labelWidth: 62,
                    onEditingEnd: {
                        session.commitCurrentEdit(name: "Zeilenabstand")
                        session.refitTextBox(layerID: layer.id)
                    }
                )

                // Breite/Höhe der Buchstaben – das „Verzerren" aus Illustrator
                EditorSliderRow(
                    label: "Breite",
                    value: Binding(
                        get: { content.horizontalScale },
                        set: { newValue in
                            session.updateSelectedText(name: "Schrift strecken", record: false) { $0.horizontalScale = newValue }
                        }
                    ),
                    range: 0.3...3,
                    format: .percent,
                    labelWidth: 62,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schrift strecken") }
                )

                EditorSliderRow(
                    label: "Höhe",
                    value: Binding(
                        get: { content.verticalScale },
                        set: { newValue in
                            session.updateSelectedText(name: "Schrift strecken", record: false) { $0.verticalScale = newValue }
                        }
                    ),
                    range: 0.3...3,
                    format: .percent,
                    labelWidth: 62,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schrift strecken") }
                )

                // Bündigkeit
                EditorRow(label: "Bündig", labelWidth: 62) {
                    Picker("", selection: Binding(
                        get: { content.alignment },
                        set: { newValue in
                            session.updateSelectedText(name: "Bündigkeit") { $0.alignment = newValue }
                        }
                    )) {
                        ForEach(ImageEditorTextAlignment.allCases) { alignment in
                            Image(systemName: alignment.symbolName).tag(alignment)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { content.color },
                        set: { newValue in
                            session.updateSelectedText(name: "Textfarbe") { $0.color = newValue }
                        }
                    ),
                    labelWidth: 62
                )

                Toggle("Rahmen automatisch anpassen", isOn: Binding(
                    get: { content.isAutoSizedBox },
                    set: { newValue in
                        session.updateSelectedText(name: "Textrahmen") { $0.isAutoSizedBox = newValue }
                        session.refitSelectedTextBox()
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.appFont(size: 11))
                .help("Automatisch: Der Rahmen wächst mit dem Text. Fest: Der Text bricht an der Rahmenbreite um.")

                Divider()

                EditorRow(label: "Platzhalter", labelWidth: 62) {
                    Toggle("", isOn: Binding(
                        get: { layer.role == .textPlaceholder },
                        set: { isOn in
                            session.updateSelectedLayer(name: "Rolle ändern") {
                                $0.role = isOn ? .textPlaceholder : .normal
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                Text("Platzhaltertexte erscheinen oben im Platzhalter-Feld – dort tippt man sie beim nächsten Einsatz in einem Zug um.")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Form

struct ShapeInspectorSection: View {

    @Bindable var session: ImageEditorSession
    let layer: ImageEditorLayer

    var body: some View {
        if case .shape(let content) = layer.content {
            EditorSection("Form") {
                EditorRow(label: "Art", labelWidth: 62) {
                    Picker("", selection: Binding(
                        get: { content.kind },
                        set: { newValue in
                            session.updateSelectedShape(name: "Form ändern") { $0.kind = newValue }
                        }
                    )) {
                        ForEach(ImageEditorShapeKind.allCases) { kind in
                            Label(kind.title, systemImage: kind.symbolName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }

                // Eckenradius – nur, wo er etwas bewirkt.
                if content.kind == .roundedRectangle || content.kind == .speechBubble {
                    EditorSliderRow(
                        label: "Ecken",
                        value: Binding(
                            get: { content.cornerRadius },
                            set: { newValue in
                                session.updateSelectedShape(name: "Eckenradius", record: false) { $0.cornerRadius = newValue }
                            }
                        ),
                        range: 0...300,
                        format: .pixels,
                        labelWidth: 62,
                        onEditingEnd: { session.commitCurrentEdit(name: "Eckenradius") }
                    )
                }

                if content.kind == .polygon {
                    EditorSliderRow(
                        label: "Ecken",
                        value: Binding(
                            get: { Double(content.polygonSides) },
                            set: { newValue in
                                session.updateSelectedShape(name: "Vieleck-Ecken") { $0.polygonSides = Int(newValue.rounded()) }
                            }
                        ),
                        range: 3...24,
                        format: .raw,
                        labelWidth: 62
                    )
                }

                if content.kind == .star {
                    EditorSliderRow(
                        label: "Zacken",
                        value: Binding(
                            get: { Double(content.starPoints) },
                            set: { newValue in
                                session.updateSelectedShape(name: "Stern-Zacken") { $0.starPoints = Int(newValue.rounded()) }
                            }
                        ),
                        range: 3...24,
                        format: .raw,
                        labelWidth: 62
                    )
                    EditorSliderRow(
                        label: "Tiefe",
                        value: Binding(
                            get: { content.starInnerRatio },
                            set: { newValue in
                                session.updateSelectedShape(name: "Stern-Tiefe", record: false) { $0.starInnerRatio = newValue }
                            }
                        ),
                        range: 0.1...0.9,
                        format: .percent,
                        labelWidth: 62,
                        onEditingEnd: { session.commitCurrentEdit(name: "Stern-Tiefe") }
                    )
                }

                if content.kind == .speechBubble {
                    EditorSliderRow(
                        label: "Schwanz",
                        value: Binding(
                            get: { content.bubbleTailWidth },
                            set: { newValue in
                                session.updateSelectedShape(name: "Sprechblasen-Schwanz", record: false) { $0.bubbleTailWidth = newValue }
                            }
                        ),
                        range: 0...0.5,
                        format: .percent,
                        labelWidth: 62,
                        onEditingEnd: { session.commitCurrentEdit(name: "Sprechblasen-Schwanz") }
                    )
                }

                EditorFillField(
                    label: "Füllung",
                    fill: Binding(
                        get: { content.fill },
                        set: { newValue in
                            session.updateSelectedShape(name: "Füllung ändern") { $0.fill = newValue }
                        }
                    ),
                    labelWidth: 62
                )

                EditorSliderRow(
                    label: "Kontur",
                    value: Binding(
                        get: { content.strokeWidth },
                        set: { newValue in
                            session.updateSelectedShape(name: "Konturstärke", record: false) { $0.strokeWidth = newValue }
                        }
                    ),
                    range: 0...80,
                    format: .pixels,
                    labelWidth: 62,
                    onEditingEnd: { session.commitCurrentEdit(name: "Konturstärke") }
                )

                if content.hasStroke {
                    EditorColorField(
                        label: "Konturfarbe",
                        color: Binding(
                            get: { content.strokeColor },
                            set: { newValue in
                                session.updateSelectedShape(name: "Konturfarbe") { $0.strokeColor = newValue }
                            }
                        ),
                        labelWidth: 62
                    )
                }
            }
        }
    }
}

// MARK: - Pfad (Stift)

struct PenInspectorSection: View {

    @Bindable var session: ImageEditorSession
    let layer: ImageEditorLayer

    var body: some View {
        if case .pen(let content) = layer.content {
            EditorSection("Pfad") {
                EditorRow(label: "Punkte", labelWidth: 62) {
                    Text("\(content.nodes.count)")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Toggle("Pfad geschlossen", isOn: Binding(
                    get: { content.isClosed },
                    set: { newValue in
                        session.setPenClosed(layerID: layer.id, isClosed: newValue)
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.appFont(size: 11))

                if let nodeID = session.selectedPenNodeID,
                   let node = content.nodes.first(where: { $0.id == nodeID }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gewählter Stützpunkt")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            Toggle("Ecke", isOn: Binding(
                                get: { node.isCorner },
                                set: { isCorner in
                                    session.setSelectedPenNodeIsCorner(layerID: layer.id, isCorner: isCorner)
                                }
                            ))
                            .toggleStyle(.button)
                            .controlSize(.small)

                            Button("Löschen") {
                                session.deleteSelectedPenNode(layerID: layer.id)
                            }
                            .controlSize(.small)
                        }
                    }
                } else {
                    Text("Auf die Zeichenfläche klicken, um Punkte zu setzen. Klicken und ziehen erzeugt eine Kurve. Doppelklick auf eine Linie fügt einen Punkt ein.")
                        .font(.appFont(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if session.isDrawingPenPath {
                    HStack(spacing: 6) {
                        Button("Pfad abschließen") { session.commitPenDraft() }
                            .controlSize(.small)
                        Button("Verwerfen") { session.cancelPenDraft() }
                            .controlSize(.small)
                    }
                }

                Divider()

                EditorFillField(
                    label: "Füllung",
                    fill: Binding(
                        get: { content.fill },
                        set: { newValue in
                            session.updateSelectedPen(name: "Füllung ändern") { $0.fill = newValue }
                        }
                    ),
                    labelWidth: 62
                )

                EditorSliderRow(
                    label: "Kontur",
                    value: Binding(
                        get: { content.strokeWidth },
                        set: { newValue in
                            session.updateSelectedPen(name: "Konturstärke", record: false) { $0.strokeWidth = newValue }
                        }
                    ),
                    range: 0...80,
                    format: .pixels,
                    labelWidth: 62,
                    onEditingEnd: { session.commitCurrentEdit(name: "Konturstärke") }
                )

                if content.hasStroke {
                    EditorColorField(
                        label: "Konturfarbe",
                        color: Binding(
                            get: { content.strokeColor },
                            set: { newValue in
                                session.updateSelectedPen(name: "Konturfarbe") { $0.strokeColor = newValue }
                            }
                        ),
                        labelWidth: 62
                    )
                }
            }
        }
    }
}
