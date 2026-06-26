import AuthenticationServices
import CryptoKit
import Foundation

@MainActor
final class OAuthManager: NSObject {
    private static let authBaseURL  = "https://accounts.google.com/o/oauth2/v2/auth"
    private static let tokenURL     = URL(string: "https://oauth2.googleapis.com/token")!
    private static let redirectScheme = GoogleCredentials.reversedClientID
    private static let redirectURI    = "\(GoogleCredentials.reversedClientID):/oauth2callback"
    private static let scope = "https://www.googleapis.com/auth/calendar https://www.googleapis.com/auth/tasks"

    private var activeAuthSession: ASWebAuthenticationSession?

    static var areCredentialsBundled: Bool {
        !GoogleCredentials.clientID.hasPrefix("YOUR_")
    }

    var isAuthorized: Bool {
        SecretsManager.get(.googleRefreshToken) != nil
    }

    // Opens the Google sign-in browser, exchanges the code with PKCE, stores tokens in Keychain.
    func authorize() async throws {
        guard Self.areCredentialsBundled else { throw OAuthError.missingCredentials }

        let verifier  = pkceVerifier()
        let challenge = pkceChallenge(from: verifier)

        var components = URLComponents(string: Self.authBaseURL)!
        components.queryItems = [
            URLQueryItem(name: "client_id",             value: GoogleCredentials.clientID),
            URLQueryItem(name: "redirect_uri",          value: Self.redirectURI),
            URLQueryItem(name: "response_type",         value: "code"),
            URLQueryItem(name: "scope",                 value: Self.scope),
            URLQueryItem(name: "access_type",           value: "offline"),
            URLQueryItem(name: "prompt",                value: "consent"),
            URLQueryItem(name: "code_challenge",        value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let authURL = components.url else { throw OAuthError.invalidURL }

        let code = try await openBrowserAndGetCode(authURL: authURL)
        try await exchangeCode(code, verifier: verifier)
    }

    // Returns a valid access token, refreshing via the refresh token if needed.
    func validAccessToken() async throws -> String {
        if let token    = SecretsManager.get(.googleAccessToken),
           let expiryStr = SecretsManager.get(.googleTokenExpiry),
           let expiry   = Double(expiryStr),
           Date().timeIntervalSince1970 < expiry - 60 {
            return token
        }
        return try await refreshAccessToken()
    }

    func signOut() {
        SecretsManager.delete(.googleAccessToken)
        SecretsManager.delete(.googleRefreshToken)
        SecretsManager.delete(.googleTokenExpiry)
        UserDefaults.standard.removeObject(forKey: TasksService.tasksScopeKey)
        activeAuthSession = nil
    }

    // MARK: - Private

    private func openBrowserAndGetCode(authURL: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Self.redirectScheme
            ) { callbackURL, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let callbackURL,
                      let code = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                          .queryItems?.first(where: { $0.name == "code" })?.value
                else {
                    continuation.resume(throwing: OAuthError.missingCode)
                    return
                }
                continuation.resume(returning: code)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            activeAuthSession = session
            session.start()
        }
    }

    private func exchangeCode(_ code: String, verifier: String) async throws {
        let params: [String: String] = [
            "code":          code,
            "client_id":     GoogleCredentials.clientID,
            "redirect_uri":  Self.redirectURI,
            "grant_type":    "authorization_code",
            "code_verifier": verifier,
        ]
        try await performTokenRequest(buildRequest(params: params))
    }

    private func refreshAccessToken() async throws -> String {
        guard let refreshToken = SecretsManager.get(.googleRefreshToken) else {
            throw OAuthError.notAuthorized
        }
        let params: [String: String] = [
            "refresh_token": refreshToken,
            "client_id":     GoogleCredentials.clientID,
            "grant_type":    "refresh_token",
        ]
        return try await performTokenRequest(buildRequest(params: params))
    }

    private func buildRequest(params: [String: String]) -> URLRequest {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&")
            .data(using: .utf8)
        return request
    }

    @discardableResult
    private func performTokenRequest(_ request: URLRequest) async throws -> String {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode(GoogleErrorResponse.self, from: data))?.errorDescription ?? "Unknown error"
            throw OAuthError.tokenRequestFailed(msg)
        }
        let tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        try SecretsManager.set(tokenResponse.accessToken, for: .googleAccessToken)
        if let refresh = tokenResponse.refreshToken {
            try SecretsManager.set(refresh, for: .googleRefreshToken)
            // A new refresh token means we went through the full consent flow with all requested scopes.
            UserDefaults.standard.set(true, forKey: TasksService.tasksScopeKey)
        }
        let expiry = Date().timeIntervalSince1970 + Double(tokenResponse.expiresIn)
        try SecretsManager.set(String(expiry), for: .googleTokenExpiry)
        return tokenResponse.accessToken
    }

    // MARK: - PKCE

    private func pkceVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func pkceChallenge(from verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Errors

    enum OAuthError: LocalizedError {
        case missingCredentials
        case invalidURL
        case missingCode
        case tokenRequestFailed(String)
        case notAuthorized

        var errorDescription: String? {
            switch self {
            case .missingCredentials:
                return "Google credentials not configured. Fill in GoogleCredentials.swift and rebuild."
            case .invalidURL:
                return "Could not build the Google authorization URL."
            case .missingCode:
                return "No authorization code returned by Google."
            case .tokenRequestFailed(let detail):
                return "Token request failed: \(detail)"
            case .notAuthorized:
                return "Not signed in to Google. Connect via Settings first."
            }
        }
    }
}

// MARK: - ASWebAuthenticationPresentationContextProviding

extension OAuthManager: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
        }
    }
}

// MARK: - Private Decodable types

private struct TokenResponse: Decodable {
    let accessToken:  String
    let refreshToken: String?
    let expiresIn:    Int

    enum CodingKeys: String, CodingKey {
        case accessToken  = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn    = "expires_in"
    }
}

private struct GoogleErrorResponse: Decodable {
    let error: String
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}
