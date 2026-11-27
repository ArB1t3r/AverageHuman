import Foundation

/// An image fetch is an open signal, never proof that a person read the message.
public struct OpenSignal: Codable, Identifiable, Sendable {
    public var id: String
    public var subject: String
    public var createdAt: Double
    public var firstOpenAt: Double?
    public var lastOpenAt: Double?
    public var fetchCount: Int
    public init(id: String, subject: String, createdAt: Double, firstOpenAt: Double? = nil, lastOpenAt: Double? = nil, fetchCount: Int = 0) {
        self.id = id; self.subject = subject; self.createdAt = createdAt
        self.firstOpenAt = firstOpenAt; self.lastOpenAt = lastOpenAt; self.fetchCount = fetchCount
    }
}

public struct TrackingRegistration: Codable, Sendable {
    public var id: String
    public var pixelURL: String
}

public struct OpenTrackingClient: Sendable {
    public let endpoint: String
    public let key: String
    public init(endpoint: String, key: String) { self.endpoint = endpoint; self.key = key }
    private func request(_ path: String, method: String = "GET", body: [String: String]? = nil) throws -> URLRequest {
        guard let base = URL(string: endpoint), let host = base.host, base.user == nil, base.password == nil,
              base.scheme == "https" || (base.scheme == "http" && ["127.0.0.1", "localhost", "::1"].contains(host)), !key.isEmpty else {
            throw WritingError.message("Configure the tracking service URL and access key in Settings → Opens.")
        }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method; request.timeoutInterval = 15
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }
    public func register(id: String, subject: String) async throws -> TrackingRegistration {
        let (data, response) = try await URLSession.shared.data(for: request("messages", method: "POST", body: ["id": id, "subject": subject]))
        try check(response)
        let result = try JSONDecoder().decode(TrackingRegistration.self, from: data)
        guard let pixel = URL(string: result.pixelURL), pixel.scheme == "https", pixel.host != nil, pixel.user == nil else {
            throw WritingError.message("The tracking service must return a public HTTPS pixel URL.")
        }
        return result
    }
    public func signal(id: String) async throws -> OpenSignal? {
        guard UUID(uuidString: id) != nil else { return nil }
        let (data, response) = try await URLSession.shared.data(for: request("messages/" + id))
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        try check(response)
        return try JSONDecoder().decode(OpenSignal.self, from: data)
    }
    public func recent() async throws -> [OpenSignal] {
        let (data, response) = try await URLSession.shared.data(for: request("messages"))
        try check(response)
        return try JSONDecoder().decode([OpenSignal].self, from: data)
    }
    private func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw WritingError.message("The tracking service is unavailable or the access key is incorrect.")
        }
    }
}

/// A stable RFC Message-ID binds a signal to exactly one message, never a subject or thread's latest reply.
public enum TrackingIdentity {
    public static func messageID(_ id: UUID) -> String { "<" + id.uuidString + "@mail.averagehuman.app>" }
    public static func id(from header: String) -> String? {
        let suffix = "@mail.averagehuman.app>"
        guard header.hasPrefix("<"), header.hasSuffix(suffix),
              let id = UUID(uuidString: String(header.dropFirst().dropLast(suffix.count))) else { return nil }
        return id.uuidString
    }
}

extension MailRepository {
    public func recordTrackedMessage(id: String, account: String) throws {
        try db.execute("CREATE TABLE IF NOT EXISTS tracked_messages (id TEXT PRIMARY KEY, account TEXT NOT NULL)")
        try db.execute("INSERT OR REPLACE INTO tracked_messages(id, account) VALUES (?, ?)", [id, account])
    }
    public func trackedMessageAccounts() -> [String: String] {
        guard let rows = try? db.query("SELECT id, account FROM tracked_messages") else { return [:] }
        return Dictionary(rows.map { ($0.string("id"), $0.string("account")) }, uniquingKeysWith: { _, new in new })
    }
    public func trackedThread(id: String, account: String) -> ThreadSummary? {
        guard let uuid = UUID(uuidString: id),
              let row = try? db.query("SELECT thread_id FROM messages WHERE account = ? AND message_id = ? LIMIT 1", [account, TrackingIdentity.messageID(uuid)]).first else { return nil }
        return thread(account: account, threadId: row.string("thread_id"))
    }
}
