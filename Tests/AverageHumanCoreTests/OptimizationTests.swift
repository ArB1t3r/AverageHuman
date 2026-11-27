import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Optimization regressions")
struct OptimizationTests {
    @Test func cursorPagesKeepTiesAndAccountsWithoutDuplicates() throws {
        let repo = try makeRepository()
        for account in ["a", "b"] {
            try repo.addAccount(email: account, name: account)
            try repo.upsert((0..<23).map { .fixture(id: String(format: "%03d", $0), account: account, subject: "invoice", labels: ["INBOX", "UNREAD"]) })
        }
        for search in [nil, SearchQuery.parse("invoice")] {
            var query = ThreadQuery(search: search, limit: 7)
            var ids: [String] = []
            for _ in 0..<20 {
                let page = repo.page(query)
                ids += page.threads.map(\.id)
                guard let next = page.next else { break }
                query.after = next
            }
            #expect(ids.count == 46)
            #expect(Set(ids).count == 46)
            #expect(ids == ids.sorted(by: >))
        }
    }

    @Test func pagingUsesIndexDateForMixedTrashAndReminderDates() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: "me@example.com", name: "Me")
        for i in 0..<9 {
            try repo.upsert([
                .fixture(id: "live\(i)", thread: "t\(i)", minutesAgo: Double(i)),
                .fixture(id: "trash\(i)", thread: "t\(i)", labels: ["TRASH"], minutesAgo: Double(100 - i))
            ])
            try repo.setReminder(Reminder(account: "me@example.com", threadId: "t\(i)", kind: .remind, due: Date(timeIntervalSince1970: Double(i / 3))))
        }
        for mailbox in [Mailbox.trash, .reminders, .all] {
            var query = ThreadQuery(mailbox: mailbox, limit: 2)
            var ids: [String] = []
            for _ in 0..<10 {
                let page = repo.page(query)
                ids += page.threads.map(\.id)
                guard let next = page.next else { break }
                query.after = next
            }
            #expect(ids.count == 9)
            #expect(Set(ids).count == 9)
            #expect(ids == repo.threads(ThreadQuery(mailbox: mailbox)).map(\.id))
        }
    }

    @Test func draftPagesAndInsertionBetweenPages() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: "me@example.com", name: "Me")
        try repo.upsert((0..<12).map { .fixture(id: "d\($0)", labels: ["DRAFT"], minutesAgo: Double($0)) })
        var query = ThreadQuery(mailbox: .drafts, limit: 4)
        let first = repo.page(query)
        query.after = try #require(first.next)
        try repo.upsert([.fixture(id: "new", labels: ["DRAFT"], minutesAgo: -1)])
        let next = repo.page(query)
        #expect(first.threads.map(\.threadId) == ["d0", "d1", "d2", "d3"])
        #expect(next.threads.map(\.threadId) == ["d4", "d5", "d6", "d7"])
    }

    @Test func metadataChecksMatchLabelsAndRejectLargeWarmBodies() throws {
        let repo = try makeRepository()
        try repo.upsert([.fixture(id: "one", thread: "t", body: String(repeating: "x", count: 3 * 1024 * 1024), labels: ["INBOX", "UNREAD"]),
                         .fixture(id: "draft", thread: "t", labels: ["DRAFT", "STARRED"])])
        #expect(repo.threadState(account: "me@example.com", threadId: "t") == ThreadState(inInbox: true, unread: true))
        #expect(repo.warmReaderMessages(account: "me@example.com", threadId: "t").isEmpty)
        #expect(repo.threadMessages(account: "me@example.com", threadId: "t").count == 1)
    }

    @Test func recoverySurvivesEncryptedRestartIncludingAttachments() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("mail.sqlite").path
        let secrets = MemorySecretStore()
        var draft = Draft(from: "me@example.com", body: "A private unfinished draft", attachments: [
            OutgoingAttachment(filename: "a.txt", mimeType: "text/plain", data: Data("attachment".utf8)),
            OutgoingAttachment(forwarding: Attachment(partId: "2", filename: "remote.pdf", mimeType: "application/pdf", size: 123, attachmentId: "file"), account: "me@example.com", messageId: "m")
        ])
        draft.signature = MailSignature(text: "Me")
        draft.quoted = "original"
        let saved = RecoverableDraft(draft: draft, reason: "Interrupted send")
        do {
            let repo = try MailStore.open(path: path, secrets: secrets).repository
            try repo.addAccount(email: draft.from, name: "Me")
            try repo.saveRecoveryDraft(saved)
        }
        let reopened = try MailStore.open(path: path, secrets: secrets).repository
        #expect(try reopened.recoveryDrafts() == [saved])
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)).range(of: Data(draft.body.utf8)) == nil)
        try reopened.removeAccount(draft.from)
        #expect(try reopened.recoveryDrafts().isEmpty)
    }

    @Test func sharedContactHistoryInvalidatesAfterNewMail() async throws {
        let repo = try makeRepository()
        try repo.upsert([.fixture(id: "a", from: "a@example.com")])
        let cache = ContactHistoryCache(repo: repo)
        async let a = cache.history()
        async let b = cache.history()
        #expect(await a == b)
        try repo.upsert([.fixture(id: "b", from: "b@example.com")])
        await cache.invalidate()
        #expect(await cache.history().senders.count == 2)
    }

    @Test func cacheAccountingHandlesReplacementCorruptionAndRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = OfflineFileCache(limit: 200)
        try await cache.configure(root: root, key: Data(repeating: 4, count: 32))
        await cache.write(Data(repeating: 1, count: 40), account: "a", id: "1")
        #expect(await cache.totalBytes == 68)
        await cache.write(Data(repeating: 2, count: 80), account: "a", id: "1")
        #expect(await cache.totalBytes == 108)
        await cache.write(Data(repeating: 3, count: 80), account: "b", id: "2")
        #expect(await cache.totalBytes <= 200)
        await cache.removeAccount("b")
        #expect(await cache.totalBytes == 0)
    }

    @Test func replacingOldestEntryDoesNotExceedDiskBudget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = OfflineFileCache(limit: 200)
        try await cache.configure(root: root, key: Data(repeating: 3, count: 32))
        await cache.write(Data(repeating: 1, count: 40), account: "a", id: "old")
        await cache.write(Data(repeating: 2, count: 40), account: "a", id: "other")
        await cache.write(Data(repeating: 3, count: 120), account: "a", id: "old")
        #expect(await cache.totalBytes <= 200)
        #expect(await cache.read(account: "a", id: "old")?.count == 120)
    }

    @Test func offlineBackfillStillDownloadsRecentMail() async throws {
        let repo = try makeRepository()
        let account = "me@example.com"
        try repo.addAccount(email: account, name: "Me")
        let gmail = FakeGmail(messages: [gmailMessage(id: "seen")])
        let engine = SyncEngine(repo: repo, makeService: { _ in gmail })
        try await engine.sync(account)
        await gmail.add(gmailMessage(id: "recent", labels: []), historyId: "100")
        try await engine.sync(account)
        #expect(repo.message(account: account, id: "recent") != nil)
    }
}
