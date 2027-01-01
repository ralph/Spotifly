//
//  AppStoreCacheTests.swift
//  SpotiflyTests
//
//  The store's caching invariants: what we already know is never downgraded, and
//  a load that came back empty still counts as loaded.
//

@testable import Spotifly
import Testing

@MainActor
struct AppStoreCacheTests {
    @Test func `a stub album does not overwrite fetched metadata`() {
        let store = AppStore()
        store.upsertAlbum(fetchedAlbum(id: "a", name: "Real Name"))

        store.upsertAlbum(stubAlbum(id: "a", name: "Stub Name"))

        #expect(store.albums["a"]?.name == "Real Name")
        #expect(store.albums["a"]?.releaseDate == "2025-06-13")
        #expect(store.albums["a"]?.detailsLoaded == true)
    }

    /// A start page entry names no type, and replaced a discography's single, which the artist
    /// page then listed among the albums.
    @Test func `a summary naming no type or date keeps the discography's`() {
        let store = AppStore()
        store.upsertAlbum(album(id: "a", releaseDate: "2024", albumType: "single", detailsLoaded: false))

        store.upsertAlbum(stubAlbum(id: "a", name: "Stub Name"))

        #expect(store.albums["a"]?.albumType == "single")
        #expect(store.albums["a"]?.releaseDate == "2024")
    }

    /// The library's list names each playlist's revision. A song added on a phone showed only
    /// after a relaunch.
    @Test func `a playlist changed on Spotify is read again, one that is not keeps its rows`() {
        func playlist(revision: String?, items: [PlaylistItem] = [], tracksLoaded: Bool = false) -> Playlist {
            Playlist(
                id: "p", name: "Mix", description: nil, images: ImageSet(variants: []), uri: "spotify:playlist:p",
                isPublic: true, ownerId: "ralph", ownerName: "Ralph", items: items, knownTrackCount: 1,
                tracksLoaded: tracksLoaded, revision: revision,
            )
        }
        let store = AppStore()
        store.upsertPlaylist(playlist(revision: "r1", items: [PlaylistItem(uid: "u1", trackId: "t1")], tracksLoaded: true))

        store.upsertPlaylist(playlist(revision: "r1"))
        store.upsertPlaylist(playlist(revision: nil))
        #expect(store.playlists["p"]?.tracksLoaded == true)

        store.upsertPlaylist(playlist(revision: "r2"))
        #expect(store.playlists["p"]?.tracksLoaded == false)
        #expect(store.playlists["p"]?.items.count == 1)
    }

    /// Spotify's list moves with each change, and the next page starts where it then is.
    @Test func `a playlist removed or repeated leaves the pages whole`() {
        let store = AppStore()
        store.setUserPlaylistIds(["a", "b"])
        store.playlistsPagination.advance(by: 2, total: 4)

        store.appendUserPlaylistIds(["b", "c"])
        #expect(store.userPlaylistIds == ["a", "b", "c"])

        store.removePlaylistFromUserLibrary("a")
        #expect(store.playlistsPagination.nextOffset == 1)
        store.removePlaylistFromUserLibrary("never listed")
        #expect(store.playlistsPagination.nextOffset == 1)
    }

    @Test func `fetched metadata replaces a stub`() {
        let store = AppStore()
        store.upsertAlbum(stubAlbum(id: "a", name: "Stub Name"))

        store.upsertAlbum(fetchedAlbum(id: "a", name: "Real Name"))

        #expect(store.albums["a"]?.name == "Real Name")
        #expect(store.albums["a"]?.detailsLoaded == true)
    }

    @Test func `re-fetching metadata keeps loaded tracks`() {
        let store = AppStore()
        store.upsertAlbum(fetchedAlbum(id: "a", name: "Album"))
        store.setAlbumTracks(["t1", "t2"], totalDurationMs: 1000, for: "a")

        store.upsertAlbum(fetchedAlbum(id: "a", name: "Album"))

        #expect(store.albums["a"]?.trackIds == ["t1", "t2"])
        #expect(store.albums["a"]?.tracksLoaded == true)
        #expect(store.albums["a"]?.totalDurationMs == 1000)
    }

    @Test func `an album with no tracks still counts as loaded`() {
        let store = AppStore()
        store.upsertAlbum(fetchedAlbum(id: "a", name: "Album"))

        store.setAlbumTracks([], totalDurationMs: 0, for: "a")

        #expect(store.albums["a"]?.tracksLoaded == true)
        #expect(store.albums["a"]?.trackCount == 0)
    }

    @Test func `an emptied playlist still counts as loaded`() {
        let store = AppStore()
        store.upsertPlaylist(playlist(id: "p"))
        store.setPlaylistTracks([PlaylistItem(uid: "u1", trackId: "t1")], totalDurationMs: 500, for: "p")

        store.removePlaylistItem(uid: "u1", playlistId: "p")

        #expect(store.playlists["p"]?.tracksLoaded == true)
        #expect(store.playlists["p"]?.trackIds.isEmpty == true)
    }

    /// A start page Recents entry names no owner and no description. The owner-only actions went
    /// from an owned playlist, and Edit Details would have saved a blank description over the
    /// real one; what a load found stays.
    @Test func `a summary naming no owner or description keeps what a load found`() {
        let store = AppStore()
        var loaded = playlist(id: "p")
        loaded.description = "description abc"
        store.upsertPlaylist(loaded)
        store.setPlaylistTracks([PlaylistItem(uid: "u1", trackId: "t1")], totalDurationMs: 500, for: "p")

        var summary = playlist(id: "p")
        summary.ownerId = ""
        store.upsertPlaylist(summary)
        #expect(store.playlists["p"]?.ownerId == "owner")
        #expect(store.playlists["p"]?.description == "description abc")

        // A load of the whole playlist that finds none means it was cleared.
        var reloaded = playlist(id: "p")
        reloaded.tracksLoaded = true
        store.upsertPlaylist(reloaded)
        #expect(store.playlists["p"]?.description == nil)
    }

    @Test func `artist albums are cached in order`() {
        let store = AppStore()
        store.upsertAlbums([fetchedAlbum(id: "a2", name: "Second"), fetchedAlbum(id: "a1", name: "First")])

        #expect(store.albums(forArtist: "artist") == nil)

        store.setArtistAlbums(["a1", "a2"], for: "artist")

        #expect(store.albums(forArtist: "artist")?.map(\.name) == ["First", "Second"])
    }

    // MARK: - Fixtures

    /// Everything a metadata fetch answers with.
    private func fetchedAlbum(id: String, name: String) -> Album {
        album(
            id: id,
            name: name,
            releaseDate: "2025-06-13",
            artistId: "artist",
        )
    }

    /// What `TopItemsService` can build out of a track's album object.
    private func stubAlbum(id: String, name: String) -> Album {
        album(id: id, name: name, albumType: nil, artistId: "artist", detailsLoaded: false)
    }
}

/// Spotify's playlist list answers with the literal string "null" for a playlist without a
/// description, which the detail header rendered as text.
struct PlaylistDescriptionTests {
    @Test func `a literal null description is treated as absent`() {
        #expect(String?("null").normalizedPlaylistDescription == nil)
        #expect(String?("").normalizedPlaylistDescription == nil)
        #expect(String?(nil).normalizedPlaylistDescription == nil)
        #expect(String?("Real description").normalizedPlaylistDescription == "Real description")
    }

    /// As the start page sent them on 2026-10-02.
    @Test func `a description reads as the text its HTML shows`() {
        #expect(String?("<a href=spotify:playlist:37i9dQZF1EIXPRB6OHORIn>Brian Fallon</a>, <a href=spotify:playlist:37i9dQZF1EIZN733xVL21v>The Horrible Crowes</a> und mehr").normalizedPlaylistDescription
            == "Brian Fallon, The Horrible Crowes und mehr")
        #expect(String?("a chronicle of Terri Hooley&#x27;s life").normalizedPlaylistDescription == "a chronicle of Terri Hooley's life")
        #expect(String?("Die handverlesene Playlist zum Fest & Flauschig Podcast.").normalizedPlaylistDescription
            == "Die handverlesene Playlist zum Fest & Flauschig Podcast.")
    }

    /// A `<` the user typed comes escaped, and stays a `<`; only Spotify's own tags go, before the
    /// entities are decoded.
    @Test func `escaped characters come back as typed`() {
        let text = { (html: String) in String?(html).normalizedPlaylistDescription }
        #expect(text("I &lt;3 this &amp; that &quot;song&quot; &#39;99") == "I <3 this & that \"song\" '99")
        #expect(text("a typed &lt;b&gt;tag&lt;/b&gt;") == "a typed <b>tag</b>")
        #expect(text("a < b and c > d") == "a < b and c > d")
        #expect(text("&unknown; &#xZZ; &#xD800; stays") == "&unknown; &#xZZ; &#xD800; stays")
        #expect(text("<a href=spotify:x></a>") == nil)
    }
}
