import Foundation
import AppKit

/// Ein heruntergeladenes Foto samt Bildnachweis.
///
/// Der Nachweis ist kein Beiwerk: Die Fotos kommen von Openverse und
/// stehen meist unter Creative-Commons-Lizenzen, die eine Namensnennung
/// verlangen. Er wird deshalb direkt am Meme und auf dem gespeicherten
/// PNG gezeigt.
struct DelightPhotoAsset {
    var image: NSImage
    var attribution: String
    var sourceName: String
    /// Link zur Creative-Commons-Lizenz, falls vorhanden. Wird auf dem
    /// exportierten Meme mitgedruckt – eine CC-BY-Namensnennung sollte
    /// nach Möglichkeit auch auf die Lizenz verweisen.
    var licenseURL: String?
}

/// Lädt frei lizenzierte Fotos für die Meme-Karte.
///
/// **Warum nicht die KI ein Bild malen lassen?** `deepseek-chat` ist ein
/// Textmodell und kann keine Rasterbilder erzeugen. Statt ein teures
/// Bildmodell einzubinden, sucht Kritz ein passendes, frei lizenziertes
/// Foto zu den von der KI erdachten Suchbegriffen – das kostet keinen
/// Cent und macht aus dem Foto mit den zwei Textzeilen ein Meme.
///
/// **Datenschutz:** An Openverse geht nur der englische Suchbegriff, nie
/// ein Projekt- oder Kundenname. Die Fotos werden lokal zwischengespeichert,
/// damit dasselbe Meme beim erneuten Anzeigen nicht wieder heruntergeladen
/// wird.
@MainActor
final class DelightPhotoProvider {
    static let shared = DelightPhotoProvider()

    private struct OpenverseResponse: Decodable {
        let results: [OpenverseResult]
    }

    private struct OpenverseResult: Decodable {
        struct Tag: Decodable {
            let name: String?
        }

        let id: String?
        let title: String?
        let description: String?
        let url: String?
        let thumbnail: String?
        let creator: String?
        let license: String?
        let licenseVersion: String?
        let licenseURL: String?
        let foreignLandingURL: String?
        let width: Int?
        let height: Int?
        let mature: Bool?
        let tags: [Tag]?

        enum CodingKeys: String, CodingKey {
            case id, title, description, url, thumbnail, creator, license, width, height, mature, tags
            case licenseVersion = "license_version"
            case licenseURL = "license_url"
            case foreignLandingURL = "foreign_landing_url"
        }
    }

    private struct CachedMetadata: Codable {
        var attribution: String
        var sourceName: String
        var title: String?
        var creator: String?
        var license: String?
        var licenseURL: String?
        var landingURL: String?
        var cachedAt: Date
    }

    private let session: URLSession
    private var memoryCache: [String: DelightPhotoAsset] = [:]

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 40
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = [
            "User-Agent": "CartauxProjectManager/1.0 (macOS; Alltagsversuesser)",
            "Accept": "application/json,image/*"
        ]
        session = URLSession(configuration: configuration)
    }

    // MARK: Öffentlich

    /// Liefert ein bereits geladenes Foto (Speicher oder Platte), ohne
    /// Netzwerk. Die Meme-Karte zeigt so beim erneuten Öffnen sofort das
    /// bekannte Bild.
    func cachedPhoto(
        query: String,
        seed: String,
        nonce: String = "",
        source: DelightPhotoSource = .curated
    ) -> DelightPhotoAsset? {
        let key = Self.cacheKey(query: query, seed: seed, nonce: nonce, source: source)
        if let cached = memoryCache[key] { return cached }
        guard let asset = readFromDisk(key: key) else { return nil }
        memoryCache[key] = asset
        return asset
    }

    /// Lädt ein Foto. Schlägt Openverse fehl, wird ein neutrales
    /// Zufallsfoto von Picsum versucht. Schlägt auch das fehl, gibt es
    /// `nil` – die Meme-Karte zeichnet dann eine lokale Illustration.
    func loadPhoto(
        query: String,
        seed: String,
        nonce: String = "",
        source: DelightPhotoSource = .curated
    ) async -> DelightPhotoAsset? {
        if let cached = cachedPhoto(query: query, seed: seed, nonce: nonce, source: source) {
            return cached
        }

        let key = Self.cacheKey(query: query, seed: seed, nonce: nonce, source: source)
        let searchTerm = Self.searchTerm(from: query)

        if source == .curated {
            // Sicherer Standard: kein Volltext-Bilderdienst, nur der
            // kuratierte Zufallsvorrat.
            if let curated = await picsumPhoto(key: key) {
                memoryCache[key] = curated
                return curated
            }
            return nil
        }

        if let openverse = await openversePhoto(key: key, query: searchTerm) {
            memoryCache[key] = openverse
            return openverse
        }
        if let fallback = await picsumPhoto(key: key) {
            memoryCache[key] = fallback
            return fallback
        }
        return nil
    }

    // MARK: Openverse

    private func openversePhoto(key: String, query: String) async -> DelightPhotoAsset? {
        guard var components = URLComponents(string: "https://api.openverse.org/v1/images/") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "license_type", value: "commercial"),
            URLQueryItem(name: "mature", value: "false"),
            URLQueryItem(name: "aspect_ratio", value: "wide"),
            URLQueryItem(name: "category", value: "photograph")
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(OpenverseResponse.self, from: data) else {
            return nil
        }

        // ⚠️ SICHERHEIT VOR ABWECHSLUNG: Openverse sortiert nach
        // Relevanz, aber die Treffer sind nicht immer harmlos. Die
        // Filter unten verlangen einen inhaltlichen Bezug zur Suchanfrage
        // UND sperren sensible Begriffe (Krieg, Gedenken, Politik,
        // Nacktheit usw.). Lieber ein neutrales Zufallsfoto als ein
        // unpassendes Bild in einer lustigen Einblendung.
        let candidates = decoded.results.filter { Self.isUsable($0, query: query) }
        guard !candidates.isEmpty else { return nil }

        for candidate in candidates.prefix(4) {
            guard let urlString = candidate.url,
                  let imageURL = URL(string: urlString),
                  let imageData = try? await downloadImage(from: imageURL),
                  let image = NSImage(data: imageData) else { continue }

            let attribution = Self.attributionText(for: candidate)
            let metadata = CachedMetadata(
                attribution: attribution,
                sourceName: "Openverse",
                title: candidate.title,
                creator: candidate.creator,
                license: candidate.license,
                licenseURL: candidate.licenseURL,
                landingURL: candidate.foreignLandingURL,
                cachedAt: Date())
            writeToDisk(key: key, imageData: imageData, metadata: metadata)
            return DelightPhotoAsset(
                image: image,
                attribution: attribution,
                sourceName: "Openverse",
                licenseURL: candidate.licenseURL)
        }
        return nil
    }

    private func picsumPhoto(key: String) async -> DelightPhotoAsset? {
        guard let url = URL(string: "https://picsum.photos/seed/\(key)/1000/750") else { return nil }
        guard let data = try? await downloadImage(from: url),
              let image = NSImage(data: data) else { return nil }
        let attribution = "Foto: Picsum / Unsplash"
        let metadata = CachedMetadata(
            attribution: attribution,
            sourceName: "Picsum",
            title: nil,
            creator: nil,
            license: nil,
            licenseURL: nil,
            landingURL: "https://picsum.photos",
            cachedAt: Date())
        writeToDisk(key: key, imageData: data, metadata: metadata)
        return DelightPhotoAsset(
            image: image,
            attribution: attribution,
            sourceName: "Picsum",
            licenseURL: nil)
    }

    // MARK: Download

    private func downloadImage(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            throw DeepSeekDelightError.invalidResponse
        }
        if let mime = http.mimeType, !mime.hasPrefix("image/") {
            throw DeepSeekDelightError.invalidResponse
        }
        // Schutz gegen versehentlich riesige Dateien. 12 MB reichen für
        // ein Meme-Foto mehr als aus.
        guard data.count <= 12 * 1024 * 1024 else {
            throw DeepSeekDelightError.invalidResponse
        }
        return data
    }

    private static func isUsable(_ result: OpenverseResult, query: String) -> Bool {
        if result.mature == true { return false }
        if let width = result.width, width < 600 { return false }
        // Nur gemeinfreie Werke und reine Namensnennung. NC (keine
        // kommerzielle Nutzung), ND (keine Bearbeitung) und SA
        // (Share-Alike) scheiden aus: Das Überziehen einer Bildzeile ist
        // eine Bearbeitung, und für Share-Alike müsste auch das fertige
        // Meme unter derselben Lizenz stehen – das leistet die App nicht.
        guard let license = result.license?.lowercased(), !license.isEmpty else { return false }
        guard ["cc0", "pdm", "by"].contains(license) else { return false }
        guard let raw = result.url,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https" else { return false }
        let path = url.path.lowercased()
        if path.hasSuffix(".svg") || path.hasSuffix(".gif") { return false }

        // Suchtext aus Titel, Beschreibung, Rechteinhaber und Tags. Nur
        // wenn dort ein Begriff der Suchanfrage vorkommt, hat das Foto
        // überhaupt etwas mit dem Meme zu tun.
        let tagText = (result.tags ?? []).compactMap(\.name).joined(separator: " ")
        let searchable = [result.title, result.description, result.creator, tagText]
            .compactMap { $0 }
            .joined(separator: " ")
            .lowercased()
        let words = Set(searchable
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init))

        if blockedWords.contains(where: { words.contains($0) }) { return false }
        if blockedPhrases.contains(where: { searchable.contains($0) }) { return false }

        let queryTokens = searchTermTokens(from: query)
        if !queryTokens.isEmpty {
            let matches = queryTokens.filter { token in
                words.contains(token) || searchable.contains(token)
            }
            guard !matches.isEmpty else { return false }
        }
        return true
    }

    /// Wörter, die in einer lustigen Einblendung nichts verloren haben.
    /// Bewusst als ganze Wörter geprüft („war“ darf nicht „warm“ treffen).
    private static let blockedWords: Set<String> = [
        "war", "wars", "military", "navy", "army", "soldier", "soldiers",
        "veteran", "veterans", "defense", "defence", "embassy", "government",
        "police", "memorial", "commemoration", "honoring", "funeral", "funerals",
        "grave", "graves", "cemetery", "death", "dead", "gun", "guns", "weapon",
        "weapons", "violence", "violent", "blood", "nazi", "hitler", "holocaust",
        "protest", "protesters", "politics", "political", "politician", "trump",
        "biden", "refugee", "refugees", "religion", "religious", "church",
        "mosque", "temple", "nude", "naked", "erotic", "sexy", "lingerie",
        "adult", "covid", "hospital", "sick", "poverty", "disaster", "fire",
        "crash", "accident", "terror", "terrorism", "isis", "bomb", "bombing",
        "shooting", "corpse", "wounded", "injured", "tragedy", "tragic",
        "genocide", "slavery", "execution", "torture", "abuse", "suicide",
        "drugs", "overdose", "corona", "pandemic", "quarantine"
    ]

    private static let blockedPhrases: [String] = [
        "9-11", "9/11", "september 11", "twin towers", "world trade center",
        "air force", "national guard", "white house", "us embassy",
        "united states embassy", "department of defense", "ministry of defence"
    ]

    private static func searchTermTokens(from query: String) -> [String] {
        let stop: Set<String> = [
            "a", "an", "the", "on", "of", "in", "with", "and", "or", "for",
            "to", "at", "from", "by", "photo", "image", "picture"
        ]
        return query
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= 3 && !stop.contains($0) }
    }

    private static func attributionText(for result: OpenverseResult) -> String {
        var pieces: [String] = []
        if let creator = result.creator?.trimmingCharacters(in: .whitespacesAndNewlines), !creator.isEmpty {
            pieces.append("Foto: \(creator)")
        } else {
            pieces.append("Foto: Openverse")
        }
        if let license = result.license?.lowercased(), !license.isEmpty {
            if license == "cc0" || license == "pdm" {
                pieces.append("gemeinfrei")
            } else {
                var text = "CC \(license.uppercased())"
                if let version = result.licenseVersion, !version.isEmpty {
                    text += " \(version)"
                }
                pieces.append(text)
            }
        }
        return pieces.joined(separator: " · ")
    }

    private static func searchTerm(from query: String) -> String {
        let cleaned = query
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "creative studio desk" }
        // Openverse mag keine überlangen Suchanfragen; vier Wörter reichen.
        let words = cleaned.split(separator: " ").prefix(5).joined(separator: " ")
        return String(words)
    }

    // MARK: Cache

    private static func cacheKey(
        query: String,
        seed: String,
        nonce: String,
        source: DelightPhotoSource
    ) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "v3-\(source.rawValue)|\(query)|\(seed)|\(nonce)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    private func fileURLs(for key: String) -> (image: URL, metadata: URL) {
        let directory = DelightPaths.photoDirectory
        return (
            directory.appendingPathComponent("\(key).jpg"),
            directory.appendingPathComponent("\(key).json")
        )
    }

    private func readFromDisk(key: String) -> DelightPhotoAsset? {
        let urls = fileURLs(for: key)
        guard let data = try? Data(contentsOf: urls.image),
              let image = NSImage(data: data) else { return nil }
        let metadata = (try? Data(contentsOf: urls.metadata))
            .flatMap { try? JSONDecoder().decode(CachedMetadata.self, from: $0) }
        return DelightPhotoAsset(
            image: image,
            attribution: metadata?.attribution ?? "Foto: Openverse",
            sourceName: metadata?.sourceName ?? "Openverse",
            licenseURL: metadata?.licenseURL)
    }

    private func writeToDisk(key: String, imageData: Data, metadata: CachedMetadata) {
        DelightPaths.ensureDirectory(DelightPaths.photoDirectory)
        let urls = fileURLs(for: key)
        try? imageData.write(to: urls.image, options: [.atomic])
        if let encoded = try? JSONEncoder().encode(metadata) {
            try? encoded.write(to: urls.metadata, options: [.atomic])
        }
        pruneCache(keeping: 48)
    }

    /// Hält den Bilderordner klein. 48 Fotos reichen für viele Wochen
    /// und belegen nur wenige Megabyte.
    private func pruneCache(keeping limit: Int) {
        let directory = DelightPaths.photoDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }

        let images = files.filter { $0.pathExtension.lowercased() == "jpg" }
        guard images.count > limit else { return }
        let sorted = images.sorted {
            let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhs > rhs
        }
        for old in sorted.dropFirst(limit) {
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.removeItem(at: old.deletingPathExtension().appendingPathExtension("json"))
        }
    }
}
