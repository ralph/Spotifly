//
//  PlaylistService.swift
//  Spotifly
//
//  Service for playlist-related operations.
//  Handles API calls and updates AppStore on success.
//

import Foundation

@MainActor
@Observable
final class PlaylistService {
    private let store: AppStore

    /// One run per playlist ID — see `InFlightRequests`.
    private let playlistRequests = InFlightRequests<Void>()

    /// The user's playlist list, whose pages are one run at a time under one key.
    private let listRequests = InFlightRequests<Void>()
    private static let listKey = "user-playlists"
    private let notFound = NotFoundMemory(.playlist)

    /// The account's own profile. The rootlist is addressed by the account's username, so library
    /// membership cannot change before it has loaded; `UserProfile.id` *is* the username, taken
    /// straight from `user-profile-view`.
    private let profileService: ProfileService

    /// Every playlist read and write: the library's list, a playlist's rows and details, and
    /// the changes to them (`PlaylistChanges.swift`).
    private let spclientAPI: SpclientAPI

    /// Reads the tracks a playlist names, so one already in the store or on its way is not
    /// asked for twice.
    private let trackService: TrackService

    init(
        store: AppStore,
        spclientAPI: SpclientAPI = SpclientAPI(),
        profileService: ProfileService? = nil,
        trackService: TrackService? = nil,
    ) {
        self.store = store
        self.spclientAPI = spclientAPI
        self.trackService = trackService ?? TrackService(store: store, spclientAPI: spclientAPI)
        self.profileService = profileService ?? ProfileService(store: store, spclientAPI: spclientAPI)
    }

    // MARK: - User Playlists

    /// Load the next page of the user's playlists, or the first if none is loaded.
    func loadUserPlaylists(forceRefresh: Bool = false) async throws {
        // Skip if already loaded and not forcing refresh (but only if we actually have data)
        if store.playlistsPagination.isLoaded, !forceRefresh, !store.playlistsPagination.hasMore, !store.userPlaylistIds.isEmpty {
            return
        }

        if forceRefresh {
            listRequests.cancel(Self.listKey)
            store.playlistsPagination.reset()
        }

        try await listRequests.run(Self.listKey) {
            try await self.store.loadLibraryPage(\.playlistsPagination) { offset in
                let page = try await self.spclientAPI.rootlistPage(offset: offset, limit: SavedList.pageLimit)
                // Can be fewer than the page holds: a folder's start and end are rows of their
                // own, skipped here, which shows the playlists inside them flat.
                let rows = page.playlists
                let names = await self.ownerNames(for: rows.compactMap(\.details.ownerUsername))
                // See AlbumService.loadUserAlbums: a superseded run must not write.
                try Task.checkCancellation()

                let playlists = rows.map { id, details in
                    Playlist(
                        rootlist: details,
                        id: id,
                        ownerName: details.ownerUsername.flatMap { names[$0] },
                        mosaic: self.mosaics[id].flatMap { $0.revision == details.revision ? $0.images : nil },
                    )
                }
                self.store.upsertPlaylists(playlists)
                self.makeMosaics(for: rows)

                let playlistIds = playlists.map(\.id)
                if offset == 0 {
                    self.store.setUserPlaylistIds(playlistIds)
                } else {
                    self.store.appendUserPlaylistIds(playlistIds)
                }

                return (page.received, page.length)
            }
        }
    }

    /// The mosaics made for playlists without a cover of their own, with the revision each was
    /// made from: a playlist whose rows changed gets a new one. Nil images means its first rows
    /// held no cover, which is not asked again until the playlist changes.
    private var mosaics: [String: (revision: String?, images: ImageSet?)] = [:]
    private var mosaicsInFlight: Set<String> = []

    /// How many mosaics are made at once; each reads a playlist's first rows and their tracks.
    private static let mosaicsAtOnce = 4

    /// Makes a mosaic for each of these playlists that has no cover and none made from its
    /// current revision, off the page's run, so the list shows before its covers do.
    private func makeMosaics(for rows: [(id: String, details: RootlistPage.Details)]) {
        let wanted = rows.filter { id, details in
            !details.hasCover && mosaics[id]?.revision != details.revision && !mosaicsInFlight.contains(id)
        }
        guard !wanted.isEmpty else { return }
        mosaicsInFlight.formUnion(wanted.map(\.id))

        let api = spclientAPI
        Task {
            for start in stride(from: 0, to: wanted.count, by: Self.mosaicsAtOnce) {
                let wave = wanted[start ..< min(start + Self.mosaicsAtOnce, wanted.count)]
                // No entry for one that failed, which is asked again when the playlist is next read.
                let made = await concurrentValues(for: wave.map(\.id)) { id -> ImageSet?? in
                    do {
                        return try await .some(PlaylistMosaic.images(playlistId: id, api: api))
                    } catch {
                        return nil
                    }
                }
                for (id, details) in wave {
                    mosaicsInFlight.remove(id)
                    guard let images = made[id] else { continue }
                    mosaics[id] = (details.revision, images)
                    if let images {
                        store.updatePlaylistDetails(id: id, images: images)
                    }
                }
            }
        }
    }

    /// Puts in the store the playlists it does not hold yet, read for what a card shows: details,
    /// the owner's name, and a mosaic where there is no cover. One that cannot be read is left
    /// out, as an album or artist Spotify has none of is.
    func ensurePlaylistsListed(ids: [String]) async {
        let missing = ids.filter { store.playlists[$0] == nil }
        guard !missing.isEmpty else { return }
        let api = spclientAPI
        let details = await concurrentValues(for: missing) { try? await api.playlist(id: $0, length: 0).details }
        let names = await ownerNames(for: details.values.compactMap(\.ownerUsername))
        store.upsertPlaylists(details.map { id, details in
            Playlist(rootlist: details, id: id, ownerName: details.ownerUsername.flatMap { names[$0] })
        })
        makeMosaics(for: details.map { ($0.key, $0.value) })
    }

    /// The display names of playlist owners, for the session. An owner whose profile did not
    /// answer is named by the id, as Spotifast does, and not asked again.
    private var knownOwnerNames: [String: String] = [:]

    /// The rootlist names each owner by id only, so the names come from their profiles, a page's
    /// new owners at once. The account's own name is already in the store.
    private func ownerNames(for owners: [String]) async -> [String: String] {
        if let me = store.userProfile {
            knownOwnerNames[me.id] = me.displayName
        }
        let unknown = Array(Set(owners).subtracting(knownOwnerNames.keys))
        let api = spclientAPI
        let found = await concurrentValues(for: unknown) { try? await api.userName(id: $0) }
        for owner in unknown {
            knownOwnerNames[owner] = found[owner] ?? owner
        }
        return knownOwnerNames
    }

    /// Load more playlists (pagination)
    func loadMorePlaylists() async throws {
        guard store.playlistsPagination.hasMore, !listRequests.isRunning(Self.listKey) else {
            return
        }
        try await loadUserPlaylists()
    }

    /// Loads the pages not loaded yet, for a menu that lists every playlist of the user's own; see
    /// `TrackService.loadAllFavorites`.
    func loadAllPlaylists() async {
        while store.playlistsPagination.hasMore, !Task.isCancelled {
            let before = store.playlistsPagination.nextOffset
            try? await loadUserPlaylists()
            guard store.playlistsPagination.nextOffset != before else { return }
        }
    }

    // MARK: - Playlist Details

    /// Makes sure the playlist's metadata *and* its track list are in the store.
    ///
    /// One read for its details and rows, then only the tracks the store lacks; on a second
    /// visit nothing goes over the network. Concurrent callers share one run, and the run
    /// outlives a caller whose view was torn down mid-flight — see `InFlightRequests`.
    func ensurePlaylistLoaded(playlistId: String) async throws {
        guard store.playlists[playlistId]?.tracksLoaded != true else { return }

        try await notFound.load(playlistId) {
            try await playlistRequests.run(playlistId) {
                try await self.loadPlaylist(playlistId: playlistId)
            }
        }
    }

    /// Re-fetches a playlist's track list, ignoring the cached copy.
    ///
    /// Reordering needs exactly this: it updates the store optimistically, so the
    /// cache holds the very order a rollback has to undo. The details and rows come back in
    /// the same read, so the rollback depends on one request, not two.
    ///
    /// It shares `ensurePlaylistLoaded`'s key, and therefore has to keep its
    /// postcondition — a caller can join either one. So a playlist that is somehow
    /// not in the store still gets loaded whole here; this only *adds* the guarantee
    /// that the tracks are freshly fetched.
    ///
    /// A forced reload means the store's copy is already known to be wrong — after an add,
    /// whose rows carry locally generated uids, or after a move, whose order is optimistic. So
    /// if the refetch does not land, the contents are marked stale: left marked loaded, nothing
    /// would fetch them again for the rest of the session, and a `local:` uid is one the
    /// service has never heard of, so the row it names can be neither removed nor moved.
    ///
    /// Not when this run was *superseded*, though. The run that replaced it owns the outcome
    /// and marks the contents stale itself if it fails in turn — which is why this lives here
    /// rather than in each caller's `catch`, where whichever run happened to be cancelled last
    /// would decide.
    func reloadPlaylistTracks(playlistId: String) async throws {
        playlistRequests.cancel(playlistId)

        do {
            try await playlistRequests.run(playlistId) {
                try await self.loadPlaylist(playlistId: playlistId, forceTracks: true)
            }
        } catch {
            // Cancellation reaches here in two forms, because the run can be cut at two
            // points: `loadPlaylist` checks cancellation itself, and `URLSession` reports a
            // cancelled task as a `URLError` rather than a `CancellationError`.
            if !isCancellation(error) {
                store.invalidatePlaylistTracks(for: playlistId)
            }
            throw error
        }
    }

    /// Loads a playlist and its contents: one read for its details and rows, then the tracks
    /// the store lacks, through `TrackService`.
    private func loadPlaylist(playlistId: String, forceTracks: Bool = false) async throws {
        if !forceTracks, let known = store.playlists[playlistId], known.tracksLoaded {
            return
        }

        let (details, rows) = try await spclientAPI.playlist(id: playlistId)
        // A reload can supersede this run; it must not write over the fresher order.
        try Task.checkCancellation()

        // Episodes and local files are not tracks the store can hold, so they get no row.
        let entries = rows.rows.compactMap { row -> PlaylistItem? in
            guard let uid = row.uid, let trackId = SpotifyURI.id(from: row.uri, kind: "track") else { return nil }
            return PlaylistItem(uid: uid, trackId: trackId)
        }
        try await trackService.ensureTracksLoaded(trackIds: entries.map(\.trackId))
        let names = await ownerNames(for: details.ownerUsername.map { [$0] } ?? [])
        try Task.checkCancellation()

        // An item whose track did not resolve would be a row the view cannot render.
        let items = entries.filter { store.tracks[$0.trackId] != nil }
        let totalDurationMs = items.reduce(0) { $0 + (store.tracks[$1.trackId]?.durationMs ?? 0) }
        var playlist = Playlist(
            rootlist: details,
            id: playlistId,
            ownerName: details.ownerUsername.flatMap { names[$0] },
            mosaic: mosaics[playlistId].flatMap { $0.revision == details.revision ? $0.images : nil }
                ?? store.playlists[playlistId]?.images,
        )
        playlist.items = items
        playlist.totalDurationMs = totalDurationMs
        playlist.tracksLoaded = true

        store.upsertPlaylist(playlist)
        store.setPlaylistTracks(items, totalDurationMs: totalDurationMs, for: playlistId)
        makeMosaics(for: [(playlistId, details)])
    }

    // MARK: - Playlist Mutations

    /// Creates a playlist and lists it in the user's library.
    ///
    /// **Two writes where `POST /me/playlists` was one.** The playlist service makes the
    /// playlist and answers its uri; nothing puts it in the library until the rootlist is told
    /// to hold it. Measured 2026-08-14 — the web client sends both.
    func createPlaylist(name: String, description: String? = nil) async throws -> Playlist {
        let owner = try await profileService.require()

        let id = try await spclientAPI.createPlaylist(name: name, description: description)
        try await spclientAPI.addPlaylistToLibrary(username: owner.id, playlistId: id)

        // Built here rather than fetched back: everything a new playlist has is already known,
        // and it is empty by construction — so `tracksLoaded` is true in the strong sense, not
        // as an assumption. See the "cache what was fetched" rule in AGENTS.md.
        let playlist = Playlist(
            id: id,
            name: name,
            description: description,
            images: ImageSet(variants: []),
            uri: "spotify:playlist:\(id)",
            isPublic: false,
            ownerId: owner.id,
            ownerName: owner.displayName,
            items: [],
            totalDurationMs: 0,
            knownTrackCount: 0,
            tracksLoaded: true,
        )

        store.addPlaylistToUserLibrary(playlist)
        return playlist
    }

    /// Renames a playlist, changes its description, or both.
    func updatePlaylistDetails(
        playlistId: String,
        name: String? = nil,
        description: String? = nil,
    ) async throws {
        try await spclientAPI.changePlaylistAttributes(
            id: playlistId,
            name: name,
            description: description,
        )

        store.updatePlaylistDetails(
            id: playlistId,
            name: name,
            description: description,
        )
    }

    /// Sets a playlist's cover from an image file the user picked (`PlaylistCoverImage`).
    func changePlaylistCover(playlistId: String, imageAt url: URL) async throws {
        guard let jpeg = await PlaylistCoverImage.jpeg(contentsOf: url) else {
            throw PlaylistCoverError.notAnImage
        }
        try await spclientAPI.changePlaylistCover(id: playlistId, jpeg: jpeg)
        await refreshCover(of: playlistId)
    }

    /// Takes a playlist's cover away, so Spotify shows its own again.
    func removePlaylistCover(playlistId: String) async throws {
        try await spclientAPI.removePlaylistCover(id: playlistId)
        await refreshCover(of: playlistId)
    }

    /// Reads a playlist's cover again after a change, which answers nothing about the sizes
    /// Spotify makes of it: the store's `ImageSet` would go on showing the old one. One row,
    /// since nothing else moved. The change went through either way, so a failed read
    /// leaves the old cover until the playlist is next loaded.
    private func refreshCover(of playlistId: String) async {
        do {
            let (details, _) = try await spclientAPI.playlist(id: playlistId, length: 1)
            if details.hasCover {
                store.updatePlaylistDetails(id: playlistId, images: ImageSet(rootlistPictures: details.attributes?.pictureSize))
            } else {
                // None, until there is a mosaic: a playlist without songs gets none.
                store.updatePlaylistDetails(id: playlistId, images: ImageSet(variants: []))
                makeMosaics(for: [(playlistId, details)])
            }
        } catch {
            debugLog("PlaylistService", "Cover of \(playlistId) not read again: \(error)")
        }
    }

    /// Deletes a playlist — which is to say, drops it from the user's library.
    ///
    /// The same call as `unfollowPlaylist` below, and the Web API said so too: `DELETE
    /// /playlists/{id}/followers` served both. The two names are kept because the two menu
    /// items mean different things to the person clicking them.
    func deletePlaylist(playlistId: String) async throws {
        try await removeFromLibrary(playlistId: playlistId)
    }

    /// Stops following someone else's playlist.
    func unfollowPlaylist(playlistId: String) async throws {
        try await removeFromLibrary(playlistId: playlistId)
    }

    private func removeFromLibrary(playlistId: String) async throws {
        let owner = try await profileService.require()
        try await spclientAPI.removePlaylistFromLibrary(
            username: owner.id,
            playlistId: playlistId,
        )

        store.removePlaylistFromUserLibrary(playlistId)
    }

    /// Follows (saves) a playlist into the user's library.
    func followPlaylist(playlistId: String) async throws {
        let owner = try await profileService.require()
        try await spclientAPI.addPlaylistToLibrary(username: owner.id, playlistId: playlistId)

        store.addPlaylistToUserLibraryById(playlistId)
    }

    // MARK: - Track Operations

    /// Add tracks to a playlist
    func addTracksToPlaylist(
        playlistId: String,
        trackIds: [String],
    ) async throws {
        try await spclientAPI.appendToPlaylist(id: playlistId, uris: trackIds.map { "spotify:track:\($0)" })

        // Optimistically, then reload. The change does not answer the uids Spotify assigned,
        // and a row without its real uid cannot be removed or reordered — so the placeholder
        // rows exist only long enough for the refresh to replace them.
        for trackId in trackIds {
            store.addTrackToPlaylist(trackId, playlistId: playlistId)
        }

        // The tracks are in the playlist either way, so a reload that fails, or that the next add
        // supersedes, is no failure to add: reported as one, it had people add a song twice. A
        // failed reload marks the contents stale on its own (`reloadPlaylistTracks`).
        try? await reloadPlaylistTracks(playlistId: playlistId)
    }

    /// Remove **occurrences** from a playlist, named by uid.
    ///
    /// Not by track id, and there is deliberately no by-track-id variant to fall back to: a
    /// playlist can hold the same song more than once, the Web API path this replaces removed
    /// every copy of it, and the interim version here removed whichever copy came first. A uid
    /// names the row the user actually chose, and every caller now has one.
    func removePlaylistItems(
        playlistId: String,
        uids: [String],
    ) async throws {
        do {
            try await spclientAPI.removeFromPlaylist(id: playlistId, uids: uids)
        } catch SpclientError.playlistChanged {
            // The rows on screen named a row that is gone, so they are out of date. Reloading
            // lets a retry name rows that exist; a failed reload marks them stale itself.
            try? await reloadPlaylistTracks(playlistId: playlistId)
            throw SpclientError.playlistChanged
        }

        for uid in uids {
            store.removePlaylistItem(uid: uid, playlistId: playlistId)
        }
    }

    /// The order shown while a row is dragged, written into the store so the list redraws. The
    /// drop reads the order back to name the move (`movePlaylistItem`), whose reload then puts
    /// in the order the server applied.
    func previewMove(playlistId: String, fromIndex: Int, toIndex: Int) {
        store.movePlaylistTrack(playlistId: playlistId, fromIndex: fromIndex, toIndex: toIndex)
    }

    /// Move one item to sit before another, both named by uid.
    func movePlaylistItem(
        playlistId: String,
        uid: String,
        beforeUid: String?,
    ) async throws {
        try await spclientAPI.moveInPlaylist(id: playlistId, uid: uid, beforeUid: beforeUid)

        // Re-fetch to pick up the order the server actually applied
        try await reloadPlaylistTracks(playlistId: playlistId)
    }
}

nonisolated enum PlaylistCoverError: Error, LocalizedError {
    case notAnImage

    var errorDescription: String? {
        String(localized: "error.cover_not_an_image")
    }
}
