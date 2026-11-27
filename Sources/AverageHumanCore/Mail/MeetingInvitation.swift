import Foundation

/// A conservative, local iCalendar projection. Unsupported time zones stay explicit rather than being guessed.
public struct MeetingInvitation: Sendable, Equatable {
    public struct Person: Sendable, Equatable {
        public let name: String
        public let email: String
        public let response: String
    }
    public let uid: String
    public let title: String
    public let start: Date?
    public let end: Date?
    public let rawStart: String
    public let timeZone: String?
    public let allDay: Bool
    public let location: String
    public let organizer: Person?
    public let attendees: [Person]
    public let details: String
    public let joinURL: URL?
    public let cancelled: Bool
    public let recurring: Bool

    public static func parse(_ data: Data) -> MeetingInvitation? {
        guard data.count <= 512 * 1024, let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
            .components(separatedBy: "\n")
        var properties: [(String, [String: String], String)] = []
        var depth = 0, events = 0
        for line in lines {
            if line.uppercased() == "BEGIN:VEVENT" { events += 1; depth = 1; continue }
            if line.uppercased() == "END:VEVENT" { depth = 0; continue }
            guard depth > 0 else { continue }
            if line.uppercased().hasPrefix("BEGIN:") { depth += 1; continue }
            if line.uppercased().hasPrefix("END:") { depth -= 1; continue }
            guard depth == 1 else { continue }
            // Colons and semicolons inside quoted parameter values are not separators.
            var quoted = false, split: String.Index?
            for index in line.indices {
                if line[index] == "\"" { quoted.toggle() }
                if line[index] == ":", !quoted { split = index; break }
            }
            guard let split else { continue }
            let head = String(line[..<split])
            var parts: [String] = [], part = ""
            quoted = false
            for char in head {
                if char == "\"" { quoted.toggle() }
                if char == ";", !quoted { parts.append(part); part = "" } else { part.append(char) }
            }
            parts.append(part)
            var params: [String: String] = [:]
            for item in parts.dropFirst() {
                let pair = item.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { params[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            properties.append((parts[0].uppercased(), params, String(line[line.index(after: split)...])))
        }
        guard events == 1, let start = properties.first(where: { $0.0 == "DTSTART" }) else { return nil }
        func value(_ name: String) -> String { properties.first { $0.0 == name }.map { unescape($0.2) } ?? "" }
        func person(_ p: (String, [String: String], String)) -> Person {
            let email = p.2.lowercased().hasPrefix("mailto:") ? String(p.2.dropFirst(7)) : p.2
            return Person(name: unescape(p.1["CN"] ?? ""), email: email, response: p.1["PARTSTAT"] ?? "NEEDS-ACTION")
        }
        let allDay = start.1["VALUE"] == "DATE" || start.2.count == 8
        let began = date(start.2, zone: start.1["TZID"], allDay: allDay)
        var finish = properties.first { $0.0 == "DTEND" }.flatMap { date($0.2, zone: $0.1["TZID"], allDay: allDay) }
        if finish == nil, let began, let seconds = duration(value("DURATION")) {
            finish = began.addingTimeInterval(seconds)
        }
        if let began, let finish, finish < began { return nil }
        let location = value("LOCATION"), details = value("DESCRIPTION")
        let sources = [value("CONFERENCE"), value("X-GOOGLE-CONFERENCE"), location, value("URL"), details]
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let urls = sources.flatMap { text in
            detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        }
        let join = urls.first { url in
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            return ["meet.google.com", "zoom.us", "zoom.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        }
        return MeetingInvitation(uid: value("UID"), title: value("SUMMARY"), start: began, end: finish, rawStart: start.2,
            timeZone: start.1["TZID"], allDay: allDay, location: location,
            organizer: properties.first { $0.0 == "ORGANIZER" }.map(person),
            attendees: properties.filter { $0.0 == "ATTENDEE" }.map(person), details: details,
            joinURL: join, cancelled: value("STATUS") == "CANCELLED" || lines.contains { $0.uppercased() == "METHOD:CANCEL" },
            recurring: properties.contains { $0.0 == "RRULE" || $0.0 == "RECURRENCE-ID" })
    }
    private static func duration(_ value: String) -> TimeInterval? {
        guard let regex = try? NSRegularExpression(pattern: #"^\+?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$"#),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)), value.contains(where: { $0.isNumber }) else { return nil }
        let source = value as NSString
        let units: [Double] = [604800, 86400, 3600, 60, 1]
        return (1...5).reduce(0.0) { result, index in
            let range = match.range(at: index)
            return result + (range.location == NSNotFound ? 0 : (Double(source.substring(with: range)) ?? 0) * units[index - 1])
        }
    }
    private static func date(_ value: String, zone: String?, allDay: Bool) -> Date? {
        let tz: TimeZone
        if value.hasSuffix("Z") { tz = TimeZone(secondsFromGMT: 0)! }
        else if let zone { guard let known = TimeZone(identifier: zone) else { return nil }; tz = known }
        else { tz = .current }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = tz
        formatter.isLenient = false
        formatter.dateFormat = allDay ? "yyyyMMdd" : value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return formatter.date(from: value)
    }
    private static func unescape(_ value: String) -> String {
        var result = "", escaped = false
        for char in value {
            if escaped { result.append(char == "n" || char == "N" ? "\n" : char); escaped = false }
            else if char == "\\" { escaped = true } else { result.append(char) }
        }
        if escaped { result.append("\\") }
        return result
    }
}
