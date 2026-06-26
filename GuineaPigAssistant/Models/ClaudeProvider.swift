import Foundation

final class ClaudeProvider: ModelProvider, @unchecked Sendable {
    let name = "Claude (Cloud)"

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let model = "claude-sonnet-4-6"
    private static let maxTokens = 1024

    private let apiKey: String

    init(apiKey: String) {
        self.apiKey = apiKey
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body = RequestBody(
            model: Self.model,
            maxTokens: Self.maxTokens,
            system: messages.first(where: { $0.role == .system })?.content,
            messages: messages
                .filter { $0.role != .system }
                .map { MessageParam(role: $0.role == .user ? "user" : "assistant", content: $0.content) }
        )
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClaudeError.invalidResponse
        }
        guard http.statusCode == 200 else {
            let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error.message
            throw ClaudeError.apiError(http.statusCode, message ?? "Unknown error")
        }

        let decoded = try JSONDecoder().decode(MessageResponse.self, from: data)
        guard let text = decoded.content.first(where: { $0.type == "text" })?.text else {
            throw ClaudeError.emptyResponse
        }
        return text
    }

    enum ClaudeError: LocalizedError {
        case missingAPIKey
        case invalidResponse
        case emptyResponse
        case apiError(Int, String)

        var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "No Claude API key found. Add one in Settings."
            case .invalidResponse:
                return "Received an invalid response from the Claude API."
            case .emptyResponse:
                return "Claude returned an empty response."
            case .apiError(let code, let message):
                return "Claude API error \(code): \(message)"
            }
        }
    }
}

// MARK: - Codable request/response types

private struct RequestBody: Encodable {
    let model: String
    let maxTokens: Int
    let system: String?
    let messages: [MessageParam]

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case system
        case messages
    }
}

private struct MessageParam: Encodable {
    let role: String
    let content: String
}

private struct MessageResponse: Decodable {
    let content: [ContentBlock]
}

private struct ContentBlock: Decodable {
    let type: String
    let text: String?
}

private struct ErrorResponse: Decodable {
    let error: APIError
}

private struct APIError: Decodable {
    let message: String
}
