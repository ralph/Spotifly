//
//  AlbumService.swift
//  Spotifly
//
//  Service for album-related operations.
//  Handles API calls and updates AppStore on success.
//

import Foundation

@MainActor
@Observable
final class AlbumService {
    private let store: AppStore

    private let spclientAPI: SpclientAPI
    /// Reads an album's tracks, so a track already in the store or already on its way is not
    /// asked for twice.
    private let trackService: TrackService

    /// One run per album ID — see `InFlightRequests`.
    private let albumRequests = InFlightRequests<Void>()

    /// The saved-albums list, whose pages are one run at a time under one key.
    private let listRequests = InFlightRequests<Void>()
    private static let listKey = "user-albums"
    private let notFound = NotFoundMemory(.album)

    private let defaults: UserDefaults
    private static let sortKey = "albumSort"

    /// The order the saved albums are shown in, sorted here. Kept across launches.
    private(set) var sort: AlbumSort

    init(
        store: AppStore,
        spclientAPI: SpclientAPI = SpclientAPI(),
        trackService: TrackService? = nil,
        defaults: UserDefaults = .standard,
    ) {
        self.store = store
        self.spclientAPI = spclientAPI
        self.trackService = trackService ?? TrackService(
            store: store,
            spclientAPI: spclientAPI,
            metadataFetcher: { try await spclientAPI.trackEntities(ids: $0) },
        )
        self.defaults = defaults
        sort = defaults.string(forKey: Self.sortKey).flatMap(AlbumSort.init(rawValue:)) ?? .recentlyAdded
    }

    // MARK: - User Albums

    /// Load the next page of the user's saved albums, or the first if none is loaded.
    func loadUserAlbums(forceRefresh: Bool = false) async throws {
        // Skip if already loaded and not forcing refresh (but only if we actually have data)
        if store.albumsPagination.isLoaded, !forceRefresh, !store.albumsPagination.hasMore, !store.userAlbumIds.isEmpty {
            return
        }

        if forceRefresh {
            listRequests.cancel(Self.listKey)
            store.albumsPagination.reset()
        }

        try await listRequests.run(Self.listKey) {
            try await self.store.loadLibraryPage(\.albumsPagination) { offset in
                // A force refresh cancels this run and starts another. Cancellation is
                // cooperative, so without the checks in `SavedList.page` the superseded page
                // would still be written — over the reset its replacement just performed.
                let page = try await self.saved.page(
                    at: offset,
                    readOrder: self.readLibraryOrder,
                    isStored: { self.store.albums[$0] != nil },
                    fetch: self.spclientAPI.albumEntities(ids:),
                    store: self.store.upsertAlbums,
                )
                if offset == 0 {
                    self.store.setUserAlbumIds(page.ids)
                } else {
                    self.store.appendUserAlbumIds(page.ids)
                }
                return (page.received, page.total)
            }
        }
    }

    private let saved = SavedList()

    /// The saved albums in the chosen order. Newest first is the collection's own order; a sort
    /// by title or artist needs every album's metadata, so it reads what the store lacks first,
    /// and the pages then find it all there.
    private func readLibraryOrder() async throws -> [String] {
        let ids = try await spclientAPI.savedIds(kind: "album")
        guard sort != .recentlyAdded else { return ids }

        let missing = ids.filter { store.albums[$0] == nil }
        let fetched = try await spclientAPI.albumEntities(ids: missing)
        try Task.checkCancellation()
        store.upsertAlbums(Array(fetched.values))

        let albums = ids.compactMap { store.albums[$0] }
        return albums.sorted(by: sort.areInOrder).map(\.id)
    }

    /// Sorts the saved albums anew, reading the list again from its first page.
    func setSort(_ sort: AlbumSort) async throws {
        guard sort != self.sort else { return }
        self.sort = sort
        defaults.set(sort.rawValue, forKey: Self.sortKey)
        try await loadUserAlbums(forceRefresh: true)
    }

    /// Load more albums (pagination)
    func loadMoreAlbums() async throws {
        guard store.albumsPagination.hasMore, !listRequests.isRunning(Self.listKey) else {
            return
        }
        try await loadUserAlbums()
    }

    // MARK: - Album Details

    /// Makes sure the album's metadata *and* its track list are in the store.
    ///
    /// The album's metadata is read each time, since it names the tracks; of those, only the
    /// ones the store lacks go over the network. On a second visit nothing does. Concurrent
    /// callers share one run, and the run outlives a caller whose view was torn down
    /// mid-flight — see `InFlightRequests`.
    func ensureAlbumLoaded(albumId: String) async throws {
        if let album = store.albums[albumId], album.detailsLoaded, album.tracksLoaded {
            return
        }

        try await notFound.load(albumId) {
            try await albumRequests.run(albumId) {
                try await self.loadAlbum(albumId: albumId)
            }
        }
    }

    /// Loads an album and its tracks: the album's metadata names its tracks by id only, so their
    /// names and durations come from their own metadata, through `TrackService`.
    private func loadAlbum(albumId: String) async throws {
        guard let metadata = try await spclientAPI.albums(ids: [albumId])[albumId] else {
            throw PartnerAPIError.notFound(.album)
        }

        let trackIds = metadata.trackIds
        try await trackService.ensureTracksLoaded(trackIds: trackIds)
        try Task.checkCancellation()
        // The rows are whichever tracks resolved, in the album's order: an id here that the
        // store has no track for is a row the album view cannot render.
        let tracks = trackIds.compactMap { store.tracks[$0] }
        guard let album = Album(spclient: metadata, id: albumId, tracks: tracks) else {
            throw PartnerAPIError.emptyPayload
        }

        store.upsertAlbum(album)
        if tracks.count < trackIds.count {
            debugLog("AlbumService", "album \(albumId) resolved \(tracks.count) of \(trackIds.count) tracks")
        }
    }

    // MARK: - Library Management

    /// Save an album to the user's library.
    ///
    /// The same write that saves a track or follows an artist — only the uri differs.
    /// Kept as its own method anyway, because what happens *around* the call is per-kind: this
    /// one updates the album list, and the views calling it know nothing about uris.
    func saveAlbumToLibrary(albumId: String) async throws {
        try await spclientAPI.saveToLibrary(uris: ["spotify:album:\(albumId)"])

        // Update store on success
        saved.add(albumId)
        store.addAlbumToUserLibrary(albumId)
    }

    /// Remove an album from the user's library
    func removeAlbumFromLibrary(albumId: String) async throws {
        try await spclientAPI.removeFromLibrary(uris: ["spotify:album:\(albumId)"])

        // Update store on success
        saved.remove(albumId)
        store.removeAlbumFromUserLibrary(albumId)
    }
}

/// The orders the album list offers, the ones Spotify's own apps offer for it. The collection
/// keeps albums by uri, so they are sorted here.
nonisolated enum AlbumSort: String, CaseIterable, Sendable {
    case recentlyAdded
    case title
    case artist

    /// What the sort menu calls it.
    var title: LocalizedStringResource {
        switch self {
        case .recentlyAdded: "library.sort.recently_added"
        case .title: "library.sort.title"
        case .artist: "library.sort.artist"
        }
    }

    /// Whether `first` comes before `second` by title, or by artist and then title. Newest first
    /// is the order the albums were saved in, which no album says, so it sorts nothing here.
    func areInOrder(_ first: Album, _ second: Album) -> Bool {
        if self == .artist, first.artistName != second.artistName {
            return first.artistName.localizedStandardCompare(second.artistName) == .orderedAscending
        }
        return first.name.localizedStandardCompare(second.name) == .orderedAscending
    }
}
