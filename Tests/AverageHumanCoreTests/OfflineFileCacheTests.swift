import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Encrypted offline cache")
struct OfflineFileCacheTests {
    @Test func encryptedAcrossRestartAndAccountIsolation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = Data(repeating: 7, count: 32)
        let first = OfflineFileCache()
        try await first.configure(root: root, key: key)
        let secret = Data("private email body".utf8)
        await first.write(secret, account: "a", id: "one")
        let file = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        #expect(try Data(contentsOf: file).range(of: secret) == nil)
        let second = OfflineFileCache()
        try await second.configure(root: root, key: key)
        #expect(await second.read(account: "a", id: "one") == secret)
        #expect(await second.read(account: "b", id: "one") == nil)
        await second.removeAccount("a")
        await second.write(secret, account: "a", id: "one")
        #expect(await second.read(account: "a", id: "one") == nil)
    }
    @Test func quotaAndCorruptionAreCacheMisses() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = OfflineFileCache(limit: 100)
        try await cache.configure(root: root, key: Data(repeating: 1, count: 32))
        await cache.write(Data(repeating: 1, count: 40), account: "a", id: "one")
        await cache.write(Data(repeating: 2, count: 40), account: "a", id: "two")
        #expect(await cache.read(account: "a", id: "one") == nil)
        #expect(await cache.read(account: "a", id: "two")?.count == 40)
        let file = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        try Data("corrupted".utf8).write(to: file)
        #expect(await cache.read(account: "a", id: "two") == nil)
    }
    @Test func preparedDocumentsSurviveRestartAndInvalidateOnChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = OfflineFileCache()
        try await disk.configure(root: root, key: Data(repeating: 2, count: 32))
        let source = PreparedEmailCacheTests().message()
        let first = PreparedEmailCache(disk: disk)
        let original = await first.prepare(source, allowRemoteContent: false)
        let restarted = PreparedEmailCache(disk: disk)
        #expect(await restarted.prepare(source, allowRemoteContent: false).html == original.html)
        #expect(await restarted.buildCount == 0)
        _ = await restarted.prepare(source, allowRemoteContent: true)
        #expect(await restarted.buildCount == 1)
        let background = PreparedEmailCache(disk: disk)
        _ = await background.prepare(source, allowRemoteContent: false, retainInMemory: false)
        #expect(await background.retainedBytes == 0)
    }
}
