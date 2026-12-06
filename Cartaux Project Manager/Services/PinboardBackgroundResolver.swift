import AppKit
import Foundation

/// Reine Auflösung, welches Hintergrundbild angezeigt wird.
///
/// Bewusst aus der View herausgezogen und ohne SwiftUI-Abhängigkeit: Die
/// Prioritäts- und Invalidierungsregeln sind damit testbar.
///
/// Regeln:
/// 1. Ein asynchron geladener Wert gilt nur für dieselbe
///    Invalidierungs-Generation und nur, solange seine URL noch zu den
///    Kandidaten gehört. Wird eine Datei unter gleichem Namen ersetzt, ist
///    der alte lokale Wert ungültig.
/// 2. Die Kandidaten haben feste Priorität (eigener Hintergrund vor
///    app-weitem Standard). Ein vorhandener FALLBACK darf ein noch nicht
///    geladenes vorrangiges Bild nicht verdrängen.
/// 3. Ein als nicht ladbar bekannter Kandidat wird übersprungen.
struct PinboardBackgroundResolver {

    struct LoadedBackground {
        let url: URL
        let invalidations: Int
        let image: NSImage
    }

    static func image(candidates: [URL],
                      loaded: LoadedBackground?,
                      invalidations: Int,
                      cached: (URL) -> NSImage?,
                      isKnownFailure: (URL) -> Bool) -> NSImage? {
        if let loaded,
           candidates.contains(loaded.url),
           loaded.invalidations == invalidations {
            return loaded.image
        }

        for url in candidates {
            if let cachedImage = cached(url) { return cachedImage }
            // Vorrangiger Kandidat ist (noch) nicht ladbar/geladen: NICHT
            // auf den Fallback ausweichen, sondern die Textur zeigen.
            if isKnownFailure(url) { continue }
            return nil
        }
        return nil
    }
}
