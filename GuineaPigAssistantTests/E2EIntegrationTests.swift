import XCTest
import FoundationModels
@testable import GuineaPigAssistant

// End-to-end integration tests.
// These tests hit real services — Apple Intelligence and Google Calendar API.
// They are designed to run on a device with Apple Intelligence enabled and
// with Google Calendar already connected via Settings.
//
// Each test self-documents its skip condition so failures are obvious.
// Calendar tests always clean up after themselves (create → verify → delete).

@MainActor
final class E2EIntegrationTests: XCTestCase {

    // MARK: - Apple Intelligence: Intent Classification

    func testAI_ClassifiesCalendarReadQuery() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let intent = await IntentRouter.classify(
            message: "what's on my calendar today?",
            using: provider
        )

        switch intent {
        case .calendarRead:
            print("✅ Correctly classified as calendarRead: \(intent)")
        default:
            XCTFail("Expected .calendarRead, got \(intent)")
        }
    }

    func testAI_ClassifiesCreateWithRelativeDate_Tomorrow() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let intent = await IntentRouter.classify(
            message: "add dentist tomorrow at 2pm",
            using: provider
        )

        guard case .calendarWrite(.create(let title, let start, _, _, _)) = intent else {
            XCTFail("Expected .calendarWrite(.create), got \(intent)")
            return
        }

        print("✅ Title: \"\(title)\", Start: \(start)")

        XCTAssertTrue(
            title.lowercased().contains("dentist"),
            "Title should mention dentist, got: \"\(title)\""
        )

        let hour = Calendar.current.component(.hour, from: start)
        XCTAssertEqual(hour, 14, "Should be 2pm (hour 14), got hour: \(hour)")

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        XCTAssertTrue(
            Calendar.current.isDate(start, inSameDayAs: tomorrow),
            "Should be scheduled for tomorrow (\(tomorrow)), got: \(start)"
        )
    }

    func testAI_ClassifiesCreateWithSpecificTime_Morning() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let intent = await IntentRouter.classify(
            message: "schedule team standup next Monday at 9:30am for 30 minutes",
            using: provider
        )

        guard case .calendarWrite(.create(let title, let start, let end, _, _)) = intent else {
            XCTFail("Expected .calendarWrite(.create), got \(intent)")
            return
        }

        print("✅ Title: \"\(title)\", Start: \(start), End: \(end)")

        let hour = Calendar.current.component(.hour, from: start)
        let minute = Calendar.current.component(.minute, from: start)
        XCTAssertEqual(hour, 9, "Should be 9am, got hour: \(hour)")
        XCTAssertEqual(minute, 30, "Should be :30, got minute: \(minute)")

        let durationMinutes = Int(end.timeIntervalSince(start) / 60)
        XCTAssertEqual(durationMinutes, 30, "Duration should be 30 min, got \(durationMinutes) min")

        // Verify it lands on a Monday
        let weekday = Calendar.current.component(.weekday, from: start)
        XCTAssertEqual(weekday, 2, "Should be Monday (weekday 2), got weekday: \(weekday)")
    }

    func testAI_ClassifiesDeleteByTitle() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        // "Remove X from my calendar" is unambiguous — it's a calendar delete,
        // not a real-world cancellation action. "cancel" is tested separately
        // but is intentionally ambiguous to AI models.
        let intent = await IntentRouter.classify(
            message: "remove my dentist appointment from the calendar on Friday",
            using: provider
        )

        guard case .calendarWrite(.deleteByTitle(let title, _)) = intent else {
            XCTFail("Expected .calendarWrite(.deleteByTitle), got \(intent)")
            return
        }

        print("✅ Delete title: \"\(title)\"")
        XCTAssertTrue(
            title.lowercased().contains("dentist"),
            "Should target dentist event, got: \"\(title)\""
        )
    }

    func testAI_ClassifiesCancelAsDelete() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let intent = await IntentRouter.classify(
            message: "cancel my dentist appointment on Friday",
            using: provider
        )

        // "Cancel" is semantically ambiguous — it may mean deleting from calendar
        // OR cancelling in the real world. We accept both calDelete and chat as
        // valid responses, but calWrite(.create) would be wrong.
        switch intent {
        case .calendarWrite(.deleteByTitle(let title, _)):
            print("✅ Correctly classified as calDelete: \"\(title)\"")
            XCTAssertTrue(title.lowercased().contains("dentist"))
        case .chat:
            print("⚠️ Model chose chat for 'cancel' — acceptable, 'cancel' is ambiguous")
            // Not a hard failure — document the ambiguity
        default:
            XCTFail("'cancel appointment' should be calDelete or chat, not: \(intent)")
        }
    }

    func testAI_ClassifiesChat_NonCalendarMessage() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let intent = await IntentRouter.classify(
            message: "what's the weather like in San Francisco?",
            using: provider
        )

        guard case .chat = intent else {
            XCTFail("Non-calendar question should classify as .chat, got \(intent)")
            return
        }

        print("✅ Correctly classified as chat")
    }

    // MARK: - Apple Intelligence: Natural Language Response

    func testAI_SummarizesCalendarEventsNaturally() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available on this device")

        let provider = FoundationModelsProvider()
        let sysMsg = ChatMessage(role: .system, content: """
        You are a helpful personal assistant. Today is Thursday, June 26, 2026.
        Google Calendar is connected. Keep replies concise.
        """)
        let userMsg = ChatMessage(role: .user, content: """
        The user asked: "what do I have tomorrow?"

        Their calendar events:
        • Team standup [Work]: Fri Jun 27 at 9:00 AM
        • Dentist [Personal]: Fri Jun 27 at 2:00 PM

        Reply naturally and briefly.
        """)

        let reply = try await provider.complete(messages: [sysMsg, userMsg])

        print("✅ AI response: \"\(reply)\"")
        XCTAssertFalse(reply.isEmpty, "Response should not be empty")
        XCTAssertTrue(
            reply.lowercased().contains("standup") || reply.lowercased().contains("dentist"),
            "Response should mention the scheduled events, got: \"\(reply)\""
        )
    }

    // MARK: - Google Calendar API: Read

    func testCalendar_FetchUpcomingEvents() async throws {
        let svc = CalendarService()
        try XCTSkipUnless(svc.isAuthorized,
                          "Google Calendar not connected — open the app and connect via Settings")

        print("📅 Fetching upcoming events (next 7 days)...")
        let events = try await svc.fetchUpcoming(days: 7)

        let fmt = DateFormatter()
        fmt.dateFormat = "EEE MMM d 'at' h:mm a"
        print("📅 Found \(events.count) event(s):")
        for e in events {
            print("  • \(e.title) [\(e.calendarName)]: \(fmt.string(from: e.start))")
        }

        // Can't assert a count (real calendar may be empty), but verify the call succeeded.
        XCTAssertNotNil(events, "Fetch should succeed and return a non-nil array")
    }

    func testCalendar_FetchCalendarList() async throws {
        let svc = CalendarService()
        try XCTSkipUnless(svc.isAuthorized,
                          "Google Calendar not connected — open the app and connect via Settings")

        let calendars = try await svc.fetchCalendarList()
        print("📅 Found \(calendars.count) calendar(s):")
        for cal in calendars {
            print("  • \(cal.summary) (\(cal.id))")
        }

        XCTAssertFalse(calendars.isEmpty, "Should have at least one calendar (primary)")
        XCTAssertTrue(
            calendars.contains { $0.id == "primary" || $0.summary.lowercased().contains("gmail") },
            "Should include the primary/gmail calendar"
        )
    }

    // MARK: - Google Calendar API: Write + Delete

    func testCalendar_CreateAndDeleteTimedEvent() async throws {
        let svc = CalendarService()
        try XCTSkipUnless(svc.isAuthorized,
                          "Google Calendar not connected — open the app and connect via Settings")

        let title = "Guinea Pig E2E Test \(Int(Date().timeIntervalSince1970))"
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow)!
        let end = Calendar.current.date(byAdding: .hour, value: 1, to: start)!

        let testEvent = CalendarEvent(
            id: UUID().uuidString,
            title: title,
            start: start,
            end: end,
            isAllDay: false,
            calendarId: "primary",
            calendarName: "My Calendar",
            location: nil,
            notes: "Automated E2E test — safe to delete"
        )

        // Create
        print("📝 Creating: \"\(title)\"")
        let created = try await svc.createEvent(testEvent, in: "primary")
        print("✅ Google assigned ID: \(created.id)")

        XCTAssertFalse(created.id.isEmpty, "Google should assign a real event ID")
        XCTAssertEqual(created.title, title)

        // Verify it appears in a fetch
        let fetched = try await svc.fetchEvents(on: tomorrow)
        XCTAssertTrue(
            fetched.contains { $0.title == title },
            "Newly created event should appear in calendar fetch"
        )
        print("✅ Verified event appears in calendar")

        // Delete
        print("🗑️ Deleting \(created.id)...")
        try await svc.deleteEvent(id: created.id, calendarId: "primary")

        // Verify it's gone
        let afterDelete = try await svc.fetchEvents(on: tomorrow)
        XCTAssertFalse(
            afterDelete.contains { $0.title == title },
            "Event should be gone after deletion"
        )
        print("✅ Confirmed event no longer in calendar")
    }

    // MARK: - Full pipeline: Apple Intelligence → Google Calendar API

    func testPipeline_CreateEventFromNaturalLanguage() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available")
        let svc = CalendarService()
        try XCTSkipUnless(svc.isAuthorized,
                          "Google Calendar not connected")

        let provider = FoundationModelsProvider()
        let message = "add a pipeline test meeting tomorrow at 3pm for 45 minutes"
        print("💬 Input: \"\(message)\"")

        // Step 1: Apple Intelligence classifies the message
        let intent = await IntentRouter.classify(message: message, using: provider)
        print("🧠 Classified: \(intent)")

        guard case .calendarWrite(.create(let title, let start, let end, _, _)) = intent else {
            XCTFail("Expected cal_create, got: \(intent)")
            return
        }

        // Step 2: Validate the parsed data
        let hour = Calendar.current.component(.hour, from: start)
        XCTAssertEqual(hour, 15, "Should be 3pm, got hour: \(hour)")

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        XCTAssertTrue(Calendar.current.isDate(start, inSameDayAs: tomorrow),
                      "Should be tomorrow")

        let durationMinutes = Int(end.timeIntervalSince(start) / 60)
        XCTAssertEqual(durationMinutes, 45, "Should be 45 min, got: \(durationMinutes)")

        // Step 3: Create the event on Google Calendar
        let event = CalendarEvent(
            id: UUID().uuidString,
            title: title,
            start: start,
            end: end,
            isAllDay: false,
            calendarId: "primary",
            calendarName: "My Calendar",
            location: nil,
            notes: "Created by pipeline E2E test"
        )
        print("📝 Creating on Google Calendar: \"\(title)\" at \(start)")
        let created = try await svc.createEvent(event, in: "primary")
        print("✅ Google ID: \(created.id)")

        XCTAssertFalse(created.id.isEmpty)

        // Step 4: Clean up
        try await svc.deleteEvent(id: created.id, calendarId: "primary")
        print("🗑️ Cleaned up")
    }

    func testPipeline_ReadEventsAndSummarize() async throws {
        try XCTSkipUnless(FoundationModelsProvider.isAvailable(),
                          "Apple Intelligence not available")
        let svc = CalendarService()
        try XCTSkipUnless(svc.isAuthorized,
                          "Google Calendar not connected")

        let provider = FoundationModelsProvider()

        // Step 1: Fetch real upcoming events
        print("📅 Fetching real calendar events...")
        let events = try await svc.fetchUpcoming(days: 7)
        print("📅 Found \(events.count) event(s)")

        // Step 2: Format them for the AI
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE MMM d 'at' h:mm a"
        let eventList = events.isEmpty
            ? "No events in the next 7 days."
            : events.map { "• \($0.title) [\($0.calendarName)]: \(fmt.string(from: $0.start))" }
                .joined(separator: "\n")

        // Step 3: Apple Intelligence generates a natural response
        let sysMsg = ChatMessage(role: .system, content: """
        You are a helpful personal assistant. Today is \(fmt.string(from: Date())).
        Google Calendar is connected. Keep replies concise.
        """)
        let userMsg = ChatMessage(role: .user, content: """
        The user asked: "what do I have coming up this week?"

        Their calendar events:
        \(eventList)

        Reply naturally and briefly.
        """)

        print("🧠 Asking Apple Intelligence to summarize events...")
        let reply = try await provider.complete(messages: [sysMsg, userMsg])
        print("✅ AI response: \"\(reply)\"")

        XCTAssertFalse(reply.isEmpty, "AI should produce a non-empty response")
    }
}
