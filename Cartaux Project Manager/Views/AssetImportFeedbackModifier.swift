import SwiftUI

struct AssetImportFeedbackModifier: ViewModifier {
    @Environment(ProjectManager.self) private var manager
    let projectID: UUID

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                if manager.assetImportCounts[projectID, default: 0] > 0 {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Dateien und Ordner werden importiert …")
                            .font(.appFont(size: 12))
                    }
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(12)
                    .allowsHitTesting(false)
                }
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(
                get: { manager.assetImportErrorMessage != nil },
                set: { if !$0 { manager.assetImportErrorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { manager.assetImportErrorMessage = nil }
            } message: {
                Text(manager.assetImportErrorMessage ?? "")
            }
    }
}
