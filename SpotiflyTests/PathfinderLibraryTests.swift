//
//  PathfinderLibraryTests.swift
//  SpotiflyTests
//
//  Liked Songs as pathfinder pages it, library pagination, and kind-checked uris.
//

import Foundation
@testable import Spotifly
import Testing

/// Liked Songs, trimmed from a real `fetchPlaylistContents` page taken on 2026-09-29 (the first
/// two of 609). A playlist page like any other, which is the point: no `_uri` wrapper, no
/// `me.library` nesting, only `content`.
private let likedSongsJSON = Data("""
{"data":{"playlistV2":{"__typename":"Playlist",
  "content":{"__typename":"PlaylistItemsPage","pagingInfo":{"limit":2,"offset":0},"totalCount":609,
  "items":[
    {"uid":"87ced089511bc3c325f3",
     "addedAt":{"isoString":"2026-09-24T15:45:46Z"},
     "itemV2":{"__typename":"TrackResponseWrapper","data":{"__typename":"Track",
       "uri":"spotify:track:7ue34ZxB8zyetZ0BCiIrn2","name":"The Diamond Church Street Choir",
       "trackNumber":4,"discNumber":1,"trackDuration":{"totalMilliseconds":192013},
       "albumOfTrack":{"uri":"spotify:album:57wwUFU2vcfs6qNDLCBnUG","name":"American Slang",
         "coverArt":{"sources":[{"height":300,"width":300,
           "url":"https://i.scdn.co/image/ab67616d00001e02c37028702ae2338a7f34175d"}]}},
       "artists":{"items":[{"uri":"spotify:artist:7If8DXZN7mlGdQkLE2FaMo",
                            "profile":{"name":"The Gaslight Anthem"}}]}}}},
    {"uid":"195f8110b593d39eb69b",
     "addedAt":{"isoString":"2026-08-15T20:13:22Z"},
     "itemV2":{"__typename":"TrackResponseWrapper","data":{"__typename":"Track",
       "uri":"spotify:track:6tuiDRFaXOBqFLpeTBjAAn","name":"Gold Lion",
       "trackNumber":1,"discNumber":1,"trackDuration":{"totalMilliseconds":187133},
       "albumOfTrack":{"uri":"spotify:album:3lgIiynXHTZYaSvS1ZrMxG","name":"Show Your Bones",
         "coverArt":{"sources":[{"height":300,"width":300,
           "url":"https://i.scdn.co/image/ab67616d00001e027e2a5058ebceafaf066eb893"}]}},
       "artists":{"items":[{"uri":"spotify:artist:3TNt4aUIxgfy9aoaft5Jj2",
                            "profile":{"name":"Yeah Yeah Yeahs"}}]}}}},
    {"uid":"0000000000000000dead",
     "itemV2":{"__typename":"TrackResponseWrapper","data":{"__typename":"Track",
       "name":"No uri, dropped"}}}
  ]}}}}
""".utf8)

struct PathfinderAlbumDateTests {
    @Test func `a search album resolves its year-only date`() throws {
        let json = Data(#"{"uri":"spotify:album:a","name":"A","date":{"year":2001}}"#.utf8)
        let album = try JSONDecoder().decode(PathfinderAlbum.self, from: json)

        #expect(album.date?.formatted == "2001")
    }
}

private func likedSongsPage() throws -> PathfinderPlaylistUnion.Content {
    let response = try JSONDecoder().decode(PathfinderPlaylistResponse.self, from: likedSongsJSON)
    return try #require(response.data?.playlistV2?.content)
}

@MainActor
struct LikedSongsTests {
    @Test func `a page of Liked Songs becomes its tracks, newest first`() throws {
        let page = try likedSongsPage()
        let tracks = page.tracks

        #expect(page.totalCount == 609)
        // The third row has no track uri and is dropped rather than failing the page.
        #expect(page.items?.count == 3)
        #expect(tracks.map(\.id) == ["7ue34ZxB8zyetZ0BCiIrn2", "6tuiDRFaXOBqFLpeTBjAAn"])

        let first = try #require(tracks.first)
        #expect(first.uri == "spotify:track:7ue34ZxB8zyetZ0BCiIrn2")
        #expect(first.name == "The Diamond Church Street Choir")
        #expect(first.durationMs == 192_013)
        #expect(first.trackNumber == 4)
        #expect(first.albumId == "57wwUFU2vcfs6qNDLCBnUG")
        #expect(first.albumName == "American Slang")
        #expect(first.artistId == "7If8DXZN7mlGdQkLE2FaMo")
        #expect(first.artistName == "The Gaslight Anthem")
    }

    /// The same uri for every account, asked for through the contents-only operation of the
    /// playlist document. Any other uri here would page one list and play another.
    @Test func `Liked Songs is asked for as its playlist, one page at a time`() async throws {
        let sent = Recorder<Data>()
        let api = partnerAPI { request in
            sent.record(request.httpBody ?? Data())
            return (likedSongsJSON, httpResponse(200))
        }

        let page = try await api.likedSongs(offset: 50)
        #expect(page.totalCount == 609)

        let body = try #require(sent.values.first)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try #require(json["variables"] as? [String: Any])
        let extensions = try #require(json["extensions"] as? [String: Any])
        let persisted = try #require(extensions["persistedQuery"] as? [String: Any])

        #expect(json["operationName"] as? String == "fetchPlaylistContents")
        #expect(persisted["sha256Hash"] as? String == PathfinderOperation.fetchPlaylist.sha256Hash)
        #expect(variables["uri"] as? String == "spotify:playlist:37i9dQZF1F5p3rmiWPIYgZ")
        #expect(variables["offset"] as? Int == 50)
        #expect(variables["limit"] as? Int == LikedSongs.pageLimit)
    }

    @Test func `loading favorites stores the page in order and marks it saved`() async throws {
        let store = AppStore()
        let service = TrackService(
            store: store,
            partnerAPI: partnerAPI { _ in (likedSongsJSON, httpResponse(200)) },
        )

        try await service.loadFavorites()

        #expect(store.savedTrackIds == ["7ue34ZxB8zyetZ0BCiIrn2", "6tuiDRFaXOBqFLpeTBjAAn"])
        #expect(store.favoriteTracks.map(\.name) == ["The Diamond Church Street Choir", "Gold Lion"])
        #expect(store.isFavorite("6tuiDRFaXOBqFLpeTBjAAn"))
        // Three items arrived, one unreadable: the offset moves past all three.
        #expect(store.favoritesPagination.nextOffset == 3)
        #expect(store.favoritesPagination.total == 609)
        #expect(store.favoritesPagination.hasMore)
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
