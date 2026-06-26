import XCTest
@testable import GuineaPigAssistant

// MARK: - Mock calendar service

@MainActor
private final class MockCalendarService: CalendarServiceProtocol {
    var isAuthorized = true
    var selectedCalendarIds: [String] = ["primary"]
    var calendarColors: [String: String] = ["primary": "#4285F4"]

    var stubbedEvents: [CalendarEvent] = []
    var stubbedConflicts: [CalendarEvent] = []

    func authorize() async throws {}
    func signOut() {}
    func fetchCalendarList() async throws -> [CalendarInfo] { [] }
    func fetchUpcoming(days: Int) async throws -> [CalendarEvent] { stubbedEvents }
    func fetchEvents(on date: Date) async throws -> [CalendarEvent] { stubbedEvents }
    func createEvent(_ event: CalendarEvent, in calendarId: String) async throws -> CalendarEvent { event }
    func updateEvent(_ event: CalendarEvent) async throws -> CalendarEvent { event }
    func deleteEvent(id: String, calendarId: String) async throws {}
    func findEvents(titled title: String, near date: Date?) async throws -> [CalendarEvent] { [] }
    func fetchConflicts(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        stubbedConflicts.filter { !$0.isAllDay }
    }
}

// MARK: - Mock tasks service

@MainActor
private final class MockTasksService: TasksServiceProtocol {
    let isAvailable: Bool
    var createTaskCallCount = 0
    var lastTaskTitle: String?

    init(isAvailable: Bool) {
        self.isAvailable = isAvailable
    }

    func createTask(title: String, dueDate: Date, notes: String?) async throws {
        createTaskCallCount += 1
        lastTaskTitle = title
    }
}

// MARK: - Mock provider: calendar-read intent

private struct MockCalendarReadProvider: ModelProvider {
    let name = "MockCalRead"

    func complete(messages: [ChatMessage]) async throws -> String {
        let last = messages.last?.content ?? ""
        if last.contains("Their calendar events:") {
            return "You have 1 event today."
        }
        return #"{"intent":"cal_upcoming","days":1}"#
    }
}

// MARK: - Mock provider: calendar-create intent

private struct MockCalendarCreateProvider: ModelProvider {
    let name = "MockCalCreate"

    func complete(messages: [ChatMessage]) async throws -> String {
        #"{"intent":"cal_create","title":"Dentist","date":"2026-07-10","time":"14:00","duration_minutes":60}"#
    }
}

// MARK: - Tests

@MainActor
final class AssistantServiceTests: XCTestCase {

    // MARK: - Calendar read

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

    func testPendingEventListNilWhenNoEvents() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarReadProvider())
        calendar.stubbedEvents = []

        await service.send("what's on my calendar today?")

        XCTAssertNil(service.pendingEventList)
    }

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

    // MARK: - Conflict detection

    // Cycle 1 (tracer): no conflict → pendingConfirmation is .create
    func testCreateWithNoConflictSetsPendingCreate() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarCreateProvider())
        calendar.stubbedConflicts = []

        await service.send("add dentist at 2pm on July 10")

        if case .create = service.pendingConfirmation {
            // pass
        } else {
            XCTFail("Expected .create, got \(String(describing: service.pendingConfirmation))")
        }
    }

    // Cycle 2: conflict exists → pendingConfirmation is .createWithConflict
    func testCreateWithConflictSetsPendingCreateWithConflict() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarCreateProvider())

        let conflict = CalendarEvent(
            id: "c1", title: "Team Meeting",
            start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedConflicts = [conflict]

        await service.send("add dentist at 2pm on July 10")

        if case .createWithConflict(_, let conflicts) = service.pendingConfirmation {
            XCTAssertEqual(conflicts.count, 1)
            XCTAssertEqual(conflicts.first?.id, "c1")
        } else {
            XCTFail("Expected .createWithConflict, got \(String(describing: service.pendingConfirmation))")
        }
    }

    // Cycle 3: all-day events at the same time do not count as conflicts
    func testAllDayEventsDoNotTriggerConflict() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)
        service.setProvider(MockCalendarCreateProvider())

        let allDayEvent = CalendarEvent(
            id: "allday1", title: "Spring Break",
            start: Date(), end: Date().addingTimeInterval(86400),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedConflicts = [allDayEvent]

        await service.send("add dentist at 2pm on July 10")

        if case .create = service.pendingConfirmation {
            // pass - all-day event was filtered, no block
        } else {
            XCTFail("Expected .create (all-day should not block), got \(String(describing: service.pendingConfirmation))")
        }
    }

    // MARK: - Google Tasks integration

    // Cycle 1: nil tasksService - calendar events created, "Connect Google Tasks" hint shown
    func testConfirmBulkCreateWorksWithNilTasksService() async {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar, tasksService: nil)

        let assignment = CalendarEvent(
            id: "a1", title: "HW 1",
            start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil, eventType: "assignment"
        )

        await service.confirmBulkCreate([assignment])

        let lastMsg = service.messages.last?.content ?? ""
        XCTAssertTrue(lastMsg.contains("Added 1 event"), "Expected calendar count, got: \(lastMsg)")
        XCTAssertTrue(lastMsg.contains("Connect Google Tasks"), "Expected tasks prompt, got: \(lastMsg)")
    }

    // Cycle 2: tasksService.isAvailable == false - same Connect Google Tasks hint
    func testConfirmBulkCreateWorksWithUnavailableTasksService() async {
        let calendar = MockCalendarService()
        let mockTasks = MockTasksService(isAvailable: false)
        let service = AssistantService(calendarService: calendar, tasksService: mockTasks)

        let assignment = CalendarEvent(
            id: "a2", title: "HW 2",
            start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil, eventType: "assignment"
        )

        await service.confirmBulkCreate([assignment])

        let lastMsg = service.messages.last?.content ?? ""
        XCTAssertTrue(lastMsg.contains("Added 1 event"), "Expected calendar count, got: \(lastMsg)")
        XCTAssertTrue(lastMsg.contains("Connect Google Tasks"), "Expected tasks prompt, got: \(lastMsg)")
        XCTAssertEqual(mockTasks.createTaskCallCount, 0, "createTask should not be called when unavailable")
    }

    // Cycle 3: only assignment events get tasks, exam events do not
    func testConfirmBulkCreateOnlyCreatesTasksForAssignments() async {
        let calendar = MockCalendarService()
        let mockTasks = MockTasksService(isAvailable: true)
        let service = AssistantService(calendarService: calendar, tasksService: mockTasks)

        let assignment = CalendarEvent(
            id: "a3", title: "Essay",
            start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil, eventType: "assignment"
        )
        let exam = CalendarEvent(
            id: "e1", title: "Midterm",
            start: Date(), end: Date().addingTimeInterval(7200),
            isAllDay: false,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil, eventType: "exam"
        )

        await service.confirmBulkCreate([assignment, exam])

        XCTAssertEqual(mockTasks.createTaskCallCount, 1, "Only assignment should create a task")
        XCTAssertEqual(mockTasks.lastTaskTitle, "Essay")
    }

    // Cycle 4: summary message shows both calendar and tasks count when tasks available
    func testConfirmBulkCreateSummaryIncludesTaskCount() async {
        let calendar = MockCalendarService()
        let mockTasks = MockTasksService(isAvailable: true)
        let service = AssistantService(calendarService: calendar, tasksService: mockTasks)

        let events: [CalendarEvent] = [
            CalendarEvent(id: "a1", title: "HW 1", start: Date(), end: Date().addingTimeInterval(3600),
                          isAllDay: false, calendarId: "primary", calendarName: "My Calendar",
                          location: nil, notes: nil, eventType: "assignment"),
            CalendarEvent(id: "a2", title: "HW 2", start: Date(), end: Date().addingTimeInterval(3600),
                          isAllDay: false, calendarId: "primary", calendarName: "My Calendar",
                          location: nil, notes: nil, eventType: "assignment"),
            CalendarEvent(id: "a3", title: "HW 3", start: Date(), end: Date().addingTimeInterval(3600),
                          isAllDay: false, calendarId: "primary", calendarName: "My Calendar",
                          location: nil, notes: nil, eventType: "assignment"),
            CalendarEvent(id: "e1", title: "Final Exam", start: Date(), end: Date().addingTimeInterval(7200),
                          isAllDay: false, calendarId: "primary", calendarName: "My Calendar",
                          location: nil, notes: nil, eventType: "exam"),
        ]

        await service.confirmBulkCreate(events)

        let lastMsg = service.messages.last?.content ?? ""
        XCTAssertTrue(lastMsg.contains("Added 4 events to Calendar"), "Expected calendar count, got: \(lastMsg)")
        XCTAssertTrue(lastMsg.contains("3 tasks to Google Tasks"), "Expected task count, got: \(lastMsg)")
    }
}
