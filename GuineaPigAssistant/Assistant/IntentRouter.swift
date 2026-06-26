import Foundation

// MARK: - Intent types

enum Intent: Sendable {
    case chat(String)
    case calendarRead(CalendarReadIntent)
    case calendarWrite(CalendarWriteIntent)
    case pdfUpload(URL)
}

enum CalendarReadIntent: Sendable {
    case upcomingEvents(days: Int)
    case eventsOnDate(Date)
    case searchEvents(query: String)
}

enum CalendarWriteIntent: Sendable {
    case create(title: String, start: Date, end: Date, notes: String?, calendarId: String?)
    case deleteByTitle(title: String, approximateDate: Date?)
    case updateByTitle(title: String, approximateDate: Date?, newStart: Date?, newTitle: String?)
}

// MARK: - Router

enum IntentRouter {

    static func classify(message: String, using provider: any ModelProvider) async -> Intent {
        let dateCtx = dateReference()

        // Use @Generable structured output for FoundationModelsProvider —
        // LanguageModelSession won't reliably follow a raw JSON prompt.
        if let fmProvider = provider as? FoundationModelsProvider {
            if let intent = await fmProvider.classifyIntent(message: message, dateContext: dateCtx) {
                return intent
            }
            return .chat(message)
        }

        // Claude and other providers: JSON prompt with brace-balanced extraction.
        let prompt = """
        \(dateCtx)

        Classify the user message below into exactly one JSON intent. Output ONLY the JSON object — no explanation, no markdown.

        INTENT SCHEMAS:
        {"intent":"chat"}
        {"intent":"cal_upcoming","days":7}
        {"intent":"cal_date","date":"YYYY-MM-DD"}
        {"intent":"cal_search","query":"keyword"}
        {"intent":"cal_create","title":"Name","date":"YYYY-MM-DD","time":"HH:MM","duration_minutes":60,"notes":null}
        {"intent":"cal_delete","title":"Name","date":"YYYY-MM-DD"}
        {"intent":"cal_update","title":"Name","date":"YYYY-MM-DD","new_date":"YYYY-MM-DD","new_time":"HH:MM","new_title":null}

        CLASSIFICATION RULES:
        - cal_upcoming → "what's on my calendar", "do I have anything", "what are my events", "busy this week"
        - cal_date → asking about a specific day ("what do I have on Friday", "am I free tomorrow")
        - cal_search → looking for a named event ("when is my dentist", "find my standup")
        - cal_create → adding/scheduling/booking an event (ALWAYS use this, never chat)
        - cal_delete → cancelling/removing/deleting an event
        - cal_update → rescheduling/moving/renaming an event
        - chat → greetings, general questions, anything not calendar-related

        DATE RULES — use the reference above to resolve ALL relative expressions:
        - Output absolute YYYY-MM-DD dates, never relative words
        - Convert 12-hour to 24-hour: "3pm"→"15:00", "10am"→"10:00", "noon"→"12:00", "midnight"→"00:00"
        - If no time mentioned → omit "time" field (all-day event)
        - Default duration: 60 minutes when time is given but duration is not
        - "for 30 min / 2 hours" → set duration_minutes accordingly

        EXAMPLES:
        "add dentist tomorrow at 2pm" → {"intent":"cal_create","title":"Dentist","date":"TOMORROW_DATE","time":"14:00","duration_minutes":60}
        "schedule team meeting next Monday at 10am for 90 min" → {"intent":"cal_create","title":"Team Meeting","date":"NEXT_MONDAY","time":"10:00","duration_minutes":90}
        "what's on my calendar today" → {"intent":"cal_date","date":"TODAY_DATE"}
        "cancel my dentist on Friday" → {"intent":"cal_delete","title":"Dentist","date":"FRIDAY_DATE"}
        "move dentist to 3pm" → {"intent":"cal_update","title":"Dentist","new_time":"15:00"}

        User message: \(message)
        """

        let result = try? await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])
        guard let raw = result, let payload = extractPayload(from: raw) else {
            return .chat(message)
        }
        return payload.toIntent(originalMessage: message) ?? .chat(message)
    }

    // MARK: - Date reference block injected into every classification prompt

    private static func dateReference() -> String {
        let cal = Calendar.current
        let iso = isoFormatter()
        let abbr = DateFormatter()
        abbr.dateFormat = "EEE MMM d"   // "Mon Jun 29"
        abbr.locale = Locale(identifier: "en_US_POSIX")
        let full = DateFormatter()
        full.dateFormat = "EEEE, MMM d" // "Thursday, Jun 25"
        full.locale = Locale(identifier: "en_US_POSIX")

        let now = Date()
        var lines = [
            "DATE REFERENCE (use these exact YYYY-MM-DD dates for all relative expressions):",
            "today      \(full.string(from: now)) = \(iso.string(from: now))",
        ]

        // List each day with its abbreviated weekday + month/day label.
        // Avoid using "this/next [weekday]" as labels because those words appear
        // in user messages and create ambiguity. Use neutral "Mon Jun 29" style instead.
        for offset in 1...14 {
            guard let d = cal.date(byAdding: .day, value: offset, to: now) else { continue }
            let tag = offset == 1 ? "tomorrow " : "         "
            lines.append("\(tag)   \(abbr.string(from: d)) = \(iso.string(from: d))")
        }

        // Explicit resolution rule: "next [weekday]" means the NEAREST upcoming occurrence.
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEEE"
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        if let nearestMon = (1...7).compactMap({ cal.date(byAdding: .day, value: $0, to: now) })
            .first(where: { cal.component(.weekday, from: $0) == 2 }) {
            lines.append("")
            lines.append("IMPORTANT: 'next Monday' or 'this Monday' = \(iso.string(from: nearestMon)) (nearest upcoming Monday)")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - JSON extraction

    private static func extractPayload(from raw: String) -> IntentPayload? {
        var depth = 0
        var startIndex: String.Index?
        for i in raw.indices {
            switch raw[i] {
            case "{":
                if depth == 0 { startIndex = i }
                depth += 1
            case "}":
                depth -= 1
                if depth == 0, let start = startIndex {
                    let jsonStr = String(raw[start...i])
                    if let data = jsonStr.data(using: .utf8),
                       let payload = try? JSONDecoder().decode(IntentPayload.self, from: data) {
                        return payload
                    }
                    startIndex = nil
                }
            default: break
            }
        }
        return nil
    }

    static func isoFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }
}

// MARK: - Internal decodable payload

private struct IntentPayload: Decodable {
    let intent: String
    let days: Int?
    let date: String?
    let query: String?
    let title: String?
    let time: String?
    let durationMinutes: Int?
    let notes: String?
    let newDate: String?
    let newTime: String?
    let newTitle: String?

    enum CodingKeys: String, CodingKey {
        case intent, days, date, query, title, time, notes
        case durationMinutes = "duration_minutes"
        case newDate         = "new_date"
        case newTime         = "new_time"
        case newTitle        = "new_title"
    }

    func toIntent(originalMessage: String) -> Intent? {
        switch intent {
        case "chat":
            return .chat(originalMessage)

        case "cal_upcoming":
            return .calendarRead(.upcomingEvents(days: days ?? 7))

        case "cal_date":
            let d = date.flatMap(Self.parseDate) ?? Date()
            return .calendarRead(.eventsOnDate(d))

        case "cal_search":
            return .calendarRead(.searchEvents(query: query ?? originalMessage))

        case "cal_create":
            guard let title, let dateStr = date, let d = Self.parseDate(dateStr) else { return nil }
            let start = Self.applyTime(time, to: d)
            let mins  = durationMinutes ?? (time != nil ? 60 : 0)
            let end   = mins > 0
                ? (Calendar.current.date(byAdding: .minute, value: mins, to: start) ?? start)
                : Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
            return .calendarWrite(.create(title: title, start: start, end: end, notes: notes, calendarId: nil))

        case "cal_delete":
            guard let title else { return nil }
            return .calendarWrite(.deleteByTitle(title: title, approximateDate: date.flatMap(Self.parseDate)))

        case "cal_update":
            guard let title else { return nil }
            let approxDate = date.flatMap(Self.parseDate)
            let newStart: Date? = {
                let base = newDate.flatMap(Self.parseDate) ?? approxDate
                return base.map { Self.applyTime(newTime, to: $0) }
            }()
            return .calendarWrite(.updateByTitle(
                title: title,
                approximateDate: approxDate,
                newStart: newStart,
                newTitle: newTitle
            ))

        default:
            return nil
        }
    }

    private static func parseDate(_ str: String) -> Date? {
        IntentRouter.isoFormatter().date(from: str)
    }

    private static func applyTime(_ timeStr: String?, to date: Date) -> Date {
        guard let timeStr else { return date }
        let parts = timeStr.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return date }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: date) ?? date
    }
}
