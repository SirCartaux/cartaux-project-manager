//
//  PermanentDeletionWarningView.swift
//  Cartaux Project Manager
//
//  NEU (Löschregel, 2026-09-30): Vorwarnung, bevor große Dateien endgültig
//  gelöscht werden.
//

import SwiftUI

/// Warnt vor dem endgültigen Löschen großer Dateien.
///
/// ⚠️ WARUM DIESE RÜCKFRAGE ÜBERHAUPT NÖTIG IST: Kleine Dateien wandern in den
/// Papierkorb – dort sind sie notfalls noch da. Ab einer bestimmten Größe
/// (siehe `FileSystemService.permanentDeletionThreshold`) wird dagegen
/// ENDGÜLTIG gelöscht, weil der Papierkorb auf demselben Laufwerk liegt und
/// den Platz sonst weiter belegen würde. Für diesen Fall gibt es keinen
/// Rückweg – also muss vorher klar gesagt werden, was passiert, und mit
/// welchen Dateien.
struct PermanentDeletionWarningView: View {

    /// Die betroffenen Dateien mit ihrer Größe.
    let files: [(url: URL, bytes: Int64)]

    let onCancel: () -> Void
    /// `true` = „Nicht mehr fragen" war angehakt.
    let onConfirm: (Bool) -> Void

    /// NEU („Nicht mehr fragen", 2026-09-30): Muss ausdrücklich angehakt
    /// werden – ein versehentlicher Klick soll die Rückfrage nicht dauerhaft
    /// abstellen. Die Einstellung dahinter lässt sich in den Einstellungen
    /// jederzeit wieder zurücksetzen (siehe
    /// `GeneralSettings.skipPermanentDeletionWarning`).
    @State private var skipInFuture = false

    /// Damit die Liste bei sehr vielen Dateien nicht die ganze Rückfrage
    /// sprengt – der Rest wird als Zeile zusammengefasst.
    private static let maximumRows = 8

    private var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Endgültig löschen?")
                        .font(.appFont(size: 15, weight: .semibold))
                    Text("Diese Dateien sind zu groß für den Papierkorb (ab 10 GB) und werden ohne Rückweg entfernt.")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(files.prefix(Self.maximumRows).enumerated()), id: \.offset) { _, file in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "doc")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(width: 13)

                        Text(file.url.lastPathComponent)
                            .font(.appFont(size: 11.5))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 10)

                        Text(InfoPanelFormatting.size(file.bytes))
                            .font(.appFont(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                if files.count > Self.maximumRows {
                    Text("… und \(files.count - Self.maximumRows) weitere")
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

            HStack(spacing: 8) {
                Text("Zusammen")
                    .font(.appFont(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 10)
                Text(InfoPanelFormatting.size(totalBytes))
                    .font(.appFont(size: 11.5, weight: .semibold))
            }

            Toggle("Nicht mehr fragen", isOn: $skipInFuture)
                .font(.appFont(size: 11.5))
                .help("Danach wird ohne diese Rückfrage endgültig gelöscht. Rückgängig über die Einstellungen.")

            HStack(spacing: 10) {
                Spacer(minLength: 0)

                Button("Abbrechen") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Endgültig löschen") {
                    onConfirm(skipInFuture)
                }
            }
        }
        .padding(18)
        .frame(width: 420, alignment: .leading)
        .background(.regularMaterial)
    }
}
