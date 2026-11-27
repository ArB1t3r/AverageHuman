import AverageHumanCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String {
    case general, accounts, tags, intelligence, writing, tracking, integrations, privacy
    static let storageKey = "settings.tab"
}

struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var tab = SettingsTab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general.rawValue)
            AccountsSettings()
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                .tag(SettingsTab.accounts.rawValue)
            TagsSettings()
                .tabItem { Label("Tags", systemImage: "tag") }
                .tag(SettingsTab.tags.rawValue)
            IntelligenceSettings()
                .tabItem { Label { Text("Intelligence") } icon: { BrandAIIcon.image() } }
                .tag(SettingsTab.intelligence.rawValue)
            WritingSettingsView()
                .tabItem { Label("Writing", systemImage: "pencil.and.outline") }
                .tag(SettingsTab.writing.rawValue)
            TrackingSettingsView()
                .tabItem { Label("Opens", systemImage: "eye") }
                .tag(SettingsTab.tracking.rawValue)
            IntegrationsSettings()
                .tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }
                .tag(SettingsTab.integrations.rawValue)
            PrivacySettings()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
                .tag(SettingsTab.privacy.rawValue)
        }
        .frame(width: 730, height: 520)
        .tint(Theme.accent)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(AppStore.dockBadgeKey) private var dockBadge = true
    @AppStorage(VerificationCodeAlerts.enabledKey) private var verificationCodes = true
    @AppStorage("offline.preloadAttachments") private var preloadAttachments = true
    @AppStorage("offline.largerAttachments") private var largerAttachments = false
    @ObservedObject private var notifier = ReminderNotifier.shared
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemNote: String?
    @AppStorage("ui.appearance") private var appearance = "dark"

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                    Text("System").tag("system")
                }
                Toggle("Open AverageHuman at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, enabled in setOpenAtLogin(enabled) }
                if let loginItemNote {
                    Text(loginItemNote).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Closing the window keeps AverageHuman running in the menu bar, syncing mail and showing alerts. Reopen it from the menu bar or Dock. Choose Quit AverageHuman or press ⌘Q to quit.")
            }
            Section {
                Toggle("Download attachments ahead of time", isOn: $preloadAttachments)
                    .help("Downloads attachments up to 2 MB from recent messages near the top of the current list. Files are encrypted locally and can be reused after restarting. Remote email image URLs are not prefetched.")
                Toggle("Include larger attachments (up to 32 MB)", isOn: $largerAttachments)
                    .disabled(!preloadAttachments)
                    .help("Uses more bandwidth to prepare larger Gmail attachments. Background downloads remain sequential, with up to 32 MB per list preparation pass. Larger files still download when opened.")
            } header: { Text("Offline access") } footer: {
                Text("Prepared email content and attachments share a 2 GB encrypted disk cache. Old cached files are removed automatically; original mail is kept. Background preparation pauses in Low Power Mode.")
            }
            Section {
                Toggle("Show verification codes in desktop alerts", isOn: $verificationCodes)
                    .onChange(of: verificationCodes) { _, enabled in if !enabled { VerificationCodeAlerts.shared.dismissAll() } }
                Button("Preview verification code alert") { VerificationCodeAlerts.shared.preview() }
            } footer: {
                Text("New verification emails show a large code and a Copy button without taking focus. Runs locally while AverageHuman is open; historical sync does not trigger alerts. Alerts disappear after two minutes. Copied codes clear after one minute unless you copy something else.")
            }
            Section {
                Toggle("Show unread count on the Dock icon", isOn: $dockBadge)
                    .onChange(of: dockBadge) { store.updateDockBadge() }
                if dockBadge && !notifier.badgesAllowed {
                    HStack {
                        Text("macOS is hiding the count: badges are off for AverageHuman in Notifications.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Turn On…") { notifier.openNotificationSettings() }
                    }
                }
            } footer: {
                Text("Counts unread conversations in your inboxes, across all accounts.")
            }
        }
        .formStyle(.grouped)
        .onAppear { notifier.refreshBadgeSetting() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            notifier.refreshBadgeSetting()
        }
    }

    private func setOpenAtLogin(_ enabled: Bool) {
        // Demo mode never touches your real login items.
        guard !store.isDemo else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemNote = SMAppService.mainApp.status == .requiresApproval
                ? "Allow AverageHuman in System Settings → General → Login Items to finish."
                : nil
        } catch {
            loginItemNote = error.localizedDescription
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

private struct AccountsSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var pendingRemoval: Account?

    var body: some View {
        Form {
            // Without the Google client, nothing below can sign in, so ask for it first.
            if !store.hasGoogleClient {
                Section {
                    DisclosureGroup("Developer OAuth configuration") { GoogleClientForm() }
                } header: {
                    Text("Google sign-in is not configured in this build")
                }
            }

            Section("Accounts") {
                if store.accounts.isEmpty {
                    Text("No accounts yet.").foregroundStyle(.secondary)
                }
                ForEach(store.accounts) { account in
                    AccountRow(account: account, calendar: store.calendar) { pendingRemoval = account }
                }
                HStack {
                    if store.hasGoogleClient {
                        Spacer()
                        Button(store.isSigningIn ? "Waiting for Google…" : "Add Gmail Account") { store.addAccount() }
                            .disabled(store.isSigningIn)
                    } else {
                        // Say what's missing instead of showing buttons that look clickable but aren't.
                        Text("Use a build with Google sign-in configured to connect your account.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if store.hasGoogleClient {
                Section {
                    DisclosureGroup("Developer OAuth configuration") { GoogleClientForm() }
                }
            }
            if !store.isDemo { ConfigurationSyncSettings() }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Remove \(pendingRemoval?.email ?? "")?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { account in
            Button("Remove Account and Local Mail", role: .destructive) { store.removeAccount(account.email) }
        } message: { _ in
            Text("AverageHuman deletes this account's mail from this Mac and forgets its sign-in. Nothing changes in Gmail.")
        }
    }
}

/// One account in Settings, with Sign in again when it's signed out or missing a permission (photos, calendar).
private struct AccountRow: View {
    @EnvironmentObject private var store: AppStore
    let account: Account
    @ObservedObject var calendar: CalendarModel
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AccountDot(colorIndex: account.colorIndex, size: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.email)
                Text(status).font(.caption).foregroundStyle(.secondary)
                if !missing.isEmpty, !store.needsSignIn(account.email) {
                    Label("Missing permission: \(missing.joined(separator: ", "))", systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .help("Signing in again asks Google for it. Tick its box on Google's screen.")
                }
            }
            Spacer()
            if store.hasGoogleClient, needsSignIn {
                Button(store.isSigningIn ? "Waiting for Google…" : "Sign in again") { store.addAccount(hint: account.email) }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isSigningIn)
                    .help("Opens Google sign-in. Choose \(account.email).")
            }
            Button("Remove…", action: remove)
        }
    }

    private var needsSignIn: Bool {
        store.needsSignIn(account.email) || !missing.isEmpty
    }

    /// Permissions this account's sign-in doesn't include.
    private var missing: [String] {
        var missing: [String] = []
        if calendar.access[account.email] == .needsPermission { missing.append("Calendar") }
        if store.photoAccess[account.email] == .needsPermission { missing.append("Profile photos") }
        return missing
    }

    private var status: String {
        if store.expiredSignIns.contains(account.email) {
            return "Google ended this sign-in, so it isn't syncing. While your Google Cloud app is in Testing, Google ends sign-ins after 7 days."
        }
        if store.needsSignIn(account.email) {
            return store.hasGoogleClient
                ? "Signed out. Sign in again to resume syncing. Your mail stays on this Mac."
                : "Signed out. Your mail stays on this Mac."
        }
        if let error = store.syncErrors[account.email] { return error }
        guard let lastSync = account.lastSync else { return "Not synced yet" }
        var text = "Synced \(lastSync.formatted(.relative(presentation: .named)))"
        if case .apiDisabled = store.photoAccess[account.email] { text += " Profile photos need the People API turned on in Google Cloud." }
        return text
    }
}

private struct TagsSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var rows: [TagRow] = []
    @State private var dirty = false

    /// A tag being edited. The id stays put while the name changes, so typing doesn't rebuild the row, and
    /// `originalName` lets Save carry a renamed tag's assignments over.
    @State private var editingRow: TagRow?

    private struct TagRow: Identifiable, Equatable {
        let id = UUID()
        var originalName: String?
        var tag: Tag
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tags").font(.title3.weight(.semibold))
                        Text("Descriptions guide your chosen model. Enable Inbox tab to show a tag in your inbox.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        let row = TagRow(tag: Tag(name: uniqueName(), description: "", colorIndex: rows.count, isSplit: true))
                        editingRow = row
                    } label: { Label("Add Tag", systemImage: "plus") }
                    .buttonStyle(.textLink)
                }
                HStack(spacing: 16) {
                    Text("NAME").frame(width: 162, alignment: .leading)
                    Text("DESCRIPTION").frame(maxWidth: .infinity, alignment: .leading)
                    Text("ENABLED").frame(width: 68)
                    Color.clear.frame(width: 20, height: 1)
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach($rows) { $row in
                            let tag = $row.tag
                            HStack(alignment: .center, spacing: 16) {
                                HStack(spacing: 8) {
                                    Menu {
                                        ForEach(Theme.palette.indices, id: \.self) { index in
                                            Button { tag.wrappedValue.colorIndex = index; dirty = true } label: {
                                                Label("Color \(index + 1)", systemImage: tag.wrappedValue.colorIndex == index ? "checkmark.circle.fill" : "circle.fill")
                                            }
                                        }
                                    } label: {
                                        Circle().fill(Theme.color(tag.wrappedValue.colorIndex)).frame(width: 9, height: 9)
                                    }
                                    .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden)
                                    .frame(width: 14).help("Tag color")
                                    TextField("Name", text: tag.name)
                                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                                        .accessibilityLabel("Tag name")
                                }.frame(width: 162, alignment: .leading)
                                TextField("Describe which emails get this tag", text: tag.description, axis: .vertical)
                                    .textFieldStyle(.plain).font(.system(size: 12))
                                    .foregroundStyle(.secondary).lineLimit(1...3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityLabel("Description for " + tag.wrappedValue.name)
                                Toggle("Enabled", isOn: tag.isSplit)
                                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                    .frame(width: 68)
                                    .accessibilityLabel("Enable tag and split for " + tag.wrappedValue.name)
                                    .help("Show this tag on emails, in suggestions and in the split inbox. Turning it off keeps existing classifications but hides the tag.")
                                Menu {
                                    Button("Edit rules and visibility…") { editingRow = row }
                                    Button("Remove tag", role: .destructive) { rows.removeAll { $0.id == row.id }; dirty = true }
                                } label: { Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary) }
                                .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden)
                                .frame(width: 20).help("Rules and visibility for " + tag.wrappedValue.name)

                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .frame(minHeight: 42)
                            .onChange(of: row) { dirty = true }
                            if row.id != rows.last?.id {
                                Rectangle().fill(Color.primary.opacity(0.055)).frame(height: 1).padding(.horizontal, 12)
                            }
                        }
                    }
                    .background(EnclosingScrollViewReader { scroll in
                        scroll.scrollerStyle = .overlay
                        scroll.verticalScroller?.controlSize = .small
                        scroll.autohidesScrollers = true
                    })
                }
                .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(20)

            HStack {
                Button("Re-tag All Mail") { store.retagAll() }
                    .help("Clears automatic tags and runs the model again. Tags you added by hand stay.")
                Spacer()
                Button("Revert") { load() }.disabled(!dirty)
                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!dirty || hasDuplicateNames)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .onAppear(perform: load)
        .sheet(item: $editingRow) { row in
            SplitRuleEditor(tag: row.tag, labels: rows.map(\.tag)) { edited in
                if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index].tag = edited }
                else { var added = row; added.tag = edited; rows.append(added) }
                dirty = true
            }
        }
    }

    private var hasDuplicateNames: Bool {
        let names = rows.map { $0.tag.name.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return Set(names).count != names.count
    }

    private func load() {
        rows = store.tags.map { TagRow(originalName: $0.name, tag: $0) }
        DispatchQueue.main.async { dirty = false }
    }

    private func save() {
        var tags: [Tag] = []
        var renames: [String: String] = [:]
        for row in rows {
            var tag = row.tag
            tag.name = tag.name.trimmingCharacters(in: .whitespaces)
            guard !tag.name.isEmpty else { continue }
            if let original = row.originalName, original != tag.name { renames[original] = tag.name }
            tags.append(tag)
        }
        store.saveTags(tags, renames: renames)
        for index in rows.indices { rows[index].originalName = rows[index].tag.name }
        DispatchQueue.main.async { dirty = false }
    }

    private func uniqueName() -> String {
        var index = 1
        while rows.contains(where: { $0.tag.name == "New Tag \(index)" }) { index += 1 }
        return "New Tag \(index)"
    }
}

private struct IntelligenceSettings: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(TaggingSettings.engineKey) private var engine = TagEngine.automatic.rawValue
    @AppStorage("tagging.useWritingAPI") private var useWritingAPI = false
    @AppStorage(TaggingSettings.ollamaURLKey) private var ollamaURL = OllamaTagModel.defaultURL.absoluteString
    @AppStorage(TaggingSettings.ollamaModelKey) private var ollamaModel = TaggingSettings.defaultOllamaModel
    @State private var installedModels: [String]?
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                Picker("Tag with", selection: $engine) {
                    ForEach(TagEngine.allCases) { engine in
                        Text(engine.title).tag(engine.rawValue)
                    }
                }
                LabeledContent("Apple Intelligence") {
                    Text(AppleTagModel.statusDescription)
                        .foregroundStyle(AppleTagModel.isAvailable ? .green : .secondary)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("Automatic uses Ollama when it's running with your model and falls back to Apple Intelligence. Cloud API uses the provider you explicitly configure below. Off stops classification.")
            }

            if engine == TagEngine.cloud.rawValue { CloudTaggingSettings() }
            if useWritingAPI {
            Section("Custom classification endpoint") {
                Toggle("Use the custom endpoint from Writing for classification", isOn: $useWritingAPI)
                    .disabled(engine == TagEngine.cloud.rawValue || engine == TagEngine.off.rawValue)
                Text("When enabled, incoming senders, recipients, subjects and up to 1,500 body characters are sent to the API configured in Writing. Your manual labels always take precedence.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            }
            if engine == TagEngine.ollama.rawValue || engine == TagEngine.automatic.rawValue {
            Section("Ollama") {
                TextField("Server", text: $ollamaURL)
                if !TaggingSettings.isLocal(ollamaURL: ollamaURL) {
                    Label("This server isn't on this Mac. AverageHuman sends each email's sender, recipients, subject and the start of its text there to tag it.", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
                HStack {
                    if let installedModels, !installedModels.isEmpty {
                        Picker("Model", selection: $ollamaModel) {
                            ForEach(Array(Set(installedModels + [ollamaModel])).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        TextField("Model", text: $ollamaModel)
                    }
                    Button(checking ? "Checking…" : "Refresh") { Task { await refresh() } }
                        .disabled(checking)
                }
                LabeledContent("Status") {
                    Text(ollamaStatus).foregroundStyle(installedModels == nil ? .secondary : .primary)
                }
            }

            }
            Section("Status") {
                LabeledContent("Waiting to be tagged", value: "\(store.taggerStatus.pending)")
                if let error = store.taggerStatus.lastError {
                    LabeledContent("Last problem") { Text(error).foregroundStyle(.orange).multilineTextAlignment(.trailing) }
                }
                HStack {
                    Spacer()
                    Button("Tag Now") { store.runTagger() }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        .onChange(of: engine) { useWritingAPI = false; store.runTagger() }
        .onChange(of: useWritingAPI) { store.runTagger() }
        .onChange(of: ollamaModel) { store.runTagger() }
    }

    private var ollamaStatus: String {
        guard let installedModels else { return "Not running. Install from ollama.com, then run `ollama pull \(ollamaModel)`." }
        if installedModels.contains(ollamaModel) || installedModels.contains("\(ollamaModel):latest") {
            return "Ready"
        }
        return "Running, but \(ollamaModel) isn't installed. Run `ollama pull \(ollamaModel)`."
    }

    private func refresh() async {
        checking = true
        installedModels = await OllamaTagModel.installedModels(baseURL: URL(string: ollamaURL) ?? OllamaTagModel.defaultURL)
        checking = false
    }
}

private struct IntegrationsSettings: View {
    @AppStorage(MCPSettings.enabledKey) private var mcpEnabled = false

    var body: some View {
        Form {
            Section {
                Toggle("Let AI assistants on this Mac use AverageHuman (MCP)", isOn: $mcpEnabled)
            } footer: {
                Text("Assistants like Claude Code and Claude Desktop can search and read your mail through AverageHuman's local MCP server, and open drafts for you to review. They can't send mail, and nothing is exposed to the network: the server only talks to the app that launches it. What the assistant does with your mail is up to that assistant.")
            }

            Section("Connect") {
                MCPConnectView()
                    .padding(.vertical, 4)
            }

            Section("Tools") {
                LabeledContent("Read", value: "list_accounts, list_tags, search_threads, get_thread")
                LabeledContent("Draft (opens in AverageHuman)", value: "draft_reply, compose_draft")
            }
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(LinkTrackingCleaner.preferenceKey) private var cleanLinkTracking = false
    @AppStorage("privacy.blockRemoteContent") private var blockRemoteContent = true
    @AppStorage("privacy.preloadRemoteContent") private var preloadRemote = false
    @AppStorage(BrandLogos.enabledKey) private var brandLogos = false

    var body: some View {
        Form {
            Section {
                Toggle("Remove tracking parameters from opened links", isOn: $cleanLinkTracking)
            } footer: {
                Text("Uses a bundled, conservative subset of ClearURLs rules. Removes known campaign and click IDs locally when you open an email link. Signed, sign-in, unsubscribe and opaque redirect links are kept unchanged. Turn off to open the original URL. Off by default.")
                Link("ClearURLs rules and license", destination: URL(string: "https://github.com/ClearURLs/Rules")!)
            }
            Section {
                Toggle("Block remote images and content", isOn: $blockRemoteContent)
            } footer: {
                Text("Remote images often act as tracking pixels that report when, where and on what device you opened a message. When blocked, you can still load them for one conversation.")
            }
            Section {
                Toggle("Preload allowed remote content for faster opening", isOn: $preloadRemote)
                    .help("Prepares nearby emails, including allowed images, fonts and styles before you click. Requests may be recorded as opens by senders. Blocked senders and domains remain blocked.")
            } footer: {
                Text("Faster opening uses more memory and may notify senders before you read their email. Your image blocking rules still apply.")
            }
            Section {
                Toggle("Show company logos for senders", isOn: $brandLogos)
                    .onChange(of: brandLogos) { _, enabled in store.setBrandLogos(enabled) }
            } footer: {
                Text("Uses BIMI: AverageHuman looks up each sender's domain in DNS and downloads the logo from the company's own server, once. That company can see the request. Off by default.")
            }
            Section("Where your data lives") {
                LabeledContent("Mail and tags") {
                    Text("~/Library/Application Support/AverageHuman").textSelection(.enabled)
                }
                LabeledContent("Sign-in tokens", value: "macOS Keychain, this Mac only")
                LabeledContent("Profile photos") {
                    Text("~/Library/Caches/app.averagehuman.mail/Avatars").textSelection(.enabled)
                }
                LabeledContent("Network", value: "Google services; configured AI providers; optional logos and model catalogs")
                LabeledContent("AI tagging", value: "Local or your configured cloud provider")
                HStack {
                    Spacer()
                    Button("Show in Finder") {
                        if let url = try? Database.defaultURL() {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
