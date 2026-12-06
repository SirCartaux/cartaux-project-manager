//
//  MultiRenameSheet.swift
//  Cartaux Project Manager
//
//  NEU (Mehrfachauswahl, 2026-09-30): Mehrere Dateien auf einmal umbenennen,
//  mit laufender Nummer in der Reihenfolge des Markierens.
//

import SwiftUI

// MARK: - Die Namensregel

/// Baut die neuen Namen für eine Mehrfach-Umbenennung.
///
/// Reine Rechnung, keine View – damit die Regel an EINER Stelle steht und sich
/// nachrechnen lässt.
///
/// Die Regel lautet: `<Eingabe> [1]`, `<Eingabe> [2]` … und zwar in der
/// Reihenfolge, in der die Dateien MARKIERT wurden (nicht in der Reihenfolge,
/// in der sie in der Liste stehen – das ist der Unterschied, den man beim
/// Umbenennen erwartet, weil man beim Markieren schon eine Reihenfolge im Kopf
/// hat).
enum MultiRenamePlanner {

    /// - Parameters:
    ///   - base: Was der Nutzer eingetippt hat (ohne Nummer, ohne Endung).
    ///   - existing: Die bisherigen Bezeichnungen, in Markierungsreihenfolge.
    /// - Returns: Die neuen Bezeichnungen, gleiche Reihenfolge, gleiche Anzahl.
    static func newNames(base: String, existing: [String]) -> [String] {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)

        return existing.enumerated().map { index, current in
            // ⚠️ WARUM DIE ENDUNG ERHALTEN BLEIBT: Sie ist Teil des Namens im
            // Finder (und steht in dieser App in der Bezeichnung mit drin).
            // Ginge sie verloren, hieße die Datei danach „Urlaub [1]" – ohne
            // dass irgendwo noch steht, dass es ein Video ist. Deshalb wird
            // sie hinten wieder angehängt, VOR der Nummer steht der Name.
            "\(trimmed) [\(index + 1)]\(fileExtension(of: current))"
        }
    }

    /// Die Endung aus einer Bezeichnung – oder ein leerer Text, wenn es keine
    /// gibt (Ordner, Dateien ohne Endung).
    ///
    /// Die Längengrenze ist eine bewusste Schätzung: `pathExtension` hält bei
    /// „Interview.01" das „01" für eine Endung. Bis zu fünf Zeichen gelten
    /// deshalb als Endung (`.mov`, `.jpeg`, `.prproj`), alles darüber als Teil
    /// des Namens.
    private static func fileExtension(of name: String) -> String {
        let pathExtension = URL(fileURLWithPath: name).pathExtension
        guard !pathExtension.isEmpty, pathExtension.count <= 5 else { return "" }
        return "." + pathExtension
    }
}

// MARK: - Das Blatt

/// Fragt den Basisnamen ab und zeigt dabei, wie die Dateien danach heißen.
///
/// Die Vorschau ist der eigentliche Punkt: Bei „Name [1], Name [2] …" kann man
/// sich leicht vertun (Endung, Nummer, Reihenfolge). Wer die Liste vorher
/// sieht, muss nichts rückgängig machen.
struct MultiRenameSheet: View {

    /// Die bisherigen Bezeichnungen in Markierungsreihenfolge.
    let existing: [String]

    let onCancel: () -> Void
    let onConfirm: (String) -> Void

    @State private var baseName = ""
    @FocusState private var isFieldFocused: Bool

    private static let maximumPreviewRows = 6

    private var previewNames: [String] {
        MultiRenamePlanner.newNames(base: baseName.isEmpty ? "Name" : baseName, existing: existing)
    }

    private var canConfirm: Bool {
        !baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(existing.count == 1 ? "Datei umbenennen" : "\(existing.count) Dateien umbenennen")
                    .font(.appFont(size: 15, weight: .semibold))
                Text("Die Nummern werden in der Reihenfolge vergeben, in der markiert wurde. Die Dateiendung bleibt erhalten.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField("Neuer Name", text: $baseName)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(previewNames.prefix(Self.maximumPreviewRows).enumerated()), id: \.offset) { _, name in
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)

                        Text(name)
                            .font(.appFont(size: 11.5))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 0)
                    }
                }

                if existing.count > Self.maximumPreviewRows {
                    Text("… und \(existing.count - Self.maximumPreviewRows) weitere")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            HStack(spacing: 10) {
                Spacer(minLength: 0)

                Button("Abbrechen") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Umbenennen") {
                    onConfirm(baseName.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(18)
        .frame(width: 420, alignment: .leading)
        .background(.regularMaterial)
        // Der Cursor soll sofort tippen können – das ist bei einem Blatt, das
        // nur ein Feld hat, der einzige sinnvolle Startpunkt.
        .onAppear { isFieldFocused = true }
    }
}
