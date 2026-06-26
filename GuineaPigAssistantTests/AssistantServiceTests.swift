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
    // Events returned by fetchEvents(on:) for duplicate detection.
    // If nil, returns stubbedEvents instead.
    var stubbedEventsOnDate: [CalendarEvent]? = nil
    private(set) var fetchEventsDatesQueried: [Date] = []

    func authorize() async throws {}
    func signOut() {}
    func fetchCalendarList() async throws -> [CalendarInfo] { [] }
    func fetchUpcoming(days: Int) async throws -> [CalendarEvent] { stubbedEvents }
    func fetchEvents(on date: Date) async throws -> [CalendarEvent] {
        fetchEventsDatesQueried.append(date)
        return stubbedEventsOnDate ?? stubbedEvents
    }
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

// MARK: - Mock provider: PDF processing with course name found

private struct MockPDFWithCourseProvider: ModelProvider {
    let name = "MockPDFWithCourse"
    let courseName: String
    let eventsJSON: String

    func complete(messages: [ChatMessage]) async throws -> String {
        let last = messages.last?.content ?? ""
        if last.contains("extract the course code and name") {
            return courseName
        }
        // Event extraction call
        return eventsJSON
    }
}

// MARK: - Mock provider: PDF processing with no course name

private struct MockPDFNoCourseProvider: ModelProvider {
    let name = "MockPDFNoCourse"
    let eventsJSON: String

    func complete(messages: [ChatMessage]) async throws -> String {
        let last = messages.last?.content ?? ""
        if last.contains("extract the course code and name") {
            return "none"
        }
        return eventsJSON
    }
}

// MARK: - Mock provider: PDF with course name AND duplicate detection

/// Responds to three types of prompts:
/// 1. Course name extraction -> returns `courseName`
/// 2. Event extraction -> returns `eventsJSON`
/// 3. Duplicate check (contains "Proposed events:") -> returns `duplicateCheckResponse`
private struct MockPDFWithDuplicateCheckProvider: ModelProvider {
    let name = "MockPDFDupCheck"
    let courseName: String
    let eventsJSON: String
    let duplicateCheckResponse: String

    func complete(messages: [ChatMessage]) async throws -> String {
        let last = messages.last?.content ?? ""
        if last.contains("extract the course code and name") {
            return courseName
        }
        if last.contains("Proposed events:") {
            return duplicateCheckResponse
        }
        return eventsJSON
    }
}

// MARK: - Mock provider: counts duplicate check calls

private final class CountingDuplicateCheckProvider: ModelProvider {
    let name = "CountingDupCheck"
    let eventsJSON: String
    let onDuplicateCheck: () -> Void

    init(eventsJSON: String, onDuplicateCheck: @escaping () -> Void) {
        self.eventsJSON = eventsJSON
        self.onDuplicateCheck = onDuplicateCheck
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        let last = messages.last?.content ?? ""
        if last.contains("extract the course code and name") {
            return "CS 1110 - Introduction to Computing"
        }
        if last.contains("Proposed events:") {
            onDuplicateCheck()
            return "[false, false]"
        }
        return eventsJSON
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

    // MARK: - Course name prefixing (Issue 05)

    // Cycle 3 (tracer): event titles are prefixed with course name when found
    func testHandleSyllabusTextPrefixesTitlesWithCourseName() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """
        service.setProvider(MockPDFWithCourseProvider(
            courseName: "CS 1110 - Introduction to Computing",
            eventsJSON: eventsJSON
        ))

        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events[0].title, "CS 1110 - Introduction to Computing - HW 1")
        } else {
            XCTFail("Expected .bulkCreate, got \(String(describing: service.pendingConfirmation))")
        }
    }

    // Cycle 4: asks for course name in chat when not found
    func testHandleSyllabusTextAsksForCourseNameWhenNotFound() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """
        service.setProvider(MockPDFNoCourseProvider(eventsJSON: eventsJSON))

        try await service.processSyllabusText("syllabus text", fileName: "unknown.pdf")

        XCTAssertNil(service.pendingConfirmation, "Should not show bulk confirmation yet")
        XCTAssertNotNil(service.pendingCourseNameRequest, "Should have pending course name request")
        XCTAssertTrue(
            service.messages.last?.content.contains("What course is this syllabus for?") == true,
            "Last message should ask for course name, got: \(service.messages.last?.content ?? "nil")"
        )
    }

    // Cycle 5: user's reply to course name question prefixes events and shows bulk create
    func testSendAfterCourseNameAskPrefixesEventsAndShowsBulkCreate() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """
        service.setProvider(MockPDFNoCourseProvider(eventsJSON: eventsJSON))

        // First: process syllabus text - triggers course name question
        try await service.processSyllabusText("syllabus text", fileName: "unknown.pdf")
        XCTAssertNotNil(service.pendingCourseNameRequest)

        // Then: user replies with course name
        await service.send("MATH 101 - Calculus")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertEqual(events.count, 1)
            XCTAssertEqual(events[0].title, "MATH 101 - Calculus - HW 1")
        } else {
            XCTFail("Expected .bulkCreate after course name reply, got \(String(describing: service.pendingConfirmation))")
        }
        XCTAssertNil(service.pendingCourseNameRequest, "pendingCourseNameRequest should be cleared")
    }

    // MARK: - Semantic duplicate detection (Issue 05)

    // Cycle 6 (tracer): event flagged when AI says it's a duplicate
    func testDuplicateSuspectFlaggedWhenAISaysDuplicate() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        // There's an existing event on the same date as the proposed event.
        let existingEvent = CalendarEvent(
            id: "existing1", title: "CS 1110 - HW 1",
            start: makeDate(year: 2026, month: 9, day: 15),
            end: makeDate(year: 2026, month: 9, day: 16),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEventsOnDate = [existingEvent]

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """

        service.setProvider(MockPDFWithDuplicateCheckProvider(
            courseName: "CS 1110 - Introduction to Computing",
            eventsJSON: eventsJSON,
            duplicateCheckResponse: "[true]"
        ))

        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertEqual(events.count, 1)
            XCTAssertTrue(events[0].isDuplicateSuspect, "Event should be flagged as duplicate suspect")
        } else {
            XCTFail("Expected .bulkCreate, got \(String(describing: service.pendingConfirmation))")
        }
    }

    // Cycle 7: event NOT flagged when AI says it's not a duplicate
    func testDuplicateSuspectNotFlaggedWhenAISaysNoDuplicate() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        let existingEvent = CalendarEvent(
            id: "existing2", title: "Unrelated Lecture",
            start: makeDate(year: 2026, month: 9, day: 15),
            end: makeDate(year: 2026, month: 9, day: 16),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEventsOnDate = [existingEvent]

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """

        service.setProvider(MockPDFWithDuplicateCheckProvider(
            courseName: "CS 1110 - Introduction to Computing",
            eventsJSON: eventsJSON,
            duplicateCheckResponse: "[false]"
        ))

        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertFalse(events[0].isDuplicateSuspect, "Unrelated event should not be flagged")
        } else {
            XCTFail("Expected .bulkCreate")
        }
    }

    // Cycle 8: one AI call per unique date (not per event)
    func testDuplicateCheckMakesOneCallPerDate() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        let existingEvent = CalendarEvent(
            id: "existing3", title: "Some Event",
            start: makeDate(year: 2026, month: 9, day: 15),
            end: makeDate(year: 2026, month: 9, day: 16),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEventsOnDate = [existingEvent]

        // Two proposed events on the SAME date.
        let eventsJSON = """
        [
          {"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null},
          {"title":"HW 2","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}
        ]
        """

        var duplicateCheckCallCount = 0
        let countingProvider = CountingDuplicateCheckProvider(
            eventsJSON: eventsJSON,
            onDuplicateCheck: { duplicateCheckCallCount += 1 }
        )
        service.setProvider(countingProvider)

        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")

        XCTAssertEqual(duplicateCheckCallCount, 1, "Should make exactly one AI call for the one unique date")
    }

    // Cycle 9: events on dates with no existing calendar events are not checked
    func testEventsOnEmptyDatesAreNotChecked() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        // No existing events on any date.
        calendar.stubbedEventsOnDate = []

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """

        service.setProvider(MockPDFWithDuplicateCheckProvider(
            courseName: "CS 1110 - Introduction to Computing",
            eventsJSON: eventsJSON,
            duplicateCheckResponse: "[true]"  // Would flag if called - but shouldn't be called
        ))

        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertFalse(events[0].isDuplicateSuspect, "No existing events - should not be flagged")
        } else {
            XCTFail("Expected .bulkCreate")
        }
    }

    // MARK: - Helpers

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: year, month: month, day: day))!
    }

    // Cycle 10: duplicate detection also runs on the course-name-reply path
    func testDuplicateDetectionRunsOnCourseNameReplyPath() async throws {
        let calendar = MockCalendarService()
        let service = AssistantService(calendarService: calendar)

        // Existing event on same date
        let existingEvent = CalendarEvent(
            id: "existing4", title: "CS 1110 - HW 1",
            start: makeDate(year: 2026, month: 9, day: 15),
            end: makeDate(year: 2026, month: 9, day: 16),
            isAllDay: true,
            calendarId: "primary", calendarName: "My Calendar",
            location: nil, notes: nil
        )
        calendar.stubbedEventsOnDate = [existingEvent]

        let eventsJSON = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """

        // Provider replies "none" to course name, returns events for extraction,
        // and "[true]" for duplicate check.
        let provider = MockPDFWithDuplicateCheckProvider(
            courseName: "none",
            eventsJSON: eventsJSON,
            duplicateCheckResponse: "[true]"
        )
        service.setProvider(provider)

        // Triggers course name question
        try await service.processSyllabusText("syllabus text", fileName: "cs1110.pdf")
        XCTAssertNotNil(service.pendingCourseNameRequest)

        // User replies with course name
        await service.send("CS 1110 - Introduction to Computing")

        if case .bulkCreate(let events) = service.pendingConfirmation {
            XCTAssertEqual(events.count, 1)
            XCTAssertTrue(events[0].isDuplicateSuspect, "Should be flagged as duplicate even in reply path")
        } else {
            XCTFail("Expected .bulkCreate, got \(String(describing: service.pendingConfirmation))")
        }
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
