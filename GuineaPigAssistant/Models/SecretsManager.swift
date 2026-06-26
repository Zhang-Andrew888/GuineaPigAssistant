import Foundation
import Security

enum SecretsManager {
    private static let service = "com.andrewz.GuineaPigAssistant"

    enum Key: String {
        case claudeAPIKey
        case googleClientID
        case googleClientSecret
        case googleAccessToken
        case googleRefreshToken
        case googleTokenExpiry
    }

    static func set(_ value: String, for key: Key) throws {
        let data = Data(value.utf8)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key.rawValue
        ]
        SecItemDelete(query as CFDictionary)
        let attrs: [CFString: Any] = query.merging([kSecValueData: data]) { $1 }
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.writeFailed(status)
        }
    }

    static func get(_ key: Key) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key.rawValue,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: Key) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }

    enum KeychainError: LocalizedError {
        case writeFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .writeFailed(let status):
                return "Keychain write failed with status \(status)."
            }
        }
    }
}
