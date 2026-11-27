import Testing
@testable import AverageHumanCore

@Suite("SearchQuery")
struct SearchQueryTests {
    @Test func blankInputIsNil() {
        #expect(SearchQuery.parse("") == nil)
        #expect(SearchQuery.parse("   ") == nil)
    }

    @Test func parsesOperatorsAndFreeText() throws {
        let query = try #require(SearchQuery.parse("from:anna to:ben tag:Receipt is:unread is:starred in:sent account:work invoice 2024"))
        #expect(query.from == ["anna"])
        #expect(query.to == ["ben"])
        #expect(query.tags == ["Receipt"])
        #expect(query.isUnread == true)
        #expect(query.isStarred == true)
        #expect(query.mailbox == .sent)
        #expect(query.accounts == ["work"])
        #expect(query.terms == ["invoice", "2024"])
    }

    @Test func keepsQuotedPhrasesTogether() throws {
        let query = try #require(SearchQuery.parse("from:\"Jane Doe\" \"board meeting\""))
        #expect(query.from == ["Jane Doe"])
        #expect(query.terms == ["board meeting"])
    }

    @Test func unknownOperatorsAreTreatedAsText() throws {
        let query = try #require(SearchQuery.parse("https://example.com unknown:hi is:weird in:nowhere"))
        #expect(query.terms == ["https://example.com", "unknown:hi", "is:weird", "in:nowhere"])
    }

    @Test func mailboxAliases() {
        #expect(SearchQuery.parse("in:anywhere")?.mailbox == .all)
        #expect(SearchQuery.parse("in:inbox")?.mailbox == .inbox)
        #expect(SearchQuery.parse("in:Trash")?.mailbox == .trash)
        #expect(SearchQuery.parse("is:read")?.isUnread == false)
    }

    @Test func ftsExpressionQuotesEachTermAsAPrefix() {
        #expect(SearchQuery.parse("invoice acme")?.ftsExpression == "\"invoice\"* \"acme\"*")
        #expect(SearchQuery.parse("from:anna")?.ftsExpression == nil)
        #expect(SearchQuery.parse("say \"hi\"")?.ftsExpression == "\"say\"* \"hi\"*")
    }

    @Test func searchingOverridesTheSelectedMailbox() {
        #expect(ThreadQuery(mailbox: .inbox).effectiveMailbox == .inbox)
        #expect(ThreadQuery(mailbox: .inbox, search: SearchQuery.parse("x")).effectiveMailbox == .all)
        #expect(ThreadQuery(mailbox: .inbox, search: SearchQuery.parse("x in:trash")).effectiveMailbox == .trash)
    }
}

@Suite("InboxSplit")
struct InboxSplitTests {
    let tags = [
        Tag(name: "Needs Reply", description: "", colorIndex: 0, isSplit: true),
        Tag(name: "Receipt", description: "", colorIndex: 1, isSplit: true),
        Tag(name: "Travel", description: "", colorIndex: 2, isSplit: true),
        Tag(name: "Finance", description: "", colorIndex: 3, isSplit: false),
    ]

    private var configured: [InboxSplit] { [.tag("Needs Reply"), .tag("Receipt"), .tag("Travel"), .other] }

    @Test func configuredTabsStayVisibleInSavedOrder() {
        #expect(InboxSplit.visible(tags: tags, counts: SplitCounts()) == configured)
        #expect(InboxSplit.visible(tags: tags, counts: SplitCounts(total: 9, tags: ["Travel": 1], other: 8)) == configured)
    }

    @Test func disabledTabsStayHiddenWhileSelected() {
        #expect(InboxSplit.visible(tags: tags, counts: SplitCounts(tags: ["Finance": 2])) == configured)
        #expect(InboxSplit.visible(tags: tags, counts: SplitCounts(), selected: .tag("Finance")) == configured)
    }

    @Test func classificationDoesNotReorderOrRemoveNavigation() {
        let before = InboxSplit.visible(tags: tags, counts: SplitCounts(total: 10, other: 10))
        let after = InboxSplit.visible(tags: tags, counts: SplitCounts(total: 10, tags: ["Receipt": 10]), selected: .tag("Receipt"))
        #expect(before == after)
        #expect(InboxSplit.visible(tags: [], counts: SplitCounts()) == [.other])
    }

    @Test func countsPerSplit() {
        let counts = SplitCounts(total: 5, tags: ["Receipt": 2], other: 1)
        #expect(counts.count(for: .everything) == 5)
        #expect(counts.count(for: .tag("Receipt")) == 2)
        #expect(counts.count(for: .tag("Travel")) == 0)
        #expect(counts.count(for: .other) == 1)
        #expect(InboxSplit.tag("Receipt").title == "Receipt")
    }
}
