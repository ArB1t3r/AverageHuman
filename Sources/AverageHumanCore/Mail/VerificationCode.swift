import Foundation

/// Deterministic on-device extraction. Ambiguous messages return nil rather than copying a guessed code.
public enum VerificationCode {
    public struct Match: Equatable, Sendable { public let code: String; public let rule: String }
    private static let anchors = try! NSRegularExpression(pattern: #"(?i)验证码|驗證碼|验证代码|驗證代碼|校验码|校驗碼|动态码|動態碼|动态密码|動態密碼|动态口令|動態口令|登录码|登入碼|安全码|安全碼|确认码|確認碼|一次性密码|一次性密碼|(?:verification|security|authentication|confirmation|validation|login|log.in|sign.in|one.time|single.use|launch|access)\s+(?:code|password|passcode)|\b(?:OTP|passcode|PIN)\b|\b(?:sign.in|log.in|login)\s+verification\b|\b(?:[4-9]|four|five|six|seven|eight|nine)[ -]digit\s+(?:code|PIN)\b|(?:enter|use|type)\s+(?:the\s+|this\s+|your\s+)?code"#)
    private static let tokens = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9_@./-])(?:[A-Za-z0-9]{3,5}-[A-Za-z0-9]{3,5}|[0-9]{3}[ \t][0-9]{3}|[0-9]{4}[ \t][0-9]{4}|[A-Za-z0-9]{4,10})(?![A-Za-z0-9_@./-])"#)
    public static func extract(subject: String, body: String) -> Match? {
        let subject = clean(subject)
        let text = subject + "\n" + clean(currentContent(String(body.prefix(24000))))
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let markers = anchors.matches(in: text, range: range)
        guard !markers.isEmpty else { return nil }
        let authentication = text.range(of: #"(?i)验证码|驗證碼|校验码|校驗碼|动态码|動態碼|动态密码|動態密碼|动态口令|動態口令|登录码|登入碼|安全码|安全碼|确认码|確認碼|验证代码|驗證代碼|一次性|verification|authentication|confirmation code|validation code|security code|access code|sign.in|log.in|login|one.time|single.use|OTP|launch code"#, options: .regularExpression) != nil
        guard authentication else { return nil }
        var candidates: [String: Int] = [:]
        for match in tokens.matches(in: text, range: range) {
            let raw = source.substring(with: match.range)
            let code = raw.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
            if ["ONE-TIME", "TWO-FACTOR"].contains(code.uppercased()) { continue }
            let lineRange = source.lineRange(for: match.range)
            let isolated = source.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines) == raw
            let digits = code.filter(\.isNumber).count
            let upperLetters = digits == 0 && code == code.uppercased() && code.contains(where: \.isLetter)
            guard digits > 0 || upperLetters else { continue }
            if ["PLEASE", "VERIFY", "SECURITY", "ENTER", "LOGIN", "SIGNIN", "CODE", "YOUR", "BELOW", "ABOVE", "ACCOUNT", "PASSWORD", "SUPPORT"].contains(code) { continue }
            if digits == code.count && code.count > 8 { continue }
            // Money, dates, phone numbers, and durations are not login codes.
            let before = source.substring(with: NSRange(location: max(0, match.range.location - 24), length: min(24, match.range.location)))
            let afterStart = NSMaxRange(match.range)
            let after = source.substring(with: NSRange(location: afterStart, length: min(35, source.length - afterStart)))
            if before.range(of: #"(?i)(?:[$€£¥]|order\s*(?:id|number|#)?\s*[:#]?|invoice\s*[:#]?|phone\s*[:#]?)\s*$"#, options: .regularExpression) != nil { continue }
            if after.range(of: #"(?i)^\s*(?:minutes?|seconds?|hours?|days?|分钟|分鐘|秒|小时|小時|年|月|日)\b|^[.,]\d"#, options: .regularExpression) != nil { continue }
            
            var best = 0
            for marker in markers {
                let preceding = NSMaxRange(marker.range) <= match.range.location
                let distance = preceding ? match.range.location - NSMaxRange(marker.range) : marker.range.location - NSMaxRange(match.range)
                guard distance >= 0, distance <= (preceding ? 160 : 35) else { continue }
                let betweenStart = preceding ? NSMaxRange(marker.range) : NSMaxRange(match.range)
                let between = source.substring(with: NSRange(location: betweenStart, length: distance))
                if distance > 100 && !isolated { continue }
                if upperLetters && !code.contains("-") && distance > 12 { continue }
                if digits == 4 && code.count == 4 && !isolated && distance > 12 { continue }
                if between.contains("http") || between.contains("@") { continue }
                let score = 200 - distance + (preceding ? 15 : 0) + (match.range.location < (subject as NSString).length ? 35 : 0)
                best = max(best, score)
            }
            if best >= 85 { candidates[code] = max(candidates[code] ?? 0, best) }
        }
        let ranked = candidates.sorted { $0.value > $1.value }
        guard let winner = ranked.first else { return nil }
        if ranked.count > 1, winner.value - ranked[1].value < 30 { return nil }
        return Match(code: winner.key, rule: winner.key.contains("-") ? "hyphenated" : winner.key.allSatisfy(\.isNumber) ? "numeric" : "alphanumeric")
    }
    /// Ignore quoted history, but do not reject a fresh code just because the subject starts with Re:.
    private static func currentContent(_ value: String) -> String {
        var lines: [String] = []
        for line in value.components(separatedBy: .newlines) {
            if line.range(of: #"(?i)^\s*(?:On .{1,240}wrote:|在.{1,240}写道[:：]|-{2,}\s*(?:Original Message|Forwarded message)|Begin forwarded message:)"#, options: .regularExpression) != nil { break }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix(">") { continue }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
    public static func clean(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: #"https?://\S+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[\u{200B}\u{200C}\u{200D}\u{FEFF}\u{034F}\u{00AD}]", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t\u00a0]+"#, with: " ", options: .regularExpression)
    }
    /// No codes, full bodies or addresses in audit output.
    public static func redacted(_ text: String) -> String {
        let clean = clean(text)
        let output = NSMutableString(string: clean)
        for match in tokens.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).reversed() {
            let token = (clean as NSString).substring(with: match.range)
            if token.contains(where: \.isNumber) || (token == token.uppercased() && token.contains(where: \.isLetter)) { output.replaceCharacters(in: match.range, with: "[CODE/NUMBER]") }
        }
        return output as String
    }
}

public struct VerificationAlertGate: Sendable {
    private let started: Date
    private var seen: Set<String> = []
    public init(started: Date = Date()) { self.started = started }
    public mutating func accept(_ message: MailMessage, now: Date = Date()) -> Bool {
        guard message.date >= started, message.date <= now.addingTimeInterval(60), now.timeIntervalSince(message.date) <= 300,
              message.labels.isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"]) else { return false }
        return seen.insert(message.account + "/" + message.id).inserted
    }
}
