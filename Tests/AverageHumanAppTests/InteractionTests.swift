import AppKit
import Testing
@testable import AverageHuman
import AverageHumanCore

@Suite("Interaction regressions", .serialized)
@MainActor
struct InteractionTests {
    func store(service: GmailService = OfflineGmail(), count: Int = 240) throws -> AppStore {
        _ = NSApplication.shared
        let repo = MailRepository(db: try Database(path: ":memory:"))
        try repo.addAccount(email: "me@example.com", name: "Me")
        try repo.upsert((0..<count).map { i in
            MailMessage(id: "m\(i)", account: "me@example.com", threadId: "t\(i)", fromName: "Sender", fromEmail: "sender@example.com", to: "me@example.com", subject: "Mail \(i)", snippet: "text", bodyText: "body", date: Date(timeIntervalSince1970: Double(1000-i)), labels: ["INBOX", "UNREAD"])
        })
        return AppStore(repo: repo, secrets: MemorySecretStore(), makeService: { _ in service }, isDemo: true)
    }
    func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(), "State failed to settle")
    }

    @Test func rapidQueryChangesAndPagingKeepLatestSelection() async throws {
        let store = try store()
        store.setMailbox(.all)
        store.setMailbox(.trash)
        store.setMailbox(.all)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let selected = store.selectedID
        let last = try #require(store.threads.last)
        store.loadMoreIfNeeded(after: last)
        store.loadMoreIfNeeded(after: last)
        try await eventually { store.threads.count == 200 }
        #expect(store.selectedID == selected)
        #expect(Set(store.threads.map(\.id)).count == 200)
        store.loadMoreIfNeeded(after: try #require(store.threads.last))
        store.setMailbox(.trash)
        try await eventually { !store.changingList && store.threads.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.threads.isEmpty)
    }

    @Test func rapidReaderNavigationAndEscapeDoNotOpenStaleMail() async throws {
        let store = try store()
        store.setMailbox(.all)
        try await eventually { !store.changingList && store.threads.count == 100 }
        store.open(store.threads[0])
        store.open(store.threads[1])
        try await eventually { store.openThread?.id == store.threads[1].id }
        #expect(store.openMessages.first?.threadId == store.threads[1].threadId)
        store.open(store.threads[2])
        store.back()
        try await Task.sleep(for: .milliseconds(60))
        #expect(store.openThread == nil)
        #expect(store.openMessages.isEmpty)
    }

    @Test func archiveAndUndoPreserveNavigation() async throws {
        let store = try store()
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let first = store.threads[0], second = store.threads[1]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        store.archive()
        try await eventually { store.openThread?.id == second.id }
        #expect(!store.threads.contains { $0.id == first.id })
        store.undo()
        try await eventually { store.threads.contains { $0.id == first.id } }
        try await eventually { store.openThread?.id == first.id }
        #expect(store.selectedID == first.id)
    }

    @Test func recoveryDoesNotReplaceAnotherEditor() async throws {
        let store = try store()
        let a = Draft(from: "me@example.com", to: "a@example.com", subject: "A", body: "Keep me")
        let b = Draft(from: "me@example.com", to: "b@example.com", subject: "B", body: "Editing")
        try await store.draftRecovery.preserve(a, reason: "Failure")
        store.draft = b
        store.recoverDraft(try #require(store.draftRecovery.drafts.first))
        #expect(store.draft == b)
        #expect(try store.repo.recoveryDrafts().first?.draft == a)
        store.draft = nil
        store.recoverDraft(try #require(store.draftRecovery.drafts.first))
        #expect(store.draft == a)
    }

    @Test func failedSendKeepsFirstDraftWhileSecondIsBeingEdited() async throws {
        let store = try store(service: DelayedFailureGmail())
        let a = Draft(from: "me@example.com", to: "a@example.com", subject: "A", body: "Keep this")
        let b = Draft(from: "me@example.com", to: "b@example.com", subject: "B", body: "Still editing")
        store.draft = a
        store.send(a)
        try await eventually { store.draft == nil }
        store.draft = b
        try await eventually { store.draftRecovery.drafts.contains { $0.id == a.id } }
        #expect(store.draft == b)
        #expect(try store.repo.recoveryDrafts().contains { $0.draft == a })
    }

    @Test func attachmentImportChecksLimitsBeforeReadingAndWritesValidFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: file)
        do {
            _ = try await AttachmentIO.shared.importFile(file, remainingBytes: 4)
            Issue.record("Oversized attachment accepted")
        } catch { #expect(error is AttachmentIO.ImportError) }
        let attachment = try await AttachmentIO.shared.importFile(file, remainingBytes: 5)
        #expect(attachment.data == Data("hello".utf8))
        let saved = root.appendingPathComponent("saved.txt")
        try await AttachmentIO.shared.write(try #require(attachment.data), to: saved)
        #expect(try Data(contentsOf: saved) == attachment.data)
    }

    @Test func viewportBatchesVisibilityChanges() async throws {
        let viewport = ReaderViewport()
        viewport.setVisible("a", true)
        viewport.setVisible("b", true)
        viewport.setVisible("a", false)
        try await eventually { viewport.visible == ["b"] }
    }
}

private actor SlowCalendar: CalendarSource {
    var calls = 0
    var cancelled = 0
    func events(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        calls += 1
        do { try await Task.sleep(for: .milliseconds(100)) }
        catch { cancelled += 1; throw error }
        return []
    }
}

extension InteractionTests {
    @Test func calendarCoalescesNearbyDaysAndCancelsSupersededRequests() async throws {
        let model = CalendarModel(), source = SlowCalendar()
        model.makeSources = { ["a": source] }
        let today = Date()
        model.refresh(around: today)
        model.refresh(around: today.addingTimeInterval(86400))
        try await eventually { model.loaded && !model.isLoading }
        #expect(await source.calls == 1)
        model.refresh(around: today.addingTimeInterval(100 * 86400))
        try await Task.sleep(for: .milliseconds(20))
        model.refresh(around: today) // Cached day wins; distant in-flight results cannot replace it.
        try await Task.sleep(for: .milliseconds(120))
        #expect(await source.cancelled == 1)
        #expect(!model.isLoading)
    }
}

private struct DelayedFailureGmail: GmailService {
    func profile() async throws -> GmailProfile { GmailProfile(emailAddress: "", historyId: "1") }
    func listMessageIDs(query: String, limit: Int) async throws -> [String] { [] }
    func message(id: String, format: GmailMessageFormat) async throws -> GmailMessage { throw GmailError.notFound }
    func history(since historyId: String) async throws -> GmailHistory { GmailHistory(records: [], historyId: historyId) }
    func modifyThread(id: String, add: [String], remove: [String]) async throws {}
    func modifyMessage(id: String, add: [String], remove: [String]) async throws {}
    func trashThread(id: String) async throws {}
    func untrashThread(id: String) async throws {}
    func send(raw: String, threadId: String?) async throws -> String? {
        try await Task.sleep(for: .milliseconds(120))
        throw GmailError.notFound
    }
    func draftID(messageId: String) async throws -> String? { nil }
    func updateDraft(id: String, raw: String, threadId: String?) async throws {}
    func sendDraft(id: String) async throws -> String? { nil }
    func attachment(messageId: String, attachmentId: String) async throws -> Data {
        guard let data = DemoAttachments.data(for: attachmentId) else { throw GmailError.notFound }
        return data
    }
}


extension InteractionTests {
    private func performUndoable(_ action: String, on store: AppStore, thread: ThreadSummary) {
        switch action {
        case "trash": store.trash()
        case "snooze": store.remind(thread, at: Date().addingTimeInterval(86400))
        default: store.archive()
        }
    }

    @Test(arguments: ["archive", "trash", "snooze"])
    func listUndoRestoresSelectionWithoutOpening(_ action: String) async throws {
        let store = try store()
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let first = store.threads[0]
        performUndoable(action, on: store, thread: first)
        #expect(store.selectedID != first.id)
        store.undo()
        try await eventually { store.selectedID == first.id }
        #expect(store.openThread == nil)
        #expect(store.repo.threadState(account: first.account, threadId: first.threadId).unread)
        #expect(store.repo.reminder(account: first.account, threadId: first.threadId) == nil)
    }

    @Test(arguments: ["archive", "trash", "snooze"])
    func immediateReaderUndoCancelsAutomaticNextOpen(_ action: String) async throws {
        let store = try store()
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let first = store.threads[0]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        performUndoable(action, on: store, thread: first)
        store.undo() // Next reader's asynchronous body load has not completed yet.
        try await eventually { store.openThread?.id == first.id && store.currentThread?.id == first.id }
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.selectedID == first.id)
        #expect(store.openThread?.id == first.id)
    }

    @Test func lastThreadUndoReopensReader() async throws {
        let store = try store(count: 1)
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 1 }
        let first = store.threads[0]
        store.open(first)
        try await eventually { store.openThread != nil }
        store.archive()
        #expect(store.openThread == nil && store.threads.isEmpty)
        store.undo()
        try await eventually { store.openThread?.id == first.id }
    }

    @Test(arguments: ["navigate", "close", "mailbox", "compose"])
    func undoDoesNotStealAnIntentionallyChangedContext(_ action: String) async throws {
        let store = try store()
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let first = store.threads[0], third = store.threads[2]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        store.archive()
        try await eventually { store.openThread?.id != first.id }
        switch action {
        case "navigate":
            store.open(third)
            try await eventually { store.openThread?.id == third.id }
        case "close": store.closeThread()
        case "mailbox":
            store.setMailbox(.all)
            try await eventually { !store.changingList }
        default: store.draft = Draft(from: "me@example.com", to: "", subject: "Keep editing", body: "Text")
        }
        let selected = store.selectedID, open = store.openThread?.id
        store.undo()
        try await eventually { store.repo.threadState(account: first.account, threadId: first.threadId).inInbox }
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.selectedID == selected)
        #expect(store.openThread?.id == open)
        if action == "compose" { #expect(store.draft?.body == "Text") }
    }

    @Test func undoReminderRemovalRestoresReminderAndReader() async throws {
        let store = try store(count: 1)
        try store.repo.snoozeSomeday(account: "me@example.com", threadId: "t0", ifNoReply: true)
        store.setMailbox(.reminders)
        try await eventually { !store.changingList && store.threads.count == 1 }
        let first = store.threads[0]
        let reminder = store.repo.reminder(account: first.account, threadId: first.threadId)
        store.open(first)
        try await eventually { store.openThread != nil }
        store.archive() // E in Reminders removes the reminder.
        #expect(store.repo.reminder(account: first.account, threadId: first.threadId) == nil)
        store.undo()
        try await eventually { store.openThread?.id == first.id }
        #expect(store.repo.reminder(account: first.account, threadId: first.threadId) == reminder)
        #expect(!store.repo.threadState(account: first.account, threadId: first.threadId).inInbox)
    }

    @Test func consecutiveActionsUndoOnlyTheMostRecentThread() async throws {
        let store = try store()
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 100 }
        let first = store.threads[0], second = store.threads[1]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        store.archive()
        store.archive() // Acts on pendingOpen, even before the second body is ready.
        store.undo()
        try await eventually { store.openThread?.id == second.id && store.currentThread?.id == second.id }
        #expect(!store.repo.threadState(account: first.account, threadId: first.threadId).inInbox)
        #expect(store.repo.threadState(account: second.account, threadId: second.threadId).inInbox)
        store.undo() // The new informational toast has no historical action attached.
        #expect(store.currentThread?.id == second.id)
    }

    @Test func unreadOnlyLastThreadUndoKeepsReadConversationVisible() async throws {
        let store = try store(count: 1)
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 1 }
        let originallyUnreadOnly = store.unreadOnly
        if !originallyUnreadOnly { store.toggleUnreadOnly() }
        defer { if store.unreadOnly != originallyUnreadOnly { store.toggleUnreadOnly() } }
        try await eventually { !store.changingList && store.threads.count == 1 }
        let first = store.threads[0]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        store.archive()
        store.undo()
        try await eventually { store.openThread?.id == first.id && store.threads.contains { $0.id == first.id } }
    }

    @Test func undoArchivePreservesSubsequentStarAndUnreadChanges() async throws {
        let store = try store(count: 1)
        store.setMailbox(.all)
        try await eventually { !store.changingList && store.threads.count == 1 }
        let first = store.threads[0]
        store.open(first)
        try await eventually { store.openThread?.id == first.id }
        store.archive()
        store.toggleStar()
        store.toggleRead() // Mark unread closes the reader intentionally.
        store.undo()
        try await eventually { store.repo.threadState(account: first.account, threadId: first.threadId).inInbox }
        let message = try #require(store.repo.message(account: first.account, id: first.latestMessageId))
        #expect(message.isStarred && message.isUnread)
        #expect(store.openThread == nil)
    }

    @Test func failedUndoReportsFailure() async throws {
        let store = try store()
        store.showToast("Test", undo: { throw GmailError.notFound })
        store.undo()
        #expect(store.toast?.isError == true)
        #expect(store.toast?.message != "Undone")
    }
}

extension InteractionTests {
    @Test func hReturnsSilentlyToImportantWithPurpleReminderState() async throws {
        let store = try store(count: 1)
        store.setSplit(.other)
        try await eventually { !store.changingList && store.threads.count == 1 }
        let thread = store.threads[0]
        let panels = ReminderAlerts.shared.visiblePanels.count
        store.remind(thread, at: Date().addingTimeInterval(3600))
        var reminder = try #require(store.repo.reminder(account: thread.account, threadId: thread.threadId))
        #expect(reminder.kind == .snooze)
        reminder.due = Date().addingTimeInterval(-1)
        try store.repo.setReminder(reminder)
        store.wakeDueReminders()
        store.setSplit(.tag("Important"))
        try await eventually { !store.changingList && store.threads.count == 1 }
        let returned = try #require(store.threads.first)
        #expect(returned.id == thread.id)
        #expect(returned.reminder?.wokeAt != nil)
        #expect(returned.isUnread)
        #expect(returned.showsReturnedReminder)
        #expect(ReminderAlerts.shared.visiblePanels.count == panels)
        #expect(store.repo.dueReminders(at: Date()).isEmpty)

        store.open(returned)
        try await eventually {
            store.openThread?.id == returned.id && store.threads.first?.isUnread == false
        }
        let read = try #require(store.threads.first)
        #expect(!read.showsReturnedReminder)
        #expect(read.reminder?.wokeAt != nil)
        #expect(read.tags.contains("Important"))
        store.closeThread()
        store.reload()
        try await eventually { !store.changingList && store.threads.first?.isUnread == false }
        #expect(store.threads.first?.showsReturnedReminder == false)

        // Explicitly marking unread/read follows the same indicator lifecycle.
        store.selectedID = returned.id
        store.toggleRead()
        try await eventually { store.threads.first?.showsReturnedReminder == true }
        store.toggleRead()
        try await eventually { store.threads.first?.isUnread == false }
        #expect(store.threads.first?.showsReturnedReminder == false)
    }
}
