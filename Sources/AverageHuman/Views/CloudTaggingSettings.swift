import AverageHumanCore
import SwiftUI

struct CloudTaggingSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var provider: AIProvider = .openai
    @State private var model = ""
    @State private var shareWriting = false
    @State private var apiKey = ""
    @State private var listing: AIModelListing?
    @State private var loading = false
    @State private var message: String?
    @State private var catalogTask: Task<Void, Never>?

    var body: some View {
        Section("Cloud classification") {
            Picker("Provider", selection: $provider) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
            }
            SecureField("API key", text: $apiKey)
            Toggle("Use this provider and API key for writing too", isOn: $shareWriting)
            Text("Writing can use a different model in Settings → Writing. Unchecking preserves your separate writing credentials.").font(.caption).foregroundStyle(.secondary)
            HStack {
                if let listing, !listing.models.isEmpty {
                    Menu("Choose model") {
                        ForEach(listing.models) { option in
                            Button(option.label + " · " + option.id) { model = option.id }
                        }
                    }
                }
                TextField("Model ID", text: $model)
                Button(loading ? "Loading…" : "Refresh models") { refresh(force: true) }
                    .disabled(loading)
            }
            if let listing {
                Text("Model list: " + listing.source).font(.caption).foregroundStyle(.secondary)
                if let note = listing.note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Text("Cloud classification sends sender, recipients, subject and up to 1,500 body characters to the selected provider. Attachments are not sent. Keys are saved in Keychain; sharing with writing is optional.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Save classification settings") { save() }
                    .disabled(model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || AIProvider.cleanKey(apiKey).isEmpty)
            }
        }
        .onAppear {
            provider = AIProvider(rawValue: store.defaults.string(forKey: "tagging.provider") ?? "") ?? .openai
            shareWriting = store.defaults.bool(forKey: "writing.useClassificationKey")
            load()
        }
        .onChange(of: provider) { load() }
        .onDisappear { catalogTask?.cancel() }
    }
    private func load() {
        catalogTask?.cancel()
        model = store.defaults.string(forKey: provider.modelKey) ?? provider.fallback[0]
        apiKey = store.secrets.string(for: provider.keyName) ?? ""
        listing = nil; message = nil
        refresh(force: false)
    }
    private func refresh(force: Bool) {
        catalogTask?.cancel()
        let selected = provider, key = apiKey
        loading = true
        catalogTask = Task {
            do {
                let result = try await AIModelCatalog.shared.list(provider: selected, key: key, force: force)
                guard !Task.isCancelled, selected == provider else { return }
                listing = result; loading = false
            } catch {
                if !Task.isCancelled { message = error.localizedDescription; loading = false }
            }
        }
    }
    private func save() {
        do {
            let clean = AIProvider.cleanKey(apiKey)
            _ = try provider.request(path: "/models", key: clean)
            try store.secrets.setString(clean, for: provider.keyName)
            store.defaults.set(provider.rawValue, forKey: "tagging.provider")
            store.defaults.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: provider.modelKey)
            store.defaults.set(false, forKey: "tagging.useWritingAPI")
            store.defaults.set(shareWriting, forKey: "writing.useClassificationKey")
            message = "Saved for " + provider.title
            store.runTagger()
            refresh(force: true)
        } catch { message = error.localizedDescription }
    }
}
