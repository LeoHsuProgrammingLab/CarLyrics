import Foundation
import CryptoKit
import AuthenticationServices
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class SpotifyAuthManager: NSObject, ObservableObject {
    public static let redirectURI = "carlyrics://callback"
    public static let redirectScheme = "carlyrics"
    private static let scopes = "user-read-currently-playing user-read-playback-state user-library-read user-read-recently-played"

    private enum Keys {
        static let clientID = "spotify_client_id"
        static let accessToken = "spotify_access_token"
        static let refreshToken = "spotify_refresh_token"
        static let expiryTimestamp = "spotify_token_expiry"
    }

    @Published public var clientID: String {
        didSet {
            let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            KeychainHelper.save(trimmed, forKey: Keys.clientID)
        }
    }

    @Published public private(set) var isAuthenticated: Bool = false
    @Published public private(set) var isAuthorizing: Bool = false
    @Published public var authErrorMessage: String?

    private var webAuthSession: ASWebAuthenticationSession?
    private var pendingCodeVerifier: String?

    public override init() {
        let savedID = KeychainHelper.read(forKey: Keys.clientID) ?? ""
        let plistID = (Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String) ?? ""
        self.clientID = !savedID.isEmpty ? savedID : plistID
        super.init()
        self.isAuthenticated = !(KeychainHelper.read(forKey: Keys.refreshToken) ?? "").isEmpty
            || !(KeychainHelper.read(forKey: Keys.accessToken) ?? "").isEmpty
    }

    public func startPKCELogin() {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            authErrorMessage = "Enter your Spotify Client ID in Settings first."
            return
        }

        authErrorMessage = nil
        isAuthorizing = true

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = UUID().uuidString
        pendingCodeVerifier = verifier

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: Self.scopes)
        ]

        guard let authURL = components.url else {
            isAuthorizing = false
            authErrorMessage = "Failed to build Spotify authorization URL."
            return
        }

        let session = ASWebAuthenticationSession(
            url: authURL,
            callbackURLScheme: Self.redirectScheme
        ) { [weak self] callbackURL, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAuthorizing = false
                if let error {
                    if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.authErrorMessage = "Spotify login error: \(error.localizedDescription)"
                    }
                    return
                }
                guard let callbackURL else {
                    self.authErrorMessage = "Missing callback URL from Spotify."
                    return
                }
                await self.handleCallbackURL(callbackURL)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.webAuthSession = session
        session.start()
    }

    public func handleCallbackURL(_ url: URL) async {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            return
        }
        if let err = items.first(where: { $0.name == "error" })?.value {
            authErrorMessage = "Spotify denied access: \(err)"
            return
        }
        guard let code = items.first(where: { $0.name == "code" })?.value,
              let verifier = pendingCodeVerifier else {
            return
        }
        pendingCodeVerifier = nil
        await exchangeCodeForTokens(code: code, verifier: verifier)
    }

    public func validAccessToken(forceRefresh: Bool = false) async -> String? {
        let now = Date().timeIntervalSince1970
        let expiry = Double(KeychainHelper.read(forKey: Keys.expiryTimestamp) ?? "0") ?? 0

        if !forceRefresh,
           let token = KeychainHelper.read(forKey: Keys.accessToken),
           !token.isEmpty,
           now + 60 < expiry {
            return token
        }

        return await refreshAccessToken()
    }

    public func logout() {
        KeychainHelper.delete(forKey: Keys.accessToken)
        KeychainHelper.delete(forKey: Keys.refreshToken)
        KeychainHelper.delete(forKey: Keys.expiryTimestamp)
        isAuthenticated = false
    }

    // MARK: - Token Endpoints

    private struct TokenResponse: Decodable {
        let access_token: String
        let token_type: String?
        let expires_in: Int
        let refresh_token: String?
    }

    private func exchangeCodeForTokens(code: String, verifier: String) async {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = [
            "client_id": trimmedClientID,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "code_verifier": verifier
        ]

        do {
            let response = try await postTokenRequest(params: body)
            persistTokens(response)
            isAuthenticated = true
            authErrorMessage = nil
        } catch {
            authErrorMessage = "Token exchange failed: \(error.localizedDescription)"
        }
    }

    private func refreshAccessToken() async -> String? {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty,
              let refreshToken = KeychainHelper.read(forKey: Keys.refreshToken),
              !refreshToken.isEmpty else {
            isAuthenticated = false
            return nil
        }

        let body = [
            "client_id": trimmedClientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]

        do {
            let response = try await postTokenRequest(params: body)
            persistTokens(response)
            isAuthenticated = true
            return response.access_token
        } catch {
            authErrorMessage = "Session expired — please reconnect Spotify."
            return nil
        }
    }

    private func postTokenRequest(params: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 12

        var comp = URLComponents()
        comp.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = comp.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw NSError(domain: "SpotifyAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func persistTokens(_ tokenResponse: TokenResponse) {
        KeychainHelper.save(tokenResponse.access_token, forKey: Keys.accessToken)
        if let refresh = tokenResponse.refresh_token, !refresh.isEmpty {
            KeychainHelper.save(refresh, forKey: Keys.refreshToken)
        }
        let expiry = Date().timeIntervalSince1970 + Double(tokenResponse.expires_in)
        KeychainHelper.save(String(expiry), forKey: Keys.expiryTimestamp)
    }

    // MARK: - PKCE Helpers

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension SpotifyAuthManager: ASWebAuthenticationPresentationContextProviding {
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return window
        }
        if let scene = scenes.first {
            return ASPresentationAnchor(windowScene: scene)
        }
        #endif
        return ASPresentationAnchor()
    }
}
