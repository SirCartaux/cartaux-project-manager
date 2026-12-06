import Foundation
import CoreGraphics
import SwiftUI // NEU: für Font/Color in PinboardFontChoice/PinboardTextColor (siehe unten)

/// NEU: Ein einzelnes Bild auf der Pinnwand eines Kunden.
///
/// `fileName` ist bewusst NUR der Dateiname (nicht der volle Pfad) –
/// analog zu `ProjectAsset.pathOrURL` bei `.file`-Assets. Der Basisordner
/// wird erst beim Anzeigen/Laden aus der `clientId` rekonstruiert (siehe
/// `FileSystemService.pinboardImageURL(clientId:fileName:)`), damit das
/// Modell unabhängig vom konkreten App-Support-Pfad des jeweiligen Macs
/// bleibt (der sich z.B. bei einem Datenbank-Import auf einem anderen Mac
/// ohnehin unterscheiden würde).
struct PinboardImage: Identifiable, Codable, Hashable {
    let id: UUID
    var fileName: String
    // Position auf der Pinnwand-Leinwand, in einem FESTEN, von der
    // tatsächlichen Fenstergröße unabhängigen Koordinatenraum (siehe
    // Pinboard.canvasSize). x/y = Mittelpunkt des Bildes.
    var x: Double
    var y: Double
    // NEU: Manuelle Rotation in Grad (Scrollrad, siehe
    // PinboardImageInteractionView). Optional mit Default `nil` für
    // Abwärtskompatibilität – `nil` heißt "noch nie manuell gedreht",
    // dann greift weiterhin die bisherige deterministische, aus der ID
    // abgeleitete Zufalls-Rotation (siehe `effectiveRotationDegrees`
    // unten), bestehende Pins sehen also unverändert aus.
    var rotationDegrees: Double? = nil
    // NEU: Manuelle Skalierung (Shift+Scrollrad). Optional mit Default
    // `nil` = Normalgröße (Faktor 1.0).
    var scale: Double? = nil
    // NEU: SHA256-Hash des Dateiinhalts, einmalig beim ersten Kopieren
    // berechnet und HIER persistiert (siehe
    // FileSystemService.contentHash / ProjectManager.addPinboardImage).
    // Grundlage der Deduplizierung: Zieht man dieselbe Datei mehrfach auf
    // die Pinnwand, referenzieren mehrere PinboardImage-Einträge
    // denselben `fileName`, statt die Datei erneut zu kopieren. Optional
    // mit Default `nil`, da ältere, bereits gespeicherte Pinnwand-Bilder
    // noch keinen Hash haben – die Dedup-Prüfung ignoriert Einträge ohne
    // Hash einfach (kein rückwirkender Abgleich beim Laden nötig).
    var contentHash: String? = nil

    init(id: UUID = UUID(), fileName: String, x: Double, y: Double, rotationDegrees: Double? = nil, scale: Double? = nil, contentHash: String? = nil) {
        self.id = id
        self.fileName = fileName
        self.x = x
        self.y = y
        self.rotationDegrees = rotationDegrees
        self.scale = scale
        self.contentHash = contentHash
    }
}

extension PinboardImage {
    // NEU: Fallback für `rotationDegrees == nil` – identische Formel wie
    // die bisherige, private `stableRotationDegrees` in
    // ClientPinboardView.PinboardImageView, jetzt hierher zentralisiert,
    // damit sowohl die Darstellung als auch
    // ProjectManager.adjustPinboardImageRotation (die relativ zum
    // aktuellen Wert dreht) dieselbe Basis verwenden.
    var effectiveRotationDegrees: Double {
        rotationDegrees ?? Double(abs(id.hashValue % 11) - 5)
    }

    // NEU: Fallback für `scale == nil`.
    var effectiveScale: Double {
        scale ?? 1.0
    }
}

// MARK: - Pinnwand-Text

/// NEU: Schriftarten-Auswahl für `PinboardText`. Bewusst NICHT mehr (wie
/// zuvor) eine feste 4er-Kuration, sondern ein beliebiger Font-
/// Familienname – die Auswahl im Kontextmenü listet dafür ALLE auf dem
/// System installierten Schriftfamilien auf (siehe
/// `NSFontManager.shared.availableFontFamilies` in
/// PinboardTextInteractionView.swift), nicht nur eine kuratierte Auswahl.
/// `familyName == nil` ist weiterhin der Sonderfall "App-eigene
/// Standardschrift" (analog zum bisherigen `.standard`-Fall).
struct PinboardFontChoice: Hashable {
    var familyName: String?

    static let appDefault = PinboardFontChoice(familyName: nil)

    var id: String { familyName ?? "__appDefault__" }

    var displayName: String {
        familyName ?? "Standard"
    }

    /// "Standard" (familyName == nil) verwendet exakt dieselbe App-eigene
    /// Schrift wie der Rest der App (siehe `Font.appFont(size:)`, z.B. in
    /// Cartaux_Project_ManagerApp.swift). Jede andere Auswahl greift direkt
    /// auf den vom Nutzer gewählten, installierten Font zurück. Existiert
    /// dieser auf dem Zielsystem ausnahmsweise nicht mehr (z.B. nach einer
    /// Datenbank-Übertragung auf einen anderen Mac), fällt SwiftUI
    /// automatisch auf die Systemschrift zurück.
    func font(size: CGFloat) -> Font {
        guard let familyName else { return .appFont(size: size) }
        return .custom(familyName, size: size)
    }
}

extension PinboardFontChoice: Codable {
    /// NEU (Abwärtskompatibilität): Ältere, vor dieser Umstellung
    /// gespeicherte Pinnwand-Texte enthalten noch eine der vier alten,
    /// kuratierten Rohwerte ("standard"/"serif"/"handwritten"/"monospace").
    /// Diese werden beim Laden auf einen sinnvollen, tatsächlich
    /// installierten Font (bzw. weiterhin die App-Standardschrift)
    /// abgebildet, damit bestehende Pinnwände nach dem Update nicht
    /// plötzlich mit einem ungültigen Font-Namen laden oder ihr Aussehen
    /// verlieren. JEDER andere Rohwert wird 1:1 als Font-Familienname
    /// übernommen (das ist der neue, normale Fall).
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "standard":
            self = .appDefault
        case "serif":
            self = PinboardFontChoice(familyName: "Times New Roman")
        case "handwritten":
            self = PinboardFontChoice(familyName: "Snell Roundhand")
        case "monospace":
            self = PinboardFontChoice(familyName: "Menlo")
        default:
            self = PinboardFontChoice(familyName: raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(familyName ?? "standard")
    }
}

/// NEU (Bonus-Feature): Kuratierte Textfarben-Auswahl, gleiches Muster wie
/// `PinboardFontChoice` oben.
enum PinboardTextColor: String, Codable, CaseIterable, Identifiable, Hashable {
    case black, white, red, orange, yellow, green, blue, purple

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .black: return "Schwarz"
        case .white: return "Weiß"
        case .red: return "Rot"
        case .orange: return "Orange"
        case .yellow: return "Gelb"
        case .green: return "Grün"
        case .blue: return "Blau"
        case .purple: return "Lila"
        }
    }

    var color: Color {
        switch self {
        case .black: return .black
        case .white: return .white
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        }
    }
}

/// NEU: Ein einzelner Text auf der Pinnwand eines Kunden. Bewusst als
/// EIGENES, separates Array (`Pinboard.texts`) neben `images` geführt statt
/// in ein gemeinsames, polymorphes "Items"-Array vereinheitlicht – siehe
/// Feature-Plan. Konsequenz (gewählt statt echtem gemischten Stapeln):
/// Texte rendern in `ClientPinboardView.body` immer NACH den Bildern und
/// liegen im ZStack damit immer sichtbar OBEN drauf.
struct PinboardText: Identifiable, Codable, Hashable {
    let id: UUID
    var content: String
    // Position im selben festen Canvas-Koordinatenraum wie PinboardImage
    // (siehe Pinboard.canvasSize). x/y = Mittelpunkt des Texts.
    var x: Double
    var y: Double
    var fontChoice: PinboardFontChoice
    var fontSize: Double
    var hasDropShadow: Bool
    // NEU (Bonus-Feature): Textfarbe, ebenso kuratiert statt frei wählbar.
    var color: PinboardTextColor
    // NEU: Manuelle Rotation in Grad (Scrollrad OHNE Shift, siehe
    // PinboardTextInteractionView – Shift+Scrollrad ändert stattdessen
    // `fontSize`, exakt dasselbe Muster wie Rotation/Skalierung bei
    // `PinboardImage`). Optional mit Default `nil` für Abwärtskompatibilität
    // (ältere, bereits gespeicherte Pinnwand-Texte haben noch kein
    // Rotationsfeld) – `nil` heißt schlicht "nie gedreht", siehe
    // `effectiveRotationDegrees` unten. Anders als bei `PinboardImage` KEIN
    // zufälliger Default-Tilt beim Erstellen: Ein frisch eingefügter Text
    // soll gerade stehen, nicht wie ein hingeworfenes Foto wirken.
    var rotationDegrees: Double? = nil

    init(
        id: UUID = UUID(),
        content: String = "",
        x: Double,
        y: Double,
        fontChoice: PinboardFontChoice = .appDefault,
        fontSize: Double = 32,
        hasDropShadow: Bool = false,
        color: PinboardTextColor = .black,
        rotationDegrees: Double? = nil
    ) {
        self.id = id
        self.content = content
        self.x = x
        self.y = y
        self.fontChoice = fontChoice
        self.fontSize = fontSize
        self.hasDropShadow = hasDropShadow
        self.color = color
        self.rotationDegrees = rotationDegrees
    }
}

extension PinboardText {
    // NEU: Fallback für `rotationDegrees == nil` – anders als bei
    // `PinboardImage.effectiveRotationDegrees` schlicht 0 statt einer aus
    // der ID abgeleiteten Zufallsdrehung (siehe Kommentar am Feld oben).
    var effectiveRotationDegrees: Double {
        rotationDegrees ?? 0
    }
}

/// NEU: Fasst genau die Stil-Eigenschaften eines `PinboardText` zusammen,
/// die der Nutzer über das Kontextmenü verstellen kann (Schriftart,
/// -größe, Schatten, Farbe – NICHT `content`/`x`/`y`, die sind pro Text
/// individuell). Wird von `ProjectManager` gemerkt, sobald einer dieser
/// Werte an IRGENDEINEM Pinnwand-Text geändert wird, und als Vorgabe für
/// den NÄCHSTEN neu erstellten Text verwendet (siehe
/// `ProjectManager.lastUsedPinboardTextStyle` / `.addPinboardText`), statt
/// jeden neuen Text immer wieder mit den App-Standardwerten zu starten.
struct PinboardTextStyle: Hashable {
    var fontChoice: PinboardFontChoice = .appDefault
    var fontSize: Double = 32
    var hasDropShadow: Bool = false
    var color: PinboardTextColor = .black
}

// MARK: - Pinnwand-Zonen

/// NEU (Zonen-Feature): Feste 16er-Farbpalette für Zonen, gleiches Muster
/// wie `PinboardTextColor` oben (kuratiert statt frei wählbar). Anders als
/// bei `PinboardTextColor` wählt der Nutzer diese Farbe NICHT selbst aus –
/// sie wird beim Erstellen einer Zone automatisch anhand ihrer Position in
/// der Erstellungsreihenfolge zugewiesen (siehe
/// `ProjectManager.addPinboardZone`: `pinboard.zones.count % 16`, dann FEST
/// im Modell gespeichert). Ab der 17. Zone wiederholt sich die Palette –
/// "unendlich viele Zonen" bei nur 16 tatsächlich unterscheidbaren Farben,
/// wie im Feature-Plan besprochen.
enum PinboardZoneColor: Int, CaseIterable {
    case red, orange, yellow, lime, green, teal, cyan, blue
    case indigo, purple, magenta, pink, brown, gray, mint, cocoa

    var color: Color {
        switch self {
        case .red: return Color(red: 0.93, green: 0.26, blue: 0.21)
        case .orange: return Color(red: 0.98, green: 0.55, blue: 0.09)
        case .yellow: return Color(red: 0.98, green: 0.80, blue: 0.13)
        case .lime: return Color(red: 0.68, green: 0.85, blue: 0.16)
        case .green: return Color(red: 0.22, green: 0.72, blue: 0.35)
        case .teal: return Color(red: 0.10, green: 0.68, blue: 0.62)
        case .cyan: return Color(red: 0.11, green: 0.73, blue: 0.90)
        case .blue: return Color(red: 0.16, green: 0.45, blue: 0.96)
        case .indigo: return Color(red: 0.35, green: 0.34, blue: 0.84)
        case .purple: return Color(red: 0.58, green: 0.30, blue: 0.85)
        case .magenta: return Color(red: 0.85, green: 0.24, blue: 0.75)
        case .pink: return Color(red: 0.95, green: 0.40, blue: 0.55)
        case .brown: return Color(red: 0.58, green: 0.42, blue: 0.27)
        case .gray: return Color(red: 0.55, green: 0.58, blue: 0.62)
        case .mint: return Color(red: 0.25, green: 0.85, blue: 0.68)
        case .cocoa: return Color(red: 0.42, green: 0.29, blue: 0.20)
        }
    }

    /// NEU: Löst einen persistierten, ggf. aus einer älteren/kleineren
    /// Palette stammenden `colorIndex` robust auf – per Modulo, damit auch
    /// ein theoretisch "verirrter" Index (z.B. durch künftige Änderungen an
    /// `allCases.count`) niemals zu einem Crash/Out-of-Bounds führt,
    /// sondern schlicht auf eine der 16 Farben zurückfällt.
    static func color(for index: Int) -> Color {
        let cases = allCases
        guard !cases.isEmpty else { return .gray }
        let safeIndex = ((index % cases.count) + cases.count) % cases.count
        return cases[safeIndex].color
    }
}

/// NEU (Zonen-Feature): Wohin eine `PinboardZone` beim Anklicken führt –
/// entweder ein externer Web-Link oder ein Projekt desselben Kunden.
///
/// `clientId` wird bewusst NICHT mitgespeichert: Eine Zone lebt ohnehin nur
/// innerhalb von `Client.pinboard` genau dieses einen Kunden (siehe
/// `Pinboard.zones` unten), das verknüpfte Projekt muss beim Auflösen also
/// nur unter DIESEM Kunden gesucht werden – exakt dasselbe "immer live aus
/// ProjectManager.clients nachlesen"-Prinzip wie
/// `AppActivityMonitor.currentClientAndProject`, nicht per gespeicherter
/// Kopie.
///
/// Manuelles `Codable` (statt der von Swift synthetisierten Kodierung für
/// Enums mit Associated Values) – analog zu `PinboardFontChoice.init(from:)`
/// oben –, damit das JSON stabil und lesbar bleibt
/// (`{"type":"url","url":"..."}` bzw. `{"type":"project","projectId":"..."}`)
/// und nicht von Swifts interner, nicht garantierter Default-Kodierung für
/// solche Enums abhängt.
enum PinboardZoneLink: Hashable {
    case url(URL)
    case project(projectId: UUID)
}

extension PinboardZoneLink: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, url, projectId
    }

    private enum Kind: String, Codable {
        case url, project
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .type)
        switch kind {
        case .url:
            self = .url(try container.decode(URL.self, forKey: .url))
        case .project:
            self = .project(projectId: try container.decode(UUID.self, forKey: .projectId))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .url(let url):
            try container.encode(Kind.url, forKey: .type)
            try container.encode(url, forKey: .url)
        case .project(let projectId):
            try container.encode(Kind.project, forKey: .type)
            try container.encode(projectId, forKey: .projectId)
        }
    }
}

/// NEU (Zonen-Feature): Ein unsichtbarer, rechteckiger "Hotspot" auf der
/// Pinnwand, der beim Anklicken einen Link öffnet oder zu einem Projekt
/// navigiert (siehe `PinboardZoneLink` oben).
///
/// Anders als `PinboardImage`/`PinboardText` (dort ist `x`/`y` der
/// MITTELPUNKT, siehe dortige Kommentare) speichert `PinboardZone` `x`/`y`
/// bewusst als OBERE LINKE ECKE: Bei einem Rechteck mit frei veränderbarer
/// Breite/Höhe (Resize-Handles im Übersichtsmodus, siehe Feature-Plan) ist
/// top-left als Referenzpunkt deutlich einfacher zu handhaben als ein
/// Mittelpunkt, der bei JEDER Größenänderung mit verschoben werden müsste,
/// nur um die Ecken an Ort und Stelle zu halten.
struct PinboardZone: Identifiable, Codable, Hashable {
    /// NEU: Mindestbreite/-höhe (im Canvas-Koordinatenraum), auf die eine
    /// Zone beim Resizen geklemmt wird (siehe
    /// `ProjectManager.resizePinboardZone`) – verhindert, dass eine Zone
    /// beim Ziehen an einem Handle auf 0 schrumpft und dadurch praktisch
    /// unauffindbar wird.
    static let minimumSize: Double = 20

    let id: UUID
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    // Siehe `PinboardZoneColor` oben – Index in die feste 16er-Palette,
    // einmalig bei der Erstellung zugewiesen und danach unveränderlich.
    var colorIndex: Int
    var link: PinboardZoneLink

    init(id: UUID = UUID(), x: Double, y: Double, width: Double, height: Double, colorIndex: Int, link: PinboardZoneLink) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.colorIndex = colorIndex
        self.link = link
    }

    var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    /// NEU: Normalisiert ein beliebig "verkehrt herum" gezogenes Rechteck
    /// (z.B. von unten-rechts nach oben-links, wie es beim freien Aufziehen
    /// per Maus – mouseDown/mouseDragged/mouseUp – zwangsläufig vorkommt)
    /// auf ein Rechteck mit garantiert positiver Breite/Höhe und einer
    /// tatsächlich oben-links liegenden Ecke. `CGRect.standardized` allein
    /// reicht dafür aus (macht exakt das), hier nur als benannter,
    /// selbsterklärender Wrapper für die Aufrufer in `ProjectManager`.
    static func normalized(_ rect: CGRect) -> CGRect {
        rect.standardized
    }
}

/// NEU: Die komplette Pinnwand eines Kunden – Hintergrund + alle Bilder.
/// Wird nur angezeigt, wenn ein Kunde, aber kein Projekt ausgewählt ist
/// (siehe ClientPinboardView / ContentView).
struct Pinboard: Codable, Hashable {
    // NEU: Fester, von der tatsächlichen Fenstergröße unabhängiger
    // Referenz-Koordinatenraum, auf den sich ALLE `PinboardImage.x`/`.y`
    // beziehen (siehe PinboardImage-Dokumentation oben). Zentral hier als
    // Konstante hinterlegt (statt z.B. nur privat in ClientPinboardView),
    // damit sowohl die View (Rendering/Skalierung) als auch ProjectManager
    // (Standard-Kaskadenposition beim Hinzufügen ohne Drop-Position) exakt
    // denselben Wert verwenden und nicht zwei unabhängig gepflegte "Magic
    // Numbers" auseinanderlaufen können.
    static let canvasSize = CGSize(width: 1800, height: 1200)
    
    // Dateiname des vom Nutzer gewählten, eigenen Hintergrundbilds
    // (innerhalb des kunden-eigenen Pinnwand-Ordners, analog zu
    // PinboardImage.fileName). `nil` = die eingebaute Standard-Textur wird
    // verwendet (siehe ClientPinboardView – dort rein programmatisch
    // gezeichnet, kein Asset-Katalog-Bild nötig).
    var backgroundFileName: String? = nil
    var images: [PinboardImage] = []
    // NEU: separates Array für Texte (siehe PinboardText-Dokumentation
    // oben). Optional mit Default `[]`, damit alte gespeicherte Kunden
    // ohne diesen Schlüssel weiterhin klaglos laden (gleiches
    // Abwärtskompatibilitäts-Muster wie überall sonst in diesem Projekt) –
    // KEINE Änderung an ProjectDatabaseStore nötig, `pinboard` wird dort
    // schon heute als Ganzes gespeichert/geladen.
    var texts: [PinboardText] = []
    // NEU (Zonen-Feature): separates Array für Zonen, gleiches Prinzip wie
    // `texts` oben (eigenes Array statt eines gemeinsamen, polymorphen
    // "Items"-Arrays – siehe Kommentar an `PinboardText` weiter oben, der
    // dieselbe Entscheidung schon für Texte begründet). Optional mit
    // Default `[]`, damit alte gespeicherte Kunden ohne diesen Schlüssel
    // weiterhin klaglos laden – KEINE Änderung an ProjectDatabaseStore
    // nötig, `pinboard` wird dort schon heute als Ganzes gespeichert/
    // geladen.
    var zones: [PinboardZone] = []

    init(backgroundFileName: String? = nil, images: [PinboardImage] = [], texts: [PinboardText] = [], zones: [PinboardZone] = []) {
        self.backgroundFileName = backgroundFileName
        self.images = images
        self.texts = texts
        self.zones = zones
    }
    
    // BUGFIX (Import alter Backups): Gleiches Problem wie in
    // `Project.init(from:)`/`Client.init(from:)`/`ProjectAsset.init(from:)`
    // (siehe dortige Kommentare). Insbesondere `texts` und – NEU – `zones`
    // wurden erst NACHTRÄGLICH zu `Pinboard` hinzugefügt (siehe Kommentare
    // oben) – ein Backup, das vor der Einführung von Pinnwand-Texten bzw.
    // -Zonen exportiert wurde, hat für `Pinboard` schlicht keinen
    // `"texts"`- bzw. `"zones"`-Key im JSON. Manueller `init(from:)` mit
    // `decodeIfPresent(...) ?? Default` für alle potenziell fehlenden
    // Felder.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        backgroundFileName = try container.decodeIfPresent(String.self, forKey: .backgroundFileName)
        images = try container.decodeIfPresent([PinboardImage].self, forKey: .images) ?? []
        texts = try container.decodeIfPresent([PinboardText].self, forKey: .texts) ?? []
        zones = try container.decodeIfPresent([PinboardZone].self, forKey: .zones) ?? []
    }
}
