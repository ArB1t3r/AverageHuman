import Foundation
import CryptoKit

/// Disposable, encrypted derived data. All filesystem work is isolated from the UI actor.
/// Filenames contain hashes only; every entry is independently authenticated with AES-GCM.
public actor OfflineFileCache {
    public static let shared = OfflineFileCache()
    private var root: URL?
    private var key: SymmetricKey?
    private var files: [String: (bytes: Int, used: Date)] = [:]
    private(set) var totalBytes = 0
    private var revoked: Set<String> = []
    private let limit: Int
    public init(limit: Int = 2 * 1024 * 1024 * 1024) { self.limit = max(0, limit) }

    public func configure(root: URL, key: Data) throws {
        guard key.count == 32 else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.root = root; self.key = SymmetricKey(data: key)
        files.removeAll()
        totalBytes = 0
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) where url.pathExtension == "cache" {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            files[url.lastPathComponent] = (info.fileSize ?? 0, info.contentModificationDate ?? .distantPast)
            totalBytes += info.fileSize ?? 0
        }
        trim(to: limit)
    }
    public nonisolated static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func name(account: String, id: String) -> String {
        Self.digest(account.lowercased()) + "-" + Self.digest(id) + ".cache"
    }
    public func read(account: String, id: String) -> Data? {
        guard !revoked.contains(account.lowercased()), let root, let key else { return nil }
        let name = name(account: account, id: id)
        guard files[name] != nil else { return nil }
        let url = root.appendingPathComponent(name)
        do {
            let sealed = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
            let data = try AES.GCM.open(sealed, using: key, authenticating: Data(name.utf8))
            files[name]?.used = Date()
            // Persist approximate LRU without a write on every hit.
            if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date().timeIntervalSince(date) > 3600 {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            }
            return data
        } catch {
            try? FileManager.default.removeItem(at: url); forget(name)
            return nil
        }
    }
    public func write(_ data: Data, account: String, id: String) {
        guard !revoked.contains(account.lowercased()), let root, let key, data.count + 28 <= limit else { return }
        let name = name(account: account, id: id)
        do {
            guard let encrypted = try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined else { return }
            let existing = files[name]?.bytes ?? 0
            trim(to: max(0, limit - encrypted.count + existing), keeping: name)
            let url = root.appendingPathComponent(name)
            try encrypted.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            totalBytes -= files[name]?.bytes ?? 0
            files[name] = (encrypted.count, Date())
            totalBytes += encrypted.count
        } catch { /* Cache failure never blocks opening mail. */ }
    }
    public func removeAccount(_ account: String) {
        revoked.insert(account.lowercased())
        let prefix = Self.digest(account.lowercased()) + "-"
        for name in Array(files.keys) where name.hasPrefix(prefix) {
            if let root { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
            forget(name)
        }
    }
    private func forget(_ name: String) {
        if let removed = files.removeValue(forKey: name) { totalBytes -= removed.bytes }
    }
    private func trim(to budget: Int, keeping: String? = nil) {
        guard totalBytes > budget else { return }
        for (name, _) in files.sorted(by: { $0.value.used < $1.value.used }) where name != keeping {
            guard totalBytes > budget else { break }
            if let root { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
            forget(name)
        }
    }
}
