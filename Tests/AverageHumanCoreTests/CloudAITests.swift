import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Cloud AI configuration and protocols")
struct CloudAITests {
    @Test func sharingReferencesTheKeyAndPreservesIndependentWriting() throws {
        let name = "cloud-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let secrets = MemorySecretStore()
        try secrets.setString("original", for: "writing.apiKey")
        try secrets.setString("shared", for: AIProvider.anthropic.keyName)
        defaults.set("custom-model", forKey: "writing.model")
        defaults.set("https://custom.example/v1/chat/completions", forKey: "writing.endpoint")
        defaults.set("anthropic", forKey: "tagging.provider")
        defaults.set("classifier", forKey: AIProvider.anthropic.modelKey)
        #expect(WritingConfiguration.load(defaults: defaults, secrets: secrets).apiKey == "original")
        defaults.set(true, forKey: "writing.useClassificationKey")
        var config = WritingConfiguration.load(defaults: defaults, secrets: secrets)
        #expect(config.provider == .anthropic && config.apiKey == "shared" && config.model == "classifier")
        defaults.set("writer", forKey: "writing.sharedModel.anthropic")
        try secrets.setString("rotated", for: AIProvider.anthropic.keyName)
        config = WritingConfiguration.load(defaults: defaults, secrets: secrets)
        #expect(config.apiKey == "rotated" && config.model == "writer")
        defaults.set("new-classifier", forKey: AIProvider.anthropic.modelKey)
        config = WritingConfiguration.load(defaults: defaults, secrets: secrets)
        #expect(config.model == "writer")
        let request = try WritingClient(configuration: config).request(instruction: "Shorten", draft: "Test", subject: "Test", context: "")
        let payload = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(payload["model"] as? String == "writer")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "rotated")
        #expect(defaults.string(forKey: AIProvider.anthropic.modelKey) == "new-classifier")
        defaults.set(false, forKey: "writing.useClassificationKey")
        config = WritingConfiguration.load(defaults: defaults, secrets: secrets)
        #expect(config.provider == nil && config.apiKey == "original" && config.model == "custom-model")
        #expect(defaults.string(forKey: "tagging.engine") == nil)
    }
    @Test(arguments: AIProvider.allCases) func sharedWritingUsesNativeHostAndProtocol(provider: AIProvider) throws {
        let config = WritingConfiguration(endpoint: "https://wrong.example", model: "test-model", apiKey: "test-key", provider: provider)
        let request = try WritingClient(configuration: config).request(instruction: "Shorten", draft: "Draft", subject: "Subject", context: "")
        #expect(request.url?.host == URL(string: provider.base)?.host)
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        switch provider {
        case .anthropic:
            #expect(request.url?.path.hasSuffix("/messages") == true)
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(body["system"] is String && body["max_tokens"] is Int)
        case .gemini:
            #expect(request.url?.path.contains(":generateContent") == true)
            #expect(request.url?.query == nil)
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(body["contents"] != nil && body["systemInstruction"] != nil)
        default:
            #expect(request.url?.path.hasSuffix("/chat/completions") == true)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            #expect(body["stream"] as? Bool == false)
        }
    }
    @Test func nativeStreamingHandlesTextThinkingCompletionAndTruncation() throws {
        #expect(try WritingClient.chunk(from: #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello"}}"#).text == "Hello")
        #expect(try WritingClient.chunk(from: #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"private"}}"#).text == nil)
        #expect(try WritingClient.chunk(from: #"data: {"type":"message_stop"}"#).complete)
        let gemini = try WritingClient.chunk(from: #"data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"private"},{"text":"Final"}]},"finishReason":"STOP"}]}"#)
        #expect(gemini.text == "Final" && gemini.complete)
        #expect(throws: WritingError.self) { try WritingClient.chunk(from: #"data: {"candidates":[{"finishReason":"MAX_TOKENS"}]}"#) }
        #expect(throws: WritingError.self) { try WritingClient.chunk(from: #"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#) }
        #expect(throws: WritingError.self) { try WritingClient.chunk(from: #"data: {"choices":[{"finish_reason":"length"}]}"#) }
    }
    @Test(arguments: AIProvider.allCases) func classifiersUseNativeResponses(provider: AIProvider) async throws {
        let json: String
        switch provider {
        case .anthropic: json = #"{"content":[{"type":"text","text":"Newsletter"}]}"#
        case .gemini: json = #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"ignore"},{"text":"Newsletter"}]}}]}"#
        default: json = #"{"choices":[{"message":{"content":"Newsletter"}}]}"#
        }
        let transport = StubTransport([.init(200, json)])
        let result = try await CloudTagModel(provider: provider, model: "gpt-5-test", apiKey: "test", transport: transport).complete(system: "Classify", prompt: "Sample email")
        #expect(result == "Newsletter")
        let request = try #require(transport.recorded.first)
        #expect(request.url?.host == URL(string: provider.base)?.host)
        if provider == .openai {
            let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            #expect(body["max_completion_tokens"] != nil && body["temperature"] == nil)
        }
    }
    @Test func catalogFallbackDoesNotForwardKeyAndCaches() async throws {
        let transport = StubTransport([.init(401), .init(200, #"{"openai":{"models":{"gpt-test":{"id":"gpt-test","name":"Test","modalities":{"input":["text"],"output":["text"]}}}}}"#)])
        let catalog = AIModelCatalog(transport: transport)
        let first = try await catalog.list(provider: .openai, key: "private-key")
        #expect(first.source == "models.dev" && first.models.first?.id == "gpt-test")
        #expect(first.note?.contains("401") == true)
        #expect(transport.recorded[1].value(forHTTPHeaderField: "Authorization") == nil)
        _ = try await catalog.list(provider: .openai, key: "private-key")
        #expect(transport.recorded.count == 2)
    }
    @Test func catalogSeparatesAccountsAndFiltersModels() async throws {
        let transport = StubTransport([.init(200, #"{"data":[{"id":"gpt-a"},{"id":"gpt-image-1"}]}"#), .init(200, #"{"data":[{"id":"gpt-b"}]}"#)])
        let catalog = AIModelCatalog(transport: transport)
        #expect(try await catalog.list(provider: .openai, key: "a").models.map(\.id) == ["gpt-a"])
        #expect(try await catalog.list(provider: .openai, key: "b").models.map(\.id) == ["gpt-b"])
        #expect(transport.recorded.count == 2)
    }
    @Test(arguments: AIProvider.allCases) func writingReturnsCompleteText(provider: AIProvider) async throws {
        let response: String
        switch provider {
        case .anthropic: response = #"{"stop_reason":"end_turn","content":[{"type":"text","text":"Complete draft"}]}"#
        case .gemini: response = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"thought":true,"text":"hidden"},{"text":"Complete draft"}]}}]}"#
        default: response = #"{"choices":[{"finish_reason":"stop","message":{"content":"Complete draft"}}]}"#
        }
        let transport = StubTransport([.init(200, response)])
        let client = WritingClient(configuration: .init(endpoint: provider.base, model: "test", apiKey: "test", provider: provider))
        #expect(try await client.generate(instruction: "Write", draft: "", subject: "", context: "", transport: transport) == "Complete draft")
        #expect(transport.recorded.count == 1)
    }
    @Test func truncatedWritingCannotBeApplied() async {
        let transport = StubTransport([.init(200, #"{"choices":[{"finish_reason":"length","message":{"content":"Partial"}}]}"#)])
        let client = WritingClient(configuration: .init(endpoint: "https://example.com", model: "test", apiKey: "test"))
        await #expect(throws: WritingError.self) { try await client.generate(instruction: "Write", draft: "", subject: "", context: "", transport: transport) }
    }
    @Test(arguments: ["gpt-4.1-mini", "gpt-5.4-mini", "gpt-6.1-terra", "gpt-12-future", "o4-mini"])
    func openAIParametersDoNotDependOnModelGeneration(model: String) async throws {
        let transport = StubTransport([.init(200, #"{"choices":[{"message":{"content":"Newsletter"}}]}"#)])
        _ = try await CloudTagModel(provider: .openai, model: model, apiKey: "test", transport: transport).complete(system: "Classify", prompt: "Sample")
        let request = try #require(transport.recorded.first)
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["max_completion_tokens"] as? Int == 2048)
        #expect(body["max_tokens"] == nil && body["temperature"] == nil)
        #expect(body["model"] as? String == model)
    }
    @Test func errorsExplainRejectedParameterWithoutEchoingSensitiveMessages() {
        let data = Data(#"{"error":{"code":"unsupported_parameter","param":"max_tokens","message":"private email sk-secret"}}"#.utf8)
        let description = AIRequestFailure.error(provider: "OpenAI", status: 400, data: data).localizedDescription
        #expect(description.contains("unsupported_parameter") && description.contains("max_tokens"))
        #expect(!description.contains("private email") && !description.contains("sk-secret"))
        #expect(!description.contains("quota"))
    }
    @Test func missingKeyDoesNotSendClassification() async {
        let transport = StubTransport([])
        await #expect(throws: WritingError.self) {
            try await CloudTagModel(provider: .openai, model: "test", apiKey: "", transport: transport).complete(system: "Classify", prompt: "Mail")
        }
        #expect(transport.recorded.isEmpty)
    }
}
