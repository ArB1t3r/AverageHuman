import Foundation
import Testing
@testable import AverageHumanCore

@Suite("AverageHuman workflows")
struct AverageHumanFeatureTests {
    let me = "me@example.com"
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func snoozeArchivesAndWakesWithDurableOrderedIntent() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([.fixture(id: "thread")])
        try repo.snooze(account: me, threadId: "thread", until: now.addingTimeInterval(60), ifNoReply: false, now: now)
        #expect(repo.threads(ThreadQuery()).isEmpty)
        #expect(repo.threads(ThreadQuery(mailbox: .reminders)).count == 1)
        let reminder = try #require(repo.reminder(account: me, threadId: "thread"))
        #expect(reminder.kind == .snooze)
        #expect(repo.dueReminders(at: now).isEmpty)
        try repo.wakeSnooze(reminder, at: now.addingTimeInterval(61))
        #expect(repo.threads(ThreadQuery()).first?.isUnread == true)
        #expect(repo.dueReminders(at: now.addingTimeInterval(120)).isEmpty)
        let operations = try repo.pendingChanges()
        #expect(operations.count == 2)
        #expect(operations[0].remove == [SystemLabel.inbox])
        #expect(operations[1].add.contains(SystemLabel.inbox))
        try repo.acknowledgeChange(operations[0].id)
        #expect(try repo.pendingChanges().count == 1)
    }

    @Test func ifNoReplyCancelsAndReturnsAfterNewIncomingMail() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([.fixture(id: "first", thread: "thread")])
        try repo.snooze(account: me, threadId: "thread", until: now.addingTimeInterval(60), ifNoReply: true, now: now)
        var reply = MailMessage.fixture(id: "reply", thread: "thread")
        reply.date = now.addingTimeInterval(10)
        try repo.upsert([reply])
        #expect(try repo.settleReminders() == 1)
        #expect(repo.reminder(account: me, threadId: "thread") == nil)
        #expect(try repo.pendingChanges().last?.add == [SystemLabel.inbox])
        #expect(repo.threads(ThreadQuery()).count == 1)
    }

    @Test func intentSurvivesReopeningAndRejectsPastDates() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {
            let repo = MailRepository(db: try Database(path: path))
            try repo.addAccount(email: me, name: "Me")
            try repo.upsert([.fixture(id: "t")])
            #expect(throws: DatabaseError.self) { try repo.snooze(account: me, threadId: "t", until: now, ifNoReply: false, now: now) }
            #expect(repo.reminder(account: me, threadId: "t") == nil)
            try repo.snooze(account: me, threadId: "t", until: now.addingTimeInterval(60), ifNoReply: false, now: now)
        }
        let reopened = MailRepository(db: try Database(path: path))
        #expect(try reopened.pendingChanges().count == 1)
        #expect(reopened.reminder(account: me, threadId: "t")?.kind == .snooze)
        // Stale server state is overlaid by the committed offline action.
        try reopened.upsert([.fixture(id: "t")])
        try reopened.reapplyPendingChanges()
        #expect(reopened.threads(ThreadQuery()).isEmpty)
        try reopened.unsnooze(account: me, threadId: "t")
        #expect(reopened.threads(ThreadQuery()).count == 1)
    }

    @Test func trackingPreservesTextAndAttachmentsAndEscapesHTML() throws {
        var draft = Draft(from: me, to: "a@example.com", subject: "Hello", body: "Hi <script>alert(1)</script> & thanks")
        let plain = MIMEBuilder.rfc822(draft, fromName: "Me", boundary: "test")
        #expect(!plain.contains("multipart/alternative"))
        draft.trackingPixelURL = "https://tracker.example/p/opaque.gif"
        draft.attachments = [OutgoingAttachment(filename: "test.txt", mimeType: "text/plain", data: Data("file".utf8))]
        let tracked = MIMEBuilder.rfc822(draft, fromName: "Me", boundary: "test")
        #expect(tracked.contains("multipart/mixed"))
        #expect(tracked.contains("multipart/alternative"))
        #expect(tracked.contains("Content-Type: text/plain"))
        #expect(tracked.contains("Content-Type: text/html"))
        #expect(tracked.contains("filename=\"test.txt\""))
        let encodedParts = tracked.components(separatedBy: "\r\n\r\n").flatMap { $0.components(separatedBy: "\r\n--") }
        let decoded = encodedParts.compactMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }.map { String(decoding: $0, as: UTF8.self) }.joined()
        #expect(decoded.contains("&lt;script&gt;"))
        #expect(decoded.contains("https://tracker.example/p/opaque.gif"))
    }

    @Test func streamingParsesUnicodeAndReportsProviderErrors() throws {
        #expect(try WritingClient.content(from: "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}") == "你好")
        #expect(try WritingClient.content(from: "data: [DONE]") == nil)
        #expect(throws: WritingError.self) { try WritingClient.content(from: "data: {\"error\":{\"message\":\"quota\"}}") }
        let config = WritingConfiguration(endpoint: "https://example.com/v1/chat/completions", model: "model", apiKey: "test")
        let request = try WritingClient(configuration: config).request(instruction: "Shorten", draft: "Hello", subject: "Hi", context: "")
        let payload = try JSONSerialization.jsonObject(with: #require(request.httpBody)) as! [String: Any]
        #expect(payload["stream"] as? Bool == false)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
        #expect(throws: WritingError.self) { try WritingConfiguration(endpoint: "http://external.example/v1", model: "m", apiKey: "secret").validatedURL() }
    }
    @Test func trackingIdentitySeparatesRepliesAndSurvivesReload() throws {
        let id = UUID()
        let header = TrackingIdentity.messageID(id)
        #expect(TrackingIdentity.id(from: header) == id.uuidString)
        #expect(TrackingIdentity.id(from: "<other@example.com>") == nil)
        #expect(TrackingIdentity.id(from: "<not-a-uuid@mail.averagehuman.app>") == nil)
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: me, name: "Me")
        try repo.recordTrackedMessage(id: id.uuidString, account: me)
        let sent = MailMessage(id: "sent", account: me, threadId: "thread", fromEmail: me, subject: "Same subject", messageIdHeader: header)
        let reply = MailMessage(id: "reply", account: me, threadId: "thread", fromEmail: "a@example.com", subject: "Same subject", messageIdHeader: "<reply@example.com>")
        try repo.upsert([sent, reply])
        #expect(repo.trackedMessageAccounts()[id.uuidString] == me)
        #expect(repo.trackedThread(id: id.uuidString, account: me)?.threadId == "thread")
        #expect(repo.trackedThread(id: UUID().uuidString, account: me) == nil)
        #expect(repo.trackedThread(id: id.uuidString, account: "wrong@example.com") == nil)
        let draft = Draft(from: me, to: "a@example.com", subject: "Test", body: "Hello")
        let raw = MIMEBuilder.rfc822(draft, fromName: "Me")
        #expect(raw.contains("Message-ID: " + TrackingIdentity.messageID(draft.id)))
    }

    @Test func somedayPersistsNeverSchedulesAndCanReturnOrReschedule() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {
            let repo = MailRepository(db: try Database(path: path))
            try repo.addAccount(email: me, name: "Me")
            try repo.upsert([.fixture(id: "someday")])
            try repo.snoozeSomeday(account: me, threadId: "someday", ifNoReply: false, now: now)
            #expect(repo.threads(ThreadQuery()).isEmpty)
            #expect(repo.threads(ThreadQuery(mailbox: .reminders)).first?.reminder?.isSomeday == true)
            #expect(repo.nextReminderDue() == nil)
            #expect(repo.dueReminders(at: .distantFuture).isEmpty)
        }
        let repo = MailRepository(db: try Database(path: path))
        let saved = try #require(repo.reminder(account: me, threadId: "someday"))
        #expect(saved.kind == .someday)
        try repo.wakeSnooze(saved, at: .distantFuture)
        #expect(repo.threads(ThreadQuery()).isEmpty)
        try repo.snooze(account: me, threadId: "someday", until: now.addingTimeInterval(3600), ifNoReply: false, now: now)
        #expect(repo.nextReminderDue() == now.addingTimeInterval(3600))
        #expect(repo.reminder(account: me, threadId: "someday")?.isSomeday == false)
        try repo.snoozeSomeday(account: me, threadId: "someday", ifNoReply: false, now: now)
        try repo.unsnooze(account: me, threadId: "someday")
        #expect(repo.reminder(account: me, threadId: "someday") == nil)
        #expect(repo.threads(ThreadQuery()).count == 1)
    }

    @Test func conditionalSomedaySettlesOnlyOnNewReply() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        var original = MailMessage.fixture(id: "someday")
        original.date = now.addingTimeInterval(-60)
        try repo.upsert([original])
        try repo.snoozeSomeday(account: me, threadId: "someday", ifNoReply: true, now: now)
        #expect(try repo.settleReminders() == 0)
        #expect(repo.nextReminderDue() == nil)
        var reply = MailMessage.fixture(id: "new-reply")
        reply.threadId = "someday"; reply.date = now.addingTimeInterval(60)
        try repo.upsert([reply])
        try repo.settleReminders()
        #expect(repo.reminder(account: me, threadId: "someday") == nil)
        #expect(repo.threads(ThreadQuery()).count == 1)
    }

}
