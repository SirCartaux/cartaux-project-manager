import Foundation

enum AssetType: String, Codable {
    case file
    case link
    case folder
}

struct ProjectAsset: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var type: AssetType
    var pathOrURL: String // Bei Dateien/Links der Pfad/URL, bei Ordnern leer ("")
    
    // Ordner-Spezifisch
    var children: [ProjectAsset]?
    var isExpanded: Bool?
    // NEU: Automatisch zugewiesene Farbe des Ordners (nur bei type == .folder
    // relevant). Optional mit Default `nil`, damit das Codable-Format
    // abwärtskompatibel bleibt – alte gespeicherte Projekte laden weiterhin
    // (fehlender Schlüssel im JSON -> `nil`, siehe `FolderColor.color` bzw.
    // den Fallback auf `.blue` an den Stellen, die die Icon-Farbe rendern).
    var folderColor: FolderColor? = nil
    // NEU (Sortieren nach Erstellungsdatum): Zeitpunkt, zu dem dieses Asset
    // in der App angelegt wurde. Optional mit Default `nil` – gleiches
    // Abwärtskompatibilitäts-Muster wie `folderColor`: alte gespeicherte
    // Assets ohne diesen Schlüssel laden weiterhin klaglos, gelten dann
    // aber als "undatiert" (siehe `effectiveDateAdded` unten, Fallback auf
    // `.distantPast`, damit sie beim Sortieren nach Datum konsequent ganz
    // ans Ende rutschen statt fälschlich ganz oben zu erscheinen).
    // Der Initializer-Default ist bewusst `Date()` (nicht `nil`), damit
    // JEDES neu angelegte Asset automatisch einen Zeitstempel bekommt,
    // ohne dass alle bestehenden `ProjectAsset(...)`-Aufrufe im Projekt
    // angepasst werden müssen.
    var dateAdded: Date? = nil
    
    init(
        id: UUID = UUID(),
        title: String,
        type: AssetType,
        pathOrURL: String = "",
        children: [ProjectAsset]? = nil,
        isExpanded: Bool? = true,
        folderColor: FolderColor? = nil,
        dateAdded: Date? = Date()
    ) {
        self.id = id
        self.title = title
        self.type = type
        self.pathOrURL = pathOrURL
        self.children = children
        self.isExpanded = isExpanded
        self.folderColor = folderColor
        self.dateAdded = dateAdded
    }
    
    // BUGFIX (Import alter Backups): Gleiches Problem wie in
    // `Project.init(from:)`/`Client.init(from:)` (siehe dortige
    // Kommentare). `pathOrURL` hat zwar keinen `= ""`-Default im
    // Initializer-Sinn oben, ist aber ebenfalls eine nicht-optionale
    // Property, die in sehr alten Backups (z.B. reine Ordner-Assets ohne
    // Pfad) fehlen könnte. Manueller `init(from:)` mit
    // `decodeIfPresent(...) ?? Default` für alle potenziell fehlenden
    // Felder.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        type = try container.decode(AssetType.self, forKey: .type)
        pathOrURL = try container.decodeIfPresent(String.self, forKey: .pathOrURL) ?? ""
        children = try container.decodeIfPresent([ProjectAsset].self, forKey: .children)
        isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded)
        folderColor = try container.decodeIfPresent(FolderColor.self, forKey: .folderColor)
        dateAdded = try container.decodeIfPresent(Date.self, forKey: .dateAdded)
    }
}

// NEU: Womit ein Ordnerinhalt sortiert werden kann (Kontextmenü-Einträge
// "Nach Namen sortieren" / "Nach Erstellungsdatum sortieren" in
// ProjectDetailView, siehe ProjectManager.sortFolderChildren).
enum AssetSortType {
    case name
    case dateAdded
}

extension ProjectAsset {
    /// NEU: Fallback analog zu `Project.effectiveDate` – Assets ohne
    /// gespeichertes `dateAdded` (z.B. aus einem alten Backup) gelten als
    /// "undatiert" und rutschen beim Sortieren nach Datum konsequent ans
    /// Ende, statt fälschlich ganz oben (bei "neueste zuerst") zu landen.
    var effectiveDateAdded: Date {
        dateAdded ?? .distantPast
    }
    
    /// NEU (ZIP-Feature): Ob dieses Asset ein ZIP-Archiv ist.
    ///
    /// BEWUSST abgeleitet (Endung von `pathOrURL`) statt als eigener
    /// `AssetType`-Fall oder als gespeichertes Flag. Gründe:
    /// - Ein ZIP ist physisch eine völlig normale Datei im Projektordner –
    ///   jede Modell-Sonderbehandlung würde die bestehende Dedup-Logik
    ///   gefährden. Der kritischste Punkt: `allFilePathOrURLsRecursively()`
    ///   in ProjectManager.swift sammelt nur `.file`-Assets; fehlte der
    ///   ZIP-Name dort, würde `reconcileFolder`/`ProjectFolderWatcher` die
    ///   von uns selbst geschriebene Datei als "unbekannt" erkennen und ein
    ///   DUPLIKAT-Asset anlegen (erst beim nächsten Projektöffnen sichtbar).
    /// - `AssetType` ist ein `String`-Enum ohne Fallback: ein
    ///   `"type": "zip"` im JSON würde in einer älteren App-Version (oder
    ///   beim Import eines Backups dort) das komplette Kunden-File beim
    ///   Decoden scheitern lassen.
    /// - Nebeneffekt (gewollt): Auch eine per Finder hereingezogene
    ///   `.zip`-Datei bekommt automatisch die Archiv-Optik und den
    ///   "Entpacken"-Kontextmenüpunkt, ohne Zusatzlogik.
    ///
    /// Folge (bewusst akzeptiert): "Umbenennen..." ändert nur `title`, nicht
    /// den Dateinamen – genau wie bei jedem anderen Datei-Asset. Die Optik
    /// hängt an `pathOrURL` und bleibt daher korrekt.
    /// NEU (Format-Symbole, 2026-09-29): Die Dateiendung in Kleinbuchstaben,
    /// ohne Punkt ("" bei Ordnern, Links und Dateien ohne Endung).
    ///
    /// Ebenfalls bewusst aus `pathOrURL` abgeleitet und NICHT aus `title`:
    /// „Umbenennen..." ändert nur `title`, nicht den Dateinamen (siehe
    /// `isZipArchive` unten). Das Symbol muss sich am ECHTEN Dateinamen
    /// orientieren, sonst bekäme eine umbenannte `.psd` plötzlich das
    /// Symbol einer anderen Endung.
    var fileExtension: String {
        guard type == .file else { return "" }
        return (pathOrURL as NSString).pathExtension.lowercased()
    }

    var isZipArchive: Bool {
        fileExtension == "zip"
    }
    
    /// Wandelt `pathOrURL` in eine gültige Datei- oder Web-URL um (sofern es kein Ordner ist)
    var resolvedURL: URL? {
        guard type != .folder else { return nil }
        if type == .link {
            return URL(string: pathOrURL)
        } else {
            return URL(fileURLWithPath: pathOrURL)
        }
    }
    
    /// Das erste auswählbare / vorschau-fähige Asset (falls selbst Ordner, das erste Kind)
    var primaryPreviewURL: URL? {
        if type != .folder {
            return resolvedURL
        }
        return allNestedFileURLs.first
    }
    
    /// Sammelt ALLE physischen Datei-URLs innerhalb dieses Assets (inkl. Unterordnern)
    var allNestedFileURLs: [URL] {
        var urls: [URL] = []
        if type != .folder {
            if let url = resolvedURL {
                urls.append(url)
            }
        } else if let children = children {
            for child in children {
                urls.append(contentsOf: child.allNestedFileURLs)
            }
        }
        return urls
    }
}
