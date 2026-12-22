//
//  PathfinderPlaylist.swift
//  Spotifly
//
//  What `fetchPlaylist` sends back, and what the playlist mutations answer with.
//

import Foundation

/// `{ "data": { "playlistV2": { … } } }`
nonisolated struct PathfinderPlaylistResponse: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        let playlistV2: PathfinderPlaylistUnion?
    }

    let data: Payload?
}

/// A playlist and its contents.
///
/// **Three operation names share one hash** — `fetchPlaylist`, `fetchPlaylistContents` and
/// `fetchPlaylistMetadata` all resolve to the same stored document, and `operationName` selects
/// between them. Measured on 2026-08-13 against a one-track playlist: metadata answered in 3062
/// bytes with tracks reduced to a uri and a duration, contents in 4396 with no playlist fields
/// at all, and `fetchPlaylist` in 7144 with both. The app wants both, so it asks for both.
nonisolated struct PathfinderPlaylistUnion: Decodable, Sendable, PathfinderEntityUnion {
    struct Images: Decodable, Sendable {
        let items: [PathfinderImage]?
    }

    struct Content: Decodable, Sendable {
        let items: [PathfinderPlaylistItem]?
        let totalCount: Int?
    }

    /// `Playlist`, or `NotFound` for a playlist Spotify has none of.
    let typename: String?
    let message: String?
    let uri: String?
    let name: String?
    let description: String?
    let ownerV2: PathfinderOwner?
    let images: Images?
    let content: Content?

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case message, uri, name, description, ownerV2, images, content
    }

    var id: String? {
        uri.flatMap(SpotifyURI.id(from:))
    }

    /// The same playlist carrying a longer item list, for stitching pages together.
    ///
    /// `totalCount` is kept rather than recomputed: it counts the playlist, not the page it was
    /// read on, and it is what tells the caller whether there is more to fetch.
    func withItems(_ items: [PathfinderPlaylistItem]) -> PathfinderPlaylistUnion {
        PathfinderPlaylistUnion(
            typename: typename,
            message: message,
            uri: uri,
            name: name,
            description: description,
            ownerV2: ownerV2,
            images: images,
            content: Content(items: items, totalCount: content?.totalCount),
        )
    }
}

/// One entry in a playlist.
///
/// **`uid` is the important field.** It identifies *this occurrence* of a track, and it is what
/// `removeFromPlaylist` and `moveItemsInPlaylist` operate on — neither takes a track uri. A
/// playlist can hold the same song twice, and only a uid tells the two apart.
///
/// The track is nested under `itemV2.data`, which is a fourth distinct item shape from this API:
/// search uses `item.data`, the album view uses `track`, an artist's discography uses
/// `releases.items`, and playlists use this.
nonisolated struct PathfinderPlaylistItem: Decodable, Sendable {
    struct ItemV2: Decodable, Sendable {
        let data: PathfinderPlaylistTrack?
    }

    let uid: String?
    let addedAt: PathfinderTimestamp?
    let itemV2: ItemV2?

    var track: PathfinderPlaylistTrack? {
        itemV2?.data
    }
}

/// A track as a playlist lists it.
nonisolated struct PathfinderPlaylistTrack: Decodable, Sendable {
    struct AlbumOfTrack: Decodable, Sendable {
        let uri: String?
        let name: String?
        let coverArt: PathfinderImage?
    }

    let uri: String?
    let name: String?
    let trackNumber: Int?
    let discNumber: Int?
    /// `trackDuration` here, `duration` everywhere else — the same object under another key.
    let trackDuration: PathfinderDuration?
    let albumOfTrack: AlbumOfTrack?
    let artists: PathfinderArtistList?
    let playability: PathfinderPlayability?

    var id: String? {
        uri.flatMap(SpotifyURI.id(from:))
    }

    var artistNames: [String] {
        artists?.names ?? []
    }

    var firstArtistId: String? {
        artists?.firstId
    }

    var albumId: String? {
        albumOfTrack?.uri.flatMap(SpotifyURI.id(from:))
    }
}

/// The variables `fetchPlaylist` takes.
///
/// `enableWatchFeedEntrypoint` is required, not optional decoration: the stored query
/// references it, and omitting it is a 400 rather than a default. Leaving it out is exactly
/// what broke the playlist page on the first run of this migration.
nonisolated struct PathfinderPlaylistVariables: Encodable, Sendable {
    var uri: String
    var offset: Int = 0
    var limit: Int = 300
    var enableWatchFeedEntrypoint: Bool = false
}

/// `{ "isoString": "2026-08-13T07:12:40Z" }`, which is how this API spells every timestamp.
nonisolated struct PathfinderTimestamp: Decodable, Sendable {
    let isoString: String?

    var date: Date? {
        isoString.flatMap { try? Date($0, strategy: .iso8601) }
    }
}
