import Foundation
import Testing
@testable import AverageHumanCore
struct VerificationCodeTests {
    @Test(arguments: [
        ("Tesla Verification Code: 123456", "", "123456"),
        ("234567 | Clutter Sign-In Verification", "Hi Alex, Welcome back to Clutter. To complete your login, please use the following 6-digit code: 234567 Just enter this into the box on the Clutter login page, and you'll be all set!", "234567"),
        ("Sign-In Verification", "To complete your login, please use the following 6-digit code:\n345678", "345678"),
        ("Login", "Please use the following six-digit code: 456789", "456789"),
        ("登录码", "您的登录码是 ２３４５６７，请勿泄露。", "234567"),
        ("安全碼", "安全碼：345678", "345678"),
        ("动态口令", "动态口令为：456789", "456789"),
        ("Your access code", "Enter your access code: 234 567", "234567"),
        ("Verification", "Your verification code: 2345 6789", "23456789"),
        ("Verification", "Your verification code: ABCDEF", "ABCDEF"),
        ("Re: Verification", "Your verification code: 345678\nOn Monday, someone wrote:\nYour verification code: 123456", "345678"),
        ("One-time passcode", "Your one-time passcode is 456789", "456789"),
        ("【FluentLoop】注册验证码", "你的验证码是： 654321\n验证码 5 分钟内有效，请勿泄露。", "654321"),
        ("[M-Team - TP] 驗證碼 234567", "驗證碼: 234567, 20分鐘內有效 时间: 2026-09-07 23:54:04", "234567"),
        ("Vultr.com - Session Verification", "Here is the security code needed to log into your Vultr account:\n\na2b3c4d5\n\nIf this was not you, reset your password.", "a2b3c4d5"),
        ("Complete code challenge", "We've issued a one-time code challenge as an additional security check. Please enter the code below in your open browser window to complete the challenge and continue authentication.\n\n345678\nThis code expires in 10 minutes.", "345678"),
        ("✨ 456789 is your sign-in code for Eden", "Type the code, or tap the button to sign in", "456789"),
        ("GitHub launch code", "Your verification code is: AB3D-7K9P", "AB3D-7K9P"),
        ("GitHub verification code", "ABCD-EFGH", "ABCD-EFGH"),
        ("Security code", "Your security code is 0123", "0123"),
        ("Authentication", "Your one-time password: 12345678", "12345678")
    ]) func positives(_ sample: (String, String, String)) {
        #expect(VerificationCode.extract(subject: sample.0, body: sample.1)?.code == sample.2)
    }
    @Test(arguments: [
        ("Your meeting is set!", "Join Zoom. Meeting ID: 461 467 2026. Passcode: 123456"),
        ("Re: Complete with DocuSign: contract.pdf", "On Oct 10, 2026 wrote: Your security code is 123456"),
        ("Cloudflare event", "Save $100. Use code SUMMER2026 at checkout"),
        ("Verify your email", "Click https://example.com/verify?code=123456 to verify your email"),
        ("Security update", "Do not share your verification code. Call support at 800-555-1234. Copyright 2026."),
        ("Your order 123456", "Receipt $1234.56"),
        ("Security code", "Verification code 123456 or security code 234567"),
        ("GitHub sign-in", "Your GitHub account was successfully signed in to. IP 192.168.1.23")
    ]) func negatives(_ sample: (String, String)) {
        #expect(VerificationCode.extract(subject: sample.0, body: sample.1) == nil)
    }
    @Test func alertGateRejectsHistorySentAndDuplicatesButAllowsAutoRead() {
        let now = Date()
        var gate = VerificationAlertGate(started: now.addingTimeInterval(-60))
        var message = MailMessage(id: "m", account: "a", threadId: "t", date: now, labels: ["UNREAD", "INBOX"])
        let accepted1 = gate.accept(message, now: now)
        #expect(accepted1)
        let accepted2 = gate.accept(message, now: now)
        #expect(!accepted2)
        message.id = "old"; message.date = now.addingTimeInterval(-120)
        let accepted3 = gate.accept(message, now: now)
        #expect(!accepted3)
        message.id = "sent"; message.date = now; message.labels.insert("SENT")
        let accepted4 = gate.accept(message, now: now)
        #expect(!accepted4)
        message.id = "read"; message.labels = ["INBOX"]
        let accepted5 = gate.accept(message, now: now)
        #expect(accepted5)
    }
}
