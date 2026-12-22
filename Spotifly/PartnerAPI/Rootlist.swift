//
//  Rootlist.swift
//  Spotifly
//
//  The library's playlists as the playlist service lists them.
//

import Foundation

/// One page of the account's rootlist, the list of every playlist it made or follows, in the
/// order Spotify keeps them.
///
/// Read with `decorate=revision,attributes,length,owner`, which puts one `metaItems` entry beside
/// each row with the playlist's name, description, cover art, length and owner. Folders appear
/// as `spotify:start-group:…` and `spotify:end-group:…` rows around the playlists in them; the
/// library shows the playlists flat, so those rows are skipped. Paging is by `from` and
/// `length`: the top-level `length` counts every row, folder markers included, and
/// `truncated` says more follow (measured 2026-12-21: 53 rows, 8 of them folder markers).
nonisolated struct RootlistPage: Decodable, Sendable {
    struct Row: Decodable, Sendable {
        let uri: String
    }

    struct Details: Decodable, Sendable {
        struct Attributes: Decodable, Sendable {
            struct Picture: Decodable, Sendable {
                let targetName: String?
                let url: String?
            }

            let name: String?
            let description: String?
            let pictureSize: [Picture]?
        }

        let attributes: Attributes?
        let length: Int?
        let ownerUsername: String?
    }

    struct Contents: Decodable, Sendable {
        let items: [Row]?
        let metaItems: [Details]?
    }

    /// Every row in the rootlist, not only this page's.
    let length: Int
    let contents: Contents

    /// The rows read, folder markers included, which is what the next page is counted from.
    var received: Int {
        contents.items?.count ?? 0
    }

    /// The playlists on this page, each with its details; owner names are filled in later.
    var playlists: [(id: String, details: Details)] {
        let rows = contents.items ?? [], details = contents.metaItems ?? []
        return zip(rows, details).compactMap { row, details in
            // A playlist that is gone or hidden from the account comes with no details at all.
            guard let id = SpotifyURI.id(from: row.uri, kind: "playlist"), details.attributes != nil else {
                return nil
            }
            return (id, details)
        }
    }
}

extension Playlist {
    /// A library row, with its owner's display name, or the owner id where none is known.
    init(rootlist details: RootlistPage.Details, id: String, ownerName: String?) {
        let owner = details.ownerUsername ?? ""

        self.init(
            id: id,
            name: details.attributes?.name ?? "",
            description: details.attributes?.description.normalizedPlaylistDescription,
            images: ImageSet(rootlistPictures: details.attributes?.pictureSize),
            uri: "spotify:playlist:\(id)",
            isPublic: true,
            ownerId: owner,
            ownerName: ownerName ?? owner,
            items: [],
            totalDurationMs: nil,
            knownTrackCount: details.length ?? 0,
        )
    }
}

extension ImageSet {
    /// The service names its cover sizes rather than measuring them. The widths are those of
    /// the image files the names point at: 60, 300 and 640 pixels.
    init(rootlistPictures pictures: [RootlistPage.Details.Attributes.Picture]?) {
        let widths = ["small": 60, "default": 300, "large": 640, "xlarge": 640]
        var seen = Set<URL>()
        let variants = (pictures ?? []).compactMap { picture -> ImageVariant? in
            guard let name = picture.targetName, let width = widths[name],
                  let url = picture.url.flatMap(URL.init(string:)), seen.insert(url).inserted
            else {
                return nil
            }
            return ImageVariant(url: url, size: width)
        }
        self.init(variants: variants.sorted { $0.size > $1.size })
    }
}

/// The part of a user's public profile the library shows: the name.
nonisolated struct SpclientProfile: Decodable, Sendable {
    let name: String?
}

extension SpclientAPI {
    /// How many rows a mosaic is looked for in.
    private static let mosaicRows = 8

    /// Cover art for a playlist without a cover of its own, as Spotify's apps show it: a
    /// mosaic of four album covers, or the one cover where its first rows hold fewer albums.
    ///
    /// Spotify puts its mosaic together on the server, and neither the rootlist nor the
    /// playlist service names it, so it is put together here from the albums of the first
    /// rows. `mosaic.scdn.co` composes any four covers named by their 300-pixel file ids,
    /// which Spotify's own mosaics list in sorted order
    /// (`https://mosaic.scdn.co/640/ab67616d00001e02026124…ab67616d00001e027ce45a…`, read off the
    /// web player on 2026-12-21). Which albums Spotify picks is not known: its mosaic for a
    /// playlist whose first twelve rows are one album named four others.
    func mosaic(playlistId: String) async throws -> ImageSet? {
        let rows = try await playlistRows(id: playlistId, length: Self.mosaicRows).rows
        var trackIds: [String] = []
        for row in rows {
            if let id = SpotifyURI.id(from: row.uri, kind: "track"), !trackIds.contains(id) {
                trackIds.append(id)
            }
        }
        let tracks = try await tracks(ids: trackIds)

        var covers: [String] = [], firstAlbum: ImageSet?
        for id in trackIds {
            let images = tracks[id]?.album?.coverGroup?.image
            guard let cover = images?.first(where: { $0.width == 300 })?.fileId, !covers.contains(cover) else {
                continue
            }
            covers.append(cover)
            firstAlbum = firstAlbum ?? ImageSet(spclientImages: images)
        }

        guard covers.count >= 4 else { return firstAlbum }
        let tiles = covers.prefix(4).sorted().joined()
        return ImageSet(variants: [640, 300, 60].compactMap { size in
            URL(string: "https://mosaic.scdn.co/\(size)/\(tiles)").map { ImageVariant(url: $0, size: size) }
        })
    }
}
