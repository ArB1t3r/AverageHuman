import Foundation

/// Only idempotent label mutations belong here. Sending is deliberately never retried by this queue.
public struct PendingMailChange: Sendable {
    public let id: Int
    public let account: String
    public let threadId: String
    public let add: [String]
    public let remove: [String]
}

extension MailRepository {
    public func prepareOperations() throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS pending_mail_changes (
            id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT NOT NULL, thread_id TEXT NOT NULL,
            add_labels TEXT NOT NULL, remove_labels TEXT NOT NULL
        )
        """)
    }

    /// Intent and optimistic labels commit together, before a network request can start.
    public func queueLabels(account: String, threadId: String, add: Set<String>, remove: Set<String>) throws {
        try prepareOperations()
        try db.transaction {
            _ = try modifyThread(account: account, threadId: threadId, add: add, remove: remove)
            try db.execute("INSERT INTO pending_mail_changes(account, thread_id, add_labels, remove_labels) VALUES (?, ?, ?, ?)",
                           [account, threadId, add.sorted().joined(separator: ","), remove.sorted().joined(separator: ",")])
        }
    }

    public func pendingChanges() throws -> [PendingMailChange] {
        try prepareOperations()
        return try db.query("SELECT * FROM pending_mail_changes ORDER BY id").map {
            PendingMailChange(id: $0.int("id"), account: $0.string("account"), threadId: $0.string("thread_id"),
                              add: $0.string("add_labels").split(separator: ",").map(String.init),
                              remove: $0.string("remove_labels").split(separator: ",").map(String.init))
        }
    }

    public func acknowledgeChange(_ id: Int) throws {
        try db.execute("DELETE FROM pending_mail_changes WHERE id = ?", [id])
    }

    /// Preserve locally committed intent when a background download finishes with older provider state.
    public func reapplyPendingChanges() throws {
        for change in try pendingChanges() {
            _ = try modifyThread(account: change.account, threadId: change.threadId, add: Set(change.add), remove: Set(change.remove))
        }
    }

    public func snooze(account: String, threadId: String, until: Date, ifNoReply: Bool, now: Date = Date()) throws {
        guard until > now else { throw DatabaseError(message: "Choose a time in the future.") }
        try db.transaction {
            try setReminder(Reminder(account: account, threadId: threadId, kind: ifNoReply ? .snoozeIfNoReply : .snooze,
                                     due: until, since: ifNoReply ? now : nil))
            try queueLabels(account: account, threadId: threadId, add: [], remove: [SystemLabel.inbox])
        }
    }

    public func snoozeSomeday(account: String, threadId: String, ifNoReply: Bool, now: Date = Date()) throws {
        try db.transaction {
            // Legacy schema requires a numeric due value. Kind, not this sentinel, controls scheduling.
            try setReminder(Reminder(account: account, threadId: threadId, kind: ifNoReply ? .somedayIfNoReply : .someday,
                                     due: .distantFuture, since: ifNoReply ? now : nil))
            try queueLabels(account: account, threadId: threadId, add: [], remove: [SystemLabel.inbox])
        }
    }

    public func unsnooze(account: String, threadId: String) throws {
        try db.transaction {
            _ = try removeReminder(account: account, threadId: threadId)
            try queueLabels(account: account, threadId: threadId, add: [SystemLabel.inbox], remove: [])
        }
    }

    public func wakeSnooze(_ reminder: Reminder, at now: Date) throws {
        guard !reminder.isSomeday else { return }
        // Scheduled tasks must have a visible destination, even if Important was disabled.
        var definitions = tags()
        if let index = definitions.firstIndex(where: { $0.name == "Important" }) {
            if !definitions[index].isSplit {
                definitions[index].isSplit = true
                try saveTags(definitions)
            }
        } else {
            definitions.insert(.important, at: 0)
            try saveTags(definitions)
        }
        try db.transaction {
            try queueLabels(account: reminder.account, threadId: reminder.threadId, add: [SystemLabel.inbox, SystemLabel.unread], remove: [])
            try markReminderWoken(account: reminder.account, threadId: reminder.threadId, at: now)
        }
    }
}
