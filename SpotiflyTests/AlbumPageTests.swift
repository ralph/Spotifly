//
//  AlbumPageTests.swift
//  SpotiflyTests
//
//  The album page, read from spclient's album metadata and the metadata of its tracks.
//

import Foundation
@testable import Spotifly
import Testing

/// `metadata/4/album/<gid>` for Carl Barât, "Let It Reign", measured 2026-12-22, trimmed to
/// the fields read and to its first two tracks.
private let albumJSON = #"{"gid":"02ffdcb16ea546a2aa1223385f11fe18","name":"Let It Reign","artist":[{"gid":"948b3452c93f4358a1370adf27fef56a","name":"Carl Barât"}],"type":"ALBUM","date":{"year":2015,"month":2,"day":16},"disc":[{"number":1,"track":[{"gid":"874597a4797f441a9264f5161fc59a00"},{"gid":"8fbdc3e2e8b24d0da2bfbffbf3bd85b5"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e02f93107fb12a1c9b4629a4c0f","size":"DEFAULT","width":300,"height":300},{"file_id":"ab67616d00004851f93107fb12a1c9b4629a4c0f","size":"SMALL","width":64,"height":64},{"file_id":"ab67616d0000b273f93107fb12a1c9b4629a4c0f","size":"LARGE","width":640,"height":640}]}}"#

/// `metadata/4/track/<gid>` for those two tracks, measured 2026-12-22 and trimmed.
private let trackJSON = [
    "874597a4797f441a9264f5161fc59a00": #"{"gid":"874597a4797f441a9264f5161fc59a00","name":"Glory Days","number":1,"disc_number":1,"duration":222681,"album":{"gid":"02ffdcb16ea546a2aa1223385f11fe18","name":"Let It Reign","cover_group":{"image":[{"file_id":"ab67616d00001e02f93107fb12a1c9b4629a4c0f","size":"DEFAULT","width":300,"height":300},{"file_id":"ab67616d00004851f93107fb12a1c9b4629a4c0f","size":"SMALL","width":64,"height":64},{"file_id":"ab67616d0000b273f93107fb12a1c9b4629a4c0f","size":"LARGE","width":640,"height":640}]}},"artist":[{"gid":"948b3452c93f4358a1370adf27fef56a","name":"Carl Barât"}]}"#,
    "8fbdc3e2e8b24d0da2bfbffbf3bd85b5": #"{"gid":"8fbdc3e2e8b24d0da2bfbffbf3bd85b5","name":"Victory Gin","number":2,"disc_number":1,"duration":234836,"album":{"gid":"02ffdcb16ea546a2aa1223385f11fe18","name":"Let It Reign","cover_group":{"image":[{"file_id":"ab67616d00001e02f93107fb12a1c9b4629a4c0f","size":"DEFAULT","width":300,"height":300},{"file_id":"ab67616d00004851f93107fb12a1c9b4629a4c0f","size":"SMALL","width":64,"height":64},{"file_id":"ab67616d0000b273f93107fb12a1c9b4629a4c0f","size":"LARGE","width":640,"height":640}]}},"artist":[{"gid":"948b3452c93f4358a1370adf27fef56a","name":"Carl Barât"}]}"#,
]

/// A spclient with that album and its tracks.
private func albumSpclient(paths: Recorder<String> = Recorder()) -> SpclientAPI {
    metadataSpclient(trackJSON.merging(["02ffdcb16ea546a2aa1223385f11fe18": albumJSON]) { a, _ in a }, paths: paths)
}

@MainActor
struct AlbumPageTests {
    @Test func `the album page holds the album and its tracks in order`() async throws {
        let store = AppStore()
        let service = AlbumService(store: store, spclientAPI: albumSpclient())

        try await service.ensureAlbumLoaded(albumId: "05EUFesm2wcq95fTcyLFBm")

        let album = try #require(store.albums["05EUFesm2wcq95fTcyLFBm"])
        #expect(album.detailsLoaded)
        #expect(album.tracksLoaded)
        #expect(album.trackIds == ["47fLBX28I5ENy0Dt1nxa3m", "4neCN9gvOZpP5uSVFVQgmh"])
        #expect(album.totalDurationMs == 222_681 + 234_836)
        #expect(album.releaseDate == "2015-02-16")
        let first = try #require(store.tracks["47fLBX28I5ENy0Dt1nxa3m"])
        #expect(first.name == "Glory Days")
        #expect(first.trackNumber == 1)
        #expect(first.albumId == "05EUFesm2wcq95fTcyLFBm")
    }

    @Test func `a second visit asks nothing`() async throws {
        let paths = Recorder<String>()
        let service = AlbumService(store: AppStore(), spclientAPI: albumSpclient(paths: paths))

        try await service.ensureAlbumLoaded(albumId: "05EUFesm2wcq95fTcyLFBm")
        try await service.ensureAlbumLoaded(albumId: "05EUFesm2wcq95fTcyLFBm")

        #expect(paths.values.count == 3)
    }

    /// A page Spotify has none of is asked for once a session: every visit asked again, for
    /// the same answer.
    @Test func `an album Spotify has none of is asked for once`() async {
        let paths = Recorder<String>()
        let service = AlbumService(store: AppStore(), spclientAPI: albumSpclient(paths: paths))

        for _ in 0 ..< 2 {
            await #expect(throws: PartnerAPIError.notFound(.album)) {
                try await service.ensureAlbumLoaded(albumId: "2ZWlPOoWh0626oTaHrnl2a")
            }
        }
        #expect(paths.values.count == 1)
    }
}

extension AlbumPageTests {
    /// The track playing, or one from a playlist, is already in the store: opening its album
    /// reads only the others.
    @Test func `a track already in the store is not read again`() async throws {
        let store = AppStore()
        let paths = Recorder<String>()
        let service = AlbumService(store: store, spclientAPI: albumSpclient(paths: paths))
        let stored = try #require(try await albumSpclient().trackEntities(ids: ["47fLBX28I5ENy0Dt1nxa3m"]).values.first)
        store.upsertTracks([stored])

        try await service.ensureAlbumLoaded(albumId: "05EUFesm2wcq95fTcyLFBm")

        #expect(paths.values.count { $0.contains("metadata/4/track/") } == 1)
        #expect(store.albums["05EUFesm2wcq95fTcyLFBm"]?.trackIds.count == 2)
    }
}
