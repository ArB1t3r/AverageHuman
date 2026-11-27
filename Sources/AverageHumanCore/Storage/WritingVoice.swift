import Foundation

/// Bounded, account-scoped style references. No recipient headers or attachments leave this API.
public struct WritingVoiceSample: Sendable, Equatable {
    public let threadId: String
    public let text: String
    public init(threadId: String, text: String) { self.threadId = threadId; self.text = text }
}

public enum WritingVoice {
    /// Avoid teaching the model somebody else's quoted prose or a forwarded message.
    public static func ownText(_ text: String, limit: Int = 1200) -> String {
        let lines = String(text.prefix(12000)).components(separatedBy: .newlines)
        var own: [String] = []
        for (index, line) in lines.enumerated() {
            let clean = line.trimmingCharacters(in: .whitespaces)
            let lower = clean.lowercased()
            if clean.hasPrefix(">") || clean == "--" || lower.hasPrefix("sent from my ") ||
                lower.contains("original message") || lower.contains("forwarded message") ||
                lower.contains("原始邮件") || lower.contains("转发邮件") ||
                (lower.hasPrefix("on ") && (lower.contains("wrote:") || lines.dropFirst(index + 1).prefix(2).contains(where: { $0.lowercased().contains("wrote:") }))) ||
                ((clean.hasPrefix("在 ") || clean.hasPrefix("于 ")) && clean.contains("写道")) { break }
            if lower.hasPrefix("from:") && lines.dropFirst(index + 1).prefix(4).contains(where: { $0.lowercased().hasPrefix("sent:") || $0.lowercased().hasPrefix("date:") }) { break }
            own.append(line)
        }
        return String(own.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}

extension MailRepository {
    /// Reads at most ten cached bodies, on demand. SENT also covers account send-as aliases.
    public func writingVoiceSamples(account: String, excludingThread: String? = nil) throws -> [WritingVoiceSample] {
        let rows = try reader.query("""
            WITH ranked AS (
                SELECT m.id, m.thread_id, m.date,
                    ROW_NUMBER() OVER (PARTITION BY m.thread_id ORDER BY m.date DESC, m.id DESC) AS position
                FROM messages m
                WHERE m.account=? AND m.labels LIKE '%,SENT,%'
                  AND m.labels NOT LIKE '%,TRASH,%' AND m.labels NOT LIKE '%,SPAM,%' AND m.labels NOT LIKE '%,DRAFT,%'
                  AND (? IS NULL OR m.thread_id != ?)
                  AND EXISTS (SELECT 1 FROM message_bodies b WHERE b.account=m.account AND b.id=m.id AND length(trim(b.body_text))>0)
            )
            SELECT r.thread_id, substr(b.body_text,1,12000) AS body_text
            FROM (SELECT * FROM ranked WHERE position=1 ORDER BY date DESC,id DESC LIMIT 10) r
            JOIN message_bodies b ON b.account=? AND b.id=r.id
            ORDER BY r.date DESC,r.id DESC
            """, [account, excludingThread, excludingThread, account])
        try Task.checkCancellation()
        return rows.compactMap { row in
            let text = WritingVoice.ownText(row.string("body_text"))
            return text.isEmpty ? nil : WritingVoiceSample(threadId: row.string("thread_id"), text: text)
        }
    }

    public func writingConversationContext(account: String, threadId: String) throws -> String {
        let rows = try reader.query("""
            SELECT m.from_name,m.from_email,substr(b.body_text,1,3000) AS body_text FROM messages m
            JOIN message_bodies b ON b.account=m.account AND b.id=m.id
            WHERE m.account=? AND m.thread_id=? AND m.labels NOT LIKE '%,TRASH,%' AND m.labels NOT LIKE '%,SPAM,%' AND m.labels NOT LIKE '%,DRAFT,%'
            ORDER BY m.date DESC,m.id DESC LIMIT 6
            """, [account, threadId])
        return String(rows.reversed().map { row in
            "From: \(row.string("from_name")) <\(row.string("from_email"))>\n\(WritingVoice.ownText(row.string("body_text"), limit: 2500))"
        }.joined(separator: "\n\n---\n\n").prefix(16000))
    }
}
