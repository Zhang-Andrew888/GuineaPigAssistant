import Foundation
import PDFKit

// MARK: - Recurring schedule model (Issue 06)

struct RecurringSchedule {
    /// Calendar.Weekday raw values: 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri
    let weekdays: [Int]
    let startTime: DateComponents
    let endTime: DateComponents
    let semesterEnd: Date
    let courseName: String
}

enum SyllabusParser {

    enum ParserError: LocalizedError {
        case cannotOpen
        case encrypted
        case noText

        var errorDescription: String? {
            switch self {
            case .cannotOpen:  return "Could not open the PDF file."
            case .encrypted:   return "The PDF is password-protected and cannot be read."
            case .noText:      return "No readable text found - the PDF may be a scanned image."
            }
        }
    }

    // MARK: - Text extraction (Task 4.1)

    static func extractText(from url: URL) throws -> String {
        guard let doc = PDFDocument(url: url) else { throw ParserError.cannotOpen }
        guard !doc.isEncrypted    else { throw ParserError.encrypted }

        let raw = (0..<doc.pageCount)
            .compactMap { doc.page(at: $0)?.string }
            .joined(separator: "\n")

        let cleaned = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        guard !cleaned.isEmpty else { throw ParserError.noText }
        return cleaned
    }

    // MARK: - Course name extraction (Issue 05)

    /// Asks the AI to extract the course code and name from the document header.
    /// Returns a string like "CS 1110 - Introduction to Computing", or nil if not found.
    static func extractCourseName(from text: String, using provider: any ModelProvider) async throws -> String? {
        let truncated = String(text.prefix(2000))
        let prompt = """
        From the document below, extract the course code and name (e.g. "CS 1110 - Introduction to Computing").
        Reply with ONLY the course code and name — nothing else.
        If you cannot find a course code or name, reply with exactly: none

        Document:
        \(truncated)
        """

        let raw = try await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "none" else { return nil }
        return trimmed
    }

    // MARK: - AI event extraction (Task 4.2)

    static func extractEvents(from text: String, using provider: any ModelProvider) async throws -> [CalendarEvent] {
        let truncated = String(text.prefix(7000))
        let prompt = """
        Extract every important date, deadline, exam, class session, assignment, or scheduled event from this document.
        Return ONLY a JSON array — no prose, no markdown fences. Each element must have these exact keys:
        - "title": string (short, specific event name)
        - "date": "YYYY-MM-DD" (required; infer the year from context or use \(currentYear()))
        - "time": "HH:MM" or null (24-hour clock; null if no specific time is listed)
        - "duration_minutes": integer or null (estimate 60 if unknown and time is set)
        - "notes": string or null (brief context, e.g. "Chapter 5-7", "15% of grade")
        - "event_type": one of "assignment", "exam", "class_session", or "other"
          - "assignment": homework, projects, papers, quizzes, anything due (e.g. "HW 1 due", "Project submission")
          - "exam": midterms, finals, tests, any graded in-class assessment (e.g. "Midterm Exam", "Final")
          - "class_session": regular lectures, labs, recitations, office hours (e.g. "Class meets MWF", "Lab section")
          - "other": anything that doesn't fit the above

        Document text:
        \(truncated)

        JSON array:
        """

        let raw = try await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])
        return parseEventsJSON(raw)
    }

    // MARK: - Recurring schedule extraction (Issue 06)

    static func extractRecurringSchedule(
        from text: String,
        using provider: any ModelProvider,
        referenceDate: Date = Date()
    ) async throws -> RecurringSchedule? {
        let truncated = String(text.prefix(4000))
        let prompt = """
        Extract the recurring class meeting schedule from this syllabus.
        Return ONLY a JSON object — no prose, no markdown fences. Keys:
        - "weekdays": array of integers using Calendar.Weekday values (2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri)
        - "start_time": {"hour": integer, "minute": integer} in 24-hour format
        - "end_time": {"hour": integer, "minute": integer} in 24-hour format
        - "semester_end": "YYYY-MM-DD" or null if not stated
        - "course_name": string (e.g. "CS 1110") or "" if not found

        Examples: "MWF 10:10-11:00am" -> weekdays [2,4,6], start {"hour":10,"minute":10}, end {"hour":11,"minute":0}
                  "TR 2:30-3:45pm"    -> weekdays [3,5],   start {"hour":14,"minute":30}, end {"hour":15,"minute":45}

        If you cannot find the meeting days and times, return: {"error": "not_found"}

        Syllabus text:
        \(truncated)

        JSON:
        """

        let raw = try await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])
        return parseRecurringScheduleJSON(raw, referenceDate: referenceDate)
    }

    // MARK: - Event generation (Issue 06)

    static func generateEvents(from schedule: RecurringSchedule, startingFrom date: Date = Date()) -> [CalendarEvent] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current

        var events: [CalendarEvent] = []
        let startOfDay = cal.startOfDay(for: date)
        let endOfSemester = cal.startOfDay(for: schedule.semesterEnd)

        guard startOfDay <= endOfSemester else { return [] }

        var cursor = startOfDay
        let title = schedule.courseName.isEmpty ? "Lecture" : "\(schedule.courseName) - Lecture"

        while cursor <= endOfSemester {
            let weekday = cal.component(.weekday, from: cursor)
            if schedule.weekdays.contains(weekday) {
                if let startDate = buildDate(from: cursor, time: schedule.startTime, calendar: cal),
                   let endDate = buildDate(from: cursor, time: schedule.endTime, calendar: cal) {
                    var event = CalendarEvent(
                        id: UUID().uuidString,
                        title: title,
                        start: startDate,
                        end: endDate,
                        isAllDay: false,
                        calendarId: "primary",
                        calendarName: "My Calendar",
                        location: nil,
                        notes: nil
                    )
                    event.eventType = "class_session"
                    events.append(event)
                }
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        return events
    }

    // MARK: - Semester end default (Issue 06)

    static func defaultSemesterEnd(for date: Date = Date()) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let month = cal.component(.month, from: date)
        let year = cal.component(.year, from: date)
        let targetMonth = (8...12).contains(month) ? 12 : 4
        return lastFriday(ofMonth: targetMonth, year: year, calendar: cal)
    }

    static func parseRecurringScheduleFromReply(_ raw: String, referenceDate: Date = Date()) -> RecurringSchedule? {
        parseRecurringScheduleJSON(raw, referenceDate: referenceDate)
    }

    private static func parseRecurringScheduleJSON(_ raw: String, referenceDate: Date) -> RecurringSchedule? {
        guard let start = raw.firstIndex(of: "{"),
              let end   = raw.lastIndex(of: "}") else { return nil }

        let jsonStr = String(raw[start...end])
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        if obj["error"] != nil { return nil }

        guard let weekdaysArray = obj["weekdays"] as? [Int], !weekdaysArray.isEmpty else { return nil }

        guard let startObj = obj["start_time"] as? [String: Int],
              let startHour = startObj["hour"], let startMinute = startObj["minute"]
        else { return nil }

        guard let endObj = obj["end_time"] as? [String: Int],
              let endHour = endObj["hour"], let endMinute = endObj["minute"]
        else { return nil }

        let semesterEnd: Date
        if let endStr = obj["semester_end"] as? String, !endStr.isEmpty, endStr != "null" {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            fmt.locale = Locale(identifier: "en_US_POSIX")
            semesterEnd = fmt.date(from: endStr) ?? defaultSemesterEnd(for: referenceDate)
        } else {
            semesterEnd = defaultSemesterEnd(for: referenceDate)
        }

        return RecurringSchedule(
            weekdays: weekdaysArray,
            startTime: DateComponents(hour: startHour, minute: startMinute),
            endTime: DateComponents(hour: endHour, minute: endMinute),
            semesterEnd: semesterEnd,
            courseName: (obj["course_name"] as? String) ?? ""
        )
    }

    private static func buildDate(from day: Date, time: DateComponents, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = time.hour
        components.minute = time.minute
        components.second = 0
        return calendar.date(from: components)
    }

    private static func lastFriday(ofMonth month: Int, year: Int, calendar: Calendar) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month + 1
        components.day = 1
        guard let firstOfNext = calendar.date(from: components),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: firstOfNext)
        else {
            var fallback = DateComponents()
            fallback.year = year; fallback.month = month; fallback.day = 1
            return calendar.date(from: fallback) ?? Date()
        }
        var candidate = lastDay
        for _ in 0..<7 {
            if calendar.component(.weekday, from: candidate) == 6 { return candidate }
            guard let prev = calendar.date(byAdding: .day, value: -1, to: candidate) else { break }
            candidate = prev
        }
        return candidate
    }

    // MARK: - Private

    private static func parseEventsJSON(_ raw: String) -> [CalendarEvent] {
        guard let start = raw.firstIndex(of: "["),
              let end   = raw.lastIndex(of: "]") else { return [] }

        let jsonStr = String(raw[start...end])
        guard let data = jsonStr.data(using: .utf8),
              let items = try? JSONDecoder().decode([RawExtractedEvent].self, from: data)
        else { return [] }

        return items.compactMap(toCalendarEvent)
    }

    private static func toCalendarEvent(_ raw: RawExtractedEvent) -> CalendarEvent? {
        guard let date = parseDate(raw.date) else { return nil }

        let start: Date
        let end: Date
        let isAllDay: Bool

        if let timeStr = raw.time, let full = parseDateTime(date: raw.date, time: timeStr) {
            start = full
            let mins = raw.durationMinutes ?? 60
            end = full.addingTimeInterval(TimeInterval(mins * 60))
            isAllDay = false
        } else if raw.eventType == "assignment" {
            guard let assignmentStart = parseDateTime(date: raw.date, time: "23:59") else { return nil }
            start = assignmentStart
            end = Calendar.current.date(byAdding: .minute, value: 1, to: assignmentStart) ?? assignmentStart
            isAllDay = false
        } else {
            start = date
            end = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
            isAllDay = true
        }

        return CalendarEvent(
            id: UUID().uuidString,
            title: raw.title,
            start: start,
            end: end,
            isAllDay: isAllDay,
            calendarId: "primary",
            calendarName: "My Calendar",
            location: nil,
            notes: raw.notes,
            eventType: raw.eventType
        )
    }

    private static func parseDate(_ string: String) -> Date? {
        let fmts = ["yyyy-MM-dd", "MM/dd/yyyy", "M/d/yyyy", "MMMM d, yyyy", "MMM d, yyyy"]
        for fmt in fmts {
            let f = DateFormatter()
            f.dateFormat = fmt
            f.locale = Locale(identifier: "en_US_POSIX")
            if let d = f.date(from: string) { return d }
        }
        return nil
    }

    private static func parseDateTime(date: String, time: String) -> Date? {
        let combined = "\(date) \(time)"
        let fmts = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd h:mm a"]
        for fmt in fmts {
            let f = DateFormatter()
            f.dateFormat = fmt
            f.locale = Locale(identifier: "en_US_POSIX")
            if let d = f.date(from: combined) { return d }
        }
        return nil
    }

    private static func currentYear() -> Int {
        Calendar.current.component(.year, from: Date())
    }
}

// MARK: - Decodable shape for AI output

private struct RawExtractedEvent: Decodable {
    let title: String
    let date: String
    let time: String?
    let durationMinutes: Int?
    let notes: String?
    let eventType: String?

    enum CodingKeys: String, CodingKey {
        case title, date, time, notes
        case durationMinutes = "duration_minutes"
        case eventType = "event_type"
    }
}
