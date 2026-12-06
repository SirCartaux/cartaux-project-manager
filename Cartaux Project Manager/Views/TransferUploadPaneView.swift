import SwiftUI

/// NEU (transfer.it-Upload-Feature): Rechte Hälfte von
/// `ProjectDetailView` – kleine Kopfzeile (Dateiname + Status + X) und
/// darunter die WebView der Session.
///
/// WICHTIG zur Semantik der beiden Bedien-Elemente:
/// - Das Icon NEBEN DEM PROJEKTTITEL (in `ProjectDetailView.headerSection`)
///   blendet diese Hälfte nur ein/aus. Der Upload läuft unsichtbar weiter.
/// - Das X HIER beendet die Session tatsächlich (WebView weg, Icon im
///   Header verschwindet). Deshalb `onClose` und nicht `onToggle`.
struct TransferUploadPaneView: View {

    let session: TransferUploadSession
    /// Beendet die Session endgültig (siehe
    /// `TransferUploadManager.endSession`).
    let onClose: () -> Void

    /// NEU (Bugfix hängenbleibender Cursor): Merkt sich, ob über dem
    /// X-Button gerade ein `NSCursor.push()` offen ist – siehe
    /// `.onHover`/`.onDisappear` am Button weiter unten.
    @State private var isHoveringCloseButton = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TransferItWebView(session: session)
        }
        .frame(minWidth: TransferUploadConstants.panelMinWidth)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.doc.on.clipboard")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.fileURL.lastPathComponent)
                    .font(.appFont(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(statusText)
                    .font(.appFont(size: 11))
                    .foregroundStyle(statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Upload-Session beenden")
            // BUGFIX (hängenbleibender Cursor): `NSCursor.push()`/`pop()`
            // MÜSSEN sich exakt ausgleichen. Der `onHover(false)`-Zweig fehlt
            // aber zwangsläufig, wenn die (Session-)View verschwindet,
            // WÄHREND die Maus über dem Button steht – der Push bliebe dann
            // offen und der Zeigehand-Cursor app-weit hängen. Deshalb wird
            // der eigene Hover-Zustand mitgeführt und beim Verschwinden der
            // View (`onDisappear`) ein eventuell offener Push ausgeglichen.
            .onHover { hovering in
                isHoveringCloseButton = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .onDisappear {
                if isHoveringCloseButton {
                    NSCursor.pop()
                    isHoveringCloseButton = false
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Rein informativ – bewusst kein Fortschrittsbalken: Den echten
    /// Fortschritt kennt nur die Seite selbst, den zeigt sie direkt
    /// darunter in der WebView an. Alles, was wir hier anzeigen könnten,
    /// wäre geraten.
    private var statusText: String {
        switch session.phase {
        case .loading:
            return "transfer.it wird geladen…"
        case .waitingForDropZone:
            return "Warte auf Upload-Bereich…"
        case .dropSimulated:
            return "Datei wird übergeben…"
        case .uploading:
            return "Upload läuft in der Seite"
        case .fallbackUsed:
            return "Datei über das Datei-Feld übergeben"
        case .finalizing:
            return "Link wird vorbereitet…"
        case .awaitingLink:
            return "Warte auf fertigen Link…"
        case .completed:
            return "Fertig – Link kopiert"
        case .failed(let message):
            return "Fehlgeschlagen: \(message)"
        }
    }

    private var statusIsError: Bool {
        if case .failed = session.phase { return true }
        return false
    }
}
