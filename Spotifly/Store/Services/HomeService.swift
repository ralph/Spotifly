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
/// each album, artist and playlist is read for what its card shows, all at once. The top tracks
/// and artists come from pathfinder's `userTopContent` by time range
/// (`plans/done/redesign-home.md`), which nothing else serves. The row is one loading state;
/// each range of top content is another.
@MainActor
@Observable
final class HomeService {
    private let store: AppStore
    /// The top tracks and artists, which only pathfinder serves.
    private let partnerAPI: PartnerAPI
    /// The contexts last played, and what they are.
    private let spclientAPI: SpclientAPI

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

    init(store: AppStore, partnerAPI: PartnerAPI = PartnerAPI(), spclientAPI: SpclientAPI = SpclientAPI()) {
        self.store = store
        self.partnerAPI = partnerAPI
        self.spclientAPI = spclientAPI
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
                let response = try await self.partnerAPI.topContent(range: range, limit: Self.topContentLimit)
                try Task.checkCancellation()
                let tracks = response.tracks
                let artists = response.artists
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

    private func performLoad() async {
        do {
            let uris = try await spclientAPI.recentlyPlayed(limit: Self.recentLimit)
            let items: [HomeItem] = uris.compactMap { uri in
                // Kind-checked: Liked Songs (`spotify:collection:tracks`), a podcast or a user's
                // collection has no page here, and the app has a Favorites section of its own.
                if let id = SpotifyURI.id(from: uri, kind: "album") { return .album(id) }
                if let id = SpotifyURI.id(from: uri, kind: "playlist") { return .playlist(id) }
                if let id = SpotifyURI.id(from: uri, kind: "artist") { return .artist(id) }
                return nil
            }
            let albumIds = items.compactMap { if case let .album(id) = $0 { id } else { nil } }
            let artistIds = items.compactMap { if case let .artist(id) = $0 { id } else { nil } }
            let playlistIds = items.compactMap { if case let .playlist(id) = $0 { id } else { nil } }
            async let albums = spclientAPI.albumEntities(ids: albumIds)
            async let artists = spclientAPI.artistEntities(ids: artistIds)
            async let playlists = Self.playlists(ids: playlistIds, api: spclientAPI)
            let (albumsById, artistsById, playlistsById) = try await (albums, artists, playlists)

            try Task.checkCancellation()

            // Entities before the shelf: it holds ids, and an id the store has no entity for is a
            // card that cannot draw. A playlist with no cover of its own keeps the mosaic the
            // library list made for it.
            store.upsertAlbums(Array(albumsById.values))
            store.upsertArtists(Array(artistsById.values))
            store.upsertPlaylists(playlistsById.values.map { playlist in
                var playlist = playlist
                if playlist.images.isEmpty, let images = store.playlists[playlist.id]?.images {
                    playlist.images = images
                }
                return playlist
            })
            let shown = items.filter { item in
                switch item {
                case let .album(id): albumsById[id] != nil
                case let .artist(id): artistsById[id] != nil
                case let .playlist(id): playlistsById[id] != nil
                }
            }
            store.setHomePage(sections: [HomeSection(id: "recently-played", title: nil, items: shown, isRecentlyPlayed: true)])

            store.hasLoadedHome = true
        } catch is CancellationError {
            // A superseded load leaves the page as it was rather than reporting a failure.
        } catch {
            store.homeErrorMessage = error.localizedDescription
        }
    }

    /// Each playlist's details and its owner's name, read at once. A playlist that cannot be
    /// read is left out, as an album or artist Spotify has none of is.
    private static func playlists(ids: [String], api: SpclientAPI) async -> [String: Playlist] {
        let details = await concurrentValues(for: ids) { try? await api.playlist(id: $0, length: 0).details }
        let names = await concurrentValues(for: Set(details.values.compactMap(\.ownerUsername))) { try? await api.userName(id: $0) }
        return details.reduce(into: [:]) { playlists, entry in
            playlists[entry.key] = Playlist(rootlist: entry.value, id: entry.key, ownerName: entry.value.ownerUsername.flatMap { names[$0] })
        }
    }
}
