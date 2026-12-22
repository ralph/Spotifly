//
//  ArtistPageTests.swift
//  SpotiflyTests
//
//  The artist page, read from spclient's metadata.
//

import Foundation
@testable import Spotifly
import Testing

/// Daft Punk's `metadata/4/artist`, trimmed from a real answer taken on 2026-12-22 to one album
/// and one single, each listed under two ids as Spotify lists them; and the two releases' own
/// metadata, the first id of each, trimmed.
private let artistJSON = #"{"gid":"9352616e1b6a4a5fbe8764a1648b51ac","name":"Daft Punk","portrait_group":{"image":[{"file_id":"ab67616100005174d3aa7cc0e419b6c459b08e8e","size":"DEFAULT","width":320,"height":320}]},"album_group":[{"album":[{"gid":"8f1ac2002a0f4ee4ae8981e75f772cea"},{"gid":"47b2662d1bc34c9e862ffd8d4087d819"}]}],"single_group":[{"album":[{"gid":"1325d08b791046d78e89247faf36808b"},{"gid":"01e4f20b031c442aa867f687e756b060"}]}]}"#

private let metadata = [
    "9352616e1b6a4a5fbe8764a1648b51ac": artistJSON,
    "8f1ac2002a0f4ee4ae8981e75f772cea": #"{"gid":"8f1ac2002a0f4ee4ae8981e75f772cea","name":"Random Access Memories","type":"ALBUM","date":{"year":2013,"month":5,"day":20},"artist":[{"gid":"9352616e1b6a4a5fbe8764a1648b51ac","name":"Daft Punk"}],"disc":[{"number":1,"track":[{"gid":"073cc216268f419fa2136144d20bb0df"},{"gid":"692ed2f264e94c538a43db563383dc88"},{"gid":"0ce4c34881aa49cd8a2afb5c5588fb62"},{"gid":"f9e4782d5bd54793a17b8cfd35e609b9"},{"gid":"486fd01a536649d0be086e1132640cec"},{"gid":"b8d5d60b0fe74b719d81148c85187fef"},{"gid":"f2cecc69d28c43308f53f84554ae12b3"},{"gid":"ca16ac687593462f8a7bb7dcd6e93154"},{"gid":"0a9cb895a1c54aa281e2ff8612c89391"},{"gid":"eaf11f4c56a24ff0a93f97afadee4150"},{"gid":"1770739e06554fe78edbdcc68fe290c7"},{"gid":"65da7e0cecc44c1e8e9f4e0594a1f038"},{"gid":"5a7760d6a6c940208d6803c3bec8e662"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e029b9b36b0e22870b9f542d937","size":"DEFAULT","width":300,"height":300}]}}"#,
    "1325d08b791046d78e89247faf36808b": #"{"gid":"1325d08b791046d78e89247faf36808b","name":"Harder, Better, Faster, Stronger","type":"SINGLE","date":{"year":2001,"month":10,"day":13},"artist":[{"gid":"9352616e1b6a4a5fbe8764a1648b51ac","name":"Daft Punk"}],"disc":[{"number":1,"track":[{"gid":"48766b16f3a54d2ab045ff46b869a3ab"},{"gid":"7310b5f5dfa847cea404b99e60478c14"},{"gid":"ef24bdf5950e40ecbd3aada75d29de57"},{"gid":"d874a1009d9a400dbf4e95c5ba98c74e"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e02432134900b972043b6faaccd","size":"DEFAULT","width":300,"height":300}]}}"#,
]

private let daftPunk = "4tZwfgrHOc3mvqYlEYSvVi"

@MainActor
struct ArtistPageTests {
    @Test func `the artist and their releases come from metadata, newest first`() async throws {
        let store = AppStore()
        let paths = Recorder<String>()
        let service = ArtistService(store: store, spclientAPI: metadataSpclient(metadata, paths: paths))

        try await service.ensureArtistLoaded(artistId: daftPunk)

        let artist = try #require(store.artists[daftPunk])
        #expect(artist.name == "Daft Punk")
        #expect(artist.uri == "spotify:artist:\(daftPunk)")
        #expect(store.artistAlbumIds[daftPunk] == ["4m2880jivSbbyEGAKfITCa", "0A88p2r8PWnWGvWjzAnUrV"])

        let album = try #require(store.albums["4m2880jivSbbyEGAKfITCa"])
        #expect(album.name == "Random Access Memories")
        #expect(album.albumType == "album")
        #expect(album.releaseDate == "2013-05-20")
        #expect(album.trackCount == 13)
        #expect(store.albums["0A88p2r8PWnWGvWjzAnUrV"]?.albumType == "single")
        // The second id of each release is not read.
        #expect(!paths.values.contains { $0.hasSuffix("47b2662d1bc34c9e862ffd8d4087d819") })
    }

    @Test func `a release the store already knows with its type and date is not read again`() async throws {
        let store = AppStore()
        store.upsertAlbums([Album(
            id: "0A88p2r8PWnWGvWjzAnUrV", name: "Harder, Better, Faster, Stronger", uri: "spotify:album:0A88p2r8PWnWGvWjzAnUrV",
            images: ImageSet(variants: []), releaseDate: "2001-10-13", albumType: "single",
            artistId: daftPunk, artistName: "Daft Punk", detailsLoaded: false,
        )])
        let paths = Recorder<String>()
        let service = ArtistService(store: store, spclientAPI: metadataSpclient(metadata, paths: paths))

        try await service.ensureArtistLoaded(artistId: daftPunk)

        #expect(store.artistAlbumIds[daftPunk] == ["4m2880jivSbbyEGAKfITCa", "0A88p2r8PWnWGvWjzAnUrV"])
        #expect(!paths.values.contains { $0.hasSuffix("1325d08b791046d78e89247faf36808b") })
    }

    @Test func `an artist Spotify has none of is not found`() async {
        let service = ArtistService(store: AppStore(), spclientAPI: metadataSpclient([:]))

        await #expect(throws: PartnerAPIError.notFound(.artist)) {
            try await service.ensureArtistLoaded(artistId: "0000000000000000000000")
        }
    }
}
