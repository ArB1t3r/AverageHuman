import Foundation

public struct ThreadCursor: Equatable, Sendable {
    public let date: Double
    public let account: String
    public let threadId: String
}
public struct ThreadPage: Sendable {
    public var threads: [ThreadSummary]
    public var next: ThreadCursor?
}
public struct MailListSnapshot: Sendable {
    public var page: ThreadPage
    public var unreadCounts: [String: Int]
    public var splitCounts: SplitCounts
    public var unreadSplitCounts: SplitCounts
    public var hasMail: Bool
    public var messages: [MailMessage]?
}
public struct ThreadState: Sendable, Equatable {
    public var inInbox: Bool
    public var unread: Bool
}

extension MailRepository {
    public func page(_ query: ThreadQuery) -> ThreadPage {
        (try? reader.readSnapshot {
            let items = threads(query)
            var cursor: ThreadCursor?
            if items.count == query.limit, let last = items.last {
                var date = last.date.timeIntervalSince1970
                if query.search == nil {
                    if query.mailbox == .reminders { date = last.reminder?.due.timeIntervalSince1970 ?? date }
                    else if query.mailbox != .drafts {
                        date = try reader.query("SELECT latest_date FROM threads WHERE account=? AND thread_id=?", [last.account, last.threadId]).first?.double("latest_date") ?? date
                    }
                }
                cursor = ThreadCursor(date: date, account: last.account, threadId: last.threadId)
            }
            return ThreadPage(threads: items, next: cursor)
        }) ?? ThreadPage(threads: [], next: nil)
    }

    public func listSnapshot(_ query: ThreadQuery, open: ThreadKey?) throws -> MailListSnapshot {
        // The reader serializes the transaction; each refresh sees one committed mailbox version.
        try reader.readSnapshot {
            MailListSnapshot(page: page(query), unreadCounts: unreadInboxCounts(),
                splitCounts: splitCounts(account: query.account), unreadSplitCounts: splitCounts(account: query.account, unreadOnly: true),
                hasMail: hasMessages(), messages: open.map { threadMessages(account: $0.account, threadId: $0.threadId) })
        }
    }

    /// Exact label semantics of threadMessages, without joining or decoding body/attachment data.
    public func threadState(account: String, threadId: String) -> ThreadState {
        let row = try? reader.query("""
            SELECT MAX(labels LIKE '%,INBOX,%') AS inbox, MAX(labels LIKE '%,UNREAD,%') AS unread
            FROM messages WHERE account=? AND thread_id=? AND labels NOT LIKE '%,DRAFT,%'
            """, [account, threadId]).first
        return ThreadState(inInbox: row?.int("inbox") == 1, unread: row?.int("unread") == 1)
    }

    /// Check byte and count limits without transferring large bodies out of SQLite.
    public func warmReaderMessages(account: String, threadId: String) -> [MailMessage] {
        (try? reader.readSnapshot {
            let row = try reader.query("""
                SELECT COUNT(*) AS n, COALESCE(SUM(COALESCE(length(CAST(b.body_html AS BLOB)), 0) + COALESCE(length(CAST(b.body_text AS BLOB)), 0)), 0) AS bytes
                FROM messages m LEFT JOIN message_bodies b ON b.account=m.account AND b.id=m.id
                WHERE m.account=? AND m.thread_id=? AND m.labels NOT LIKE '%,DRAFT,%'
                """, [account, threadId]).first
            guard let row, row.int("n") <= 100, row.int("bytes") <= 2 * 1024 * 1024 else { return [] }
            return threadMessages(account: account, threadId: threadId)
        }) ?? []
    }
}
