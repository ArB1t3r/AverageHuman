import Foundation
import Testing
@testable import AverageHumanCore

@Suite("Prepared email cache")
struct PreparedEmailCacheTests {
    func message(_ id: String = "one", html: String = "<p>Hello</p>") -> MailMessage {
        MailMessage(id: id, account: "me@example.com", threadId: "thread", fromName: "Sender",
                    fromEmail: "sender@example.com", to: "me@example.com", subject: "Test",
                    snippet: "Hello", bodyHTML: html, bodyText: "Hello", date: Date(), labels: [])
    }

    @Test func expiresAfterTwelveHoursWithoutExtendingOnHits() async {
        let cache = PreparedEmailCache()
        let start = Date(timeIntervalSince1970: 1000)
        let mail = message()
        _ = await cache.prepare(mail, allowRemoteContent: false, now: start)
        _ = await cache.prepare(mail, allowRemoteContent: false, now: start.addingTimeInterval(43199))
        #expect(await cache.buildCount == 1)
        _ = await cache.prepare(mail, allowRemoteContent: false, now: start.addingTimeInterval(43200))
        #expect(await cache.buildCount == 2)
        _ = await cache.prepare(mail, allowRemoteContent: true, now: start.addingTimeInterval(43201))
        #expect(await cache.buildCount == 3)
    }

    @Test func concurrentRequestsShareOnePreparation() async {
        let cache = PreparedEmailCache()
        let mail = message(html: String(repeating: "<p>Hello</p>", count: 1000))
        await withTaskGroup(of: String.self) { group in
            for _ in 0..<20 { group.addTask { await cache.prepare(mail, allowRemoteContent: false).html } }
            for await html in group { #expect(html.contains("<p>Hello</p>")) }
        }
        #expect(await cache.buildCount == 1)
    }

    @Test func policyAndEditedBodiesNeverReuseStaleContent() async {
        let cache = PreparedEmailCache()
        let mail = message()
        let blocked = await cache.prepare(mail, allowRemoteContent: false)
        let allowed = await cache.prepare(mail, allowRemoteContent: true)
        #expect(blocked.html.contains("img-src data: cid:"))
        #expect(allowed.html.contains("img-src * data: cid:"))
        let edited = await cache.prepare(message(html: "<p>Changed</p>"), allowRemoteContent: false)
        #expect(edited.html.contains("Changed"))
        #expect(!edited.html.contains("<p>Hello</p>"))
        #expect(await cache.buildCount == 3)
    }

    @Test func byteAndCountLimitsEvictLeastRecentlyUsed() async {
        let cache = PreparedEmailCache(byteLimit: 100_000, countLimit: 2)
        _ = await cache.prepare(message("a"), allowRemoteContent: false)
        _ = await cache.prepare(message("b"), allowRemoteContent: false)
        _ = await cache.prepare(message("a"), allowRemoteContent: false)
        _ = await cache.prepare(message("c"), allowRemoteContent: false)
        _ = await cache.prepare(message("a"), allowRemoteContent: false)
        #expect(await cache.buildCount == 3)
        _ = await cache.prepare(message("b"), allowRemoteContent: false)
        #expect(await cache.buildCount == 4)
        #expect(await cache.retainedBytes <= 100_000)
        let small = PreparedEmailCache(byteLimit: 10)
        _ = await small.prepare(message(), allowRemoteContent: false)
        #expect(await small.retainedBytes == 0)
    }
    @Test func warmedDocumentAvoidsRepeatedPreparation() async {
        let cache = PreparedEmailCache()
        let mail = message(html: "<table bgcolor='white'>" + String(repeating: "<tr><td style='color:#222'>A detailed message with a link and formatted text.</td></tr>", count: 2000) + "</table>")
        let clock = ContinuousClock()
        let coldStart = clock.now
        _ = await cache.prepare(mail, allowRemoteContent: false)
        let cold = coldStart.duration(to: clock.now)
        var times: [Duration] = []
        for _ in 0..<20 {
            let start = clock.now
            _ = await cache.prepare(mail, allowRemoteContent: false)
            times.append(start.duration(to: clock.now))
        }
        print("Prepared HTML ~160KB cold: \(cold); warm median: \(times.sorted()[10])")
        #expect(await cache.buildCount == 1)
        #expect(times.sorted()[10] < .milliseconds(10))
    }

}
