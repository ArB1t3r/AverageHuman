import AppKit
import AverageHumanCore
import SwiftUI

struct ThreadListView: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var searchFocused: Bool
    @State private var suggestionIndex = -1
    @State private var suggestionsDismissed = false
    private var suggestions: [SearchSuggestion] {
        SearchCompletion.suggestions(store.searchText, contacts: store.searchContacts, tags: store.tags.filter(\.isSplit).map(\.name), accounts: store.accounts.map(\.email), history: store.recentSearches)
    }
    private var searchMode: Bool { store.searchMode || store.isSearching }
    private var editingMarkedText: Bool { (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true }
    private var showingSuggestions: Bool { searchFocused && !suggestionsDismissed && !suggestions.isEmpty }


    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                if searchMode {
                    Button { store.exitSearch(); searchFocused = false } label: { Label("Inbox", systemImage: "arrow.left") }.buttonStyle(.plain)
                } else { ScopeMenu() }
            } trailing: {
                if !searchMode {
                    IconButton(systemImage: "magnifyingglass", title: "Search", shortcut: "/") { store.focusSearch() }
                }
                if !searchMode {
                AverageHumanCommandButton { store.openPalette() }
                IconButton(systemImage: "eye", title: "Recent opens", shortcut: nil) { store.showRecentOpens.toggle() }
                IconButton(systemImage: "square.and.pencil", title: "New message", shortcut: "C", tooltipAlignment: .trailing) { store.compose() }
                IconButton(systemImage: "gearshape", title: "Settings", shortcut: "⌘,", tooltipAlignment: .trailing) { store.openSettings() }
                }
            }

            if searchMode {
                ContentColumn { searchField.padding(.horizontal, 14).padding(.vertical, 18) }
            }

            if !searchMode && (store.visibleSplits.isEmpty || store.isDemo) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(store.isSearching ? "Search" : store.mailbox.title).font(.system(size: 28, weight: .semibold))
                Text("\(store.threads.count)\(store.threads.count >= AppStore.pageSize ? "+" : "") conversations").font(.system(size: 12)).foregroundStyle(.tertiary)
                Spacer()
                if store.isDemo {
                    Text("DEMO").font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(.secondary)
                    Button("Connect mailbox") { store.relaunch(demo: false) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accent)
                }
                Button { store.openPalette() } label: { HStack(spacing: 6) { Text("Commands"); KeyCap("⌘K") } }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.horizontal, 34).padding(.top, 22).padding(.bottom, 16)
            }

            if !searchMode || !store.searchText.isEmpty {
            ContentColumn {
                if searchMode || store.visibleSplits.isEmpty {
                    ListTitle()
                } else {
                    SplitTabs()
                }
            }
            .overlay(alignment: .bottom) { Divider().opacity(0.6) }
            }

            AccountNotices()
            RecoveredDraftsView(model: store.draftRecovery, recover: store.recoverDraft, discard: store.discardRecovery)

            if searchMode && showingSuggestions {
                ContentColumn { searchSuggestions }
            }
            if searchMode && store.searchText.isEmpty {
                Spacer()
            } else if store.changingList && store.threads.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.threads.isEmpty {
                EmptyListView()
            } else {
                list.allowsHitTesting(!store.changingList)

            }
        }
        .onChange(of: store.focusSearchRequest, initial: true) {
            guard store.searchFocusPending else { return }
            // A newly mounted list has no native text field yet during initial onChange.
            // Apply focus on the next main-loop turn, after it joins the window.
            DispatchQueue.main.async {
                guard store.searchFocusPending, store.openThread == nil else { return }
                searchFocused = true
                suggestionsDismissed = false
                store.prepareSearchSuggestions()
            }
        }
        .onChange(of: searchFocused) { if searchFocused { store.searchFocusPending = false; suggestionsDismissed = false; store.prepareSearchSuggestions() } }
        .onChange(of: store.searchText) { suggestionIndex = -1; suggestionsDismissed = false }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Search", text: $store.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 22))
                .focused($searchFocused)
                .onSubmit {
                    if showingSuggestions, suggestionIndex >= 0 { completeSearch(suggestionIndex) }
                    store.rememberSearch()
                    searchFocused = false
                }
                .onKeyPress(.tab) {
                    guard !editingMarkedText, showingSuggestions else { return .ignored }
                    completeSearch(max(0, suggestionIndex)); return .handled
                }
                .onKeyPress(.escape) {
                    guard !editingMarkedText else { return .ignored }
                    store.exitSearch(); searchFocused = false; suggestionsDismissed = true
                    return .handled
                }
                .onKeyPress(.downArrow) { stepSuggestion(1) }
                .onKeyPress(.upArrow) { stepSuggestion(-1) }
            if !store.searchText.isEmpty {
                Button {
                    store.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.quiet)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 42)
        .overlay(alignment: .bottom) { Rectangle().fill(searchFocused ? Theme.accent.opacity(0.6) : Color.primary.opacity(0.1)).frame(height: 1) }
        .animation(.snappy(duration: 0.18), value: searchFocused)
        .help("Search mail · Tab completes · ↑↓ selects · Return searches")

    }

    private func completeSearch(_ index: Int) {
        let items = suggestions
        guard items.indices.contains(index) else { return }
        store.searchText = items[index].query
        searchFocused = true
        suggestionIndex = -1
    }

    private func stepSuggestion(_ delta: Int) -> KeyPress.Result {
        guard !editingMarkedText else { return .ignored }
        let count = suggestions.count
        guard count > 0 else { searchFocused = false; return .handled }
        suggestionsDismissed = false
        suggestionIndex = suggestionIndex < 0 ? (delta > 0 ? 0 : count - 1) : (suggestionIndex + delta + count) % count
        return .handled
    }

    private var searchSuggestions: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Search suggestions").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !store.recentSearches.isEmpty {
                    Button("Clear history") { store.clearSearchHistory() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 10).padding(.vertical, 7)
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, item in
                Button { completeSearch(index) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.kind == "person" ? "person.crop.circle" : item.kind == "history" ? "clock" : "line.3.horizontal.decrease")
                            .frame(width: 20).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 13)).lineLimit(1)
                            Text(item.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if index == suggestionIndex { KeyCap("⇥") }
                    }.padding(.horizontal, 10).padding(.vertical, 7)
                        .contentShape(Rectangle())
                        .background(index == suggestionIndex ? Theme.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.quiet)
                .accessibilityLabel(item.title + ", " + item.detail)
            }

        }
        .padding(5).frame(maxWidth: .infinity)

    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                ContentColumn {
                    LazyVStack(spacing: 2) {
                        ForEach(store.threads) { thread in
                            ThreadRow(
                                thread: thread,
                                isSelected: thread.id == store.selectedID,
                                account: store.accounts.count > 1 && store.scope == nil ? store.account(for: thread.account) : nil,
                                hiddenTag: currentTag,
                                showsDue: store.effectiveMailbox == .reminders,
                                tagColor: { store.tag(named: $0)?.colorIndex ?? 0 }
                            )
                            .id(thread.id)
                            .clickable()
                            .onTapGesture { store.open(thread) }
                            .onHover { if $0 { store.prepareLikelyThread(thread, debounce: true) } }
                            .contextMenu { contextMenu(for: thread) }
                            .onAppear { store.readerViewport.setVisible(thread.id, true); store.loadMoreIfNeeded(after: thread) }
                            .onDisappear { store.readerViewport.setVisible(thread.id, false) }
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            // Lists swap instantly; nothing in here should inherit an animation.
            .transaction { $0.animation = nil }
            .onChange(of: store.selectedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    /// The split's own tag is implied, so rows don't repeat it.
    private var currentTag: String? {
        if case .tag(let name) = store.split, !store.visibleSplits.isEmpty { return name }
        return nil
    }

    @ViewBuilder
    private func contextMenu(for thread: ThreadSummary) -> some View {
        Button("Open") { store.open(thread) }
        Divider()
        Button("Mark Done") { store.selectedID = thread.id; store.archive() }
        Button("Snooze…") { store.selectedID = thread.id; store.showReminderPicker() }
        if let reminder = thread.reminder, reminder.isPending {
            Button("Remove Reminder") { store.removeReminder(thread) }
        }
        Button(thread.isStarred ? "Unstar" : "Star") { store.selectedID = thread.id; store.toggleStar() }
        Button(thread.isUnread ? "Mark as Read" : "Mark as Unread") { store.selectedID = thread.id; store.toggleRead() }
        Divider()
        Button("Reply") { store.selectedID = thread.id; store.reply(.reply) }
        Button("Move to Trash", role: .destructive) { store.selectedID = thread.id; store.trash() }
    }
}

// MARK: - Header pieces

/// The account and mailbox switcher at the top left. With the sidebar hidden, this is how you get around.
private struct ScopeMenu: View {
    @EnvironmentObject private var store: AppStore
    @State private var hovering = false

    var body: some View {
        Menu {
            Section("Mailbox") {
                ForEach(Mailbox.allCases) { mailbox in
                    Toggle(isOn: Binding(get: { store.mailbox == mailbox }, set: { _ in store.setMailbox(mailbox) })) {
                        Label(mailbox.title, systemImage: mailbox.systemImage)
                    }
                }
            }
            Button("Calendar") { store.openCalendar() }
            Section("Show") {
                Toggle(isOn: Binding(get: { !store.unreadOnly }, set: { if $0 && store.unreadOnly { store.toggleUnreadOnly() } })) {
                    Label("All mail", systemImage: "tray")
                }
                Toggle(isOn: Binding(get: { store.unreadOnly }, set: { if $0 != store.unreadOnly { store.toggleUnreadOnly() } })) {
                    Label("Unread only  ⇧U", systemImage: "circle.inset.filled")
                }
            }
            Section("Account") {
                Toggle(isOn: Binding(get: { store.scope == nil }, set: { _ in store.setScope(nil) })) {
                    Label("All accounts", systemImage: "tray.2")
                }
                ForEach(store.accounts) { account in
                    Toggle(isOn: Binding(get: { store.scope == account.email }, set: { _ in store.setScope(account.email) })) {
                        // The same color dot as the sidebar and message list, sized to sit where menu icons do.
                        Label { Text(account.email) } icon: { Image(nsImage: AccountDot.menuImage(colorIndex: account.colorIndex)) }
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                if let email = store.scope, let account = store.account(for: email) {
                    AccountDot(colorIndex: account.colorIndex, size: 7)
                } else {
                    Image(systemName: store.mailbox.systemImage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(hovering ? Color.primary.opacity(0.06) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.quiet)
        .fixedSize()
        .onHover { hovering = $0 }
    }

    private var label: String {
        let account = store.scope ?? (store.accounts.count > 1 ? "All accounts" : store.accounts.first?.email ?? "")
        var parts = [account]
        if store.mailbox != .inbox { parts.insert(store.mailbox.title, at: 0) }
        // Say so when the filter is on, so an empty inbox is never a mystery.
        if store.unreadOnly && store.mailbox == .inbox { parts.append("Unread") }
        return parts.joined(separator: " · ")
    }
}

/// Stable horizontal inbox navigation, independent of the sidebar.
private struct SplitTabs: View {
    @EnvironmentObject private var store: AppStore
    @Namespace private var underline
    @State private var tabFrames: [InboxSplit: CGRect] = [:]
    @State private var dragging: InboxSplit?
    @State private var preview: [InboxSplit]?
    @State private var dragX: CGFloat = 0
    @State private var dragAnchor: CGFloat = 0
    private var displayed: [InboxSplit] { preview ?? store.visibleSplits }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 24) {
                    ForEach(displayed, id: \.self) { split in
                        tab(split).id(split)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: SplitFramesKey.self, value: [split: geometry.frame(in: .named("splitTabs"))])
                            })
                            .opacity(dragging == split ? 0 : 1)
                            .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named("splitTabs"))
                                .onChanged { value in
                                    if dragging == nil {
                                        preview = store.visibleSplits
                                        dragAnchor = value.startLocation.x - (tabFrames[split]?.minX ?? value.startLocation.x)
                                        dragging = split
                                    }
                                    dragX = value.location.x
                                    updatePreview(split, at: value.location.x)
                                }
                                .onEnded { value in
                                    updatePreview(split, at: value.location.x)
                                    if let preview { store.commitSplitOrder(preview) }
                                    withAnimation(.snappy(duration: 0.18)) { dragging = nil; preview = nil }
                                })
                            .contextMenu {
                                Button("Move left") { move(split, by: -1) }
                                Button("Move right") { move(split, by: 1) }
                            }
                    }
                }
                .animation(.snappy(duration: 0.18), value: displayed)
                .overlay(alignment: .topLeading) {
                    if let dragging, let frame = tabFrames[dragging] {
                        tab(dragging)
                            .frame(width: frame.width)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                            .offset(x: dragX - dragAnchor)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .coordinateSpace(name: "splitTabs")
                .onPreferenceChange(SplitFramesKey.self) { tabFrames = $0 }
                .padding(.trailing, MailListGrid.rowInset)
                .animation(.snappy(duration: 0.18), value: store.split)
            }
            .onChange(of: store.split) { proxy.scrollTo(store.split, anchor: .center) }
            .onAppear { proxy.scrollTo(store.split, anchor: .center) }
            }
            IconButton(systemImage: "slider.horizontal.3", title: "Split Inbox settings", shortcut: nil) {
                store.openSettings(tab: .tags)
            }
            .padding(.leading, 8)
        }
        .padding(.leading, MailListGrid.senderInset)
        .frame(height: 46)
    }

    private func updatePreview(_ split: InboxSplit, at x: CGFloat) {
        guard let from = displayed.firstIndex(of: split),
              let target = displayed.filter({ $0 != split }).min(by: {
                  abs((tabFrames[$0]?.midX ?? .infinity) - x) < abs((tabFrames[$1]?.midX ?? .infinity) - x)
              }), let to = displayed.firstIndex(of: target), let frame = tabFrames[target],
              (from < to && x > frame.midX) || (from > to && x < frame.midX) else { return }
        preview = InboxSplit.moving(split, onto: target, in: displayed)
    }

    private func move(_ split: InboxSplit, by offset: Int) {
        let tabs = store.visibleSplits
        guard let index = tabs.firstIndex(of: split), tabs.indices.contains(index + offset) else { return }
        store.moveSplit(split, onto: tabs[index + offset])
    }

    private func tab(_ split: InboxSplit) -> some View {
        SplitTabButton(
            split: split,
            selected: store.split == split,
            hasUnread: store.unreadSplitCounts.count(for: split) > 0,
            count: store.splitCounts.count(for: split),
            underline: underline
        ) {
            // No animation here: animating the list swap is what made switching feel slow. Only the underline moves.
            store.setSplit(split)
        }
    }
}

private struct SplitFramesKey: PreferenceKey {
    static var defaultValue: [InboxSplit: CGRect] { [:] }
    static func reduce(value: inout [InboxSplit: CGRect], nextValue: () -> [InboxSplit: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct SplitTabButton: View {
    let split: InboxSplit
    let selected: Bool
    let hasUnread: Bool
    let count: Int
    let underline: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    // Names lead the navigation, as in Superhuman; counts are secondary.
                    Text(split.title)
                        .font(.system(size: 13.5, weight: selected ? .semibold : (hasUnread ? .medium : .regular)))
                        .foregroundStyle(selected || hasUnread || hovering ? Color.primary : Color.secondary)
                    if count > 0 && count <= 999 {
                        Text(count.formatted()).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                ZStack {
                    if selected {
                        Capsule()
                            .fill(Theme.accent)
                            .frame(height: 2)
                            .matchedGeometryEffect(id: "underline", in: underline)
                    } else {
                        Capsule()
                            .fill(Color.primary.opacity(hovering ? 0.15 : 0))
                            .frame(height: 2)
                    }
                }
            }
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .onHover { hovering = $0 }
    }
}

/// Shown instead of tabs outside the inbox and for search results.
private struct ListTitle: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        HStack(spacing: 8) {
            Text(store.isSearching ? "Search results" : store.mailbox.title)
                .font(.system(size: 13.5, weight: .semibold))
            Spacer()
            if store.isSearching {
                Text("All mail on this Mac").font(.system(size: 11.5)).foregroundStyle(.tertiary)
            } else if store.mailbox != .inbox {
                Button("Back to Inbox") { store.setMailbox(.inbox) }
                    .buttonStyle(.textLink)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

// MARK: - Empty state and hints

private struct EmptyListView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if isFirstSync { ProgressView().controlSize(.small) }
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if isUnreadFilter && !isFirstSync {
                Button("Show all mail") { store.toggleUnreadOnly() }
                    .buttonStyle(.textLink)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.top, 6)
            }
        }
        // Sit a little above center, where the eye lands, rather than dead center.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 120)
    }

    /// Only the very first download, before anything is stored, gets the "downloading" message.
    private var isFirstSync: Bool { !store.hasStoredMail && (store.isSyncing || store.lastSynced == nil) }
    private var isWholeInbox: Bool { store.mailbox == .inbox && store.split == .everything }
    private var isUnreadFilter: Bool { store.unreadOnly && store.mailbox == .inbox && !store.isSearching }

    private var title: String {
        if store.isSearching { return "No matches" }
        if isFirstSync { return "Downloading your mail" }
        if store.mailbox == .reminders { return "No reminders" }
        if isUnreadFilter { return "You're all caught up" }
        if isWholeInbox { return "Inbox zero" }
        return store.mailbox == .inbox ? "Nothing in \(store.split.title)" : "Nothing in \(store.mailbox.title)"
    }

    private var subtitle: String {
        if store.isSearching { return "Search covers all mail stored on this Mac." }
        if isFirstSync { return "It's stored on this Mac, so it'll be instant from now on." }
        if store.mailbox == .reminders { return "Press H on a conversation to be reminded about it, or ask for a reminder when you send." }
        if isUnreadFilter { return store.split == .everything ? "Nothing unread." : "Nothing unread in \(store.split.title)." }
        if isWholeInbox { return "Nothing needs you right now." }
        return "Press Tab for the next split."
    }
}

/// Says plainly when an account needs signing in again, so an inbox never goes quietly stale.
/// Below it, a dismissable line when profile photos need permission or the People API.
private struct AccountNotices: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("ui.photoNoticeDismissed") private var photoNoticeDismissed = false

    var body: some View {
        if !store.signedOutAccounts.isEmpty {
            notice(
                icon: "person.crop.circle.badge.exclamationmark", tint: .orange, emphasis: true,
                message: signedOutMessage, action: "Sign in again", help: signInHelp(store.signedOutAccounts)
            ) { signIn(store.signedOutAccounts) }
        }
        if !photoNoticeDismissed, let photo = photoNotice {
            notice(icon: "person.crop.circle", tint: .secondary, emphasis: false, message: photo.message, action: photo.action, help: photo.help,
                   onDismiss: { photoNoticeDismissed = true }, perform: photo.perform)
        }
    }

    private var signedOutMessage: String {
        let emails = store.signedOutAccounts
        return emails.count == 1
            ? "\(emails[0]) is signed out. It isn't syncing until you sign in again."
            : "\(emails.joined(separator: ", ")) are signed out. They aren't syncing until you sign in again."
    }

    private var photoNotice: (message: String, action: String, help: String, perform: () -> Void)? {
        let access = store.photoAccess.filter { !store.signedOutAccounts.contains($0.key) }
        if let link = access.values.lazy.compactMap({ if case .apiDisabled(let link) = $0 { link } else { nil } }).first ?? (access.values.contains(.apiDisabled(nil)) ? URL(string: "https://console.cloud.google.com/apis/library/people.googleapis.com") : nil) {
            return ("Profile photos need the People API turned on in your Google Cloud project.", "Turn On…",
                    "Opens Google Cloud Console. Click Enable, then AverageHuman fetches photos on its next refresh.", { NSWorkspace.shared.open(link) })
        }
        let needed = access.filter { $0.value == .needsPermission }.map(\.key).sorted()
        guard !needed.isEmpty else { return nil }
        let who = needed.count == 1 ? needed[0] : needed.joined(separator: ", ")
        return ("Sign in again to show profile photos for \(who).", "Sign in again", signInHelp(needed), { signIn(needed) })
    }

    private func signInHelp(_ emails: [String]) -> String {
        emails.count == 1 ? "Opens Google sign-in for \(emails[0])." : "Opens Settings, where each account has its own Sign in again button."
    }

    /// One account goes straight to Google with it preselected; several go to Settings, one button each.
    private func signIn(_ emails: [String]) {
        if emails.count == 1, store.hasGoogleClient {
            store.addAccount(hint: emails[0])
        } else {
            store.openSettings(tab: .accounts)
        }
    }

    private func notice(
        icon: String, tint: Color, emphasis: Bool, message: String, action: String, help: String,
        onDismiss: (() -> Void)? = nil, perform: @escaping () -> Void
    ) -> some View {
        ContentColumn {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(message)
                    .font(.system(size: 12.5, weight: emphasis ? .medium : .regular))
                    .foregroundStyle(emphasis ? .primary : .secondary)
                    .lineLimit(2)
                Spacer()
                Button(store.isSigningIn && action == "Sign in again" ? "Waiting for Google…" : action, action: perform)
                    .buttonStyle(.textLink)
                    .font(.system(size: 12.5, weight: .medium))
                    .disabled(store.isSigningIn)
                    .help(help)
                if let onDismiss {
                    Button(action: onDismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .clickable()
                        .help("Hide. Settings › Accounts still shows it.")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(emphasis ? Color.orange.opacity(0.10) : Color.primary.opacity(0.03))
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}

// Split titles align with sender names; status marks occupy a separate fixed gutter.
private enum MailListGrid {
    static let rowInset: CGFloat = 14
    static let senderWidth: CGFloat = 190
    static let columnGap: CGFloat = 14
    static let statusWidth: CGFloat = 12
    static let statusGap: CGFloat = 10
    static let senderInset = rowInset + statusWidth + statusGap
    static let rowHeight: CGFloat = 38
}

// MARK: - Row

struct ThreadRow: View {
    @EnvironmentObject private var store: AppStore
    let thread: ThreadSummary
    let isSelected: Bool
    let account: Account?
    var hiddenTag: String?
    /// In Reminders, the time it comes back replaces the date.
    var showsDue = false
    let tagColor: (String) -> Int

    @State private var hovering = false
    // Important is represented by its split, not a per-message label pill.
    private var tags: [String] { thread.tags.filter { $0 != Tag.important.name && $0 != hiddenTag && store.enabledTagNames.contains($0) } }

    var body: some View {
        HStack(spacing: MailListGrid.columnGap) {
            HStack(spacing: MailListGrid.statusGap) {
                // All status symbols share one center line; no sideways jump for stars.
                VStack(spacing: 3) {
                    if thread.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10)).foregroundStyle(.yellow)
                            .help("Starred").accessibilityLabel("Starred")
                    }
                    if thread.isUnread {
                        Circle().fill(Color.blue).frame(width: 6, height: 6)
                            .help("Unread").accessibilityLabel("Unread")
                    }
                    if thread.showsReturnedReminder {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6)
                            .help("Reminder returned").accessibilityLabel("Reminder returned")
                    }
                }
                .frame(width: MailListGrid.statusWidth, height: 30)
                Text(Addresses.displayName(name: thread.fromName, email: thread.fromEmail))
                    .font(.system(size: 13.5, weight: thread.isUnread ? .semibold : .regular))
                    .foregroundStyle(thread.isUnread ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: MailListGrid.senderWidth, alignment: .leading)

            HStack(spacing: 8) {
                Text(thread.subject.isEmpty ? "(no subject)" : thread.subject)
                    .font(.system(size: 13.5, weight: thread.isUnread ? .semibold : .regular))
                    .foregroundStyle(thread.isUnread ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .layoutPriority(1)
                if thread.messageCount > 1 {
                    Text("\(thread.messageCount)").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text(thread.snippet)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(tags.prefix(2), id: \.self) { tag in
                        TagPill(name: tag, colorIndex: tagColor(tag), compact: true)
                    }
                    if tags.count > 2 {
                        Text("+\(tags.count - 2)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    }
                }
                .fixedSize()
            }
            if thread.hasAttachments {
                Image(systemName: "paperclip").font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            if let account {
                AccountDot(colorIndex: account.colorIndex, size: 6).help(account.email)
            }
            ZStack(alignment: .trailing) {
                HStack(spacing: 4) {
            if let reminder = thread.reminder, showsDue, reminder.isPending {
                HStack(spacing: 4) {
                    Image(systemName: "bell")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(reminder.isSomeday ? "Someday" : ReminderTime.short(reminder.due))
                        .font(.system(size: 12).monospacedDigit())
                }
                .foregroundStyle(Theme.accent)
                .frame(minWidth: 58, alignment: .trailing)
                .help(ReminderText.waiting(reminder))
            } else {
                if let reminder = thread.reminder {
                    reminderMark(reminder)
                }
                Text(thread.date.listLabel)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(thread.isUnread ? .secondary : .tertiary)
                    .frame(minWidth: 58, alignment: .trailing)
            }
                }.opacity(hovering ? 0 : 1)
                if hovering {
                    HStack(spacing: 0) {
                        IconButton(systemImage: "checkmark", title: "Mark done", shortcut: "E") { store.selectedID = thread.id; store.archive() }
                        IconButton(systemImage: "bell", title: "Remind me", shortcut: "H") { store.selectedID = thread.id; store.showReminderPicker() }
                        AverageHumanCommandButton { store.selectedID = thread.id; store.openPalette() }
                    }
                }
            }.frame(width: 94, alignment: .trailing)

        }
        .padding(.horizontal, MailListGrid.rowInset)
        .frame(height: MailListGrid.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? Theme.accent.opacity(0.17) : (hovering ? Color.primary.opacity(0.035) : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .zIndex(hovering ? 1 : 0)
    }

    /// A quiet mark beside the date: a reminder waiting, or one that just brought this back.
    @ViewBuilder
    private func reminderMark(_ reminder: Reminder) -> some View {
        if reminder.isPending {
            Image(systemName: "bell")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .help(ReminderText.waiting(reminder))
        }
    }
}

/// How reminders are described in tooltips and the reader.
enum ReminderText {
    static func waiting(_ reminder: Reminder) -> String {
        if reminder.isSomeday { return "Someday · no scheduled return" }
        let when = ReminderTime.describe(reminder.due)
        return (reminder.kind == .remind || reminder.kind == .snooze) ? "Reminding you \(when)" : "Reminding you \(when) if there's no reply"
    }

    static func woke(_ reminder: Reminder) -> String {
        guard reminder.kind == .followUp || reminder.kind == .snoozeIfNoReply else { return "Reminder" }
        let sent = reminder.since.map { " since you wrote \($0.formatted(.relative(presentation: .named)))" } ?? ""
        return "No reply\(sent)"
    }
}
