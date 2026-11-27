import Foundation
import Testing
@testable import AverageHumanCore
private typealias Tag = AverageHumanCore.Tag

@Suite("Split search rules")
struct SplitRuleTests {
    private func rule(_ query: String, name: String = "Rule", description: String = "", labels: [String] = [], all: Bool = false) -> Tag {
        Tag(name: name, description: description, colorIndex: 0, isSplit: true, splitOptions: .init(query: query, autoLabels: labels, matchAll: all))
    }
    @Test func ruleMembershipAndCountsUpdateWithoutAI() throws {
        let repo = try makeRepository()
        try repo.saveTags([rule("(from:alice@example.com OR to:feedback@example.com) AND subject:\"survey results\"")])
        try repo.upsert([
            .fixture(id: "a", from: "alice@example.com", subject: "Survey Results Q3"),
            .fixture(id: "b", from: "bob@example.com", subject: "Survey Results", to: "Feedback <feedback@example.com>"),
            .fixture(id: "c", from: "alice@example.com", subject: "Different subject"),
            .fixture(id: "d", account: "other@example.com", from: "alice@example.com", subject: "Survey Results")
        ])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 3)
        #expect(repo.splitCounts(account: "me@example.com").tags["Rule"] == 2)
        #expect(Set(repo.threads(ThreadQuery(account: "me@example.com", split: .tag("Rule"))).map(\.threadId)) == ["a", "b"])
        #expect(repo.splitCounts(account: nil).other == 1)
        try repo.saveTags([rule("from:bob@example.com")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        #expect(repo.splitCounts(account: nil).other == 3)
    }
    @Test func booleanPrecedenceQuotesNegationAndLiteralWildcards() throws {
        let repo = try makeRepository()
        try repo.upsert([.fixture(id: "a", from: "a@x.com", subject: "100% survey"), .fixture(id: "b", from: "b@x.com", subject: "Other"), .fixture(id: "c", from: "c@x.com", subject: "100X survey")])
        try repo.saveTags([rule("from:a@x.com OR from:b@x.com AND subject:survey")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        try repo.saveTags([rule("NOT from:b@x.com subject:\"100%\"")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        try repo.saveTags([rule("from: a@x.com -subject:other")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
    }
    @Test func ANDAndORCombineDescriptionClassificationWithRules() throws {
        let repo = try makeRepository()
        try repo.upsert([.fixture(id: "a", from: "a@x.com"), .fixture(id: "b", from: "b@x.com")])
        try repo.saveTags([rule("from:a@x.com", description: "AI criterion", all: true)])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == nil)
        try repo.setAutoTags(["Rule"], account: "me@example.com", messageId: "a")
        try repo.setAutoTags(["Rule"], account: "me@example.com", messageId: "b")
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        try repo.saveTags([rule("from:a@x.com", description: "AI criterion")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 2)
    }
    @Test func existingAutoLabelsAndConversationWideConditions() throws {
        let repo = try makeRepository()
        let ai = Tag(name: "Travel", description: "Trips", colorIndex: 0)
        try repo.saveTags([ai, rule("from:a@x.com AND to:feedback@x.com", labels: ["Travel"], all: true)])
        try repo.upsert([.fixture(id: "a", thread: "thread", from: "a@x.com"), .fixture(id: "b", thread: "thread", from: "b@x.com", to: "feedback@x.com")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == nil)
        try repo.setAutoTags(["Travel"], account: "me@example.com", messageId: "b")
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        #expect(repo.threads(ThreadQuery(split: .tag("Rule"))).first?.tags.contains("Rule") == true)
    }
    @Test func archiveAndRestoreRefreshRuleCounts() throws {
        let repo = try makeRepository()
        try repo.saveTags([rule("from:a@x.com")])
        try repo.upsert([.fixture(id: "a", from: "a@x.com")])
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        try repo.setLabels([], account: "me@example.com", messageId: "a")
        #expect(repo.splitCounts(account: nil).tags["Rule"] == nil)
        try repo.setLabels([SystemLabel.inbox], account: "me@example.com", messageId: "a")
        #expect(repo.splitCounts(account: nil).tags["Rule"] == 1)
        try repo.setLabels([SystemLabel.inbox, SystemLabel.trash], account: "me@example.com", messageId: "a")
        #expect(repo.splitCounts(account: nil).tags["Rule"] == nil)
    }

    @Test func invalidRulesAreRejectedWithoutReplacingSavedTags() throws {
        let repo = try makeRepository()
        try repo.saveTags([rule("from:a")])
        for query in ["from:", "from:a OR", "(to:b", "bcc:x", "body:secret", "from:\"unclosed", "from:a AND OR to:b"] {
            #expect(SplitDefinition.validationError(query) != nil)
            #expect(throws: (any Error).self) { try repo.saveTags([rule(query)]) }
        }
        #expect(repo.tags().first?.splitOptions?.query == "from:a")
    }
    @Test func hidingIsPerSplitAndSelectionRemainsReachable() {
        let always = Tag(name: "Always", description: "", colorIndex: 0, isSplit: true)
        let hidden = Tag(name: "Hidden", description: "", colorIndex: 1, isSplit: true, splitOptions: .init(hideWhenEmpty: true))
        #expect(InboxSplit.visible(tags: [always, hidden], counts: .init()) == [.tag("Always"), .other])
        #expect(InboxSplit.visible(tags: [always, hidden], counts: .init(tags: ["Hidden": 1])).contains(.tag("Hidden")))
        #expect(InboxSplit.visible(tags: [hidden], counts: .init(), selected: .tag("Hidden")).contains(.tag("Hidden")))
    }
    @Test func optionsRoundTripAndOldTagJSONStillDecodes() throws {
        let old = Data(#"{"name":"Old","description":"AI","colorIndex":0,"isSplit":true}"#.utf8)
        #expect(try JSONDecoder().decode(Tag.self, from: old).splitOptions == nil)
        let repo = try makeRepository()
        let tag = Tag(name: "Rule", description: "", colorIndex: 2, isSplit: true, splitOptions: .init(query: "from:a", autoLabels: ["Travel"], matchAll: true, hideWhenEmpty: true))
        try repo.saveTags([tag])
        #expect(repo.tags() == [tag])
    }
    @Test func disabledSplitStaysHiddenEvenWhenPreviouslySelected() {
        let disabled = Tag(name: "Disabled", description: "", colorIndex: 0, isSplit: false)
        let active = Tag(name: "Active", description: "", colorIndex: 1, isSplit: true)
        #expect(InboxSplit.visible(tags: [disabled, active], counts: .init(tags: ["Disabled": 5]), selected: .tag("Disabled")) == [.tag("Active"), .other])
    }

}
