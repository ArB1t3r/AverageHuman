import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Superhuman reminder comparison")
struct ReminderSuggestionTests {
    var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 7, minute: 10))! }
    func rows(_ input: String) -> [ReminderSuggestion] { ReminderTime.suggestions(input, now: now, calendar: calendar) }
    func stamps(_ input: String) -> [String] {
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return rows(input).map { $0.date.map { formatter.string(from: $0) } ?? "someday" }
    }
    @Test func observedPrefixCandidatesAndOrdering() {
        #expect(rows("tom").map(\.title) == ["tomorrow"])
        #expect(stamps("tom") == ["2026-11-02 08:00"])
        #expect(rows("nov").map(\.title) == ["on November 1st", "on November 2nd", "on November 3rd"])
        #expect(stamps("3") == ["2026-11-01 07:13", "2026-11-01 10:10", "2026-11-04 08:00"])
        #expect(rows("3 h").map(\.title) == ["in 3 hours"])
        #expect(stamps("next") == ["2026-11-09 08:00", "2026-12-01 08:00", "2027-01-01 08:00", "2026-11-02 08:00", "2026-11-07 08:00"])
        #expect(stamps("next week") == ["2026-11-09 08:00", "2026-11-02 08:00", "2026-11-07 08:00"])
        #expect(Set(rows("next week").map(\.id)).count == 3)
        #expect(rows("next week").map(\.detail) == ["MON, NOV 09, 8:00 AM", "MON, 8:00 AM", "SAT, 8:00 AM"])
    }
    @Test func observedTimeAndWeekdayInterpretations() {
        #expect(stamps("tomorrow 9") == ["2026-11-02 09:00", "2026-11-02 21:00"])
        #expect(stamps("tomorrow 9:") == ["2026-11-02 09:00", "2026-11-02 09:30", "2026-11-02 21:00"])
        #expect(stamps("tomorrow at") == ["2026-11-02 07:00", "2026-11-02 08:00", "2026-11-02 09:00"])
        #expect(stamps("4:30") == ["2026-11-01 16:30", "2026-11-02 16:30"])
        #expect(stamps("fri") == ["2026-11-06 08:00"])
        #expect(stamps("next fri") == ["2026-11-13 08:00"])
        #expect(stamps("7 days") == ["2026-11-10 08:00"])
        #expect(stamps("in 1 week") == ["2026-11-08 08:00"])
        #expect(stamps("nov 5 at 2") == ["2026-11-05 14:00"])
        #expect(stamps("nov 5 2") == ["2026-11-05 08:00"])
        #expect(stamps("11/5") == ["2026-11-05 08:00"])
    }
    @Test func completionNeverChangesSelectedDate() throws {
        for text in ["next", "3", "tom", "nov", "tomorrow 9:", "next fri", "11/5"] {
            for row in rows(text) {
                #expect(ReminderTime.parse(row.completion, now: now, calendar: calendar) == row.date, "\(row.completion)")
            }
        }
        // Explicit intentional differences: reject impossible dates instead of reference's silent clamping.
        #expect(rows("nov 31").isEmpty)
        #expect(rows("gibberish").isEmpty)
        #expect(rows(String(repeating: "x", count: 201)).isEmpty)
        let later = calendar.date(from: DateComponents(year: 2028, month: 3, day: 1))!
        let leap = try #require(ReminderTime.parse("feb 29", now: later, calendar: calendar))
        #expect(calendar.component(.year, from: leap) == 2032)
        #expect(calendar.component(.day, from: leap) == 29)
    }
    @Test func somedayHasNoInventedDate() {
        for input in ["some", "someday", "someday 9am"] {
            #expect(rows(input).map(\.title) == ["someday"])
            #expect(rows(input).first?.date == nil)
            #expect(rows(input).first?.completion == "someday")
        }
        #expect(rows("").last?.title == "someday")
        #expect(rows("").last?.date == nil)
    }

    @Test func expandedObservedCases() {
        #expect(stamps("2026-11-05") == ["2026-11-05 20:00", "2026-11-05 08:00"])
        #expect(rows("tomorrow 14").map(\.title) == ["tomorrow at 2 pm"])
        #expect(rows("fri 2pm").map(\.title) == ["on Friday at 2 pm"])
        #expect(rows("nov 5 14:30").map(\.title) == ["on November 5th at 2:30 pm"])
        #expect(rows("tomorrow 9:").map(\.title) == ["tomorrow at 9:00 am", "tomorrow at 9:30 am", "tomorrow at 9:00 pm"])
        #expect(stamps("tomorrow 14") == ["2026-11-02 14:00"])
        #expect(stamps("fri 2pm") == ["2026-11-06 14:00"])
        #expect(stamps("nov 5 14:30") == ["2026-11-05 14:30"])
        #expect(stamps("in 30 min") == ["2026-11-01 07:40"])
        #expect(stamps("5 nov") == ["2026-11-05 08:00"])
        #expect(stamps("fri at") == ["2026-11-06 19:00", "2026-11-06 18:00", "2026-11-06 17:00"])
        #expect(stamps("next w") == ["2026-11-09 08:00", "2026-11-11 08:00", "2026-11-02 08:00", "2026-11-07 08:00"])
        #expect(stamps("next weekend") == ["2026-11-07 08:00"])
        #expect(stamps("tonight") == ["2026-11-01 20:00"])
    }

}
