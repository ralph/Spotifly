//
//  SearchService.swift
//  Spotifly
//
//  Service for search functionality.
//  Performs searches and stores returned entities in AppStore.
//

import Foundation

@MainActor
@Observable
final class SearchService {
    private let store: AppStore
    private let partner: PartnerAPI
    /// The listener's own Web API app, when they set one up; search then runs there.
    private let webAPI: () -> WebAPIClient?
    private let defaults: UserDefaults

    /// The queries searched last, newest first, kept on this Mac only.
    private(set) var recentSearches: [String]

    /// How many recent searches are kept.
    static let recentSearchesLimit = 10
    private static let recentSearchesKey = "recentSearches"

    /// How many results a further page of one scope asks for.
    static let pageSize = 20

    /// The kinds whose further page is loading, so a second press does not ask again.
    private(set) var loadingMore: Set<SearchKind> = []

    /// Counts the searches, so that one a newer search overtook does not open its page.
    private var searchGeneration = 0

    init(
        store: AppStore,
        partner: PartnerAPI = PartnerAPI(),
        webAPI: @escaping () -> WebAPIClient? = { .ifSetUp },
        defaults: UserDefaults = .standard,
    ) {
        self.store = store
        self.partner = partner
        self.webAPI = webAPI
        self.defaults = defaults
        recentSearches = defaults.stringArray(forKey: Self.recentSearchesKey) ?? []
    }

    // MARK: - Search

    /// The search page's search: its results go to the page, and `query` to the recent searches.
    /// Returns whether its page is the one to open: not if a newer search started meanwhile.
    @discardableResult
    func search(query: String) async -> Bool {
        guard !query.isEmpty else { return false }
        searchGeneration += 1
        let generation = searchGeneration

        do {
            try await store.setSearchResults(results(for: query), for: query)
            remember(query)
        } catch {
            guard generation == searchGeneration else { return false }
            store.setSearchFailure(error, for: query)
        }
        return generation == searchGeneration
    }

    /// The first page of `query`'s results, of one kind or of all, with their entities in the
    /// store. Nothing on the search page changes, so the command-line tool can search beside it.
    ///
    /// Runs on the listener's own Web API app when they set one up, and on pathfinder, signed by
    /// the keymaster grant, otherwise. A pathfinder refusal (403) is the moment to ask for the
    /// app, so it is reported as that (`plans/done/move-off-pathfinder.md`).
    func results(for query: String, kind: SearchKind? = nil) async throws -> SearchResults {
        do {
            if let kind {
                let page = try await fetch(kind, query: query, offset: 0)
                var results = SearchResults()
                results.append(page.ids, to: kind, sent: page.sent, pageSize: page.pageSize)
                return results
            }
            if let client = webAPI() {
                return try await webAPISearch(query: query, client: client)
            }
            return try await partnerSearch(query: query)
        } catch PartnerAPIError.requestFailed(403, _) {
            throw WebAPIError.needsOwnApp
        }
    }

    // MARK: - More results

    /// Loads the next page of one kind of `query`'s results and appends it.
    func loadMore(query: String, kind: SearchKind) async {
        guard !loadingMore.contains(kind),
              let results = store.searchResults(for: query), !results.exhausted.contains(kind)
        else { return }
        loadingMore.insert(kind)
        defer { loadingMore.remove(kind) }

        do {
            let page = try await fetch(kind, query: query, offset: results.nextOffset[kind] ?? 0)
            store.appendSearchResults(page.ids, to: kind, sent: page.sent, pageSize: page.pageSize, for: query, onto: results.id)
        } catch {
            debugLog("SearchService", "More \(kind) for \(query) failed: \(error)")
        }
    }

    /// One page of one kind: searched, its entities upserted, and their ids returned with how
    /// many rows Spotify sent, unreadable ones included, which is what paging counts, and the
    /// page size asked for, which differs between the two APIs.
    private func fetch(_ kind: SearchKind, query: String, offset: Int) async throws -> (ids: [String], sent: Int, pageSize: Int) {
        if let client = webAPI() {
            let page = try await upsert(kind, of: client.search(query, types: [kind], offset: offset))
            return (page.ids, page.sent, WebAPIClient.pageLimit)
        }
        let page = try await partnerFetch(kind, query: query, offset: offset)
        return (page.ids, page.sent, Self.pageSize)
    }

    private func partnerFetch(_ kind: SearchKind, query: String, offset: Int) async throws -> (ids: [String], sent: Int) {
        switch kind {
        case .tracks:
            let found = try await partner.searchTracks(query, offset: offset, limit: Self.pageSize)
            let tracks = found.entities.compactMap(Track.init(pathfinder:))
            store.upsertTracks(tracks)
            return (tracks.map(\.id), found.sent)
        case .albums:
            let found = try await partner.searchAlbums(query, offset: offset, limit: Self.pageSize)
            let albums = found.entities.compactMap(Album.init(pathfinder:))
            store.upsertAlbums(albums)
            return (albums.map(\.id), found.sent)
        case .artists:
            let found = try await partner.searchArtists(query, offset: offset, limit: Self.pageSize)
            let artists = found.entities.compactMap(Artist.init(pathfinder:))
            store.upsertArtists(artists)
            return (artists.map(\.id), found.sent)
        case .playlists:
            let found = try await partner.searchPlaylists(query, offset: offset, limit: Self.pageSize)
            let playlists = found.entities.compactMap(Playlist.init(pathfinder:))
            store.upsertPlaylists(playlists)
            return (playlists.map(\.id), found.sent)
        }
    }

    /// The four kinds in one request, which the Web API allows, ten of each.
    private func webAPISearch(query: String, client: WebAPIClient) async throws -> SearchResults {
        let response = try await client.search(query, types: SearchKind.allCases)
        var results = SearchResults()
        for kind in SearchKind.allCases {
            let page = upsert(kind, of: response)
            results.append(page.ids, to: kind, sent: page.sent, pageSize: WebAPIClient.pageLimit)
        }
        return results
    }

    /// One kind of a Web API answer: its entities upserted, their ids returned with how many
    /// rows came, unreadable ones included, which is what paging counts.
    private func upsert(_ kind: SearchKind, of response: WebAPISearchResponse) -> (ids: [String], sent: Int) {
        switch kind {
        case .tracks:
            let tracks = response.tracks?.entities(Track.init(webAPI:)) ?? []
            store.upsertTracks(tracks)
            return (tracks.map(\.id), response.tracks?.sent ?? 0)
        case .albums:
            let albums = response.albums?.entities(Album.init(webAPI:)) ?? []
            store.upsertAlbums(albums)
            return (albums.map(\.id), response.albums?.sent ?? 0)
        case .artists:
            let artists = response.artists?.entities(Artist.init(webAPI:)) ?? []
            store.upsertArtists(artists)
            return (artists.map(\.id), response.artists?.sent ?? 0)
        case .playlists:
            let playlists = response.playlists?.entities(Playlist.init(webAPI:)) ?? []
            store.upsertPlaylists(playlists)
            return (playlists.map(\.id), response.playlists?.sent ?? 0)
        }
    }

    // MARK: - Recent searches

    /// Puts `query` first among the recent searches, once.
    private func remember(_ query: String) {
        recentSearches.removeAll { $0 == query }
        recentSearches.insert(query, at: 0)
        recentSearches = Array(recentSearches.prefix(Self.recentSearchesLimit))
        defaults.set(recentSearches, forKey: Self.recentSearchesKey)
    }

    func removeRecentSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
        defaults.set(recentSearches, forKey: Self.recentSearchesKey)
    }

    func clearRecentSearches() {
        recentSearches = []
        defaults.removeObject(forKey: Self.recentSearchesKey)
    }

    /// The search field was emptied. A failure is about the query that was typed, so it goes
    /// with it, and the history drops its page.
    func clearFailure() {
        store.clearSearchFailure()
    }

    /// Runs the four searches together, upserts what they found, and returns the results as ids
    /// into the tables.
    ///
    /// Concurrently, because they are four separate operations where the Web API served all
    /// four categories from one request — sequentially this would be four round-trips of
    /// latency for what the user experiences as a single search.
    private func partnerSearch(query: String) async throws -> SearchResults {
        async let tracks = partnerFetch(.tracks, query: query, offset: 0)
        async let albums = partnerFetch(.albums, query: query, offset: 0)
        async let artists = partnerFetch(.artists, query: query, offset: 0)
        async let playlists = partnerFetch(.playlists, query: query, offset: 0)

        var results = SearchResults()
        for (kind, page) in try await [(SearchKind.tracks, tracks), (.albums, albums), (.artists, artists), (.playlists, playlists)] {
            results.append(page.ids, to: kind, sent: page.sent, pageSize: Self.pageSize)
        }
        return results
    }
}
