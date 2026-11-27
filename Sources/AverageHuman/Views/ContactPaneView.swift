import AverageHumanCore
import SwiftUI

struct ContactPaneView: View {
    @EnvironmentObject private var store: AppStore
    let thread: ThreadSummary
    let override: EmailAddress?
    @State private var snapshot: ContactPaneSnapshot?
    @State private var loadedKey: String?
    @State private var error: String?
    @State private var cache: [String: (Date, ContactPaneSnapshot)] = [:]
    private var key: String { thread.id + "|" + (override?.email.lowercased() ?? "") }
    private var visible: ContactPaneSnapshot? { loadedKey == key ? snapshot : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let snapshot = visible {
                        profile(snapshot.contact)
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 9) {
                                Image(systemName: "envelope").foregroundStyle(.secondary)
                                Text("Mail").font(.system(size: 13, weight: .semibold))
                            }
                            if snapshot.threads.isEmpty { Text("No conversations on this Mac.").font(.system(size: 12)).foregroundStyle(.secondary) }
                            ForEach(snapshot.threads) { related in
                                Button { store.open(related) } label: {
                                    Text(related.subject.isEmpty ? "(no subject)" : related.subject)
                                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 3).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .help(related.subject + " · " + related.date.formatted(date: .abbreviated, time: .omitted))
                            }
                        }
                    } else if let error {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                }.padding(.horizontal, 24).padding(.top, 22)
            }
            HStack {
                Spacer()
                IconButton(systemImage: "gearshape", title: "Settings", shortcut: "⌘,") { store.openSettings() }
            }.padding(.horizontal, 18).padding(.vertical, 16)
        }
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.015))
        .task(id: key) { await load() }
    }

    private func profile(_ contact: EmailAddress) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .center, spacing: 10) {
                Text(Addresses.displayName(name: contact.name, email: contact.email))
                    .font(.system(size: 19, weight: .medium)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Avatar(name: contact.name, email: contact.email, size: 36)
            }
            HStack(spacing: 8) {
                Text(contact.email).font(.system(size: 12.5, weight: .semibold)).textSelection(.enabled).lineLimit(2)
                Spacer(minLength: 0)
                Button { CopyableAddress.copy(contact.email) } label: { Image(systemName: "doc.on.doc").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Copy email address")
            }
        }
    }

    @MainActor private func load() async {
        let requestKey = key
        error = nil
        if let cached = cache[requestKey], Date().timeIntervalSince(cached.0) < 30 {
            snapshot = cached.1; loadedKey = requestKey; return
        }
        let repo = store.repo.background, account = thread.account, threadId = thread.threadId, person = override
        let work = Task.detached(priority: .userInitiated) { try repo.contactPane(account: account, threadId: threadId, contact: person) }
        do {
            let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            snapshot = result; loadedKey = requestKey
            if let result {
                if cache.count >= 32 { cache.removeAll(keepingCapacity: true) }
                cache[requestKey] = (Date(), result)
            } else { error = "No contact details available." }
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = "Contact details could not be loaded." } }
    }
}
