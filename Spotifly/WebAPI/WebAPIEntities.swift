//
//  WebAPIEntities.swift
//  Spotifly
//
//  What the public Web API answers for search and top content, and the store entities made
//  from it.
//

import Foundation

/// One page of a Web API list. A search's playlists can hold `null` items, measured on
/// 2026-12-22 ("daft punk", the first of ten), so every item is optional.
nonisolated struct WebAPIPage<Item: Decodable & Sendable>: Decodable, Sendable {
    let items: [Item?]?

    /// The items that came, readable or not: what paging counts.
    var sent: Int {
        items?.count ?? 0
    }

    /// The items `make` can build an entity from.
    func entities<Entity>(_ make: (Item) -> Entity?) -> [Entity] {
        (items ?? []).compactMap { $0.flatMap(make) }
    }
}

/// `GET /v1/search`, one page per type asked for.
nonisolated struct WebAPISearchResponse: Decodable, Sendable {
    let tracks: WebAPIPage<WebAPITrack>?
    let albums: WebAPIPage<WebAPIAlbum>?
    let artists: WebAPIPage<WebAPIArtist>?
    let playlists: WebAPIPage<WebAPIPlaylist>?
}

nonisolated struct WebAPIImage: Decodable, Sendable {
    let url: String?
    let width: Int?
    let height: Int?
}

nonisolated struct WebAPIArtist: Decodable, Sendable {
    let id: String?
    let uri: String?
    let name: String?
    let images: [WebAPIImage]?
}

nonisolated struct WebAPIAlbum: Decodable, Sendable {
    let id: String?
    let uri: String?
    let name: String?
    let albumType: String?
    let releaseDate: String?
    let totalTracks: Int?
    let images: [WebAPIImage]?
    let artists: [WebAPIArtist]?

    enum CodingKeys: String, CodingKey {
        case id, uri, name, images, artists
        case albumType = "album_type"
        case releaseDate = "release_date"
        case totalTracks = "total_tracks"
    }
}

/// A track. Its `linked_from` is not read: the id it answers with is the market id, the one
/// pathfinder and playback use (`AGENTS.md`, "Track identity is the market id").
nonisolated struct WebAPITrack: Decodable, Sendable {
    let id: String?
    let uri: String?
    let name: String?
    let durationMs: Int?
    let trackNumber: Int?
    /// Present when the request names a market, as every request here does.
    let isPlayable: Bool?
    let album: WebAPIAlbum?
    let artists: [WebAPIArtist]?

    enum CodingKeys: String, CodingKey {
        case id, uri, name, album, artists
        case durationMs = "duration_ms"
        case trackNumber = "track_number"
        case isPlayable = "is_playable"
    }
}

nonisolated struct WebAPIPlaylist: Decodable, Sendable {
    struct Owner: Decodable, Sendable {
        let id: String?
        let displayName: String?

        enum CodingKeys: String, CodingKey {
            case id
            case displayName = "display_name"
        }
    }

    let id: String?
    let uri: String?
    let name: String?
    let description: String?
    let images: [WebAPIImage]?
    let owner: Owner?
}

extension ImageSet {
    init(webAPIImages images: [WebAPIImage]?) {
        let variants = (images ?? []).compactMap { image -> ImageVariant? in
            guard let string = image.url, let url = URL(string: string) else { return nil }
            return ImageVariant(url: url, size: image.width ?? image.height ?? 0)
        }
        self.init(variants: variants.sorted { $0.size > $1.size })
    }
}

extension Track {
    /// Nil when the result carries no id or uri, an entity `AppStore` could not key.
    init?(webAPI track: WebAPITrack) {
        guard let id = track.id, let uri = track.uri else { return nil }

        self.init(
            id: id,
            name: track.name ?? "",
            uri: uri,
            durationMs: track.durationMs ?? 0,
            trackNumber: track.trackNumber,
            albumId: track.album?.id,
            artistId: track.artists?.first?.id,
            artistName: track.artists?.first?.name ?? "Unknown",
            albumName: track.album?.name,
            images: ImageSet(webAPIImages: track.album?.images),
            playability: track.isPlayable == false ? .unplayable(reason: Playability.countryRestricted) : .playable,
        )
    }
}

extension Album {
    init?(webAPI album: WebAPIAlbum) {
        guard let id = album.id, let uri = album.uri else { return nil }

        self.init(
            id: id,
            name: album.name ?? "",
            uri: uri,
            images: ImageSet(webAPIImages: album.images),
            releaseDate: album.releaseDate,
            albumType: album.albumType?.lowercased(),
            artistId: album.artists?.first?.id,
            artistName: album.artists?.first?.name ?? "Unknown",
            trackIds: [],
            totalDurationMs: nil,
            knownTrackCount: album.totalTracks ?? 0,
            detailsLoaded: false,
        )
    }
}

extension Artist {
    init?(webAPI artist: WebAPIArtist) {
        guard let id = artist.id, let uri = artist.uri else { return nil }

        self.init(id: id, name: artist.name ?? "", uri: uri, images: ImageSet(webAPIImages: artist.images))
    }
}

extension Playlist {
    init?(webAPI playlist: WebAPIPlaylist) {
        guard let id = playlist.id, let uri = playlist.uri else { return nil }

        self.init(
            id: id,
            name: playlist.name ?? "",
            description: playlist.description.normalizedPlaylistDescription,
            images: ImageSet(webAPIImages: playlist.images),
            uri: uri,
            isPublic: true,
            ownerId: playlist.owner?.id ?? "",
            ownerName: playlist.owner?.displayName ?? playlist.owner?.id ?? "",
            items: [],
            totalDurationMs: nil,
            knownTrackCount: 0,
        )
    }
}
