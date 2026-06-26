import CoreML
import Foundation

final class CoreMLProvider: ModelProvider, @unchecked Sendable {
    let name = "Gemma 2B (Local)"

    private let model: MLModel

    private init(model: MLModel) {
        self.model = model
    }

    static func isAvailable() -> Bool {
        modelURL != nil
    }

    static func load() async throws -> CoreMLProvider {
        guard let url = modelURL else {
            throw ModelError.notFound
        }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let model = try await Task.detached(priority: .userInitiated) {
            try MLModel(contentsOf: url, configuration: config)
        }.value
        return CoreMLProvider(model: model)
    }

    func complete(messages: [ChatMessage]) async throws -> String {
        // Tokenizer + generation loop required — implement once Gemma2B.mlpackage is available
        throw ModelError.inferenceNotConfigured
    }

    private static var modelURL: URL? {
        if let bundled = Bundle.main.url(
            forResource: "Gemma2B",
            withExtension: "mlpackage",
            subdirectory: "CoreML/Models"
        ) {
            return bundled
        }
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        let local = appSupport
            .appendingPathComponent("GuineaPigAssistant/CoreML/Models/Gemma2B.mlpackage")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    enum ModelError: LocalizedError {
        case notFound
        case inferenceNotConfigured

        var errorDescription: String? {
            switch self {
            case .notFound:
                return "Gemma2B.mlpackage not found. Place it in CoreML/Models/ or Application Support."
            case .inferenceNotConfigured:
                return "Local inference requires tokenizer integration. See CoreMLProvider.complete() for details."
            }
        }
    }
}
