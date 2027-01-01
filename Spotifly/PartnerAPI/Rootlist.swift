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

        let revision: String?
        let attributes: Attributes?
        let length: Int?
        let ownerUsername: String?

        /// Whether the playlist has a cover of its own; one without gets a mosaic.
        var hasCover: Bool {
            !(attributes?.pictureSize ?? []).isEmpty
        }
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
    /// A library row, with its owner's display name, or the owner id where none is known, and
    /// the mosaic made for it where it has no cover of its own.
    init(rootlist details: RootlistPage.Details, id: String, ownerName: String?, mosaic: ImageSet? = nil) {
        let owner = details.ownerUsername ?? ""

        self.init(
            id: id,
            name: details.attributes?.name ?? "",
            description: details.attributes?.description.normalizedPlaylistDescription,
            images: details.hasCover ? ImageSet(rootlistPictures: details.attributes?.pictureSize) : mosaic ?? ImageSet(variants: []),
            uri: "spotify:playlist:\(id)",
            isPublic: true,
            ownerId: owner,
            ownerName: ownerName ?? owner,
            items: [],
            totalDurationMs: nil,
            knownTrackCount: details.length ?? 0,
            revision: details.revision,
        )
    }
}

extension ImageSet {
    /// The service names its cover sizes rather than measuring them. The widths are those of
    /// the image files the names point at: 60, 300 and 640 pixels. `xlarge` names the `large`
    /// file again, so it is left out.
    init(rootlistPictures pictures: [RootlistPage.Details.Attributes.Picture]?) {
        let widths = ["small": 60, "default": 300, "large": 640]
        let variants = (pictures ?? []).compactMap { picture -> ImageVariant? in
            guard let name = picture.targetName, let width = widths[name],
                  let url = picture.url.flatMap(URL.init(string:))
            else {
                return nil
            }
            return ImageVariant(url: url, size: width)
        }
        self.init(variants: variants.sorted { $0.size > $1.size })
    }
}

/// The part of a user's public profile the app shows: the name, and for the listener's own
/// profile the uri and the avatar.
nonisolated struct SpclientProfile: Decodable, Sendable {
    let uri: String?
    let name: String?
    let imageURL: String?

    enum CodingKeys: String, CodingKey {
        case uri, name
        case imageURL = "image_url"
    }
}

/// `recently-played/v3`: the contexts last played, with when and which track. Only the uri is read.
nonisolated struct RecentlyPlayed: Decodable, Sendable {
    struct Context: Decodable, Sendable {
        let uri: String?
    }

    let playContexts: [Context]?
}
