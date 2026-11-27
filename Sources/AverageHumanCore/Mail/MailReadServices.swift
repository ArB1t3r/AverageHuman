import Foundation

/// Search and compose share the expensive history scan, but keep their own suggestion policy.
public actor ContactHistoryCache {
    private let repo: MailRepository
    private var cached: (Date, ContactHistory)?
    private var pending: Task<ContactHistory, Never>?
    private var generation = 0
    public init(repo: MailRepository) { self.repo = repo.background }
    public func invalidate() { generation += 1; cached = nil; pending = nil }
    public func history() async -> ContactHistory {
        if let cached, Date().timeIntervalSince(cached.0) < 60 { return cached.1 }
        let version = generation
        let task: Task<ContactHistory, Never>
        if let pending { task = pending }
        else {
            let repo = repo
            task = Task.detached(priority: .utility) { repo.contactHistory() }
            pending = task
        }
        let value = await task.value
        guard version == generation else { return await history() }
        cached = (Date(), value); pending = nil
        return value
    }
}

/// Coalesces concurrent hover and reader-pool preparation without retaining stale bodies.
/// The background connection is separate from interactive list/reader requests.
public actor ReaderMessageLoader {
    private let repo: MailRepository
    private var pending: [ThreadKey: Task<[MailMessage], Never>] = [:]
    public init(repo: MailRepository) { self.repo = repo.background }
    public func warm(_ key: ThreadKey) async -> [MailMessage] {
        if let task = pending[key] { return await task.value }
        let repo = repo
        let task = Task.detached(priority: .utility) { repo.warmReaderMessages(account: key.account, threadId: key.threadId) }
        pending[key] = task
        let messages = await task.value
        pending[key] = nil
        return messages
    }
}
