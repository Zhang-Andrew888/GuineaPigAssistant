import Foundation

@MainActor
protocol CalendarServiceProtocol: AnyObject {
    var isAuthorized: Bool { get }
    var selectedCalendarIds: [String] { get set }
    var calendarColors: [String: String] { get }

    func authorize() async throws
    func signOut()
    func fetchCalendarList() async throws -> [CalendarInfo]
    func fetchUpcoming(days: Int) async throws -> [CalendarEvent]
    func fetchEvents(on date: Date) async throws -> [CalendarEvent]
    func createEvent(_ event: CalendarEvent, in calendarId: String) async throws -> CalendarEvent
    func updateEvent(_ event: CalendarEvent) async throws -> CalendarEvent
    func deleteEvent(id: String, calendarId: String) async throws
    func findEvents(titled title: String, near date: Date?) async throws -> [CalendarEvent]
    func fetchConflicts(from start: Date, to end: Date) async throws -> [CalendarEvent]
}
