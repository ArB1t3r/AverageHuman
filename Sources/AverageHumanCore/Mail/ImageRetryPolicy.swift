import Foundation

/// Event-driven recovery for retained readers. No timers or failure-triggered loops.
public struct ImageRetryPolicy {
    private var isPresented = false
    private var hasPresented = false
    private var lastRetry: TimeInterval?
    public init() {}

    /// Initial presentation uses the normal load/promotion path. Later openings may
    /// retry once, with a cooldown to prevent J/K navigation from hammering a server.
    public mutating func setPresented(_ value: Bool, now: TimeInterval) -> Bool {
        guard value != isPresented else { return false }
        isPresented = value
        guard value else { return false }
        defer { hasPresented = true }
        guard hasPresented, lastRetry.map({ now - $0 >= 30 }) ?? true else { return false }
        lastRetry = now
        return true
    }
}
