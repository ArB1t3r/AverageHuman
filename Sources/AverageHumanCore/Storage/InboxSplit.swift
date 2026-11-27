import Foundation

/// A split tab or an internal unfiltered query. Everything is never shown as a tab.
public enum InboxSplit: Hashable, Sendable {
    case everything
    case tag(String)
    case other

    public var orderKey: String {
        switch self {
        case .everything: "builtin:everything"
        case .other: "builtin:other"
        case .tag(let name): "tag:" + name
        }
    }

    public static func ordered(_ splits: [InboxSplit], keys: [String]) -> [InboxSplit] {
        var ranks: [String: Int] = [:]
        for (i, key) in keys.enumerated() where ranks[key] == nil { ranks[key] = i }
        return splits.enumerated().sorted {
            let a = ranks[$0.element.orderKey] ?? (keys.count + $0.offset)
            let b = ranks[$1.element.orderKey] ?? (keys.count + $1.offset)
            return a < b
        }.map(\.element)
    }

    public static func moving(_ source: InboxSplit, onto target: InboxSplit, in splits: [InboxSplit]) -> [InboxSplit] {
        guard source != target, let from = splits.firstIndex(of: source), let to = splits.firstIndex(of: target) else { return splits }
        var result = splits
        result.remove(at: from)
        result.insert(source, at: to)
        return result
    }

    public var title: String {
        switch self {
        case .everything: "Everything"
        case .tag(let name): name
        case .other: "Other"
        }
    }

    /// Stable, user-configured tabs in their saved order, including empty tabs.
    /// Disabled tags stay hidden even if previously selected; enabled empty tabs can remain selected.
    public static func visible(tags: [Tag], counts: SplitCounts, selected: InboxSplit? = nil) -> [InboxSplit] {
        var splits: [InboxSplit] = []
        for tag in tags where tag.isSplit && (tag.splitOptions?.hideWhenEmpty != true || counts.count(for: .tag(tag.name)) > 0 || selected == .tag(tag.name)) {
            splits.append(.tag(tag.name))
        }
        splits.append(.other)
        return splits
    }
}

/// Conversation counts for each split of one mailbox.
public struct SplitCounts: Equatable, Sendable {
    public var total: Int
    public var tags: [String: Int]
    public var other: Int

    public init(total: Int = 0, tags: [String: Int] = [:], other: Int = 0) {
        self.total = total
        self.tags = tags
        self.other = other
    }

    public func count(for split: InboxSplit) -> Int {
        switch split {
        case .everything: total
        case .tag(let name): tags[name] ?? 0
        case .other: other
        }
    }
}
