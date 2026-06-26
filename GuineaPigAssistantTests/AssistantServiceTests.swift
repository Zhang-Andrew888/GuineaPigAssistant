import XCTest
@testable import GuineaPigAssistant

// MARK: - Mock calendar service

@MainActor
private final class MockCalendarService: CalendarServiceProtocol {
    var isAuthorized = true
    var selectedCalendarIds: [String] = ["primary"]
    var calendarColors: [String: String] = ["primary": "#4285F4"]

    var stubbedEvents: [CalendarEvent] = []

    func authorize() async throws {}
    func signOut() {}
    func fetchCalendarList() async throws -> [CalendarInfo] { [] }
    func fetchUpcoming(days: Int) async throws -> [CalendarEvent] { stubbedEvents }
    func fetchEvents(on date: Date) async throws -> [CalendarEvent] { stubbedEvents }
    func createEvent(_ event: CalendarEvent, in calendarId: String) async throws -> CalendarEvent { event }
    func updateEvent(_ event: CalendarEvent) async throws -> CalendarEvent { event }
    func deleteEvent(id: String, calendarId: String) async throws {}
    func findEvents(titled title: String, near date: Date?) async throws -> [CalendarEvent] { [] }
}

// MARK: - Mock provider that returns calendar-read intent

private struct MockCalendarReadProvider: ModelProvider {
    let name = "MockCalRead"

    func complete(messages: [ChatMessage]) async throws -> String {
        // First call: classify intent; second call: generate summary
        let last = messages.last?.content ?? ""
        if last.contains("Their calendar events:") {
            return "You have 1 event today."
        }
        return #"{"intent":"cal_upcoming","days":1}"#
    }
}

// MARK: - Tests

@MainActor
final class AssistantServiceTests: XCTestCase {

    // Cycle 3: pendingEventList is populated when calendar read returns events
    func testPendingEventListPopulatedWhenEventsExist() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarReadProvider())

        let event = CalendarEvent(
            id: "e1", title: "Team Standup",
            start: Date(), end: Date().addingTimeInterval(1800),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEvents = [event]

        await service.send("what's on my calendar today?")

        XCTAssertNotNil(service.pendingEventList)
        XCTAssertEqual(service.pendingEventList?.count, 1)
        XCTAssertEqual(service.pendingEventList?.first?.id, "e1")
    }

    // Cycle 4: pendingEventList stays nil when no events are returned
    func testPendingEventListNilWhenNoEvents() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarReadProvider())

        calendar.stubbedEvents = []

        await service.send("what's on my calendar today?")

        XCTAssertNil(service.pendingEventList)
    }

    // Cycle 5: sending a new message clears pendingEventList
    func testPendingEventListClearedOnNewSend() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarReadProvider())

        let event = CalendarEvent(
            id: "e2", title: "Lunch",
            start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEvents = [event]

        await service.send("what's on my calendar today?")
        XCTAssertNotNil(service.pendingEventList)

        calendar.stubbedEvents = []
        await service.send("hello")

        XCTAssertNil(service.pendingEventList)
    }
}
