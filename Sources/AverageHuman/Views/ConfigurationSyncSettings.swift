import SwiftUI
import AverageHumanCore

struct ConfigurationSyncSettings: View {
    @EnvironmentObject private var store: AppStore
    @State private var account = ""
    @State private var code = ""
    @State private var displayedCode: String?
    var body: some View {
        Section("iCloud configuration sync") {
            Picker("Google account", selection: $account) {
                ForEach(store.accounts) { Text($0.email).tag($0.email) }
            }
            HStack {
                Button("Start with this Mac's settings") {
                    Task { await store.syncConfiguration(account: account, initialize: true) }
                }.disabled(account.isEmpty || store.configurationBusy)
            }
            SecureField("Pairing code from your other device", text: $code)
            HStack {
                Button("Connect existing configuration") {
                    let pairing = code; code = ""
                    Task { await store.syncConfiguration(account: account, pairingCode: pairing) }
                }.disabled(account.isEmpty || store.configurationBusy)
                Button("Show pairing code") {
                    do { displayedCode = try store.configurationPairingCode(account: account) }
                    catch { store.configurationStatus = error.localizedDescription }
                }.disabled(account.isEmpty)
            }
            Text(store.configurationStatus).font(.caption).foregroundStyle(.secondary)
            Text("Splits, AI models and API keys are encrypted in private iCloud storage and matched by Google email. Use the same Apple Account and Google email on both devices. Start with your existing settings, then pair the other device. Google Drive access is not needed. Device permissions and Google login credentials stay local.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { account = store.defaults.string(forKey: AccountConfigurationSync.ownerKey) ?? store.accounts.first?.email ?? "" }
        .sheet(isPresented: Binding(get: { displayedCode != nil }, set: { if !$0 { displayedCode = nil } })) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Pair your device").font(.title2)
                Text("Only enter this code on your own devices. It can decrypt the API keys in your synced configuration.")
                Text(displayedCode ?? "").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Button("Done") { displayedCode = nil }
            }.padding(28).frame(width: 480)
        }
    }
}
