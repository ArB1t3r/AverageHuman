import Foundation

public struct ReminderSuggestion: Identifiable, Sendable {
    public var id: String { completion + "|" + (date.map { String($0.timeIntervalSince1970) } ?? "someday") }
    public let completion: String
    public let title: String
    public let date: Date?
    public let detail: String
}

extension ReminderTime {
    private static let suggestionMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let suggestionWeekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let durationPrefix = try! NSRegularExpression(pattern: #"^(?:in )?(\d{1,3})\s*([a-z]*)$"#)
    private static let ambiguousClock = try! NSRegularExpression(pattern: #"^(.+?)\s+(?:at\s+)?(\d{1,2})(:?)$"#)
    private static let isoDateOnly = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)
    private static let partialYear = try! NSRegularExpression(pattern: #"^([a-z]+) (\d{1,2}) (\d{1,3})$"#)
    private static let bareClock = try! NSRegularExpression(pattern: #"^(\d{1,2}):(\d{2})$"#)

    /// A bounded, deterministic completion list. No mail data or remote model is involved.
    public static func suggestions(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> [ReminderSuggestion] {
        guard input.count <= 200 else { return [] }
        let text = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result: [ReminderSuggestion] = []
        func add(_ completion: String, title: String? = nil, date: Date? = nil) {
            guard result.count < 8, let due = date ?? parse(completion, now: now, calendar: calendar), due > now,
                  !result.contains(where: { $0.date == due && $0.title == (title ?? completion) }) else { return }
            result.append(ReminderSuggestion(completion: completion, title: title ?? suggestionTitle(completion, date: due, calendar: calendar), date: due, detail: suggestionDetail(due, now: now, calendar: calendar)))
        }
        func captures(_ pattern: NSRegularExpression) -> [String]? {
            let ns = text as NSString
            guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (1..<match.numberOfRanges).map { ns.substring(with: match.range(at: $0)) }
        }
        func presets() {
            for label in ["tomorrow", "next week", "next weekend"] where text.isEmpty || label.hasPrefix(text) {
                let date = label == "next week" ? next(weekday: 2, now: now, calendar: calendar) : parse(label, now: now, calendar: calendar)
                // Completion must preserve the preset's date, even when the typed phrase parses differently.
                if let date { add(explicitCompletion(date, calendar: calendar), title: label, date: date) }
            }
        }
        if text.isEmpty || "someday".hasPrefix(text) || text.hasPrefix("someday ") {
            if text.isEmpty { presets() }
            result.append(ReminderSuggestion(completion: "someday", title: "someday", date: nil, detail: "¯\\_(ツ)_/¯"))
            return result
        }
        if captures(isoDateOnly) != nil {
            add(text + " 20:00"); add(text + " 08:00")
            return result
        }
        if let parts = captures(durationPrefix), let amount = Int(parts[0]), amount > 0 {
            let unit = parts[1]
            for (aliases, canonical) in [(["m", "min", "mins", "minute", "minutes"], "minutes"), (["h", "hr", "hrs", "hour", "hours"], "hours"), (["d", "day", "days", "weekday", "weekdays"], "weekdays"), (["w", "wk", "week", "weeks"], "weeks"), (["mo", "month", "months"], "months")] {
                if unit.isEmpty && result.count >= 3 { break }
                if (unit != "m" || canonical == "minutes"), (!["w", "wk", "week", "weeks"].contains(unit) || canonical == "weeks"), unit.isEmpty || aliases.contains(unit) || canonical.hasPrefix(unit) {
                    let singular = amount == 1 ? String(canonical.dropLast()) : canonical
                    add("in \(amount) \(singular)")
                }
            }
            if !result.isEmpty { return result }
        }
        if let parts = captures(bareClock), let h = Int(parts[0]), h >= 1 && h <= 12 {
            let suffix = h < 8 ? "pm" : "am"
            for day in ["today", "tomorrow"] { add("\(day) at \(h):\(parts[1]) \(suffix)") }
            return result
        }
        if let parts = captures(partialYear), suggestionMonths.contains(where: { $0 == parts[0] || String($0.prefix(3)) == parts[0] }) {
            let year = String(calendar.component(.year, from: now))
            if year.hasPrefix(parts[2]) { add(parts[0] + " " + parts[1] + " " + year) }
            return result
        }
        if let parts = captures(ambiguousClock), let h = Int(parts[1]), (1...12).contains(h),
           !suggestionMonths.contains(where: { parts[0] == $0 || parts[0] == String($0.prefix(3)) }) {
            let day = parts[0].hasSuffix(" at") ? String(parts[0].dropLast(3)) : parts[0]
            if parts[2] == ":" {
                add("\(day) at \(h):00 am"); add("\(day) at \(h):30 am"); add("\(day) at \(h):00 pm")
            } else if suggestionMonths.contains(where: { day.hasPrefix($0 + " ") || day.hasPrefix(String($0.prefix(3)) + " ") }) {
                add("\(day) at \(h) \(h < 8 ? "pm" : "am")")
            } else {
                add("\(day) at \(h) am"); add("\(day) at \(h) pm")
            }
            if !result.isEmpty { return result }
        }
        if text.hasSuffix(" at") {
            let day = String(text.dropLast(3))
            let hours = day == "tomorrow" ? [7, 8, 9] : [19, 18, 17]
            for h in hours { add("\(day) at \(h > 12 ? h - 12 : h) \(h >= 12 ? "pm" : "am")") }
            return result
        }
        if let month = suggestionMonths.first(where: { $0.hasPrefix(text) }), text.count >= 2 {
            for day in 1...3 { add("\(month) \(day)") }
            return result
        }
        if let date = parse(text, now: now, calendar: calendar) {
            add(text, date: date)
        }
        let phrases = ["tomorrow", "tonight", "next week", "next month", "next quarter"] + suggestionWeekdays + (text.count > 5 ? suggestionWeekdays.map { "next " + $0 } : [])
        for phrase in phrases where phrase.hasPrefix(text) && phrase != text {
            // Abbreviated weekdays are already recognized; do not duplicate their full form.
            if !result.isEmpty && !text.hasPrefix("next") { break }
            if let date = parse(phrase, now: now, calendar: calendar), !result.contains(where: { $0.date == date }) { add(phrase, date: date) }
        }
        presets()
        return result
    }

    private static func suggestionTitle(_ input: String, date: Date, calendar: Calendar) -> String {
        var label = input
        let h = calendar.component(.hour, from: date), minute = calendar.component(.minute, from: date)
        let clock = "\(h % 12 == 0 ? 12 : h % 12)" + ((minute != 0 || input.contains(":")) ? String(format: ":%02d", minute) : "") + (h < 12 ? " am" : " pm")
        if input.count >= 10, input.prefix(10).range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            let day = calendar.component(.day, from: date)
            let suffix = (11...13).contains(day % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
            let label = "on " + suggestionMonths[calendar.component(.month, from: date) - 1].capitalized + " \(day)" + suffix + " " + String(calendar.component(.year, from: date))
            return label + (h == morningHour && minute == 0 ? "" : " at " + clock)
        }
        if input == "tonight" { return "tonight at " + clock }
        for day in ["tomorrow", "today"] where input.hasPrefix(day + " ") && input.contains(where: \.isNumber) {
            return day + " at " + clock
        }
        for weekday in suggestionWeekdays {
            for prefix in [weekday, String(weekday.prefix(3))] {
                if input.hasPrefix(prefix + " ") && input.contains(where: \.isNumber) { return "on " + weekday.capitalized + " at " + clock }
                if input.hasPrefix("next " + prefix + " ") && input.contains(where: \.isNumber) { return "next " + weekday.capitalized + " at " + clock }
            }
        }
        for weekday in suggestionWeekdays {
            if input == weekday || input == String(weekday.prefix(3)) { return "on " + weekday.capitalized }
            if input == "next " + weekday || input == "next " + String(weekday.prefix(3)) { return "next " + weekday.capitalized }
        }
        if suggestionMonths.contains(where: { input.hasPrefix($0 + " ") || input.hasPrefix(String($0.prefix(3)) + " ") }) {
            let day = calendar.component(.day, from: date)
            let suffix = (11...13).contains(day % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][day % 10] ?? "th"
            label = "on " + suggestionMonths[calendar.component(.month, from: date) - 1].capitalized + " \(day)" + suffix
            if input.contains(":" ) || input.contains("am") || input.contains("pm") || input.contains(" at ") {
                let h = calendar.component(.hour, from: date), m = calendar.component(.minute, from: date)
                label += " at \(h % 12 == 0 ? 12 : h % 12)" + (m == 0 ? "" : String(format: ":%02d", m)) + (h < 12 ? " am" : " pm")
            } else if input.hasSuffix(String(calendar.component(.year, from: date))) {
                label += " " + String(calendar.component(.year, from: date))
            }
        }
        return label
    }

    private static func explicitCompletion(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone; formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
    public static func suggestionDetail(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if calendar.isDate(date, inSameDayAs: now) { formatter.dateFormat = "h:mm a" }
        else if calendar.component(.year, from: date) != calendar.component(.year, from: now) { formatter.dateFormat = "MMM dd, yyyy, h:mm a" }
        else { formatter.dateFormat = days < 7 ? "EEE, h:mm a" : "EEE, MMM dd, h:mm a" }
        return formatter.string(from: date).uppercased()
    }
}
