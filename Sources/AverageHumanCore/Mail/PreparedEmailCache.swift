import Foundation

/// Local-only HTML preparation. No WebKit instance, image request, or mailbox mutation.
/// An actor coalesces concurrent reader/prefetch requests; expensive work runs off the UI actor.
public actor PreparedEmailCache {
    public static let shared = PreparedEmailCache(byteLimit: 128 * 1024 * 1024, countLimit: 512, lifetime: .infinity, disk: .shared)
    public struct Request: Hashable, Sendable, Codable {
        let account: String
        let id: String
        let html: String
        let text: String
        let allowRemoteContent: Bool
        public init(_ message: MailMessage, allowRemoteContent: Bool) {
            account = message.account; id = message.id
            html = message.bodyHTML; text = message.bodyText
            self.allowRemoteContent = allowRemoteContent
        }
    }
    public struct Document: Sendable, Codable {
        public let html: String
        public let preservesOriginal: Bool
    }
    private struct Entry {
        let document: Document
        let cost: Int
        var used: UInt64
        let expiresAt: Date
    }
    private let disk: OfflineFileCache?
    private let byteLimit: Int
    private let countLimit: Int
    private let lifetime: TimeInterval
    private var entries: [Request: Entry] = [:]
    private var pending: [Request: Task<Document, Never>] = [:]
    private var tick: UInt64 = 0
    private(set) var retainedBytes = 0
    private(set) var buildCount = 0

    public init(byteLimit: Int = 16 * 1024 * 1024, countLimit: Int = 32, lifetime: TimeInterval = 12 * 60 * 60, disk: OfflineFileCache? = nil) {
        self.disk = disk
        self.lifetime = max(0, lifetime)
        self.byteLimit = max(0, byteLimit); self.countLimit = max(0, countLimit)
    }

    private func recordBuild() { buildCount += 1 }

    public func prepare(_ message: MailMessage, allowRemoteContent: Bool, priority: TaskPriority = .userInitiated, now: Date = Date(), retainInMemory: Bool = true) async -> Document {
        let key = Request(message, allowRemoteContent: allowRemoteContent)
        // TTL bounds derived data lifetime; changed content/policy produces a new key immediately.
        for (expiredKey, entry) in entries where entry.expiresAt <= now {
            entries.removeValue(forKey: expiredKey)
            retainedBytes -= entry.cost
        }
        tick &+= 1
        if var entry = entries[key] {
            entry.used = tick; entries[key] = entry
            return entry.document
        }
        if let task = pending[key] { return await task.value }
        let disk = disk
        let task = Task.detached(priority: priority) {
            // Version invalidates persisted output when sanitizing/appearance rules change.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let encoded = (try? encoder.encode(key)) ?? Data()
            let id = "prepared-v1:" + OfflineFileCache.digest(encoded.base64EncodedString())
            if let data = await disk?.read(account: message.account, id: id),
               let document = try? JSONDecoder().decode(Document.self, from: data) { return document }
            await self.recordBuild()
            let document = Document(html: EmailHTML.document(for: message, allowRemoteContent: allowRemoteContent),
                                    preservesOriginal: EmailAppearancePolicy.preservesOriginal(message.bodyHTML))
            if let data = try? JSONEncoder().encode(document) {
                await disk?.write(data, account: message.account, id: id)
            }
            return document
        }
        pending[key] = task
        let document = await task.value
        pending[key] = nil
        // Count retained sources as well as output. Oversized documents can display but aren't cached.
        let cost = key.html.utf8.count + key.text.utf8.count + document.html.utf8.count
        if retainInMemory, cost <= byteLimit, countLimit > 0, lifetime > 0 {
            while !entries.isEmpty && (retainedBytes + cost > byteLimit || entries.count >= countLimit) {
                guard let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key,
                      let removed = entries.removeValue(forKey: oldest) else { break }
                retainedBytes -= removed.cost
            }
            tick &+= 1
            entries[key] = Entry(document: document, cost: cost, used: tick, expiresAt: now.addingTimeInterval(lifetime))
            retainedBytes += cost
        }
        return document
    }
}
