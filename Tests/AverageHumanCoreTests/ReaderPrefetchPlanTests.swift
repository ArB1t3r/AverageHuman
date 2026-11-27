import Foundation
import Testing
@testable import AverageHumanCore

struct ReaderPrefetchPlanTests {
    @Test func bodyReadsAreBoundedAndAccountScopedWithoutChangingReadState() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: "a@example.com", name: "A")
        try repo.addAccount(email: "b@example.com", name: "B")
        let messages = (0..<100).map { index in
            MailMessage(id: String(index), account: "a@example.com", threadId: "thread",
                        bodyText: "Body", date: Date(timeIntervalSince1970: Double(index)),
                        labels: index == 99 ? [] : [SystemLabel.unread])
        }
        try repo.upsert(messages + [
            MailMessage(id: "draft", account: "a@example.com", threadId: "thread", date: Date(), labels: [SystemLabel.draft]),
            MailMessage(id: "foreign", account: "b@example.com", threadId: "thread", date: Date(), labels: [])
        ])
        let result = repo.readerPrefetchMessages(account: "a@example.com", threadId: "thread")
        #expect(result.map(\.id) == ["99", "0", "1"])
        #expect(repo.message(account: "a@example.com", id: "0")?.isUnread == true)
        #expect(repo.readerPrefetchMessages(account: "b@example.com", threadId: "thread").map(\.id) == ["foreign"])
    }
    @Test func splitEntryWarmsFirstSix() {
        #expect(ReaderPrefetchPlan.indices(count: 100, selected: 0, reading: false) == [0,1,2,3,4,5])
    }
    @Test func readingPrioritizesNextSixThenPreviousTwo() {
        #expect(ReaderPrefetchPlan.indices(count: 100, selected: 3, reading: true) == [3,4,5,6,7,8,9,2,1])
    }
    @Test func boundariesDoNotDuplicateOrExceedAvailableMail() {
        #expect(ReaderPrefetchPlan.indices(count: 0, selected: 0, reading: true).isEmpty)
        #expect(ReaderPrefetchPlan.indices(count: 2, selected: 2, reading: true).isEmpty)
        #expect(ReaderPrefetchPlan.indices(count: 2, selected: 1, reading: true) == [1,0])
        #expect(ReaderPrefetchPlan.indices(count: 1, selected: 0, reading: true) == [0])
    }
}
