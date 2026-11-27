import AverageHumanCore
import SwiftUI

struct SignatureSettingsSection: View {
    @EnvironmentObject private var store: AppStore
    @State private var account = ""
    @State private var preferences = SignaturePreferences(signature: MailSignature(text: ""))
    @State private var status = ""
    @State private var importing = false
    var body: some View {
        Section("Signature") {
            Picker("Sending account", selection: $account) {
                ForEach(store.accounts) { item in Text(item.email).tag(item.email) }
            }.disabled(importing)
            .help("Choose which sending address this signature belongs to. Each account has its own template and options. Save your changes before switching accounts.")
            TextField("Fixed signature", text: Binding(get: { preferences.signature.text }, set: {
                preferences.signature.text = $0
                preferences.signature.html = nil
            }), axis: .vertical).lineLimit(3...8)
            .help("The fixed text added beneath your email, such as your name, job title and contact details. AI does not rewrite this block. You can also include a sign-off such as “Best,”. Editing an imported Gmail signature here replaces its rich formatting with plain text.")
            Toggle("Include on new messages", isOn: $preferences.newMessages)
                .help("Automatically add this signature when you start a new email from the selected account. Turn this off to leave new messages unsigned. This does not affect replies or forwards.")
            Toggle("Include on replies and forwards", isOn: $preferences.repliesAndForwards)
                .help("Add this signature beneath your reply or forwarding note, before the quoted conversation. Turn this off for shorter replies. Existing drafts are not changed when you save this option.")
            Toggle("Let AI choose the sign-off", isOn: Binding(
                get: { !preferences.signature.includesClosing },
                set: { preferences.signature.includesClosing = !$0 }
            ))
            .help("On: AI chooses a suitable ending, such as “Thank you,” or “Best,” before your fixed signature. Use this when your template starts with your name. Off: your template already contains the ending, for example Best, followed by your name; AI will not add another one. This only affects AI-generated writing, not emails you write yourself.")
            Text(preferences.signature.includesClosing
                 ? "AI stops before your signature. Include your preferred sign-off in the template above."
                 : "AI adds a suitable sign-off before your name. Keep “Best,” or “Thank you,” out of the template above.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Import from Gmail") { importSignature() }.disabled(account.isEmpty || importing)
                    .help("Read the signature available for this address in Gmail, including its formatting, images and links. This does not change your Gmail settings. Review the imported template and click Save signature to use it here.")
                Button("Save signature") {
                    preferences.save(account: account, defaults: store.defaults)
                    status = "Saved. Applies to newly opened drafts."
                }.disabled(account.isEmpty || importing)
                .help("Save this account’s template and all signature options on this Mac. Changes apply to drafts opened after saving; messages already being written keep their current signature.")
                if importing { ProgressView().controlSize(.small) }
            }
            if preferences.signature.html != nil {
                Text("Gmail formatting, images and links are preserved. Editing the text above converts it to a plain-text signature.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("AI writes the message and optional closing. This signature is inserted separately and remains unchanged. Importing does not change Gmail settings.")
                .font(.caption).foregroundStyle(.secondary)
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear { if account.isEmpty { account = store.accounts.first?.email ?? ""; load() } }
        .onChange(of: account) { load() }
    }
    private func load() {
        preferences = SignaturePreferences.load(account: account, name: store.account(for: account)?.name ?? "", defaults: store.defaults)
        status = ""
    }
    private func importSignature() {
        let selected = account
        importing = true; status = ""
        Task { @MainActor in
            defer { importing = false }
            do {
                let aliases = try await store.gmailSignatures(account: selected)
                guard account == selected else { return }
                guard let html = aliases.first(where: { $0.sendAsEmail.caseInsensitiveCompare(selected) == .orderedSame })?.signature,
                      !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    status = "No Gmail signature found for this address. Your current template was kept."
                    return
                }
                let text = MIMEParser.plainText(fromHTML: html)
                let first = text.components(separatedBy: .newlines).first?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let closing = ["best", "regards", "kind regards", "best regards", "thanks", "thank you", "sincerely", "cheers"].contains(first.trimmingCharacters(in: CharacterSet(charactersIn: ",!.")))
                preferences.signature = MailSignature(text: text, html: html, includesClosing: closing)
                status = "Imported. Review the AI sign-off option, then Save signature."
            } catch { status = error.localizedDescription }
        }
    }
}


/// Instantiated only when expanded. HTML is rendered with scripts and network access blocked.
struct SignaturePreview: View {
    let signature: MailSignature
    @State private var height: CGFloat = 40
    var body: some View {
        if let html = signature.html {
            EmailWebView(html: "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'\"><style>body{color:#ccc;background:transparent;font:13px -apple-system;margin:0}</style>" + html, height: $height)
                .frame(height: min(240, max(24, height)))
        } else {
            Text(signature.text).font(.system(size: 13)).textSelection(.enabled)
        }
    }
}
