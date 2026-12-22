//
//  LibraryCollectionTests.swift
//  SpotiflyTests
//
//  Saved albums and followed artists, read from the collection service and hydrated from
//  spclient's metadata.
//

import Foundation
@testable import Spotifly
import Testing

/// `collection/v2/paging` for `collection` with a limit of 2, measured 2026-12-22: two saved
/// albums, the first saved in 2018 and the second in 2026, and the token of the next page.
private let albumPageHex = "0a2c0a2473706f746966793a616c62756d3a303545554665736d327763713935665463794c46426d108e98cedd050a2c0a2473706f746966793a616c62756d3a3036483979336f425647675951304d634473435958341099e2d6d806122c505a6e754a73394b3056496e7648614c666d436c664a335462346f383332636130306f7a473955705867343d"

/// The same for `artist`, measured 2026-12-22: two followed artists, the newer first by uri.
private let artistPageHex = "0a2d0a2573706f746966793a6172746973743a30304858645a33753554324a5474644745523478566510cdc6b5fc050a2d0a2573706f746966793a6172746973743a30337234694b4c3267323434325054396e32554b7378109998cedd05122c774e3549476d4b63644532765464714245354f2f425a545654527056734352713837376665613535312b633d"

/// `metadata/4/album/<gid>` for the two albums above, measured 2026-12-22 and trimmed to the
/// fields the library reads.
private let albumMetadata = [
    "02ffdcb16ea546a2aa1223385f11fe18": #"{"gid":"02ffdcb16ea546a2aa1223385f11fe18","name":"Let It Reign","artist":[{"gid":"948b3452c93f4358a1370adf27fef56a","name":"Carl Barât"}],"type":"ALBUM","date":{"year":2015,"month":2,"day":16},"disc":[{"number":1,"track":[{"gid":"874597a4797f441a9264f5161fc59a00"},{"gid":"8fbdc3e2e8b24d0da2bfbffbf3bd85b5"},{"gid":"96f01d86cdec4c6d9f84442b9ec1c0ae"},{"gid":"7e4734a43aa64e3db0e41a4fcd71ad96"},{"gid":"8cc6b7195f3f406486f6681e1878c2c6"},{"gid":"644b7a33aba94c86a925f776881dc01f"},{"gid":"16d56aa6720b4bfc847a27ace86c7ab6"},{"gid":"971485605c644471bf3e7fd0c697f6dd"},{"gid":"dc3f515d3ff7447db1df1699a26cd98a"},{"gid":"8fd389393ae44fa0a14628c6827f5657"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e02f93107fb12a1c9b4629a4c0f","size":"DEFAULT","width":300,"height":300},{"file_id":"ab67616d00004851f93107fb12a1c9b4629a4c0f","size":"SMALL","width":64,"height":64},{"file_id":"ab67616d0000b273f93107fb12a1c9b4629a4c0f","size":"LARGE","width":640,"height":640}]}}"#,
    "038c6e46b2094e1585cbc200fe4e5fee": #"{"gid":"038c6e46b2094e1585cbc200fe4e5fee","name":"A Very Special Christmas","artist":[{"gid":"19334eaffa3f4f2282e251e36611e26f","name":"Verschiedene Interpreten"}],"type":"COMPILATION","date":{"year":1987,"month":10,"day":20},"disc":[{"number":1,"track":[{"gid":"54ec9ab7080640e6ac0c33898842a28a"},{"gid":"af212dc70e034195825b4fd19965e6c5"},{"gid":"7360764e797a4bcbbd37b97cb255d055"},{"gid":"db120d3b8c3c4edfa0978fe294bf623e"},{"gid":"1cf572e676fa4bba91e448b9350226bc"},{"gid":"1ba99ab67def4aaebac782b1d9580aea"},{"gid":"89243852aa404e1d918c3c19ff0a5a4e"},{"gid":"cfd7f3b47e154019b5b516a29a2aa77f"},{"gid":"d9c01be46928404190a69c18dd74f4f9"},{"gid":"654c9a825bb94172b31e73cd53208755"},{"gid":"6e632d1359d149f5a3b418484bf0323e"},{"gid":"7abd013a36b8432aa64da55b0e77a02d"},{"gid":"d6b62ac01ba64b179315802623c10e9a"},{"gid":"8199b1506bec47168892da7f8ce105c5"},{"gid":"4439cf8458c44cf7b7a5e883813867bf"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e02147deb4de023d171b2a0868d","size":"DEFAULT","width":300,"height":300},{"file_id":"ab67616d00004851147deb4de023d171b2a0868d","size":"SMALL","width":64,"height":64},{"file_id":"ab67616d0000b273147deb4de023d171b2a0868d","size":"LARGE","width":640,"height":640}]}}"#,
]

/// `metadata/4/artist/<gid>` for the two artists above, measured 2026-12-22 and trimmed.
private let artistMetadata = [
    "00602e90f95d46d7b0489df1104b3690": #"{"gid":"00602e90f95d46d7b0489df1104b3690","name":"Josephine Oniyama","portrait_group":{"image":[{"file_id":"ab67616100005174c94280c317a339d0b45d87c2","size":"DEFAULT","width":320,"height":320},{"file_id":"ab6761610000f178c94280c317a339d0b45d87c2","size":"SMALL","width":160,"height":160},{"file_id":"ab6761610000e5ebc94280c317a339d0b45d87c2","size":"LARGE","width":640,"height":640}]}}"#,
    "01d23bd38d64477087b1288c24aa1ee1": #"{"gid":"01d23bd38d64477087b1288c24aa1ee1","name":"Beastie Boys","portrait_group":{"image":[{"file_id":"eb9a69f247e84b9e9ce8b03f1ab5cca399b49cbc","size":"DEFAULT","width":200,"height":154},{"file_id":"b6fafee2c4c169dadf039c2066ab77beb4c82b3e","size":"SMALL","width":64,"height":49},{"file_id":"060ef251f0e12353057c36fe94724b688b963dac","size":"LARGE","width":640,"height":494},{"file_id":"705bcd56dc5dbf9ebc578a3ba8094e6d622862c2","size":"XLARGE","width":1000,"height":771}]}}"#,
]

/// A spclient answering the collection with `page` once and an empty page after it, as the
/// last page of a set reads, and metadata from `metadata`. Records every path asked for.
private func librarySpclient(page: String, metadata: [String: String], paths: Recorder<String>) -> SpclientAPI {
    spclientAPI { request in
        let path = request.url?.path ?? ""
        // A metadata read is preceded by its CORS preflight, which is not counted.
        if request.httpMethod != "OPTIONS" {
            paths.record(path)
        }
        if path.hasSuffix("collection/v2/paging") {
            let first = paths.values.count { $0.hasSuffix("collection/v2/paging") } == 1
            return (first ? Data(hex: page) ?? Data() : Data(), httpResponse(200))
        }
        guard let gid = path.split(separator: "/").last, let json = metadata[String(gid)] else {
            return (Data(), httpResponse(404))
        }
        return (Data(json.utf8), httpResponse(200))
    }
}

struct CollectionPageTests {
    @Test func `a page lists each item with the second it was saved, and the next token`() throws {
        let page = try LibraryCollection.page(in: #require(Data(hex: albumPageHex)))

        #expect(page.items == [
            LibraryCollection.Item(uri: "spotify:album:05EUFesm2wcq95fTcyLFBm", addedAt: 1_538_493_454),
            LibraryCollection.Item(uri: "spotify:album:06H9y3oBVGgYQ0McDsCYX4", addedAt: 1_796_583_705),
        ])
        #expect(page.next == "PZnuJs9K0VInvHaLfmClfJ3Tb4o832ca00ozG9UpXg4=")
    }

    @Test func `the last page names no next token`() {
        #expect(LibraryCollection.page(in: Data()).next == nil)
    }
}

@MainActor
struct LibraryAlbumsTests {
    @Test func `saved albums are listed newest first, from their metadata`() async throws {
        let store = AppStore()
        let paths = Recorder<String>()
        let defaults = try #require(UserDefaults(suiteName: "LibraryAlbumsTests.recent"))
        defaults.removePersistentDomain(forName: "LibraryAlbumsTests.recent")
        let service = AlbumService(
            store: store,
            spclientAPI: librarySpclient(page: albumPageHex, metadata: albumMetadata, paths: paths),
            defaults: defaults,
        )

        try await service.loadUserAlbums()

        #expect(store.userAlbumIds == ["06H9y3oBVGgYQ0McDsCYX4", "05EUFesm2wcq95fTcyLFBm"])
        let album = try #require(store.albums["05EUFesm2wcq95fTcyLFBm"])
        #expect(album.name == "Let It Reign")
        #expect(album.artistName == "Carl Barât")
        #expect(album.releaseDate == "2015-02-16")
        #expect(album.albumType == "album")
        #expect(album.trackCount == 10)
        #expect(album.images.variants.map(\.size) == [640, 300, 64])
        #expect(!store.albumsPagination.hasMore)
    }

    @Test func `a sort by artist orders the whole list, and is remembered`() async throws {
        let store = AppStore()
        let paths = Recorder<String>()
        let defaults = try #require(UserDefaults(suiteName: "LibraryAlbumsTests.artist"))
        defaults.removePersistentDomain(forName: "LibraryAlbumsTests.artist")
        let service = AlbumService(
            store: store,
            spclientAPI: librarySpclient(page: albumPageHex, metadata: albumMetadata, paths: paths),
            defaults: defaults,
        )

        try await service.setSort(.artist)

        #expect(store.userAlbumIds == ["05EUFesm2wcq95fTcyLFBm", "06H9y3oBVGgYQ0McDsCYX4"])
        // Read once for the sort, and not again for the page.
        #expect(paths.values.count { $0.contains("metadata/4/album") } == 2)
        #expect(AlbumService(store: AppStore(), defaults: defaults).sort == .artist)
    }
}

@MainActor
struct LibraryArtistsTests {
    @Test func `followed artists are listed newest first, from their metadata`() async throws {
        let store = AppStore()
        let service = ArtistService(
            store: store,
            spclientAPI: librarySpclient(page: artistPageHex, metadata: artistMetadata, paths: Recorder()),
        )

        try await service.loadUserArtists()

        #expect(store.userArtistIds == ["00HXdZ3u5T2JTtdGER4xVe", "03r4iKL2g2442PT9n2UKsx"])
        let artist = try #require(store.artists["00HXdZ3u5T2JTtdGER4xVe"])
        #expect(artist.name == "Josephine Oniyama")
        #expect(artist.images.variants.map(\.size) == [640, 320, 160])
    }
}

/// A list's later pages are cut from the order read with the first, so edits made meanwhile
/// must survive them.
@MainActor
struct SavedListTests {
    private let order = (0 ..< 60).map { "id\($0)" }

    private func page(_ list: SavedList, at offset: Int) async throws -> [String] {
        try await list.page(
            at: offset,
            readOrder: { order },
            isStored: { _ in true },
            fetch: { _ in [String: Int]() },
            store: { _ in },
        ).ids
    }

    @Test func `an entry removed before its page arrives is not brought back`() async throws {
        let list = SavedList()
        _ = try await page(list, at: 0)

        list.remove("id55")

        #expect(try await !page(list, at: 50).contains("id55"))
    }

    @Test func `an entry saved again is shown again`() async throws {
        let list = SavedList()
        _ = try await page(list, at: 0)
        list.remove("id55")

        list.add("id55")

        #expect(try await page(list, at: 50).contains("id55"))
    }

    @Test func `a later page does not list a saved album twice`() {
        let store = AppStore()
        store.setUserAlbumIds(["a", "b"])
        store.addAlbumToUserLibrary("c")

        store.appendUserAlbumIds(["c", "d"])

        #expect(store.userAlbumIds == ["c", "a", "b", "d"])
    }
}
