import AverageHumanCore
import SwiftUI

struct WritingSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("writing.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("writing.model") private var model = ""
    @State private var key = ""
    @AppStorage("writing.useClassificationKey") private var shared = false
    @State private var sharedModel = ""
    @State private var sharedKey = ""
    @State private var catalogRevision = 0
    @State private var models: AIModelListing?
    private var sharedProvider: AIProvider { AIProvider(rawValue: store.defaults.string(forKey: "tagging.provider") ?? "") ?? .openai }
    @State private var status = ""
    @AppStorage("writing.voice") private var voice = ""
    var body: some View {
        Form {
            Section("AI writing") {
                Toggle("Use the cloud classification provider and API key", isOn: $shared)
                if shared {
                    Text(sharedProvider.title + " · shared with Intelligence")
                    SecureField("Shared API key", text: $sharedKey)
                        .textFieldStyle(.roundedBorder)
                    Button("Save shared API key") {
                        do {
                            let clean = AIProvider.cleanKey(sharedKey)
                            _ = try sharedProvider.request(path: "/models", key: clean)
                            try store.secrets.setString(clean, for: sharedProvider.keyName)
                            sharedKey = clean
                            status = "Shared key saved for " + sharedProvider.title
                            catalogRevision += 1
                        } catch { status = error.localizedDescription }
                    }
                    .disabled(AIProvider.cleanKey(sharedKey).isEmpty)
                    Text("You can enter the key here or in Intelligence. Both use the same saved key. The writing model below is independent of the classification model; changing either model does not change the other. Saving a key here does not start mailbox classification.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("Writing model ID", text: $sharedModel)
                        .onChange(of: sharedModel) { value in
                            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                store.defaults.set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "writing.sharedModel." + sharedProvider.rawValue)
                            }
                        }
                    if let models {
                        Menu("Choose writing model") {
                            ForEach(models.models) { option in Button(option.label) { sharedModel = option.id } }
                        }
                        Text("Model list: " + models.source).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Uses the provider saved in Intelligence, even when classification is local or off. Sending a writing request does not enable cloud classification.").font(.caption).foregroundStyle(.secondary)
                } else {
                TextField("Chat Completions URL", text: $endpoint)
                TextField("Model", text: $model, prompt: Text("Your provider's model ID"))
                SecureField("API key", text: $key)
                Button("Save API key to Keychain") {
                    do { try store.secrets.setString(key, for: "writing.apiKey"); status = "Saved" }
                    catch { status = error.localizedDescription }
                }
                }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
            SignatureSettingsSection()
            Section("My voice") {
                TextField("Describe your writing style", text: $voice, axis: .vertical).lineLimit(3...5)
                Text("Optional guidance. Rewrite in my voice also learns from up to 10 recent sent conversations in the selected account.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("Press ⌘J while composing to write, shorten, polish, or translate. Completed suggestions appear selected in your email body. You can keep editing or undo the rewrite.")
                Text("Writing runs only when you request it. Rewrite in my voice sends excerpts from up to 10 recent locally cached sent conversations, plus the current conversation, to your selected writing provider. All writing actions include the current conversation context when available. Keys stay in Keychain.")
            }.font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onAppear {
            key = store.secrets.string(for: "writing.apiKey") ?? ""
            sharedKey = store.secrets.string(for: sharedProvider.keyName) ?? ""
            sharedModel = store.defaults.string(forKey: "writing.sharedModel." + sharedProvider.rawValue) ?? store.defaults.string(forKey: sharedProvider.modelKey) ?? sharedProvider.fallback[0]
        }
        .onChange(of: shared) { _ in
            status = ""
            sharedKey = store.secrets.string(for: sharedProvider.keyName) ?? ""
        }
        .task(id: "\(shared)-\(catalogRevision)") {
            guard shared else { return }
            models = try? await AIModelCatalog.shared.list(provider: sharedProvider, key: store.secrets.string(for: sharedProvider.keyName) ?? "", force: catalogRevision > 0)
        }
    }
}

struct WritingPanel: View {
    @EnvironmentObject private var store: AppStore
    @Binding var bodyText: String
    let subject: String
    let quote: String
    let account: String
    let threadId: String?
    let selection: NSRange?
    let signature: MailSignature?
    let managedSignature: Bool
    let preview: () -> Void
    let close: () -> Void
    @Binding var running: Bool
    @AppStorage("writing.voice") private var voice = ""
    @AppStorage("writing.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("writing.model") private var model = ""
    @State private var voiceCount: Int?
    @State private var displayModel = ""
    @State private var instruction = ""
    @State private var lastApplied: String?
    @State private var initialBody = ""
    @State private var original = ""
    @State private var error: String?
    @State private var finished = false
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool
    private let actions = ["Improve writing", "Fix spelling and grammar", "Shorten", "Lengthen", "Simplify", "Rewrite in my voice"]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                TextField(bodyText.isEmpty ? "What would you like to say?" : "Describe how to edit the text", text: $instruction)
                    .textFieldStyle(.plain).font(.system(size: 14)).focused($focused)
                    .onSubmit(generate).disabled(running)
                if running {
                    ProgressView().controlSize(.small)
                    Button { task?.cancel() } label: { Image(systemName: "stop.fill").font(.system(size: 10)).frame(width: 28, height: 28) }
                        .buttonStyle(WritingActionStyle()).help("Stop generation").accessibilityLabel("Stop generation")
                } else {
                    Button(action: generate) {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                    }.buttonStyle(WritingActionStyle(selected: true))
                        .disabled(instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Generate · Return").accessibilityLabel("Generate")
                }
                Button { task?.cancel(); close() } label: {
                    Image(systemName: "xmark").font(.system(size: 11)).frame(width: 24, height: 28)
                }.buttonStyle(.quiet).help("Close AI writing").accessibilityLabel("Close AI writing")
            }.padding(.vertical, 4)

            if !bodyText.isEmpty || finished {
                FlowLayout(spacing: 6) {
                    if finished {
                        Button(action: close) { Text("Done").font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7) }.buttonStyle(WritingActionStyle(selected: true)).disabled(running)
                        Button {
                            guard bodyText == lastApplied else { return }
                            bodyText = original; lastApplied = nil; finished = false; preview()
                        } label: { Text("Undo").font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7) }.buttonStyle(WritingActionStyle()).disabled(running || bodyText != lastApplied)
                        Button(action: generate) { Text("Retry").font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7) }.buttonStyle(WritingActionStyle()).disabled(running)
                    }
                    ForEach(actions, id: \.self) { action in
                        Button { instruction = action; generate() } label: {
                            Text(action).font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 7)
                        }.buttonStyle(WritingActionStyle(selected: instruction == action || (instruction.isEmpty && action == "Improve writing")))
                            .disabled(running)
                    }
                }
            }
            if running || voiceCount != nil {
                HStack {
                    if running { Text(instruction == "Rewrite in my voice" ? "Rewriting in your voice…" : "Writing…") }
                    else if let voiceCount { Text("Style from \(voiceCount) recent sent conversations") }
                    Spacer()
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(focused ? 0.65 : 0.3), lineWidth: 1))
        .onAppear { initialBody = bodyText; displayModel = WritingConfiguration.load(defaults: store.defaults, secrets: store.secrets).model; DispatchQueue.main.async { focused = true } }
        .onChange(of: account) { task?.cancel(); lastApplied = nil; finished = false; voiceCount = nil; initialBody = bodyText }
        .onDisappear { task?.cancel() }
    }
    private func generate() {
        guard !running, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let config = WritingConfiguration.load(defaults: store.defaults, secrets: store.secrets)
        do { _ = try config.validatedURL() } catch { self.error = error.localizedDescription; return }
        let selectedRange = !finished && bodyText == initialBody ? selection : nil
        let range = selectedRange == NSRange(location: 0, length: bodyText.utf16.count) ? nil : selectedRange
        let expected = bodyText
        error = nil
        if let range, Range(range, in: expected) == nil { error = "Select the text again before rewriting."; return }
        running = true
        let selected = range.flatMap { Range($0, in: bodyText) }.map { String(bodyText[$0]) }
        let source = selected ?? bodyText
        let myVoice = instruction == "Rewrite in my voice"
        let senderName = store.account(for: account)?.name ?? ""
        let prompt = myVoice ? "Rewrite in my voice, learning style only from the sent examples. Fit the current conversation and preserve the draft's meaning. Optional user style guidance: " + voice : instruction
        let repo = store.repo, selectedAccount = account, currentThread = threadId
        let fallbackContext = quote
        voiceCount = nil
        task = Task { @MainActor in
            defer { running = false }
            do {
                let references = try await Task.detached(priority: .userInitiated) {
                    let samples = myVoice ? try repo.writingVoiceSamples(account: selectedAccount, excludingThread: currentThread) : []
                    let context = try currentThread.map { try repo.writingConversationContext(account: selectedAccount, threadId: $0) } ?? fallbackContext
                    return (samples, context.isEmpty ? fallbackContext : context)
                }.value
                try Task.checkCancellation()
                if myVoice {
                    voiceCount = references.0.count
                    guard !references.0.isEmpty || !voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw WritingError.message("No recent sent writing is cached for this account yet. Sync sent mail, or add optional style guidance in Settings → Writing.")
                    }
                }
                let result = try await WritingClient(configuration: config).generate(instruction: prompt, draft: source, subject: subject, context: references.1, voiceSamples: references.0.map(\.text), wholeMessage: range == nil, senderName: managedSignature ? "" : senderName, managedSignature: managedSignature, signatureIncludesClosing: signature?.includesClosing ?? false)
                try Task.checkCancellation()
                guard account == selectedAccount else { throw CancellationError() }
                let cleanResult = range == nil ? signature?.cleanGeneratedBody(result, senderName: senderName) ?? result : result
                bodyText = try WritingRevision.applying(cleanResult, to: bodyText, expected: expected, selection: range)
                original = expected
                lastApplied = bodyText
                finished = true
                preview()
            } catch is CancellationError { error = "Generation stopped. Your draft has not changed." }
            catch { self.error = error.localizedDescription }
        }
    }
}


/// Visible hit targets with a clear hover/pressed state, even when no action is selected.
private struct WritingActionStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        WritingActionSurface(configuration: configuration, selected: selected)
    }
}
private struct WritingActionSurface: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        configuration.label
            .foregroundStyle(selected ? Theme.accent : Color.primary.opacity(0.85))
            .background(selected ? Theme.accent.opacity(0.18) : Color.primary.opacity(hovered ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Theme.accent.opacity(0.5) : Color.primary.opacity(hovered ? 0.2 : 0.12)))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 7)).onHover { hovered = $0 }
    }
}
