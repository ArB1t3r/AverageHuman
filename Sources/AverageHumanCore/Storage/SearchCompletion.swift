import Foundation

public struct SearchSuggestion: Identifiable, Equatable, Sendable {
    public var id: String { query }
    public let title: String
    public let detail: String
    public let query: String
    public let kind: String
}

/// Small cached metadata only; never reads message bodies on a keystroke.
public enum SearchCompletion {
    public static func suggestions(_ input: String, contacts: [Contact], tags: [String], accounts: [String], history: [String], limit: Int = 8) -> [SearchSuggestion] {
        guard input.count <= 4096, limit > 0 else { return [] }
        var start = input.startIndex, quoted = false
        for i in input.indices {
            if input[i] == "\"" { quoted.toggle() }
            if input[i].isWhitespace && !quoted { start = input.index(after: i) }
        }
        let prefix = String(input[..<start]), tail = String(input[start...]), lower = tail.lowercased()
        var result: [SearchSuggestion] = []
        func add(_ title: String, _ detail: String, _ value: String, _ kind: String, whole: Bool = false) {
            let query = whole ? value : prefix + value
            guard !result.contains(where: { $0.query == query }) else { return }
            result.append(.init(title: title, detail: detail, query: query, kind: kind))
        }
        if prefix.isEmpty {
            for old in history where lower.isEmpty || old.lowercased().hasPrefix(lower) {
                add(old, "Recent search", old, "history", whole: true)
                if result.count >= 3 { break }
            }
        }
        let pieces = lower.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = pieces.count == 2 ? String(pieces[0]) : ""
        let value = pieces.count == 2 ? String(pieces[1]).replacingOccurrences(of: "\"", with: "") : lower
        if ["", "from", "to", "cc"].contains(field) && (!value.isEmpty || !field.isEmpty) {
            for contact in contacts where value.isEmpty || contact.email.lowercased().contains(value) || contact.name.lowercased().contains(value) {
                let completion = (field.isEmpty ? "" : field + ":") + contact.email + " "
                add(contact.name.isEmpty ? contact.email : contact.name, contact.email, completion, "person")
                if result.count >= limit { break }
            }
        }
        func quotedValue(_ text: String) -> String { text.contains(where: { $0.isWhitespace }) ? "\"" + text.replacingOccurrences(of: "\"", with: "") + "\"" : text }
        if ["tag", "label"].contains(field) {
            for tag in tags where value.isEmpty || tag.lowercased().contains(value) {
                add(tag, "Label", field + ":" + quotedValue(tag) + " ", "tag")
            }
        }
        if field == "account" {
            for email in accounts where value.isEmpty || email.lowercased().contains(value) { add(email, "Account", "account:" + email + " ", "account") }
        }
        let options: [(String, String)] = [
            ("from:", "From a person or domain"), ("to:", "To a recipient"), ("cc:", "Cc recipient"),
            ("subject:", "Words in the subject"), ("has:attachment", "With attachments"),
            ("is:unread", "Unread mail"), ("is:read", "Read mail"), ("is:starred", "Starred mail"),
            ("in:inbox", "Inbox"), ("in:sent", "Sent"), ("in:all", "All mail"), ("in:trash", "Trash"),
            ("in:snoozed", "Snoozed"), ("label:", "Your labels"), ("account:", "Choose an account"), ("filename:", "Attachment filename")
        ]
        for (option, detail) in options where lower.isEmpty || option.hasPrefix(lower) {
            add(option, detail, option + (option.hasSuffix(":") ? "" : " "), "filter")
        }
        return Array(result.prefix(limit))
    }
}
