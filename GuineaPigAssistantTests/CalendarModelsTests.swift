import XCTest
@testable import GuineaPigAssistant

final class CalendarModelsTests: XCTestCase {

    // MARK: - CalendarEvent decoding from Google API JSON

    func testDecodeTimedEvent() throws {
        let json = """
        {
            "id": "abc123",
            "summary": "Team Standup",
            "description": "Daily sync",
            "location": "Zoom",
            "start": { "dateTime": "2026-06-30T14:00:00-07:00" },
            "end":   { "dateTime": "2026-06-30T14:30:00-07:00" }
        }
        """.data(using: .utf8)!

        let googleEvent = try JSONDecoder().decode(GoogleAPIEvent.self, from: json)
        let event = try CalendarEvent(from: googleEvent, calendarId: "primary", calendarName: "My Calendar")

        XCTAssertEqual(event.id, "abc123")
        XCTAssertEqual(event.title, "Team Standup")
        XCTAssertEqual(event.notes, "Daily sync")
        XCTAssertEqual(event.location, "Zoom")
        XCTAssertEqual(event.calendarId, "primary")
        XCTAssertEqual(event.calendarName, "My Calendar")
        XCTAssertFalse(event.isAllDay)

        let cal = Calendar.current
        XCTAssertEqual(cal.component(.hour, from: event.start), 14)
        XCTAssertEqual(cal.component(.minute, from: event.start), 0)
        XCTAssertEqual(cal.component(.hour, from: event.end), 14)
        XCTAssertEqual(cal.component(.minute, from: event.end), 30)
    }

    func testDecodeAllDayEvent() throws {
        let json = """
        {
            "id": "allday1",
            "summary": "Spring Break",
            "start": { "date": "2026-03-16" },
            "end":   { "date": "2026-03-23" }
        }
        """.data(using: .utf8)!

        let googleEvent = try JSONDecoder().decode(GoogleAPIEvent.self, from: json)
        let event = try CalendarEvent(from: googleEvent, calendarId: "school", calendarName: "School")

        XCTAssertEqual(event.title, "Spring Break")
        XCTAssertTrue(event.isAllDay)
        XCTAssertNil(event.notes)
        XCTAssertNil(event.location)

        let cal = Calendar.current
        XCTAssertEqual(cal.component(.month, from: event.start), 3)
        XCTAssertEqual(cal.component(.day, from: event.start), 16)
    }

    func testEventFallsBackToNoTitleWhenSummaryMissing() throws {
        let json = """
        {
            "id": "notitle",
            "start": { "dateTime": "2026-07-01T09:00:00Z" },
            "end":   { "dateTime": "2026-07-01T10:00:00Z" }
        }
        """.data(using: .utf8)!

        let googleEvent = try JSONDecoder().decode(GoogleAPIEvent.self, from: json)
        let event = try CalendarEvent(from: googleEvent, calendarId: "primary", calendarName: "My Calendar")
        XCTAssertEqual(event.title, "(No title)")
    }

    // MARK: - googleAPIBody round-trip

    func testTimedEventAPIBody() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let start = cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 10, minute: 0))!
        let end   = cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 11, minute: 0))!

        let event = CalendarEvent(
            id: "new",
            title: "Dentist",
            start: start,
            end: end,
            isAllDay: false,
            calendarId: "primary",
            calendarName: "My Calendar",
            location: "123 Main St",
            notes: nil
        )

        let data = try event.googleAPIBody()
        let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        XCTAssertEqual(body["summary"] as? String, "Dentist")
        XCTAssertEqual(body["location"] as? String, "123 Main St")
        XCTAssertNotNil(body["start"])
        XCTAssertNotNil(body["end"])
    }

    func testAllDayEventAPIBody() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let start = cal.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let end   = cal.date(from: DateComponents(year: 2026, month: 8, day: 2))!

        let event = CalendarEvent(
            id: "holiday",
            title: "Summer Holiday",
            start: start,
            end: end,
            isAllDay: true,
            calendarId: "personal",
            calendarName: "Personal",
            location: nil,
            notes: nil
        )

        let data = try event.googleAPIBody()
        let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let startObj = body["start"] as! [String: String]

        XCTAssertNotNil(startObj["date"])
        XCTAssertNil(startObj["dateTime"])
    }

    // MARK: - formattedTime

    func testFormattedTimeAllDay() {
        let event = CalendarEvent(
            id: "x", title: "Holiday",
            start: makeDate(year: 2026, month: 7, day: 4),
            end: makeDate(year: 2026, month: 7, day: 5),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        XCTAssertEqual(event.formattedTime, "All day")
    }

    func testFormattedTimeTimedEvent() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = cal.date(from: DateComponents(year: 2026, month: 7, day: 1, hour: 9, minute: 0))!
        let end   = cal.date(from: DateComponents(year: 2026, month: 7, day: 1, hour: 10, minute: 30))!
        let event = CalendarEvent(
            id: "y", title: "Meeting",
            start: start, end: end,
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        // formattedTime must include both start and end separated by " - "
        let parts = event.formattedTime.components(separatedBy: " - ")
        XCTAssertEqual(parts.count, 2, "Expected 'start - end' format, got: \(event.formattedTime)")
        XCTAssertFalse(parts[0].isEmpty)
        XCTAssertFalse(parts[1].isEmpty)
    }

    // MARK: - CalendarInfo

    func testCalendarInfoFromEntry() {
        let entry = GoogleCalendarListEntry(id: "work@gmail.com", summary: "Work", backgroundColor: "#4285F4")
        let info = CalendarInfo(from: entry, isSelected: true)

        XCTAssertEqual(info.id, "work@gmail.com")
        XCTAssertEqual(info.summary, "Work")
        XCTAssertEqual(info.backgroundColor, "#4285F4")
        XCTAssertTrue(info.isSelected)
    }

    // MARK: - isDuplicateSuspect (Issue 05)

    func testIsDuplicateSuspectDefaultsFalse() {
        let event = CalendarEvent(
            id: "x", title: "Test",
            start: makeDate(year: 2026, month: 9, day: 1),
            end: makeDate(year: 2026, month: 9, day: 2),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        XCTAssertFalse(event.isDuplicateSuspect)
    }

    func testIsDuplicateSuspectCanBeSetTrue() {
        var event = CalendarEvent(
            id: "y", title: "Duplicate",
            start: makeDate(year: 2026, month: 9, day: 5),
            end: makeDate(year: 2026, month: 9, day: 6),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        event.isDuplicateSuspect = true
        XCTAssertTrue(event.isDuplicateSuspect)
    }

    // MARK: - Helpers

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
