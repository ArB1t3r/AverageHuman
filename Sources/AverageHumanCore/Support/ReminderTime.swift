import Foundation

/// A time for a reminder, as the picker offers it.
public struct ReminderOption: Hashable, Sendable, Identifiable {
    public var id: String { title }
    public var title: String
    public var date: Date

    public init(title: String, date: Date) {
        self.title = title
        self.date = date
    }
}

/// Reminder times: the usual choices, and whatever you type ("tomorrow 3pm", "2d", "fri", "dec 5").
public enum ReminderTime {
    /// Mornings start at 8, so "tomorrow" means the start of the day, not this time tomorrow.
    public static let morningHour = 8

    /// Later today, tomorrow morning, the weekend, next week and next month. Choices that make no sense right now
    /// (later today, late in the evening; this weekend, on the weekend) are left out.
    public static func presets(now: Date, calendar: Calendar = .current) -> [ReminderOption] {
        var options: [ReminderOption] = []
        if let later = laterToday(now: now, calendar: calendar) {
            options.append(ReminderOption(title: "Later today", date: later))
        }
        if let tomorrow = morning(daysFrom: 1, now: now, calendar: calendar) {
            options.append(ReminderOption(title: "Tomorrow", date: tomorrow))
        }
        if !calendar.isDateInWeekend(now), let saturday = next(weekday: 7, now: now, calendar: calendar),
           calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: saturday).day ?? 0 > 1 {
            options.append(ReminderOption(title: "This weekend", date: saturday))
        }
        if let monday = next(weekday: 2, now: now, calendar: calendar) {
            options.append(ReminderOption(title: "Next week", date: monday))
        }
        if let month = calendar.date(byAdding: .month, value: 1, to: now).flatMap({ atMorning($0, calendar: calendar) }) {
            options.append(ReminderOption(title: "Next month", date: month))
        }
        return options
    }

    /// How long to wait for a reply before a follow-up reminder goes off.
    public static let followUpChoices: [(title: String, after: TimeInterval)] = [
        ("1 day", 86_400), ("2 days", 2 * 86_400), ("3 days", 3 * 86_400), ("1 week", 7 * 86_400),
    ]

    /// Three hours from now, on the hour. Only offered when that's still a reasonable hour today.
    static func laterToday(now: Date, calendar: Calendar) -> Date? {
        guard let inThree = calendar.date(byAdding: .hour, value: 3, to: now),
              let hour = calendar.dateInterval(of: .hour, for: inThree)?.end else { return nil }
        let rounded = calendar.component(.minute, from: inThree) == 0 ? inThree : hour
        guard calendar.isDate(rounded, inSameDayAs: now), calendar.component(.hour, from: rounded) <= 21 else { return nil }
        return rounded
    }

    static func morning(daysFrom days: Int, now: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)).flatMap { atMorning($0, calendar: calendar) }
    }

    static func atMorning(_ date: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: date)
    }

    /// The next given weekday (1 is Sunday) after today, in the morning.
    static func next(weekday: Int, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.component(.weekday, from: now)
        var days = (weekday - today + 7) % 7
        if days == 0 { days = 7 }
        return morning(daysFrom: days, now: now, calendar: calendar)
    }

    // MARK: Typed times

    /// Reads a typed time. Returns nil unless it's understood and in the future.
    ///
    /// Understands "2h", "30 min", "in 3 days", "1w", weekdays ("fri", "monday"), "tomorrow", "tonight",
    /// "weekend", "next week", "next month", and dates and times in plain English ("dec 5", "tomorrow at 3pm").
    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard text.count <= 200 else { return nil }
        var input = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if input.hasPrefix("on ") { input = String(input.dropFirst(3)) }
        guard !input.isEmpty else { return nil }
        if let relative = relative(input, now: now, calendar: calendar) { return relative }
        if let keyword = keyword(input, now: now, calendar: calendar) { return keyword }
        if let weekday = weekdayNumber(input) { return next(weekday: weekday, now: now, calendar: calendar) }
        return explicit(input, now: now, calendar: calendar)
    }

    private static let units: [(names: [String], component: Calendar.Component, seconds: Int)] = [
        (["m", "min", "mins", "minute", "minutes"], .minute, 60),
        (["h", "hr", "hrs", "hour", "hours"], .hour, 3600),
        (["d", "day", "days"], .day, 86_400),
        (["w", "wk", "wks", "week", "weeks"], .weekOfYear, 7 * 86_400),
        (["mo", "mos", "month", "months"], .month, 30 * 86_400),
    ]

    /// "2h", "in 3 days", "30 min". Minutes and hours count from now; days and longer land in the morning.
    private static func relative(_ input: String, now: Date, calendar: Calendar) -> Date? {
        var text = Substring(input)
        if text.hasPrefix("in ") { text = text.dropFirst(3) }
        let digits = text.prefix { $0.isNumber }
        guard let amount = Int(digits), amount > 0, amount < 1000 else { return nil }
        let unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        if ["d", "day", "days", "weekday", "weekdays"].contains(unit) {
            var date = now, remaining = amount
            while remaining > 0 {
                guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
                date = next
                let weekday = calendar.component(.weekday, from: date)
                if weekday != 1 && weekday != 7 { remaining -= 1 }
            }
            return atMorning(date, calendar: calendar)
        }
        guard let match = units.first(where: { $0.names.contains(unit) }),
              let date = calendar.date(byAdding: match.component, value: amount, to: now) else { return nil }
        if match.component == .minute || match.component == .hour { return date }
        return atMorning(date, calendar: calendar)
    }

    private static func keyword(_ input: String, now: Date, calendar: Calendar) -> Date? {
        switch input {
        case "later", "later today": return laterToday(now: now, calendar: calendar)
        case "tomorrow", "tmr", "tmrw": return morning(daysFrom: 1, now: now, calendar: calendar)
        case "tonight", "this evening", "evening":
            let evening = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now)
            return evening.flatMap { $0 > now ? $0 : nil }
        case "weekend", "this weekend", "next weekend", "sat", "saturday": return next(weekday: 7, now: now, calendar: calendar)
        case "next week": return next(weekday: 2, now: now, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: 7, to: $0) }
        case "next month": return calendar.dateInterval(of: .month, for: now).flatMap { atMorning($0.end, calendar: calendar) }
        case "next quarter":
            let month = calendar.component(.month, from: now), year = calendar.component(.year, from: now)
            let nextMonth = ((month - 1) / 3 + 1) * 3 + 1
            return validDate(year: nextMonth > 12 ? year + 1 : year, month: nextMonth > 12 ? 1 : nextMonth, day: 1, calendar: calendar)
        default: return nil
        }
    }

    private static func weekdayNumber(_ input: String) -> Int? {
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        let full = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let extra = ["tues": 3, "weds": 4, "thur": 5, "thurs": 5]
        if let index = names.firstIndex(of: input) ?? full.firstIndex(of: input) { return index + 1 }
        return extra[input]
    }

    // Deterministic local grammar: no network/model calls, and no system detector using a different clock.
    private static let clockPattern = try! NSRegularExpression(pattern: #"^(.*?)(?:\s+at\s+|\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#)
    private static let monthPattern = try! NSRegularExpression(pattern: #"^([a-z]+)\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?$"#)
    private static let slashPattern = try! NSRegularExpression(pattern: #"^(\d{1,2})/(\d{1,2})(?:/(\d{4}))?(.*)$"#)
    private static let dayFirstPattern = try! NSRegularExpression(pattern: #"^(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]+)((?:\s+.*)?)$"#)
    private static let isoPattern = try! NSRegularExpression(pattern: #"^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$"#)
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    private static func groups(_ pattern: NSRegularExpression, _ text: String) -> [String]? {
        let source = text as NSString
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        return (1..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : source.substring(with: match.range(at: $0)) }
    }

    private static func explicit(_ input: String, now: Date, calendar: Calendar) -> Date? {
        var input = input
        if let parts = groups(slashPattern, input), let month = Int(parts[0]), (1...12).contains(month) {
            input = months[month - 1] + " " + parts[1] + (parts[2].isEmpty ? "" : " " + parts[2]) + parts[3]
        }
        if let match = groups(dayFirstPattern, input), months.contains(where: { $0 == match[1] || String($0.prefix(3)) == match[1] }) {
            input = match[1] + " " + match[0] + match[2]
        }
        var day = input, hour = morningHour, minute = 0, hasClock = false
        // A bare month/date ends in a number too; recognize it before splitting off a clock.
        let dateOnly = groups(monthPattern, input).map { parts in months.contains { $0 == parts[0] || String($0.prefix(3)) == parts[0] } } ?? false
        if !dateOnly, groups(isoPattern, input) == nil, let clock = groups(clockPattern, input), let h = Int(clock[1]) {
            day = clock[0].trimmingCharacters(in: .whitespaces)
            if day.hasSuffix(" at") { day = String(day.dropLast(3)) }
            minute = Int(clock[2]) ?? 0
            guard minute < 60 else { return nil }
            if clock[3].isEmpty { guard h < 24 else { return nil }; hour = h }
            else { guard (1...12).contains(h) else { return nil }; hour = h % 12 + (clock[3] == "pm" ? 12 : 0) }
            hasClock = true
        } else {
            for (phrase, h) in [("in the morning", 8), ("in the afternoon", 15), ("in the evening", 19), ("morning", 8), ("afternoon", 15), ("evening", 19), ("noon", 12), ("midnight", 0)] {
                if input == phrase || input.hasSuffix(" " + phrase) {
                    day = String(input.dropLast(phrase.count)).trimmingCharacters(in: .whitespaces)
                    hour = h; hasClock = true; break
                }
            }
        }
        if day.hasSuffix(" at") { day = String(day.dropLast(3)) }
        if day.hasPrefix("on ") { day = String(day.dropFirst(3)) }
        var base: Date?
        var rollYear = false
        if day.isEmpty || day == "today" { base = now }
        else if day == "tomorrow" || day == "tmr" || day == "tmrw" { base = morning(daysFrom: 1, now: now, calendar: calendar) }
        else if day == "day after tomorrow" { base = morning(daysFrom: 2, now: now, calendar: calendar) }
        else if day.hasPrefix("next "), let weekday = weekdayNumber(String(day.dropFirst(5))) {
            base = next(weekday: weekday, now: now, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: 7, to: $0) }
        } else if let weekday = weekdayNumber(day) {
            if hasClock, calendar.component(.weekday, from: now) == weekday,
               let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now), today > now { base = now }
            else { base = next(weekday: weekday, now: now, calendar: calendar) }
        }
        else if let relative = relative(day, now: now, calendar: calendar) { base = relative }
        else if let keyword = keyword(day, now: now, calendar: calendar) { base = keyword }
        else if let date = groups(isoPattern, day), let year = Int(date[0]), let month = Int(date[1]), let number = Int(date[2]) {
            base = validDate(year: year, month: month, day: number, calendar: calendar)
        } else if let date = groups(monthPattern, day), let index = months.firstIndex(where: { $0 == date[0] || String($0.prefix(3)) == date[0] }), let number = Int(date[1]) {
            let year = Int(date[2]) ?? calendar.component(.year, from: now)
            base = validDate(year: year, month: index + 1, day: number, calendar: calendar)
            rollYear = date[2].isEmpty
            // Feb 29 without a year resolves to the next leap year.
            if base == nil, rollYear, index == 1, number == 29 {
                for offset in 1...4 {
                    if let valid = validDate(year: year + offset, month: 2, day: 29, calendar: calendar) { base = valid; break }
                }
            }
        }
        guard let base, var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base),
              calendar.component(.hour, from: date) == hour, calendar.component(.minute, from: date) == minute else { return nil }
        if date <= now {
            if day.isEmpty, hasClock { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
            else if rollYear {
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                for offset in 1...4 {
                    guard let valid = validDate(year: parts.year! + offset, month: parts.month!, day: parts.day!, calendar: calendar),
                          let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: valid),
                          calendar.component(.hour, from: candidate) == hour,
                          calendar.component(.minute, from: candidate) == minute else { continue }
                    date = candidate; break
                }
            }
        }
        return date > now ? date : nil
    }

    private static func validDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: morningHour)),
              calendar.component(.month, from: date) == month, calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    // MARK: Showing times

    /// "Today, 6:00 PM", "Tomorrow, 8:00 AM", "Sat, 8:00 AM" within the week, "Mar 3, 8:00 AM" after that.
    public static func describe(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return "\(day(date, now: now, calendar: calendar)), \(time)"
    }

    /// Just enough for a list row: the time if it's today, otherwise the day.
    public static func short(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        return day(date, now: now, calendar: calendar)
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days > 0, days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}
