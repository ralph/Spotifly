//
//  DemoLibrary.swift
//  Spotifly
//
//  Debug only: a signed-in app full of invented music, for the README's screenshots
//

#if DEBUG
    import Foundation

    /// `SPOTIFLY_DEBUG_DEMO=<folder>` signs the app in to an invented library, with no account
    /// and no network: the artists, albums, playlists, liked songs and the song playing come
    /// from `<folder>/library.json`, and the covers from `<folder>/covers`. Both live in the
    /// repo's `demo/`, which `make-covers.swift` draws the covers for. The screenshots then show
    /// no one's real music, and look the same on every Mac and for every release.
    ///
    /// Nothing is fetched: the store and the player model are filled before any view asks, and
    /// every load a view starts finds its answer in the store. Nothing can reach the account
    /// either, as the demo may run beside the real app and shares its keychain: there is no
    /// access token (`KeymasterSession.accessToken`), Soloist is not run, and Sign Out does not
    /// clear the real login. A play or a skip fails quietly.
    enum DemoLibrary {
        /// The folder, as an absolute path: an app launched with `open` runs in `/`.
        nonisolated static let folder: URL? = ProcessInfo.processInfo.environment["SPOTIFLY_DEBUG_DEMO"]
            .map { URL(filePath: $0, directoryHint: .isDirectory) }

        nonisolated static var isOn: Bool {
            folder != nil
        }

        /// The loop that starts the song over every minute, ended with the session.
        fileprivate static var replay: Task<Void, Never>?

        static func stop() {
            replay?.cancel()
            replay = nil
        }

        /// Fills the session's store and the player with the library.
        static func install(into session: LoggedInSession) {
            guard let folder else { return }
            do {
                let library = try JSONDecoder().decode(
                    Library.self, from: Data(contentsOf: folder.appending(path: "library.json")),
                )
                library.install(into: session, covers: folder.appending(path: "covers"))
                debugLog("DemoLibrary", "Showing \(library.albums.count) invented albums from \(folder.path)")
            } catch {
                debugLog("DemoLibrary", "Cannot read \(folder.path)/library.json: \(error)")
            }
        }
    }

    // MARK: - The file

    private struct Library: Decodable {
        struct Profile: Decodable {
            let id, name: String
        }

        struct Artist: Decodable {
            let id, name: String
        }

        struct Album: Decodable {
            let id, name, artist, released: String
            /// Each track as its name and its length in seconds.
            let tracks: [[TrackField]]
        }

        struct Playlist: Decodable {
            let id, name, description: String
            /// Each track as `<album id>:<number on the album>`.
            let tracks: [String]
        }

        struct Shelf: Decodable {
            let title: String
            /// Each item as `album:<id>`, `playlist:<id>` or `artist:<id>`.
            let items: [String]
        }

        struct NowPlaying: Decodable {
            let track: String
            let positionMs: Int64
            let context: String
        }

        struct Device: Decodable {
            let id, name, type: String
            let volumePercent: Int
            var thisMac: Bool?
        }

        /// A track's name or its length: the file lists both in one array.
        enum TrackField: Decodable {
            case text(String)
            case seconds(Int)

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let seconds = try? container.decode(Int.self) {
                    self = .seconds(seconds)
                } else {
                    self = try .text(container.decode(String.self))
                }
            }
        }

        let profile: Profile
        let artists: [Artist]
        let albums: [Album]
        let playlists: [Playlist]
        let liked: [String]
        let home: [Shelf]
        let nowPlaying: NowPlaying
        let devices: [Device]
    }

    private extension Library {
        /// `<album id>:<number>` to the track's id.
        static func trackId(_ reference: String) -> String {
            let parts = reference.split(separator: ":")
            guard parts.count == 2, let number = Int(parts[1]) else {
                debugLog("DemoLibrary", "Not an <album id>:<number> track reference: \(reference)")
                return reference
            }
            return "\(parts[0])\(String(format: "%02d", number))"
        }

        static func cover(_ id: String, in covers: URL) -> ImageSet {
            ImageSet(variants: [ImageVariant(url: covers.appending(path: "\(id).jpg"), size: 800)])
        }

        func install(into session: LoggedInSession, covers: URL) {
            let store = session.store
            let artistNames = Dictionary(uniqueKeysWithValues: artists.map { ($0.id, $0.name) })

            store.upsertArtists(artists.map {
                Spotifly.Artist(id: $0.id, name: $0.name, uri: "spotify:artist:\($0.id)", images: Self.cover($0.id, in: covers))
            })

            var tracks: [Track] = []
            for album in albums {
                let images = Self.cover(album.id, in: covers)
                let albumTracks = album.tracks.enumerated().map { index, fields in
                    var name = ""
                    var seconds = 0
                    for field in fields {
                        switch field {
                        case let .text(text): name = text
                        case let .seconds(value): seconds = value
                        }
                    }
                    let id = Self.trackId("\(album.id):\(index + 1)")
                    return Track(
                        id: id, name: name, uri: "spotify:track:\(id)", durationMs: seconds * 1000,
                        trackNumber: index + 1, albumId: album.id, artistId: album.artist,
                        artistName: artistNames[album.artist] ?? "", albumName: album.name, images: images,
                    )
                }
                tracks += albumTracks
                store.upsertAlbum(Spotifly.Album(
                    id: album.id, name: album.name, uri: "spotify:album:\(album.id)", images: images,
                    releaseDate: album.released, albumType: "album", artistId: album.artist,
                    artistName: artistNames[album.artist] ?? "", trackIds: albumTracks.map(\.id),
                    totalDurationMs: albumTracks.reduce(0) { $0 + $1.durationMs }, detailsLoaded: true, tracksLoaded: true,
                ))
            }
            store.upsertTracks(tracks)
            for artist in artists {
                store.setArtistAlbums(albums.filter { $0.artist == artist.id }.map(\.id), for: artist.id)
            }

            let durations = Dictionary(tracks.map { ($0.id, $0.durationMs) }, uniquingKeysWith: { first, _ in first })
            for list in playlists {
                let items = list.tracks.enumerated().map { index, reference in
                    PlaylistItem(uid: "\(list.id)-\(index)", trackId: Self.trackId(reference))
                }
                store.upsertPlaylist(Spotifly.Playlist(
                    id: list.id, name: list.name, description: list.description, images: Self.cover(list.id, in: covers),
                    uri: "spotify:playlist:\(list.id)", isPublic: true, ownerId: profile.id, ownerName: profile.name,
                    items: items, totalDurationMs: items.reduce(0) { $0 + (durations[$1.trackId] ?? 0) }, tracksLoaded: true,
                ))
            }

            // The library, each list loaded to its end, so no view asks for another page.
            store.setUserAlbumIds(albums.map(\.id))
            store.setUserArtistIds(artists.map(\.id))
            store.setUserPlaylistIds(playlists.map(\.id))
            let liked = liked.map(Self.trackId).uniqued()
            let now = Date()
            store.setSavedTrackIds(liked, addedAt: Dictionary(uniqueKeysWithValues: liked.enumerated().map {
                ($1, now.addingTimeInterval(-Double($0) * 86400))
            }))
            let likedSet = Set(liked)
            store.updateFavoriteStatuses(
                Dictionary(tracks.map { ($0.id, likedSet.contains($0.id)) }, uniquingKeysWith: { first, _ in first }),
            )
            for keyPath in [\AppStore.albumsPagination, \.artistsPagination, \.playlistsPagination, \.favoritesPagination] {
                store[keyPath: keyPath].isLoaded = true
                store[keyPath: keyPath].hasMore = false
                store[keyPath: keyPath].nextOffset = nil
            }

            store.setHomePage(sections: home.enumerated().map { index, shelf in
                HomeSection(id: "spotify:section:demo\(index)", title: shelf.title, items: shelf.items.compactMap { item in
                    let parts = item.split(separator: ":").map(String.init)
                    switch parts.first {
                    case "album": return .album(parts[1])
                    case "playlist": return .playlist(parts[1])
                    case "artist": return .artist(parts[1])
                    default: return nil
                    }
                }, isRecentlyPlayed: index == 0)
            })
            store.hasLoadedHome = true
            let top = TopContent(trackIds: liked, artistIds: artists.map(\.id))
            for range in TopContentRange.allCases {
                store.setTopContent(top, for: range)
            }
            session.profileService.showDemo(UserProfile(
                id: profile.id, displayName: profile.name, imageURL: covers.appending(path: "\(profile.id).jpg"),
                externalUrl: nil, uri: "spotify:user:\(profile.id)",
            ))

            installPlayer()
        }

        /// The song playing on this Mac, its album as the queue, and the account's devices.
        func installPlayer() {
            let current = Self.trackId(nowPlaying.track)
            let albumId = String(nowPlaying.track.split(separator: ":")[0])
            let album = albums.first { $0.id == albumId }
            let albumTrackIds = (1 ... (album?.tracks.count ?? 1)).map { Self.trackId("\(albumId):\($0)") }
            let index = albumTrackIds.firstIndex(of: current) ?? 0
            func item(_ id: String) -> QueueItem {
                QueueItem(uri: "spotify:track:\(id)", provider: "context", uid: "demo-\(id)")
            }
            let thisMac = devices.first { $0.thisMac == true }?.id ?? ""
            let duration = album?.tracks[index].compactMap { field -> Int? in
                if case let .seconds(value) = field { value } else { nil }
            }.first ?? 200
            let devices = devices.map {
                Spotifly.Device(id: $0.id, name: $0.name, type: $0.type, isActive: $0.id == thisMac,
                                isRestricted: false, volumePercent: $0.volumePercent)
            }
            let positionMs = nowPlaying.positionMs
            let contextUri = "spotify:\(nowPlaying.context)"

            SoloistEngine.shared.showDemo(deviceId: thisMac)
            // Nothing plays, but the bar counts on from the snapshot's position: starting the
            // song over every minute keeps it mid-song for as long as the screenshots take.
            DemoLibrary.stop()
            DemoLibrary.replay = Task {
                while !Task.isCancelled {
                    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                    PlayerModel.shared.apply(PlayerSnapshot(
                        connection: LibrespotConnectionState(
                            sessionConnected: true, deviceId: "9f3c2a7e5b1d4c8a6e0f2b7d4c1a8e5f3b9d6c2a", deviceName: SoloistEngine.deviceName,
                            lastError: nil, connectedSinceMs: UInt64(nowMs) - 3_600_000,
                        ),
                        devices: devices,
                        activeDeviceId: thisMac,
                        clusterRevision: 1,
                        playback: PlaybackState(
                            isPlaying: true, trackUri: "spotify:track:\(current)", positionMs: positionMs,
                            durationMs: Int64(duration) * 1000, shuffle: false, repeatTrack: false, repeatContext: false,
                            timestampMs: nowMs,
                        ),
                        queue: QueueState(
                            contextUri: contextUri, currentTrack: item(current),
                            nextTracks: albumTrackIds[(index + 1)...].map(item),
                            previousTracks: albumTrackIds[..<index].map(item), contextName: album?.name,
                        ),
                    ))
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }
#endif
