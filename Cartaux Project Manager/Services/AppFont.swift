import SwiftUI
import AppKit
import CoreText

/// NEU: Zentrale Stelle für die App-weite Standardschrift ("Google Sans").
///
/// Die exakten PostScript-Namen wurden über einen Debug-Print in
/// Cartaux_Project_ManagerApp.swift ermittelt (NSFontManager). Anders als
/// bei vielen System-/Store-Schriften bildet `.weight(_:)` auf einem
/// `Font.custom(...)`-Wert bei Google Sans NICHT zuverlässig auf die
/// echten Bold/Medium-Schnitte ab (die liegen hier als eigene,
/// unabhängige PostScript-Namen vor: "GoogleSans-Regular_Bold" bzw.
/// "_Medium", nicht als Varianten EINES Namens) – deshalb wird hier
/// stattdessen direkt der passende Schnitt anhand von `weight` ausgewählt.
extension Font {
    /// GEÄNDERT (Einstellungen-Ausbau): Die angeforderte Größe wird jetzt
    /// mit dem in den Einstellungen gewählten Faktor multipliziert
    /// (`AppFontScale`).
    ///
    /// WARUM HIER UND NICHT IN DEN ANSICHTEN: Diese Funktion ist die
    /// EINZIGE Stelle, an der die App ihre Schriften bezieht – hunderte
    /// Aufrufe im ganzen Projekt. Eine Schriftgrößen-Einstellung, die an
    /// jeder dieser Stellen einzeln berücksichtigt werden müsste, wäre
    /// nicht dauerhaft zu pflegen: Die erste neu geschriebene Ansicht
    /// würde sie vergessen. So genügt ein Faktor an einer Stelle.
    ///
    /// Bewusst NICHT skaliert werden die Rechnungsschriften
    /// (`Font.invoiceFont`/`Font.invoiceLabelFont` unten): Das
    /// Rechnungslayout ist auf ein Blatt Papier mit festen Maßen
    /// abgestimmt. Ein Eingreifen dort würde die Aufteilung verschieben und
    /// die Rechnung über den Seitenrand laufen lassen.
    static func appFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let postscriptName: String
        switch weight {
        case .bold, .heavy, .black:
            postscriptName = "GoogleSans-Regular_Bold"
        case .medium, .semibold:
            postscriptName = "GoogleSans-Regular_Medium"
        default:
            postscriptName = "GoogleSans-Regular"
        }
        let scale = AppSettingsStore.shared.data.appearance.fontScale.multiplier
        return .custom(postscriptName, size: size * scale)
    }

    // NEU (Rechnungs-Layout Redesign): Fließtext/Zahlen/Titel der Rechnung
    // (siehe InvoiceDetailView) verwenden Montserrat statt Google Sans,
    // exakt wie in der Referenz-Vorlage "Rechnung_2.pdf". Alle Schnitte
    // sind laut Nutzer bereits im Projekt vorhanden. Die PostScript-Namen
    // unten folgen der üblichen Namenskonvention der Montserrat-Familie
    // ("Montserrat-<Schnitt>") – falls ein Name nicht exakt matcht, fällt
    // SwiftUI KOMMENTARLOS auf die Systemschrift zurück (siehe Warnung im
    // Kommentar zu `registerBundledFonts` unten), das würde man also nicht
    // direkt sehen. Zum Gegenprüfen gibt es `printAvailableInvoiceFontNames()`
    // weiter unten (DEBUG-Build, Konsole).
    static func invoiceFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let postscriptName: String
        switch weight {
        case .black, .heavy:
            postscriptName = "Montserrat-Black"
        case .bold:
            postscriptName = "Montserrat-Bold"
        case .semibold:
            postscriptName = "Montserrat-SemiBold"
        case .medium:
            postscriptName = "Montserrat-Medium"
        default:
            postscriptName = "Montserrat-Regular"
        }
        return .custom(postscriptName, size: size)
    }

    // NEU: Die kleinen grauen Versalien-Labels der Rechnung
    // (RECHNUNGSSTELLER, DATUM, ANZAHL, GESAMT, ...) verwenden laut Nutzer
    // durchgehend Integral CF Medium – exakt der PostScript-Name, der sich
    // auch direkt aus der Referenz-PDF auslesen ließ ("IntegralCF-Medium"),
    // hier also mit hoher Sicherheit korrekt.
    static func invoiceLabelFont(size: CGFloat) -> Font {
        .custom("IntegralCF-Medium", size: size)
    }
}

/// NEU: Registriert alle im App-Bundle enthaltenen Font-Dateien (.otf/.ttf)
/// beim CoreText-Font-System DIESES Prozesses.
///
/// Das war das fehlende Puzzleteil: `Font.custom(_:size:)` sucht den
/// PostScript-Namen nur unter bereits BEKANNTEN Fonts. Liegt eine Font-Datei
/// zwar im .app-Bundle (Copy Bundle Resources), wurde sie aber nie
/// registriert, schlägt die Suche fehl — und SwiftUI fällt dabei
/// KOMMENTARLOS auf die Systemschrift zurück (kein Crash, keine Warnung in
/// der Konsole). Genau das erklärt den Papyrus-vs-Google-Sans-Unterschied:
/// Papyrus ist systemweit vorinstalliert (also automatisch "bekannt"),
/// Google Sans nicht.
///
/// Muss VOR dem ersten Rendern aufgerufen werden, siehe
/// `CartauxProjectManagerApp.init()`.
enum AppFontRegistration {
    private static var didRegister = false

    static func registerBundledFonts() {
        guard !didRegister else { return }
        didRegister = true

        guard let resourceURL = Bundle.main.resourceURL else {
            print("⚠️ Kein Bundle-Resource-Verzeichnis gefunden – Fonts können nicht registriert werden.")
            return
        }

        let fontExtensions: Set<String> = ["otf", "ttf", "ttc"]
        var fontURLs: [URL] = []

        // Rekursiv durchsuchen: deckt sowohl "normale" Xcode-Gruppen ab
        // (Font-Dateien landen dann flach im Resources-Root) als auch
        // "Folder References" (blaue Ordner, die eine echte Unterordner-
        // Struktur im Bundle behalten, z.B. Resources/Fonts/...).
        if let enumerator = FileManager.default.enumerator(
            at: resourceURL,
            includingPropertiesForKeys: nil
        ) {
            for case let fileURL as URL in enumerator {
                if fontExtensions.contains(fileURL.pathExtension.lowercased()) {
                    fontURLs.append(fileURL)
                }
            }
        }

        if fontURLs.isEmpty {
            print("⚠️ Keine .otf/.ttf/.ttc-Dateien im Bundle gefunden. Sind die Font-Dateien wirklich in \"Copy Bundle Resources\" (Build Phases) enthalten?")
        }

        for url in fontURLs {
            var error: Unmanaged<CFError>?
            let success = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            if !success {
                // "Bereits registriert" (z.B. bei erneutem Aufruf/Hot-Reload)
                // ist harmlos, alles andere loggen wir sichtbar.
                if let error = error?.takeRetainedValue() {
                    let nsError = error as Error as NSError
                    if nsError.code != CTFontManagerError.alreadyRegistered.rawValue {
                        print("⚠️ Fehler beim Registrieren von \(url.lastPathComponent): \(error)")
                    }
                }
            }
        }

        #if DEBUG
        printAvailableFontNames(containing: "google")
        // NEU (Rechnungs-Layout Redesign): dieselbe Gegenprüfung jetzt auch
        // für die beiden Rechnungs-Schriftfamilien, siehe
        // `Font.invoiceFont`/`Font.invoiceLabelFont` oben. Einmal die App im
        // Debug-Modus starten und Konsole prüfen, ob die dort verwendeten
        // PostScript-Namen ("Montserrat-Regular", "Montserrat-Bold", ...,
        // "IntegralCF-Medium") exakt in dieser Ausgabe auftauchen.
        printAvailableFontNames(containing: "montserrat")
        printAvailableFontNames(containing: "integral")
        #endif
    }

    #if DEBUG
    /// GEÄNDERT: War vorher `printAvailableGoogleSansNames()` und nur für
    /// "google" hartcodiert. Jetzt allgemein mit einem `nameFragment`
    /// parametrisiert, damit dieselbe Prüfung auch für "montserrat" und
    /// "integral" wiederverwendet werden kann (siehe Aufrufe oben) –
    /// gleiches Vorgehen wie damals für Google Sans: Familie + alle
    /// Mitglieder samt PostScript-Namen ausgeben, damit sich
    /// `Font.invoiceFont`/`Font.invoiceLabelFont` oben gegenprüfen lassen
    /// (Groß-/Kleinschreibung und Bindestriche/Unterstriche müssen exakt
    /// passen, sonst fällt SwiftUI kommentarlos auf die Systemschrift zurück).
    private static func printAvailableFontNames(containing nameFragment: String) {
        let matchingFamilies = NSFontManager.shared.availableFontFamilies
            .filter { $0.localizedCaseInsensitiveContains(nameFragment) }

        if matchingFamilies.isEmpty {
            print("🔎 Keine registrierte Font-Familie mit \"\(nameFragment)\" im Namen gefunden.")
            return
        }

        for family in matchingFamilies {
            print("🔎 Familie: \(family)")
            for member in NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [] {
                // member[0] ist der PostScript-Name, der in Font.custom(_:) gehört.
                print("     -> \(member)")
            }
        }
    }
    #endif
}
