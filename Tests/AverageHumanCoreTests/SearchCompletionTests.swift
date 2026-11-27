import Foundation
import Testing
@testable import AverageHumanCore

struct SearchCompletionTests {
    private let contacts = [Contact(name: "Matthew Guthrie", email: "matthew@example.com", score: 10), Contact(name: "Project Advisor", email: "projectadvisor@tesla.com", score: 5), Contact(name: "Zoom", email: "no-reply@zoom.us", score: 1)]
    private func suggest(_ text: String, history: [String] = []) -> [SearchSuggestion] {
        SearchCompletion.suggestions(text, contacts: contacts, tags: ["Needs Reply", "Travel"], accounts: ["me@example.com"], history: history)
    }
    @Test func peopleAndAutomatedSenders() {
        #expect(suggest("mat").first?.query == "matthew@example.com ")
        #expect(suggest("from:mat").first?.query == "from:matthew@example.com ")
        #expect(suggest("to:project").first?.query == "to:projectadvisor@tesla.com ")
        #expect(suggest("cc:mat").first?.query == "cc:matthew@example.com ")
        #expect(suggest("from:zoom").first?.query == "from:no-reply@zoom.us ")
    }
    @Test func combinationsAndQuotedLabels() {
        #expect(suggest("from:matthew@example.com has:").first?.query == "from:matthew@example.com has:attachment ")
        #expect(suggest("subject:\"survey results\" label:Need").first?.query == "subject:\"survey results\" label:\"Needs Reply\" ")
        #expect(suggest("label:\"Needs R").first?.query == "label:\"Needs Reply\" ")
        #expect(suggest("account:me").first?.query == "account:me@example.com ")
        #expect(suggest("is:u").first?.query == "is:unread ")
        #expect(suggest("zzzzzzz").isEmpty)
    }
    @Test func recentHistoryAndValidFilters() {
        #expect(suggest("", history: ["invoice"]).first?.query == "invoice")
        #expect(suggest("inv", history: ["invoice", "travel"]).first?.query == "invoice")
        for prefix in ["is:", "has:", "in:"] {
            for item in suggest(prefix) { #expect(SearchQuery.parse(item.query)?.terms.isEmpty == true) }
        }
        #expect(suggest(String(repeating: "a", count: 5000)).isEmpty)
    }
    @Test func completedQueriesActuallyFindMessages() throws {
        let repo = try makeRepository()
        try repo.upsert([.fixture(id: "one", from: "matthew@example.com", subject: "Survey results Q3"), .fixture(id: "two", from: "other@example.com", subject: "Other subject")])
        let completed = suggest("from:mat").first!.query + "subject:\"survey results\""
        #expect(repo.threads(ThreadQuery(search: SearchQuery.parse(completed))).map(\.threadId) == ["one"])
        #expect(repo.threads(ThreadQuery(search: SearchQuery.parse("subject:Other"))).map(\.threadId) == ["two"])
        #expect(SearchQuery.parse("cc:team@example.com")?.cc == ["team@example.com"])
    }
    @Test func cachedCompletionRemainsFast() {
        let many = (0..<10_000).map { Contact(name: "Person \($0)", email: "person\($0)@example.com", score: Double($0)) }
        let elapsed = ContinuousClock().measure {
            for _ in 0..<20 { _ = SearchCompletion.suggestions("from:person999", contacts: many, tags: [], accounts: [], history: []) }
        }
        #expect(elapsed < .seconds(1))
    }
}
