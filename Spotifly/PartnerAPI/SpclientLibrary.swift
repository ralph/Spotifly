//
//  SpclientLibrary.swift
//  Spotifly
//
//  Album and artist metadata from spclient, and the entities the library builds from it.
//

import Foundation

/// `metadata/4/album/<gid>`, the part of it the library shows.
///
/// Measured 2026-12-21 (Rick Astley, "Whenever You Need Somebody"): `type` is `ALBUM`,
/// `SINGLE`, `COMPILATION` or `EP`, `date` gives as much of `year`, `month` and `day` as Spotify
/// knows, and `disc` lists each disc's tracks by gid only, with no names or durations.
nonisolated struct SpclientAlbum: Decodable, Sendable {
    /// Not `PathfinderReleaseDate`: this names no precision, and a missing day or month is the
    /// precision, where pathfinder's reads a date without one as a year.
    struct ReleaseDate: Decodable, Sendable {
        let year: Int?
        let month: Int?
        let day: Int?

        /// `YYYY-MM-DD`, `YYYY-MM` or `YYYY`, as precise as Spotify knows it.
        var formatted: String? {
            guard let year else { return nil }
            guard let month else { return String(format: "%04d", year) }
            guard let day else { return String(format: "%04d-%02d", year, month) }
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
    }

    struct Disc: Decodable, Sendable {
        struct Track: Decodable, Sendable {
            let gid: String?
        }

        let track: [Track]?
    }

    let name: String?
    let artist: [SpclientTrack.Artist]?
    let type: String?
    let date: ReleaseDate?
    let disc: [Disc]?
    let coverGroup: SpclientTrack.Album.CoverGroup?

    /// The tracks, every disc in order, by base62 id.
    var trackIds: [String] {
        (disc ?? []).flatMap { $0.track ?? [] }.compactMap { $0.gid.flatMap(SpotifyGID.base62(fromGID:)) }
    }

    enum CodingKeys: String, CodingKey {
        case name, artist, type, date, disc
        case coverGroup = "cover_group"
    }
}

/// `metadata/4/artist/<gid>`, the part of it the library shows: the name and the portrait,
/// whose images have the album cover's shape (measured 2026-12-21: 160, 320 and 640 pixels).
nonisolated struct SpclientArtist: Decodable, Sendable {
    let name: String?
    let portraitGroup: SpclientTrack.Album.CoverGroup?

    enum CodingKeys: String, CodingKey {
        case name
        case portraitGroup = "portrait_group"
    }
}

extension Album {
    /// An album, with its tracks where they were read: the album page reads them, the library
    /// list does not.
    init?(spclient album: SpclientAlbum, id: String, tracks: [Track]? = nil) {
        guard let name = album.name else { return nil }

        self.init(
            id: id,
            name: name,
            uri: "spotify:album:\(id)",
            images: ImageSet(spclientImages: album.coverGroup?.image),
            releaseDate: album.date?.formatted,
            albumType: album.type?.lowercased(),
            artistId: album.artist?.first?.gid.flatMap(SpotifyGID.base62(fromGID:)),
            artistName: album.artist?.first?.name ?? "Unknown",
            trackIds: tracks?.map(\.id) ?? [],
            totalDurationMs: tracks?.reduce(0) { $0 + $1.durationMs },
            // With the tracks here, the views count them rather than trust a number that could
            // disagree with the rows on screen.
            knownTrackCount: tracks == nil ? (album.disc ?? []).reduce(0) { $0 + ($1.track?.count ?? 0) } : nil,
            detailsLoaded: tracks != nil,
            tracksLoaded: tracks != nil,
        )
    }
}

extension Artist {
    init?(spclient artist: SpclientArtist, id: String) {
        guard let name = artist.name else { return nil }

        self.init(
            id: id,
            name: name,
            uri: "spotify:artist:\(id)",
            images: ImageSet(spclientImages: artist.portraitGroup?.image),
        )
    }
}

// MARK: - Liked Songs

/// Liked Songs, read as the playlist Spotify's own clients now read it as.
///
/// **One uri, not one per account.** `spotify:playlist:37i9dQZF1F5p3rmiWPIYgZ` is a constant in
/// the web player's bundle (beside "Your Episodes", `37i9dQZF1FgnTBfUlzkeKt`), so every
/// account's client asks for the same one and the service answers with the caller's own songs.
/// The web player switched to it behind two flags, `enableLikedSongsListPlatform` and
/// `enableLikedSongsAsPlaylist`, both on by default, and playing Liked Songs swaps
/// `spotify:collection:tracks` for this uri. spclient's playlist service answers it like any
/// playlist, with the add time on every row (measured 2026-12-22).
///
/// **The list and the playback context have to be the same thing**, because the favorites view
/// starts playback by index. `spotify:collection:tracks` resolves to the same songs in a
/// different order wherever several share an `addedAt` to the second: measured on 2026-09-29,
/// 121 of 609 rows sat at an index where it held another song. Reading this playlist's own rows
/// keeps the two in step, and so do their ids: a relinked song is the row's own id, the one the
/// context plays.
///
/// Writes go to the collection service (`SpclientAPI.saveToLibrary`): the playlist is a view of
/// the collection, not a playlist anyone edits.
nonisolated enum LikedSongs {
    static let id = "37i9dQZF1F5p3rmiWPIYgZ"
    static let uri = "spotify:playlist:\(id)"

    /// One page of the favorites list. Only a page, not the whole list: the view loads more as
    /// it scrolls.
    static let pageLimit = 50
}
