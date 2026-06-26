import XCTest
@testable import GuineaPigAssistant

private struct MockSyllabusProvider: ModelProvider {
    let name = "MockSyllabus"
    let response: String
    func complete(messages: [ChatMessage]) async throws -> String { response }
}

final class SyllabusParserTests: XCTestCase {

    // Cycle 2: exam with no time -> all-day
    func testExamNoTimeIsAllDay() async throws {
        let json = """
        [{"title":"Midterm Exam","date":"2026-10-15","event_type":"exam","time":null,"duration_minutes":null,"notes":null}]
        """
        let events = try await SyllabusParser.extractEvents(from: "syllabus text", using: MockSyllabusProvider(response: json))

        let event = try XCTUnwrap(events.first)
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.eventType, "exam")
    }

    // Cycle 4: missing event_type falls back to all-day
    func testMissingEventTypeFallsBackToAllDay() async throws {
        let json = """
        [{"title":"Office Hours","date":"2026-09-10","time":null,"duration_minutes":null,"notes":null}]
        """
        let events = try await SyllabusParser.extractEvents(from: "syllabus text", using: MockSyllabusProvider(response: json))

        let event = try XCTUnwrap(events.first)
        XCTAssertTrue(event.isAllDay)
        XCTAssertNil(event.eventType)
    }

    // Cycle 3: assignment with explicit time uses that time, not 23:59
    func testAssignmentExplicitTimeUsesGivenTime() async throws {
        let json = """
        [{"title":"HW 2","date":"2026-09-20","event_type":"assignment","time":"17:00","duration_minutes":null,"notes":null}]
        """
        let events = try await SyllabusParser.extractEvents(from: "syllabus text", using: MockSyllabusProvider(response: json))

        let event = try XCTUnwrap(events.first)
        XCTAssertFalse(event.isAllDay)
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.hour, from: event.start), 17)
        XCTAssertEqual(cal.component(.minute, from: event.start), 0)
    }

    // MARK: - extractCourseName (Issue 05)

    // Cycle 2 (tracer): returns course name when AI provides one
    func testExtractsCourseNameWhenPresent() async throws {
        let provider = MockSyllabusProvider(response: "CS 1110 - Introduction to Computing")
        let result = try await SyllabusParser.extractCourseName(
            from: "CS 1110 Introduction to Computing\nFall 2026 Syllabus",
            using: provider
        )
        XCTAssertEqual(result, "CS 1110 - Introduction to Computing")
    }

    // Cycle 3: returns nil when AI says "none"
    func testExtractsCourseNameReturnsNilWhenNotFound() async throws {
        let provider = MockSyllabusProvider(response: "none")
        let result = try await SyllabusParser.extractCourseName(
            from: "Some random document with no course info",
            using: provider
        )
        XCTAssertNil(result)
    }

    // Cycle 3b: returns nil for empty response
    func testExtractsCourseNameReturnsNilForEmptyResponse() async throws {
        let provider = MockSyllabusProvider(response: "")
        let result = try await SyllabusParser.extractCourseName(
            from: "Some document",
            using: provider
        )
        XCTAssertNil(result)
    }

    // Tracer: assignment with no time -> timed event at 23:59
    func testAssignmentNoTimeGetsMidnightDefault() async throws {
        let json = """
        [{"title":"HW 1","date":"2026-09-15","event_type":"assignment","time":null,"duration_minutes":null,"notes":null}]
        """
        let events = try await SyllabusParser.extractEvents(from: "syllabus text", using: MockSyllabusProvider(response: json))

        XCTAssertEqual(events.count, 1)
        let event = try XCTUnwrap(events.first)
        XCTAssertFalse(event.isAllDay)
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.hour, from: event.start), 23)
        XCTAssertEqual(cal.component(.minute, from: event.start), 59)
        XCTAssertEqual(event.eventType, "assignment")
    }
}

// MARK: - Recurring schedule tests (Issue 06)

final class RecurringScheduleTests: XCTestCase {

    func testExtractRecurringScheduleParsesMonWedFri() async throws {
        let json = """
        {"weekdays":[2,4,6],"start_time":{"hour":10,"minute":10},"end_time":{"hour":11,"minute":0},"semester_end":"2026-12-15","course_name":"CS 1110"}
        """
        let schedule = try await SyllabusParser.extractRecurringSchedule(
            from: "Meets MWF 10:10-11:00am",
            using: MockSyllabusProvider(response: json)
        )
        let s = try XCTUnwrap(schedule)
        XCTAssertEqual(s.weekdays.sorted(), [2, 4, 6])
        XCTAssertEqual(s.startTime.hour, 10)
        XCTAssertEqual(s.startTime.minute, 10)
        XCTAssertEqual(s.endTime.hour, 11)
        XCTAssertEqual(s.endTime.minute, 0)
        XCTAssertEqual(s.courseName, "CS 1110")
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.year, from: s.semesterEnd), 2026)
        XCTAssertEqual(cal.component(.month, from: s.semesterEnd), 12)
        XCTAssertEqual(cal.component(.day, from: s.semesterEnd), 15)
    }

    func testExtractRecurringScheduleParsesTueThu() async throws {
        let json = """
        {"weekdays":[3,5],"start_time":{"hour":14,"minute":30},"end_time":{"hour":15,"minute":45},"semester_end":"2026-04-24","course_name":"ENG 101"}
        """
        let schedule = try await SyllabusParser.extractRecurringSchedule(
            from: "Class meets TR 2:30-3:45pm",
            using: MockSyllabusProvider(response: json)
        )
        let s = try XCTUnwrap(schedule)
        XCTAssertEqual(s.weekdays.sorted(), [3, 5])
        XCTAssertEqual(s.startTime.hour, 14)
        XCTAssertEqual(s.startTime.minute, 30)
        XCTAssertEqual(s.courseName, "ENG 101")
    }

    func testExtractRecurringScheduleReturnsNilWhenNotFound() async throws {
        let schedule = try await SyllabusParser.extractRecurringSchedule(
            from: "No schedule info here",
            using: MockSyllabusProvider(response: "I could not find any meeting times.")
        )
        XCTAssertNil(schedule)
    }

    func testExtractRecurringScheduleReturnsNilWhenWeekdaysMissing() async throws {
        let json = """
        {"start_time":{"hour":10,"minute":10},"end_time":{"hour":11,"minute":0},"semester_end":"2026-12-15","course_name":"CS 1110"}
        """
        let schedule = try await SyllabusParser.extractRecurringSchedule(
            from: "Some syllabus text",
            using: MockSyllabusProvider(response: json)
        )
        XCTAssertNil(schedule)
    }

    func testGenerateEventsOnlyOnSpecifiedWeekdays() {
        let cal = Calendar(identifier: .gregorian)
        var end = DateComponents(); end.year = 2026; end.month = 9; end.day = 30
        let schedule = RecurringSchedule(
            weekdays: [2, 4, 6],
            startTime: DateComponents(hour: 10, minute: 10),
            endTime: DateComponents(hour: 11, minute: 0),
            semesterEnd: cal.date(from: end)!,
            courseName: "CS 1110"
        )
        var from = DateComponents(); from.year = 2026; from.month = 9; from.day = 1
        let events = SyllabusParser.generateEvents(from: schedule, startingFrom: cal.date(from: from)!)
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertTrue([2, 4, 6].contains(cal.component(.weekday, from: event.start)))
        }
    }

    func testGenerateEventsAreWithinDateBounds() {
        let cal = Calendar(identifier: .gregorian)
        var fromDC = DateComponents(); fromDC.year = 2026; fromDC.month = 9; fromDC.day = 7
        var endDC = DateComponents(); endDC.year = 2026; endDC.month = 9; endDC.day = 21
        let schedule = RecurringSchedule(
            weekdays: [2],
            startTime: DateComponents(hour: 9, minute: 0),
            endTime: DateComponents(hour: 10, minute: 0),
            semesterEnd: cal.date(from: endDC)!,
            courseName: "Math 101"
        )
        let events = SyllabusParser.generateEvents(from: schedule, startingFrom: cal.date(from: fromDC)!)
        XCTAssertEqual(events.count, 3)
    }

    func testGenerateEventsHaveClassSessionEventType() {
        let cal = Calendar(identifier: .gregorian)
        var fromDC = DateComponents(); fromDC.year = 2026; fromDC.month = 9; fromDC.day = 7
        var endDC = DateComponents(); endDC.year = 2026; endDC.month = 9; endDC.day = 14
        let schedule = RecurringSchedule(
            weekdays: [2, 4, 6],
            startTime: DateComponents(hour: 10, minute: 10),
            endTime: DateComponents(hour: 11, minute: 0),
            semesterEnd: cal.date(from: endDC)!,
            courseName: "CS 1110"
        )
        let events = SyllabusParser.generateEvents(from: schedule, startingFrom: cal.date(from: fromDC)!)
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertEqual(event.eventType, "class_session")
        }
    }

    func testGenerateEventsUseCoursePrefixedTitle() {
        let cal = Calendar(identifier: .gregorian)
        var fromDC = DateComponents(); fromDC.year = 2026; fromDC.month = 9; fromDC.day = 7
        var endDC = DateComponents(); endDC.year = 2026; endDC.month = 9; endDC.day = 9
        let schedule = RecurringSchedule(
            weekdays: [2],
            startTime: DateComponents(hour: 10, minute: 0),
            endTime: DateComponents(hour: 11, minute: 0),
            semesterEnd: cal.date(from: endDC)!,
            courseName: "CS 1110"
        )
        let events = SyllabusParser.generateEvents(from: schedule, startingFrom: cal.date(from: fromDC)!)
        XCTAssertFalse(events.isEmpty)
        for event in events { XCTAssertEqual(event.title, "CS 1110 - Lecture") }
    }

    func testDefaultSemesterEndForFallMonth() {
        let cal = Calendar(identifier: .gregorian)
        var dc = DateComponents(); dc.year = 2026; dc.month = 9; dc.day = 1
        let end = SyllabusParser.defaultSemesterEnd(for: cal.date(from: dc)!)
        let components = cal.dateComponents([.year, .month, .weekday], from: end)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.weekday, 6)
        let nextWeek = cal.date(byAdding: .day, value: 7, to: end)!
        XCTAssertEqual(cal.component(.month, from: nextWeek), 1)
    }

    func testDefaultSemesterEndForSpringMonth() {
        let cal = Calendar(identifier: .gregorian)
        var dc = DateComponents(); dc.year = 2026; dc.month = 3; dc.day = 1
        let end = SyllabusParser.defaultSemesterEnd(for: cal.date(from: dc)!)
        let components = cal.dateComponents([.year, .month, .weekday], from: end)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 4)
        XCTAssertEqual(components.weekday, 6)
        let nextWeek = cal.date(byAdding: .day, value: 7, to: end)!
        XCTAssertEqual(cal.component(.month, from: nextWeek), 5)
    }

    func testExtractRecurringScheduleUsesDefaultWhenSemesterEndMissing() async throws {
        let json = """
        {"weekdays":[3,5],"start_time":{"hour":14,"minute":30},"end_time":{"hour":15,"minute":45},"course_name":"BIO 200"}
        """
        let cal = Calendar(identifier: .gregorian)
        var dc = DateComponents(); dc.year = 2026; dc.month = 9; dc.day = 1
        let schedule = try await SyllabusParser.extractRecurringSchedule(
            from: "Meets TTh 2:30-3:45pm",
            using: MockSyllabusProvider(response: json),
            referenceDate: cal.date(from: dc)!
        )
        let s = try XCTUnwrap(schedule)
        XCTAssertEqual(s.weekdays.sorted(), [3, 5])
        let components = cal.dateComponents([.year, .month, .weekday], from: s.semesterEnd)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.weekday, 6)
    }
}
