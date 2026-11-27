import Foundation

/// A stale renderer cannot replace a newer navigation target. At most two surfaces are retained.
public struct ReaderHandoff: Sendable {
    public private(set) var visible: UUID?
    public private(set) var target: UUID?
    public init() {}
    public mutating func stage(_ id: UUID) {
        target = id
        if visible == nil { visible = id }
    }
    @discardableResult public mutating func ready(_ id: UUID) -> Bool {
        guard id == target else { return false }
        visible = id
        return true
    }
    /// A terminated WebKit surface must never remain a visible/target cache entry.
    public mutating func replace(_ invalid: UUID, with replacement: UUID) {
        if visible == invalid { visible = replacement }
        if target == invalid { target = replacement }
    }
    public func retains(_ id: UUID) -> Bool { id == visible || id == target }
}

/// One automatic recreation until the thread has rendered successfully and stayed
/// healthy for a minute. Time is checked on the next failure; no timers or polling.
public struct ReaderRecovery: Sendable {
    private struct Attempt: Sendable { var readyAt: TimeInterval? }
    private var attempted: [String: Attempt] = [:]
    public init() {}
    public mutating func didBecomeReady(_ threadID: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if var entry = attempted[threadID], entry.readyAt == nil {
            entry.readyAt = now
            attempted[threadID] = entry
        }
    }
    public mutating func shouldRecoverAutomatically(_ threadID: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if let entry = attempted[threadID] {
            guard let readyAt = entry.readyAt, now - readyAt >= 60 else { return false }
        }
        attempted[threadID] = Attempt()
        return true
    }
}
