//
//  PathfinderLibrary.swift
//  Spotifly
//
//  Liked Songs as pathfinder reads it, and the orders the album list offers.
//

import Foundation

/// `{ "isoString": "2026-08-13T07:12:40Z" }`, which is how this API spells every timestamp.
nonisolated struct PathfinderTimestamp: Decodable, Sendable {
    let isoString: String?

    var date: Date? {
        isoString.flatMap { try? Date($0, strategy: .iso8601) }
    }
}

// MARK: - Liked Songs

/// Liked Songs, read as the playlist Spotify's own clients now read it as.
///
/// **One uri, not one per account.** `spotify:playlist:37i9dQZF1F5p3rmiWPIYgZ` is a constant in
/// the web player's bundle (beside "Your Episodes", `37i9dQZF1FgnTBfUlzkeKt`), so every
/// account's web player asks for the same one and the service answers with the caller's own
/// songs. The web player switched to it behind two flags, `enableLikedSongsListPlatform` and
/// `enableLikedSongsAsPlaylist`, both on by default: `/collection/tracks` pages with
/// `fetchPlaylist`/`fetchPlaylistContents`, and playing Liked Songs swaps
/// `spotify:collection:tracks` for this uri. The `fetchLibraryTracks` operation this replaces is
/// still in the bundle and still answers, but the web client no longer calls it.
///
/// **The list and the playback context have to be the same thing**, because the favorites view
/// starts playback by index. `spotify:collection:tracks` resolves to the same songs in a
/// different order wherever several share an `addedAt` to the second: measured on 2026-09-29,
/// 121 of 609 rows sat at an index where it held another song. This playlist resolves in exactly
/// the order `fetchPlaylistContents` pages it.
///
/// Writes go to the collection service (`SpclientAPI.saveToLibrary`): the playlist is a view of
/// the collection, not a playlist anyone edits.
nonisolated enum LikedSongs {
    static let uri = "spotify:playlist:37i9dQZF1F5p3rmiWPIYgZ"

    /// One page of the favorites list. Only a page, not the whole list: the view loads more as
    /// it scrolls.
    static let pageLimit = 50
}

/// The orders the album list offers, the ones Spotify's own apps offer for it. The collection
/// keeps albums by uri, so `AlbumService` sorts them itself.
nonisolated enum AlbumSort: String, CaseIterable, Sendable {
    case recentlyAdded
    case title
    case artist

    /// What the sort menu calls it.
    var title: LocalizedStringResource {
        switch self {
        case .recentlyAdded: "library.sort.recently_added"
        case .title: "library.sort.title"
        case .artist: "library.sort.artist"
        }
    }
}
