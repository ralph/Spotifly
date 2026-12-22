//
//  PathfinderEntities.swift
//  Spotifly
//
//  Turning pathfinder results into the entities AppStore holds.
//

import Foundation

/// # Identity
///
/// Pathfinder resolves the catalogue against the account server-side and returns one entity,
/// whose `id` and `uri` are the identity. There is no `linked_from`, no second id, and nothing
/// to unwind — so these conversions take the id as given.
///
/// That measurement is what set the app's rule rather than the other way round: pathfinder
/// returns the market recording and offers no way back to the original, so the market id is the
/// identity everywhere (`AGENTS.md`, "Track identity is the market id"). The Web API path was
/// changed to match, not this one.
extension ImageSet {
    /// Pathfinder returns image sources with dimensions, in the same shape as the Web API's
    /// images once unwrapped.
    init(pathfinderSources sources: [PathfinderImage.Source]?) {
        let variants = (sources ?? []).compactMap { source -> ImageVariant? in
            guard let urlString = source.url, let url = URL(string: urlString) else { return nil }
            return ImageVariant(url: url, size: source.width ?? source.height ?? 0)
        }
        self.init(variants: variants.sorted { $0.size > $1.size })
    }
}

extension Playability {
    /// Unplayable only where the answer says so; one that does not say plays.
    init(pathfinder playability: PathfinderPlayability?) {
        self = playability?.playable == false ? .unplayable(reason: playability?.reason) : .playable
    }
}

extension Track {
    /// Nil when the result carries no id or uri — an entity `AppStore` could not key.
    init?(pathfinder track: PathfinderTrack) {
        guard let id = track.id, let uri = track.uri else { return nil }

        self.init(
            id: id,
            name: track.name ?? "",
            uri: uri,
            durationMs: track.durationMs ?? 0,
            trackNumber: nil,
            albumId: track.albumOfTrack?.id ?? track.albumOfTrack?.uri.flatMap(SpotifyURI.id(from:)),
            artistId: track.firstArtistId,
            artistName: track.artistNames.first ?? "Unknown",
            albumName: track.albumOfTrack?.name,
            images: ImageSet(pathfinderSources: track.albumOfTrack?.coverArt?.sources),
            playability: Playability(pathfinder: track.playability),
        )
    }
}

extension Album {
    init?(pathfinder album: PathfinderAlbum) {
        guard let id = album.id, let uri = album.uri else { return nil }

        self.init(
            id: id,
            name: album.name ?? "",
            uri: uri,
            images: ImageSet(pathfinderSources: album.coverArt?.sources),
            // Search returns only the year. The album's page reads the precise one from spclient.
            releaseDate: album.date?.formatted,
            albumType: album.type?.lowercased(),
            artistId: album.artists?.items?.first?.id,
            artistName: album.artistNames.first ?? "Unknown",
            trackIds: [],
            totalDurationMs: nil,
            // Search carries no track count, and claiming zero would be a lie the album view
            // would then display. The detail load fills it in.
            knownTrackCount: 0,
            detailsLoaded: false,
        )
    }
}

extension Artist {
    init?(pathfinder artist: PathfinderArtist) {
        guard let id = artist.id, let uri = artist.uri else { return nil }

        self.init(
            id: id,
            name: artist.name ?? "",
            uri: uri,
            images: ImageSet(pathfinderSources: artist.visuals?.avatarImage?.sources),
        )
    }
}

extension Playlist {
    init?(pathfinder playlist: PathfinderPlaylist) {
        guard let id = playlist.id, let uri = playlist.uri else { return nil }

        let owner = playlist.ownerV2?.data

        self.init(
            id: id,
            name: playlist.name ?? "",
            // Normalised here as it was on the Web API path: an empty or literally "null"
            // description is no description. Which API produced it makes no difference to the
            // header that renders it.
            description: playlist.description.normalizedPlaylistDescription,
            images: ImageSet(pathfinderSources: (playlist.images?.items ?? []).first?.sources),
            uri: uri,
            isPublic: true,
            ownerId: owner?.id ?? "",
            ownerName: playlist.ownerName ?? "",
            items: [],
            totalDurationMs: nil,
            knownTrackCount: 0,
        )
    }
}
