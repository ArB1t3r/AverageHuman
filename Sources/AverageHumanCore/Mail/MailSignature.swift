import Foundation

/// Snapshotted into a draft, outside the AI-editable body.
public struct MailSignature: Codable, Hashable, Sendable {
    public var text: String
    public var html: String?
    public var includesClosing: Bool
    public init(text: String, html: String? = nil, includesClosing: Bool = false) {
        self.text = text; self.html = html; self.includesClosing = includesClosing
    }
    public func cleanGeneratedBody(_ body: String, senderName: String) -> String {
        var clean = bodyWithoutDuplicate(body)
        // Exact full lines only; never remove a name appearing in the message's prose.
        clean = Self.removingExactSuffix(senderName, from: clean)
        if includesClosing, let first = text.components(separatedBy: .newlines).first {
            clean = Self.removingExactSuffix(first, from: clean)
        }
        return clean
    }
    public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (html ?? "").isEmpty }
    public static func removingExactSuffix(_ signature: String, from body: String) -> String {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let signature = signature.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !signature.isEmpty else { return body }
        if body == signature { return "" }
        guard body.hasSuffix("\n" + signature) else { return body }
        return String(body.dropLast(signature.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public func bodyWithoutDuplicate(_ body: String) -> String {
        Self.removingExactSuffix(text, from: body)
    }
}

public struct SignaturePreferences: Codable, Sendable {
    public var signature: MailSignature
    public var newMessages = true
    public var repliesAndForwards = true
    public init(signature: MailSignature) { self.signature = signature }
    public static func load(account: String, name: String, defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: key(account)),
           let value = try? JSONDecoder().decode(Self.self, from: data) { return value }
        return Self(signature: MailSignature(text: name))
    }
    public func save(account: String, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(account)) }
    }
    private static func key(_ account: String) -> String { "writing.signature.v1." + account.lowercased() }
    public func applying(to original: Draft) -> Draft {
        var draft = original
        draft.signature = nil
        let isReply = draft.inReplyTo != nil || !draft.quoted.isEmpty || draft.subject.lowercased().hasPrefix("fwd:")
        guard !signature.isEmpty, isReply ? repliesAndForwards : newMessages else { return draft }
        // Unknown imported drafts may already contain a different signature. Never append blindly.
        if draft.gmailDraftMessageId != nil {
            let stripped = signature.bodyWithoutDuplicate(draft.body)
            guard stripped != draft.body.trimmingCharacters(in: .whitespacesAndNewlines) else { return draft }
            draft.body = stripped
        } else {
            draft.body = signature.bodyWithoutDuplicate(draft.body)
        }
        draft.signature = signature
        return draft
    }
}

public struct GmailSendAs: Decodable, Sendable {
    public var sendAsEmail: String
    public var displayName: String?
    public var signature: String?
}
