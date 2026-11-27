import Foundation
import Testing
@testable import AverageHumanCore
struct MeetingInvitationTests {
    func parse(_ body: String) -> MeetingInvitation? {
        MeetingInvitation.parse(Data(("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\n" + body + "\r\nEND:VEVENT\r\nEND:VCALENDAR").utf8))
    }
    @Test func zonedMeetingAndPeople() throws {
        let event = try #require(parse("""
        DTSTART;TZID=America/Chicago:20261102T104500
        DTEND;TZID=America/Chicago:20261102T113000
        SUMMARY:Project review
        ORGANIZER;CN="Chuck: Robinson":mailto:chuck@example.com
        ATTENDEE;CN=Derek;PARTSTAT=ACCEPTED:mailto:derek@example.com
        LOCATION:https://meet.google.com/abc-defg-hij
        DESCRIPTION:First line\\nSecond\\, line
        """))
        #expect(event.start == ISO8601DateFormatter().date(from: "2026-11-02T16:45:00Z"))
        #expect(event.end?.timeIntervalSince(event.start!) == 2700)
        #expect(event.organizer?.name == "Chuck: Robinson")
        #expect(event.attendees.first?.response == "ACCEPTED")
        #expect(event.joinURL?.host == "meet.google.com")
        #expect(event.details == "First line\nSecond, line")
    }
    @Test func durationAndInvalidRange() throws {
        let event = try #require(parse("DTSTART:20261102T164500Z\nDURATION:PT45M"))
        #expect(event.end?.timeIntervalSince(event.start!) == 2700)
        #expect(parse("DTSTART:20261102T164500Z\nDTEND:20261101T164500Z") == nil)
    }
    @Test func unsupportedZoneIsNotGuessed() throws {
        let event = try #require(parse("DTSTART;TZID=Unknown/Zone:20261102T104500"))
        #expect(event.start == nil)
        #expect(event.timeZone == "Unknown/Zone")
    }
    @Test func allDayCancellationAndAlarmIsolation() throws {
        let event = try #require(parse("""
        DTSTART;VALUE=DATE:20261102
        DTEND;VALUE=DATE:20261104
        STATUS:CANCELLED
        SUMMARY:Real title
        BEGIN:VALARM
        SUMMARY:Alarm title
        END:VALARM
        """))
        #expect(event.allDay && event.cancelled)
        #expect(event.title == "Real title")
    }
    @Test func foldedLinksAndHostValidation() throws {
        #expect(parse("DTSTART:20261102T164500Z\r\nDESCRIPTION:https://zoom.us/\r\n j/123")?.joinURL?.absoluteString == "https://zoom.us/j/123")
        #expect(parse("DTSTART:20261102T164500Z\nLOCATION:https://zoom.us.evil.example/j/123")?.joinURL == nil)
        #expect(parse("DTSTART:20261102T164500Z\nLOCATION:javascript:alert(1)")?.joinURL == nil)
        #expect(parse("SUMMARY:Not a dated invitation") == nil)
        #expect(MeetingInvitation.parse(Data("BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART:20261102T164500Z\nEND:VEVENT\nBEGIN:VEVENT\nDTSTART:20261103T164500Z\nEND:VEVENT\nEND:VCALENDAR".utf8)) == nil)
    }
}
