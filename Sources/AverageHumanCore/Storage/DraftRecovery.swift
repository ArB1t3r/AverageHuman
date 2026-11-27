import Foundation

/// Saved in the encrypted mail database before an editor is closed for a network operation.
/// Recovery never automatically sends a message: interrupted sends may already have reached Gmail.
public struct RecoverableDraft: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID { draft.id }
    public var draft: Draft
    public var reason: String
    public var savedAt: Date
    public init(draft: Draft, reason: String, savedAt: Date = Date()) {
        self.draft = draft; self.reason = reason; self.savedAt = savedAt
    }
}

extension MailRepository {
    public func saveRecoveryDraft(_ value: RecoverableDraft) throws {
        let payload = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        try db.execute("INSERT INTO recovery_drafts(id, account, payload) VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET account=excluded.account, payload=excluded.payload",
                       [value.id.uuidString, value.draft.from, payload])
    }
    public func recoveryDrafts() throws -> [RecoverableDraft] {
        try reader.query("SELECT payload FROM recovery_drafts").map {
            try JSONDecoder().decode(RecoverableDraft.self, from: Data($0.string("payload").utf8))
        }.sorted { $0.savedAt > $1.savedAt }
    }
    public func removeRecoveryDraft(_ id: UUID) throws {
        try db.execute("DELETE FROM recovery_drafts WHERE id = ?", [id.uuidString])
    }
}
