import Foundation
import Testing
@testable import AverageHumanCore

struct ImportantSplitTests {
    @Test func defaultsClassifySignalsWithoutNetworkAndOtherIsExhaustive() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: "me@example.com", name: "Me")
        func mail(_ id: String, _ labels: Set<String>) -> MailMessage {
            MailMessage(id: id, account: "me@example.com", threadId: id, fromEmail: "sender@example.com", labels: labels.union([SystemLabel.inbox]))
        }
        try repo.upsert([
            mail("primary", ["CATEGORY_PERSONAL"]), mail("important", ["IMPORTANT"]),
            mail("starred-promo", ["STARRED", "CATEGORY_PROMOTIONS"]),
            mail("promo", ["IMPORTANT", "CATEGORY_PROMOTIONS"]), mail("unknown", []),
            mail("finance", []), mail("ordinary-label", [])
        ])
        try repo.toggleTag("Finance", account: "me@example.com", threadId: "finance")
        try repo.saveTags(repo.tags() + [Tag(name: "Plain label", description: "", colorIndex: 0)])
        try repo.toggleTag("Plain label", account: "me@example.com", threadId: "ordinary-label")
        #expect(Set(repo.threads(ThreadQuery(split: .tag("Important"))).map(\.threadId)) == ["primary", "important", "starred-promo", "finance"])
        #expect(Set(repo.threads(ThreadQuery(split: .other)).map(\.threadId)) == ["promo", "unknown", "ordinary-label"])
        #expect(repo.threads(ThreadQuery(search: SearchQuery.parse("label:Important"))).count == 4)
        let visible = InboxSplit.visible(tags: repo.tags(), counts: repo.splitCounts(account: nil))
        #expect(visible.first == .tag("Important"))
        #expect(!visible.contains(.everything))
        #expect(visible.last == .other)
        #expect(InboxSplit.visible(tags: [], counts: .init()) == [.other])
        // Removing an enabled split returns its conversations to Other instead of losing them.
        try repo.saveTags(repo.tags().filter { $0.name != "Important" })
        #expect(repo.threads(ThreadQuery(split: .other)).count == 7)
    }
    @Test func migrationAddsImportantOnceAndPreservesCustomDefinition() throws {
        let db = try Database(path: ":memory:")
        let repo = MailRepository(db: db)
        try repo.saveTags(repo.tags().filter { $0.name != "Important" })
        try db.run("PRAGMA user_version = 12")
        try Schema.migrate(db)
        #expect(repo.tags().filter { $0.name == "Important" }.count == 1)
        #expect(repo.tags().first?.splitOptions?.query == Tag.important.splitOptions?.query)
        try Schema.migrate(db)
        #expect(repo.tags().filter { $0.name == "Important" }.count == 1)
        let custom = Tag(name: "Important", description: "My custom definition", colorIndex: 2, isSplit: true, splitOptions: .init(query: "from:boss@example.com"))
        try repo.saveTags([custom])
        try db.run("PRAGMA user_version = 12")
        try Schema.migrate(db)
        #expect(repo.tags() == [custom])
    }
}
