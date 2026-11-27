import Foundation
import Testing
@testable import AverageHumanCore

struct WritingRevisionTests {
    @Test func appliesWholeBodyAndUnicodeSelection() throws {
        #expect(try WritingRevision.applying("Hello\n\nBest,\nSam", to: "Draft", expected: "Draft", selection: nil) == "Hello\n\nBest,\nSam")
        let draft = "Hi 👋，你好！"
        let range = NSRange(draft.range(of: "你好")!, in: draft)
        #expect(try WritingRevision.applying("早上好", to: draft, expected: draft, selection: range) == "Hi 👋，早上好！")
    }
    @Test func protectsEditsAndRejectsInvalidOutput() {
        #expect(throws: WritingError.self) { try WritingRevision.applying("AI", to: "User edit", expected: "Draft", selection: nil) }
        #expect(throws: WritingError.self) { try WritingRevision.applying(" \n ", to: "Draft", expected: "Draft", selection: nil) }
        #expect(throws: WritingError.self) { try WritingRevision.applying("AI", to: "Draft", expected: "Draft", selection: NSRange(location: 100, length: 4)) }
    }
    @Test(arguments: [AIProvider.openai, .anthropic, .gemini])
    func closingInstructionsRespectScope(provider: AIProvider) throws {
        let client = WritingClient(configuration: .init(endpoint: provider.base, model: "test-model", apiKey: "test-key", provider: provider))
        for whole in [true, false] {
            let request = try client.request(instruction: "Write a reply", draft: "Hello", subject: "Meeting", context: "Thursday works.", wholeMessage: whole, senderName: "Sam")
            let payload = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let system: String
            switch provider {
            case .anthropic: system = try #require(payload["system"] as? String)
            case .gemini:
                let instruction = try #require(payload["systemInstruction"] as? [String: Any])
                system = try #require((instruction["parts"] as? [[String: String]])?.first?["text"])
            default: system = try #require((payload["messages"] as? [[String: String]])?.first?["content"])
            }
            #expect(system.contains(whole ? "Include a natural closing" : "Rewrite only the selected fragment"))
            #expect(!system.contains(whole ? "Rewrite only the selected fragment" : "Include a natural closing"))
            let encoded = String(data: request.httpBody!, encoding: .utf8)!
            #expect(encoded.contains("Sam") && encoded.contains("Thursday works."))
        }
    }
}
