import SwiftUI

/// NEU: Feste Farbpalette für Kunden-Tags (ähnlich den Finder-Tags).
/// Ein Kunde kann mehrere dieser Tags gleichzeitig gesetzt haben.
enum ClientTagColor: String, Codable, CaseIterable, Identifiable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple
    case pink
    case gray

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .gray: return .gray
        }
    }

    var displayName: String {
        switch self {
        case .red: return "Rot"
        case .orange: return "Orange"
        case .yellow: return "Gelb"
        case .green: return "Grün"
        case .blue: return "Blau"
        case .purple: return "Lila"
        case .pink: return "Pink"
        case .gray: return "Grau"
        }
    }
}

/// NEU: Kleiner, wiederverwendbarer Farbpunkt für die Anzeige eines Tags
/// (z.B. vor dem Kundennamen in der Sidebar oder im Auswahlmenü).
struct TagDotView: View {
    let color: Color
    var diameter: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: diameter, height: diameter)
    }
}

/// NEU: Menü-Inhalt zum Auswählen/Abwählen mehrerer Tag-Farben für einen
/// Kunden. Wird per `.contextMenu { ... Menu("Tags ändern") { TagPickerMenuContent(...) } }`
/// eingebunden. Jede Farbe ist einzeln togglebar (Mehrfachauswahl).
struct TagPickerMenuContent: View {
    let currentTags: [ClientTagColor]
    let onToggle: (ClientTagColor) -> Void

    var body: some View {
        ForEach(ClientTagColor.allCases) { tag in
            Button {
                onToggle(tag)
            } label: {
                HStack {
                    TagDotView(color: tag.color, diameter: 10)
                    Text(tag.displayName)
                    if currentTags.contains(tag) {
                        Spacer()
                        Image(systemName: "checkmark")
                    }
                }
            }
        }
    }
}
