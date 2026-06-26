import Foundation

protocol ModelProvider: Sendable {
    var name: String { get }
    func complete(messages: [ChatMessage]) async throws -> String
}

struct ChatMessage: Sendable {
    enum Role: Sendable { case user, assistant, system }
    let role: Role
    let content: String
}
