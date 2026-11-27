import Foundation
import Testing
@testable import AverageHumanCore

struct WritingVoiceTests {
    @Test func tenDistinctSentThreadsAccountScopedAndBounded() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: "me@example.com", name: "Me")
        try repo.addAccount(email: "other@example.com", name: "Other")
        func mail(_ id: String, thread: String? = nil, account: String = "me@example.com", time: Double, labels: Set<String> = [SystemLabel.sent], body: String = "My own words") -> MailMessage {
            MailMessage(id: id, account: account, threadId: thread ?? id, fromEmail: "alias@example.com", bodyText: body, date: Date(timeIntervalSince1970: time), labels: labels)
        }
        try repo.upsert((0..<15).map { mail("t\($0)", time: Double($0), body: String(repeating: "a", count: 2000)) } + [
            mail("latest", thread: "t14", time: 20, body: "Newest personal phrasing\n\nOn Monday, Alex wrote:\nOther person's wording"),
            mail("current", time: 40), mail("received", time: 50, labels: [SystemLabel.inbox]),
            mail("other-account", account: "other@example.com", time: 60),
            mail("trashed", time: 70, labels: [SystemLabel.sent, SystemLabel.trash]),
            mail("draft", time: 80, labels: [SystemLabel.sent, SystemLabel.draft])
        ])
        let samples = try repo.writingVoiceSamples(account: "me@example.com", excludingThread: "current")
        #expect(samples.count == 10)
        #expect(samples.map(\.threadId) == (5...14).reversed().map { "t\($0)" })
        #expect(samples.first?.text == "Newest personal phrasing")
        #expect(samples.allSatisfy { $0.text.count <= 1200 })
        #expect(!samples.contains { $0.text.contains("Other person's") })
        #expect(try repo.writingVoiceSamples(account: "empty@example.com").isEmpty)
    }
    @Test func removesQuotedAndForwardedTextWithoutRemovingOwnGreeting() {
        #expect(WritingVoice.ownText("Hi Alex,\nThanks!\n> Their message") == "Hi Alex,\nThanks!")
        #expect(WritingVoice.ownText("Agreed.\nOn Mon, Alex\nwrote:\nsecret") == "Agreed.")
        #expect(WritingVoice.ownText("收到，谢谢。\n在 周一，Alex 写道：\n别人内容") == "收到，谢谢。")
        #expect(WritingVoice.ownText("My reply\nFrom: Alex\nSent: Monday\nTheir reply") == "My reply")
        #expect(WritingVoice.ownText("---------- Forwarded message ----------\nSomeone else's writing").isEmpty)
    }
    @Test func styleExamplesAreSeparateBoundedReferencesForEveryProtocol() throws {
        for provider in [AIProvider.openai, .anthropic, .gemini] {
            let config = WritingConfiguration(endpoint: provider.base + "/chat/completions", model: "test-model", apiKey: "test-key", provider: provider)
            let req = try WritingClient(configuration: config).request(instruction: "Rewrite in my voice", draft: "Current draft", subject: "Current topic", context: "Current conversation facts", voiceSamples: (0..<12).map { "sample\($0):" + String(repeating: "x", count: 1300) })
            let data = try #require(req.httpBody)
            let text = String(decoding: data, as: UTF8.self)
            #expect(text.contains("Current conversation facts"))
            #expect(text.contains("sample9:"))
            #expect(!text.contains("sample10:"))
            #expect(!text.contains(String(repeating: "x", count: 1201)))
            #expect(text.contains("Never import their facts"))
            #expect(!text.contains("\"stream\":true"))
        }
    }
    @Test func currentContextCannotCrossAccounts() throws {
        let repo = MailRepository(db: try Database(path: ":memory:"))
        for account in ["me@example.com", "other@example.com"] { try repo.addAccount(email: account, name: "Me") }
        try repo.upsert([
            MailMessage(id: "one", account: "me@example.com", threadId: "same-id", fromEmail: "alex@example.com", bodyText: "Current situation"),
            MailMessage(id: "two", account: "other@example.com", threadId: "same-id", bodyText: "Other account private facts")
        ])
        let text = try repo.writingConversationContext(account: "me@example.com", threadId: "same-id")
        #expect(text.contains("Current situation"))
        #expect(!text.contains("Other account private facts"))
    }
}
