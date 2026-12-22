//
//  PlaylistMosaic.swift
//  Spotifly
//
//  Cover art for a playlist without a cover of its own.
//

import Foundation

/// A mosaic of four album covers, or the one cover where a playlist's first rows hold fewer
/// albums, as Spotify's apps show for a playlist without a cover of its own.
///
/// Spotify puts its mosaic together on the server, and neither the rootlist nor the playlist
/// service names it, so it is put together here from the albums of the first rows.
/// `mosaic.scdn.co` composes any four covers named by their 300-pixel file ids, which Spotify's
/// own mosaics list in sorted order (`https://mosaic.scdn.co/640/ab67616d00001e02026124…`, read
/// off the web player on 2026-12-21). Which albums Spotify picks is not known: its mosaic for a
/// playlist whose first twelve rows are one album named four others.
enum PlaylistMosaic {
    /// How many rows the covers are looked for in.
    private static let rows = 8

    /// Nil when the first rows hold no track with a cover.
    static func images(playlistId: String, api: SpclientAPI) async throws -> ImageSet? {
        var seen = Set<String>()
        let trackIds = try await api.firstRows(id: playlistId, length: rows).rows
            .compactMap { SpotifyURI.id(from: $0.uri, kind: "track") }
            .filter { seen.insert($0).inserted }
        let tracks = try await api.tracks(ids: trackIds)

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
