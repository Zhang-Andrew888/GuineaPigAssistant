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
