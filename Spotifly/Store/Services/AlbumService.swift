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

    /// Every album path now runs on the keymaster grant, which `PartnerAPI` holds itself — so
    /// this service no longer takes a Web API token at all. Injectable so tests can drive it
    /// without a network.
    private let partnerAPI: PartnerAPI
    private let spclientAPI: SpclientAPI

    /// One run per album ID — see `InFlightRequests`.
    private let albumRequests = InFlightRequests<Void>()

    /// The saved-albums list, whose pages are one run at a time under one key.
    private let listRequests = InFlightRequests<Void>()
    private static let listKey = "user-albums"
    private let notFound = NotFoundMemory(.album)

    private let defaults: UserDefaults
    private static let sortKey = "albumSort"

    /// The order of the saved albums, which Spotify sorts the whole list in. Kept across launches.
    private(set) var sort: AlbumSort

    init(
        store: AppStore,
        partnerAPI: PartnerAPI = PartnerAPI(),
        spclientAPI: SpclientAPI = SpclientAPI(),
        defaults: UserDefaults = .standard,
    ) {
        self.store = store
        self.partnerAPI = partnerAPI
        self.spclientAPI = spclientAPI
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
                // The collection lists every saved album at once, so the first page reads it
                // all and the pages after it are cut from what it read.
                if offset == 0 {
                    let order = try await self.readLibraryOrder()
                    // A force refresh cancels this run and starts another. Cancellation is
                    // cooperative, so without this the superseded page would still be
                    // written — over the reset its replacement just performed.
                    try Task.checkCancellation()
                    self.libraryOrder = order
                }

                let ids = Array(self.libraryOrder.ids.dropFirst(offset).prefix(Self.libraryPageLimit))
                let fetched = try await self.spclientAPI.albums(ids: ids.filter { !self.libraryOrder.read.contains($0) })
                try Task.checkCancellation()
                self.store.upsertAlbums(fetched.compactMap { Album(spclient: $0.value, id: $0.key) })

                // An album Spotify no longer has drops out rather than leaving a blank row.
                let albumIds = ids.filter { self.store.albums[$0] != nil }
                if offset == 0 {
                    self.store.setUserAlbumIds(albumIds)
                } else {
                    self.store.appendUserAlbumIds(albumIds)
                }

                return (ids.count, self.libraryOrder.ids.count)
            }
        }
    }

    /// How many saved albums one page shows.
    private static let libraryPageLimit = 50

    /// The saved albums in the order shown, and those whose metadata was read for the sort.
    private var libraryOrder: (ids: [String], read: Set<String>) = ([], [])

    /// The saved albums from the collection, in the chosen order. The collection keeps them by
    /// uri, with the second each was saved: newest first needs nothing more, but a sort by
    /// title or artist reads every album first, which then needs no reading per page.
    private func readLibraryOrder() async throws -> (ids: [String], read: Set<String>) {
        let saved = try await spclientAPI.libraryItems(set: "collection")
            .filter { $0.uri.hasPrefix("spotify:album:") }
            .sorted { $0.addedAt > $1.addedAt }
        let ids = saved.compactMap { SpotifyURI.id(from: $0.uri, kind: "album") }
        guard sort != .recentlyAdded else { return (ids, []) }

        let fetched = try await spclientAPI.albums(ids: ids)
        try Task.checkCancellation()
        let albums = ids.compactMap { id in fetched[id].flatMap { Album(spclient: $0, id: id) } }
        store.upsertAlbums(albums)

        let sorted = albums.sorted { first, second in
            if sort == .artist, first.artistName != second.artistName {
                return first.artistName.localizedStandardCompare(second.artistName) == .orderedAscending
            }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
        return (sorted.map(\.id), Set(ids))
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
    /// Only what is missing goes over the network. An album opened from the library
    /// list, an artist page or a search result already has its metadata, so just
    /// `/albums/{id}/tracks` is fetched; on a second visit nothing is. Concurrent
    /// callers share one run, and the run outlives a caller whose view was torn
    /// down mid-flight — see `InFlightRequests`.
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

    /// Loads an album and its tracks in **one** request.
    ///
    /// The Web API needed two, and the two-branch shape this replaces existed to skip the
    /// details half when the store already had them. `getAlbum` returns details and tracks
    /// together, so there is no half to skip — an album whose details are cached but whose
    /// tracks are not costs the same request either way, and asking once is simpler than
    /// arranging not to.
    private func loadAlbum(albumId: String) async throws {
        let union = try await partnerAPI.album(id: albumId)

        guard let (album, tracks) = union.entities() else {
            throw PartnerAPIError.emptyPayload
        }

        store.upsertAlbum(album)
        store.upsertTracks(tracks)

        // `getAlbum` reports how many tracks the album has, and the request does not page. A
        // short read would otherwise be a silently truncated album.
        if let total = union.tracksV2?.totalCount, total > tracks.count {
            debugLog("AlbumService", "album \(albumId) returned \(tracks.count) of \(total) tracks")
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
        store.addAlbumToUserLibrary(albumId)
    }

    /// Remove an album from the user's library
    func removeAlbumFromLibrary(albumId: String) async throws {
        try await spclientAPI.removeFromLibrary(uris: ["spotify:album:\(albumId)"])

        // Update store on success
        store.removeAlbumFromUserLibrary(albumId)
    }
}
