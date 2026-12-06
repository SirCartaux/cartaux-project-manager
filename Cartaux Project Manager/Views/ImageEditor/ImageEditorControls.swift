//
//  ImageEditorControls.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Die kleinen gemeinsamen Bedienelemente des Editors.
//
//  ⚠️ WARUM EIGENE BAUSTEINE:
//  Die Eigenschaftenleiste besteht aus Dutzenden Zeilen derselben drei
//  Formen: eine Farbe, ein Wert, eine Auswahl aus wenigen Möglichkeiten.
//  Jede Zeile einzeln zu schreiben wäre nicht nur viel Text, sondern würde
//  auch dafür sorgen, dass die Beschriftungen und Abstände an jeder Stelle
//  ein wenig anders aussehen. Mit je einem Baustein sieht die Leiste wie
//  aus einem Stück aus – und eine Änderung gilt überall.
//

import SwiftUI

// MARK: - Abschnitt

/// Ein Abschnitt in der Eigenschaftenleiste: Überschrift plus Inhalt.
struct EditorSection<Content: View>: View {

    let title: String
    var isInitiallyExpanded: Bool = true
    @ViewBuilder var content: () -> Content

    @State private var isExpanded: Bool

    init(_ title: String, isInitiallyExpanded: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.isInitiallyExpanded = isInitiallyExpanded
        self.content = content
        _isExpanded = State(initialValue: isInitiallyExpanded)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .padding(.top, 6)
            .padding(.leading, 2)
        } label: {
            Text(title)
                .font(.appFont(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
        }
        .disclosureGroupStyle(.automatic)
    }
}

// MARK: - Zeile mit Beschriftung

/// Eine Zeile „Beschriftung … Bedienelement" mit einheitlicher Breite der
/// Beschriftung – dadurch stehen die Regler untereinander bündig.
struct EditorRow<Content: View>: View {

    let label: String
    var labelWidth: CGFloat = 74
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Farbe

/// Ein Farbfeld mit Systemfarbwähler.
///
/// ⚠️ Warum `ColorPicker` und kein eigener Farbdialog: Der Systemfarbwähler
/// kann Pipette, Verläufe, Farbpaletten und Deckkraft – alles Dinge, die man
/// sonst nachbauen und pflegen müsste. Ein Klick auf das Feld genügt.
struct EditorColorField: View {

    let label: String
    @Binding var color: ImageEditorColor
    var labelWidth: CGFloat = 74

    var body: some View {
        EditorRow(label: label, labelWidth: labelWidth) {
            HStack(spacing: 8) {
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { color.color },
                        set: { newValue in
                            if let converted = ImageEditorColor(nsColor: NSColor(newValue)) {
                                color = converted
                            }
                        }
                    ),
                    supportsOpacity: true
                )
                .labelsHidden()
                .frame(width: 40)

                // Die Deckkraft steht bewusst als Prozentzahl daneben – im
                // Farbdialog ist sie nur ein kleiner Schieberegler, und beim
                // Bauen von Overlays ist sie eine der meistgenutzten Größen.
                Text("\(Int((color.alpha * 100).rounded())) %")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// Ein Feld, das eine GANZE Füllung bearbeitet: keine Füllung, einfarbig
/// oder Verlauf.
struct EditorFillField: View {

    let label: String
    @Binding var fill: ImageEditorFill
    var labelWidth: CGFloat = 74

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            EditorRow(label: label, labelWidth: labelWidth) {
                Picker("", selection: modeBinding) {
                    Text("Keine").tag(0)
                    Text("Farbe").tag(1)
                    Text("Verlauf").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 168)
            }

            switch fill {
            case .none:
                EmptyView()

            case .solid(let color):
                EditorColorField(
                    label: "",
                    color: Binding(
                        get: { color },
                        set: { fill = .solid($0) }
                    ),
                    labelWidth: labelWidth
                )

            case .gradient(let gradient):
                EditorColorField(
                    label: "Von",
                    color: Binding(
                        get: { gradient.startColor },
                        set: { var copy = gradient; copy.startColor = $0; fill = .gradient(copy) }
                    ),
                    labelWidth: labelWidth
                )
                EditorColorField(
                    label: "Bis",
                    color: Binding(
                        get: { gradient.endColor },
                        set: { var copy = gradient; copy.endColor = $0; fill = .gradient(copy) }
                    ),
                    labelWidth: labelWidth
                )
                EditorSliderRow(
                    label: "Winkel",
                    value: Binding(
                        get: { gradient.angle },
                        set: { var copy = gradient; copy.angle = $0; fill = .gradient(copy) }
                    ),
                    range: 0...360,
                    format: .degrees,
                    labelWidth: labelWidth
                )
            }
        }
    }

    private var modeBinding: Binding<Int> {
        Binding(
            get: {
                switch fill {
                case .none: return 0
                case .solid: return 1
                case .gradient: return 2
                }
            },
            set: { newValue in
                switch newValue {
                case 0:
                    fill = .none
                case 2:
                    // Beim Wechsel auf Verlauf den bisherigen Farbton
                    // übernehmen – sonst springt die Optik unmotiviert.
                    // Aus „Keine" heraus gibt es keinen Farbton: Dann ist die
                    // Akzentfarbe der sinnvollere Ausgangspunkt als ein
                    // durchsichtiger Verlauf.
                    var gradient = ImageEditorGradient()
                    gradient.startColor = fill.isNone ? .accent : fill.representativeColor
                    fill = .gradient(gradient)
                default:
                    fill = .solid(fill.isNone ? .accent : fill.representativeColor)
                }
            }
        )
    }
}

// MARK: - Zahlenwert

/// Was hinter einem Wert steht. Die Einheit steuert die Anzeige UND die
/// Schrittweite – in einem Bildprogramm ist das der Unterschied zwischen
/// „fühlt sich richtig an" und „klemmt".
enum EditorValueFormat {

    case pixels
    case degrees
    /// Anteil 0 … 1, angezeigt in Prozent.
    case percent
    case raw

    var suffix: String {
        switch self {
        case .pixels: return " px"
        case .degrees: return "°"
        case .percent: return " %"
        case .raw: return ""
        }
    }

    /// Rechnet den Anzeigewert in den gespeicherten Wert um (und zurück).
    func fromStored(_ value: Double) -> Double {
        self == .percent ? value * 100 : value
    }

    func toStored(_ value: Double) -> Double {
        self == .percent ? value / 100 : value
    }

    var step: Double {
        switch self {
        case .pixels: return 1
        case .degrees: return 1
        case .percent: return 1
        case .raw: return 0.01
        }
    }

    /// Nachkommastellen der Anzeige.
    var fractionDigits: Int {
        switch self {
        case .raw: return 2
        default: return 0
        }
    }

    func display(_ value: Double) -> String {
        let shown = fromStored(value)
        if fractionDigits == 0 {
            return "\(Int(shown.rounded()))\(suffix)"
        }
        return String(format: "%.\(fractionDigits)f", shown).replacingOccurrences(of: ".", with: ",") + suffix
    }
}

/// Ein Schieberegler mit Zahlenfeld.
///
/// ⚠️ Rücknahme: Während des Ziehens wird mit `record: false` verändert; der
/// Rücknahmeschritt entsteht erst, wenn der Regler losgelassen wird
/// (`onEditingChanged`). Ein Zug ist damit EIN Schritt und nicht hundert.
struct EditorSliderRow: View {

    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format: EditorValueFormat = .raw
    var labelWidth: CGFloat = 74
    /// Wird bei jeder Bewegung während des Ziehens gerufen (für die
    /// Live-Vorschau).
    var onChangeDuringDrag: ((Double) -> Void)? = nil
    /// Wird gerufen, wenn das Ziehen endet – dort wird der Rücknahmeschritt
    /// abgeschlossen.
    var onEditingEnd: (() -> Void)? = nil

    var body: some View {
        EditorRow(label: label, labelWidth: labelWidth) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { min(max(value, range.lowerBound), range.upperBound) },
                        set: { newValue in
                            value = newValue
                            onChangeDuringDrag?(newValue)
                        }
                    ),
                    in: range,
                    onEditingChanged: { isEditing in
                        if !isEditing { onEditingEnd?() }
                    }
                )
                .frame(minWidth: 90)

                Text(format.display(value))
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 62, alignment: .trailing)
            }
        }
    }
}

/// Ein Zahlenfeld mit Steppern, ebenfalls mit einer Einheit.
struct EditorNumberRow: View {

    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...6000
    var format: EditorValueFormat = .pixels
    var labelWidth: CGFloat = 74

    var body: some View {
        EditorRow(label: label, labelWidth: labelWidth) {
            HStack(spacing: 4) {
                TextField(
                    "",
                    value: Binding(
                        get: { format.fromStored(value) },
                        set: { value = format.toStored($0) }
                    ),
                    format: .number.precision(.fractionLength(format.fractionDigits))
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
                .multilineTextAlignment(.trailing)

                Stepper("", value: $value, in: range, step: format.step)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - Kopfzeile eines Abschnitts mit Schalter

/// Eine Zeile aus Häkchen und Beschriftung – für die Effekte, die man
/// ein- und ausschaltet, ohne die eingestellten Werte zu verlieren.
struct EditorToggleHeader: View {

    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
                .font(.appFont(size: 12, weight: .semibold))
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}
