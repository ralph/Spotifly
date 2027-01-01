//
//  SpclientAPI.swift
//  Spotifly
//
//  The REST half of the client's own API, at spclient.wg.spotify.com, and the image upload
//  beside it.
//

import Foundation

nonisolated enum SpclientError: Error, LocalizedError {
    case invalidId(String)
    case preflightRejected(Int)
    case requestFailed(Int, String)
    case malformedResponse
    /// A library write asked for before the profile loaded. The rootlist is addressed by the
    /// account's own username, so there is no way to name it yet.
    case accountUnknown
    /// A row named by uid is no longer in the playlist, which changed since the app read it.
    case playlistChanged

    var errorDescription: String? {
        switch self {
        case let .invalidId(id):
            "\(id) is not a Spotify id"
        case .accountUnknown:
            "Your account has not finished loading"
        case .playlistChanged:
            "The playlist changed elsewhere. Reload it and try again"
        case let .preflightRejected(status):
            "Spotify rejected the preflight (HTTP \(status))"
        case let .requestFailed(status, detail):
            detail.isEmpty
                ? "Spotify rejected the request (HTTP \(status))"
                : "Spotify rejected the request (HTTP \(status)): \(detail)"
        case .malformedResponse:
            "The Spotify response could not be read"
        }
    }

    /// **Spotify declining, rather than something being wrong.**
    ///
    /// A connect-state command can fail because the target device or the current playback
    /// state does not permit it, and neither is a fault the user can act on:
    ///
    /// - `403 skip_to_prev_restricted / no_prev_track` — Previous with nothing behind it.
    /// - `400 DEVICE_DOES_NOT_SUPPORT_COMMAND` — an iPhone will not take a remote volume
    ///   change, which is iOS policy rather than a Spotify one.
    ///
    /// Measured on 2026-08-13: thirteen of twenty-eight commands in one session came back this
    /// way, every one of them a control the user had pressed deliberately. Reporting them as
    /// errors makes the app look broken while it is behaving correctly.
    var isDeclined: Bool {
        guard case let .requestFailed(status, detail) = self else { return false }

        return (status == 403 && detail.contains("restricted"))
            || detail.contains("DEVICE_DOES_NOT_SUPPORT_COMMAND")
    }

    /// Whether this is Spotify saying there is nothing before the current track.
    var isNoPreviousTrack: Bool {
        guard case let .requestFailed(_, detail) = self else { return false }
        return detail.contains("no_prev_track")
    }
}

/// Track metadata as `metadata/4` returns it.
///
/// Deliberately a partial view. The endpoint returns considerably more than this — licensor
/// uuids, catalogue insertion dates, per-format file ids — and decoding fields nothing reads
/// only creates work when Spotify adds another one.
nonisolated struct SpclientTrack: Decodable, Sendable {
    struct Artist: Decodable, Sendable {
        let gid: String?
        let name: String?
    }

    struct Album: Decodable, Sendable {
        struct CoverGroup: Decodable, Sendable {
            struct Image: Decodable, Sendable {
                let fileId: String?
                let width: Int?
                let height: Int?

                enum CodingKeys: String, CodingKey {
                    case fileId = "file_id"
                    case width
                    case height
                }
            }

            let image: [Image]?
        }

        let gid: String?
        let name: String?
        let coverGroup: CoverGroup?

        enum CodingKeys: String, CodingKey {
            case gid
            case name
            case coverGroup = "cover_group"
        }
    }

    /// Where the track may play. Asked for with `market=from_token`, the answer is already the
    /// account's: a track its market does not have lists a restriction allowed in no country.
    struct Restriction: Decodable, Sendable {
        let countriesAllowed: String?
        /// The tiers it is for, as librespot reads them; none named in any answer seen.
        let catalogues: [String]?

        enum CodingKeys: String, CodingKey {
            case countriesAllowed = "countries_allowed"
            case catalogues = "catalogue_str"
        }

        /// Whether it keeps a Premium account, the only kind that plays here, from the track
        /// everywhere. One for another tier does not, as librespot counts only the account's.
        var withholds: Bool {
            countriesAllowed == "" && catalogues.map { $0.contains("premium") } != false
        }
    }

    /// Another release of the track that does play in the account's market, which Spotify's
    /// clients play in its place: relinking. Only whether there is one matters here.
    struct Alternative: Decodable, Sendable {}

    let gid: String?
    let name: String?
    let album: Album?
    let artist: [Artist]?
    let duration: Int?
    let number: Int?
    let discNumber: Int?
    let restriction: [Restriction]?
    let alternative: [Alternative]?

    enum CodingKeys: String, CodingKey {
        case gid
        case name
        case album
        case artist
        case duration
        case number
        case discNumber = "disc_number"
        case restriction
        case alternative
    }

    var artistNames: [String] {
        (artist ?? []).compactMap(\.name)
    }

    /// Whether Spotify withholds the track from the account: a restriction allows it nowhere,
    /// and no alternative plays in its place.
    ///
    /// Measured 2026-10-01 on 52 tracks of a library: 18 had `countries_allowed: ""`, 17 of them
    /// with an alternative, and those play, relinked. The one without was "Girlfriend (feat.
    /// Dâm-Funk)", which pathfinder calls `COUNTRY_RESTRICTED` and which has no file to play.
    var isWithheld: Bool {
        (restriction ?? []).contains(where: \.withholds) && (alternative ?? []).isEmpty
    }
}

/// Reads metadata and contexts from `spclient.wg.spotify.com`, and writes playlists and Connect
/// commands there; a playlist's cover image goes up to `image-upload.spotify.com`.
///
/// Same two credentials as `PartnerAPI` — bearer plus client token — but plain REST rather than
/// persisted queries, which makes this the more stable half to depend on: there are no query
/// hashes to rotate, and an entity comes back whole rather than field-selected.
nonisolated struct SpclientAPI: Sendable {
    static let baseURL = URL(string: "https://spclient.wg.spotify.com/")!

    typealias Transport = SpotifyCredentials.Transport

    private let credentials: SpotifyCredentials

    /// The signed-in account's username, which the collection service is addressed by.
    private let username: @Sendable () async -> String?

    init(
        credentials: SpotifyCredentials = .live,
        username: @escaping @Sendable () async -> String? = signedInUsername,
    ) {
        self.credentials = credentials
        self.username = username
    }

    private static func signedInUsername() async -> String? {
        await KeymasterSession.shared.username
    }

    /// Track metadata for a base62 id, the form the rest of the app uses.
    func track(id: String) async throws -> SpclientTrack {
        try await metadata(SpclientTrack.self, kind: "track", id: id)
    }

    /// One entity's metadata, `metadata/4/<kind>/<gid>`: a track, an album or an artist.
    private func metadata<Entity: Decodable>(_: Entity.Type, kind: String, id: String) async throws -> Entity {
        guard let gid = SpotifyGID.gid(fromBase62: id) else {
            throw SpclientError.invalidId(id)
        }

        let url = Self.baseURL.appending(path: "metadata/4/\(kind)/\(gid)")
        return try await decode(Entity.self, from: get(url))
    }

    /// How many metadata requests are allowed to be in the air at once.
    ///
    /// `metadata/4` addresses one entity per request, where the Web API's `/v1/tracks` took
    /// fifty ids at a time, so a queue hydration that was one request is now one per track.
    /// Capped rather than unbounded: a fifty-track batch fired at once is a burst Spotify has
    /// no reason to tolerate, and the waves cost little when the requests are small.
    ///
    /// The batching endpoint the real client uses for this is `extended-metadata`, which is
    /// protobuf (`plans/done/single-grant-partner-api.md`, task 6). Move this there if the
    /// request volume ever shows up.
    static let metadataConcurrency = 8

    /// Track metadata for many ids, keyed by the id that was asked for.
    ///
    /// Ids Spotify has no track for are absent from the result rather than an error, matching
    /// what `/v1/tracks` did with its positional nulls — callers read the absence as "asked,
    /// and there is nothing". Every other failure throws, because `TrackService` remembers an
    /// absent id and stops asking for it: a request that failed for a reason that might not
    /// recur must not be recorded as a track that does not exist.
    func tracks(ids: [String]) async throws -> [String: SpclientTrack] {
        try await metadataBatch(SpclientTrack.self, kind: "track", ids: ids)
    }

    /// Album metadata for many ids, read as `tracks(ids:)` reads tracks.
    func albums(ids: [String]) async throws -> [String: SpclientAlbum] {
        try await metadataBatch(SpclientAlbum.self, kind: "album", ids: ids)
    }

    /// Artist metadata for many ids, read as `tracks(ids:)` reads tracks.
    func artists(ids: [String]) async throws -> [String: SpclientArtist] {
        try await metadataBatch(SpclientArtist.self, kind: "artist", ids: ids)
    }

    /// Up to `metadataConcurrency` reads in the air, a new one starting as each finishes, so a
    /// slow answer holds up one slot rather than a whole wave.
    private func metadataBatch<Entity: Decodable & Sendable>(
        _: Entity.Type,
        kind: String,
        ids: [String],
    ) async throws -> [String: Entity] {
        var found: [String: Entity] = [:]
        try await withThrowingTaskGroup(of: (String, Entity?).self) { group in
            var pending = ids.makeIterator()
            func startNext() {
                guard let id = pending.next() else { return }
                group.addTask { try await (id, metadataIfPresent(Entity.self, kind: kind, id: id)) }
            }
            for _ in 0 ..< Self.metadataConcurrency {
                startNext()
            }
            for try await (id, entity) in group {
                found[id] = entity
                startNext()
            }
        }
        return found
    }

    /// Nil for the two cases that mean "there is no such entity", so they can be told apart
    /// from a request that merely failed.
    private func metadataIfPresent<Entity: Decodable>(_: Entity.Type, kind: String, id: String) async throws -> Entity? {
        do {
            return try await metadata(Entity.self, kind: kind, id: id)
        } catch let SpclientError.requestFailed(status, _) where status == 404 {
            return nil
        } catch SpclientError.invalidId {
            return nil
        }
    }

    // MARK: - Connect state

    /// Sends a player command to the device currently holding playback.
    ///
    /// Replaces the `/me/player/*` transport endpoints. `from` is this app's own device id and
    /// `to` is the active one — and the source segment is **not validated**: the backend derives
    /// it from the session, which is why librespot's own transfer passes its own id for both
    /// sides. Measured with three different `from` values on 2026-08-13, all accepted.
    func sendCommand(_ command: ConnectCommand, from: String, to: String) async throws {
        try await send(
            method: "POST",
            path: "connect-state/v1/player/command/from/\(from)/to/\(to)",
            body: ConnectCommandEnvelope(command),
        )
    }

    /// Hands playback to `to`.
    ///
    /// `POST /connect-state/v1/connect/transfer/from/{from}/to/{to}`, the call
    /// librespot makes (`SpClient::transfer`). Its own path again, beside
    /// volume rather than among the player commands, and no body in the plain
    /// case — librespot passes `None` for the optional `TransferRequest`. What
    /// was paused then stays paused, and what played plays on; `playing` says
    /// which of the two it is to be.
    ///
    /// **The backend does not check `from`**: naming the same device on both
    /// sides pulls playback to it from whichever device holds it, which is how
    /// librespot takes over. With nobody active it hands `to` the last playback,
    /// which is how Play starts Soloist (`PlaybackViewModel.resume`).
    ///
    /// This replaces a `PUT /me/player` on `api.spotify.com`, which could never
    /// have worked: the only token this app holds comes from the desktop client
    /// id, and that id is answered with 429 by every Web API endpoint — see
    /// `KeymasterAuth.clientId`.
    func transferPlayback(from: String, to: String, playing: Bool? = nil) async throws {
        try await send(
            method: "POST",
            path: "connect-state/v1/connect/transfer/from/\(from)/to/\(to)",
            encoded: playing.map { Data(#"{"transfer_options":{"restore_paused":"\#($0 ? "resume" : "pause")"}}"#.utf8) },
        )
    }

    /// Sets a remote device's volume. Its own path and its own verb, unlike every other command.
    func setVolume(percent: Int, from: String, to: String) async throws {
        try await send(
            method: "PUT",
            path: "connect-state/v1/connect/volume/from/\(from)/to/\(to)",
            body: ConnectVolume(percent: percent),
        )
    }

    // MARK: - Playback settings

    /// The quality Spotify has stored for a Connect device (`PlaybackSettings`). A POST, but a
    /// read, so asked again after a failure that may pass.
    func audioQuality(deviceId: String) async throws -> AudioQuality? {
        let response = try await send(
            method: "POST",
            path: PlaybackSettings.path + "GetDeviceSettings",
            encoded: PlaybackSettings.readRequest(deviceId: deviceId),
            format: "application/x-protobuf",
            reading: true,
        )
        return PlaybackSettings.quality(in: response)
    }

    /// Stores the quality a Connect device streams at; it plays at it from the next song.
    func setAudioQuality(_ quality: AudioQuality, deviceId: String) async throws {
        try await send(
            method: "POST",
            path: PlaybackSettings.path + "WriteDeviceValue",
            encoded: PlaybackSettings.writeRequest(quality, deviceId: deviceId),
            format: "application/x-protobuf",
        )
    }

    // MARK: - Song radio

    /// The playlist Spotify makes as a track's radio ("The Letter Radio"), asked for as the web
    /// player's "Go to song radio" asks (measured 2026-12-06). It starts with the track itself;
    /// the `spotify:station:track:` context does not, on Soloist.
    func radioPlaylist(seedTrackUri: String) async throws -> String {
        var request = URLRequest(url: Self.baseURL
            .appending(path: "inspiredby-mix/v2/seed_to_playlist/\(seedTrackUri)")
            .appending(queryItems: [URLQueryItem(name: "response-format", value: "json")]))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let reply = try await decode(SeedPlaylistReply.self, from: send(request, reading: true))
        guard let uri = reply.mediaItems.first?.uri else { throw SpclientError.malformedResponse }
        return uri
    }

    /// `{"total": 1,"mediaItems": [{"uri": "spotify:playlist:…"}]}`.
    private struct SeedPlaylistReply: Decodable {
        struct Item: Decodable {
            let uri: String
        }

        let mediaItems: [Item]
    }

    // MARK: - Context resolve

    /// The tracks queueing `uri` means: the track itself, or the tracks of the album or playlist
    /// it names, which go to the device that plays one connect-state command each
    /// (`PlaybackViewModel.addToQueue`). `deviceId` is the session's own device, which the
    /// resolver is asked for.
    ///
    /// "Play next" on an album or a playlist hands over the context's uri. It used to be
    /// enqueued as it was, so the player was later asked to load an album as a track, failed,
    /// and stopped playback there.
    func queueableTracks(for uri: String, deviceId: String) async throws -> [String] {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = SpotifyURI.trackId(from: trimmed) {
            return ["spotify:track:\(id)"]
        }
        return try await resolveContext(trimmed, deviceId: deviceId).tracks
    }

    /// How many of a context's pages are fetched at most. An album or a playlist comes whole
    /// well within it: a 150-track playlist came in one page.
    private static let pageLimit = 10

    /// An ordered track list resolved from a context uri.
    struct ResolvedContext: Sendable {
        var tracks: [String]
        /// The page after these tracks, where the resolve stopped short of the end.
        var nextPageUrl: String?
    }

    /// Resolves an album or playlist uri into its tracks, via spclient's context resolver — the
    /// same source Spotify's own clients use, and one that handles every context shape uniformly.
    ///
    /// Its next pages are followed, up to `pageLimit` pages in all, and the page after them named
    /// as `nextPageUrl`. A later page that fails leaves the pages before it; only the first
    /// failing fails the resolve.
    func resolveContext(_ contextUri: String, deviceId: String) async throws -> ResolvedContext {
        let encodedUri = contextUri.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? contextUri

        var context = try await contextPage("/context-resolve/v1/\(encodedUri)?device_id=\(deviceId)")
        for _ in 1 ..< Self.pageLimit {
            guard let next = context.nextPageUrl else { break }
            do {
                let page = try await contextPage(Self.nextPagePath(next))
                context.tracks += page.tracks
                context.nextPageUrl = page.nextPageUrl
            } catch where !(error is CancellationError) {
                debugLog("SpclientAPI", "Context page failed, keeping \(context.tracks.count) track(s): \(error)")
                context.nextPageUrl = nil
                break
            }
        }

        debugLog("SpclientAPI", "Context resolved: \(context.tracks.count) track(s)\(context.nextPageUrl == nil ? "" : ", more to come")")
        return context
    }

    /// One page of a context, at `path` of spclient. A read, so asked again after a refused
    /// client token or a failure that may pass, as `get` is, but without its preflight and
    /// `market`, which the resolver was never sent.
    private func contextPage(_ path: String) async throws -> ResolvedContext {
        guard let url = URL(string: path, relativeTo: Self.baseURL)?.absoluteURL else {
            throw SpclientError.malformedResponse
        }
        debugLog("SpclientAPI", "[GET] \(url.absoluteString.prefix(120))")
        var request = URLRequest(url: url)
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let sent = try await credentials.read(request)
        guard sent.status == 200 else {
            debugLog("SpclientAPI", "Context resolve failed (HTTP \(sent.status)): \(String(decoding: sent.body.prefix(200), as: UTF8.self))")
            throw SpclientError.requestFailed(sent.status, String(decoding: sent.body.prefix(300), as: UTF8.self))
        }
        return Self.parseContextReport(sent.body)
    }

    /// Where a context's next page is asked for. An `hm://` url names a path of spclient's own,
    /// as librespot's `get_next_page` and go-librespot's `hmRequestUrl` read it: asked of the
    /// resolver, one was answered 404, and failed the whole resolve (2026-10-02). Anything else
    /// goes through the resolver.
    static func nextPagePath(_ url: String) -> String {
        guard url.hasPrefix("hm://") else { return "/context-resolve/v1/\(url)" }
        return "/" + url.dropFirst("hm://".count)
    }

    /// Parses the context resolver's answer. Despite the protobuf `Accept` header the endpoint
    /// replies **JSON**: `{metadata, pages: [{tracks: [{uri, uid}], next_page_url}], uri}`.
    static func parseContextReport(_ data: Data) -> ResolvedContext {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ResolvedContext(tracks: [])
        }

        var tracks: [String] = []
        var nextPageUrl: String?

        // A next page fetched at its `hm://` url is one page of its own, `{tracks, next_page_url}`,
        // as go-librespot's `loadPage` reads it.
        let pages = json["pages"] as? [[String: Any]] ?? [json]
        for page in pages {
            let pageTracks = page["tracks"] as? [[String: Any]] ?? []
            tracks += pageTracks.compactMap { $0["uri"] as? String }
            if nextPageUrl == nil {
                nextPageUrl = page["next_page_url"] as? String
            }
        }

        return ResolvedContext(tracks: tracks, nextPageUrl: nextPageUrl)
    }

    // MARK: - Playlist attributes

    /// Creates a playlist and answers its id.
    ///
    /// **The new playlist is not in the library yet.** Creating it and listing it are separate
    /// writes here, where `POST /me/playlists` did both — see `PlaylistService`, which follows
    /// this with `addToLibrary`.
    func createPlaylist(name: String, description: String? = nil) async throws -> String {
        let data = try await send(
            method: "POST",
            path: "playlist/v2/playlist",
            body: PlaylistCreation(name: name, description: description),
        )

        guard let id = try SpotifyURI.id(from: decode(PlaylistCreationReply.self, from: data).uri) else {
            throw SpclientError.malformedResponse
        }

        return id
    }

    /// Renames a playlist, changes its description, or both. A nil field is left alone.
    func changePlaylistAttributes(
        id: String,
        name: String? = nil,
        description: String? = nil,
    ) async throws {
        try await changePlaylist(id: id, [.attributes(name: name, description: description)])
    }

    /// One change to a playlist, made against `baseRevision` where it names rows by position.
    private func changePlaylist(id: String, _ ops: [PlaylistOp], baseRevision: String? = nil) async throws {
        try await send(
            method: "POST",
            path: "playlist/v2/playlist/\(id)/changes",
            body: PlaylistListChanges(ops, baseRevision: baseRevision),
        )
    }

    // MARK: - Playlist rows

    /// Adds tracks at the end of a playlist.
    func appendToPlaylist(id: String, uris: [String]) async throws {
        try await changePlaylist(id: id, [.append(uris: uris)])
    }

    /// Removes the rows named by uid, each exactly that row: another copy of the same song stays.
    ///
    /// The service removes by position, so the rows are read first. A removal names the song it
    /// expects at its index, so a playlist that changed since is refused rather than edited
    /// wrongly, and the removals go highest index first, so each leaves the next one's index
    /// standing. Spotifast removes rows the same way.
    func removeFromPlaylist(id: String, uids: [String]) async throws {
        let current = try await playlistRows(id: id)
        let indices = try Set(current.indices(ofUids: uids)).sorted(by: >)
        try await changePlaylist(
            id: id,
            indices.map { PlaylistOp.removeRow(at: $0, uri: current.rows[$0].uri) },
            baseRevision: current.revision,
        )
    }

    /// Moves the row named by `uid` before the row named by `beforeUid`, or to the end.
    func moveInPlaylist(id: String, uid: String, beforeUid: String?) async throws {
        let current = try await playlistRows(id: id)
        let from = try current.indices(ofUids: [uid])[0]
        let to = try beforeUid.map { try current.indices(ofUids: [$0])[0] } ?? current.rows.count
        try await changePlaylist(id: id, [.moveRow(at: from, to: to)], baseRevision: current.revision)
    }

    /// A playlist's revision and every row.
    func playlistRows(id: String) async throws -> PlaylistRows {
        try await playlistRead(id: id, decorate: "revision", length: PlaylistRows.maximum).rows
    }

    /// A playlist's details and its rows: `length` from the first, all of them by default.
    /// Spotify answering 404 is `PartnerAPIError.notFound(.playlist)`.
    func playlist(id: String, length: Int = PlaylistRows.maximum) async throws -> (details: RootlistPage.Details, rows: PlaylistRows) {
        do {
            let read = try await playlistRead(id: id, decorate: "revision,attributes,length,owner", length: length)
            return (read.details, read.rows)
        } catch let SpclientError.requestFailed(status, _) where status == 404 {
            throw PartnerAPIError.notFound(.playlist)
        }
    }

    /// A playlist's revision and its first `length` rows, which may be all of them or not.
    func firstRows(id: String, length: Int) async throws -> PlaylistRows {
        try await playlistRead(id: id, decorate: "revision", length: length).rows
    }

    /// One page of Liked Songs, newest first, with how many it holds (`LikedSongs`).
    func likedSongsPage(offset: Int, limit: Int = LikedSongs.pageLimit) async throws -> PlaylistRows {
        try await playlistRead(id: LikedSongs.id, decorate: "revision,length", from: offset, length: limit).rows
    }

    /// A playlist read: what `decorate` names, and `length` rows from `from`. Asked for every row a
    /// playlist can hold, it must get them: a partial list would put the wrong song at an index.
    private func playlistRead(id: String, decorate: String, from: Int = 0, length: Int) async throws -> PlaylistRead {
        var request = URLRequest(url: Self.baseURL.appending(path: "playlist/v2/playlist/\(id)").appending(queryItems: [
            URLQueryItem(name: "decorate", value: decorate),
            URLQueryItem(name: "from", value: String(from)),
            URLQueryItem(name: "length", value: String(length)),
        ]))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let read = try await decodePlaylist(send(request, reading: true))
        if length >= PlaylistRows.maximum, read.rows.contents.truncated == true {
            throw SpclientError.malformedResponse
        }
        return read
    }

    /// Off the caller's actor, which is the main one: an answer can hold thousands of rows.
    @concurrent
    private func decodePlaylist(_ data: Data) async throws -> PlaylistRead {
        try decode(PlaylistRead.self, from: data)
    }

    // MARK: - Library

    /// One page of the account's playlists, `limit` rows from `offset` (`RootlistPage`).
    func rootlistPage(offset: Int, limit: Int) async throws -> RootlistPage {
        let username = try await requireUsername()
        var request = URLRequest(url: Self.baseURL.appending(path: "playlist/v2/user/\(username)/rootlist").appending(queryItems: [
            URLQueryItem(name: "decorate", value: "revision,attributes,length,owner"),
            URLQueryItem(name: "from", value: String(offset)),
            URLQueryItem(name: "length", value: String(limit)),
        ]))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let page = try await decode(RootlistPage.self, from: send(request, reading: true))
        // Each row has its details beside it, an empty object for a playlist that is gone. A page
        // short of them would drop playlists while the paging counted past them.
        guard page.contents.items?.count == page.contents.metaItems?.count else {
            throw SpclientError.malformedResponse
        }
        return page
    }

    /// The contexts the account played last, newest first, as uris: albums, playlists, artists, and
    /// kinds the app shows nowhere, such as Liked Songs or a podcast.
    func recentlyPlayed(limit: Int) async throws -> [String] {
        let username = try await requireUsername()
        var request = URLRequest(url: Self.baseURL.appending(path: "recently-played/v3/user/\(username)/recently-played").appending(queryItems: [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "filter", value: "default,collection-new-episodes"),
        ]))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await decode(RecentlyPlayed.self, from: send(request, reading: true)).playContexts?.compactMap(\.uri) ?? []
    }

    /// A user's display name, from the profile Spotify's own clients show; nil when the
    /// profile has none.
    func userName(id: String) async throws -> String? {
        try await profile(id: id).name
    }

    /// The signed-in listener, under the username the grant names.
    func ownProfile() async throws -> UserProfile {
        let username = try await requireUsername()
        return try await UserProfile(spclient: profile(id: username), username: username)
    }

    /// A user's public profile, without the playlists, artists and episodes it can list.
    private func profile(id: String) async throws -> SpclientProfile {
        var request = URLRequest(url: Self.baseURL.appending(path: "user-profile-view/v3/profile/\(id)").appending(queryItems: [
            URLQueryItem(name: "playlist_limit", value: "0"),
            URLQueryItem(name: "artist_limit", value: "0"),
            URLQueryItem(name: "episode_limit", value: "0"),
        ]))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await decode(SpclientProfile.self, from: send(request, reading: true))
    }

    /// Which of these tracks, albums and artists are in the library, keyed by id.
    ///
    /// A uri the service does not answer for is **left out** rather than reported false, so a
    /// short answer leaves an entity unresolved and asked about again instead of cached as "not
    /// saved".
    func libraryContains(uris: [String]) async throws -> [String: Bool] {
        let username = try await requireUsername()
        var found: [String: Bool] = [:]
        for (set, uris) in Dictionary(grouping: uris, by: LibraryCollection.set(of:)) {
            let answer = try await send(
                method: "POST",
                path: "collection/v2/contains",
                encoded: LibraryCollection.containsRequest(username: username, set: set, uris: uris),
                format: LibraryCollection.format,
            )
            for (uri, isSaved) in zip(uris, LibraryCollection.found(in: answer)) {
                if let id = SpotifyURI.id(from: uri) {
                    found[id] = isSaved
                }
            }
        }
        return found
    }

    /// The ids of the saved albums, saved tracks or followed artists (`kind` is `album`, `track`
    /// or `artist`), newest first. The service keeps each set by uri, with the second each item
    /// was saved.
    func savedIds(kind: String) async throws -> [String] {
        try await libraryItems(set: LibraryCollection.set(of: "spotify:\(kind):"))
            .sorted { $0.addedAt > $1.addedAt }
            .compactMap { SpotifyURI.id(from: $0.uri, kind: kind) }
    }

    /// Everything in one of the library's sets, `collection` (saved tracks and albums) or
    /// `artist` (followed artists), in the order the service keeps it: by uri.
    private func libraryItems(set: String) async throws -> [LibraryCollection.Item] {
        let username = try await requireUsername()
        var items: [LibraryCollection.Item] = [], token: String?
        repeat {
            let answer = try await send(
                method: "POST",
                path: "collection/v2/paging",
                encoded: LibraryCollection.pageRequest(username: username, set: set, token: token, limit: Self.libraryPageSize),
                format: LibraryCollection.format,
                reading: true,
            )
            let page = LibraryCollection.page(in: answer)
            items += page.items
            // A page that brings nothing ends the list, whatever token it names.
            token = page.items.isEmpty ? nil : page.next
        } while token != nil
        return items
    }

    /// How many items one `paging` request asks for. A library of a few hundred comes in one.
    private static let libraryPageSize = 2000

    /// Saves tracks, albums and artists, by uri; following an artist is saving it.
    func saveToLibrary(uris: [String]) async throws {
        try await writeLibrary(uris: uris, removed: false)
    }

    func removeFromLibrary(uris: [String]) async throws {
        try await writeLibrary(uris: uris, removed: true)
    }

    private func writeLibrary(uris: [String], removed: Bool) async throws {
        let username = try await requireUsername()
        let now = Date()
        for (set, uris) in Dictionary(grouping: uris, by: LibraryCollection.set(of:)) {
            try await send(
                method: "POST",
                path: "collection/v2/write",
                encoded: LibraryCollection.writeRequest(username: username, set: set, uris: uris, removed: removed, at: now),
                format: LibraryCollection.format,
            )
        }
    }

    private func requireUsername() async throws -> String {
        // A grant can come without a username, which keymaster records as "" — an account
        // the collection cannot be addressed by.
        guard let username = await username(), !username.isEmpty else {
            throw SpclientError.accountUnknown
        }
        return username
    }

    // MARK: - Playlist cover

    /// Where a playlist's cover image goes up, as the web player sends it (2026-10-02).
    static let imageUploadURL = URL(string: "https://image-upload.spotify.com/v4/playlist")!

    /// Sets a playlist's cover to `jpeg`, in the three requests the web player makes
    /// (2026-10-02):
    /// 1. the image itself to `image-upload`, which answers a token;
    /// 2. the token to the playlist's `register-image`, which answers the image's id;
    /// 3. that id as the playlist's `picture`, in the change a rename sends.
    func changePlaylistCover(id: String, jpeg: Data) async throws {
        var upload = URLRequest(url: Self.imageUploadURL)
        upload.httpMethod = "POST"
        upload.httpBody = jpeg
        upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        upload.setValue("application/json", forHTTPHeaderField: "Accept")
        let uploaded = try await decode(ImageUploadReply.self, from: send(upload))

        let registered = try await send(method: "POST", path: "playlist/v2/playlist/\(id)/register-image", body: uploaded)
        try await changePlaylist(id: id, [.picture(decode(RegisteredImage.self, from: registered).picture)])
    }

    /// Takes a playlist's cover away, as the web player's "Remove photo" does.
    func removePlaylistCover(id: String) async throws {
        try await changePlaylist(id: id, [.removePicture])
    }

    /// `image-upload`'s answer, and `register-image`'s body: the token that names the upload.
    private struct ImageUploadReply: Codable {
        let uploadToken: String
    }

    /// `register-image`'s answer: the image's id, as the playlist's `picture` takes it.
    private struct RegisteredImage: Decodable {
        let picture: String
    }

    private func decode<Reply: Decodable>(_: Reply.Type, from data: Data) throws -> Reply {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw SpclientError.malformedResponse
        }
        return reply
    }

    /// Adds a playlist to the user's library — which is what following one is.
    func addPlaylistToLibrary(username: String, playlistId: String) async throws {
        try await changeRootlist(username: username, .add(uris: [Self.uri(playlistId)]))
    }

    /// Drops a playlist from the user's library.
    ///
    /// **This is also how a playlist is deleted**, and the Web API said as much in its own way:
    /// `DELETE /playlists/{id}/followers` was the call for both. A playlist the user owns is not
    /// destroyed by it — it leaves their rootlist, and anyone else following it keeps it.
    func removePlaylistFromLibrary(username: String, playlistId: String) async throws {
        try await changeRootlist(username: username, .remove(uris: [Self.uri(playlistId)]))
    }

    /// The rootlist is the library's list of playlists, and it is a list like any other — so
    /// membership is an `ADD` or a `REM` against it rather than an endpoint of its own.
    ///
    /// Addressed by **username**, not display name: this is the account's own id, which
    /// the profile carries (`UserProfile.id`, the grant's username), and the callers pass it down.
    /// The collection writes read it from the grant directly (`username`).
    private func changeRootlist(username: String, _ op: PlaylistOp) async throws {
        try await send(
            method: "POST",
            path: "playlist/v2/user/\(username)/rootlist/changes",
            body: PlaylistListChanges([op]),
        )
    }

    private static func uri(_ playlistId: String) -> String {
        "spotify:playlist:\(playlistId)"
    }

    /// The one request shape the write endpoints take: JSON in, status out.
    ///
    /// No preflight and no `market`, unlike `get` below: these are not catalogue reads, and the
    /// probe established that a bare authorized request is accepted. Failure is reported by
    /// status code rather than in the body — `404 DEVICE_NOT_FOUND` when a command's target is
    /// gone — so there is no 200-that-means-no to unpick, as pathfinder's writes had.
    ///
    /// The response body is handed back for the callers that need it; the connect commands
    /// answer with an ack id nothing reads and discard it.
    @discardableResult
    private func send(
        method: String,
        path: String,
        body: some Encodable & Sendable,
    ) async throws -> Data {
        try await send(method: method, path: path, encoded: JSONEncoder().encode(body))
    }

    /// A request to spclient with a ready body, or none: `connect-state`'s transfer takes no
    /// payload in the common case, and an empty JSON object is not the same request. `format`
    /// is what the body is in and what the answer is asked in: JSON, or protobuf for
    /// playback-settings. `reading` marks a POST that only reads, which may be asked again.
    @discardableResult
    private func send(
        method: String,
        path: String,
        encoded: Data?,
        format: String = "application/json",
        reading: Bool = false,
    ) async throws -> Data {
        var request = URLRequest(url: Self.baseURL.appending(path: path))
        request.httpMethod = method
        request.httpBody = encoded
        request.setValue(format, forHTTPHeaderField: "Accept")
        if encoded != nil {
            request.setValue(format, forHTTPHeaderField: "Content-Type")
        }
        return try await send(request, reading: reading)
    }

    /// Any request but a plain GET, to any of the client's hosts: an image upload goes to its
    /// own. The caller sets its headers. A write is sent once (after a refused client token,
    /// twice); a read is asked again after a failure that may pass, too.
    private func send(_ request: URLRequest, reading: Bool = false) async throws -> Data {
        let method = request.httpMethod ?? "GET", path = request.url?.path ?? ""
        debugLog("SpclientAPI", "[\(method)] \(request.url?.absoluteString ?? "")")

        let sent = try await reading ? credentials.read(request) : credentials.send(request)

        guard (200 ..< 300).contains(sent.status) else {
            debugLog(
                "SpclientAPI",
                "\(method) \(path) failed (HTTP \(sent.status)): \(String(decoding: sent.body.prefix(200), as: UTF8.self))",
            )
            throw SpclientError.requestFailed(
                sent.status,
                String(decoding: sent.body.prefix(300), as: UTF8.self),
            )
        }

        return sent.body
    }

    // MARK: - Transport

    private func get(_ url: URL) async throws -> Data {
        // A read, so one that fails in a way that may pass is asked for again; `send`'s writes
        // are not.
        let sent = try await credentials.retryingPassingFailures {
            try await credentials.retryingRefusedToken { try await getOnce(url) }
        }

        guard sent.status == 200 else {
            throw SpclientError.requestFailed(sent.status, "")
        }

        return sent.body
    }

    private func getOnce(_ url: URL) async throws -> SpotifyCredentials.Attempt {
        // The desktop client's web view sends a CORS preflight before these, and this endpoint
        // is served to that origin — so the sequence is mimicked rather than the request sent
        // bare. libspot does the same before metadata/4.
        try await preflight(url)

        var request = URLRequest(url: Self.withMarket(url))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        debugLog("SpclientAPI", "[GET] \(request.url?.absoluteString ?? url.absoluteString)")

        return try await credentials.attempt(request)
    }

    func preflight(_ url: URL) async throws {
        var request = URLRequest(url: Self.withMarket(url))
        request.httpMethod = "OPTIONS"
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("GET", forHTTPHeaderField: "Access-Control-Request-Method")
        request.setValue(
            "app-platform,authorization,client-token,spotify-app-version",
            forHTTPHeaderField: "Access-Control-Request-Headers",
        )
        request.setValue(SpotifyCredentials.origin, forHTTPHeaderField: "Origin")
        request.setValue(SpotifyCredentials.origin + "/", forHTTPHeaderField: "Referer")

        debugLog("SpclientAPI", "[OPTIONS] \(request.url?.absoluteString ?? url.absoluteString)")

        let (_, response) = try await credentials.transport(request)
        guard let http = response as? HTTPURLResponse else {
            throw SpclientError.malformedResponse
        }
        guard http.statusCode < 400 else {
            throw SpclientError.preflightRejected(http.statusCode)
        }
    }

    /// `market=from_token` resolves the catalogue against the account rather than the caller's
    /// IP, which is what makes the response match what the user can actually play.
    static func withMarket(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        guard !items.contains(where: { $0.name == "market" }) else { return url }
        items.append(URLQueryItem(name: "market", value: "from_token"))
        components.queryItems = items
        return components.url ?? url
    }
}

/// Base62 ids to the hex "gid" spclient addresses entities by.
///
/// `spotify:track:6rqhFgbbKwnb9MLmUQDhG6` is the same 16 bytes as
/// `metadata/4/track/d49fcea6…`, written in a different base. The Web API speaks the first
/// form and spclient the second, so everything crossing between them passes through here.
nonisolated enum SpotifyGID {
    private static let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    static func gid(fromBase62 id: String) -> String? {
        guard !id.isEmpty, id.count <= 22 else { return nil }

        // 16 bytes, big-endian, built by repeated multiply-and-add. Avoids needing 128-bit
        // arithmetic, which Swift has no native type for.
        var bytes = [UInt8](repeating: 0, count: 16)

        for character in id {
            guard let digit = alphabet.firstIndex(of: character) else { return nil }

            var carry = digit
            for index in stride(from: bytes.count - 1, through: 0, by: -1) {
                let value = Int(bytes[index]) * 62 + carry
                bytes[index] = UInt8(value & 0xFF)
                carry = value >> 8
            }

            // Anything left over does not fit in 16 bytes, so it was never a Spotify id.
            guard carry == 0 else { return nil }
        }

        return Data(bytes).hexString
    }

    /// The inverse, for the gids spclient uses to *reference* entities.
    ///
    /// A track's metadata names its album and artists by gid, and `AppStore` keys them by
    /// base62, so a track fetched here cannot link anywhere without this. Nil rather than a
    /// best effort on anything that is not 32 hex characters: a mangled id addresses some
    /// other entity, and a nil album id merely leaves a track unlinked.
    static func base62(fromGID gid: String) -> String? {
        guard gid.count == 32 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = gid.startIndex
        while index < gid.endIndex {
            let next = gid.index(index, offsetBy: 2)
            guard let byte = UInt8(gid[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }

        // Long division by 62 over the 16 bytes, least significant digit first, for the same
        // reason the forward direction multiplies: Swift has no 128-bit integer.
        var digits: [Character] = []
        while bytes.contains(where: { $0 != 0 }) {
            var remainder = 0
            for position in bytes.indices {
                let accumulated = remainder << 8 | Int(bytes[position])
                bytes[position] = UInt8(accumulated / 62)
                remainder = accumulated % 62
            }
            digits.append(alphabet[remainder])
        }

        // Spotify ids are a fixed 22 characters, zero-padded — `0000000000000000000001` is a
        // real id shape, and trimming it to "1" would not resolve.
        while digits.count < 22 {
            digits.append("0")
        }

        return String(digits.reversed())
    }
}

extension Data {
    /// The bytes as lowercase hex: how spclient writes a gid, and how pathfinder writes a row id.
    ///
    /// Digit by digit rather than through `String(format:)`: every row of a playlist has its id
    /// written this way, on the main actor.
    nonisolated var hexString: String {
        let digits = Array("0123456789abcdef".utf8)
        var hex: [UInt8] = []
        hex.reserveCapacity(count * 2)
        for byte in self {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: hex, as: UTF8.self)
    }
}
