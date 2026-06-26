import Foundation

// MARK: - Protocol

@MainActor
protocol TasksServiceProtocol: AnyObject {
    var isAvailable: Bool { get }
    func createTask(title: String, dueDate: Date, notes: String?) async throws
}

// MARK: - Errors

enum TasksError: LocalizedError {
    case scopeMissing
    case networkError(Error)
    case apiError(Int, String)

    var errorDescription: String? {
        switch self {
        case .scopeMissing:
            return "Google Tasks access not authorized. Reconnect Google in Settings to enable Tasks."
        case .networkError(let underlying):
            return "Network error: \(underlying.localizedDescription)"
        case .apiError(let code, let message):
            return "Google Tasks API error \(code): \(message)"
        }
    }
}

// MARK: - Service

@MainActor
final class TasksService: TasksServiceProtocol {
    private static let baseURL = "https://tasks.googleapis.com/tasks/v1"
    static let tasksScopeKey = "googleHasTasksScope"

    let oauth: OAuthManager

    init(oauth: OAuthManager) {
        self.oauth = oauth
    }

    var isAvailable: Bool {
        oauth.isAuthorized && UserDefaults.standard.bool(forKey: Self.tasksScopeKey)
    }

    func createTask(title: String, dueDate: Date, notes: String?) async throws {
        let token = try await oauth.validAccessToken()
        let url = URL(string: "\(Self.baseURL)/lists/@default/tasks")!

        // Google Tasks API requires RFC 3339 format for due dates.
        // Tasks due at end-of-day use the full datetime already set on event.start.
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
        let dueDateStr = fmt.string(from: dueDate)

        var body: [String: Any] = [
            "title": title,
            "due": dueDateStr
        ]
        if let notes { body["notes"] = notes }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            throw TasksError.apiError(0, "Failed to encode task body")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw TasksError.networkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TasksError.networkError(URLError(.badServerResponse))
        }

        if http.statusCode == 403 {
            throw TasksError.scopeMissing
        }

        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw TasksError.apiError(http.statusCode, msg)
        }
    }
}
