//
//  ArtistService.swift
//  Spotifly
//
//  Service for artist-related operations.
//  Handles API calls and updates AppStore on success.
//

import Foundation

@MainActor
@Observable
final class ArtistService {
    private let store: AppStore

    /// One run per artist ID — see `InFlightRequests`.
    private let artistRequests = InFlightRequests<Void>()

    /// The followed-artists list, whose pages are one run at a time under one key.
    private let listRequests = InFlightRequests<Void>()
    private static let listKey = "user-artists"
    private let notFound = NotFoundMemory(.artist)

    /// The artist page, the followed artists and following: metadata and the collection service.
    private let spclientAPI: SpclientAPI

    init(store: AppStore, spclientAPI: SpclientAPI = SpclientAPI()) {
        self.store = store
        self.spclientAPI = spclientAPI
    }

    // MARK: - User Artists (Followed)

    /// Load the next page of followed artists, or the first if none is loaded.
    func loadUserArtists(forceRefresh: Bool = false) async throws {
        // Skip if already loaded and not forcing refresh (but only if we actually have data)
        if store.artistsPagination.isLoaded, !forceRefresh, !store.artistsPagination.hasMore, !store.userArtistIds.isEmpty {
            return
        }

        if forceRefresh {
            listRequests.cancel(Self.listKey)
            store.artistsPagination.reset()
        }

        try await listRequests.run(Self.listKey) {
            try await self.store.loadLibraryPage(\.artistsPagination) { offset in
                // Newest first, as Spotify's own apps show them. See AlbumService.loadUserAlbums
                // for why `SavedList.page` checks cancellation.
                let page = try await self.saved.page(
                    at: offset,
                    readOrder: { try await self.spclientAPI.savedIds(kind: "artist") },
                    isStored: { self.store.artists[$0] != nil },
                    fetch: self.spclientAPI.artistEntities(ids:),
                    store: self.store.upsertArtists,
                )
                if offset == 0 {
                    self.store.setUserArtistIds(page.ids)
                } else {
                    self.store.appendUserArtistIds(page.ids)
                }
                return (page.received, page.total)
            }
        }
    }

    private let saved = SavedList()

    /// Load more artists (pagination)
    func loadMoreArtists() async throws {
        guard store.artistsPagination.hasMore, !listRequests.isRunning(Self.listKey) else {
            return
        }
        try await loadUserArtists()
    }

    // MARK: - Artist Details

    /// Makes sure the artist's details *and* their album list are in the store.
    ///
    /// The album list used to live in `ArtistDetailView`'s `@State`, so it was
    /// re-fetched on every visit and thrown away again. Now it is cached in the
    /// store like album and playlist tracks are, and a second visit issues nothing.
    /// Concurrent callers share one run, and the run outlives a caller whose view
    /// was torn down mid-flight — see `InFlightRequests`.
    func ensureArtistLoaded(artistId: String) async throws {
        guard store.artists[artistId] == nil || store.artistAlbumIds[artistId] == nil else { return }

        try await notFound.load(artistId) {
            try await artistRequests.run(artistId) {
                try await self.loadArtist(artistId: artistId)
            }
        }
    }

    /// Loads an artist and their discography from spclient's metadata: the artist names every
    /// release, and each release is read for its name, cover, date and track count.
    private func loadArtist(artistId: String) async throws {
        guard let metadata = try await spclientAPI.artists(ids: [artistId])[artistId] else {
            throw PartnerAPIError.notFound(.artist)
        }
        guard let artist = Artist(spclient: metadata, id: artistId) else {
            throw PartnerAPIError.emptyPayload
        }
        let releaseIds = metadata.releaseIds
        // An album the store already knows with its type and date is not read again. One from the
        // start page or a search may lack them, and the page groups and sorts by both.
        let known = Dictionary(uniqueKeysWithValues: releaseIds.compactMap { id in
            store.albums[id].flatMap { $0.albumType != nil && $0.releaseDate != nil ? (id, $0) : nil }
        })
        let fetched = try await spclientAPI.albumEntities(ids: releaseIds.filter { known[$0] == nil })
        try Task.checkCancellation()

        // Newest first, as the web player lists them. The dates sort as text, being ISO, and the
        // sort is stable, so releases of one day keep the artist's order.
        let albums = releaseIds.compactMap { known[$0] ?? fetched[$0] }.sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }
        store.upsertArtist(artist)
        store.upsertAlbums(Array(fetched.values))
        store.setArtistAlbums(albums.map(\.id), for: artist.id)
    }

    // MARK: - Follow/Unfollow Artist

    /// Follow an artist (add to followed artists).
    ///
    /// Following *is* saving, as far as the collection service is concerned: the same write that
    /// saves a track or an album, with an artist uri, which it keeps in its own set. The Web API's separate `/me/following` endpoints
    /// are gone.
    func followArtist(artistId: String) async throws {
        try await spclientAPI.saveToLibrary(uris: ["spotify:artist:\(artistId)"])

        // Update store on success
        saved.add(artistId)
        store.addArtistToUserLibrary(artistId)
    }

    /// Unfollow an artist (remove from followed artists)
    func unfollowArtist(artistId: String) async throws {
        try await spclientAPI.removeFromLibrary(uris: ["spotify:artist:\(artistId)"])

        // Update store on success
        saved.remove(artistId)
        store.removeArtistFromUserLibrary(artistId)
    }
}
