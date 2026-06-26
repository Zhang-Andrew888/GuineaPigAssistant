import Foundation

// MARK: - Domain models

struct CalendarEvent: Identifiable, Codable, Sendable {
    let id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarId: String
    var calendarName: String
    var location: String?
    var notes: String?
    var eventType: String? = nil
    var isDuplicateSuspect: Bool = false
}

struct CalendarInfo: Identifiable, Codable, Sendable {
    let id: String
    let summary: String
    let backgroundColor: String?
    var isSelected: Bool
}

// MARK: - Errors

enum CalendarError: LocalizedError {
    case notAuthorized
    case networkError(Error)
    case notFound
    case encodingFailed
    case apiError(Int, String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Not connected to Google Calendar. Sign in via Settings."
        case .networkError(let underlying):
            return "Network error: \(underlying.localizedDescription)"
        case .notFound:
            return "The requested calendar event was not found."
        case .encodingFailed:
            return "Failed to encode the event for upload."
        case .apiError(let code, let message):
            return "Google Calendar API error \(code): \(message)"
        }
    }
}

// MARK: - Google Calendar API response types (internal)

struct GoogleEventsResponse: Decodable {
    let items: [GoogleAPIEvent]
}

struct GoogleAPIEvent: Decodable {
    let id: String
    let summary: String?
    let description: String?
    let location: String?
    let start: GoogleDateTime
    let end: GoogleDateTime
}

struct GoogleDateTime: Decodable {
    let dateTime: String?   // ISO8601 with time, e.g. "2026-06-25T14:00:00-07:00"
    let date: String?       // date-only for all-day events, e.g. "2026-06-25"
}

struct GoogleCalendarListResponse: Decodable {
    let items: [GoogleCalendarListEntry]
}

struct GoogleCalendarListEntry: Decodable {
    let id: String
    let summary: String
    let backgroundColor: String?
}

// MARK: - Conversion helpers

extension CalendarEvent {
    var formattedTime: String {
        if isAllDay { return "All day" }
        let fmt = DateFormatter()
        fmt.dateFormat = "h:mm a"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.amSymbol = "AM"
        fmt.pmSymbol = "PM"
        return "\(fmt.string(from: start)) - \(fmt.string(from: end))"
    }

    init(from googleEvent: GoogleAPIEvent, calendarId: String, calendarName: String) throws {
        self.id = googleEvent.id
        self.title = googleEvent.summary ?? "(No title)"
        self.calendarId = calendarId
        self.calendarName = calendarName
        self.location = googleEvent.location
        self.notes = googleEvent.description

        if let dateTimeStr = googleEvent.start.dateTime,
           let start = ISO8601DateFormatter().date(from: dateTimeStr) {
            self.start = start
            self.isAllDay = false
        } else if let dateStr = googleEvent.start.date,
                  let start = DateFormatter.googleDate.date(from: dateStr) {
            self.start = start
            self.isAllDay = true
        } else {
            throw CalendarError.encodingFailed
        }

        if let dateTimeStr = googleEvent.end.dateTime,
           let end = ISO8601DateFormatter().date(from: dateTimeStr) {
            self.end = end
        } else if let dateStr = googleEvent.end.date,
                  let end = DateFormatter.googleDate.date(from: dateStr) {
            self.end = end
        } else {
            self.end = self.start
        }
    }

    // Encodes the event to Google Calendar API JSON for create/update requests.
    func googleAPIBody() throws -> Data {
        var body: [String: Any] = [
            "summary": title
        ]
        if let location { body["location"] = location }
        if let notes { body["description"] = notes }

        if isAllDay {
            let fmt = DateFormatter.googleDate
            body["start"] = ["date": fmt.string(from: start)]
            body["end"] = ["date": fmt.string(from: end)]
        } else {
            let fmt = ISO8601DateFormatter()
            body["start"] = ["dateTime": fmt.string(from: start), "timeZone": TimeZone.current.identifier]
            body["end"] = ["dateTime": fmt.string(from: end), "timeZone": TimeZone.current.identifier]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            throw CalendarError.encodingFailed
        }
        return data
    }
}

extension CalendarInfo {
    init(from entry: GoogleCalendarListEntry, isSelected: Bool) {
        self.id = entry.id
        self.summary = entry.summary
        self.backgroundColor = entry.backgroundColor
        self.isSelected = isSelected
    }
}

private extension DateFormatter {
    static let googleDate: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        return fmt
    }()
}
