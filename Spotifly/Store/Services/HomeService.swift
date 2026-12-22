//
//  HomeService.swift
//  Spotifly
//
//  The start page: what was played last, and the listener's top tracks and artists.
//

import Foundation

/// Loads the start page.
///
/// "Zuletzt gehört" is spclient's `recently-played`, which names the contexts by uri only, so
/// each album, artist and playlist the store lacks is read for what its card shows, all at once. The top tracks
/// and artists come from pathfinder's `userTopContent` by time range
/// (`plans/done/redesign-home.md`), which nothing else serves. The row is one loading state;
/// each range of top content is another.
@MainActor
@Observable
final class HomeService {
    private let store: AppStore
    /// The top tracks and artists, which only pathfinder serves.
    private let partnerAPI: PartnerAPI
    /// The contexts last played, and the albums and artists among them.
    private let spclientAPI: SpclientAPI
    /// The playlists among them, with their owners' names and mosaics.
    private let playlistService: PlaylistService
    /// The listener's own Web API app, when they set one up; the top tracks and artists then
    /// come from there.
    private let webAPI: () -> WebAPIClient?

    /// In-flight load. Stored so concurrent callers await the same one, and — because it is an
    /// unstructured Task — so the load survives cancellation of the caller's `.task`. Mirrors
    /// the library services.
    private var loadTask: Task<Void, Never>?

    /// Which load is current. **Cancelling a task does not stop it where it stands** — it
    /// unblocks the `await`, and the cancelled run then finishes its own teardown, possibly
    /// after a replacement has already registered itself. Without this, the loser's cleanup
    /// clears the winner's `loadTask` and turns its loading flag off: a third caller would
    /// start a third request instead of joining, and the spinner would stop while a load was
    /// still running. Pressing ⌘R six times in four seconds, which is exactly what a refresh
    /// that changes nothing visible invites, is enough to reach it.
    private var loadGeneration = 0

    /// One load per top-content range, keyed by its raw value.
    private let topContentRequests = InFlightRequests<Void>()

    /// The ranges the page has asked for, loaded or not, which a refresh loads again: one that
    /// failed is absent from the store, and would otherwise never be retried.
    private var requestedTopContentRanges: Set<TopContentRange> = []

    /// How many top tracks and artists a range lists.
    private static let topContentLimit = 10

    /// How many contexts the "Zuletzt gehört" row shows at most.
    private static let recentLimit = 20

    init(
        store: AppStore,
        partnerAPI: PartnerAPI = PartnerAPI(),
        spclientAPI: SpclientAPI = SpclientAPI(),
        playlistService: PlaylistService? = nil,
        webAPI: @escaping () -> WebAPIClient? = { WebAPIAccount.shared.isSetUp ? .account : nil },
    ) {
        self.webAPI = webAPI
        self.store = store
        self.partnerAPI = partnerAPI
        self.spclientAPI = spclientAPI
        self.playlistService = playlistService ?? PlaylistService(store: store, spclientAPI: spclientAPI)
    }

    /// Loads the page, or awaits the load already running. Does nothing once loaded unless
    /// `forceRefresh` is set.
    func loadHome(forceRefresh: Bool = false) async {
        if !forceRefresh, store.hasLoadedHome {
            return
        }

        if forceRefresh {
            loadTask?.cancel()
            loadTask = nil
        }

        if let existingTask = loadTask {
            await existingTask.value
            return
        }

        store.homeIsLoading = true
        store.homeErrorMessage = nil

        loadGeneration += 1
        let generation = loadGeneration

        let task = Task {
            defer {
                if self.loadGeneration == generation {
                    self.loadTask = nil
                    self.store.homeIsLoading = false
                }
            }
            await self.performLoad()
        }
        loadTask = task
        await task.value
    }

    /// Reloads the shelves and every top-content range already shown, all at once.
    func refresh() async {
        await withTaskGroup { group in
            group.addTask { await self.loadHome(forceRefresh: true) }
            for range in requestedTopContentRanges {
                group.addTask { await self.loadTopContent(range: range, forceRefresh: true) }
            }
        }
    }

    /// Loads one range's top tracks and artists, or joins the load already running. Does
    /// nothing once loaded unless `forceRefresh` is set. A failure leaves the range as it was:
    /// the section shows what it had, or nothing, as the start page has no error per section.
    func loadTopContent(range: TopContentRange, forceRefresh: Bool = false) async {
        requestedTopContentRanges.insert(range)
        if !forceRefresh, store.topContent[range] != nil {
            return
        }

        do {
            try await topContentRequests.run(range.rawValue) {
                let (tracks, artists) = try await self.topContent(range: range)
                try Task.checkCancellation()
                // Only the tracks the store has not got: these name no playability, and would
                // mark a track an album or playlist knows to be unplayable playable again.
                self.store.upsertTracks(tracks.filter { self.store.tracks[$0.id] == nil })
                self.store.upsertArtists(artists)
                self.store.setTopContent(
                    TopContent(trackIds: tracks.map(\.id), artistIds: artists.map(\.id)),
                    for: range,
                )
            }
        } catch {
            debugLog("HomeService", "Top content \(range.rawValue) failed: \(error)")
        }
    }

    /// From the listener's own Web API app when they set one up, from pathfinder otherwise.
    private func topContent(range: TopContentRange) async throws -> ([Track], [Artist]) {
        guard let client = webAPI() else {
            let response = try await partnerAPI.topContent(range: range, limit: Self.topContentLimit)
            return (response.tracks, response.artists)
        }
        async let tracks = client.topTracks(range: range, limit: Self.topContentLimit)
        async let artists = client.topArtists(range: range, limit: Self.topContentLimit)
        let (trackPage, artistPage) = try await (tracks, artists)
        return (
            (trackPage.items ?? []).compactMap { $0.flatMap(Track.init(webAPI:)) },
            (artistPage.items ?? []).compactMap { $0.flatMap(Artist.init(webAPI:)) },
        )
    }

    private func performLoad() async {
        do {
            let items = try await spclientAPI.recentlyPlayed(limit: Self.recentLimit).compactMap(HomeItem.init(uri:)).uniqued()
            // Only what the store does not hold yet is read: the library and earlier loads have
            // most of it.
            let albumIds = items.compactMap { if case let .album(id) = $0, store.albums[id] == nil { id } else { nil } }
            let artistIds = items.compactMap { if case let .artist(id) = $0, store.artists[id] == nil { id } else { nil } }
            let playlistIds = items.compactMap { if case let .playlist(id) = $0 { id } else { nil } }
            async let albums = spclientAPI.albumEntities(ids: albumIds)
            async let artists = spclientAPI.artistEntities(ids: artistIds)
            async let playlists: Void = playlistService.ensurePlaylistsListed(ids: playlistIds)
            let (albumsById, artistsById, _) = try await (albums, artists, playlists)

            try Task.checkCancellation()

            // Entities before the row: it holds ids, and an id the store has no entity for is a
            // card that cannot draw, so one that did not resolve is left out.
            store.upsertAlbums(Array(albumsById.values))
            store.upsertArtists(Array(artistsById.values))
            let shown = items.filter { item in
                switch item {
                case let .album(id): store.albums[id] != nil
                case let .artist(id): store.artists[id] != nil
                case let .playlist(id): store.playlists[id] != nil
                }
            }
            // No row at all when nothing is left, so the page shows its empty state rather than a heading.
            store.setHomePage(sections: shown.isEmpty ? [] : [HomeSection(id: "recently-played", title: nil, items: shown, isRecentlyPlayed: true)])

            store.hasLoadedHome = true
        } catch is CancellationError {
            // A superseded load leaves the page as it was rather than reporting a failure.
        } catch {
            store.homeErrorMessage = error.localizedDescription
        }
    }
}
