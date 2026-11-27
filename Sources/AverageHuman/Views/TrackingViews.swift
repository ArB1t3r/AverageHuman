import AverageHumanCore
import SwiftUI

struct TrackingSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("tracking.endpoint") private var endpoint = ""
    @State private var key = ""
    @State private var message = ""
    var body: some View {
        Form {
            Section("Read statuses") {
                Button("Recent Opens") { store.showRecentOpens = true; store.openMainWindowHandler?() }
                ForEach(store.accounts) { account in
                    AccountReadStatusToggle(account: account.email)
                }
                TextField("Service URL", text: $endpoint, prompt: Text("https://your-tracking-service"))
                SecureField("Access key", text: $key)
                Button("Save access key") {
                    do { try store.secrets.setString(key, for: "tracking.apiKey"); message = "Saved" }
                    catch { message = error.localizedDescription }
                }
                if !message.isEmpty { Text(message).font(.caption) }
            }
            Section {
                Text("Enable tracking per message in the compose window. A tiny image records a fetch when it is loaded. Image blocking, caches, privacy proxies and forwarding make these signals uncertain.")
                Text("No signal does not mean unread. A signal does not prove the recipient read your email. The service stores the subject and fetch timestamps, not the email body or recipient addresses.")
                Text("Use your own publicly reachable HTTPS service. The included server is under server/; it must be hosted before recipients can load pixels.")
            }.font(.callout).foregroundStyle(.secondary)
        }.formStyle(.grouped)
        .onAppear { key = store.secrets.string(for: "tracking.apiKey") ?? "" }
    }
}

struct RecentOpensView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var feed: TrackingFeed
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Recent Opens").font(.headline)
                Spacer()
                Button { Task { await feed.refresh(force: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(feed.loading).help("Refresh")
                Button { store.showRecentOpens = false } label: { Image(systemName: "xmark") }.help("Close Recent Opens")
            }.buttonStyle(.plain)
            if store.isDemo { Text("DEMO · Sample tracking activity").font(.caption).foregroundStyle(.secondary) }
            if feed.loading { ProgressView().controlSize(.small) }
            if let error = feed.error { Text(error).font(.caption).foregroundStyle(.secondary) }
            if feed.recent.isEmpty && !feed.loading { Text("No recent open signals.").foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(feed.recent) { signal in
                        Button { feed.open(signal) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    ReadChecks().foregroundStyle(Theme.accent)
                                    Text("Open detected").font(.system(size: 12, weight: .medium))
                                    Spacer()
                                    if let time = signal.lastOpenAt { Text(Date(timeIntervalSince1970: time), style: .relative).font(.caption).foregroundStyle(.secondary) }
                                }
                                Text(signal.subject.isEmpty ? "(no subject)" : signal.subject)
                                    .font(.system(size: 13)).foregroundStyle(Theme.accent).lineLimit(2)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider().opacity(0.5)
                    }
                }
            }
            Text("Image loads are signals, not proof of reading.").font(.system(size: 11)).foregroundStyle(.tertiary)
        }.padding(18)
        .task {
            await feed.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await feed.refresh()
            }
        }
    }
}

struct ReadChecks: View {
    var body: some View {
        HStack(spacing: -5) {
            Image(systemName: "checkmark")
            Image(systemName: "checkmark")
        }.font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
    }
}

struct ReadStatusView: View {
    @ObservedObject var feed: TrackingFeed
    let id: String
    let compact: Bool
    @State private var details = false
    @State private var hoverTask: Task<Void, Never>?
    private var signal: OpenSignal? { feed.signals[id] }
    private var detected: Bool { signal?.lastOpenAt != nil }
    private var title: String { detected ? "Open detected" : signal == nil ? "Status unavailable" : "No open detected" }
    var body: some View {
        Button { details.toggle() } label: {
            HStack(spacing: 6) {
                ReadChecks()
                if !compact {
                    Text(title).font(.system(size: 11.5))
                    if let time = signal?.lastOpenAt { Text(Date(timeIntervalSince1970: time), style: .relative).font(.system(size: 11.5)) }
                }
            }
            .foregroundStyle(detected ? Theme.accent : Color.secondary)
            .padding(.vertical, 3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .onHover { inside in
            hoverTask?.cancel()
            if inside {
                hoverTask = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    details = true
                }
            }
        }
        .onDisappear { hoverTask?.cancel() }
        .popover(isPresented: $details, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: detected ? "checkmark" : "clock").font(.headline)
                if let signal {
                    if let first = signal.firstOpenAt { detail("First detected", first) }
                    if let last = signal.lastOpenAt { detail("Last detected", last) }
                    Text("Image loads: \(signal.fetchCount)").font(.caption)
                }
                if let error = feed.error { Text(error).font(.caption).foregroundStyle(.orange) }
                if let updated = feed.updatedAt { Text("Updated " + updated.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                Divider()
                Text("Images can be blocked, cached, forwarded or loaded by privacy proxies. Neither identity nor device is verified. No signal does not mean unread.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(16).frame(width: 280)
        }
    }
    private func detail(_ label: String, _ timestamp: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Date(timeIntervalSince1970: timestamp).formatted(date: .abbreviated, time: .standard)).font(.system(size: 12))
        }
    }
}

private struct AccountReadStatusToggle: View {
    let account: String
    @AppStorage private var enabled: Bool
    init(account: String) {
        self.account = account
        _enabled = AppStorage(wrappedValue: false, "tracking.enabled." + account.lowercased())
    }
    var body: some View { Toggle("Enable Read Statuses · " + account, isOn: $enabled) }
}
