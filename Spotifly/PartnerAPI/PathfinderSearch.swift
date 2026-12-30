//
//  PathfinderSearch.swift
//  Spotifly
//
//  What the four search operations send back.
//

import Foundation

// MARK: - Envelope

/// `{ "data": { "searchV2": { "<kind>": { "items": [...], "totalCount": n } } } }`
///
/// Every search operation nests its results the same way, differing only in the key under
/// `searchV2` — which is why the kind-specific payloads below exist rather than one type with
/// four optional fields.
nonisolated struct PathfinderResponse<Payload: Decodable & Sendable>: Decodable, Sendable {
    struct SearchV2: Decodable, Sendable {
        let searchV2: Payload?
    }

    let data: SearchV2?

    var results: Payload? {
        data?.searchV2
    }
}

/// A page of results.
///
/// **The item shape is not the same across operations**, which is measured rather than assumed:
/// `searchTracks` returns `items[].item.data`, with an `item` wrapper carrying `matchedFields`
/// alongside, while `searchAlbums`, `searchArtists` and `searchPlaylists` return `items[].data`
/// directly. Requiring the wrapper everywhere is what silently emptied three of the four
/// categories while tracks worked perfectly.
///
/// Both are accepted rather than switched on per operation: the difference belongs to Spotify's
/// stored queries, and a fifth operation is as likely to take either form.
nonisolated struct PathfinderItems<Item: Decodable & Sendable>: Decodable, Sendable {
    struct Matched: Decodable, Sendable {
        struct Wrapper: Decodable, Sendable {
            let data: Item?
        }

        let entity: Item?

        private enum CodingKeys: String, CodingKey {
            case data
            case item
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)

            if let direct = try? container.decode(Item.self, forKey: .data) {
                entity = direct
            } else if let wrapped = try? container.decode(Wrapper.self, forKey: .item) {
                entity = wrapped.data
            } else {
                entity = nil
            }
        }
    }

    let items: [Matched]?
    let totalCount: Int?

    /// The entities, with anything unreadable dropped rather than failing the whole page.
    var entities: [Item] {
        (items ?? []).compactMap(\.entity)
    }

    /// How many rows the page had, readable or not, which is how far the next page's offset
    /// moves on.
    var sent: Int {
        items?.count ?? 0
    }
}

// MARK: - Per-kind payloads

nonisolated struct PathfinderTrackResults: Decodable, Sendable {
    let tracksV2: PathfinderItems<PathfinderTrack>?
}

nonisolated struct PathfinderAlbumResults: Decodable, Sendable {
    let albumsV2: PathfinderItems<PathfinderAlbum>?
}

nonisolated struct PathfinderArtistResults: Decodable, Sendable {
    let artists: PathfinderItems<PathfinderArtist>?
}

nonisolated struct PathfinderPlaylistResults: Decodable, Sendable {
    let playlists: PathfinderItems<PathfinderPlaylist>?
}

// MARK: - Entities

/// An image, in the shape pathfinder returns everywhere: a list of sources, largest first.
nonisolated struct PathfinderImage: Decodable, Sendable {
    struct Source: Decodable, Sendable {
        let url: String?
        let width: Int?
        let height: Int?
    }

    let sources: [Source]?

    /// The widest source, which is what the app shows.
    var largestURL: String? {
        (sources ?? []).max { ($0.width ?? 0) < ($1.width ?? 0) }?.url
    }
}

nonisolated struct PathfinderArtistSnippet: Decodable, Sendable {
    struct Profile: Decodable, Sendable {
        let name: String?
    }

    let uri: String?
    let profile: Profile?

    var name: String? {
        profile?.name
    }

    var id: String? {
        uri.flatMap(SpotifyURI.id(from:))
    }
}

/// The artists beside a track, in the one shape every track-bearing operation returns them:
/// search, the album view and the playlist view (Liked Songs included) all send `items[]` of a
/// uri and a `profile.name`.
nonisolated struct PathfinderArtistList: Decodable, Sendable {
    let items: [PathfinderArtistSnippet]?

    var names: [String] {
        (items ?? []).compactMap(\.name)
    }

    /// The id of the first artist, which is the one `Track` records.
    var firstId: String? {
        items?.first?.id
    }
}

/// `{ "totalMilliseconds": 320357 }`, which is how this API spells every duration. The *key* it
/// arrives under differs by operation — `duration` on a track, `trackDuration` in a playlist.
nonisolated struct PathfinderDuration: Decodable, Sendable {
    let totalMilliseconds: Int?
}

/// Whether a track plays for the account: `{ "playable": false, "reason": "COUNTRY_RESTRICTED" }`.
/// Search, albums and playlists carry it on every track, measured 2026-09-29. A playable one says
/// `"reason": "PLAYABLE"`, and an album's unplayable track gave no reason at all.
nonisolated struct PathfinderPlayability: Decodable, Sendable {
    let playable: Bool?
    let reason: String?
}

nonisolated struct PathfinderTrack: Decodable, Sendable {
    struct AlbumOfTrack: Decodable, Sendable {
        let id: String?
        let uri: String?
        let name: String?
        let coverArt: PathfinderImage?
    }

    /// Sent by search; `userTopContent` sends only the uri, which names the same id.
    private let decodedId: String?
    let uri: String?
    let name: String?
    let albumOfTrack: AlbumOfTrack?
    let artists: PathfinderArtistList?
    let duration: PathfinderDuration?
    let playability: PathfinderPlayability?

    var id: String? {
        decodedId ?? uri.flatMap(SpotifyURI.id(from:))
    }

    private enum CodingKeys: String, CodingKey {
        case decodedId = "id"
        case uri, name, albumOfTrack, artists, duration, playability
    }

    var durationMs: Int? {
        duration?.totalMilliseconds
    }

    var artistNames: [String] {
        artists?.names ?? []
    }

    var firstArtistId: String? {
        artists?.firstId
    }
}

nonisolated struct PathfinderAlbum: Decodable, Sendable {
    /// Search results carry no `id` — only the URI — so it is derived. `AppStore` keys albums
    /// by id, so this is not cosmetic.
    let uri: String?
    let name: String?
    let type: String?
    let artists: PathfinderArtistList?
    let coverArt: PathfinderImage?
    /// Search sends `{year}`; see `PathfinderReleaseDate`.
    let date: PathfinderReleaseDate?

    var id: String? {
        uri.flatMap(SpotifyURI.id(from:))
    }

    var artistNames: [String] {
        artists?.names ?? []
    }
}

nonisolated struct PathfinderArtist: Decodable, Sendable {
    struct Visuals: Decodable, Sendable {
        let avatarImage: PathfinderImage?
    }

    let uri: String?
    let profile: PathfinderArtistSnippet.Profile?
    let visuals: Visuals?

    var id: String? {
        uri.flatMap(SpotifyURI.id(from:))
    }

    var name: String? {
        profile?.name
    }

    var imageURL: String? {
        visuals?.avatarImage?.largestURL
    }
}

/// A playlist's owner, `ownerV2`, as every playlist shape carries it.
nonisolated struct PathfinderOwner: Decodable, Sendable {
    struct Data: Decodable, Sendable {
        let name: String?
        let username: String?
        /// `spotify:user:<id>`. The start page leaves the username out and names the owner by this
        /// alone (2026-10-02).
        let uri: String?

        /// The owner's id: the username, or the id in the uri where no username came.
        var id: String? {
            username ?? uri.flatMap { SpotifyURI.id(from: $0, kind: "user") }
        }

        var displayName: String? {
            name ?? username
        }
    }

    let data: Data?
}

nonisolated struct PathfinderPlaylist: Decodable, Sendable {
    struct Images: Decodable, Sendable {
        let items: [PathfinderImage]?
    }

    let uri: String?
    let name: String?
    let description: String?
    let images: Images?
    let ownerV2: PathfinderOwner?

    /// **Kind-checked**, unlike the other entities here: a folder carries a `uri` and a `name`
    /// like a playlist and decodes as one, and only the uri's kind tells the two apart. Nil here
    /// is what drops it — `Playlist(pathfinder:)` requires an id.
    var id: String? {
        uri.flatMap { SpotifyURI.id(from: $0, kind: "playlist") }
    }

    var ownerName: String? {
        ownerV2?.data?.displayName
    }

    var imageURL: String? {
        (images?.items ?? []).first?.largestURL
    }
}

// MARK: - URIs

/// `spotify:track:6rqhFgbbKwnb9MLmUQDhG6` -> `6rqhFgbbKwnb9MLmUQDhG6`.
///
/// Pathfinder identifies most entities by URI alone, while `AppStore` keys them by id, so the
/// two have to be bridged somewhere. Here, once.
nonisolated enum SpotifyURI {
    static func id(from uri: String) -> String? {
        let parts = uri.split(separator: ":")
        guard parts.count >= 3, parts[0] == "spotify", let last = parts.last, !last.isEmpty else {
            return nil
        }
        return String(last)
    }

    /// The id of a uri that must be of a particular kind, or nil.
    ///
    /// **Taking the last component is not enough**, which the library found the hard way: a
    /// playlist *folder* is `spotify:user:<user>:folder:<hash>`, so `id(from:)` returned the
    /// hash and the folder became a playlist with a plausible-looking id — one that rendered as
    /// a row and answered "Spotify returned no data" when opened. Requiring the kind is what
    /// tells `spotify:playlist:x` from anything else wearing an id at the end.
    static func id(from uri: String, kind: String) -> String? {
        parts(of: uri).flatMap { $0.kind == kind ? String($0.id) : nil }
    }

    /// The page on open.spotify.com a uri names, which Share copies: `spotify:album:<id>` is
    /// `https://open.spotify.com/album/<id>`. Nil for what has no page there, such as a folder or
    /// a local file.
    ///
    /// The Web API answered it with every entity, as `external_urls.spotify`; pathfinder and
    /// spclient don't, so since the move to them every entity's was nil, and Share was greyed for
    /// all of them (2026-10-02).
    static func webURL(_ uri: String) -> String? {
        guard let (kind, id) = parts(of: uri), pagedKinds.contains(kind) else { return nil }
        return "https://open.spotify.com/\(kind)/\(id)"
    }

    private static let pagedKinds: Set<Substring> = ["track", "album", "artist", "playlist", "show", "episode", "user"]

    /// The track id in a `spotify:track:…` uri or an `open.spotify.com/track/…` link.
    static func trackId(from uriOrLink: String) -> String? {
        uri(from: uriOrLink).flatMap { id(from: $0, kind: "track") }
    }

    /// The uri in a `spotify:…` uri or an `open.spotify.com` link, which can name a language
    /// first (`/intl-de/album/…`) and ends in a share token (`?si=…`).
    static func uri(from uriOrLink: String) -> String? {
        let trimmed = uriOrLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("spotify:") {
            return id(from: trimmed) == nil ? nil : trimmed
        }

        guard let url = URL(string: trimmed), url.host() == "open.spotify.com" else { return nil }
        let path = url.pathComponents.drop { $0 == "/" || $0.hasPrefix("intl-") }
        guard path.count == 2, let kind = path.first, pagedKinds.contains(Substring(kind)), let id = path.last
        else { return nil }
        return "spotify:\(kind):\(id)"
    }

    /// A `spotify:<kind>:<id>` uri's kind and id, or nil for any other shape.
    private static func parts(of uri: String) -> (kind: Substring, id: Substring)? {
        let parts = uri.split(separator: ":")
        guard parts.count == 3, parts[0] == "spotify" else { return nil }
        return (parts[1], parts[2])
    }
}
