//
//  WebAPITests.swift
//  SpotiflyTests
//
//  Search and the top tracks and artists on the listener's own Web API app.
//

import Foundation
@testable import Spotifly
import Testing

/// A real `/v1/search?q=daft punk` answer for each type, `market=DE`, `limit=10`, with
/// Ralph's dashboard app on 2026-12-22. Cut to the first item of each type, and for playlists
/// to the first (a `null`, as Spotify sent it) and the one Daft Punk's account owns; every
/// `available_markets` list is dropped. Nothing else is changed.
private let searchJSON = #"""
{"tracks":{"href":"https://api.spotify.com/v1/search?offset=0&limit=10&query=daft%20punk&type=track&market=DE","limit":10,"next":"https://api.spotify.com/v1/search?offset=10&limit=10&query=daft%20punk&type=track&market=DE","offset":0,"previous":null,"total":18,"items":[{"album":{"album_type":"album","artists":[{"external_urls":{"spotify":"https://open.spotify.com/artist/4tZwfgrHOc3mvqYlEYSvVi"},"href":"https://api.spotify.com/v1/artists/4tZwfgrHOc3mvqYlEYSvVi","id":"4tZwfgrHOc3mvqYlEYSvVi","name":"Daft Punk","type":"artist","uri":"spotify:artist:4tZwfgrHOc3mvqYlEYSvVi"}],"external_urls":{"spotify":"https://open.spotify.com/album/2noRn2Aes5aoNVsU6iWThc"},"href":"https://api.spotify.com/v1/albums/2noRn2Aes5aoNVsU6iWThc","id":"2noRn2Aes5aoNVsU6iWThc","images":[{"height":640,"width":640,"url":"https://i.scdn.co/image/ab67616d0000b2731e81bff9807a9e629fce5ade"},{"height":300,"width":300,"url":"https://i.scdn.co/image/ab67616d00001e021e81bff9807a9e629fce5ade"},{"height":64,"width":64,"url":"https://i.scdn.co/image/ab67616d000048511e81bff9807a9e629fce5ade"}],"is_playable":true,"name":"Discovery","release_date":"2001-03-12","release_date_precision":"day","total_tracks":14,"type":"album","uri":"spotify:album:2noRn2Aes5aoNVsU6iWThc"},"artists":[{"external_urls":{"spotify":"https://open.spotify.com/artist/4tZwfgrHOc3mvqYlEYSvVi"},"href":"https://api.spotify.com/v1/artists/4tZwfgrHOc3mvqYlEYSvVi","id":"4tZwfgrHOc3mvqYlEYSvVi","name":"Daft Punk","type":"artist","uri":"spotify:artist:4tZwfgrHOc3mvqYlEYSvVi"}],"disc_number":1,"duration_ms":320357,"explicit":false,"external_ids":{"isrc":"GBDUW0000053"},"external_urls":{"spotify":"https://open.spotify.com/track/0DiWol3AO6WpXZgp0goxAV"},"href":"https://api.spotify.com/v1/tracks/0DiWol3AO6WpXZgp0goxAV","id":"0DiWol3AO6WpXZgp0goxAV","is_local":false,"is_playable":true,"name":"One More Time","track_number":1,"type":"track","uri":"spotify:track:0DiWol3AO6WpXZgp0goxAV"}]},"albums":{"href":"https://api.spotify.com/v1/search?offset=0&limit=10&query=daft%20punk&type=album&market=DE","limit":10,"next":"https://api.spotify.com/v1/search?offset=10&limit=10&query=daft%20punk&type=album&market=DE","offset":0,"previous":null,"total":194,"items":[{"album_type":"album","total_tracks":13,"is_playable":true,"external_urls":{"spotify":"https://open.spotify.com/album/4m2880jivSbbyEGAKfITCa"},"href":"https://api.spotify.com/v1/albums/4m2880jivSbbyEGAKfITCa","id":"4m2880jivSbbyEGAKfITCa","images":[{"height":640,"url":"https://i.scdn.co/image/ab67616d0000b2739b9b36b0e22870b9f542d937","width":640},{"height":300,"url":"https://i.scdn.co/image/ab67616d00001e029b9b36b0e22870b9f542d937","width":300},{"height":64,"url":"https://i.scdn.co/image/ab67616d000048519b9b36b0e22870b9f542d937","width":64}],"name":"Random Access Memories","release_date":"2013-05-20","release_date_precision":"day","type":"album","uri":"spotify:album:4m2880jivSbbyEGAKfITCa","artists":[{"external_urls":{"spotify":"https://open.spotify.com/artist/4tZwfgrHOc3mvqYlEYSvVi"},"href":"https://api.spotify.com/v1/artists/4tZwfgrHOc3mvqYlEYSvVi","id":"4tZwfgrHOc3mvqYlEYSvVi","name":"Daft Punk","type":"artist","uri":"spotify:artist:4tZwfgrHOc3mvqYlEYSvVi"}]}]},"artists":{"href":"https://api.spotify.com/v1/search?offset=0&limit=10&query=daft%20punk&type=artist&market=DE","limit":10,"next":"https://api.spotify.com/v1/search?offset=10&limit=10&query=daft%20punk&type=artist&market=DE","offset":0,"previous":null,"total":116,"items":[{"external_urls":{"spotify":"https://open.spotify.com/artist/4tZwfgrHOc3mvqYlEYSvVi"},"href":"https://api.spotify.com/v1/artists/4tZwfgrHOc3mvqYlEYSvVi","id":"4tZwfgrHOc3mvqYlEYSvVi","images":[{"url":"https://i.scdn.co/image/ab6761610000e5ebd3aa7cc0e419b6c459b08e8e","height":640,"width":640},{"url":"https://i.scdn.co/image/ab67616100005174d3aa7cc0e419b6c459b08e8e","height":320,"width":320},{"url":"https://i.scdn.co/image/ab6761610000f178d3aa7cc0e419b6c459b08e8e","height":160,"width":160}],"name":"Daft Punk","type":"artist","uri":"spotify:artist:4tZwfgrHOc3mvqYlEYSvVi"}]},"playlists":{"href":"https://api.spotify.com/v1/search?offset=0&limit=10&query=daft%20punk&type=playlist&market=DE","limit":10,"next":"https://api.spotify.com/v1/search?offset=10&limit=10&query=daft%20punk&type=playlist&market=DE","offset":0,"previous":null,"total":200,"items":[null,{"collaborative":false,"description":"Daft Punk (1993 - 2021): listen to their essential tracks - Get Lucky, One More Time, Around The World, Instant Crush, Veridis Quo, Technologic...","external_urls":{"spotify":"https://open.spotify.com/playlist/5FPvD2X2jBM782H8zGgjT3"},"href":"https://api.spotify.com/v1/playlists/5FPvD2X2jBM782H8zGgjT3","id":"5FPvD2X2jBM782H8zGgjT3","images":[{"height":null,"url":"https://image-cdn-ak.spotifycdn.com/image/ab67706c0000d72c1a9e1881b6ed0e9930899cfe","width":null}],"name":"Daft Punk Essentials","owner":{"display_name":"Daft Punk","external_urls":{"spotify":"https://open.spotify.com/user/3124gkyunqxrknhj3fq3qwqu5xum"},"href":"https://api.spotify.com/v1/users/3124gkyunqxrknhj3fq3qwqu5xum","id":"3124gkyunqxrknhj3fq3qwqu5xum","type":"user","uri":"spotify:user:3124gkyunqxrknhj3fq3qwqu5xum"},"primary_color":null,"public":true,"snapshot_id":"AAABNtG3mYDmn6KpdEFtCLe5mn071U3v","items":{"href":"https://api.spotify.com/v1/playlists/5FPvD2X2jBM782H8zGgjT3/items","total":49},"type":"playlist","uri":"spotify:playlist:5FPvD2X2jBM782H8zGgjT3"}]}}
"""#

/// A Web API client answered by `answer`, recording what it was asked.
private func webAPIClient(
    recording recorded: Recorder<URLRequest> = Recorder(),
    answer: @escaping @Sendable (URLRequest) -> (Int, String),
) -> WebAPIClient {
    WebAPIClient(token: { "wt" }, transport: { request in
        recorded.record(request)
        let (status, body) = answer(request)
        return (Data(body.utf8), httpResponse(status, url: request.url!))
    })
}

/// The search answer cut to one type, as a request for one type gets it.
private func searchJSON(only type: String) throws -> String {
    let all = try #require(JSONSerialization.jsonObject(with: Data(searchJSON.utf8)) as? [String: Any])
    let one = try JSONSerialization.data(withJSONObject: [type: all[type]!])
    return String(decoding: one, as: UTF8.self)
}

extension WebAPIMemoryStore {
    var tokens: WebAPITokens? {
        load()
    }
}

@MainActor
struct WebAPITests {
    // MARK: - Search

    @Test func `a search asks once for all four kinds and fills the store`() async throws {
        let store = AppStore()
        let recorded = Recorder<URLRequest>()
        let client = webAPIClient(recording: recorded) { _ in (200, searchJSON) }
        let service = try SearchService(store: store, webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))

        await service.search(query: "daft punk")

        #expect(recorded.values.count == 1)
        let query = try #require(recorded.values.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        #expect(Set(query.first { $0.name == "type" }?.value?.split(separator: ",").map(String.init) ?? []) == ["track", "album", "artist", "playlist"])
        #expect(query.contains(URLQueryItem(name: "market", value: "from_token")))
        #expect(query.contains(URLQueryItem(name: "limit", value: "10")))
        #expect(recorded.values.first?.value(forHTTPHeaderField: "Authorization") == "Bearer wt")

        let results = try #require(store.searchResults(for: "daft punk"))
        #expect(results.ids[.tracks] == ["0DiWol3AO6WpXZgp0goxAV"])
        #expect(results.ids[.albums] == ["4m2880jivSbbyEGAKfITCa"])
        #expect(results.ids[.artists] == ["4tZwfgrHOc3mvqYlEYSvVi"])
        #expect(results.ids[.playlists] == ["5FPvD2X2jBM782H8zGgjT3"])

        let track = try #require(store.tracks["0DiWol3AO6WpXZgp0goxAV"])
        #expect(track.name == "One More Time")
        #expect(track.artistName == "Daft Punk")
        #expect(track.playability == .playable)
        let album = try #require(store.albums["4m2880jivSbbyEGAKfITCa"])
        #expect(album.releaseDate == "2013-05-20")
        #expect(album.trackCount == 13)
        #expect(store.playlists["5FPvD2X2jBM782H8zGgjT3"]?.ownerName == "Daft Punk")
    }

    /// Fewer than ten came back of each kind here, so each list is marked as the last; the null
    /// playlist counts as sent, which is what paging goes by.
    @Test func `a short page is the last, and a null item still counts as sent`() async throws {
        let store = AppStore()
        let client = webAPIClient { _ in (200, searchJSON) }
        let service = try SearchService(store: store, webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))

        await service.search(query: "daft punk")

        let results = try #require(store.searchResults(for: "daft punk"))
        #expect(results.exhausted == Set(SearchKind.allCases))
    }

    @Test func `more results ask for one kind from the next offset`() async throws {
        let store = AppStore()
        let recorded = Recorder<URLRequest>()
        let tracksOnly = try searchJSON(only: "tracks")
        let client = webAPIClient(recording: recorded) { _ in (200, tracksOnly) }
        let service = try SearchService(store: store, webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))
        var results = SearchResults()
        results.append(Array(repeating: "0DiWol3AO6WpXZgp0goxAV", count: 10), to: .tracks, sent: 10, pageSize: 10)
        store.setSearchResults(results, for: "daft punk")

        try await service.loadMore(query: "daft punk", kind: .tracks)

        let query = try #require(recorded.values.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        #expect(query.contains(URLQueryItem(name: "type", value: "track")))
        #expect(query.contains(URLQueryItem(name: "offset", value: "10")))
    }

    @Test func `a plus in a search term is sent as a plus, not a space`() async throws {
        let recorded = Recorder<URLRequest>()
        let client = webAPIClient(recording: recorded) { _ in (200, "{}") }

        _ = try await client.search("c++", types: [.tracks])

        let url = try #require(recorded.values.first?.url?.absoluteString)
        #expect(url.contains("q=c%2B%2B"))
    }

    @Test func `a pathfinder refusal asks for the listener's own app`() async throws {
        let store = AppStore()
        let partner = partnerAPI { _ in (Data("{}".utf8), httpResponse(403)) }
        let service = try SearchService(store: store, partner: partner, webAPI: { nil }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))

        await service.search(query: "daft punk")

        #expect(store.searchFailure(for: "daft punk")?.message == WebAPIError.needsOwnApp.localizedDescription)
    }

    /// A search submitted while another runs was dropped, and the page then opened for the older.
    @Test func `a newer search runs beside an older one, whose page does not open`() async throws {
        let store = AppStore()
        let gate = MainActorGate()
        let asked = Recorder<URLRequest>()
        let client = WebAPIClient(token: { "wt" }, transport: { request in
            asked.record(request)
            if asked.values.count == 1 {
                await gate.wait()
            }
            return (Data(searchJSON.utf8), httpResponse(200, url: request.url!))
        })
        let service = try SearchService(store: store, webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))

        let older = Task { await service.search(query: "daft") }
        try await waitUntil { asked.values.count == 1 }
        let newerOpens = await service.search(query: "daft punk")
        gate.open()

        #expect(newerOpens)
        #expect(await older.value == false)
        #expect(store.searchResults(for: "daft punk") != nil)
    }

    /// The command-line tool searches beside the page.
    @Test func `the tool's search leaves the page and the recent searches alone`() async throws {
        let store = AppStore()
        let client = webAPIClient { _ in (200, searchJSON) }
        let service = try SearchService(store: store, webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))
        let matches = try await ToolAnswer.Match.all(in: service.results(for: "daft punk"), of: store, perKind: 5)

        #expect(matches == [
            .init(type: "track", uri: "spotify:track:0DiWol3AO6WpXZgp0goxAV", name: "One More Time", artist: "Daft Punk", album: "Discovery"),
            .init(type: "artist", uri: "spotify:artist:4tZwfgrHOc3mvqYlEYSvVi", name: "Daft Punk"),
            .init(type: "album", uri: "spotify:album:4m2880jivSbbyEGAKfITCa", name: "Random Access Memories", artist: "Daft Punk", year: "2013"),
            .init(type: "playlist", uri: "spotify:playlist:5FPvD2X2jBM782H8zGgjT3", name: "Daft Punk Essentials", owner: "Daft Punk"),
        ])
        #expect(store.searchResultsByQuery.isEmpty)
        #expect(service.recentSearches.isEmpty)
    }

    @Test func `a search for one kind asks for that kind alone`() async throws {
        let recorded = Recorder<URLRequest>()
        let albumsOnly = try searchJSON(only: "albums")
        let client = webAPIClient(recording: recorded) { _ in (200, albumsOnly) }
        let service = try SearchService(store: AppStore(), webAPI: { client }, defaults: #require(UserDefaults(suiteName: UUID().uuidString)))

        let results = try await service.results(for: "daft punk", kind: .albums)

        #expect(results.ids == [.albums: ["4m2880jivSbbyEGAKfITCa"]])
        let query = try #require(recorded.values.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems)
        #expect(query.contains(URLQueryItem(name: "type", value: "album")))
    }

    /// Playing it would do nothing.
    @Test func `a track that does not play is no match`() {
        let store = AppStore()
        var track = track(id: "gone")
        track.playability = .unplayable(reason: nil)
        store.upsertTracks([track])

        #expect(ToolAnswer.Match.all(in: SearchResults(albums: [], artists: [], playlists: [], tracks: [track]), of: store, perKind: 5).isEmpty)
    }

    // MARK: - Top content

    /// The top lists answer in the same page shape as search, so the page is search's, with
    /// Daft Punk's artist and track, rather than Ralph's listening.
    @Test func `top content comes from the app when one is connected`() async throws {
        let store = AppStore()
        let recorded = Recorder<URLRequest>()
        let all = try #require(JSONSerialization.jsonObject(with: Data(searchJSON.utf8)) as? [String: Any])
        let tracks = try String(decoding: JSONSerialization.data(withJSONObject: #require(all["tracks"])), as: UTF8.self)
        let artists = try String(decoding: JSONSerialization.data(withJSONObject: #require(all["artists"])), as: UTF8.self)
        let client = webAPIClient(recording: recorded) { request in
            (200, request.url!.path().hasSuffix("tracks") ? tracks : artists)
        }
        let service = HomeService(store: store, spclientAPI: spclientAPI { _ in throw URLError(.notConnectedToInternet) }, webAPI: { client })

        await service.loadTopContent(range: .mid)

        #expect(store.topContent[.mid]?.trackIds == ["0DiWol3AO6WpXZgp0goxAV"])
        #expect(store.topContent[.mid]?.artistIds == ["4tZwfgrHOc3mvqYlEYSvVi"])
        let ranges = recorded.values.compactMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "time_range" }?.value }
        #expect(ranges == ["medium_term", "medium_term"])
    }

    // MARK: - The grant

    @Test func `a fresh token is used as it is`() async throws {
        let tokens = WebAPITokens(clientId: "c", grant: KeymasterTokens(accessToken: "a1", refreshToken: "r1", expiresAt: Date().addingTimeInterval(3600), username: "ralph"))
        let account = WebAPIAccount(store: WebAPIMemoryStore(tokens), refresher: { _ in Issue.record("refreshed"); return tokens })

        #expect(try await account.accessToken() == "a1")
    }

    /// Spotify may rotate the refresh token, so two callers must share one refresh, and the
    /// rotated one is what is kept.
    @Test func `concurrent callers share one refresh, and the rotated token is kept`() async throws {
        let stale = WebAPITokens(clientId: "c", grant: KeymasterTokens(accessToken: "a1", refreshToken: "r1", expiresAt: Date(), username: "ralph"))
        let fresh = WebAPITokens(clientId: "c", grant: KeymasterTokens(accessToken: "a2", refreshToken: "r2", expiresAt: Date().addingTimeInterval(3600), username: "ralph"))
        let store = WebAPIMemoryStore(stale)
        let refreshes = Tally()
        let gate = AsyncGate()
        let account = WebAPIAccount(store: store, refresher: { _ in
            refreshes.increment()
            await gate.wait()
            return fresh
        })

        async let first = account.accessToken()
        async let second = account.accessToken()
        try await waitUntil { refreshes.count == 1 }
        await gate.open()

        #expect(try await [first, second] == ["a2", "a2"])
        #expect(refreshes.count == 1)
        #expect(store.tokens == fresh)
    }

    @Test func `a refused refresh token disconnects the app`() async {
        let stale = WebAPITokens(clientId: "c", grant: KeymasterTokens(accessToken: "a1", refreshToken: "r1", expiresAt: Date(), username: "ralph"))
        let store = WebAPIMemoryStore(stale)
        let account = WebAPIAccount(store: store, refresher: { _ in throw KeymasterAuthError.grantRevoked })

        await #expect(throws: WebAPIError.signInAgain) { try await account.accessToken() }
        #expect(!account.isSetUp)
        #expect(store.tokens == nil)
    }

    @Test func `a client id is 32 hex characters, trimmed and lowercased`() {
        #expect(WebAPIAccount.clientId(from: " 0123456789ABCDEF0123456789abcdef\n") == "0123456789abcdef0123456789abcdef")
        #expect(WebAPIAccount.clientId(from: "0123456789abcdef0123456789abcde") == nil)
        #expect(WebAPIAccount.clientId(from: "0123456789abcdef0123456789abcdeg") == nil)
    }

    /// Each refresh spends the rotating refresh token, so a 401 for a token already replaced
    /// takes the new one rather than refreshing again.
    @Test func `a 401 for a replaced token does not refresh again`() async throws {
        let tokens = WebAPITokens(clientId: "c", grant: KeymasterTokens(accessToken: "a2", refreshToken: "r2", expiresAt: Date().addingTimeInterval(3600), username: "ralph"))
        let account = WebAPIAccount(store: WebAPIMemoryStore(tokens), refresher: { _ in Issue.record("refreshed"); return tokens })

        #expect(try await account.refreshNow(replacing: "a1") == "a2")
    }
}
