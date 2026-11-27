import AverageHumanCore
import Combine
import Foundation

/// A separate observable object keeps tracking refreshes from invalidating the entire mail UI.
@MainActor
final class TrackingFeed: ObservableObject {
    @Published private(set) var signals: [String: OpenSignal] = [:]
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var updatedAt: Date?
    private unowned let store: AppStore
    private var accounts: [String: String]
    private var attemptedAt: Date?
    private var configuration = ""
    private var requestedIDs: Set<String> = []

    init(store: AppStore) {
        self.store = store
        accounts = store.repo.trackedMessageAccounts()
        if store.isDemo {
            let now = Date().timeIntervalSince1970
            let opened = OpenSignal(id: "00000000-0000-4000-8000-000000000006", subject: "Contract renewal terms", createdAt: now - 72000, firstOpenAt: now - 3600, lastOpenAt: now - 300, fetchCount: 3)
            let pending = OpenSignal(id: "00000000-0000-4000-8000-000000000007", subject: "Invoice #2291", createdAt: now - 345600)
            signals = [opened.id: opened, pending.id: pending]
            updatedAt = Date()
        }
    }
    var recent: [OpenSignal] {
        signals.values.filter { $0.lastOpenAt != nil && accounts[$0.id] != nil }
            .sorted { ($0.lastOpenAt ?? 0) > ($1.lastOpenAt ?? 0) }
    }
    func record(id: String, account: String) { accounts[id] = account; attemptedAt = nil }
    func id(for message: MailMessage) -> String? {
        guard let id = TrackingIdentity.id(from: message.messageIdHeader), accounts[id] == message.account,
              message.fromEmail.caseInsensitiveCompare(message.account) == .orderedSame else { return nil }
        return id
    }
    func open(_ signal: OpenSignal) {
        guard let account = accounts[signal.id], let thread = store.repo.trackedThread(id: signal.id, account: account) else {
            store.showToast("This message has not synced to this Mac yet."); return
        }
        store.open(thread)
    }
    func refresh(force: Bool = false) async {
        guard !loading, !store.isDemo else { return }
        let endpoint = store.defaults.string(forKey: "tracking.endpoint") ?? ""
        if configuration != endpoint {
            configuration = endpoint; signals = [:]; attemptedAt = nil; updatedAt = nil; requestedIDs = []
        }
        let visibleIDs = Set(store.openMessages.compactMap { id(for: $0) })
        let newIDs = visibleIDs.subtracting(requestedIDs)
        guard force || !newIDs.isEmpty || attemptedAt.map({ Date().timeIntervalSince($0) >= 30 }) ?? true else { return }
        attemptedAt = Date()
        requestedIDs = visibleIDs
        guard !endpoint.isEmpty else { error = "Configure your tracking service in Settings → Opens."; return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let client = OpenTrackingClient(endpoint: endpoint, key: store.secrets.string(for: "tracking.apiKey") ?? "")
            let values = try await client.recent()
            for signal in values { signals[signal.id] = signal }
            // The feed is bounded to 100 items; older visible messages still get their own exact status.
            let recentIDs = Set(values.map(\.id))
            for id in visibleIDs.subtracting(recentIDs) {
                if let signal = try await client.signal(id: id) { signals[id] = signal }
            }
            updatedAt = Date()
        } catch { self.error = error.localizedDescription }
    }
}
