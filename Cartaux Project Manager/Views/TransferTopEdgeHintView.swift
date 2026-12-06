import SwiftUI

/// NEU (transfer.it-Upload-Feature): Das von oben hereinrutschende
/// Hinweis-Icon, solange eine Datei innerhalb der oberen Fensterzone
/// gehalten wird.
///
/// Gehört bewusst an `ContentView` (also über die GESAMTE
/// `NavigationSplitView`) und nicht an `ProjectDetailView`: Die aktive Zone
/// bemisst sich an der Breite des FENSTERS, nicht an der der Detail-Spalte
/// (siehe `MultiFileDragHelper`, Erkennung über `window.frame` in
/// Screen-Koordinaten). Läge das Overlay nur über der Detail-Spalte, würde
/// das optische Feedback über der Sidebar fehlen, obwohl die Zone dort
/// trotzdem trifft.
///
/// `.allowsHitTesting(false)` ist essenziell: Dies ist reines Feedback und
/// darf niemals Klicks oder laufende Drag-Sessions abfangen.
struct TransferTopEdgeHintView: View {

    let isVisible: Bool

    var body: some View {
        VStack {
            if isVisible {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Zum Hochladen loslassen")
                        .font(.appFont(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(Color.accentColor.opacity(0.92))
                )
                .shadow(radius: 12, y: 4)
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isVisible)
        .allowsHitTesting(false)
    }
}
