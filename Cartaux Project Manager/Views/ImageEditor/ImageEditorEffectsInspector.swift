//
//  ImageEditorEffectsInspector.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die Ebeneneffekte – in Photoshop die „Blending
//  Options": Schlagschatten, Schein, Kontur, Prägung.
//
//  ⚠️ HÄKCHEN UND WERTE SIND GETRENNT.
//  Jeder Effekt hat ein eigenes Häkchen. Beim Ausschalten bleibt die
//  Einstellung erhalten (siehe `ImageEditorEffects`), sodass ein
//  wieder eingeschalteter Schatten so aussieht wie vorher – so wie man es
//  aus Photoshop kennt.
//
//  ⚠️ DIE REIHENFOLGE DER ABSCHNITTE IST DIE ZEICHENREIHENFOLGE.
//  Schatten und äußerer Schein liegen UNTER dem Inhalt, Kontur, innerer
//  Schein und Prägung darüber. Die Liste folgt bewusst dieser Reihenfolge
//  und nicht dem Alphabet – man findet dadurch schneller, was man sucht.
//

import SwiftUI

struct ImageEditorEffectsInspector: View {

    @Bindable var session: ImageEditorSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("EFFEKTE")
                    .font(.appFont(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Alle aus") {
                    session.updateSelectedEffects(name: "Effekte ausschalten") { effects in
                        effects.dropShadow.isEnabled = false
                        effects.outerGlow.isEnabled = false
                        effects.stroke.isEnabled = false
                        effects.innerGlow.isEnabled = false
                        effects.innerShadow.isEnabled = false
                        effects.bevel.isEnabled = false
                    }
                }
                .controlSize(.mini)
                .help("Alle Effekte ausschalten – die eingestellten Werte bleiben erhalten")
            }

            dropShadowSection
            outerGlowSection
            strokeSection
            innerShadowSection
            innerGlowSection
            bevelSection
        }
    }

    // MARK: - Zugriff auf die Effekte

    /// Der aktuelle Stand der Effekte der ausgewählten Ebene.
    private var effects: ImageEditorEffects {
        session.selectedLayer?.effects ?? .none
    }

    /// Schreibt einen Effekt.
    private func changeEffects(
        name: String,
        record: Bool = true,
        _ change: (inout ImageEditorEffects) -> Void
    ) {
        session.updateSelectedEffects(name: name, record: record, change)
    }

    // MARK: - Schlagschatten

    @ViewBuilder
    private var dropShadowSection: some View {
        let shadow = effects.dropShadow

        EditorSection("Schlagschatten", isInitiallyExpanded: shadow.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { shadow.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Schlagschatten") { $0.dropShadow.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if shadow.isEnabled {
                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { shadow.color },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schattenfarbe") { $0.dropShadow.color = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorSliderRow(
                    label: "Weichheit",
                    value: Binding(
                        get: { shadow.blur },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schattenweichheit", record: false) { $0.dropShadow.blur = newValue }
                        }
                    ),
                    range: 0...160,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schattenweichheit") }
                )

                EditorSliderRow(
                    label: "Abstand X",
                    value: Binding(
                        get: { shadow.offsetX },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schattenabstand", record: false) { $0.dropShadow.offsetX = newValue }
                        }
                    ),
                    range: -200...200,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schattenabstand") }
                )

                EditorSliderRow(
                    label: "Abstand Y",
                    value: Binding(
                        get: { shadow.offsetY },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schattenabstand", record: false) { $0.dropShadow.offsetY = newValue }
                        }
                    ),
                    range: -200...200,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schattenabstand") }
                )

                EditorSliderRow(
                    label: "Ausbreitung",
                    value: Binding(
                        get: { shadow.spread },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schatten-Ausbreitung", record: false) { $0.dropShadow.spread = newValue }
                        }
                    ),
                    range: 0...80,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schatten-Ausbreitung") }
                )
            }
        }
    }

    // MARK: - Äußerer Schein

    @ViewBuilder
    private var outerGlowSection: some View {
        let glow = effects.outerGlow

        EditorSection("Äußerer Schein", isInitiallyExpanded: glow.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { glow.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Äußerer Schein") { $0.outerGlow.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if glow.isEnabled {
                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { glow.color },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Scheinfarbe") { $0.outerGlow.color = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorSliderRow(
                    label: "Weichheit",
                    value: Binding(
                        get: { glow.blur },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Scheinweichheit", record: false) { $0.outerGlow.blur = newValue }
                        }
                    ),
                    range: 1...160,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Scheinweichheit") }
                )

                EditorSliderRow(
                    label: "Ausbreitung",
                    value: Binding(
                        get: { glow.spread },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schein-Ausbreitung", record: false) { $0.outerGlow.spread = newValue }
                        }
                    ),
                    range: 0...60,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schein-Ausbreitung") }
                )
            }
        }
    }

    // MARK: - Kontur

    @ViewBuilder
    private var strokeSection: some View {
        let stroke = effects.stroke

        EditorSection("Kontur", isInitiallyExpanded: stroke.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { stroke.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Kontur") { $0.stroke.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if stroke.isEnabled {
                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { stroke.color },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Konturfarbe") { $0.stroke.color = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorSliderRow(
                    label: "Stärke",
                    value: Binding(
                        get: { stroke.width },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Konturstärke", record: false) { $0.stroke.width = newValue }
                        }
                    ),
                    range: 0.5...60,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Konturstärke") }
                )

                EditorRow(label: "Lage", labelWidth: 68) {
                    Picker("", selection: Binding(
                        get: { stroke.position },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Konturlage") { $0.stroke.position = newValue }
                        }
                    )) {
                        ForEach(ImageEditorStrokePosition.allCases) { position in
                            Text(position.title).tag(position)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 168)
                }
            }
        }
    }

    // MARK: - Innenschatten

    @ViewBuilder
    private var innerShadowSection: some View {
        let shadow = effects.innerShadow

        EditorSection("Innenschatten", isInitiallyExpanded: shadow.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { shadow.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Innenschatten") { $0.innerShadow.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if shadow.isEnabled {
                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { shadow.color },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Innenschatten-Farbe") { $0.innerShadow.color = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorSliderRow(
                    label: "Weichheit",
                    value: Binding(
                        get: { shadow.blur },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Innenschatten-Weichheit", record: false) { $0.innerShadow.blur = newValue }
                        }
                    ),
                    range: 0...120,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Innenschatten-Weichheit") }
                )

                EditorSliderRow(
                    label: "Abstand X",
                    value: Binding(
                        get: { shadow.offsetX },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Innenschatten-Abstand", record: false) { $0.innerShadow.offsetX = newValue }
                        }
                    ),
                    range: -120...120,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Innenschatten-Abstand") }
                )

                EditorSliderRow(
                    label: "Abstand Y",
                    value: Binding(
                        get: { shadow.offsetY },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Innenschatten-Abstand", record: false) { $0.innerShadow.offsetY = newValue }
                        }
                    ),
                    range: -120...120,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Innenschatten-Abstand") }
                )
            }
        }
    }

    // MARK: - Innerer Schein

    @ViewBuilder
    private var innerGlowSection: some View {
        let glow = effects.innerGlow

        EditorSection("Innerer Schein", isInitiallyExpanded: glow.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { glow.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Innerer Schein") { $0.innerGlow.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if glow.isEnabled {
                EditorColorField(
                    label: "Farbe",
                    color: Binding(
                        get: { glow.color },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Scheinfarbe") { $0.innerGlow.color = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorSliderRow(
                    label: "Weichheit",
                    value: Binding(
                        get: { glow.blur },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Scheinweichheit", record: false) { $0.innerGlow.blur = newValue }
                        }
                    ),
                    range: 1...120,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Scheinweichheit") }
                )

                EditorSliderRow(
                    label: "Ausbreitung",
                    value: Binding(
                        get: { glow.spread },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Schein-Ausbreitung", record: false) { $0.innerGlow.spread = newValue }
                        }
                    ),
                    range: 0...40,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Schein-Ausbreitung") }
                )
            }
        }
    }

    // MARK: - Prägung

    @ViewBuilder
    private var bevelSection: some View {
        let bevel = effects.bevel

        EditorSection("Prägung", isInitiallyExpanded: bevel.isEnabled) {
            Toggle("Aktiv", isOn: Binding(
                get: { bevel.isEnabled },
                set: { newValue in
                    session.updateSelectedEffects(name: "Prägung") { $0.bevel.isEnabled = newValue }
                }
            ))
            .toggleStyle(.checkbox)
            .font(.appFont(size: 11))

            if bevel.isEnabled {
                EditorRow(label: "Stil", labelWidth: 68) {
                    Picker("", selection: Binding(
                        get: { bevel.style },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Prägungsstil") { $0.bevel.style = newValue }
                        }
                    )) {
                        ForEach(ImageEditorBevelStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 168)
                }

                EditorSliderRow(
                    label: "Tiefe",
                    value: Binding(
                        get: { bevel.depth },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Prägungstiefe", record: false) { $0.bevel.depth = newValue }
                        }
                    ),
                    range: 0.05...1,
                    format: .percent,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Prägungstiefe") }
                )

                EditorSliderRow(
                    label: "Größe",
                    value: Binding(
                        get: { bevel.size },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Prägungsgröße", record: false) { $0.bevel.size = newValue }
                        }
                    ),
                    range: 1...60,
                    format: .pixels,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Prägungsgröße") }
                )

                EditorSliderRow(
                    label: "Winkel",
                    value: Binding(
                        get: { bevel.angle },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Lichtwinkel", record: false) { $0.bevel.angle = newValue }
                        }
                    ),
                    range: 0...360,
                    format: .degrees,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Lichtwinkel") }
                )

                EditorSliderRow(
                    label: "Höhe",
                    value: Binding(
                        get: { bevel.altitude },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Lichthöhe", record: false) { $0.bevel.altitude = newValue }
                        }
                    ),
                    range: 0...1,
                    format: .percent,
                    labelWidth: 68,
                    onEditingEnd: { session.commitCurrentEdit(name: "Lichthöhe") }
                )

                EditorColorField(
                    label: "Licht",
                    color: Binding(
                        get: { bevel.highlightColor },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Prägungslicht") { $0.bevel.highlightColor = newValue }
                        }
                    ),
                    labelWidth: 68
                )

                EditorColorField(
                    label: "Schatten",
                    color: Binding(
                        get: { bevel.shadowColor },
                        set: { newValue in
                            session.updateSelectedEffects(name: "Prägungsschatten") { $0.bevel.shadowColor = newValue }
                        }
                    ),
                    labelWidth: 68
                )
            }
        }
    }
}
