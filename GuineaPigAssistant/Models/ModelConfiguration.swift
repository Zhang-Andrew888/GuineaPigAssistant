import Foundation
import Observation

@Observable
final class ModelConfiguration {
    enum Provider: String, CaseIterable {
        case claude
        case foundationModels
        case coreAI

        var displayName: String {
            switch self {
            case .claude: return "Claude (Cloud)"
            case .foundationModels: return "Apple Intelligence"
            case .coreAI: return "Custom Model (Core AI)"
            }
        }
    }

    static let shared = ModelConfiguration()

    var activeProvider: Provider {
        didSet {
            UserDefaults.standard.set(activeProvider.rawValue, forKey: "activeProvider")
        }
    }

    private init() {
        let stored = UserDefaults.standard.string(forKey: "activeProvider") ?? ""
        if let saved = Provider(rawValue: stored) {
            activeProvider = saved
        } else {
            // Default to Apple Intelligence if available, else Claude
            activeProvider = FoundationModelsProvider.isAvailable() ? .foundationModels : .claude
        }
    }
}
