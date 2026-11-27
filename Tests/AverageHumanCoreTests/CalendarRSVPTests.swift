import Foundation
import Testing
@testable import AverageHumanCore
struct CalendarRSVPTests {
    private func invitation(recurring: Bool = false) -> MeetingInvitation {
        MeetingInvitation.parse(Data(("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:invite@example.com\nDTSTART:20261102T164500Z\n" + (recurring ? "RRULE:FREQ=WEEKLY\n" : "") + "END:VEVENT\nEND:VCALENDAR").utf8))!
    }
    @Test func updatesOnlySelfAndNotifiesOrganizer() async throws {
        let transport = StubTransport([
            .init(200, #"{"items":[{"id":"event1","iCalUID":"invite@example.com","attendees":[{"email":"host@example.com","responseStatus":"accepted"},{"email":"me@example.com","self":true,"responseStatus":"needsAction"}]}]}"#),
            .init(200, #"{"id":"event1","attendees":[{"email":"me@example.com","self":true,"responseStatus":"tentative"}]}"#)
        ])
        let client = GoogleCalendar(account: "me@example.com", transport: transport, tokens: StaticTokens())
        try await client.respond(to: invitation(), response: .tentative)
        #expect(transport.recorded.count == 2)
        let request = transport.recorded[1]
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString.contains("sendUpdates=all") == true)
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(body["attendeesOmitted"] as? Bool == true)
        let attendees = try #require(body["attendees"] as? [[String: String]])
        #expect(attendees == [["email":"me@example.com", "responseStatus":"tentative"]])
    }
    @Test func noMatchOrRecurringNeverWrites() async throws {
        for recurring in [false, true] {
            let transport = StubTransport([.init(200, #"{"items":[]}"#)])
            let client = GoogleCalendar(account: "me@example.com", transport: transport, tokens: StaticTokens())
            await #expect(throws: (any Error).self) { try await client.respond(to: invitation(recurring: recurring), response: .accepted) }
            #expect(transport.recorded.allSatisfy { $0.httpMethod == "GET" })
        }
    }
    @Test func failedWriteDoesNotReportSuccess() async throws {
        let transport = StubTransport([
            .init(200, #"{"items":[{"id":"e","iCalUID":"invite@example.com","attendees":[{"email":"me@example.com","self":true}]}]}"#),
            .init(403, #"{"error":{"message":"Insufficient scope","code":403}}"#)
        ])
        let client = GoogleCalendar(account: "me@example.com", transport: transport, tokens: StaticTokens())
        await #expect(throws: (any Error).self) { try await client.respond(to: invitation(), response: .declined) }
    }
}
