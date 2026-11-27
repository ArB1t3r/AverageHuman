import AppKit
import Combine
import AverageHumanCore
import SwiftUI

extension Notification.Name {
    static let averagehumanDataChanged = Notification.Name("AverageHumanDataChanged")
    static let averagehumanTaggerStatus = Notification.Name("AverageHumanTaggerStatus")
    static let averagehumanDemoAttach = Notification.Name("AverageHumanDemoAttach")
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var canUndo: Bool
    var isError: Bool
}

struct PaletteCommand: Identifiable {
    let id = UUID()
    var title: String
    var section: String
    var systemImage: String
    var shortcut: String?
    var action: () -> Void
}

enum PaletteMode: Equatable {
    case everything
    case tags
}

/// The app's state and the actions the UI and keyboard can take. Everything here runs on the main actor;
/// network and model work happens in `SyncEngine` and `Tagger`.
@MainActor
final class AppStore: ObservableObject {
    @Published var showRecentOpens = false
    @Published var contactPaneOverride: EmailAddress?
    @Published var showContactPane = true
    func inspectContact(name: String, email: String) {
        guard !email.isEmpty else { return }
        let contact = EmailAddress(name: name, email: email)
        if contactPaneOverride != contact { contactPaneOverride = contact }
        if showRecentOpens { showRecentOpens = false }
        if !showContactPane { showContactPane = true }
    }
    lazy var tracking = TrackingFeed(store: self)
    lazy var draftRecovery = DraftRecoveryModel(repo: repo)

    // MARK: Data

    @Published private(set) var accounts: [Account] = []
    @Published private(set) var tags: [Tag] = [] {
        didSet { enabledTagNames = Set(tags.filter(\.isSplit).map(\.name)) }
    }
    private(set) var enabledTagNames: Set<String> = []
    @Published private(set) var threads: [ThreadSummary] = []
    @Published private(set) var unreadCounts: [String: Int] = [:]
    @Published private(set) var splitCounts = SplitCounts()
    /// Unread conversations per split. Only used to decide where to show a quiet "something new" dot.
    @Published private(set) var unreadSplitCounts = SplitCounts()

    // MARK: What's showing

    @Published private(set) var scope: String?
    @Published private(set) var mailbox: Mailbox = .inbox
    @Published private(set) var split: InboxSplit = .tag("Important")
    @Published private(set) var searchContacts: [Contact] = []
    @Published private(set) var recentSearches: [String] = []
    private var searchContactsLoading = false
    private var searchContactsDate = Date.distantPast

    func prepareSearchSuggestions() {
        recentSearches = defaults.stringArray(forKey: "search.history") ?? []
        guard !searchContactsLoading, Date().timeIntervalSince(searchContactsDate) > 60 else { return }
        searchContactsLoading = true
        let historyCache = contactHistoryCache
        Task {
            let contacts = await Task.detached(priority: .userInitiated) {
                let history = await historyCache.history()
                var byEmail = Dictionary(uniqueKeysWithValues: ContactBook(history: history).contacts.map { ($0.email.lowercased(), $0) })
                // Searching must include automated senders, unlike the compose recipient picker.
                for sender in history.senders where byEmail[sender.email.lowercased()] == nil {
                    byEmail[sender.email.lowercased()] = Contact(name: sender.name, email: sender.email, score: Double(sender.count))
                }
                return byEmail.values.sorted { $0.score == $1.score ? $0.email < $1.email : $0.score > $1.score }
            }.value
            searchContacts = contacts
            searchContactsDate = Date()
            searchContactsLoading = false
        }
    }

    func clearSearchHistory() {
        recentSearches = []
        defaults.removeObject(forKey: "search.history")
    }

    func rememberSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 4096 else { return }
        recentSearches.removeAll { $0 == query }
        recentSearches.insert(query, at: 0)
        recentSearches = Array(recentSearches.prefix(20))
        defaults.set(recentSearches, forKey: "search.history")
    }

    var messageDetailsOpen = false
    var messageDetailsDismissedAt = Date.distantPast
    var dismissMessageDetails: (() -> Void)?
    @Published var searchMode = false
    @Published var searchText = ""
    @Published var selectedID: ThreadSummary.ID? {
        didSet {
            if selectedID != oldValue {
                contactPaneOverride = nil
                prepareNearbyMessages()
                if let thread = selectedThread, openThread == nil { prepareLikelyThread(thread) }
            }
        }
    }
    private var readerPrefetch: Task<Void, Never>?
    private var offlinePreparation: Task<Void, Never>?
    private var hoverPreparation: Task<Void, Never>?
    private var offlineQuery: ThreadQuery?
    struct ReaderPreview {
        let thread: ThreadSummary
        let messages: [MailMessage]
    }
    @Published var readerPreview: ReaderPreview?
    let readerViewport = ReaderViewport()
    lazy var readerLoader = ReaderMessageLoader(repo: repo)
    lazy var contactHistoryCache = ContactHistoryCache(repo: repo)
    var readerNavigationStart = ProcessInfo.processInfo.systemUptime
    @Published var readerDisplayedID: String?
    @Published private(set) var openThread: ThreadSummary?
    @Published private(set) var openMessages: [MailMessage] = []
    @Published var remoteContentAllowed: Set<ThreadSummary.ID> = []

    // MARK: Status

    @Published private(set) var isSyncing = false
    /// Whether any mail is stored at all. Separates "your first sync is running" from "this view is empty".
    @Published private(set) var hasStoredMail = false
    /// Accounts that have to be signed in again: their sign-in is missing (a Keychain reset, say) or Google ended it.
    @Published private(set) var signedOutAccounts: [String] = []
    /// Accounts whose sign-in Google revoked or expired, found by a failed sync.
    @Published private(set) var expiredSignIns: Set<String> = []
    /// Whether each account lets AverageHuman fetch profile photos.
    @Published private(set) var photoAccess: [String: PhotoAccess] = [:]
    private var photosRefreshed: Date?
    /// Profile photos on disk. Not used in demo mode.
    let avatars: AvatarStore?
    @Published private(set) var lastSynced: Date?
    @Published private(set) var syncErrors: [String: String] = [:]
    @Published private(set) var taggerStatus = TaggerStatus()
    @Published private(set) var isSigningIn = false
    @Published private(set) var onboardingStep: OnboardingStep = .connectAccount
    @Published private(set) var toast: Toast?

    // MARK: Overlays

    @Published var showPalette = false
    @Published var paletteMode: PaletteMode = .everything
    @Published var showHelp = false
    /// The conversation the reminder picker is choosing a time for.
    @Published var reminderTarget: ThreadSummary?
    /// Your schedule, for the calendar view and the agenda.
    let calendar = CalendarModel()
    /// The day view (g c) is showing in place of the mail list.
    @Published private(set) var showCalendar = false
    /// The day the calendar view shows.
    @Published private(set) var calendarDay = Calendar.current.startOfDay(for: Date())
    /// The quick agenda (t) is open over whatever's on screen.
    @Published var showAgenda = false
    @Published var draft: Draft?
    /// Recipient suggestions for the To and Cc fields. Rebuilt in the background each time a message is started.
    @Published private(set) var contactBook = ContactBook()
    private var contactsLoading = false
    @Published var showSidebar = false {
        didSet { defaults.set(showSidebar, forKey: "ui.showSidebar") }
    }
    /// The inbox shows only conversations with something unread. Remembered between launches.
    @Published private(set) var unreadOnly = false

    /// Where preferences live. Demo mode uses its own, emptied at launch, so it never changes the real app's settings.
    let defaults: UserDefaults
    static let demoDefaultsSuite = "app.averagehuman.mail.demo"
    /// Conversations read while the unread filter is on stay listed until you change views.
    private var keptVisible: Set<ThreadSummary.ID> = []
    /// How many conversations the list holds. Grows a page at a time as you scroll.
    private var listLimit = AppStore.pageSize
    static let pageSize = 100
    @Published private(set) var focusSearchRequest = 0
    @Published var searchFocusPending = false

    @Published private(set) var isFullScreen = false
    private(set) weak var mainWindow: NSWindow?
    private var backgroundWindowDelegate: BackgroundWindowDelegate?
    /// The open conversation's scroll view, so the keyboard can scroll it.
    weak var readerScrollView: NSScrollView?

    /// Remembers the main window and tracks full screen, where the traffic lights are hidden.
    func attach(to window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        // SwiftUI installs its own delegate while mounting the scene. Attach after that pass.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.mainWindow === window else { return }
            let closeDelegate = BackgroundWindowDelegate(forwarding: window.delegate)
            self.backgroundWindowDelegate = closeDelegate
            window.delegate = closeDelegate
            window.standardWindowButton(.closeButton)?.target = closeDelegate
            window.standardWindowButton(.closeButton)?.action = #selector(BackgroundWindowDelegate.hideWindow(_:))
        }
        isFullScreen = window.styleMask.contains(.fullScreen)
        DemoData.applyWindowOptions(to: window)
        // Replace, don't add: the window is recreated each time it's reopened from the Dock.
        windowSubscriptions.removeAll()
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.publisher(for: name, object: window)
                .sink { [weak self, weak window] _ in self?.isFullScreen = window?.styleMask.contains(.fullScreen) ?? false }
                .store(in: &windowSubscriptions)
        }
    }

    let repo: MailRepository
    let secrets: SecretStore
    private let sync: SyncEngine
    private let tagger: Tagger
    let isDemo: Bool
    private var sendingDrafts: Set<UUID> = []
    /// Fetches, previews and saves attachments.
    lazy var attachmentFiles = AttachmentFiles { [sync] ref in
        try await sync.service(for: ref.account).data(for: ref.attachment, messageId: ref.messageId)
    }
    /// The file Quick Look is showing, and the files it can page through.
    @Published var quickLookURL: URL?
    @Published private(set) var quickLookItems: [URL] = []
    /// The previous mail store couldn't be unlocked and was set aside; mail downloads again.
    var startedWithFreshStore = false
    private var demoOnboardingCompleted: Bool? = true
    private var demoTaggingReviewed = true
    /// Undo for the toast currently on screen; it goes away with the toast.
    private var undoAction: (id: UUID, action: () throws -> Void)?
    /// The last Gmail change sent per account, so changes reach Gmail in the order they were made.
    private var remoteQueue: [String: Task<Void, Never>] = [:]
    private var windowSubscriptions = Set<AnyCancellable>()
    private var started = false
    private var reloadPending = false
    private var subscriptions = Set<AnyCancellable>()
    private var syncLoop: Task<Void, Never>?
    /// Sleeps until the next reminder is due.
    private var reminderTimer: Task<Void, Never>?
    private lazy var keyRouter = KeyRouter(store: self)

    static let syncInterval: Duration = .seconds(30)
    private let configurationSync = AccountConfigurationSync()
    @Published var configurationStatus = "Not connected"
    @Published private(set) var configurationBusy = false

    func configurationPairingCode(account: String) throws -> String? {
        try configurationSync.pairingCode(account: account, secrets: secrets)
    }

    func syncConfiguration(account: String? = nil, pairingCode: String? = nil, initialize: Bool = false) async {
        guard !isDemo, !configurationBusy,
              let email = account ?? defaults.string(forKey: AccountConfigurationSync.ownerKey),
              accounts.contains(where: { $0.email.lowercased() == email.lowercased() }) else { return }
        configurationBusy = true
        defer { configurationBusy = false }
        configurationStatus = "Syncing encrypted configuration…"
        do {
            try await configurationSync.sync(account: email, repo: repo, defaults: defaults, secrets: secrets,
                pairingCode: pairingCode, initialize: initialize)
            tags = repo.tags()
            splitOrder = defaults.stringArray(forKey: "ui.splitOrder") ?? []
            unreadOnly = defaults.bool(forKey: "ui.unreadOnly")
            reload()
            try await sync.loadClassifiedMail(email)
            reload()
            configurationStatus = "Synced · " + Date().formatted(date: .omitted, time: .shortened)
        } catch { configurationStatus = error.localizedDescription }
    }

    /// - Parameters:
    ///   - makeService: How to reach Gmail for an account. Defaults to the real API with Keychain tokens.
    ///   - isDemo: Demo stores keep onboarding state in memory, so they never touch the real app's settings.
    init(repo: MailRepository, secrets: SecretStore, makeService: SyncEngine.ServiceFactory? = nil, isDemo: Bool = false) {
        self.repo = repo
        self.secrets = secrets
        self.isDemo = isDemo
        avatars = isDemo ? nil : (try? AvatarStore.defaultDirectory()).map(AvatarStore.init(directory:))
        if isDemo, let demo = UserDefaults(suiteName: Self.demoDefaultsSuite) {
            demo.removePersistentDomain(forName: Self.demoDefaultsSuite)
            defaults = demo
        } else {
            defaults = .standard
        }
        let defaults = defaults
        var restoredSplitOrder = defaults.stringArray(forKey: "ui.splitOrder") ?? []
        restoredSplitOrder.removeAll { $0 == InboxSplit.everything.orderKey }
        if !defaults.bool(forKey: "ui.importantDefaultV1") {
            let key = InboxSplit.tag("Important").orderKey
            restoredSplitOrder = [key] + restoredSplitOrder.filter { $0 != key }
            defaults.set(restoredSplitOrder, forKey: "ui.splitOrder")
            defaults.set(true, forKey: "ui.importantDefaultV1")
        }
        splitOrder = restoredSplitOrder
        unreadOnly = defaults.bool(forKey: "ui.unreadOnly")

        _ = VerificationCodeAlerts.shared
        let notify: @Sendable () -> Void = {
            Task { @MainActor in NotificationCenter.default.post(name: .averagehumanDataChanged, object: nil) }
        }
        self.sync = SyncEngine(repo: repo, makeService: makeService ?? { email in
            guard let tokens = secrets.tokens(for: email) else { throw GmailError.notSignedIn(email) }
            let provider = OAuthTokenProvider(email: email, tokens: tokens, config: GoogleClientConfig.load(from: secrets), store: secrets)
            return GmailClient(tokens: provider)
        }, onChange: notify, onNewMessages: { messages in
            Task { @MainActor in VerificationCodeAlerts.shared.receive(messages) }
        })

        self.tagger = Tagger(
            repo: repo,
            modelProvider: { [suite = isDemo ? Self.demoDefaultsSuite : nil, secrets] in
                let preferences = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
                let engine = TaggingSettings.load(preferences).engine
                if engine == .off { return nil }
                if engine == .cloud {
                    let provider = AIProvider(rawValue: preferences.string(forKey: "tagging.provider") ?? "") ?? .openai
                    return CloudTagModel(provider: provider,
                        model: preferences.string(forKey: provider.modelKey) ?? provider.fallback[0],
                        apiKey: secrets.string(for: provider.keyName) ?? "")
                }
                if preferences.bool(forKey: "tagging.useWritingAPI") {
                    return APITagModel(configuration: WritingConfiguration(
                        endpoint: preferences.string(forKey: "writing.endpoint") ?? "https://api.openai.com/v1/chat/completions",
                        model: preferences.string(forKey: "writing.model") ?? "", apiKey: secrets.string(for: "writing.apiKey") ?? ""))
                }
                return await TaggingSettings.load(preferences).resolveModel()
            },
            onUpdate: { status in
                Task { @MainActor in
                    NotificationCenter.default.post(name: .averagehumanTaggerStatus, object: nil, userInfo: ["status": status])
                }
            }
        )
        // Decide between onboarding and the inbox before the first frame, so neither flashes.
        loadAccounts(checkSignIns: true)
    }

    static func live() -> AppStore {
        let store = makeLive()
        // The app delegate starts it, so sync runs even if the app launches without its window.
        current = store
        return store
    }

    private static func makeLive() -> AppStore {
        if CommandLine.arguments.contains("--demo") { return DemoData.store() }
        LegacySettings.migrateIfNeeded()
        do {
            // Encrypted at rest with a key from the Keychain. The first launch after updating converts the old,
            // unencrypted store in place. The UI gets its own read-only connection, so it never waits on a sync.
            let secrets = KeychainStore()
            let opened = try MailStore.open(path: try Database.defaultURL().path, secrets: secrets)
            let store = AppStore(repo: opened.repository, secrets: secrets)
            store.startedWithFreshStore = opened.startedFresh
            let cacheRoot = try Database.defaultURL().deletingLastPathComponent().appendingPathComponent("OfflineCache", isDirectory: true)
            Task {
                try? await OfflineFileCache.shared.configure(root: cacheRoot, key: opened.cacheKey)
                store.prepareOfflineWindow(force: true)
            }
            return store
        } catch {
            fatalError("AverageHuman couldn't open its mail store: \(error.localizedDescription)")
        }
    }

    /// Switches between the isolated sample mailbox and the real account setup.
    func relaunch(demo: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = demo ? ["--demo", "--windowed"] : []
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error { self.showToast(error.localizedDescription, isError: true) }
                else { NSApp.terminate(nil) }
            }
        }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        Task { do { try await draftRecovery.load() } catch { showToast("Couldn’t load recovered drafts: \(error.localizedDescription)", isError: true) } }
        Self.current = self
        AttachmentFiles.clearTemporaryFiles()
        loadAccounts()
        upgradeTagsIfNeeded()
        tags = repo.tags()
        split = defaultInboxSplit
        if isDemo { refreshMutationList() } else { reload(resetSelection: true) }
        flushPendingChanges()
        // Reminders that came due while AverageHuman wasn't running go off now.
        wakeDueReminders()
        calendar.makeSources = { [weak self] in self?.calendarSources() ?? [:] }
        // Fetched now, so the agenda opens with your day already in it.
        calendar.refresh()

        $searchText
            .removeDuplicates()
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.listLimit = AppStore.pageSize
                self?.reload(resetSelection: true)
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: .averagehumanDataChanged)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.contactHistoryCache.invalidate() }
                self.searchContactsDate = .distantPast
                self.scheduleReload()
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: .averagehumanTaggerStatus)
            .compactMap { $0.userInfo?["status"] as? TaggerStatus }
            .sink { [weak self] status in
                self?.taggerStatus = status
                self?.scheduleReload()
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.syncNow()
                // Badge permission may have changed in System Settings.
                ReminderNotifier.shared.refreshBadgeSetting()
            }
            .store(in: &subscriptions)

        keyRouter.install()
        if let avatars { AvatarImages.shared.loaded(avatars, updated: []) }
        DemoData.applyLaunchOptions(to: self)
        if startedWithFreshStore {
            showToast("AverageHuman couldn't unlock its saved mail, so it's downloading it again.", isError: true)
        }
        syncLoop = Task { [weak self] in
            while !Task.isCancelled {
                self?.syncNow()
                try? await Task.sleep(for: Self.syncInterval)
            }
        }
    }

    // MARK: Loading

    /// - Parameter checkSignIns: Re-read sign-in state from the Keychain. That's slow-ish, so it happens only at launch
    ///   and when it can have changed (accounts added or removed, a sync reporting a missing sign-in), not every sync.
    private func loadAccounts(checkSignIns: Bool = false) {
        accounts = repo.accounts()
        if checkSignIns {
            hasGoogleClient = isDemo || googleConfig.isComplete
            // Demo accounts never have stored sign-ins; don't call them signed out.
            let missing = isDemo ? [] : accounts.map(\.email).filter { secrets.tokens(for: $0) == nil }
            signedOutAccounts = accounts.map(\.email).filter { missing.contains($0) || expiredSignIns.contains($0) }
        } else {
            signedOutAccounts.removeAll { email in !accounts.contains { $0.email == email } }
        }
        if let scope, !accounts.contains(where: { $0.email == scope }) { self.scope = nil }
        refreshOnboarding()
    }

    // MARK: Onboarding

    private var onboardingCompleted: Bool? {
        get { isDemo ? demoOnboardingCompleted : UserDefaults.standard.object(forKey: OnboardingStep.completedKey) as? Bool }
        set {
            if isDemo { demoOnboardingCompleted = newValue } else { UserDefaults.standard.set(newValue, forKey: OnboardingStep.completedKey) }
        }
    }

    private var taggingReviewed: Bool {
        get { isDemo ? demoTaggingReviewed : UserDefaults.standard.bool(forKey: OnboardingStep.taggingReviewedKey) }
        set {
            if isDemo { demoTaggingReviewed = newValue } else { UserDefaults.standard.set(newValue, forKey: OnboardingStep.taggingReviewedKey) }
        }
    }

    private func refreshOnboarding() {
        // Starting from no accounts means running the whole flow, including tagging and the optional assistant step.
        if accounts.isEmpty {
            if onboardingCompleted != false { onboardingCompleted = false }
            if taggingReviewed { taggingReviewed = false }
        }
        let step = demoOnboardingStep
            ?? OnboardingStep.current(hasAccounts: !accounts.isEmpty, completed: onboardingCompleted, taggingReviewed: taggingReviewed)
        if step != onboardingStep {
            withAnimation(.snappy(duration: 0.25)) { onboardingStep = step }
        }
    }

    /// Leaves the tagging step, starting the tagger with whatever was chosen.
    func finishTaggingSetup() {
        taggingReviewed = true
        refreshOnboarding()
        runTagger()
    }

    func finishOnboarding() {
        onboardingCompleted = true
        refreshOnboarding()
    }

    /// For demo screenshots of onboarding after mail is connected.
    /// Demo only: shows an onboarding step even though the demo has accounts, for screenshots.
    func showDemoOnboarding(_ step: OnboardingStep) {
        guard isDemo else { return }
        demoOnboardingStep = step
        onboardingStep = step
    }

    /// Demo only: an onboarding step to keep showing, whatever the accounts say.
    private var demoOnboardingStep: OnboardingStep?

    func restartOnboarding(at step: OnboardingStep) {
        onboardingCompleted = false
        taggingReviewed = step == .connectAssistant
        refreshOnboarding()
    }

    /// Coalesces bursts of change notifications (a sync stores many batches) into one reload.
    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.reloadPending = false
            self?.reload()
        }
    }

    var currentQuery: ThreadQuery {
        let search = SearchQuery.parse(searchText)
        // Splits divide the inbox; other mailboxes and search results show everything.
        let inInbox = mailbox == .inbox && search == nil
        return ThreadQuery(
            account: scope, mailbox: mailbox, split: inInbox ? self.split : .everything, search: search,
            unreadOnly: inInbox && unreadOnly, keepVisible: keptVisible, limit: listLimit
        )
    }

    private var listGeneration = 0
    private var reloadTask: Task<Void, Never>?
    private var pageTask: Task<Void, Never>?
    private var nextPage: ThreadCursor?
    private var loadingPage = false
    @Published private(set) var changingList = false
    private var openTask: Task<Void, Never>?
    private var pendingOpen: ThreadSummary?
    private var openGeneration = 0

    /// Append just one page. Refreshes invalidate this cursor before publishing new results.
    func loadMoreIfNeeded(after thread: ThreadSummary) {
        guard !loadingPage, !changingList, let cursor = nextPage,
              let index = threads.firstIndex(where: { $0.id == thread.id }),
              index >= threads.count - 20 else { return }
        loadingPage = true
        let generation = listGeneration, repo = repo
        var query = currentQuery
        query.limit = Self.pageSize
        query.after = cursor
        pageTask = Task {
            let page = await Task.detached(priority: .userInitiated) { repo.page(query) }.value
            guard !Task.isCancelled, generation == listGeneration else { return }
            loadingPage = false
            let existing = Set(threads.map(\.id))
            threads.append(contentsOf: page.threads.filter { !existing.contains($0.id) })
            nextPage = page.next
            listLimit = max(Self.pageSize, threads.count)
        }
    }

    func reload(resetSelection: Bool = false) {
        listGeneration += 1
        let generation = listGeneration
        reloadTask?.cancel(); pageTask?.cancel(); loadingPage = false
        nextPage = nil
        changingList = changingList || resetSelection
        let reset = changingList
        let query = currentQuery, repo = repo
        let open = openThread.map { ThreadKey(account: $0.account, threadId: $0.threadId) }
        let readerGeneration = openGeneration
        reloadTask = Task {
            do {
                let snapshot = try await Task.detached(priority: .userInitiated) { try repo.listSnapshot(query, open: open) }.value
                guard !Task.isCancelled, generation == listGeneration, query == currentQuery else { return }
                changingList = false
                applyPage(snapshot.page, resetSelection: reset)
                applyCounts(snapshot)
                if readerGeneration == openGeneration, let open, open.id == openThread?.id, let messages = snapshot.messages {
                    if messages.isEmpty { closeThread() }
                    else if messages != openMessages { openMessages = messages }
                }
            } catch {
                guard generation == listGeneration, !Task.isCancelled else { return }
                changingList = false
                showToast("Couldn’t refresh mail: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func applyCounts(_ snapshot: MailListSnapshot) {
        if unreadCounts != snapshot.unreadCounts { unreadCounts = snapshot.unreadCounts; updateDockBadge() }
        if hasStoredMail != snapshot.hasMail { hasStoredMail = snapshot.hasMail }
        if splitCounts != snapshot.splitCounts { splitCounts = snapshot.splitCounts }
        if unreadSplitCounts != snapshot.unreadSplitCounts { unreadSplitCounts = snapshot.unreadSplitCounts }
    }

    private func applyPage(_ page: ThreadPage, resetSelection: Bool) {
        let previous = threads
        let previousIndex = selectedID.flatMap { id in previous.firstIndex { $0.id == id } }
        if page.threads != threads { threads = page.threads }
        nextPage = page.next
        if resetSelection || selectedID == nil { selectedID = threads.first?.id }
        else if let id = selectedID, !threads.contains(where: { $0.id == id }) {
            selectedID = threads.isEmpty ? nil : threads[min(previousIndex ?? 0, threads.count - 1)].id
        }
        if resetSelection || threads != previous {
            if let thread = selectedThread, openThread == nil { prepareLikelyThread(thread) }
            prepareNearbyMessages()
            prepareOfflineWindow(force: resetSelection)
        }
    }

    /// A keyboard mutation must choose its next row before another key can act. Only
    /// indexed row metadata is read here; counts and open bodies refresh asynchronously.
    private func refreshMutationList() {
        listGeneration += 1
        reloadTask?.cancel(); pageTask?.cancel(); loadingPage = false
        changingList = false
        applyPage(repo.page(currentQuery), resetSelection: false)
        scheduleReload()
    }

    // MARK: Navigation

    var selectedThread: ThreadSummary? {
        selectedID.flatMap { id in threads.first { $0.id == id } }
    }

    /// The thread actions apply to: the open one, otherwise the selected one. None in Drafts: a reply draft's row
    /// stands for the draft, and archiving or trashing would act on the conversation it belongs to.
    var currentThread: ThreadSummary? { changingList || effectiveMailbox == .drafts ? nil : pendingOpen ?? openThread ?? selectedThread }

    var isSearching: Bool { SearchQuery.parse(searchText) != nil }

    var effectiveMailbox: Mailbox { currentQuery.effectiveMailbox }

    func setScope(_ email: String?) {
        guard scope != email || openThread != nil else { return }
        scope = email
        keptVisible = []
        listLimit = Self.pageSize
        closeThread()
        reload(resetSelection: true)
    }

    func setMailbox(_ mailbox: Mailbox) {
        searchMode = false
        showCalendar = false
        self.mailbox = mailbox
        split = defaultInboxSplit
        keptVisible = []
        listLimit = Self.pageSize
        searchText = ""
        closeThread()
        reload(resetSelection: true)
    }

    @Published var splitOrder: [String] = []

    func moveSplit(_ source: InboxSplit, onto target: InboxSplit) {
        let all = InboxSplit.ordered(tags.filter(\.isSplit).map { .tag($0.name) } + [.other], keys: splitOrder)
        splitOrder = InboxSplit.moving(source, onto: target, in: all).map(\.orderKey)
        defaults.set(splitOrder, forKey: "ui.splitOrder")
    }

    func commitSplitOrder(_ visible: [InboxSplit]) {
        let all = InboxSplit.ordered(tags.filter(\.isSplit).map { .tag($0.name) } + [.other], keys: splitOrder)
        let selected = Set(visible)
        var iterator = visible.filter { all.contains($0) }.makeIterator()
        splitOrder = all.map { selected.contains($0) ? (iterator.next() ?? $0).orderKey : $0.orderKey }
        defaults.set(splitOrder, forKey: "ui.splitOrder")
    }

    private var defaultInboxSplit: InboxSplit {
        tags.contains(where: { $0.name == "Important" && $0.isSplit }) ? .tag("Important") : .other
    }

    /// The split inbox tabs to show right now.
    var visibleSplits: [InboxSplit] {
        guard mailbox == .inbox, !isSearching else { return [] }
        return InboxSplit.ordered(InboxSplit.visible(tags: tags, counts: splitCounts, selected: split), keys: splitOrder)
    }

    /// Shows one split of the inbox.
    func setSplit(_ split: InboxSplit) {
        searchMode = false
        mailbox = .inbox
        searchText = ""
        if case .tag(let name) = split, !enabledTagNames.contains(name) {
            self.split = defaultInboxSplit
        } else {
            self.split = split == .everything ? defaultInboxSplit : split
        }
        keptVisible = []
        listLimit = Self.pageSize
        closeThread()
        reload(resetSelection: true)
    }

    /// ⇧U: show only unread conversations in the inbox, or everything again.
    func toggleUnreadOnly() {
        unreadOnly.toggle()
        defaults.set(unreadOnly, forKey: "ui.unreadOnly")
        keptVisible = []
        listLimit = Self.pageSize
        if mailbox != .inbox || isSearching { setMailbox(.inbox) } else { reload(resetSelection: true) }
    }

    /// Tab and Shift-Tab: move between splits, wrapping around.
    func cycleSplit(by offset: Int) {
        let splits = visibleSplits
        guard splits.count > 1 else { return }
        let index = splits.firstIndex(of: split) ?? 0
        setSplit(splits[(index + offset + splits.count) % splits.count])
    }

    func move(by offset: Int) {
        guard !changingList, !threads.isEmpty else { return }
        let current = (pendingOpen ?? openThread ?? selectedThread).flatMap { thread in threads.firstIndex { $0.id == thread.id } }
        let target = max(0, min(threads.count - 1, (current ?? -1) + offset))
        if openThread != nil || pendingOpen != nil {
            open(threads[target])
        } else {
            selectedID = threads[target].id
        }
    }

    /// Warm a bounded forward window from encrypted local mail, without WebKit or remote image requests.
    private func prepareNearbyMessages() {
        readerPrefetch?.cancel()
        guard let id = selectedID, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        let nearby = ReaderPrefetchPlan.indices(count: threads.count, selected: index, reading: openThread != nil).map { threads[$0] }
        let repo = repo.background
        let defaultAllow = !(defaults.object(forKey: "privacy.blockRemoteContent") as? Bool ?? true)
        let allowed = defaults.string(forKey: ImageSenders.storageKey) ?? ""
        let blocked = defaults.string(forKey: "privacy.blockedImageSenders") ?? ""
        let overrides = remoteContentAllowed
        readerPrefetch = Task {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            for thread in nearby {
                guard !Task.isCancelled else { return }
                let messages = await Task.detached(priority: .utility) {
                    repo.readerPrefetchMessages(account: thread.account, threadId: thread.threadId)
                }.value
                for message in messages {
                    guard !Task.isCancelled else { return }
                    let allow = overrides.contains(thread.id) || ImageSenders.allows(message.fromEmail,
                        defaultAllow: defaultAllow, allowed: allowed, blocked: blocked)
                    _ = await PreparedEmailCache.shared.prepare(message, allowRemoteContent: allow, priority: .utility)
                }
            }
        }
    }

    /// Hover/visible-row preparation supplements keyboard-selection lookahead without changing selection.
    func prepareLikelyThread(_ thread: ThreadSummary, debounce: Bool = false) {
        hoverPreparation?.cancel()
        let loader = readerLoader
        hoverPreparation = Task {
            if debounce {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            let messages = await loader.warm(ThreadKey(account: thread.account, threadId: thread.threadId))
            guard !Task.isCancelled else { return }
            if openThread == nil, !ProcessInfo.processInfo.isLowPowerModeEnabled, WarmReaderPolicy.eligible(messages, allowRemoteResources: UserDefaults.standard.bool(forKey: "privacy.preloadRemoteContent")) {
                readerPreview = ReaderPreview(thread: thread, messages: messages)
            }
            for message in messages {
                guard !Task.isCancelled else { return }
                let allow = remoteContentAllowed.contains(thread.id) || ImageSenders.allows(message.fromEmail,
                    defaultAllow: !(defaults.object(forKey: "privacy.blockRemoteContent") as? Bool ?? true),
                    allowed: defaults.string(forKey: ImageSenders.storageKey) ?? "",
                    blocked: defaults.string(forKey: "privacy.blockedImageSenders") ?? "")
                _ = await PreparedEmailCache.shared.prepare(message, allowRemoteContent: allow, priority: .utility)
            }
        }
    }

    /// Process a broad local window gradually. Unlike the small interactive window this persists across launches.
    private func prepareOfflineWindow(force: Bool = false) {
        var query = currentQuery
        query.limit = 1250
        guard force || query != offlineQuery else { return }
        offlineQuery = query
        offlinePreparation?.cancel()
        guard !isDemo else { return }
        let repo = repo.background
        let defaultAllow = !(defaults.object(forKey: "privacy.blockRemoteContent") as? Bool ?? true)
        let allowed = defaults.string(forKey: ImageSenders.storageKey) ?? ""
        let blocked = defaults.string(forKey: "privacy.blockedImageSenders") ?? ""
        offlinePreparation = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let candidates = await Task.detached(priority: .utility) { repo.threads(query) }.value
            var downloadedBytes = 0
            for (index, thread) in candidates.enumerated() {
                guard !Task.isCancelled else { return }
                while ProcessInfo.processInfo.isLowPowerModeEnabled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
                let messages = await Task.detached(priority: .utility) {
                    repo.readerPrefetchMessages(account: thread.account, threadId: thread.threadId)
                }.value
                for message in messages {
                    guard !Task.isCancelled else { return }
                    let allow = ImageSenders.allows(message.fromEmail, defaultAllow: defaultAllow, allowed: allowed, blocked: blocked)
                    _ = await PreparedEmailCache.shared.prepare(message, allowRemoteContent: allow, priority: .background, retainInMemory: false)
                    // Only recent small Gmail attachments; never arbitrary remote image URLs.
                    if defaults.object(forKey: "offline.preloadAttachments") as? Bool != false, index < 50, message.date > Date().addingTimeInterval(-30 * 86400) {
                        for attachment in message.attachments where attachment.size > 0 && attachment.size <= (defaults.bool(forKey: "offline.largerAttachments") ? 32 : 2) * 1024 * 1024 {
                            guard !Task.isCancelled else { return }
                            if downloadedBytes + attachment.size > 32 * 1024 * 1024 { break }
                            downloadedBytes += attachment.size
                            _ = try? await attachmentFiles.data(AttachmentRef(attachment: attachment, account: message.account, messageId: message.id))
                        }
                    }
                }
                // Yield between conversations instead of competing with interactive work.
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
        }
    }

    func open(_ thread: ThreadSummary? = nil, navigationStartedAt: TimeInterval? = nil) {
        guard !changingList, let thread = thread ?? selectedThread else { return }
        readerNavigationStart = navigationStartedAt ?? ProcessInfo.processInfo.systemUptime
        selectedID = thread.id
        if effectiveMailbox == .drafts { return openGmailDraft(thread) }
        if unreadOnly { keptVisible.insert(thread.id) }
        openGeneration += 1
        let generation = openGeneration, repo = repo
        openTask?.cancel()
        pendingOpen = thread
        openTask = Task {
            let messages = await Task.detached(priority: .userInitiated) {
                repo.threadMessages(account: thread.account, threadId: thread.threadId)
            }.value
            guard !Task.isCancelled, generation == openGeneration else { return }
            pendingOpen = nil
            guard !messages.isEmpty else { reload(); return }
            ReminderAlerts.shared.dismiss(account: thread.account, threadId: thread.threadId)
            openThread = thread
            openMessages = messages
            if thread.isUnread { markRead(thread) }
            fillInAttachments(thread)
            prepareNearbyMessages()
        }
    }

    /// Mail stored before AverageHuman kept attachments is fetched again when it's opened, so its files show up.
    private func fillInAttachments(_ thread: ThreadSummary) {
        guard !isDemo else { return }
        let sync = sync, repo = repo.background, generation = openGeneration
        Task {
            let missing = await Task.detached(priority: .utility) { repo.messagesMissingAttachments(account: thread.account, threadId: thread.threadId) }.value
            guard !missing.isEmpty, openThread?.id == thread.id, generation == openGeneration else { return }
            try? await sync.fillInAttachments(account: thread.account, ids: missing)
            let messages = await Task.detached(priority: .userInitiated) { repo.threadMessages(account: thread.account, threadId: thread.threadId) }.value
            guard openThread?.id == thread.id, generation == openGeneration else { return }
            if openMessages != messages { openMessages = messages }
        }
    }

    func closeThread() {
        openGeneration += 1
        openTask?.cancel()
        pendingOpen = nil
        openThread = nil
        openMessages = []
        readerDisplayedID = nil
        if let thread = selectedThread { prepareLikelyThread(thread) }
        // Under "Unread only", what you read while in the reader leaves the list once you're back in it.
        if !keptVisible.isEmpty {
            keptVisible = []
            reload()
        }
    }

    /// Esc: close the thread, then clear the search, then go back to the whole inbox.
    func back() {
        guard !messageDetailsOpen, Date().timeIntervalSince(messageDetailsDismissedAt) > 0.3 else { return }
        if openThread != nil || pendingOpen != nil {
            closeThread()
        } else if searchMode || !searchText.isEmpty {
            exitSearch()
        } else if split != defaultInboxSplit {
            setSplit(defaultInboxSplit)
        }
    }

    func exitSearch() {
        searchMode = false
        searchFocusPending = false
        searchText = ""
        mainWindow?.makeFirstResponder(nil)
    }

    func focusSearch() {
        searchMode = true
        showRecentOpens = false
        searchFocusPending = true
        showCalendar = false
        closeThread()
        focusSearchRequest += 1
    }

    func openPalette(_ mode: PaletteMode = .everything) {
        mainWindow?.makeFirstResponder(nil)
        paletteMode = mode
        showPalette = true
    }

    // MARK: Sync

    func syncNow() {
        guard !isSyncing, !accounts.isEmpty else { return }
        Task { await syncConfiguration() }
        flushPendingChanges()
        isSyncing = true
        let emails = accounts.map(\.email)
        let sync = sync
        let tagger = tagger
        // Tag alongside the sync rather than after it: the tagger keeps draining while new batches land,
        // so a long first sync doesn't leave the inbox untagged until every account finishes.
        Task.detached { await tagger.run() }
        Task {
            let errors = await withTaskGroup(of: (String, Error?).self) { group in
                for email in emails {
                    group.addTask {
                        do {
                            try await sync.sync(email)
                            return (email, nil)
                        } catch {
                            return (email, error)
                        }
                    }
                }
                var errors: [String: Error] = [:]
                for await (email, error) in group { errors[email] = error }
                return errors
            }
            syncErrors = errors.mapValues(\.localizedDescription)
            expiredSignIns = Set(errors.filter { GoogleOAuth.requiresSignIn($0.value) }.keys)
            isSyncing = false
            lastSynced = Date()
            loadAccounts(checkSignIns: !syncErrors.isEmpty || !signedOutAccounts.isEmpty)
            try? repo.reapplyPendingChanges()
            reload()
            // New mail may answer a follow-up.
            wakeDueReminders()
            refreshPhotosIfDue()
            Task.detached { await tagger.run() }
        }
    }

    /// After a tagging prompt change, fixes the worst old verdicts now and re-tags the last month in the background.
    private func upgradeTagsIfNeeded() {
        let key = "tagging.promptVersion"
        guard UserDefaults.standard.integer(forKey: key) < TagPrompt.version else { return }
        if (try? repo.upgradeTags(since: Date().addingTimeInterval(-30 * 86400))) != nil {
            UserDefaults.standard.set(TagPrompt.version, forKey: key)
        }
    }

    func retagAll() {
        try? repo.resetAutoTags()
        reload()
        let tagger = tagger
        Task.detached { await tagger.run() }
    }

    func runTagger() {
        let tagger = tagger
        Task.detached { await tagger.run() }
    }

    // MARK: Accounts

    var googleConfig: GoogleClientConfig { GoogleClientConfig.load(from: secrets) }

    /// Whether the Google OAuth client is filled in. Cached so views don't read the Keychain on every render.
    @Published private(set) var hasGoogleClient = false

    func saveGoogleConfig(clientId: String, clientSecret: String) {
        do {
            let config = GoogleClientConfig(clientId: clientId, clientSecret: clientSecret)
            try config.save(to: secrets)
            if hasGoogleClient != config.isComplete { hasGoogleClient = config.isComplete }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    /// Opens Google sign-in. With an address, Google preselects that account, for signing it in again.
    func addAccount(hint: String? = nil) {
        guard !isSigningIn else { return }
        isSigningIn = true
        let config = googleConfig
        Task {
            defer { isSigningIn = false }
            do {
                let result = try await GoogleOAuth.signIn(config: config, loginHint: hint, openURL: { url in
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                })
                try secrets.setTokens(result.tokens, for: result.email)
                try repo.addAccount(email: result.email, name: result.name)
                await sync.forget(result.email)
                expiredSignIns.remove(result.email)
                photosRefreshed = nil
                // The new sign-in may have granted the calendar: fetch it again now.
                calendar.refresh(around: calendarDay, force: true)
                NSApp.activate()
                loadAccounts(checkSignIns: true)
                syncErrors[result.email] = nil
                showToast("Added \(result.email)")
                // Start this account now rather than waiting for a sync round that may already be running.
                let sync = sync
                let tagger = tagger
                Task {
                    do { try await sync.sync(result.email) } catch { syncErrors[result.email] = error.localizedDescription }
                    loadAccounts()
                    reload()
                    refreshPhotosIfDue()
                    Task.detached { await tagger.run() }
                }
            } catch is CancellationError {
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: Profile photos

    /// Demo only: one account signed out and another missing photo permission, for checking the notices.
    func showDemoAccountProblems() {
        guard isDemo, accounts.count > 1 else { return }
        expiredSignIns = [accounts[1].email]
        photoAccess = [accounts[0].email: .needsPermission]
        loadAccounts(checkSignIns: true)
    }

    /// Refreshes profile photos at most once a day: Google's photo links for every account, then any photo that's new.
    private func refreshPhotosIfDue() {
        guard let avatars, photosRefreshed.map({ Date().timeIntervalSince($0) > 86_400 }) ?? true else { return }
        let signedIn = accounts.map(\.email).filter { !signedOutAccounts.contains($0) }
        guard !signedIn.isEmpty else { return }
        photosRefreshed = Date()
        let secrets = secrets
        let config = googleConfig
        var directories: [String: PhotoDirectory] = [:]
        for email in signedIn {
            guard let tokens = secrets.tokens(for: email) else { continue }
            directories[email] = GooglePeople(tokens: OAuthTokenProvider(email: email, tokens: tokens, config: config, store: secrets))
        }
        let brandLogos = defaults.bool(forKey: BrandLogos.enabledKey)
        let repo = repo.background
        Task {
            let domains = brandLogos ? await Task.detached(priority: .utility) { repo.senderDomains() }.value : []
            let result = await PhotoSync.run(directories: directories)
            photoAccess = result.access
            let updated = await avatars.download(result.photos)
            AvatarImages.shared.loaded(avatars, updated: updated)
            if brandLogos {
                // Logos show batch by batch: a full pass over a few hundred domains takes a while.
                await BrandLogos.refresh(domains: domains, store: avatars) { saved in
                    await MainActor.run { AvatarImages.shared.loaded(avatars, updated: Set(saved.map(BrandLogos.key(for:)))) }
                }
            }
        }
    }

    /// Turns brand logos on or off. Turning them on fetches them now rather than at the next daily refresh.
    func setBrandLogos(_ enabled: Bool) {
        AvatarImages.shared.brandLogosChanged()
        if enabled {
            photosRefreshed = nil
            refreshPhotosIfDue()
        }
    }

    func removeAccount(_ email: String) {
        // Stop the account's sync before deleting its mail, so a batch in flight can't write it back.
        let sync = sync
        Task {
            offlinePreparation?.cancel()
            hoverPreparation?.cancel()
            readerPreview = nil
            readerPrefetch?.cancel()
            await sync.forget(email)
            await OfflineFileCache.shared.removeAccount(email)
            await contactHistoryCache.invalidate()
            do {
                try repo.removeAccount(email)
                secrets.removeTokens(for: email)
                try await draftRecovery.load()
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
            if scope == email { scope = nil }
            closeThread()
            loadAccounts()
            reload(resetSelection: true)
        }
    }

    /// Whether an account has lost its stored sign-in (for example, after Keychain was reset) and needs a fresh one.
    func needsSignIn(_ email: String) -> Bool {
        signedOutAccounts.contains(email)
    }

    /// Set by the root view from SwiftUI's `openSettings` action. The old AppKit selector
    /// (`showSettingsWindow:`) no longer opens SwiftUI Settings windows on current macOS.
    var openSettingsHandler: (() -> Void)?
    /// Set by the root view from SwiftUI's `openWindow` action, so the Dock icon can reopen a closed window.
    var openMainWindowHandler: (() -> Void)?

    /// The running app's store, for AppKit callbacks that can't reach SwiftUI state.
    static weak var current: AppStore?
    /// Opens Settings, optionally on a specific tab.
    func openSettings(tab: SettingsTab? = nil) {
        if let tab { defaults.set(tab.rawValue, forKey: SettingsTab.storageKey) }
        openSettingsHandler?()
        NSApp.activate()
    }

    func showMainWindow() {
        if let mainWindow {
            if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowHandler?()
        }
        NSApp.activate()
    }

    // MARK: Dock badge

    static let dockBadgeKey = "ui.dockBadge"

    /// Unread inbox conversations across all accounts, on the Dock icon. Optional, in Settings → General.
    func updateDockBadge() {
        let showBadge = defaults.object(forKey: Self.dockBadgeKey) as? Bool ?? true
        let unread = unreadCounts.values.reduce(0, +)
        let label = showBadge && unread > 0 ? (unread > 999 ? "999+" : "\(unread)") : nil
        if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
    }

    /// Sets the badge again from scratch, for after notification permission changes what macOS shows.
    func refreshDockBadge() {
        NSApp.dockTile.badgeLabel = nil
        updateDockBadge()
    }

    func account(for email: String) -> Account? {
        accounts.first { $0.email == email }
    }

    // MARK: Tags

    /// Saves the tag list. `renames` (old name → new name) keeps a renamed tag's assignments. Rebuilding the
    /// conversation index can take a moment on a big mailbox, so it happens off the main thread.
    func saveTags(_ updated: [Tag], renames: [String: String] = [:]) {
        let repo = repo
        Task {
            do {
                try await Task.detached { try repo.saveTags(updated, renames: renames) }.value
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
            tags = repo.tags()
            splitOrder = splitOrder.map { key in
                for (old, new) in renames where key == InboxSplit.tag(old).orderKey { return InboxSplit.tag(new).orderKey }
                return key
            }
            let valid = Set(([InboxSplit.other] + tags.map { .tag($0.name) }).map(\.orderKey))
            splitOrder.removeAll { !valid.contains($0) }
            defaults.set(splitOrder, forKey: "ui.splitOrder")
            // If the open tab's tag was renamed or removed, follow the rename or fall back to the default inbox split.
            if case .tag(let name) = split, !tags.contains(where: { $0.name == name && $0.isSplit }) {
                if let renamed = renames[name], enabledTagNames.contains(renamed) { setSplit(.tag(renamed)) } else { setSplit(defaultInboxSplit) }
            }
            reload()
        }
    }

    func toggleTag(_ tag: String) {
        guard let thread = currentThread else { return }
        try? repo.toggleTag(tag, account: thread.account, threadId: thread.threadId)
        reload()
    }

    func tag(named name: String) -> Tag? {
        tags.first { $0.name == name }
    }

    // MARK: Actions

    func archive() {
        guard let thread = currentThread else { return }
        // In Reminders, done means done with the reminder.
        if effectiveMailbox == .reminders, thread.reminder?.isPending == true { return removeReminder(thread) }
        let inInbox = repo.threadState(account: thread.account, threadId: thread.threadId).inInbox
        if inInbox {
            changeLabels(thread, add: [], remove: [SystemLabel.inbox], message: "Marked done")
        } else {
            changeLabels(thread, add: [SystemLabel.inbox], remove: [], message: "Moved to Inbox")
        }
    }

    func trash() {
        guard let thread = currentThread else { return }
        let location = undoLocation
        let snapshots = (try? repo.modifyThread(account: thread.account, threadId: thread.threadId, add: [SystemLabel.trash], remove: [SystemLabel.inbox])) ?? []
        advance(after: thread)
        remote(thread, rollback: snapshots) { try await $0.trashThread(id: thread.threadId) }
        showUndoToast("Moved to Trash", thread: thread, before: location, undo: { [weak self] in
            try self?.repo.restore(snapshots, only: [SystemLabel.inbox, SystemLabel.trash])
            self?.remote(thread, rollback: []) { try await $0.untrashThread(id: thread.threadId) }
        })
    }

    func toggleStar() {
        guard let thread = currentThread else { return }
        if thread.isStarred || openMessages.contains(where: \.isStarred) {
            changeLabels(thread, add: [], remove: [SystemLabel.starred], message: nil)
        } else {
            let snapshots = (try? repo.modifyMessage(account: thread.account, id: thread.latestMessageId, add: [SystemLabel.starred], remove: [])) ?? []
            refreshAfterChange(thread)
            remote(thread, rollback: snapshots) { try await $0.modifyMessage(id: thread.latestMessageId, add: [SystemLabel.starred], remove: []) }
        }
    }

    func toggleRead() {
        guard let thread = currentThread else { return }
        let unread = repo.threadState(account: thread.account, threadId: thread.threadId).unread
        if unread {
            changeLabels(thread, add: [], remove: [SystemLabel.unread], message: nil)
        } else {
            changeLabels(thread, add: [SystemLabel.unread], remove: [], message: nil)
            if openThread?.id == thread.id { closeThread() }
        }
    }

    private func markRead(_ thread: ThreadSummary) {
        let snapshots = (try? repo.modifyThread(account: thread.account, threadId: thread.threadId, add: [], remove: [SystemLabel.unread])) ?? []
        remote(thread, rollback: snapshots) { try await $0.modifyThread(id: thread.threadId, add: [], remove: [SystemLabel.unread]) }
        scheduleReload()
    }

    /// Applies a label change locally right away, mirrors it to Gmail, and offers undo when there's a message to show.
    private func changeLabels(_ thread: ThreadSummary, add: Set<String>, remove: Set<String>, message: String?) {
        let location = undoLocation
        let startedAt = ProcessInfo.processInfo.systemUptime
        let snapshots = (try? repo.modifyThread(account: thread.account, threadId: thread.threadId, add: add, remove: remove)) ?? []
        if message != nil { advance(after: thread, navigationStartedAt: startedAt) } else { refreshAfterChange(thread) }
        remote(thread, rollback: snapshots) { try await $0.modifyThread(id: thread.threadId, add: Array(add), remove: Array(remove)) }

        if let message {
            showUndoToast(message, thread: thread, before: location, undo: { [weak self] in
                try self?.repo.restore(snapshots, only: add.union(remove))
                self?.remote(thread, rollback: []) { try await $0.modifyThread(id: thread.threadId, add: Array(remove), remove: Array(add)) }
            })
        }
    }

    private func refreshAfterChange(_ thread: ThreadSummary) {
        refreshMutationList()
        if openThread?.id == thread.id, let updated = threads.first(where: { $0.id == thread.id }) {
            openThread = updated
        }
    }

    /// After a thread leaves the list, move to the next one, like Superhuman.
    private func advance(after thread: ThreadSummary, navigationStartedAt: TimeInterval? = nil) {
        let wasOpen = (pendingOpen ?? openThread)?.id == thread.id
        guard let index = threads.firstIndex(where: { $0.id == thread.id }) else {
            // Opened from a link or search result that isn't in this list: there's no "next", so just close it,
            // rather than opening (and marking read) whatever happens to be first.
            refreshMutationList()
            if wasOpen { closeThread() }
            return
        }
        refreshMutationList()
        guard !threads.contains(where: { $0.id == thread.id }) else {
            if let updated = threads.first(where: { $0.id == thread.id }), openThread?.id == thread.id { openThread = updated }
            return
        }
        let next = threads.isEmpty ? nil : threads[min(index, threads.count - 1)]
        selectedID = next?.id
        if wasOpen {
            if let next { open(next, navigationStartedAt: navigationStartedAt) } else { closeThread() }
        }
    }

    /// Mirrors a local change to Gmail in the background. Changes for an account go out one at a time, in the order
    /// they were made, so "archive, then undo" can't reach Gmail as "undo, then archive".
    ///
    /// While the change is in flight, the conversation is shielded from a sync that started earlier and would write
    /// the old labels back. If Gmail refuses, the local change is rolled back and the conversation is re-read from
    /// Gmail, so AverageHuman never shows a state Gmail doesn't have. (A history sync can't fix that on its own: a change
    /// Gmail never applied leaves no history to replay.)
    ///
    /// - Parameter onFailure: Undoes anything else the change did locally. With it set, a failure is quiet: the
    ///   caller decides whether to try again.
    private func remote(
        _ thread: ThreadSummary, rollback: [LabelSnapshot], onFailure: (() -> Void)? = nil,
        _ operation: @escaping @Sendable (GmailService) async throws -> Void
    ) {
        let sync = sync
        let previous = remoteQueue[thread.account]
        remoteQueue[thread.account] = Task {
            await previous?.value
            await sync.protect(account: thread.account, threadId: thread.threadId)
            do {
                try await operation(try await sync.service(for: thread.account))
            } catch {
                try? repo.restore(rollback)
                if let onFailure {
                    onFailure()
                } else {
                    showToast("Couldn't update Gmail, so the change was undone. \(error.localizedDescription)", isError: true)
                }
                reload()
                try? await sync.refreshThread(account: thread.account, threadId: thread.threadId)
            }
        }
    }

    /// Compare the context left by the operation with the current context. Background
    /// body loads don't change it, but selecting another row, closing the reader or
    /// changing filters does. Undo must not steal focus after intentional navigation.
    private struct UndoLocation: Equatable {
        var query: ThreadQuery
        var selected: String?
        var reading: String?
        var generation: Int
    }
    private var undoLocation: UndoLocation {
        var query = currentQuery
        query.keepVisible = []
        query.limit = 0
        query.after = nil
        return UndoLocation(query: query, selected: selectedID,
                            reading: (pendingOpen ?? openThread)?.id, generation: openGeneration)
    }
    private func showUndoToast(_ message: String, thread: ThreadSummary, before: UndoLocation,
                               undo action: @escaping () throws -> Void) {
        let after = undoLocation
        showToast(message, undo: { [weak self] in
            guard let self else { return }
            let returnToThread = self.undoLocation == after && !self.changingList &&
                self.draft == nil && !self.showCalendar && !self.showAgenda &&
                (before.reading == thread.id || (before.reading == nil && before.selected == thread.id))
            try action()
            guard returnToThread, let restored = self.repo.thread(account: thread.account, threadId: thread.threadId) else { return }
            if before.reading == thread.id, self.unreadOnly { self.keptVisible.insert(thread.id) }
            self.refreshMutationList()
            if before.reading == thread.id {
                if (self.pendingOpen ?? self.openThread)?.id != thread.id { self.open(restored) }
                else if self.openThread?.id == thread.id { self.openThread = restored }
            } else if self.threads.contains(where: { $0.id == thread.id }) {
                self.selectedID = thread.id
            }
        })
    }

    /// Undoes the action whose toast is on screen. Once the toast is gone, there's nothing to undo,
    /// so a stray "z" minutes later can't reverse something long forgotten.
    func undo() {
        guard let pending = undoAction, toast?.id == pending.id else { return }
        undoAction = nil
        do {
            try pending.action()
            reload()
            showToast("Undone")
        } catch {
            reload()
            showToast("Couldn’t undo: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: Calendar

    /// g c: the day view, in place of the mail list.
    func openCalendar(day: Date = Date()) {
        showAgenda = false
        closeThread()
        calendarDay = Calendar.current.startOfDay(for: day)
        showCalendar = true
        calendar.refresh(around: calendarDay)
    }

    func closeCalendar() {
        showCalendar = false
    }

    func moveCalendarDay(by days: Int) {
        guard let day = Calendar.current.date(byAdding: .day, value: days, to: calendarDay) else { return }
        calendarDay = day
        calendar.refresh(around: day)
    }

    func showCalendarToday() {
        calendarDay = Calendar.current.startOfDay(for: Date())
        calendar.refresh(around: calendarDay)
    }

    /// t: today and tomorrow at a glance, over whatever's on screen.
    func toggleAgenda() {
        showAgenda.toggle()
        if showAgenda { calendar.refresh() }
    }

    /// One Google Calendar per signed-in account; the demo's own events in demo mode.
    private func calendarSources() -> [String: CalendarSource] {
        if isDemo { return DemoData.calendarSources(accounts: accounts.map(\.email)) }
        let config = googleConfig
        var sources: [String: CalendarSource] = [:]
        for email in accounts.map(\.email) where !signedOutAccounts.contains(email) {
            guard let tokens = secrets.tokens(for: email) else { continue }
            sources[email] = GoogleCalendar(account: email, tokens: OAuthTokenProvider(email: email, tokens: tokens, config: config, store: secrets))
        }
        return sources
    }

    func respondToInvitation(_ invitation: MeetingInvitation, account: String, response: CalendarEvent.Response) async throws {
        guard !isDemo, let tokens = secrets.tokens(for: account) else {
            throw GoogleCalendar.RSVPError("Connect your Google account to reply to this invitation.")
        }
        let client = GoogleCalendar(account: account, tokens: OAuthTokenProvider(email: account, tokens: tokens, config: googleConfig, store: secrets))
        do {
            try await client.respond(to: invitation, response: response)
        } catch {
            // Existing sign-ins may only have the former calendar.readonly scope.
            throw GoogleCalendar.RSVPError(error.localizedDescription + " If calendar permission is missing, reconnect this account in Settings → Accounts and allow calendar event access.")
        }
        calendar.invitationResponses[account + "|" + invitation.uid] = response
        calendar.invalidate()
        calendar.refresh()
    }

    // MARK: Reminders

    /// H: choose when to be reminded about the conversation.
    func showReminderPicker() {
        guard let thread = currentThread else { return }
        mainWindow?.makeFirstResponder(nil)
        reminderTarget = thread
    }

    /// Persist Snooze and archive together. Network work never blocks the next conversation.
    func remind(_ thread: ThreadSummary, at date: Date, ifNoReply requestedCondition: Bool? = nil, someday: Bool = false) {
        let location = undoLocation
        let previous = repo.reminder(account: thread.account, threadId: thread.threadId)
        let ifNoReply = requestedCondition ?? false
        let wasInInbox = repo.threadState(account: thread.account, threadId: thread.threadId).inInbox
        do {
            if someday { try repo.snoozeSomeday(account: thread.account, threadId: thread.threadId, ifNoReply: ifNoReply) }
            else { try repo.snooze(account: thread.account, threadId: thread.threadId, until: date, ifNoReply: ifNoReply) }
        } catch { return showToast(error.localizedDescription, isError: true) }
        advance(after: thread)
        scheduleReminders()
        flushPendingChanges()
        showUndoToast(someday ? "Snoozed until someday" : "Snoozed until \(ReminderTime.describe(date))", thread: thread, before: location, undo: { [weak self] in
            guard let self else { return }
            try self.repo.db.transaction {
                if let previous { try self.repo.setReminder(previous) }
                else { _ = try self.repo.removeReminder(account: thread.account, threadId: thread.threadId) }
                if wasInInbox { try self.repo.queueLabels(account: thread.account, threadId: thread.threadId, add: [SystemLabel.inbox], remove: []) }
            }
            scheduleReminders()
            flushPendingChanges()
        })
    }

    private var flushingChanges = false
    private func flushPendingChanges() {
        guard !flushingChanges else { return }
        flushingChanges = true
        Task {
            defer { flushingChanges = false }
            var failedAccounts = Set<String>()
            do {
                for change in try repo.pendingChanges() {
                    guard !failedAccounts.contains(change.account) else { continue }
                    do {
                        await sync.protect(account: change.account, threadId: change.threadId)
                        if !isDemo {
                            let service = try await sync.service(for: change.account)
                            try await service.modifyThread(id: change.threadId, add: change.add, remove: change.remove)
                        }
                        try repo.acknowledgeChange(change.id)
                    } catch {
                        failedAccounts.insert(change.account)
                        showToast("Saved on this Mac. Gmail changes will retry on the next sync.", isError: true)
                    }
                }
            } catch { showToast(error.localizedDescription, isError: true) }
        }
    }

    /// "Later" on a reminder's alert.
    func remindAgain(account: String, threadId: String, at date: Date) {
        guard let thread = repo.thread(account: account, threadId: threadId) else { return }
        remind(thread, at: date)
    }

    /// "Done" on a reminder's alert: archive the conversation.
    func markDone(account: String, threadId: String) {
        guard let thread = repo.thread(account: account, threadId: threadId) else { return }
        changeLabels(thread, add: [], remove: [SystemLabel.inbox], message: "Marked done")
    }

    /// Return a snoozed conversation to the inbox.
    func removeReminder(_ thread: ThreadSummary) {
        guard let removed = repo.reminder(account: thread.account, threadId: thread.threadId), removed.isPending else { return }
        let location = undoLocation
        let wasInInbox = repo.threadState(account: thread.account, threadId: thread.threadId).inInbox
        do {
            if removed.isSomeday || removed.kind == .snooze || removed.kind == .snoozeIfNoReply {
                try repo.unsnooze(account: thread.account, threadId: thread.threadId)
            } else { _ = try repo.removeReminder(account: thread.account, threadId: thread.threadId) }
        } catch { return showToast(error.localizedDescription, isError: true) }
        advance(after: thread)
        scheduleReminders()
        flushPendingChanges()
        showUndoToast("Snooze removed", thread: thread, before: location, undo: { [weak self] in
            guard let self else { return }
            try self.repo.db.transaction {
                try self.repo.setReminder(removed)
                try self.repo.queueLabels(account: thread.account, threadId: thread.threadId,
                                          add: wasInInbox ? [SystemLabel.inbox] : [],
                                          remove: wasInInbox ? [] : [SystemLabel.inbox])
            }
            self.scheduleReminders()
            self.flushPendingChanges()
        })
    }

    /// Sets off every reminder that's due, and drops reminders with nothing left to do.
    func wakeDueReminders() {
        let now = Date()
        let settled = (try? repo.settleReminders()) ?? 0
        let due = repo.dueReminders(at: now)
        for reminder in due { wake(reminder, at: now) }
        if settled > 0 || !due.isEmpty { reload() }
        scheduleReminders()
    }

    /// H returns quietly to Important; only explicit sending follow-ups show alerts.
    private func wake(_ reminder: Reminder, at now: Date) {
        guard !reminder.isSomeday else { return }
        let messages = repo.threadMessages(account: reminder.account, threadId: reminder.threadId)
        guard let latest = messages.last(where: { !$0.labels.contains(SystemLabel.trash) }),
              let thread = repo.thread(account: reminder.account, threadId: reminder.threadId) else {
            // Deleted or in the trash: nothing to remind you about.
            try? repo.removeReminder(account: reminder.account, threadId: reminder.threadId)
            return
        }
        if reminder.kind != .followUp {
            do { try repo.wakeSnooze(reminder, at: now) }
            catch { showToast(error.localizedDescription, isError: true); return }
            tags = repo.tags()
            flushPendingChanges()
            return
        }
        let snapshots = (try? repo.modifyThread(account: reminder.account, threadId: reminder.threadId, add: [SystemLabel.inbox], remove: [])) ?? []
        _ = try? repo.modifyMessage(account: reminder.account, id: latest.id, add: [SystemLabel.unread], remove: [])
        try? repo.markReminderWoken(account: reminder.account, threadId: reminder.threadId, at: now)
        // Who it's from, or for a follow-up, who you're waiting on.
        let person = reminder.kind == .followUp
            ? Addresses.parseList(latest.to).first.map { Addresses.displayName(name: $0.name, email: $0.email) } ?? ""
            : messages.last(where: { $0.fromEmail.lowercased() != reminder.account.lowercased() })
                .map { Addresses.displayName(name: $0.fromName, email: $0.fromEmail) } ?? ""
        ReminderAlerts.shared.show(reminder, subject: thread.subject, person: person)
        let latestId = latest.id
        // If Gmail can't be reached, the reminder waits and goes off again on the next check.
        remote(thread, rollback: snapshots, onFailure: { [weak self] in try? self?.repo.setReminder(reminder) }) { service in
            try await service.modifyThread(id: reminder.threadId, add: [SystemLabel.inbox], remove: [])
            try await service.modifyMessage(id: latestId, add: [SystemLabel.unread], remove: [])
        }
    }

    /// Demo only: the soonest reminder goes off in a couple of seconds, to check what happens when one does.
    func demoWakeSoon() {
        guard isDemo, let next = repo.threads(ThreadQuery(mailbox: .reminders)).first?.reminder else { return }
        var soon = next
        soon.due = Date().addingTimeInterval(2)
        try? repo.setReminder(soon)
        scheduleReminders()
    }

    /// Wakes up when the next reminder is due. Syncs check too, so a missed wake-up (the Mac was asleep) is caught.
    private func scheduleReminders() {
        reminderTimer?.cancel()
        guard let next = repo.nextReminderDue() else { return }
        let delay = max(0, next.timeIntervalSinceNow) + 0.5
        reminderTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.wakeDueReminders()
        }
    }

    func gmailSignatures(account: String) async throws -> [GmailSendAs] {
        try await sync.service(for: account).signatures()
    }

    // MARK: Compose

    /// Opens a new draft unless one is already open: replacing it would throw away what's been typed.
    private func openDraft(_ new: Draft) {
        guard draft == nil else {
            showToast("Finish or discard the message you're writing first.")
            return
        }
        mainWindow?.makeFirstResponder(nil)
        var prepared = SignaturePreferences.load(account: new.from, name: account(for: new.from)?.name ?? "", defaults: defaults).applying(to: new)
        prepared.trackOpens = new.trackOpens || defaults.bool(forKey: "tracking.enabled." + new.from.lowercased())
        draft = prepared
        refreshContacts()
    }

    private func refreshContacts() {
        guard !contactsLoading else { return }
        contactsLoading = true
        let own = Set(accounts.map(\.email))
        let useAddressBook = !isDemo
        let historyCache = contactHistoryCache
        Task {
            let addressBook = useAddressBook ? await AddressBook.entries() : []
            let book = await Task.detached(priority: .userInitiated) {
                ContactBook(history: await historyCache.history(), addressBook: addressBook, own: own)
            }.value
            contactBook = book
            contactsLoading = false
        }
    }

    /// Opens a Gmail draft to finish. A reply draft stays in its conversation.
    private func openGmailDraft(_ row: ThreadSummary) {
        // Saving rewrites the draft, so its attachments have to be known first or they'd be dropped.
        if !isDemo, repo.message(account: row.account, id: row.latestMessageId)?.attachments.isEmpty == true,
           !repo.messagesMissingAttachments(account: row.account, threadId: row.threadId).isEmpty {
            let sync = sync
            Task {
                try? await sync.fillInAttachments(account: row.account, ids: [row.latestMessageId])
                if repo.messagesMissingAttachments(account: row.account, threadId: row.threadId).contains(row.latestMessageId) {
                    return showToast("Couldn't load this draft's attachments. Try again in a moment.", isError: true)
                }
                openGmailDraft(row)
            }
            return
        }
        guard let message = repo.message(account: row.account, id: row.latestMessageId) else { return }
        let isReply = !repo.threadMessages(account: row.account, threadId: message.threadId).isEmpty
        let references = message.references.trimmingCharacters(in: .whitespaces)
        let files = message.attachments.map { file -> OutgoingAttachment in
            var result = OutgoingAttachment(forwarding: file, account: row.account, messageId: message.id)
            if file.isInline { result.contentId = file.contentId }
            return result
        }
        openDraft(Draft(
            from: row.account, to: message.to, cc: message.cc, subject: message.subject, body: InlineImages.editableBody(html: message.bodyHTML, fallback: message.bodyText, attachments: files),
            threadId: isReply ? message.threadId : nil,
            inReplyTo: references.split(separator: " ").last.map(String.init),
            references: references.isEmpty ? nil : references,
            gmailDraftMessageId: message.id,
            attachments: files
        ))
    }

    /// Writes your edits back to the Gmail draft this was opened from.
    func saveDraft(_ draft: Draft) {
        guard let messageId = draft.gmailDraftMessageId, !sendingDrafts.contains(draft.id) else { return }
        sendingDrafts.insert(draft.id)
        let name = account(for: draft.from)?.name ?? ""
        let sync = sync
        Task {
            defer { sendingDrafts.remove(draft.id) }
            do {
                try await draftRecovery.preserve(draft, reason: "An interrupted save may already be in Gmail. Review it before retrying.", visible: false)
                if self.draft?.id == draft.id { self.draft = nil }
                let service = try await sync.service(for: draft.from)
                let raw = try await rawMessage(draft, fromName: name)
                guard let id = try await service.draftID(messageId: messageId) else {
                    throw WritingError.message("That draft was sent or deleted elsewhere. Your edits are kept in recovered drafts.")
                }
                try await service.updateDraft(id: id, raw: raw, threadId: draft.threadId)
                try await draftRecovery.remove(draft.id)
                showToast("Draft saved")
                syncNow()
            } catch {
                try? await draftRecovery.preserve(draft, reason: "Couldn’t save: " + error.localizedDescription)
                if self.draft == nil { self.draft = draft }
                showToast("Couldn't save the draft: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func recoverDraft(_ recovered: RecoverableDraft) {
        guard draft == nil else { showToast("Finish the message you're writing first."); return }
        draft = recovered.draft
        refreshContacts()
    }

    func discardRecovery(_ id: UUID) {
        Task {
            do { try await draftRecovery.remove(id) }
            catch { showToast("Couldn’t remove recovered draft: \(error.localizedDescription)", isError: true) }
        }
    }

    func compose() {
        openDraft(Draft(from: scope ?? accounts.first?.email ?? ""))
    }

    func reply(_ kind: ReplyComposer.Kind, message: MailMessage? = nil) {
        guard let thread = currentThread else { return }
        let messages = openThread?.id == thread.id ? openMessages : repo.threadMessages(account: thread.account, threadId: thread.threadId)
        guard let latest = message ?? messages.last else { return }
        var draft = ReplyComposer.draft(kind, to: latest, account: thread.account)
        if kind == .forward {
            // Forwarding keeps the files. They're fetched from Gmail when you press Send.
            draft.attachments = latest.listedAttachments.map { OutgoingAttachment(forwarding: $0, account: thread.account, messageId: latest.id) }
        }
        openDraft(draft)
    }

    /// The message ready for Gmail. Files still in Gmail are fetched, and the encoding runs off the main thread.
    private func rawMessage(_ draft: Draft, fromName: String) async throws -> String {
        var resolved = draft
        resolved.attachments.removeAll { $0.contentId != nil && !InlineImages.isEmbedded($0, in: draft.body) }
        for index in resolved.attachments.indices {
            if case let .gmail(account, messageId, attachment) = resolved.attachments[index].source {
                let data = try await attachmentFiles.data(AttachmentRef(attachment: attachment, account: account, messageId: messageId))
                resolved.attachments[index].source = .data(data)
            }
        }
        let ready = resolved
        return await Task.detached(priority: .userInitiated) { MIMEBuilder.gmailRaw(ready, fromName: fromName) }.value
    }

    func send(_ draft: Draft) {
        // A second ⌘↵ during the sheet's closing animation must not send the same message twice.
        guard !sendingDrafts.contains(draft.id) else { return }
        sendingDrafts.insert(draft.id)
        let name = account(for: draft.from)?.name ?? ""
        showToast("Sending…")
        let sync = sync
        Task {
            do {
                try await draftRecovery.preserve(draft, reason: "An interrupted send may already be in Sent. Check before sending again.", visible: false)
                if self.draft?.id == draft.id { self.draft = nil }
                let service = try await sync.service(for: draft.from)
                var prepared = draft
                if draft.trackOpens {
                    guard !isDemo else { throw WritingError.message("Open tracking requires a connected account and your HTTPS service.") }
                    let client = OpenTrackingClient(endpoint: defaults.string(forKey: "tracking.endpoint") ?? "", key: secrets.string(for: "tracking.apiKey") ?? "")
                    let registration = try await client.register(id: draft.id.uuidString, subject: draft.subject)
                    prepared.trackingPixelURL = registration.pixelURL
                    try repo.recordTrackedMessage(id: draft.id.uuidString, account: draft.from)
                    tracking.record(id: draft.id.uuidString, account: draft.from)
                }
                let raw = try await rawMessage(prepared, fromName: name)
                // A Gmail draft is sent as that draft, so it leaves Drafts everywhere instead of lingering there.
                let threadId: String?
                if let messageId = draft.gmailDraftMessageId, let id = try await service.draftID(messageId: messageId) {
                    try await service.updateDraft(id: id, raw: raw, threadId: draft.threadId)
                    threadId = try await service.sendDraft(id: id) ?? draft.threadId
                    try? repo.deleteMessages(account: draft.from, ids: [messageId])
                    reload()
                } else {
                    threadId = try await service.send(raw: raw, threadId: draft.threadId)
                }
                do { try await draftRecovery.remove(draft.id) }
                catch { showToast("Sent, but the recovery copy could not be removed. Check Sent before retrying it.", isError: true) }
                if let after = draft.followUpAfter, let threadId {
                    let sentAt = Date()
                    try? repo.setReminder(Reminder(
                        account: draft.from, threadId: threadId, kind: .followUp, due: sentAt.addingTimeInterval(after), since: sentAt
                    ))
                    scheduleReminders()
                    ReminderNotifier.shared.requestPermission()
                    showToast("Sent. Reminding you \(ReminderTime.describe(sentAt.addingTimeInterval(after))) if there's no reply")
                } else {
                    showToast("Sent")
                }
                syncNow()
            } catch {
                sendingDrafts.remove(draft.id)
                try? await draftRecovery.preserve(draft, reason: "Couldn’t confirm sending. Check Sent before retrying. " + error.localizedDescription)
                // Bring the draft back, unless another one is open by now; never overwrite it.
                if self.draft == nil {
                    self.draft = draft
                    showToast("Couldn't send: \(error.localizedDescription)", isError: true)
                } else {
                    showToast("Couldn't send \"\(draft.subject)\": \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    // MARK: Links

    /// Handles `averagehuman://` links. They come from the MCP server and other local tools, and only ever open
    /// something for you to look at. Drafts still need you to press Send.
    func handle(_ url: URL) {
        guard let link = AverageHumanURL(url) else { return }
        NSApp.activate()
        switch link {
        case let .compose(from, to, cc, subject, body):
            let sender = from.flatMap { account(for: $0)?.email } ?? scope ?? accounts.first?.email ?? ""
            openDraft(Draft(from: sender, to: to, cc: cc, subject: subject, body: body))
        case let .reply(account, threadId, body, all):
            let messages = repo.threadMessages(account: account, threadId: threadId)
            guard let latest = messages.last else { return showToast("That conversation isn't on this Mac.", isError: true) }
            var reply = ReplyComposer.draft(all ? .replyAll : .reply, to: latest, account: account)
            reply.body = body
            openDraft(reply)
        case let .open(account, threadId):
            guard let thread = repo.thread(account: account, threadId: threadId) else {
                return showToast("That conversation isn't on this Mac.", isError: true)
            }
            open(thread)
        }
    }

    // MARK: Toasts

    func showToast(_ message: String, isError: Bool = false, undo: (() throws -> Void)? = nil) {
        let toast = Toast(message: message, canUndo: undo != nil, isError: isError)
        undoAction = undo.map { (toast.id, $0) }
        withAnimation(.snappy(duration: 0.2)) { self.toast = toast }
        Task {
            try? await Task.sleep(for: .seconds(isError ? 6 : 4))
            if self.toast?.id == toast.id {
                withAnimation(.easeOut(duration: 0.2)) { self.toast = nil }
                if undoAction?.id == toast.id { undoAction = nil }
            }
        }
    }

    // MARK: Attachments

    /// The attachments listed in the open conversation, oldest message first.
    var openAttachments: [AttachmentRef] {
        openMessages.flatMap { message in
            message.listedAttachments.map { AttachmentRef(attachment: $0, account: message.account, messageId: message.id) }
        }
    }

    /// Shows a file in Quick Look. The arrow keys page through the conversation's other files once they're fetched.
    func quickLook(_ ref: AttachmentRef) {
        Task {
            do {
                let url = try await attachmentFiles.temporaryFile(ref)
                quickLookItems = [url]
                quickLookURL = url
                // Fetch the rest in the background so Quick Look can page through them.
                var items: [URL] = []
                for other in openAttachments {
                    if let file = try? await attachmentFiles.temporaryFile(other) { items.append(file) }
                }
                if quickLookURL == url, items.contains(url) { quickLookItems = items }
            } catch {
                showToast("Couldn't open \(ref.attachment.filename): \(error.localizedDescription)", isError: true)
            }
        }
    }

    func openAttachment(_ ref: AttachmentRef) {
        Task {
            do {
                NSWorkspace.shared.open(try await attachmentFiles.temporaryFile(ref))
            } catch {
                showToast("Couldn't open \(ref.attachment.filename): \(error.localizedDescription)", isError: true)
            }
        }
    }

    func saveAttachments(_ refs: [AttachmentRef]) {
        guard !refs.isEmpty else { return }
        Task {
            do {
                let saved = try await attachmentFiles.saveToDownloads(refs)
                showToast(saved.count == 1 ? "Saved \(saved[0].lastPathComponent) to Downloads" : "Saved \(saved.count) files to Downloads")
            } catch {
                showToast("Couldn't save: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func saveAttachmentAs(_ ref: AttachmentRef) {
        Task {
            do {
                if let url = try await attachmentFiles.saveWithPanel(ref) { showToast("Saved \(url.lastPathComponent)") }
            } catch {
                showToast("Couldn't save: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func revealAttachment(_ ref: AttachmentRef) {
        Task {
            guard let urls = try? await attachmentFiles.saveToDownloads([ref]) else {
                return showToast("Couldn't save \(ref.attachment.filename)", isError: true)
            }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    // MARK: Command palette

    func paletteCommands() -> [PaletteCommand] {
        if paletteMode == .tags {
            let applied = Set(currentThread?.tags ?? [])
            return tags.filter(\.isSplit).map { tag in
                PaletteCommand(
                    title: tag.name, section: "Tag conversation",
                    systemImage: applied.contains(tag.name) ? "checkmark.circle.fill" : "circle", shortcut: nil
                ) { [weak self] in self?.toggleTag(tag.name) }
            }
        }

        var commands: [PaletteCommand] = []
        // The calendar hides the list, so its selection isn't something to act on.
        if currentThread != nil, !showCalendar {
            commands += [
                PaletteCommand(title: "Mark done", section: "Conversation", systemImage: "checkmark", shortcut: "E") { [weak self] in self?.archive() },
                PaletteCommand(title: "Snooze…", section: "Conversation", systemImage: "bell", shortcut: "H") { [weak self] in
                    DispatchQueue.main.async { self?.showReminderPicker() }
                },
                PaletteCommand(title: "Reply", section: "Conversation", systemImage: "arrowshape.turn.up.left", shortcut: "R") { [weak self] in self?.reply(.reply) },
                PaletteCommand(title: "Reply all", section: "Conversation", systemImage: "arrowshape.turn.up.left.2", shortcut: "A") { [weak self] in self?.reply(.replyAll) },
                PaletteCommand(title: "Forward", section: "Conversation", systemImage: "arrowshape.turn.up.right", shortcut: "F") { [weak self] in self?.reply(.forward) },
                PaletteCommand(title: "Star", section: "Conversation", systemImage: "star", shortcut: "S") { [weak self] in self?.toggleStar() },
                PaletteCommand(title: "Toggle read", section: "Conversation", systemImage: "envelope.badge", shortcut: "U") { [weak self] in self?.toggleRead() },
                PaletteCommand(title: "Tag…", section: "Conversation", systemImage: "tag", shortcut: "L") { [weak self] in
                    DispatchQueue.main.async { self?.openPalette(.tags) }
                },
                PaletteCommand(title: "Move to Trash", section: "Conversation", systemImage: "trash", shortcut: "#") { [weak self] in self?.trash() },
            ]
            if let thread = currentThread, let reminder = thread.reminder, reminder.isPending {
                commands.append(PaletteCommand(
                    title: "Return to Inbox", section: "Conversation", systemImage: "bell.slash", shortcut: nil
                ) { [weak self] in self?.removeReminder(thread) })
            }
            let files = openAttachments
            if let first = files.first {
                commands += [
                    PaletteCommand(title: "Quick Look attachments", section: "Conversation", systemImage: "eye", shortcut: nil) { [weak self] in self?.quickLook(first) },
                    PaletteCommand(
                        title: files.count == 1 ? "Save attachment to Downloads" : "Save all attachments to Downloads",
                        section: "Conversation", systemImage: "arrow.down.circle", shortcut: nil
                    ) { [weak self] in self?.saveAttachments(files) },
                ]
            }
        }
        commands += [
            PaletteCommand(title: "New message", section: "General", systemImage: "square.and.pencil", shortcut: "C") { [weak self] in self?.compose() },
            PaletteCommand(title: "Search", section: "General", systemImage: "magnifyingglass", shortcut: "/") { [weak self] in self?.focusSearch() },
            PaletteCommand(title: "Today's agenda", section: "General", systemImage: "calendar.day.timeline.left", shortcut: "T") { [weak self] in
                DispatchQueue.main.async { self?.toggleAgenda() }
            },
            PaletteCommand(title: "Calendar", section: "General", systemImage: "calendar", shortcut: "G C") { [weak self] in self?.openCalendar() },
            PaletteCommand(
                title: unreadOnly ? "Show all mail" : "Show only unread", section: "General",
                systemImage: unreadOnly ? "tray" : "circle.inset.filled", shortcut: "⇧U"
            ) { [weak self] in self?.toggleUnreadOnly() },
            PaletteCommand(title: "Recent Opens", section: "General", systemImage: "checkmark", shortcut: nil) { [weak self] in self?.showRecentOpens.toggle() },
            PaletteCommand(title: "Sync now", section: "General", systemImage: "arrow.triangle.2.circlepath", shortcut: "⌘R") { [weak self] in self?.syncNow() },
            PaletteCommand(title: "Keyboard shortcuts", section: "General", systemImage: "keyboard", shortcut: "?") { [weak self] in self?.showHelp = true },
            PaletteCommand(title: "Settings", section: "General", systemImage: "gearshape", shortcut: "⌘,") { [weak self] in
                self?.openSettings()
            },
        ]
        commands += Mailbox.allCases.map { mailbox in
            PaletteCommand(title: "Go to \(mailbox.title)", section: "Go to", systemImage: mailbox.systemImage, shortcut: nil) { [weak self] in self?.setMailbox(mailbox) }
        }
        commands.append(PaletteCommand(title: "All accounts", section: "Accounts", systemImage: "tray.2", shortcut: "⌘0") { [weak self] in self?.setScope(nil) })
        commands += accounts.enumerated().map { index, account in
            PaletteCommand(title: account.email, section: "Accounts", systemImage: "person.crop.circle", shortcut: index < 9 ? "⌘\(index + 1)" : nil) { [weak self] in
                self?.setScope(account.email)
            }
        }
        commands += tags.filter(\.isSplit).map { tag in
            PaletteCommand(title: "Show \(tag.name)", section: "Tags", systemImage: "tag", shortcut: nil) { [weak self] in self?.setSplit(.tag(tag.name)) }
        }
        return commands
    }
}
