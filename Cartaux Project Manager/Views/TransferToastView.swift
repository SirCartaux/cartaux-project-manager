//
//  TransferToastView.swift
//  Cartaux Project Manager
//


import SwiftUI

/// NEU (transfer.it-Upload-Feature): Kleines grünes Erfolgs-Popup, das
/// erscheint, sobald ein Upload-Link erfolgreich in die Zwischenablage
/// kopiert wurde.
///
/// ANNAHME: "unten rechts im ganzen System" wurde hier als "irgendwo über
/// der GESAMTEN App sichtbar, unten rechts" umgesetzt – als eigenes,
/// In-App-Overlay (eingehängt in `ContentView`, über der kompletten
/// `NavigationSplitView`), NICHT als natives macOS-Benachrichtigungscenter-
/// Banner. Grund: Echte System-Benachrichtigungen erscheinen auf dem Mac
/// standardmäßig oben rechts und lassen sich nicht zuverlässig unten
/// rechts erzwingen – ein eigenes Overlay erlaubt exakt die gewünschte
/// Platzierung. Falls doch eine ECHTE System-Benachrichtigung
/// (`UNUserNotificationCenter`) gewünscht ist, ist das ein anderer,
/// separat zu implementierender Mechanismus.
///
/// `.allowsHitTesting(false)`: reines Feedback, darf nie Klicks abfangen.
struct TransferToastView: View {

    let toast: TransferUploadManager.Toast?

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if let toast {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                        Text(toast.message)
                            .font(.appFont(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.green)
                    )
                    .shadow(radius: 10, y: 4)
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    // Erzwingt einen frischen Identity-Wechsel pro Toast,
                    // damit zwei rasch aufeinanderfolgende Meldungen mit
                    // demselben Text jeweils eigenständig ein-/ausblenden,
                    // statt als "keine Änderung" ignoriert zu werden.
                    .id(toast.id)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: toast?.id)
        .allowsHitTesting(false)
    }
}