import Foundation
import Security
import Observation

// MARK: - Fehler

/// Fehler, die dem Nutzer in den Einstellungen verständlich angezeigt
/// werden. Die deutschen Texte sind bewusst konkret: „Fehler 401“ allein
/// hilft niemandem.
enum DeepSeekDelightError: LocalizedError, Equatable {
    case missingKey
    case invalidKey
    case insufficientBalance
    case rateLimited
    case server(Int)
    case network(String)
    case invalidResponse
    case emptyBatch
    case budget(String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Kein DeepSeek-Token hinterlegt."
        case .invalidKey:
            return "Der DeepSeek-Token wurde nicht akzeptiert. Bitte prüfe ihn in den Einstellungen."
        case .insufficientBalance:
            return "Das DeepSeek-Guthaben ist aufgebraucht. Bitte lade es auf oder nutze den lokalen Vorrat."
        case .rateLimited:
            return "DeepSeek ist gerade ausgelastet. Kritz versucht es später noch einmal."
        case .server(let status):
            return "DeepSeek hat mit Fehler \(status) geantwortet. Kritz versucht es später noch einmal."
        case .network(let detail):
            return "Keine Verbindung zu DeepSeek: \(detail)"
        case .invalidResponse:
            return "Die Antwort von DeepSeek war unvollständig."
        case .emptyBatch:
            return "DeepSeek hat keine verwendbaren Versüßer geliefert."
        case .budget(let detail):
            return detail
        case .decoding:
            return "Die Antwort von DeepSeek konnte nicht gelesen werden."
        }
    }
}

// MARK: - Nutzungsdaten

struct DeepSeekUsage: Equatable, Sendable {
    var promptTokens: Int
    var completionTokens: Int
    var cacheHitTokens: Int

    var totalTokens: Int { promptTokens + completionTokens }
}

struct DeepSeekDelightBatch {
    var items: [DelightItem]
    var usage: DeepSeekUsage
    var model: String
}

// MARK: - Service

/// Der einzige Ort, an dem mit DeepSeek gesprochen wird.
///
/// **Der Token liegt im macOS-Schlüsselbund**, nicht in
/// `app_settings.json`. Ein API-Schlüssel in einer Klartextdatei wäre
/// genau die Sorte Bequemlichkeit, die man irgendwann bereut – und die
/// Schlüsselbund-Lösung ist bereits im Projekt etabliert (siehe
/// `EpidemicSoundMetadataService`).
///
/// **Warum `deepseek-chat` und nicht `deepseek-reasoner`?** Der
/// Reasoner kostet deutlich mehr Ausgabe-Token und denkt lange über
/// Aufgaben nach, für die ein guter Prompt genügt. Für 5 Cent im Monat
/// ist das der falsche Hebel.
@MainActor
final class DeepSeekDelightService {
    static let shared = DeepSeekDelightService()

    private let session: URLSession
    private let chatEndpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    private let balanceEndpoint = URL(string: "https://api.deepseek.com/user/balance")!
    private let model = "deepseek-chat"

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)

        // Schon beim Start im Hintergrund lesen, damit die Einstellungen
        // den Token-Status sofort anzeigen können. Der Main-Thread wartet
        // dabei auf NICHTS.
        Task { [weak self] in
            _ = await self?.loadApiKey()
        }
    }

    // MARK: Token

    private static let keychainAccount = "Laise-Moat.Cartaux-Project-Manager.deepseek-delight"

    /// ⚠️ Der Schlüsselbund darf NIE synchron auf dem Main-Thread gelesen
    /// werden. `SecItemCopyMatching` kann bei einem gesperrten oder
    /// nachfragenden Schlüsselbund minutenlang blockieren – und würde dann
    /// das ganze Fenster einfrieren, bevor es überhaupt sichtbar wird.
    /// Deshalb wird der Key einmalig in einem Background-Task gelesen und
    /// hier zwischengespeichert.
    private var cachedKey: String?
    private var hasLoadedKey = false
    private var keyLoadTask: Task<String?, Never>?

    var hasKey: Bool { cachedKey?.isEmpty == false }

    /// Die letzten vier Zeichen für die Anzeige „Token …abcd“. Der
    /// vollständige Schlüssel wird nach dem Speichern nie wieder in der
    /// Oberfläche angezeigt.
    var keyHint: String? {
        guard let key = cachedKey, key.count >= 8 else { return nil }
        return "…" + String(key.suffix(4))
    }

    /// Liest den Token einmalig im Hintergrund. Mehrfache Aufrufe teilen
    /// sich denselben Task.
    func loadApiKey() async -> String? {
        if hasLoadedKey { return cachedKey }
        if let keyLoadTask { return await keyLoadTask.value }

        let account = Self.keychainAccount
        let task = Task.detached(priority: .utility) {
            KeychainStore.read(account: account)
        }
        keyLoadTask = task
        let key = await task.value
        cachedKey = key
        hasLoadedKey = true
        keyLoadTask = nil
        return key
    }

    func save(apiKey raw: String?) {
        let cleaned = Self.normalizedKey(raw)
        cachedKey = cleaned
        hasLoadedKey = true

        let account = Self.keychainAccount
        Task.detached(priority: .utility) {
            if let cleaned, !cleaned.isEmpty {
                KeychainStore.save(account: account, value: cleaned)
            } else {
                KeychainStore.delete(account: account)
            }
        }
    }

    static func normalizedKey(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if value.lowercased().hasPrefix("bearer ") {
            value = String(value.dropFirst("bearer ".count))
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'„“” "))
        return value.isEmpty ? nil : value
    }

    // MARK: Erzeugen

    func generate(prompt: DelightPrompt, maxOutputTokens: Int) async throws -> DeepSeekDelightBatch {
        guard let apiKey = await loadApiKey(), !apiKey.isEmpty else {
            throw DeepSeekDelightError.missingKey
        }
        guard maxOutputTokens >= 200 else {
            throw DeepSeekDelightError.budget("Das Monatsbudget reicht nicht mehr für eine neue Portion. Kritz nutzt jetzt den lokalen Vorrat.")
        }

        let body = ChatRequest(
            model: model,
            messages: prompt.messages,
            temperature: 1.15,
            maxTokens: maxOutputTokens,
            responseFormat: ResponseFormat(type: "json_object"),
            stream: false)

        var request = URLRequest(url: chatEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.networkError(from: error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DeepSeekDelightError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let message = Self.errorMessage(from: data)
            throw Self.httpError(status: http.statusCode, message: message)
        }

        let decoded: ChatResponse
        do {
            decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        } catch {
            throw DeepSeekDelightError.decoding
        }

        guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
            throw DeepSeekDelightError.invalidResponse
        }

        let usage = DeepSeekUsage(
            promptTokens: decoded.usage?.promptTokens ?? prompt.estimatedInputTokens,
            completionTokens: decoded.usage?.completionTokens
                ?? DelightPromptBuilder.estimatedTokens(for: content),
            cacheHitTokens: decoded.usage?.promptCacheHitTokens ?? 0)

        let items = DelightResponseParser.parse(content: content, source: .ai)
        guard !items.isEmpty else { throw DeepSeekDelightError.emptyBatch }

        return DeepSeekDelightBatch(items: items, usage: usage, model: decoded.model ?? model)
    }

    // MARK: Verbindung testen

    /// Fragt den kostenlosen Guthaben-Endpunkt ab. Damit lässt sich ein
    /// Token prüfen, ohne auch nur einen Cent zu verbrauchen – genau das
    /// braucht der „Testen“-Knopf in den Einstellungen.
    func testConnection() async throws -> String {
        guard let apiKey = await loadApiKey(), !apiKey.isEmpty else {
            throw DeepSeekDelightError.missingKey
        }

        var request = URLRequest(url: balanceEndpoint)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.networkError(from: error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DeepSeekDelightError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw Self.httpError(status: http.statusCode, message: Self.errorMessage(from: data))
        }

        let balance = try? JSONDecoder().decode(BalanceResponse.self, from: data)
        if let info = balance?.balanceInfos?.first {
            let amount = info.totalBalance ?? info.toppedUpBalance ?? "?"
            let currency = info.currency ?? "USD"
            return "Verbindung erfolgreich · DeepSeek-Guthaben: \(amount) \(currency)"
        }
        return "Verbindung erfolgreich."
    }

    // MARK: Fehlerabbildung

    private static func networkError(from error: Error) -> DeepSeekDelightError {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return .network("Der Mac ist gerade nicht online.")
            case .timedOut:
                return .network("Die Anfrage hat zu lange gedauert.")
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return .network("api.deepseek.com ist nicht erreichbar.")
            default:
                return .network(urlError.localizedDescription)
            }
        }
        return .network(error.localizedDescription)
    }

    private static func httpError(status: Int, message: String?) -> DeepSeekDelightError {
        switch status {
        case 401, 403: return .invalidKey
        case 402: return .insufficientBalance
        case 429: return .rateLimited
        case 500...599: return .server(status)
        default:
            if let message, !message.isEmpty {
                return .network("HTTP \(status): \(message)")
            }
            return .server(status)
        }
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(ErrorResponse.self, from: data) else { return nil }
        return decoded.error?.message
    }

    // MARK: - Wire Types

    private struct ResponseFormat: Encodable {
        let type: String
    }

    private struct ChatRequest: Encodable {
        let model: String
        let messages: [DeepSeekMessage]
        let temperature: Double
        let maxTokens: Int
        let responseFormat: ResponseFormat
        let stream: Bool

        enum CodingKeys: String, CodingKey {
            case model
            case messages
            case temperature
            case maxTokens = "max_tokens"
            case responseFormat = "response_format"
            case stream
        }
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            let message: Message
        }

        struct Message: Decodable {
            let content: String?
        }

        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            let promptCacheHitTokens: Int?

            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
                case promptCacheHitTokens = "prompt_cache_hit_tokens"
            }
        }

        let model: String?
        let choices: [Choice]
        let usage: Usage?
    }

    private struct ErrorResponse: Decodable {
        struct APIError: Decodable {
            let message: String?
        }

        let error: APIError?
    }

    private struct BalanceResponse: Decodable {
        struct BalanceInfo: Decodable {
            let currency: String?
            let totalBalance: String?
            let toppedUpBalance: String?

            enum CodingKeys: String, CodingKey {
                case currency
                case totalBalance = "total_balance"
                case toppedUpBalance = "topped_up_balance"
            }
        }

        let isAvailable: Bool?
        let balanceInfos: [BalanceInfo]?

        enum CodingKeys: String, CodingKey {
            case isAvailable = "is_available"
            case balanceInfos = "balance_infos"
        }
    }
}

// MARK: - Keychain

/// Kleiner Wrapper um die Keychain-Services-API. Bewusst nur
/// speichern/lesen/löschen eines einzelnen Strings – mehr braucht dieser
/// eine Token nicht. Die Fehler werden still ignoriert; wenn der
/// Schlüsselbund einmal nicht mitspielt, meldet sich die Einstellungsseite
/// beim Testen ohnehin mit „kein Token hinterlegt“.
private enum KeychainStore {
    nonisolated static func save(account: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    nonisolated static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
