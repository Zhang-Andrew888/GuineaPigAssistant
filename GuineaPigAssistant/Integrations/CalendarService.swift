import Foundation

@MainActor
final class CalendarService: CalendarServiceProtocol {
    private static let baseURL = "https://www.googleapis.com/calendar/v3"

    let oauth = OAuthManager()

    // Cached calendar display names keyed by calendar ID.
    private var calendarNames: [String: String] = ["primary": "My Calendar"]

    // Cached calendar colors (hex strings) keyed by calendar ID.
    private(set) var calendarColors: [String: String] = [:]

    // MARK: - Auth state

    var isAuthorized: Bool { oauth.isAuthorized }

    func authorize() async throws {
        try await oauth.authorize()
    }

    func signOut() {
        oauth.signOut()
    }

    // MARK: - Selected calendars (Task 3.1)

    var selectedCalendarIds: [String] {
        get { UserDefaults.standard.stringArray(forKey: "selectedCalendarIds") ?? ["primary"] }
        set { UserDefaults.standard.set(newValue, forKey: "selectedCalendarIds") }
    }

    // MARK: - Calendar list (Task 3.1)

    func fetchCalendarList() async throws -> [CalendarInfo] {
        let token = try await oauth.validAccessToken()
        let url = URL(string: "\(Self.baseURL)/users/me/calendarList")!
        let data = try await get(url: url, token: token)
        let response = try JSONDecoder().decode(GoogleCalendarListResponse.self, from: data)

        // Refresh the name and color caches so event fetches can display proper names and colors.
        for entry in response.items {
            calendarNames[entry.id] = entry.summary
            if let color = entry.backgroundColor {
                calendarColors[entry.id] = color
            }
        }

        let selected = Set(selectedCalendarIds)
        return response.items.map { entry in
            // If the user has never picked calendars, pre-select all three of the expected ones.
            let isSelected = selected.contains(entry.id) || selected == ["primary"]
            return CalendarInfo(from: entry, isSelected: isSelected)
        }
    }

    // MARK: - Fetch events (Task 1.3)

    func fetchEvents(
        from start: Date,
        to end: Date,
        calendarIds: [String]? = nil
    ) async throws -> [CalendarEvent] {
        let token = try await oauth.validAccessToken()
        let ids = calendarIds ?? selectedCalendarIds
        let formatter = ISO8601DateFormatter()

        var allEvents: [CalendarEvent] = []

        for calendarId in ids {
            var components = URLComponents(
                string: "\(Self.baseURL)/calendars/\(calendarId.calendarEncoded)/events"
            )!
            components.queryItems = [
                URLQueryItem(name: "timeMin", value: formatter.string(from: start)),
                URLQueryItem(name: "timeMax", value: formatter.string(from: end)),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "maxResults", value: "50")
            ]
            guard let url = components.url else { continue }

            do {
                let data = try await get(url: url, token: token)
                let response = try JSONDecoder().decode(GoogleEventsResponse.self, from: data)
                let displayName = calendarNames[calendarId] ?? calendarId
                let events = response.items.compactMap {
                    try? CalendarEvent(from: $0, calendarId: calendarId, calendarName: displayName)
                }
                allEvents.append(contentsOf: events)
            } catch CalendarError.apiError(404, _) {
                continue
            }
        }

        return allEvents.sorted { $0.start < $1.start }
    }

    func fetchUpcoming(days: Int = 7) async throws -> [CalendarEvent] {
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now
        return try await fetchEvents(from: now, to: end)
    }

    func fetchEvents(on date: Date) async throws -> [CalendarEvent] {
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
        return try await fetchEvents(from: start, to: end)
    }

    // MARK: - Create event (Task 2.1)

    func createEvent(_ event: CalendarEvent, in calendarId: String) async throws -> CalendarEvent {
        let token = try await oauth.validAccessToken()
        let url = URL(string: "\(Self.baseURL)/calendars/\(calendarId.calendarEncoded)/events")!
        let body = try event.googleAPIBody()
        let data = try await post(url: url, token: token, body: body)
        let created = try JSONDecoder().decode(GoogleAPIEvent.self, from: data)
        let name = calendarNames[calendarId] ?? calendarId
        return try CalendarEvent(from: created, calendarId: calendarId, calendarName: name)
    }

    // MARK: - Update event (Task 2.1)

    func updateEvent(_ event: CalendarEvent) async throws -> CalendarEvent {
        let token = try await oauth.validAccessToken()
        let url = URL(
            string: "\(Self.baseURL)/calendars/\(event.calendarId.calendarEncoded)/events/\(event.id.calendarEncoded)"
        )!
        let body = try event.googleAPIBody()
        let data = try await patch(url: url, token: token, body: body)
        let updated = try JSONDecoder().decode(GoogleAPIEvent.self, from: data)
        return try CalendarEvent(from: updated, calendarId: event.calendarId, calendarName: event.calendarName)
    }

    // MARK: - Delete event (Task 2.1)

    func deleteEvent(id: String, calendarId: String) async throws {
        let token = try await oauth.validAccessToken()
        let url = URL(
            string: "\(Self.baseURL)/calendars/\(calendarId.calendarEncoded)/events/\(id.calendarEncoded)"
        )!
        try await delete(url: url, token: token)
    }

    // Returns timed events (all-day excluded) that overlap the given window.
    func fetchConflicts(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        let events = try await fetchEvents(from: start, to: end)
        return events.filter { !$0.isAllDay }
    }

    // Finds events matching a title (case-insensitive, partial match) on or near a given date.
    func findEvents(titled title: String, near date: Date?) async throws -> [CalendarEvent] {
        let searchStart: Date
        let searchEnd: Date
        if let date {
            searchStart = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date
            searchEnd = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
        } else {
            searchStart = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
            searchEnd = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()
        }
        let events = try await fetchEvents(from: searchStart, to: searchEnd)
        let lower = title.lowercased()
        return events.filter { $0.title.lowercased().contains(lower) }
    }

    // MARK: - HTTP helpers

    private func get(url: URL, token: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await perform(req)
    }

    private func post(url: URL, token: String, body: Data) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return try await perform(req)
    }

    private func patch(url: URL, token: String, body: Data) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return try await perform(req)
    }

    private func delete(url: URL, token: String) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        _ = try await perform(req)
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CalendarError.networkError(URLError(.badServerResponse))
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw CalendarError.apiError(http.statusCode, msg)
        }
        return data
    }
}

// MARK: - String helper for encoding calendar IDs in URL paths

private extension String {
    // Google Calendar IDs (e.g. user@gmail.com) contain @ which must be percent-encoded in paths.
    var calendarEncoded: String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "@")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
