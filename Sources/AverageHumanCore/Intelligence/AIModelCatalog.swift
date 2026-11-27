import CryptoKit
import Foundation

public struct AIModelOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public init(id: String, label: String) { self.id = id; self.label = label }
}
public struct AIModelListing: Sendable {
    public let models: [AIModelOption]
    public let source: String
    public let note: String?
}

/// Only bounded model metadata is cached, never emails. Keys are hashed for account cache isolation.
public actor AIModelCatalog {
    public static let shared = AIModelCatalog()
    private var cache: [String: (Date, AIModelListing)] = [:]
    private let transport: HTTPTransport
    public init(transport: HTTPTransport = URLSession.shared) { self.transport = transport }

    public func list(provider: AIProvider, key: String, force: Bool = false) async throws -> AIModelListing {
        let key = AIProvider.cleanKey(key)
        let cacheID = provider.rawValue + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        if !force, let (date, listing) = cache[cacheID], Date().timeIntervalSince(date) < 3600 { return listing }
        var accountError: String?
        if !key.isEmpty || provider == .openrouter {
            do {
                let path = provider == .anthropic ? "/models?limit=100" : provider == .gemini ? "/models?pageSize=200" : "/models"
                let json = try await fetch(try provider.request(path: path, key: key))
                let models = Self.accountModels(json, provider: provider)
                guard !models.isEmpty else { throw WritingError.message("No matching text models returned") }
                let listing = AIModelListing(models: models, source: provider == .openrouter ? "OpenRouter catalog" : "Provider account catalog", note: nil)
                save(listing, key: cacheID); return listing
            } catch {
                try Task.checkCancellation()
                accountError = "Account model listing unavailable: \(error.localizedDescription)"
            }
        }
        do {
            let publicKey = "public." + provider.rawValue
            if !force, let (date, cached) = cache[publicKey], Date().timeIntervalSince(date) < 3600 {
                return AIModelListing(models: cached.models, source: cached.source, note: accountError ?? "Public catalog; availability depends on your account.")
            }
            var request = URLRequest(url: URL(string: "https://models.dev/api.json")!)
            request.timeoutInterval = 20
            // This public request never includes a provider key or email content.
            let json = try await fetch(request)
            var chosen: AIModelListing?
            for candidate in AIProvider.allCases {
                let models = Self.publicModels(json, provider: candidate)
                if !models.isEmpty {
                    let listing = AIModelListing(models: models, source: "models.dev", note: "Public catalog; availability depends on your account.")
                    save(listing, key: "public." + candidate.rawValue)
                    if candidate == provider { chosen = listing }
                }
            }
            guard let chosen else { throw WritingError.message("Public catalog has no matching models") }
            let listing = AIModelListing(models: chosen.models, source: chosen.source, note: accountError ?? chosen.note)
            save(listing, key: cacheID); return listing
        } catch {
            try Task.checkCancellation()
            return AIModelListing(models: provider.fallback.map { AIModelOption(id: $0, label: $0) }, source: "Built-in fallback", note: accountError ?? "Live catalog unavailable. You can enter a model ID manually.")
        }
    }
    private func save(_ listing: AIModelListing, key: String) {
        if cache.count >= 20 { cache.removeAll(keepingCapacity: true) }
        cache[key] = (Date(), listing)
    }
    private func fetch(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else { throw WritingError.message("HTTP \(response.statusCode)") }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
    public static func accountModels(_ json: [String: Any], provider: AIProvider) -> [AIModelOption] {
        var rows = json[provider == .gemini ? "models" : "data"] as? [[String: Any]] ?? []
        if provider != .gemini {
            rows.sort { timestamp($0) > timestamp($1) }
        }
        return bounded(rows.compactMap { row in
            let raw = row[provider == .gemini ? "name" : "id"] as? String ?? ""
            let id = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            guard provider.accepts(id) else { return nil }
            if provider == .gemini, !(row["supportedGenerationMethods"] as? [String] ?? []).contains("generateContent") { return nil }
            return AIModelOption(id: id, label: row["display_name"] as? String ?? row["displayName"] as? String ?? row["name"] as? String ?? id)
        }, provider: provider)
    }
    public static func publicModels(_ json: [String: Any], provider: AIProvider) -> [AIModelOption] {
        let key = provider == .gemini ? "google" : provider.rawValue
        let entry = json[key] as? [String: Any] ?? [:]
        let rows = Array((entry["models"] as? [String: [String: Any]] ?? [:]).values)
        return bounded(rows.sorted { timestamp($0) > timestamp($1) }.compactMap { row in
            guard let id = row["id"] as? String, provider.accepts(id), let modalities = row["modalities"] as? [String: Any],
                  (modalities["input"] as? [String] ?? []).contains("text"),
                  let output = modalities["output"] as? [String], !output.isEmpty, output.allSatisfy({ $0 == "text" }) else { return nil }
            return AIModelOption(id: id, label: row["name"] as? String ?? id)
        }, provider: provider)
    }
    private static func bounded(_ models: [AIModelOption], provider: AIProvider) -> [AIModelOption] {
        var seen = Set<String>()
        return Array(models.filter { seen.insert($0.id).inserted }.prefix(provider == .openrouter ? 20 : provider == .gemini ? 15 : 12))
    }
    private static func timestamp(_ row: [String: Any]) -> Double {
        if let created = row["created"] as? Double { return created }
        let raw = row["created_at"] as? String ?? row["release_date"] as? String ?? row["last_updated"] as? String ?? ""
        let date = raw.count == 10 ? raw + "T00:00:00Z" : raw
        return ISO8601DateFormatter().date(from: date)?.timeIntervalSince1970 ?? 0
    }
}
