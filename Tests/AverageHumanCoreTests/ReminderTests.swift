import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Reminders")
struct ReminderTests {
    private let me = "me@example.com"
    /// The fixtures' "now".
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func inbox(_ repo: MailRepository) -> [String] {
        repo.threads(ThreadQuery(account: me)).map(\.threadId)
    }

    private func reminders(_ repo: MailRepository) -> [String] {
        repo.threads(ThreadQuery(account: me, mailbox: .reminders)).map(\.threadId)
    }

    @Test func remindersWaitInTheirListSoonestFirstAndLeaveTheInboxAlone() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([
            MailMessage.fixture(id: "a", minutesAgo: 10),
            MailMessage.fixture(id: "b", minutesAgo: 20),
            MailMessage.fixture(id: "c", minutesAgo: 30),
        ])
        for (thread, hours) in [("a", 48.0), ("b", 2.0)] {
            try repo.setReminder(Reminder(account: me, threadId: thread, kind: .remind, due: base.addingTimeInterval(hours * 3600)))
        }

        // Setting a reminder doesn't move anything.
        #expect(inbox(repo) == ["a", "b", "c"])
        #expect(reminders(repo) == ["b", "a"])
        let row = try #require(repo.threads(ThreadQuery(account: me)).first)
        #expect(row.reminder?.kind == .remind && row.reminder?.isPending == true)
        #expect(repo.nextReminderDue() == base.addingTimeInterval(2 * 3600))
        #expect(repo.threads(ThreadQuery(account: me, search: SearchQuery.parse("in:reminders"))).map(\.threadId).sorted() == ["a", "b"])
        // New mail in the conversation doesn't cancel it: you asked to be reminded.
        try repo.upsert([MailMessage.fixture(id: "a2", thread: "a", minutesAgo: 1)])
        #expect(try repo.settleReminders() == 0)
    }

    @Test func aReminderThatGoesOffPutsItsConversationOnTop() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([MailMessage.fixture(id: "old", minutesAgo: 600), MailMessage.fixture(id: "new", minutesAgo: 1)])
        try repo.setReminder(Reminder(account: me, threadId: "old", kind: .remind, due: base.addingTimeInterval(-60)))
        #expect(inbox(repo) == ["new", "old"])

        let due = repo.dueReminders(at: base)
        #expect(due.map(\.threadId) == ["old"])
        try repo.markReminderWoken(account: me, threadId: "old", at: base)

        #expect(inbox(repo) == ["old", "new"])
        #expect(reminders(repo).isEmpty)
        #expect(repo.dueReminders(at: base).isEmpty)
        #expect(repo.threads(ThreadQuery(account: me)).first?.reminder?.wokeAt == base)

        // Done with it: archiving drops the reminder, and the conversation sorts by its mail again.
        try repo.modifyThread(account: me, threadId: "old", add: [], remove: [SystemLabel.inbox])
        #expect(try repo.settleReminders() == 1)
        try repo.modifyThread(account: me, threadId: "old", add: [SystemLabel.inbox], remove: [])
        #expect(inbox(repo) == ["new", "old"])
    }

    @Test func storedSnoozeKeepsItsSemantics() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([MailMessage.fixture(id: "t")])
        try repo.setReminder(Reminder(account: me, threadId: "t", kind: .snooze, due: base))
        #expect(repo.reminder(account: me, threadId: "t")?.kind == .snooze)
    }

    @Test func aReplyCancelsAFollowUpButYourOwnMailDoesNot() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        let sentAt = base.addingTimeInterval(-3600)
        try repo.upsert([MailMessage.fixture(id: "s1", thread: "t", from: me, labels: [SystemLabel.sent], minutesAgo: 60)])
        try repo.setReminder(Reminder(account: me, threadId: "t", kind: .followUp, due: base.addingTimeInterval(86_400), since: sentAt))
        #expect(reminders(repo) == ["t"])

        // Another message of yours (a nudge from your phone) isn't a reply.
        try repo.upsert([MailMessage.fixture(id: "s2", thread: "t", from: me, labels: [SystemLabel.sent], minutesAgo: 30)])
        #expect(try repo.settleReminders() == 0)

        try repo.upsert([MailMessage.fixture(id: "r1", thread: "t", minutesAgo: 5)])
        #expect(try repo.settleReminders() == 1)
        #expect(reminders(repo).isEmpty)
    }

    @Test func removingAReminderReturnsItForUndo() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([MailMessage.fixture(id: "t")])
        let reminder = Reminder(account: me, threadId: "t", kind: .remind, due: base)
        try repo.setReminder(reminder)
        #expect(try repo.removeReminder(account: me, threadId: "t") == reminder)
        #expect(try repo.removeReminder(account: me, threadId: "t") == nil)
        try repo.setReminder(reminder)
        try repo.removeAccount(me)
        #expect(repo.nextReminderDue() == nil)
    }
}

@Suite("Reminder times")
struct ReminderTimeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    /// Wednesday, Oct 21 2026, at the given time, in Los Angeles.
    private func wednesday(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: hour, minute: minute))!
    }

    private func components(_ date: Date?) -> [Int] {
        guard let date else { return [] }
        let c = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return [c.month!, c.day!, c.hour!, c.minute!]
    }

    @Test func offersTheUsualTimes() {
        let presets = ReminderTime.presets(now: wednesday(10, 20), calendar: calendar)
        #expect(presets.map(\.title) == ["Later today", "Tomorrow", "This weekend", "Next week", "Next month"])
        #expect(presets.map { components($0.date) } == [[10, 21, 14, 0], [10, 22, 8, 0], [10, 24, 8, 0], [10, 26, 8, 0], [11, 21, 8, 0]])
        // Late in the evening there's no "later today".
        #expect(ReminderTime.presets(now: wednesday(22), calendar: calendar).first?.title == "Tomorrow")
    }

    @Test func understandsShorthand() {
        let now = wednesday(10, 20)
        func parse(_ text: String) -> [Int] { components(ReminderTime.parse(text, now: now, calendar: calendar)) }
        #expect(parse("2h") == [10, 21, 12, 20])
        #expect(parse("in 30 min") == [10, 21, 10, 50])
        #expect(parse("3d") == [10, 26, 8, 0])
        #expect(parse("1w") == [10, 28, 8, 0])
        #expect(parse("Tomorrow") == [10, 22, 8, 0])
        #expect(parse("fri") == [10, 23, 8, 0])
        #expect(parse("wed") == [10, 28, 8, 0]) // Today is Wednesday: the next one.
        #expect(parse("tonight") == [10, 21, 20, 0])
        #expect(parse("next week") == [11, 2, 8, 0])
        #expect(ReminderTime.parse("whenever", now: now, calendar: calendar) == nil)
        #expect(ReminderTime.parse("0h", now: now, calendar: calendar) == nil)
    }

    @Test func understandsPlainEnglishDates() throws {
        // The system's detector works from the real clock, so these are checked against it.
        let now = Date()
        let tomorrow = try #require(ReminderTime.parse("tomorrow at 3pm", now: now))
        #expect(Calendar.current.isDateInTomorrow(tomorrow))
        #expect(Calendar.current.component(.hour, from: tomorrow) == 15)
        // A named day is kept: "fri 3" isn't the 3rd unless that's a Friday.
        if let fri = ReminderTime.parse("fri 3pm", now: now) {
            #expect(Calendar.current.component(.weekday, from: fri) == 6)
            #expect(Calendar.current.component(.hour, from: fri) == 15)
        }
        if let partial = ReminderTime.parse("fri 3", now: now) {
            #expect(Calendar.current.component(.weekday, from: partial) == 6)
        }
        let date = try #require(ReminderTime.parse("december 5", now: now))
        #expect(Calendar.current.component(.hour, from: date) == ReminderTime.morningHour)
        #expect(date > now)
    }

    @Test func typedTimesUseProvidedClockAndRejectInvalidDates() {
        let now = wednesday(10, 20)
        func parse(_ text: String) -> [Int] { components(ReminderTime.parse(text, now: now, calendar: calendar)) }
        #expect(parse("in 3 hours") == [10, 21, 13, 20])
        #expect(parse("tomorrow 9am") == [10, 22, 9, 0])
        #expect(parse("fri 2pm") == [10, 23, 14, 0])
        #expect(parse("next friday at 2pm") == [10, 30, 14, 0])
        #expect(parse("nov 5 14:30") == [11, 5, 14, 30])
        #expect(parse("2026-11-05 14:30") == [11, 5, 14, 30])
        #expect(parse("tomorrow at noon") == [10, 22, 12, 0])
        #expect(parse("8 am") == [10, 22, 8, 0])
        #expect(parse("next weekend") == [10, 24, 8, 0])
        for invalid in ["gibberish", "do something tomorrow", "明天下午三点", "nov 31", "feb 30", "2026-02-30", "tomorrow 25:30", "tomorrow 9:99", "today 8am"] {
            #expect(ReminderTime.parse(invalid, now: now, calendar: calendar) == nil, "Must not guess: \(invalid)")
        }
    }

    @Test func typedDatesRespectTimeZonesAndDaylightSaving() throws {
        let beforeSpringChange = calendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 12))!
        #expect(ReminderTime.parse("tomorrow 2:30am", now: beforeSpringChange, calendar: calendar) == nil)
        let due = try #require(ReminderTime.parse("tomorrow 9am", now: beforeSpringChange, calendar: calendar))
        #expect(calendar.component(.hour, from: due) == 9)
        #expect(due.timeIntervalSince(beforeSpringChange) == 20 * 3600)
    }

    @Test func describesTimesRelativeToNow() {
        let now = wednesday(10)
        #expect(ReminderTime.describe(wednesday(18), now: now, calendar: calendar).hasPrefix("Today, "))
        #expect(ReminderTime.describe(wednesday(10).addingTimeInterval(86_400), now: now, calendar: calendar).hasPrefix("Tomorrow, "))
    }

    @Test func hRemindsAndGHGoesToReminders() {
        var interpreter = ShortcutInterpreter()
        let start = Date()
        #expect(interpreter.interpret(characters: "h", keyCode: 4, now: start) == .remind)
        #expect(interpreter.interpret(characters: "g", keyCode: 5, now: start) == nil)
        #expect(interpreter.interpret(characters: "h", keyCode: 4, now: start.addingTimeInterval(0.2)) == .go(.reminders))
    }

    @Test func sendingReportsTheConversation() async throws {
        let transport = StubTransport([.init(200, #"{"id":"m9","threadId":"t9"}"#)])
        let client = GmailClient(transport: transport, tokens: StaticTokens(), rateLimiter: nil)
        #expect(try await client.send(raw: "abc", threadId: nil) == "t9")
    }
}

extension ReminderTests {
    @Test(arguments: [false, true]) func snoozedTaskReturnsToImportantWithoutChangingItsClassification(disableImportant: Bool) throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([MailMessage.fixture(id: "task", minutesAgo: 600)])
        let important = ThreadQuery(account: me, split: .tag("Important"))
        if disableImportant {
            var tags = repo.tags()
            if let index = tags.firstIndex(where: { $0.name == "Important" }) { tags[index].isSplit = false }
            try repo.saveTags(tags)
        }
        #expect(repo.threads(important).isEmpty)
        try repo.snooze(account: me, threadId: "task", until: base.addingTimeInterval(60), ifNoReply: false, now: base)
        #expect(inbox(repo).isEmpty)
        let reminder = try #require(repo.reminder(account: me, threadId: "task"))
        try repo.wakeSnooze(reminder, at: base.addingTimeInterval(60))
        #expect(repo.threads(important).map(\.threadId) == ["task"])
        #expect(repo.tags().contains { $0.name == "Important" && $0.isSplit })
        #expect(repo.splitCounts(account: me).tags["Important"] == 1)
        #expect(repo.splitCounts(account: me).other == 0)
        #expect(repo.threads(important).first?.isUnread == true)
        #expect(repo.threads(important).first?.reminder?.wokeAt != nil)
        try ThreadIndex.rebuild(repo.db)
        #expect(repo.threads(important).map(\.threadId) == ["task"])
        // A later sync/AI-tag update must not remove the temporary Important placement.
        try repo.modifyThread(account: me, threadId: "task", add: [SystemLabel.starred], remove: [])
        try repo.modifyThread(account: me, threadId: "task", add: [], remove: [SystemLabel.starred])
        #expect(repo.threads(important).count == 1)
        try repo.snooze(account: me, threadId: "task", until: base.addingTimeInterval(120), ifNoReply: false, now: base)
        #expect(repo.threads(important).isEmpty)
        #expect(repo.reminder(account: me, threadId: "task")?.wokeAt == nil)
        #expect(try repo.db.query("SELECT * FROM message_tags WHERE tag='Important'").isEmpty)
    }

    @Test func legacyHSchedulesBecomeUnconditionalButSendingFollowUpsDoNot() throws {
        let repo = try makeRepository()
        try repo.addAccount(email: me, name: "Me")
        try repo.upsert([MailMessage.fixture(id: "a"), MailMessage.fixture(id: "b"), MailMessage.fixture(id: "c")])
        for (id, kind) in [("a", Reminder.Kind.snoozeIfNoReply), ("b", .somedayIfNoReply), ("c", .followUp)] {
            try repo.setReminder(Reminder(account: me, threadId: id, kind: kind, due: base, since: base.addingTimeInterval(-100)))
        }
        try repo.db.run("PRAGMA user_version=14")
        try Schema.migrate(repo.db)
        #expect(repo.reminder(account: me, threadId: "a")?.kind == .snooze)
        #expect(repo.reminder(account: me, threadId: "a")?.due == base)
        #expect(repo.reminder(account: me, threadId: "a")?.since == nil)
        #expect(repo.reminder(account: me, threadId: "b")?.kind == .someday)
        #expect(repo.reminder(account: me, threadId: "c")?.kind == .followUp)
        #expect(repo.reminder(account: me, threadId: "c")?.since != nil)
        try repo.upsert([MailMessage.fixture(id: "reply", thread: "a", minutesAgo: 0)])
        _ = try repo.settleReminders()
        #expect(repo.reminder(account: me, threadId: "a") != nil)
    }
}
