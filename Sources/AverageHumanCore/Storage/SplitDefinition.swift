import Foundation

public struct SplitOptions: Codable, Hashable, Sendable {
    public var query: String
    public var autoLabels: [String]
    public var matchAll: Bool
    public var hideWhenEmpty: Bool
    public init(query: String = "", autoLabels: [String] = [], matchAll: Bool = false, hideWhenEmpty: Bool = false) {
        self.query = query; self.autoLabels = autoLabels; self.matchAll = matchAll; self.hideWhenEmpty = hideWhenEmpty
    }
}

/// A bounded search-expression parser, not a regex engine. All user values become SQL parameters.
public struct SplitDefinition: Sendable {
    public let sql: String
    public let arguments: [String]
    public init(_ text: String) throws {
        var parser = try Parser(text)
        let node = try parser.expression()
        guard parser.index == parser.tokens.count else { throw RuleError("Unexpected token or unmatched parenthesis.") }
        sql = node.sql; arguments = node.args
    }
    public static func validationError(_ text: String) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do { _ = try Self(text); return nil } catch { return error.localizedDescription }
    }
    struct RuleError: Error, LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
    private struct Node { var sql: String; var args: [String] }
    private struct Parser {
        var tokens: [String] = []; var index = 0; var depth = 0
        init(_ text: String) throws {
            guard text.count <= 4096 else { throw RuleError("Keep the rule under 4,096 characters.") }
            var token = "", quoted = false, escaped = false
            for c in text {
                if escaped { token.append(c); escaped = false; continue }
                if c == "\\", quoted { escaped = true; continue }
                if c == "\"" { quoted.toggle(); token.append(c); continue }
                if !quoted && (c.isWhitespace || c == "(" || c == ")") {
                    if !token.isEmpty { tokens.append(token); token = "" }
                    if c == "(" || c == ")" { tokens.append(String(c)) }
                } else { token.append(c) }
            }
            guard !quoted, !escaped else { throw RuleError("Close the quoted value.") }
            if !token.isEmpty { tokens.append(token) }
            guard !tokens.isEmpty, tokens.count <= 128 else { throw RuleError("Enter a rule with at most 128 terms.") }
        }
        mutating func expression() throws -> Node {
            var left = try conjunction()
            while peek == "OR" {
                index += 1; let right = try conjunction()
                left = Node(sql: "(\(left.sql) OR \(right.sql))", args: left.args + right.args)
            }
            return left
        }
        var peek: String? { index < tokens.count ? tokens[index] : nil }
        mutating func conjunction() throws -> Node {
            var left = try unary()
            while let token = peek, token != ")", token != "OR" {
                if token == "AND" { index += 1 }
                let right = try unary()
                left = Node(sql: "(\(left.sql) AND \(right.sql))", args: left.args + right.args)
            }
            return left
        }
        mutating func unary() throws -> Node {
            guard let token = peek else { throw RuleError("A condition is missing after AND, OR or NOT.") }
            if token == "NOT" || token == "-" {
                index += 1; let value = try unary(); return Node(sql: "NOT (\(value.sql))", args: value.args)
            }
            if token == "(" {
                depth += 1; guard depth <= 12 else { throw RuleError("Use fewer nested groups.") }
                index += 1; let value = try expression()
                guard peek == ")" else { throw RuleError("Close the parenthesis.") }
                index += 1; depth -= 1; return value
            }
            guard !["AND", "OR", ")"].contains(token) else { throw RuleError("A search condition is missing.") }
            index += 1
            if token.hasPrefix("-") { let value = try atom(String(token.dropFirst())); return Node(sql: "NOT (\(value.sql))", args: value.args) }
            return try atom(token)
        }
        mutating func atom(_ token: String) throws -> Node {
            guard let colon = token.firstIndex(of: ":") else { throw RuleError("Use a field such as from:, to:, cc:, subject: or label:.") }
            let field = String(token[..<colon]).lowercased()
            var value = String(token[token.index(after: colon)...])
            if value.isEmpty, let next = peek, !["(", ")", "AND", "OR"].contains(next) { value = next; index += 1 }
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 { value = String(value.dropFirst().dropLast()) }
            guard !value.isEmpty else { throw RuleError("Enter a value after \(field):.") }
            let expr: String, args: [String]
            switch field {
            case "from": expr = "(instr(lower(m.from_email), lower(?)) > 0 OR instr(lower(m.from_name), lower(?)) > 0)"; args = [value, value]
            case "to", "cc", "subject", "account":
                let column = ["to": "to_addr", "cc": "cc", "subject": "subject", "account": "account"][field]!
                expr = "instr(lower(m.\(column)), lower(?)) > 0"; args = [value]
            case "label", "tag":
                expr = "(EXISTS (SELECT 1 FROM message_tags mt WHERE mt.account = m.account AND mt.message_id = m.id AND lower(mt.tag) = lower(?)) OR instr(lower(m.labels), ',' || lower(?) || ',') > 0)"; args = [value, value]
            case "is":
                guard ["unread", "read", "starred"].contains(value.lowercased()) else { throw RuleError("Use is:unread, is:read or is:starred.") }
                expr = "instr(m.labels, ?) \(value.lowercased() == "read" ? "=" : ">") 0"; args = [value.lowercased() == "starred" ? ",STARRED," : ",UNREAD,"]
            case "has":
                guard value.lowercased() == "attachment" else { throw RuleError("Use has:attachment.") }
                expr = "m.has_attachments = 1"; args = []
            default: throw RuleError("Unsupported field \(field):. Use from, to, cc, subject, label, tag, account, is or has.")
            }
            return Node(sql: "EXISTS (SELECT 1 FROM messages m WHERE m.account = t.account AND m.thread_id = t.thread_id AND m.labels NOT LIKE '%,TRASH,%' AND m.labels NOT LIKE '%,SPAM,%' AND m.labels NOT LIKE '%,DRAFT,%' AND \(expr))", args: args)
        }
    }
}

/// Materializes deterministic membership on writes; tab reads continue to use the existing fast index.
enum SplitRuleIndex {
    static let createSQL = "CREATE TABLE IF NOT EXISTS split_options(tag TEXT PRIMARY KEY, options TEXT NOT NULL);"
    static func refresh(_ db: Database, keysCTE: String = "", keyArguments: [Any?] = []) throws {
        let rows = try db.query("SELECT o.tag, o.options, g.description FROM split_options o JOIN tags g ON g.name = o.tag")
        for row in rows {
            guard let options = try? JSONDecoder().decode(SplitOptions.self, from: Data(row.string("options").utf8)) else { continue }
            let query = options.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty || !options.autoLabels.isEmpty else { continue }
            let name = row.string("tag")
            var parts: [String] = [], args: [Any?] = []
            if !query.isEmpty { let rule = try SplitDefinition(query); parts.append(rule.sql); args += rule.arguments }
            var labels = options.autoLabels
            if !row.string("description").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { labels.append(name) }
            if !labels.isEmpty {
                let marks = Array(repeating: "?", count: labels.count).joined(separator: ",")
                parts.append("EXISTS (SELECT 1 FROM messages m JOIN message_tags mt ON mt.account=m.account AND mt.message_id=m.id WHERE m.account=t.account AND m.thread_id=t.thread_id AND m.labels NOT LIKE '%,TRASH,%' AND mt.tag IN (\(marks)))")
                args += labels
            }
            let scope = keysCTE.isEmpty ? "1" : "(t.account,t.thread_id) IN (SELECT account,thread_id FROM k)"
            // Manual tagging always wins. AI assignments combine with the rule using the selected operator.
            let manual = "EXISTS (SELECT 1 FROM messages m JOIN message_tags mt ON mt.account=m.account AND mt.message_id=m.id WHERE m.account=t.account AND m.thread_id=t.thread_id AND mt.tag=? AND mt.source='manual')"
            try db.execute("\(keysCTE) DELETE FROM thread_tags WHERE tag=? AND (account,thread_id) IN (SELECT t.account,t.thread_id FROM threads t WHERE \(scope))", keyArguments + [name])
            let predicate = parts.map { "(\($0))" }.joined(separator: options.matchAll ? " AND " : " OR ")
            try db.execute("\(keysCTE) INSERT OR IGNORE INTO thread_tags(account,thread_id,tag) SELECT t.account,t.thread_id,? FROM threads t WHERE \(scope) AND ((\(predicate)) OR \(manual))", keyArguments + [name] + args + [name])
        }
        // A scheduled task returns to Important independently of AI tags or split rules.
        // Derive membership from the reminder, so completing/re-snoozing it removes
        // only this temporary promotion, without rewriting the sender's classification.
        let returnedScope = keysCTE.isEmpty ? "1" : "(r.account,r.thread_id) IN (SELECT account,thread_id FROM k)"
        try db.execute("""
        \(keysCTE) INSERT OR IGNORE INTO thread_tags(account,thread_id,tag)
        SELECT r.account,r.thread_id,'Important' FROM reminders r
        JOIN threads t ON t.account=r.account AND t.thread_id=r.thread_id
        WHERE r.woke_at IS NOT NULL AND r.kind IN ('snooze','snooze_if_no_reply','remind')
          AND t.in_inbox=1 AND \(returnedScope)
        """, keyArguments)
    }
}
