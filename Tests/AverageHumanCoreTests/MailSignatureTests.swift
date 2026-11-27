import Foundation
import Testing
@testable import AverageHumanCore

struct MailSignatureTests {
    @Test func insertsOnceBeforeQuotesAndSurvivesAI() {
        let signature = MailSignature(text: "Sam\nEngineer")
        var draft = Draft(from: "sam@example.com", body: "Hello\n\nSam\nEngineer")
        draft.signature = signature
        draft.quoted = "On Monday Alex wrote:\n> Hi"
        #expect(draft.fullBody == "Hello\n\nSam\nEngineer\n\nOn Monday Alex wrote:\n> Hi")
        draft.body = "Revised\n\nThank you,"
        #expect(draft.signature == signature)
        #expect(draft.fullBody == "Revised\n\nThank you,\n\nSam\nEngineer\n\nOn Monday Alex wrote:\n> Hi")
    }
    @Test func importedUnknownSignatureIsNotAppendedTo() {
        let prefs = SignaturePreferences(signature: .init(text: "Sam\nEngineer"))
        let unknown = Draft(from: "sam@example.com", body: "Hello\n\nOther signature", gmailDraftMessageId: "existing")
        let preserved = prefs.applying(to: unknown)
        #expect(preserved.signature == nil && preserved.body == unknown.body)
        let known = Draft(from: "sam@example.com", body: "Hello\n\nSam\nEngineer", gmailDraftMessageId: "existing")
        let split = prefs.applying(to: known)
        #expect(split.body == "Hello" && split.signature == prefs.signature)
        #expect(split.fullBody == known.body)
    }
    @Test func preferencesAreAccountScopedAndRespectReplyPolicy() {
        let name = "signature-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var prefs = SignaturePreferences(signature: .init(text: "Sam"))
        prefs.repliesAndForwards = false
        prefs.save(account: "SAM@example.com", defaults: defaults)
        let loaded = SignaturePreferences.load(account: "sam@example.com", name: "fallback", defaults: defaults)
        #expect(loaded.signature.text == "Sam")
        #expect(SignaturePreferences.load(account: "other@example.com", name: "Other", defaults: defaults).signature.text == "Other")
        #expect(loaded.applying(to: Draft(from: "sam@example.com")).signature != nil)
        #expect(loaded.applying(to: Draft(from: "sam@example.com", inReplyTo: "message")).signature == nil)
        #expect(loaded.applying(to: Draft(from: "sam@example.com", subject: "Fwd: subject")).signature == nil)
    }
    @Test func stripsOnlyExactTrailingIdentityLines() {
        let signature = MailSignature(text: "Best,\nSam\nEngineer", includesClosing: true)
        #expect(signature.cleanGeneratedBody("Ask Sam about the design.\n\nBest,\nSam", senderName: "Sam") == "Ask Sam about the design.")
        #expect(signature.cleanGeneratedBody("Please ask Sam", senderName: "Sam") == "Please ask Sam")
    }
    @Test func mimePreservesHTMLAndPlainAlternatives() {
        var draft = Draft(from: "sam@example.com", to: "alex@example.com", body: "Hello")
        let html = "<b>Sam</b><br><a href=\"https://example.com\">Website</a><img src=\"https://example.com/logo.png\">"
        draft.signature = MailSignature(text: "Sam\nWebsite", html: html)
        draft.quoted = "> Quoted message"
        let mime = MIMEBuilder.rfc822(draft, fromName: "Sam", boundary: "test")
        #expect(mime.contains("multipart/alternative"))
        let chunks = mime.components(separatedBy: "\r\n\r\n").compactMap { part -> String? in
            let encoded = part.components(separatedBy: "\r\n--").first ?? ""
            return Data(base64Encoded: encoded, options: .ignoreUnknownCharacters).flatMap { String(data: $0, encoding: .utf8) }
        }
        let rendered = chunks.first { $0.contains("<html>") }
        #expect(rendered?.contains(html) == true)
        #expect(chunks.contains(draft.fullBody.replacingOccurrences(of: "\n", with: "\r\n")))
        #expect(rendered?.range(of: html)?.lowerBound ?? "".startIndex < rendered?.range(of: "&gt; Quoted message")?.lowerBound ?? "".startIndex)
    }
    @Test(arguments: [AIProvider.openai, .anthropic, .gemini])
    func fixedSignatureIsExcludedFromAI(provider: AIProvider) throws {
        let client = WritingClient(configuration: .init(endpoint: provider.base, model: "test", apiKey: "key", provider: provider))
        let request = try client.request(instruction: "Improve", draft: "Hi", subject: "", context: "", managedSignature: true, signatureIncludesClosing: true)
        let encoded = String(data: request.httpBody!, encoding: .utf8)!
        #expect(encoded.contains("Never add, copy or change a sender name"))
        #expect(encoded.contains("Do not add a closing or sign-off"))
        #expect(!encoded.contains("followed on a new line by the known sender name"))
    }
}
