import Foundation

class BookmarkService {
    static let shared = BookmarkService()
    
    private let overallFolderBookmarkKey = "overallFolderBookmark"
    private let templateBookmarkKey = "templateBookmark" // NEU
    // NEU (Bibliothek-Feature): Bookmark für den vom Nutzer gewählten
    // "Media Ordner" (Ziel für Musik-/Soundeffekt-/Medien-Importe der
    // Bibliothek, siehe FileSystemService/MediaLibraryManager). Exakt
    // dasselbe Security-Scoped-Bookmark-Muster wie beim Overall Folder
    // und Template oben.
    private let mediaFolderBookmarkKey = "mediaFolderBookmark"
    
    private(set) var overallFolderURL: URL?
    private(set) var templateURL: URL? // NEU
    // NEU (Bibliothek-Feature)
    private(set) var mediaFolderURL: URL?
    
    private init() {
        // WICHTIG (2026-09-30): Die Lesezeichen (Zugriffsrechte auf Projekt-
        // und Medienordner) liegen in den Einstellungen. Nach dem Abschalten
        // der Sandbox liegen die an einer anderen Stelle, deshalb muss der
        // einmalige Datenumzug VOR dem Lesen gelaufen sein – siehe
        // `SandboxExitMigration`.
        _ = SandboxExitMigration.completed
        loadBookmarks()
    }
    
    func saveOverallFolder(url: URL) {
        saveBookmark(for: url, key: overallFolderBookmarkKey)
        overallFolderURL = url
    }
    
    func saveTemplate(url: URL) { // NEU
        saveBookmark(for: url, key: templateBookmarkKey)
        templateURL = url
    }
    
    // NEU (Bibliothek-Feature): Setzt (oder ersetzt) den Media Ordner,
    // analog zu saveOverallFolder/saveTemplate oben.
    func saveMediaFolder(url: URL) {
        saveBookmark(for: url, key: mediaFolderBookmarkKey)
        mediaFolderURL = url
    }
    
    private func saveBookmark(for url: URL, key: String) {
        do {
            let bookmarkData = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: key)
        } catch {
            print("Fehler beim Erstellen des Bookmarks für \(key): \(error)")
        }
    }
    
    private func loadBookmarks() {
        overallFolderURL = resolveBookmark(for: overallFolderBookmarkKey)
        templateURL = resolveBookmark(for: templateBookmarkKey)
        // NEU (Bibliothek-Feature)
        mediaFolderURL = resolveBookmark(for: mediaFolderBookmarkKey)
    }
    
    private func resolveBookmark(for key: String) -> URL? {
        guard let bookmarkData = UserDefaults.standard.data(forKey: key) else { return nil }
        var isStale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            if isStale {
                saveBookmark(for: url, key: key) // Erneuern, falls verschoben
            }
            return url
        } catch {
            print("Fehler beim Laden des Bookmarks für \(key): \(error)")
            return nil
        }
    }
}
