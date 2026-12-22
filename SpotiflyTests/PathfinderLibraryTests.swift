//
//  PathfinderLibraryTests.swift
//  SpotiflyTests
//
//  Liked Songs, library pagination, and kind-checked uris.
//

import Foundation
@testable import Spotifly
import Testing

/// Liked Songs from spclient's playlist service, trimmed from a real page taken on 2026-12-22
/// (the first two of 325), and its tracks' `metadata/4/track` answers, trimmed.
private let likedSongsJSON = #"{"revision":"Gmt0ggAAAAAAAAAAAAAAAAAAAAAAAANF","length":325,"contents":{"items":[{"uri":"spotify:track:2Ykid5zsdq57bc9km6fDub","attributes":{"timestamp":"1796466063000","itemId":"bbHAcg+Pe3krFw=="}},{"uri":"spotify:track:41FNZsY7w7KaTQ2bjxdR6w","attributes":{"timestamp":"1793640669000","itemId":"mYHeEfyA74Qnxw=="}}]}}"#

private let likedTrackJSON = [
    "61af232be0e24c28a23cd69feca4bd93": #"{"gid":"61af232be0e24c28a23cd69feca4bd93","name":"O Holy Night","number":15,"disc_number":1,"duration":268800,"album":{"gid":"364c5e60c0134a94a127f5a16b5a1355","name":"A Very Special Christmas 3","cover_group":{"image":[{"file_id":"ab67616d00001e02928cbca11cb33ce6b27c0b7c","size":"DEFAULT","width":300,"height":300}]}},"artist":[{"gid":"f327ad76f7384daea2c3a68fcace5cb1","name":"Tracy Chapman"}]}"#,
    "8450911cb64b4b83aa8978e2bb399770": #"{"gid":"8450911cb64b4b83aa8978e2bb399770","name":"MOON MUSiC","number":1,"disc_number":1,"duration":276476,"album":{"gid":"c143bc97b6574f7896c6005afbcb4bc2","name":"Moon Music","cover_group":{"image":[{"file_id":"ab67616d00001e02f40306925074cfdcd8bee61f","size":"DEFAULT","width":300,"height":300}]}},"artist":[{"gid":"8c35936b5f474f2681fc5f9610112adc","name":"Coldplay"},{"gid":"f84d02c147084d1e8cc91e1a1243fc42","name":"Jon Hopkins"}]}"#,
]

/// A spclient with that page and those tracks.
private func likedSongsSpclient() -> SpclientAPI {
    metadataSpclient(likedTrackJSON) { path in
        guard path.hasSuffix("playlist/v2/playlist/37i9dQZF1F5p3rmiWPIYgZ") else { return nil }
        return (Data(likedSongsJSON.utf8), httpResponse(200))
    }
}

struct PathfinderAlbumDateTests {
    @Test func `a search album resolves its year-only date`() throws {
        let json = Data(#"{"uri":"spotify:album:a","name":"A","date":{"year":2001}}"#.utf8)
        let album = try JSONDecoder().decode(PathfinderAlbum.self, from: json)

        #expect(album.date?.formatted == "2001")
    }
}

@MainActor
struct LikedSongsTests {
    @Test func `loading favorites stores the page in order and marks it saved`() async throws {
        let store = AppStore()
        let service = TrackService(store: store, spclientAPI: likedSongsSpclient())

        try await service.loadFavorites()

        #expect(store.savedTrackIds == ["2Ykid5zsdq57bc9km6fDub", "41FNZsY7w7KaTQ2bjxdR6w"])
        #expect(store.favoriteTracks.map(\.name) == ["O Holy Night", "MOON MUSiC"])
        #expect(store.isFavorite("41FNZsY7w7KaTQ2bjxdR6w"))
        #expect(store.favoritesPagination.nextOffset == 2)
        #expect(store.favoritesPagination.total == 325)
        #expect(store.favoritesPagination.hasMore)
    }

    @Test func `the favorites' total follows a heart taken out and put back`() async throws {
        let store = AppStore()
        try await TrackService(store: store, spclientAPI: likedSongsSpclient()).loadFavorites()

        store.removeTrackFromFavorites("41FNZsY7w7KaTQ2bjxdR6w")
        #expect(store.favoritesPagination.total == 324)

        store.addTrackToFavorites("41FNZsY7w7KaTQ2bjxdR6w")
        #expect(store.favoritesPagination.total == 325)
    }

    @Test func `a heart before the favorites are loaded leaves their total to the load`() async throws {
        let store = AppStore()
        store.addTrackToFavorites("41FNZsY7w7KaTQ2bjxdR6w")
        #expect(store.favoritesPagination.total == 0)

        try await TrackService(store: store, spclientAPI: likedSongsSpclient()).loadFavorites()
        #expect(store.favoritesPagination.total == 325)
    }

    /// The same playlist for every account, which is also what the favorites view plays: any
    /// other list here would page one order and play another.
    @Test func `Liked Songs is asked for as its playlist, one page at a time`() async throws {
        let sent = Recorder<URL>()
        let api = spclientAPI { request in
            if let url = request.url, request.httpMethod != "OPTIONS" { sent.record(url) }
            return (Data(likedSongsJSON.utf8), httpResponse(200))
        }
        let page = try await api.likedSongsPage(offset: 50)

        #expect(page.length == 325)
        let url = try #require(sent.values.first)
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(sent.values.count == 1)
        #expect(url.path == "/playlist/v2/playlist/37i9dQZF1F5p3rmiWPIYgZ")
        #expect(query["from"] == "50")
        #expect(query["length"] == String(LikedSongs.pageLimit))
        #expect(page.rows.first?.addedAt == Date(timeIntervalSince1970: 1_796_466_063))
    }
}

/// Pagination arithmetic the Web API used to do for us.
///
/// `/me/tracks` answered with a `next` URL that was null on the last page, so a client only had
/// to look. The client APIs report a `totalCount` and leave the sums here, which introduces two
/// ways to get it wrong that could not happen before.
@MainActor
struct PaginationAdvanceTests {
    @Test func `the offset advances by what arrived`() {
        var state = PaginationState()

        state.advance(by: 50, total: 120)

        #expect(state.nextOffset == 50)
        #expect(state.total == 120)
        #expect(state.hasMore)
    }

    @Test func `the list ends when the offset reaches the total`() {
        var state = PaginationState()
        state.advance(by: 50, total: 60)
        state.advance(by: 10, total: 60)

        #expect(state.nextOffset == 60)
        #expect(!state.hasMore)
    }

    /// **The end of a list Spotify overcounts.** A `Playlists` page reports folders in its
    /// total and cannot render them, so the offset can never reach `totalCount`. Without this,
    /// `hasMore` would stay true and the list view would ask for another page forever.
    @Test func `an empty page ends the list whatever the total claims`() {
        var state = PaginationState()
        state.advance(by: 14, total: 20)
        #expect(state.hasMore)

        state.advance(by: 0, total: 20)

        #expect(!state.hasMore)
        #expect(state.nextOffset == 14)
    }

    @Test func `a reset puts the list back to its first page`() {
        var state = PaginationState()
        state.advance(by: 50, total: 120)
        state.isLoaded = true

        state.reset()

        #expect(state.nextOffset == 0)
        #expect(state.total == 0)
        #expect(state.hasMore)
        #expect(!state.isLoaded)
    }
}

/// Kind-checked uri parsing, which is what tells a playlist from a folder.
struct SpotifyURIKindTests {
    @Test func `a playlist uri yields its id`() {
        #expect(SpotifyURI.id(from: "spotify:playlist:abc", kind: "playlist") == "abc")
    }

    /// The bug in one line: taking the last component of a folder uri returns a plausible id.
    @Test func `a folder uri yields an id only without the kind check`() {
        let folder = "spotify:user:someone:folder:48e4423c174bd89d"

        #expect(SpotifyURI.id(from: folder) == "48e4423c174bd89d")
        #expect(SpotifyURI.id(from: folder, kind: "playlist") == nil)
    }

    @Test func `the wrong kind is rejected`() {
        #expect(SpotifyURI.id(from: "spotify:album:abc", kind: "playlist") == nil)
        #expect(SpotifyURI.id(from: "spotify:album:abc", kind: "album") == "abc")
    }
}
