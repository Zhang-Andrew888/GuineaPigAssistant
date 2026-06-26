import Foundation
import FoundationModels

final class FoundationModelsProvider: ModelProvider, @unchecked Sendable {
    let name = "Apple Intelligence"

    private var session: LanguageModelSession
    private var classifySession: LanguageModelSession

    private static let baseInstructions = """
    You are a helpful personal assistant embedded in a macOS menu bar app called Guinea Pig Assistant.
    You help with scheduling, calendar management, general questions, and productivity tasks.
    Keep responses concise — this is a small popup window. Be direct and friendly.
    When you see [Context: ...] at the start of a message, treat it as background information, not something to quote back.
    """

    init() {
        session = LanguageModelSession(instructions: Self.baseInstructions)
        classifySession = LanguageModelSession()
    }

    static func isAvailable() -> Bool {
        SystemLanguageModel.default.isAvailable
    }

    static var unavailabilityReason: String {
        switch SystemLanguageModel.default.availability {
        case .available:
            return ""
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Enable Apple Intelligence in System Settings > Apple Intelligence & Siri."
        case .unavailable(.deviceNotEligible):
            return "This device is not eligible for Apple Intelligence."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence model is still downloading. Try again shortly."
        default:
            return "Apple Intelligence is not available on this device."
        }
    }

    // MARK: - ModelProvider

    func complete(messages: [ChatMessage]) async throws -> String {
        guard let latest = messages.last(where: { $0.role == .user }) else {
            throw ProviderError.noUserMessage
        }

        // Prepend system context to the user message since LanguageModelSession
        // instructions cannot be updated mid-session.
        let systemContent = messages.first(where: { $0.role == .system })?.content
        let userContent = systemContent.map { "[\($0)]\n\n\(latest.content)" } ?? latest.content

        let response = try await session.respond(to: userContent)
        return response.content
    }

    // MARK: - Structured intent classification via @Generable

    func classifyIntent(message: String, dateContext: String) async -> Intent? {
        let prompt = """
        \(dateContext)

        A user of a macOS personal assistant said: "\(message)"

        Classify their message into a calendar or chat intent, and extract any relevant details.
        For create intents, resolve relative date expressions (like "tomorrow" or "next Monday") using the date reference above.
        Convert 12-hour times to 24-hour format (2pm → 14:00, 9:30am → 09:30).
        """

        do {
            let response = try await classifySession.respond(to: prompt, generating: GenerableCalIntent.self)
            return response.content.toIntent(originalMessage: message)
        } catch {
            return nil
        }
    }

    enum ProviderError: LocalizedError {
        case noUserMessage
        var errorDescription: String? { "No user message to process." }
    }
}

// MARK: - Generable intent payload

// CalIntentType as a @Generable enum constrains the model to exactly these values —
// unlike a String field, the model cannot hallucinate an unrecognized intent type.
@Generable
enum CalIntentType: Sendable {
    case calCreate    // Add/schedule/book a new event
    case calDelete    // Cancel/remove/delete an existing event
    case calUpdate    // Reschedule/move/rename an existing event
    case calUpcoming  // List upcoming events over next N days
    case calDate      // View events on a specific date
    case calSearch    // Find a named event
    case chat         // General question, not a calendar request
}

@Generable
struct GenerableCalIntent: Sendable {
    @Guide(description: """
    Choose the intent: calCreate (add/schedule/book a new event), calDelete (cancel/remove/delete an existing event — NOT calCreate), calUpdate (reschedule/move/rename), calUpcoming (list upcoming events), calDate (events on a specific date), calSearch (find a named event), chat (general question).
    """)
    var intent: CalIntentType

    @Guide(description: "Extract JUST the event name. Examples: 'remove dentist from calendar' → 'dentist'; 'add team meeting tomorrow' → 'team meeting'; 'cancel my standup on Friday' → 'standup'. Required for calCreate, calDelete, calUpdate. Nil for calUpcoming, calDate, calSearch, chat.")
    var title: String?

    @Guide(description: "Date in YYYY-MM-DD format. Use the DATE REFERENCE to resolve 'tomorrow', 'this Friday', 'next Monday', etc. to absolute dates.")
    var date: String?

    @Guide(description: "Start time in 24-hour HH:MM (14:00 for 2pm, 09:30 for 9:30am). For calCreate only. Omit if no specific time was mentioned.")
    var time: String?

    @Guide(description: "Duration in minutes for calCreate. Use 60 as default when time is specified. Match the stated duration ('for 30 minutes' = 30, '1.5 hours' = 90).")
    var durationMinutes: Int?

    @Guide(description: "Number of days ahead for calUpcoming. Default 7.")
    var days: Int?

    @Guide(description: "Search keyword for calSearch.")
    var query: String?

    @Guide(description: "New YYYY-MM-DD date for calUpdate when moving to a different day.")
    var newDate: String?

    @Guide(description: "New HH:MM 24-hour time for calUpdate when changing the time.")
    var newTime: String?

    @Guide(description: "New title for calUpdate when renaming the event.")
    var newTitle: String?
}

extension GenerableCalIntent {
    func toIntent(originalMessage: String) -> Intent? {
        switch intent {
        case .chat:
            return .chat(originalMessage)

        case .calUpcoming:
            return .calendarRead(.upcomingEvents(days: days ?? 7))

        case .calDate:
            let d = parseDate(date) ?? Date()
            return .calendarRead(.eventsOnDate(d))

        case .calSearch:
            return .calendarRead(.searchEvents(query: query ?? originalMessage))

        case .calCreate:
            guard let title, !title.isEmpty else { return nil }
            // Resolve date: use the model's date if given, otherwise infer from time
            // (if a time was specified but not a date, default to today or tomorrow).
            let d: Date
            if let dateStr = date, let parsed = parseDate(dateStr) {
                d = parsed
            } else {
                let today = Calendar.current.startOfDay(for: Date())
                let candidate = applyTime(time, to: today)
                // If the time has already passed today, push to tomorrow.
                d = candidate > Date() ? today : (Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today)
            }
            let start = applyTime(time, to: d)
            let mins = durationMinutes ?? (time != nil ? 60 : 0)
            let end = mins > 0
                ? Calendar.current.date(byAdding: .minute, value: mins, to: start) ?? start
                : Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
            return .calendarWrite(.create(title: title, start: start, end: end, notes: nil, calendarId: nil))

        case .calDelete:
            // Use title if extracted; otherwise fall back to the original message so
            // CalendarService.findEvents can search by partial text.
            let searchTitle = (title?.isEmpty == false) ? title! : originalMessage
            return .calendarWrite(.deleteByTitle(title: searchTitle, approximateDate: parseDate(date)))

        case .calUpdate:
            guard let title, !title.isEmpty else { return nil }
            let approxDate = parseDate(date)
            let newStart: Date? = {
                let base = parseDate(newDate) ?? approxDate
                return base.map { applyTime(newTime, to: $0) }
            }()
            return .calendarWrite(.updateByTitle(
                title: title,
                approximateDate: approxDate,
                newStart: newStart,
                newTitle: newTitle
            ))
        }
    }

    private func parseDate(_ str: String?) -> Date? {
        guard let str else { return nil }
        return IntentRouter.isoFormatter().date(from: str)
    }

    private func applyTime(_ timeStr: String?, to date: Date) -> Date {
        guard let timeStr else { return date }
        let parts = timeStr.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return date }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: date) ?? date
    }
}
