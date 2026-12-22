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

    /// Every artist path now runs on the keymaster grant, which `PartnerAPI` holds itself, so
    /// this service no longer takes a Web API token.
    private let partnerAPI: PartnerAPI
    private let spclientAPI: SpclientAPI

    init(
        store: AppStore,
        partnerAPI: PartnerAPI = PartnerAPI(),
        spclientAPI: SpclientAPI = SpclientAPI(),
    ) {
        self.store = store
        self.partnerAPI = partnerAPI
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
                // The collection lists every followed artist at once, so the first page reads
                // the list and the pages after it are cut from it. Newest first, as Spotify's
                // own apps show them.
                if offset == 0 {
                    let followed = try await self.spclientAPI.libraryItems(set: "artist")
                    // See AlbumService.loadUserAlbums: a superseded run must not write.
                    try Task.checkCancellation()
                    self.libraryOrder = followed
                        .sorted { $0.addedAt > $1.addedAt }
                        .compactMap { SpotifyURI.id(from: $0.uri, kind: "artist") }
                }

                let ids = Array(self.libraryOrder.dropFirst(offset).prefix(Self.libraryPageLimit))
                let fetched = try await self.spclientAPI.artists(ids: ids)
                try Task.checkCancellation()
                self.store.upsertArtists(fetched.compactMap { Artist(spclient: $0.value, id: $0.key) })

                let artistIds = ids.filter { fetched[$0] != nil && self.store.artists[$0] != nil }
                if offset == 0 {
                    self.store.setUserArtistIds(artistIds)
                } else {
                    self.store.appendUserArtistIds(artistIds)
                }

                return (ids.count, self.libraryOrder.count)
            }
        }
    }

    /// How many followed artists one page shows.
    private static let libraryPageLimit = 50

    /// The followed artists in the order shown, read from the collection at the first page.
    private var libraryOrder: [String] = []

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

    /// Loads an artist and their discography.
    ///
    /// Two requests, because the operations divide that way: `queryArtistOverview` knows who
    /// the artist is but returns only a *sample* of releases — ten albums of fifteen for Daft
    /// Punk — while `queryArtistDiscographyAll` returns all thirty-seven and no profile. The
    /// artist page shows the whole discography, so it needs the full list. They run concurrently.
    private func loadArtist(artistId: String) async throws {
        async let overviewTask = partnerAPI.artist(id: artistId)
        async let discographyTask = partnerAPI.artistDiscography(id: artistId)
        let (overview, discography) = try await (overviewTask, discographyTask)

        guard let artist = Artist(pathfinderOverview: overview) else {
            throw PartnerAPIError.emptyPayload
        }

        store.upsertArtist(artist)
        storeReleases(discography.releases, for: artist)
    }

    /// Stores an artist's releases and records their order under the artist.
    ///
    /// The releases carry no artist of their own — they are already nested under one — so the
    /// artist's identity is handed down, exactly as the album view hands its cover art to its
    /// tracks.
    private func storeReleases(_ releases: [PathfinderRelease], for artist: Artist) {
        let albums = releases.compactMap {
            Album(pathfinderRelease: $0, artistId: artist.id, artistName: artist.name)
        }

        store.upsertAlbums(albums)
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
        store.addArtistToUserLibrary(artistId)
    }

    /// Unfollow an artist (remove from followed artists)
    func unfollowArtist(artistId: String) async throws {
        try await spclientAPI.removeFromLibrary(uris: ["spotify:artist:\(artistId)"])

        // Update store on success
        store.removeArtistFromUserLibrary(artistId)
    }
}
