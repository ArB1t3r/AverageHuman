import Foundation

public struct ContactPaneSnapshot: Sendable {
    public let contact: EmailAddress
    public let threads: [ThreadSummary]
}

extension MailRepository {
    /// Header-only lookup; opening a contact must never fetch or render message bodies.
    public func contactPane(account: String, threadId: String, contact: EmailAddress? = nil) throws -> ContactPaneSnapshot? {
        let person: EmailAddress
        if let contact { person = contact }
        else {
            guard let row = try reader.query("SELECT from_name, from_email, to_addr FROM messages WHERE account = ? AND thread_id = ? ORDER BY date DESC LIMIT 1", [account, threadId]).first else { return nil }
            if row.string("from_email").caseInsensitiveCompare(account) == .orderedSame {
                guard let recipient = Addresses.parseList(row.string("to_addr")).first(where: { $0.email.caseInsensitiveCompare(account) != .orderedSame }) else { return nil }
                person = recipient
            } else { person = EmailAddress(name: row.string("from_name"), email: row.string("from_email")) }
        }
        guard !person.email.isEmpty else { return nil }
        let email = person.email.lowercased()
        var keys: [String] = [], seen = Set<String>()
        var beforeDate = Double.greatestFiniteMagnitude, beforeID = ""
        // Candidate filtering is cheap; parse addresses before accepting a match so ann@x never matches joann@x.
        // Page headers only and stop after four distinct conversations, including archived mail.
        while keys.count < 4 {
            try Task.checkCancellation()
            let rows = try reader.query("""
                SELECT id, date, thread_id, from_email, to_addr, cc FROM messages
                WHERE account = ? AND labels NOT LIKE '%,TRASH,%' AND labels NOT LIKE '%,SPAM,%'
                  AND labels NOT LIKE '%,DRAFT,%'
                  AND (lower(from_email) = ? OR instr(lower(to_addr), ?) > 0 OR instr(lower(cc), ?) > 0)
                AND (date < ? OR (date = ? AND id < ?))
                ORDER BY date DESC, id DESC LIMIT 64
                """, [account, email, email, email, beforeDate, beforeDate, beforeID])
            for row in rows {
                let sender = row.string("from_email").lowercased()
                let recipients = Addresses.parseList(row.string("to_addr")) + Addresses.parseList(row.string("cc"))
                guard sender == email || recipients.contains(where: { $0.email.lowercased() == email }) else { continue }
                let id = row.string("thread_id")
                if seen.insert(id).inserted { keys.append(id) }
                if keys.count == 4 { break }
            }
            if rows.count < 64 { break }
            if let last = rows.last { beforeDate = last.double("date"); beforeID = last.string("id") }
        }
        return ContactPaneSnapshot(contact: person, threads: keys.compactMap { thread(account: account, threadId: $0) })
    }
}
