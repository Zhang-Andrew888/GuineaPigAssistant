import XCTest
@testable import GuineaPigAssistant

// Mock provider that returns a canned string for testing classification parsing.
private struct MockProvider: ModelProvider {
    let name = "Mock"
    let response: String

    func complete(messages: [ChatMessage]) async throws -> String {
        response
    }
}

final class IntentRouterTests: XCTestCase {

    // MARK: - JSON extraction from model response

    func testClassifiesUpcomingEvents() async {
        let provider = MockProvider(response: #"{"intent":"cal_upcoming","days":7}"#)
        let intent = await IntentRouter.classify(message: "what's on my calendar this week?", using: provider)
        if case .calendarRead(.upcomingEvents(let days)) = intent {
            XCTAssertEqual(days, 7)
        } else {
            XCTFail("Expected .calendarRead(.upcomingEvents), got \(intent)")
        }
    }

    func testClassifiesToday() async {
        let provider = MockProvider(response: #"{"intent":"cal_upcoming","days":1}"#)
        let intent = await IntentRouter.classify(message: "do I have anything today?", using: provider)
        if case .calendarRead(.upcomingEvents(let days)) = intent {
            XCTAssertEqual(days, 1)
        } else {
            XCTFail("Expected upcomingEvents(1)")
        }
    }

    func testClassifiesSpecificDate() async {
        let provider = MockProvider(response: #"{"intent":"cal_date","date":"2026-07-04"}"#)
        let intent = await IntentRouter.classify(message: "what do I have on July 4th?", using: provider)
        if case .calendarRead(.eventsOnDate(let date)) = intent {
            let cal = Calendar.current
            XCTAssertEqual(cal.component(.month, from: date), 7)
            XCTAssertEqual(cal.component(.day, from: date), 4)
        } else {
            XCTFail("Expected .calendarRead(.eventsOnDate)")
        }
    }

    func testClassifiesCreate() async {
        let provider = MockProvider(response: """
            {"intent":"cal_create","title":"Dentist","date":"2026-07-10","time":"14:00","duration_minutes":60}
            """)
        let intent = await IntentRouter.classify(message: "add dentist at 2pm on July 10", using: provider)
        if case .calendarWrite(.create(let title, let start, _, _, _)) = intent {
            XCTAssertEqual(title, "Dentist")
            let cal = Calendar.current
            XCTAssertEqual(cal.component(.hour, from: start), 14)
            XCTAssertEqual(cal.component(.day, from: start), 10)
        } else {
            XCTFail("Expected .calendarWrite(.create), got \(intent)")
        }
    }

    func testClassifiesDelete() async {
        let provider = MockProvider(response: #"{"intent":"cal_delete","title":"Dentist","date":"2026-07-10"}"#)
        let intent = await IntentRouter.classify(message: "cancel my dentist appointment", using: provider)
        if case .calendarWrite(.deleteByTitle(let title, _)) = intent {
            XCTAssertEqual(title, "Dentist")
        } else {
            XCTFail("Expected .calendarWrite(.deleteByTitle)")
        }
    }

    func testClassifiesUpdate() async {
        let provider = MockProvider(response: """
            {"intent":"cal_update","title":"Dentist","date":"2026-07-10","new_time":"15:00"}
            """)
        let intent = await IntentRouter.classify(message: "move my dentist to 3pm", using: provider)
        if case .calendarWrite(.updateByTitle(let title, _, let newStart, _)) = intent {
            XCTAssertEqual(title, "Dentist")
            if let newStart {
                XCTAssertEqual(Calendar.current.component(.hour, from: newStart), 15)
            } else {
                XCTFail("Expected newStart to be set")
            }
        } else {
            XCTFail("Expected .calendarWrite(.updateByTitle)")
        }
    }

    func testFallsBackToChatOnUnknownResponse() async {
        let provider = MockProvider(response: "I don't understand")
        let intent = await IntentRouter.classify(message: "hello", using: provider)
        if case .chat(let msg) = intent {
            XCTAssertEqual(msg, "hello")
        } else {
            XCTFail("Expected .chat fallback")
        }
    }

    func testExtractsJSONFromSurroundingText() async {
        // Model wraps output in explanation text — router should still extract the JSON.
        let provider = MockProvider(response: """
            Sure! Here's the intent: {"intent":"cal_upcoming","days":7} Hope that helps.
            """)
        let intent = await IntentRouter.classify(message: "what's on my calendar?", using: provider)
        if case .calendarRead(.upcomingEvents(let days)) = intent {
            XCTAssertEqual(days, 7)
        } else {
            XCTFail("Expected to extract JSON from surrounding text")
        }
    }

    func testSearchIntent() async {
        let provider = MockProvider(response: #"{"intent":"cal_search","query":"team standup"}"#)
        let intent = await IntentRouter.classify(message: "when is my standup?", using: provider)
        if case .calendarRead(.searchEvents(let query)) = intent {
            XCTAssertEqual(query, "team standup")
        } else {
            XCTFail("Expected .calendarRead(.searchEvents)")
        }
    }
}
