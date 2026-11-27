import Foundation
import CryptoKit

/// Field-level last-writer merge. Conditional cloud writes preserve concurrent edits.
/// A nil value is a deletion tombstone.
public struct ConfigurationDocument: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var value: Data?
        public var clock: Int64
        public var writer: String
        public init(value: Data?, clock: Int64, writer: String) {
            self.value = value; self.clock = clock; self.writer = writer
        }
    }
    public var version = 1
    public var fields: [String: Entry] = [:]
    public init() {}
    public mutating func merge(_ other: Self) throws {
        guard other.version == 1 else { throw WritingError.message("配置版本较新，请先更新 AverageHuman。") }
        for (key, value) in other.fields {
            if let old = fields[key], old.clock > value.clock || (old.clock == value.clock && old.writer >= value.writer) { continue }
            fields[key] = value
        }
    }
    public func encrypted(key: Data, account: String) throws -> Data {
        guard key.count == 32 else { throw WritingError.message("配对码无效。") }
        return try AES.GCM.seal(JSONEncoder().encode(self), using: SymmetricKey(data: key),
                                authenticating: Data(account.lowercased().utf8)).combined!
    }
    public static func decrypt(_ data: Data, key: Data, account: String) throws -> Self {
        guard key.count == 32 else { throw WritingError.message("配对码无效。") }
        do {
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: key),
                                         authenticating: Data(account.lowercased().utf8))
            let document = try JSONDecoder().decode(Self.self, from: plain)
            guard document.version == 1 else { throw WritingError.message("请更新应用以读取此配置。") }
            return document
        } catch { throw WritingError.message("无法解密账号配置，请使用原设备的配对码。云端内容没有被修改。") }
    }
}

/// This allowlist deliberately excludes OAuth tokens, database keys, device paths,
/// window geometry and notification permissions.
public enum ConfigurationSnapshot {
    struct Assignment: Codable { var tag: String; var source: String }
    public static let secretKeys = ["writing.apiKey"] + AIProvider.allCases.map(\.keyName)
    public static let preferenceKeys = ["ui.splitOrder", "ui.appearance", "ui.unreadOnly", LinkTrackingCleaner.preferenceKey,
        "writing.endpoint", "writing.model", "writing.voice", "writing.useClassificationKey",
        "tagging.provider", "tagging.engine", "tagging.useWritingAPI"]
        + AIProvider.allCases.map(\.modelKey)
        + AIProvider.allCases.map { "writing.sharedModel." + $0.rawValue }

    public static func capture(repo: MailRepository, defaults: UserDefaults, secrets: SecretStore, account: String? = nil) throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var result = ["splits": try encoder.encode(repo.tags())]
        for key in preferenceKeys {
            if let value = defaults.object(forKey: key) {
                result["pref:" + key] = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
            }
        }
        for key in secretKeys { result["secret:" + key] = try secrets.lookup(key) }
        if let account {
            result["signature"] = defaults.data(forKey: "writing.signature.v1." + account.lowercased())
            for row in try repo.db.query("SELECT thread_id FROM reminders WHERE account=?", [account]) {
                let id = row.string("thread_id")
                if let reminder = repo.reminder(account: account, threadId: id) {
                    result["reminder:" + id] = try encoder.encode(reminder)
                }
            }
            // Include replies and unclassified messages too, so both clients can reconstruct full conversations.
            for row in try repo.db.query("SELECT id FROM messages WHERE account=? UNION SELECT message_id AS id FROM synced_mail_inventory WHERE account=?", [account, account]) {
                result["mail:" + row.string("id")] = Data()
            }
            var assignments: [String: [Assignment]] = [:]
            for row in try repo.db.query("SELECT id FROM messages WHERE account=? AND tagged=1 UNION SELECT message_id AS id FROM synced_classifications WHERE account=?", [account, account]) {
                assignments[row.string("id")] = []
            }
            for row in try repo.db.query("SELECT message_id, tag, source FROM message_tags WHERE account=? ORDER BY tag", [account]) {
                assignments[row.string("message_id"), default: []].append(Assignment(tag: row.string("tag"), source: row.string("source")))
            }
            for (id, values) in assignments { result["tags:" + id] = try encoder.encode(values) }
        }
        return result
    }

    public static func apply(_ fields: [String: ConfigurationDocument.Entry], repo: MailRepository,
                             defaults: UserDefaults, secrets: SecretStore, account: String? = nil) throws {
        // Decode/validate the entire payload before making changes.
        let tags = try fields["splits"]?.value.map { try JSONDecoder().decode([Tag].self, from: $0) }
        var preferences: [String: Any] = [:]
        var assignments: [String: [Assignment]] = [:]
        var reminders: [String: Reminder] = [:]
        if let account {
            for (key, entry) in fields where key.hasPrefix("reminder:") {
                if let data = entry.value {
                    let reminder = try JSONDecoder().decode(Reminder.self, from: data)
                    guard reminder.account == account, reminder.threadId == String(key.dropFirst(9)) else {
                        throw WritingError.message("The synced reminder belongs to another account or thread.")
                    }
                    reminders[key] = reminder
                }
            }
            for (key, value) in fields where key.hasPrefix("tags:") {
                if let data = value.value { assignments[String(key.dropFirst(5))] = try JSONDecoder().decode([Assignment].self, from: data) }
            }
            if let data = fields["signature"]?.value { _ = try JSONDecoder().decode(SignaturePreferences.self, from: data) }
        }
        for key in preferenceKeys {
            if let data = fields["pref:" + key]?.value {
                preferences[key] = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            }
        }
        if let tags { try repo.saveTags(tags) }
        if let account {
            if let signature = fields["signature"] {
                if let data = signature.value { defaults.set(data, forKey: "writing.signature.v1." + account.lowercased()) }
                else { defaults.removeObject(forKey: "writing.signature.v1." + account.lowercased()) }
            }
            try repo.db.transaction {
                for (key, entry) in fields where key.hasPrefix("mail:") && entry.value != nil {
                    try repo.db.execute("INSERT OR IGNORE INTO synced_mail_inventory(account,message_id) VALUES(?,?)", [account, String(key.dropFirst(5))])
                }
                let allowed = Set(repo.tags().map(\.name))
                for (id, values) in assignments {
                    try repo.db.execute("INSERT OR IGNORE INTO synced_classifications(account,message_id) VALUES(?,?)", [account, id])
                    try repo.db.execute("DELETE FROM message_tags WHERE account=? AND message_id=?", [account, id])
                    for value in values where allowed.contains(value.tag) {
                        try repo.db.execute("INSERT OR REPLACE INTO message_tags(account,message_id,tag,source) VALUES(?,?,?,?)", [account, id, value.tag, value.source])
                    }
                    try repo.db.execute("UPDATE messages SET tagged=1 WHERE account=? AND id=?", [account, id])
                }
                for (key, entry) in fields where key.hasPrefix("reminder:") {
                    if let reminder = reminders[key] { try repo.setReminder(reminder) }
                    else if entry.value == nil { try repo.removeReminder(account: account, threadId: String(key.dropFirst(9))) }
                }
                if !assignments.isEmpty { try ThreadIndex.rebuildTags(repo.db) }
            }
        }
        for key in secretKeys {
            guard let entry = fields["secret:" + key] else { continue }
            if let data = entry.value { try secrets.set(data, for: key) } else { secrets.remove(key) }
        }
        for key in preferenceKeys where fields["pref:" + key] != nil {
            if let value = preferences[key] { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
}
