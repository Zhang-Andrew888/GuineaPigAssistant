import Foundation

// Core AI framework (WWDC 2026) loads .aimodel bundles via CoreAILanguageModel.
// This provider is a shell — it will activate once the user places a .aimodel
// in CoreAI/Models/ and the CoreAI framework ships in the stable SDK.
//
// Usage when ready:
//   import CoreAI
//   let model = try CoreAILanguageModel(contentsOf: modelURL)
//   let session = LanguageModelSession(model: model)

final class CoreAIProvider: ModelProvider, @unchecked Sendable {
    let name = "Custom Model (Core AI)"

    static func isAvailable() -> Bool {
        modelURL != nil
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        throw ProviderError.notConfigured
    }

    private static var modelURL: URL? {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: nil, withExtension: "aimodel", subdirectory: "CoreAI/Models"),
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first
                .map { $0.appendingPathComponent("GuineaPigAssistant/CoreAI/Models") }
                .flatMap { dir in
                    try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                        .first(where: { $0.pathExtension == "aimodel" })
                }
        ]
        return candidates.compactMap { $0 }.first
    }

    enum ProviderError: LocalizedError {
        case notConfigured
        var errorDescription: String? {
            "Core AI model not configured. Convert a model to .aimodel format and place it in CoreAI/Models/."
        }
    }
}
