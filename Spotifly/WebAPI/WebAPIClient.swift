//
//  WebAPIClient.swift
//  Spotifly
//
//  Search and the top tracks and artists on the public Web API, with the listener's own app.
//

import Foundation

/// Reads `api.spotify.com` with the token of the listener's own app (`WebAPIAccount`), never the
/// keymaster token.
///
/// What a Personal-tier app gets, measured on 2026-12-22 with Ralph's dashboard app: at most ten
/// results per type and request (eleven answers 400 "Invalid limit"), more with `offset`. One
/// request can ask for every type at once. Without a market a track names no playability, so
/// every request names `from_token`, which takes the `user-read-private` scope; asked without
/// it, search answers 403 "Insufficient client scope". A result can be the
/// recording that plays in place of a saved one, as it can from pathfinder ("The Letter":
/// `7FcObTmCbQYyC8qzlTL2SE`).
nonisolated struct WebAPIClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let baseURL = URL(string: "https://api.spotify.com/v1/")!
    /// The most a Personal-tier app may ask for per type and request.
    static let pageLimit = 10

    private let token: @Sendable () async throws -> String
    /// After a 401 for the token given: a refreshed one. Nil asks once only.
    private let refreshedToken: (@Sendable (String) async throws -> String)?
    private let transport: Transport

    init(
        token: @escaping @Sendable () async throws -> String,
        refreshedToken: (@Sendable (String) async throws -> String)? = nil,
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
    ) {
        self.token = token
        self.refreshedToken = refreshedToken
        self.transport = transport
    }

    /// The client for the listener's own app, if they connected one.
    @MainActor static var ifSetUp: WebAPIClient? {
        let account = WebAPIAccount.shared
        guard account.isSetUp else { return nil }
        return WebAPIClient(
            token: { try await account.accessToken() },
            refreshedToken: { try await account.refreshNow(replacing: $0) },
        )
    }

    /// One page of each kind in `types`, `pageLimit` results from `offset`.
    func search(_ query: String, types: [SearchKind], offset: Int = 0) async throws -> WebAPISearchResponse {
        try await get("search", [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: types.map(\.webAPIType).joined(separator: ",")),
            URLQueryItem(name: "market", value: "from_token"),
            URLQueryItem(name: "limit", value: String(Self.pageLimit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ])
    }

    func topTracks(range: TopContentRange, limit: Int) async throws -> WebAPIPage<WebAPITrack> {
        try await get("me/top/tracks", [
            URLQueryItem(name: "time_range", value: range.webAPIValue),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    func topArtists(range: TopContentRange, limit: Int) async throws -> WebAPIPage<WebAPIArtist> {
        try await get("me/top/artists", [
            URLQueryItem(name: "time_range", value: range.webAPIValue),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// The account the token is for, by its username.
    func me() async throws -> String {
        struct Me: Decodable {
            let id: String
        }
        return try await (get("me", []) as Me).id
    }

    private func get<Response: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> Response {
        var components = URLComponents(url: Self.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        // URLComponents leaves "+" as it is, and Spotify reads it as a space: "c++" would be "c".
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let url = components.url!
        debugLog("WebAPIClient", "[GET] \(url.absoluteString)")

        let first = try await token()
        var (data, status) = try await send(url, token: first)
        if status == 401, let refreshedToken {
            (data, status) = try await send(url, token: refreshedToken(first))
        }
        guard status == 200 else {
            let detail = String(decoding: data.prefix(300), as: UTF8.self)
            debugLog("WebAPIClient", "\(path) failed (HTTP \(status)): \(detail)")
            throw status == 429 ? WebAPIError.rateLimited : WebAPIError.requestFailed(status, detail)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func send(_ url: URL, token: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport(request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? -1)
    }
}

nonisolated enum WebAPIError: Error, LocalizedError, Equatable {
    case notSetUp
    /// Pathfinder refused a search: the listener needs their own app (Settings → General).
    case needsOwnApp
    case cancelled
    /// The grant is for another account than the one signed in to the app.
    case otherAccount
    /// The refresh token was refused; the listener signs in again.
    case signInAgain
    case rateLimited
    case requestFailed(Int, String)

    var errorDescription: String? {
        switch self {
        case .notSetUp: String(localized: "webapi.error.not_set_up")
        case .needsOwnApp: String(localized: "webapi.error.needs_own_app")
        case .cancelled: String(localized: "webapi.error.cancelled")
        case .otherAccount: String(localized: "webapi.error.other_account")
        case .signInAgain: String(localized: "webapi.error.sign_in_again")
        case .rateLimited: String(localized: "webapi.error.rate_limited")
        case let .requestFailed(status, detail): "Spotify rejected the request (HTTP \(status)): \(detail)"
        }
    }
}

extension SearchKind {
    nonisolated var webAPIType: String {
        switch self {
        case .tracks: "track"
        case .albums: "album"
        case .artists: "artist"
        case .playlists: "playlist"
        }
    }
}

extension TopContentRange {
    /// `short_term`, `medium_term` or `long_term`.
    nonisolated var webAPIValue: String {
        switch self {
        case .short: "short_term"
        case .mid: "medium_term"
        case .long: "long_term"
        }
    }
}
