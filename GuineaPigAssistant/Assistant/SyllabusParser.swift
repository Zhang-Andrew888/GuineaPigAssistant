import Foundation
import PDFKit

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
