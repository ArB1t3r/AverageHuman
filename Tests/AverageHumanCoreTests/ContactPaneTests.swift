import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Contact pane")
struct ContactPaneTests {
    @Test func exactParticipantsRecentThreadsAndAccountIsolation() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        let me = "me@example.com", other = "other@example.com", person = "ann@example.com"
        try repo.addAccount(email: me, name: "Me")
        try repo.addAccount(email: other, name: "Other")
        func message(_ id: String, _ time: Double, sender: String = "ann@example.com", recipient: String = "me@example.com", account: String = "me@example.com", thread: String? = nil, labels: Set<String> = []) -> MailMessage {
            MailMessage(id: id, account: account, threadId: thread ?? id, fromName: "Ann", fromEmail: sender, to: recipient,
                        subject: id, date: Date(timeIntervalSince1970: time), labels: labels)
        }
        try repo.upsert([
            message("old", 1), message("recent", 10), message("same-thread", 11, thread: "recent"),
            message("outgoing", 12, sender: me, recipient: "Ann <ANN@example.com>"),
            message("unrelated", 20, sender: me, recipient: "Joann <joann@example.com>"),
            message("display-name", 21, sender: me, recipient: "\"ann@example.com\" <someone@example.com>"),
            message("trashed", 22, labels: [SystemLabel.trash]),
            message("spam", 23, labels: [SystemLabel.spam]),
            message("draft", 24, labels: [SystemLabel.draft]),
            message("other-account", 25, account: other), message("newest", 15), message("fifth", 0)
        ])
        let snapshot = try #require(try repo.contactPane(account: me, threadId: "recent"))
        #expect(snapshot.contact.email == person)
        #expect(snapshot.threads.map(\.threadId) == ["newest", "outgoing", "recent", "old"])
        let sent = try #require(try repo.contactPane(account: me, threadId: "outgoing"))
        #expect(sent.contact.email == "ANN@example.com")
        #expect(sent.threads.map(\.threadId) == snapshot.threads.map(\.threadId))
        #expect(try repo.contactPane(account: me, threadId: "missing") == nil)
    }

    @Test func paginationHandlesLargeConversationsAndEqualTimestamps() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: "me@example.com", name: "Me")
        let rows = (0..<150).map { i in
            MailMessage(id: String(format: "%03d", i), account: "me@example.com", threadId: i < 140 ? "large" : "t\(i)",
                        fromEmail: "ann@example.com", date: Date(timeIntervalSince1970: i < 140 ? 100 : 1))
        }
        try repo.upsert(rows)
        let pane = try #require(try repo.contactPane(account: "me@example.com", threadId: "large"))
        #expect(pane.threads.count == 4)
        #expect(pane.threads.first?.threadId == "large")
        #expect(Set(pane.threads.map(\.threadId)).count == 4)
    }
}
