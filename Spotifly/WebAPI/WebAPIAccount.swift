//
//  WebAPIAccount.swift
//  Spotifly
//
//  The listener's own Web API app: its client id, its grant, and the token it hands out.
//

import AppKit
import AuthenticationServices
import Foundation

/// The grant for the Web API app the listener registered themselves, which serves search and
/// the top tracks and artists once pathfinder no longer does (`plans/open/move-off-pathfinder.md`).
///
/// **A second grant, on purpose kept apart from the first.** The keymaster grant
/// (`KeymasterSession`) is the desktop client's and signs everything else. That token must
/// never reach `api.spotify.com`, which answers it with 429; this one is the only token sent
/// there. Both must name the same account, which `signIn` checks.
///
/// The sign-in is a PKCE grant in an `ASWebAuthenticationSession` with the callback
/// `de.rvdh.spotifly://callback`, the address the dashboard app lists. The session catches the
/// callback itself, so no other copy of the app gets it, and it needs no local server. The
/// tokens live in the keychain; a refresh token Spotify refuses (it lives 180 days) means
/// signing in again, not an error.
@MainActor
@Observable
final class WebAPIAccount {
    static let shared = WebAPIAccount()

    static let redirectURI = "de.rvdh.spotifly://callback"
    static let dashboardURL = URL(string: "https://developer.spotify.com/dashboard")!
    /// `user-read-private` lets search name the account's market (`market=from_token`), without
    /// which a track carries no playability; `user-top-read` is the top tracks and artists.
    static let scopes = ["user-read-private", "user-top-read"]

    private(set) var tokens: WebAPITokens?
    /// The last sign-in's failure, in words for the settings.
    private(set) var failure: String?
    private(set) var isSigningIn = false

    @ObservationIgnored private var refreshTask: Task<WebAPITokens, Error>?
    @ObservationIgnored private let store: WebAPITokenStoring
    @ObservationIgnored private let refresher: @Sendable (WebAPITokens) async throws -> WebAPITokens

    init(
        store: WebAPITokenStoring = WebAPIKeychainStore(),
        refresher: @escaping @Sendable (WebAPITokens) async throws -> WebAPITokens = WebAPIAccount.refresh,
    ) {
        self.store = store
        self.refresher = refresher
        tokens = store.load()
    }

    var isSetUp: Bool {
        tokens != nil
    }

    /// 32 hex characters, as the dashboard shows a client id.
    static func isClientId(_ text: String) -> Bool {
        text.count == 32 && text.allSatisfy(\.isHexDigit)
    }

    // MARK: - Sign in and out

    /// Runs the grant for `clientId` and keeps it, if it is for the account signed in to the app.
    func signIn(clientId: String) async {
        let clientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isClientId(clientId) else {
            failure = String(localized: "webapi.error.client_id")
            return
        }
        isSigningIn = true
        failure = nil
        defer { isSigningIn = false }

        do {
            let granted = try await Self.authorize(clientId: clientId)
            let me = try await WebAPIClient(token: { granted.accessToken }).me()
            guard let username = await KeymasterSession.shared.username, me == username else {
                throw WebAPIError.otherAccount
            }
            try store.save(granted)
            tokens = granted
        } catch WebAPIError.cancelled {
            // Closing the sheet is not a failure.
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Forgets the grant. Search and top content go back to pathfinder.
    func signOut() {
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        store.clear()
    }

    // MARK: - The token

    /// A token good for a while, refreshed first when it is close to expiring. Concurrent callers
    /// share one refresh, since Spotify may rotate the refresh token and only one may win.
    func accessToken(now: Date = Date()) async throws -> String {
        guard let current = tokens else { throw WebAPIError.notSetUp }
        guard current.expiresAt.timeIntervalSince(now) < KeymasterTokens.refreshBuffer else {
            return current.accessToken
        }
        return try await refreshed(from: current).accessToken
    }

    /// Refreshes now, as after a 401, whatever the expiry says.
    func refreshNow() async throws -> String {
        guard let current = tokens else { throw WebAPIError.notSetUp }
        return try await refreshed(from: current).accessToken
    }

    private func refreshed(from current: WebAPITokens) async throws -> WebAPITokens {
        if let refreshTask {
            return try await refreshTask.value
        }
        let refresher = refresher
        let task = Task { try await refresher(current) }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let fresh = try await task.value
            // Signed out while the refresh ran: the result belongs to a grant that is gone.
            guard tokens?.clientId == current.clientId else { throw WebAPIError.notSetUp }
            try store.save(fresh)
            tokens = fresh
            return fresh
        } catch KeymasterAuthError.grantRevoked {
            signOut()
            failure = String(localized: "webapi.error.sign_in_again")
            throw WebAPIError.signInAgain
        }
    }

    // MARK: - The grant

    private static func authorize(clientId: String) async throws -> WebAPITokens {
        let verifier = PKCE.codeVerifier()
        let state = PKCE.randomState()
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: PKCE.codeChallenge(for: verifier)),
        ]
        let callback = try await AuthenticationSession().run(url: components.url!, scheme: "de.rvdh.spotifly")
        guard let returned = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
            throw KeymasterAuthError.noAuthorizationCode
        }
        let code = try KeymasterAuth.authorizationCode(from: returned, expectedState: state)
        let tokens = try await postToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientId,
            "code_verifier": verifier,
        ], fallbackRefreshToken: nil)
        return WebAPITokens(clientId: clientId, tokens: tokens)
    }

    nonisolated static func refresh(_ current: WebAPITokens) async throws -> WebAPITokens {
        let tokens = try await postToken([
            "grant_type": "refresh_token",
            "refresh_token": current.refreshToken,
            "client_id": current.clientId,
        ], fallbackRefreshToken: current.refreshToken)
        return WebAPITokens(clientId: current.clientId, tokens: tokens)
    }

    /// The token endpoint is the keymaster grant's, and so are its answers and its failures.
    private nonisolated static func postToken(_ parameters: [String: String], fallbackRefreshToken: String?) async throws -> KeymasterTokens {
        let endpoint = URL(string: "https://accounts.spotify.com/api/token")!
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = KeymasterAuth.formURLEncoded(parameters)
        debugLog("WebAPIAccount", "[POST] \(endpoint.absoluteString)")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else {
            throw KeymasterAuth.tokenFailure(status: status, body: data)
        }
        return try KeymasterAuth.parseTokenResponse(data, fallbackRefreshToken: fallbackRefreshToken)
    }
}

/// The grant's tokens, with the client id they belong to: a refresh must name the same one.
nonisolated struct WebAPITokens: Sendable, Equatable, Codable {
    let clientId: String
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date

    init(clientId: String, accessToken: String, refreshToken: String, expiresAt: Date) {
        self.clientId = clientId
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    init(clientId: String, tokens: KeymasterTokens) {
        self.init(clientId: clientId, accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, expiresAt: tokens.expiresAt)
    }
}

nonisolated protocol WebAPITokenStoring: Sendable {
    func load() -> WebAPITokens?
    func save(_ tokens: WebAPITokens) throws
    func clear()
}

nonisolated struct WebAPIKeychainStore: WebAPITokenStoring {
    func load() -> WebAPITokens? {
        KeychainManager.loadWebAPITokens()
    }

    func save(_ tokens: WebAPITokens) throws {
        try KeychainManager.saveWebAPITokens(tokens)
    }

    func clear() {
        KeychainManager.clearWebAPITokens()
    }
}

/// Runs one `ASWebAuthenticationSession` and hands back the callback it caught.
private final class AuthenticationSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func run(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { @Sendable callback, error in
                // Sendable: the session may call this off the main actor, where a closure
                // isolated to it would trap.
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: WebAPIError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? WebAPIError.cancelled)
                }
            }
            session.presentationContextProvider = self
            // Safari's cookies: a listener signed in to Spotify there is not asked again.
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }
    }

    func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}
