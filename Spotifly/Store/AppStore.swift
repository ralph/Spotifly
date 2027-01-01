//
//  AppStore.swift
//  Spotifly
//
//  Central state container with normalized entity storage.
//  Single source of truth for all app data.
//

import Foundation
import SwiftUI

// MARK: - App Store

@MainActor
@Observable
final class AppStore {
    // MARK: - Entity Tables (Normalized)

    /// All tracks indexed by ID - single source of truth
    private(set) var tracks: [String: Track] = [:]

    /// All albums indexed by ID
    private(set) var albums: [String: Album] = [:]

    /// All artists indexed by ID
    private(set) var artists: [String: Artist] = [:]

    /// All playlists indexed by ID
    private(set) var playlists: [String: Playlist] = [:]

    /// Album IDs per artist, in the order the API returned them. Cached like album
    /// and playlist tracks are, so an artist's discography is fetched once instead
    /// of on every visit to their page.
    private(set) var artistAlbumIds: [String: [String]] = [:]

    // MARK: - User Library State (IDs only)

    /// User's playlist IDs in display order
    private(set) var userPlaylistIds: [String] = []

    /// User's saved album IDs in display order
    private(set) var userAlbumIds: [String] = []

    /// User's followed artist IDs in display order
    private(set) var userArtistIds: [String] = []

    /// User's favorite track IDs (Set for O(1) lookup)
    private(set) var favoriteTrackIds: Set<String> = []

    /// Track IDs whose favorite status has been resolved from the Web API
    private(set) var resolvedFavoriteTrackIds: Set<String> = []

    /// User's saved track IDs in display order for the Favorites section (most recent first)
    private(set) var savedTrackIds: [String] = []

    // MARK: - Pagination State

    var playlistsPagination = PaginationState()
    var albumsPagination = PaginationState()
    var artistsPagination = PaginationState()
    var favoritesPagination = PaginationState()

    // MARK: - Search State

    static let searchResultsLimit = 5

    private(set) var searchResultsByQuery: [String: SearchResults] = [:]
    /// Oldest to newest, used to enforce the bounded query cache.
    private(set) var searchResultQueries: [String] = []
    private(set) var searchCacheEvictionRevision: UInt64 = 0
    /// The last submitted search that failed, which its results page shows in their place,
    /// with Try again. Replaced by the next answer, and gone when the field is emptied.
    private(set) var failedSearch: FailedSearch?

    /// Entities explicitly deleted during this session. Missing entities are not
    /// enough to invalidate a route because a deep-linked entity may still be loading.
    ///
    /// Only playlists can land here: an album or artist dropped from the library still
    /// exists and its page still opens, so unsaving one invalidates no route.
    private(set) var deletedEntitySelections: Set<Selection> = []

    // MARK: - Start Page State

    /// The start page's rows of ids; today one, "Zuletzt gehört". One load fills it, so there is a
    /// single loading flag and a single error rather than one per section.
    private(set) var homeSections: [HomeSection] = []
    var homeIsLoading = false
    var homeErrorMessage: String?
    var hasLoadedHome = false

    /// The start page's "Zuletzt gehört": the contexts last played.
    var recentlyPlayedSection: HomeSection? {
        homeSections.first(where: \.isRecentlyPlayed)
    }

    /// The listener's top tracks and artists, by time range, as ids. A range is absent until it
    /// has been loaded, and replaced whole by each load.
    private(set) var topContent: [TopContentRange: TopContent] = [:]

    // MARK: - User Profile

    /// Current user's profile (singleton)
    private(set) var userProfile: UserProfile?

    /// Current user's Spotify ID (derived from profile)
    var userId: String? {
        userProfile?.id
    }

    // MARK: - Computed Properties (Derived State)

    /// User's playlists in display order
    var userPlaylists: [Playlist] {
        userPlaylistIds.compactMap { playlists[$0] }
    }

    /// User's saved albums in display order
    var userAlbums: [Album] {
        userAlbumIds.compactMap { albums[$0] }
    }

    /// User's followed artists in display order
    var userArtists: [Artist] {
        userArtistIds.compactMap { artists[$0] }
    }

    /// When each favorite was added, by track id, as Liked Songs lists it.
    private(set) var favoriteAddedAt: [String: Date] = [:]

    /// User's favorite tracks in display order
    var favoriteTracks: [Track] {
        savedTrackIds.compactMap { tracks[$0] }
    }

    /// The name of a selection's entity, nil while the store does not hold it.
    func name(of selection: Selection) -> String? {
        switch selection {
        case let .album(id): albums[id]?.name
        case let .artist(id): artists[id]?.name
        case let .playlist(id): playlists[id]?.name
        }
    }

    // MARK: - Entity Mutations

    /// Check if a track is favorited
    func isFavorite(_ trackId: String) -> Bool {
        favoriteTrackIds.contains(trackId)
    }

    /// Check if a track's favorite status has already been resolved
    func hasResolvedFavoriteStatus(for trackId: String) -> Bool {
        resolvedFavoriteTrackIds.contains(trackId)
    }

    /// Upsert tracks. Every answer here says whether a track plays: pathfinder's `playability`,
    /// and spclient's restriction and alternatives (`SpclientTrack.isWithheld`).
    func upsertTracks(_ newTracks: [Track]) {
        for track in newTracks {
            tracks[track.id] = track
        }
    }

    /// Upsert a single album. What we already know is never downgraded: a stub
    /// entity (the one the start page builds out of a shelf entry, which carries no
    /// release date or album type) does not replace fully fetched metadata, and no
    /// upsert drops loaded tracks.
    func upsertAlbum(_ album: Album) {
        guard let existing = albums[album.id] else {
            albums[album.id] = album
            return
        }
        guard album.detailsLoaded || !existing.detailsLoaded else { return }

        var merged = album
        // A summary that names no type or date, such as a start page entry, keeps what an
        // artist's discography said: the artist page groups releases by type.
        merged.albumType = album.albumType ?? existing.albumType
        merged.releaseDate = album.releaseDate ?? existing.releaseDate
        if existing.tracksLoaded, !merged.tracksLoaded {
            merged.trackIds = existing.trackIds
            merged.totalDurationMs = existing.totalDurationMs
            merged.tracksLoaded = true
        }
        albums[album.id] = merged
    }

    /// Attach a fetched track list to an album. Marks it loaded even when the album
    /// has no tracks, so it is not fetched again on the next visit.
    func setAlbumTracks(_ trackIds: [String], totalDurationMs: Int?, for albumId: String) {
        guard var album = albums[albumId] else { return }
        album.trackIds = trackIds
        album.totalDurationMs = totalDurationMs
        album.tracksLoaded = true
        albums[albumId] = album
    }

    /// Upsert multiple albums, preserving loaded tracks if present
    func upsertAlbums(_ newAlbums: [Album]) {
        for album in newAlbums {
            upsertAlbum(album)
        }
    }

    /// Upsert a single artist
    func upsertArtist(_ artist: Artist) {
        artists[artist.id] = artist
    }

    /// Upsert multiple artists
    func upsertArtists(_ newArtists: [Artist]) {
        for artist in newArtists {
            artists[artist.id] = artist
        }
    }

    /// Record an artist's fetched album list. The albums themselves go through
    /// `upsertAlbums`; this only stores the order.
    func setArtistAlbums(_ albumIds: [String], for artistId: String) {
        artistAlbumIds[artistId] = albumIds
    }

    /// An artist's albums in display order, or nil if they have not been fetched.
    func albums(forArtist artistId: String) -> [Album]? {
        artistAlbumIds[artistId]?.compactMap { albums[$0] }
    }

    /// Upsert a single playlist, preserving loaded tracks if present.
    ///
    /// A playlist arriving from the library list, search or the start page is a **summary**: it
    /// carries no items, which says nothing about them rather than saying there are none. So it
    /// never empties a list the store already holds.
    ///
    /// `tracksLoaded` is carried over rather than asserted. A list marked stale — an add whose
    /// refresh failed, say — stays stale through a summary refresh, so the rows keep rendering
    /// while the next visit still refetches them. Claiming `true` here is what let a routine
    /// library refresh both erase those rows and declare the result loaded.
    ///
    /// A summary that names no owner or no description says nothing about them either: a start page
    /// Recents entry carries neither. The ones already known stay. A playlist's owner never
    /// changes. Without that, a start page refresh took the owner-only actions (Edit Details, the
    /// cover, Delete) off an owned playlist, and blanked its description, which Edit Details would
    /// then have saved over the real one.
    func upsertPlaylist(_ playlist: Playlist) {
        deletedEntitySelections.remove(.playlist(id: playlist.id))

        var playlist = playlist
        if let existing = playlists[playlist.id] {
            if playlist.ownerId.isEmpty {
                playlist.ownerId = existing.ownerId
            }
            // A summary's missing description says nothing; a full load's says there is none.
            if !playlist.tracksLoaded {
                playlist.description = playlist.description ?? existing.description
            }
            // A loaded playlist that is genuinely empty is preserved too, so it is not fetched
            // again forever — see the "cache what was fetched" rule in AGENTS.md.
            if !playlist.tracksLoaded, existing.tracksLoaded || !existing.items.isEmpty {
                playlist.items = existing.items
                playlist.totalDurationMs = existing.totalDurationMs
                // Changed on Spotify since, as from a phone: the rows stay, and the next visit
                // reads them again.
                let hasChanged = playlist.revision != nil && playlist.revision != existing.revision
                playlist.tracksLoaded = existing.tracksLoaded && !hasChanged
            }
            // The one the rows were read at stays with them.
            playlist.revision = playlist.revision ?? existing.revision
        }
        playlists[playlist.id] = playlist
    }

    /// Attach a fetched track list to a playlist. Marks it loaded even when the
    /// playlist is empty, so it is not fetched again on the next visit.
    func setPlaylistTracks(_ items: [PlaylistItem], totalDurationMs: Int?, for playlistId: String) {
        guard var playlist = playlists[playlistId] else { return }
        playlist.items = items
        playlist.totalDurationMs = totalDurationMs
        playlist.tracksLoaded = true
        playlists[playlistId] = playlist
    }

    /// Marks a playlist's contents as needing a fetch, without emptying the list on screen.
    ///
    /// For the case where the rows in the store are known to be wrong: an add places its rows
    /// under locally generated uids, and only a reload replaces them with Spotify's. If that
    /// reload fails, the placeholders are left marked `tracksLoaded`, so nothing would ever
    /// fetch them again — and a uid the service has never heard of cannot be removed or moved.
    /// Clearing the flag rather than the items keeps the rows visible until a load replaces
    /// them, which is what an optimistic update is for.
    func invalidatePlaylistTracks(for playlistId: String) {
        playlists[playlistId]?.tracksLoaded = false
    }

    /// Upsert multiple playlists, preserving loaded tracks if present
    func upsertPlaylists(_ newPlaylists: [Playlist]) {
        for playlist in newPlaylists {
            upsertPlaylist(playlist)
        }
    }

    // MARK: - Library Paging

    /// Runs one page of a paged library list: hands `load` the offset to ask for, and records
    /// what came back.
    ///
    /// The four lists — playlists, albums, artists, favorites — page identically, and the two
    /// subtleties in that sequence had been copied into each of them. First, the loading flag is
    /// only cleared by the run that is still the current one: a force refresh cancels its
    /// predecessor, and the cancelled run must not clear the state its replacement just set.
    /// Second, `advance` is given the number of **entries the page held**, which `load` returns,
    /// not the number the caller could use — a page of the playlists skips folder rows, and a page
    /// of saved tracks can name one the list already has, so advancing by the usable
    /// count would re-request the difference forever.
    ///
    /// `load` writes the entities itself, because only it knows what kind they are, and it checks
    /// cancellation between its network call and those writes. The check is repeated here because
    /// splitting the sequence moved these two writes out of the region `load` guards: every call
    /// site happens to be synchronous from its own check to its `return`, so today nothing can
    /// interleave, but that is a property of the callers rather than of this helper, and an
    /// `await` added to one of them later would silently let a superseded run advance the offset
    /// over the reset its replacement had just performed.
    func loadLibraryPage(
        _ pagination: ReferenceWritableKeyPath<AppStore, PaginationState>,
        _ load: (_ offset: Int) async throws -> (received: Int, total: Int),
    ) async throws {
        let offset = self[keyPath: pagination].nextOffset ?? 0
        self[keyPath: pagination].isLoading = true
        self[keyPath: pagination].failure = nil
        defer {
            if !Task.isCancelled {
                self[keyPath: pagination].isLoading = false
            }
        }

        do {
            let page = try await load(offset)
            try Task.checkCancellation()

            self[keyPath: pagination].isLoaded = true
            self[keyPath: pagination].advance(by: page.received, total: page.total)
        } catch {
            // A superseded run's error is its replacement's business, not the list's.
            if !Task.isCancelled, !isCancellation(error) {
                self[keyPath: pagination].failure = LoadFailure(error)
            }
            throw error
        }
    }

    // MARK: - User Library Mutations

    /// Set user's playlist IDs (replaces existing)
    func setUserPlaylistIds(_ ids: [String]) {
        userPlaylistIds = ids
    }

    /// Append playlist IDs (for pagination)
    /// Skips a playlist already listed: one created or followed goes to the top of Spotify's list,
    /// which moves the last row shown onto the next page.
    func appendUserPlaylistIds(_ ids: [String]) {
        userPlaylistIds.append(contentsOf: ids.filter { !userPlaylistIds.contains($0) })
    }

    /// Set user's album IDs (replaces existing)
    func setUserAlbumIds(_ ids: [String]) {
        userAlbumIds = ids
    }

    /// Append album IDs (for pagination)
    /// Skips an album already listed, such as one saved from its page before its own list page
    /// arrived.
    func appendUserAlbumIds(_ ids: [String]) {
        userAlbumIds.append(contentsOf: ids.filter { !userAlbumIds.contains($0) })
    }

    /// Set user's artist IDs (replaces existing)
    func setUserArtistIds(_ ids: [String]) {
        userArtistIds = ids
    }

    /// Append artist IDs (for pagination)
    /// Skips an artist already listed, as `appendUserAlbumIds` does.
    func appendUserArtistIds(_ ids: [String]) {
        userArtistIds.append(contentsOf: ids.filter { !userArtistIds.contains($0) })
    }

    /// Set saved track IDs for the Favorites section (replaces existing list order only).
    ///
    /// One row per track is not cosmetic: `favoriteTracks` feeds a SwiftUI `ForEach` keyed by
    /// `Track.id`, and duplicate ids there are undefined behaviour rather than a duplicate row.
    /// See `uniqued()` for how they arrive.
    ///
    /// A knock-on worth knowing: the list can be shorter than the `total` Spotify reports,
    /// because that counts saved entries and this counts tracks. Pagination is unaffected —
    /// offsets are Spotify's side of the conversation.
    /// The first page of favorites, with when each was added where Liked Songs says.
    func setSavedTrackIds(_ ids: [String], addedAt: [String: Date] = [:]) {
        savedTrackIds = ids.uniqued()
        favoriteAddedAt = addedAt
    }

    /// Append saved track IDs for Favorites pagination. Deduplicated across the whole list
    /// rather than per page, so two pages can each name the same track.
    func appendSavedTrackIds(_ ids: [String], addedAt: [String: Date] = [:]) {
        savedTrackIds = (savedTrackIds + ids).uniqued()
        // A track a later page names again keeps its earlier addition, as within a page.
        favoriteAddedAt.merge(addedAt) { min($0, $1) }
    }

    // MARK: - Favorite Actions

    /// Add track to favorites (optimistic update)
    func addTrackToFavorites(_ trackId: String) {
        if favoriteTrackIds.insert(trackId).inserted, favoritesPagination.isLoaded {
            favoritesPagination.total += 1
        }
        resolvedFavoriteTrackIds.insert(trackId)
        if !savedTrackIds.contains(trackId) {
            savedTrackIds.insert(trackId, at: 0)
            // Added now, as Liked Songs will say when it is read again.
            favoriteAddedAt[trackId] = Date()
        }
    }

    /// Where a favorite stood in the list, and since when.
    struct FavoritePlace {
        let index: Int
        let addedAt: Date?
    }

    /// Puts back a favorite whose removal failed, where it stood if the list showed it.
    func restoreFavorite(_ trackId: String, at place: FavoritePlace?) {
        if favoriteTrackIds.insert(trackId).inserted, favoritesPagination.isLoaded {
            favoritesPagination.total += 1
        }
        guard let place, !savedTrackIds.contains(trackId) else { return }
        savedTrackIds.insert(trackId, at: min(place.index, savedTrackIds.count))
        favoriteAddedAt[trackId] = place.addedAt
    }

    /// Remove track from favorites (optimistic update). Returns where it stood, for
    /// `restoreFavorite`.
    @discardableResult
    func removeTrackFromFavorites(_ trackId: String) -> FavoritePlace? {
        let place = savedTrackIds.firstIndex(of: trackId).map { FavoritePlace(index: $0, addedAt: favoriteAddedAt[trackId]) }
        if favoriteTrackIds.remove(trackId) != nil, favoritesPagination.isLoaded {
            favoritesPagination.total -= 1
        }
        resolvedFavoriteTrackIds.insert(trackId)
        if place != nil {
            favoritesPagination.rowRemoved()
        }
        savedTrackIds.removeAll { $0 == trackId }
        favoriteAddedAt[trackId] = nil
        return place
    }

    /// Update favorite status for multiple tracks (from API check)
    func updateFavoriteStatuses(_ statuses: [String: Bool]) {
        for (trackId, isFavorite) in statuses {
            resolvedFavoriteTrackIds.insert(trackId)
            if isFavorite {
                favoriteTrackIds.insert(trackId)
            } else {
                favoriteTrackIds.remove(trackId)
            }
        }
    }

    /// Mark fetched Favorites-section tracks as favorited without changing list order.
    func markTracksAsFavorite(_ trackIds: [String]) {
        for trackId in trackIds {
            resolvedFavoriteTrackIds.insert(trackId)
            favoriteTrackIds.insert(trackId)
        }
    }

    // MARK: - Playlist Actions

    /// Add a track to a playlist optimistically.
    ///
    /// The uid is Spotify's to assign, and the response does not carry it, so the row is placed
    /// under a locally generated one. It is replaced by the real uid at the next load — until
    /// then the row renders and can be reordered, but removing it needs the reload, which is why
    /// `PlaylistService` refreshes after an add.
    func addTrackToPlaylist(_ trackId: String, playlistId: String) {
        playlists[playlistId]?.items.append(
            PlaylistItem(uid: "local:\(UUID().uuidString)", trackId: trackId),
        )
        // Recalculate duration if we have the track
        if let track = tracks[trackId] {
            let currentDuration = playlists[playlistId]?.totalDurationMs ?? 0
            playlists[playlistId]?.totalDurationMs = currentDuration + track.durationMs
        }
    }

    /// Remove **one occurrence** from a playlist, named by its uid.
    ///
    /// By uid rather than by track id: a playlist may hold the same song more than once, and
    /// removing "the track" would take every copy — which is what the Web API path did.
    func removePlaylistItem(uid: String, playlistId: String) {
        guard let index = playlists[playlistId]?.items.firstIndex(where: { $0.uid == uid }) else {
            return
        }

        let trackId = playlists[playlistId]?.items[index].trackId
        if let trackId, let track = tracks[trackId], let currentDuration = playlists[playlistId]?.totalDurationMs {
            playlists[playlistId]?.totalDurationMs = max(0, currentDuration - track.durationMs)
        }
        playlists[playlistId]?.items.remove(at: index)
    }

    /// Move an item within a playlist (reorder)
    func movePlaylistTrack(playlistId: String, fromIndex: Int, toIndex: Int) {
        guard var items = playlists[playlistId]?.items,
              fromIndex >= 0, fromIndex < items.count,
              toIndex >= 0, toIndex < items.count,
              fromIndex != toIndex
        else { return }

        items.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
        playlists[playlistId]?.items = items
    }

    /// Update playlist details
    func updatePlaylistDetails(id: String, name: String? = nil, description: String? = nil, isPublic: Bool? = nil, images: ImageSet? = nil) {
        if let images {
            playlists[id]?.images = images
        }
        if let name {
            playlists[id]?.name = name
        }
        if let description {
            playlists[id]?.description = description
        }
        if let isPublic {
            playlists[id]?.isPublic = isPublic
        }
    }

    /// Add a new playlist to user's library
    func addPlaylistToUserLibrary(_ playlist: Playlist) {
        upsertPlaylist(playlist)
        userPlaylistIds.insert(playlist.id, at: 0)
    }

    /// Remove playlist from user's library
    func removePlaylistFromUserLibrary(_ playlistId: String) {
        if userPlaylistIds.contains(playlistId) {
            playlistsPagination.rowRemoved()
        }
        userPlaylistIds.removeAll { $0 == playlistId }
        playlists.removeValue(forKey: playlistId)
        deletedEntitySelections.insert(.playlist(id: playlistId))
    }

    /// Remove album from user's library
    func removeAlbumFromUserLibrary(_ albumId: String) {
        userAlbumIds.removeAll { $0 == albumId }
    }

    /// Remove artist from user's followed artists
    func removeArtistFromUserLibrary(_ artistId: String) {
        userArtistIds.removeAll { $0 == artistId }
    }

    /// Add album to user's library
    func addAlbumToUserLibrary(_ albumId: String) {
        guard !userAlbumIds.contains(albumId) else { return }
        userAlbumIds.insert(albumId, at: 0)
    }

    /// Add artist to user's followed artists
    func addArtistToUserLibrary(_ artistId: String) {
        guard !userArtistIds.contains(artistId) else { return }
        userArtistIds.insert(artistId, at: 0)
    }

    /// Add playlist to user's library (for followed playlists)
    func addPlaylistToUserLibraryById(_ playlistId: String) {
        guard !userPlaylistIds.contains(playlistId) else { return }
        deletedEntitySelections.remove(.playlist(id: playlistId))
        userPlaylistIds.insert(playlistId, at: 0)
    }

    // MARK: - Search Actions

    func searchResults(for query: String) -> SearchResults? {
        searchResultsByQuery[query]
    }

    func setSearchResults(_ results: SearchResults, for query: String) {
        if searchFailure(for: query) != nil {
            failedSearch = nil
        }
        searchResultsByQuery[query] = results
        searchResultQueries.removeAll { $0 == query }
        searchResultQueries.append(query)

        // One query enters per call, so at most one leaves. The revision is what tells
        // navigation to invalidate the history entries the evicted query can no longer serve.
        guard searchResultQueries.count > Self.searchResultsLimit else { return }
        let evicted = searchResultQueries.removeFirst()
        searchResultsByQuery.removeValue(forKey: evicted)
        searchCacheEvictionRevision &+= 1
    }

    /// Adds a further page of one kind to `query`'s results, if they are still kept and still
    /// the run it was loaded for (`SearchResults.id`): a search run again meanwhile starts its
    /// offsets over, and a page from the old run would skip past a page of the new.
    func appendSearchResults(_ ids: [String], to kind: SearchKind, sent: Int, pageSize: Int, for query: String, onto run: UUID) {
        guard searchResultsByQuery[query]?.id == run else { return }
        searchResultsByQuery[query]?.append(ids, to: kind, sent: sent, pageSize: pageSize)
    }

    /// Why the last search for `query` failed, where it was the last to fail.
    func searchFailure(for query: String) -> LoadFailure? {
        failedSearch?.query == query ? failedSearch?.failure : nil
    }

    func setSearchFailure(_ error: any Error, for query: String) {
        failedSearch = FailedSearch(query: query, failure: LoadFailure(error))
    }

    func clearSearchFailure() {
        failedSearch = nil
    }

    /// Whether the search results page has something to show for `query`: its results, or
    /// why it has none.
    func canShowSearch(for query: String) -> Bool {
        searchResults(for: query) != nil || searchFailure(for: query) != nil
    }

    // MARK: - Start Page Actions

    /// Replaces the whole page. Rows are not merged across loads: what was played last changes
    /// with every play, and an entry that no longer came back has dropped off the list.
    func setHomePage(sections: [HomeSection]) {
        homeSections = sections
    }

    /// One range's top lists, after their entities are upserted.
    func setTopContent(_ content: TopContent, for range: TopContentRange) {
        topContent[range] = content
    }

    // MARK: - User Profile Actions

    /// Set user profile
    func setUserProfile(_ profile: UserProfile?) {
        userProfile = profile
    }

    // MARK: - Debug

    #if DEBUG
        /// Dumps the entire store state as pretty-printed JSON to the console
        func debugDumpJSON() {
            struct StoreSnapshot: Encodable {
                let tracks: [String: Track]
                let albums: [String: Album]
                let artists: [String: Artist]
                let playlists: [String: Playlist]
                let artistAlbumIds: [String: [String]]

                let userPlaylistIds: [String]
                let userAlbumIds: [String]
                let userArtistIds: [String]
                let favoriteTrackIds: [String]
                let savedTrackIds: [String]

                let playlistsPagination: PaginationState
                let albumsPagination: PaginationState
                let artistsPagination: PaginationState
                let favoritesPagination: PaginationState

                let searchResultsByQuery: [String: SearchResults]
                let searchResultQueries: [String]

                let homeSections: [HomeSection]
            }

            let snapshot = StoreSnapshot(
                tracks: tracks,
                albums: albums,
                artists: artists,
                playlists: playlists,
                artistAlbumIds: artistAlbumIds,
                userPlaylistIds: userPlaylistIds,
                userAlbumIds: userAlbumIds,
                userArtistIds: userArtistIds,
                favoriteTrackIds: Array(favoriteTrackIds),
                savedTrackIds: savedTrackIds,
                playlistsPagination: playlistsPagination,
                albumsPagination: albumsPagination,
                artistsPagination: artistsPagination,
                favoritesPagination: favoritesPagination,
                searchResultsByQuery: searchResultsByQuery,
                searchResultQueries: searchResultQueries,
                homeSections: homeSections,
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            do {
                let data = try encoder.encode(snapshot)
                if let jsonString = String(data: data, encoding: .utf8) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(jsonString, forType: .string)
                    debugLog("Debug", "AppStore state copied to clipboard (\(jsonString.count) chars)")
                }
            } catch {
                debugLog("Debug", "Failed to encode AppStore state: \(error)")
            }
        }
    #endif
}

struct FailedSearch {
    let query: String
    let failure: LoadFailure
}
