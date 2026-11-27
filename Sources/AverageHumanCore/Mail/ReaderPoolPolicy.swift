import Foundation

/// A bounded working set of complete readers, rather than only the immediate neighbor.
public enum ReaderPoolPolicy {
    public static let pageLimit = 12
    public static let expandedBodyLimit = 24
    public static let sourceByteLimit = 16 * 1024 * 1024

    public static func candidates(count: Int, selected: Int, visible: [Int], reading: Bool) -> [Int] {
        guard count > 0, (0..<count).contains(selected) else { return [] }
        var result: [Int] = []
        func add(_ index: Int) {
            if (0..<count).contains(index), !result.contains(index), result.count < pageLimit { result.append(index) }
        }
        add(selected)
        if reading {
            for offset in 1...8 { add(selected + offset) }
            for offset in 1...3 { add(selected - offset) }
        } else {
            for index in visible.sorted(by: { abs($0 - selected) < abs($1 - selected) }) { add(index) }
            for offset in 1...12 { add(selected + offset); add(selected - offset) }
        }
        return result
    }
    public static func expandedCount(_ messages: [MailMessage]) -> Int {
        messages.enumerated().filter { $0.offset == messages.count - 1 || $0.element.isUnread }.count
    }
    public static func sourceBytes(_ messages: [MailMessage]) -> Int {
        messages.reduce(0) { $0 + $1.bodyHTML.utf8.count + $1.bodyText.utf8.count }
    }
}
