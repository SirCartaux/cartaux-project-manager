//
//  UndoHintToastView.swift
//  Cartaux Project Manager
//
//  NEU (⌘Z, 2026-10-02): Der Hinweis unten rechts – „in den Papierkorb ·
//  ⌘Z holt sie zurück" bzw. „Rückgängig gemacht: …".
//

import SwiftUI

/// Kleines Popup unten rechts, das einen Rückgängig-Schritt begleitet.
///
/// ⚠️ WARUM ES DIESEN HINWEIS GEBEN MUSS: Der Papierkorb ist der Rückweg,
/// aber man sieht ihm nicht an, dass es ihn gibt – und ein Umbenennen oder
/// eine Metadaten-Änderung lässt sich mit ⌘Z zurücknehmen, was man nur
/// weiß, wenn es einem jemand sagt. Genau einmal, im Moment der Aktion.
///
/// Gleiche Bauweise wie `TransferToastView` (dort steht die Begründung für
/// das eigene Overlay statt einer System-Benachrichtigung): ein Overlay
/// über der ganzen App, unten rechts, `.allowsHitTesting(false)` – reines
/// Feedback, darf nie einen Klick abfangen.
struct UndoHintToastView: View {

    let feedback: UndoService.Feedback?

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if let feedback {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: symbolName(for: feedback.kind))
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(feedback.message)
                                .font(.appFont(size: 12, weight: .semibold))
                            if let caveat = feedback.caveat {
                                Text(caveat)
                                    .font(.appFont(size: 11))
                                    .opacity(0.85)
                            }
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(tint(for: feedback.kind))
                    )
                    .shadow(radius: 10, y: 4)
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Erzwingt pro Hinweis eine neue Identität, damit zwei
                    // schnell aufeinanderfolgende Meldungen mit gleichem Text
                    // jeweils eigenständig ein- und ausblenden.
                    .id(feedback.id)
                }
            }
        }
    }

    private func symbolName(for kind: UndoService.FeedbackKind) -> String {
        switch kind {
        case .undone, .hint: return "arrow.uturn.backward.circle.fill"
        case .redone: return "arrow.uturn.forward.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }

    private func tint(for kind: UndoService.FeedbackKind) -> Color {
        switch kind {
        // Der Hinweis ist KEIN Ergebnis, sondern ein Angebot – deshalb
        // bewusst unauffällig (dunkles Grau) statt in Signalfarbe. Sonst
        // sähe jedes Löschen wie eine Warnung aus.
        case .hint: return Color.black.opacity(0.78)
        case .undone, .redone: return Color.accentColor
        case .partial: return .orange
        case .failed: return .red
        }
    }
}
