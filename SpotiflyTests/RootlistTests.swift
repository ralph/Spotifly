//
//  RootlistTests.swift
//  SpotiflyTests
//
//  The library's playlists as the playlist service lists them, against rows of its answer of
//  2026-12-21: an editorial playlist with sized covers, the account's own playlist without
//  one, a playlist gone from the account, and a folder around a playlist.
//

import Foundation
@testable import Spotifly
import Testing

private let measuredPage = Data("""
{"revision":"AAABZgF3GFpEtJd7WlV7tQ2GEIGx4tVY","length":53,"attributes":{},"contents":{"pos":0,"truncated":true,
"items":[
  {"uri":"spotify:playlist:37i9dQZF1DX72KVaLsYqgE","attributes":{"timestamp":"1796994914346"}},
  {"uri":"spotify:playlist:1iDC1RXVC4nq9xNAIddInd","attributes":{"timestamp":"1538492512291","public":false}},
  {"uri":"spotify:playlist:3RArsjpCd94iQociVp7CcH","attributes":{"timestamp":"1739471799000","public":false}},
  {"uri":"spotify:start-group:658091a03ca4bdee:%F0%9F%91%A7%F0%9F%8E%A0","attributes":{"timestamp":"1539008619000"}},
  {"uri":"spotify:playlist:3ztSXGzSLF6WrByazfYZRA","attributes":{"timestamp":"1539008619000","public":false}},
  {"uri":"spotify:end-group:658091a03ca4bdee","attributes":{"timestamp":"1539008619000"}}],
"metaItems":[
  {"revision":"AAAAAAY7noTy2KOYsthfMQMk1WyRVSRW","attributes":{"name":"Ruhige Weihnachten",
    "description":"Weihnachten ohne Stress? Man kann es ja mal versuchen \\ud83e\\udd1e","format":"editorial",
    "pictureSize":[
      {"targetName":"default","url":"https://i.scdn.co/image/ab67706f000000026df6b201e253b368b4d08486"},
      {"targetName":"small","url":"https://i.scdn.co/image/ab67706f000000016df6b201e253b368b4d08486"},
      {"targetName":"large","url":"https://i.scdn.co/image/ab67706f000000036df6b201e253b368b4d08486"},
      {"targetName":"xlarge","url":"https://i.scdn.co/image/ab67706f000000036df6b201e253b368b4d08486"}]},
    "length":90,"ownerUsername":"spotify"},
  {"revision":"AAAAB4CEpv18XQf9nrh1+qBwCUAyHAww","attributes":{"name":"Rosa iPod","collaborative":false},
    "length":409,"ownerUsername":"qixixbr0ox6sik6jc6bkv6y6y"},
  {},
  {},
  {"attributes":{"name":"Helene"},"length":9,"ownerUsername":"qixixbr0ox6sik6jc6bkv6y6y"},
  {}]}}
""".utf8)

@MainActor
struct RootlistTests {
    private func page() throws -> RootlistPage {
        try JSONDecoder().decode(RootlistPage.self, from: measuredPage)
    }

    /// Folder markers and a playlist the account no longer has are rows, so the next page is
    /// counted past them, but only the playlists are shown, the one inside the folder too.
    @Test func `the page counts every row and lists the playlists in it`() throws {
        let page = try page()

        #expect(page.received == 6)
        #expect(page.length == 53)
        #expect(page.playlists.map(\.id) == ["37i9dQZF1DX72KVaLsYqgE", "1iDC1RXVC4nq9xNAIddInd", "3ztSXGzSLF6WrByazfYZRA"])
    }

    @Test func `a row becomes a playlist with its owner's name, or the owner id`() throws {
        let rows = try page().playlists
        let editorial = Playlist(rootlist: rows[0].details, id: rows[0].id, ownerName: "Spotify")
        let own = Playlist(rootlist: rows[1].details, id: rows[1].id, ownerName: nil)

        #expect(editorial.name == "Ruhige Weihnachten")
        #expect(editorial.ownerId == "spotify")
        #expect(editorial.ownerName == "Spotify")
        #expect(editorial.trackCount == 90)
        #expect(own.ownerName == "qixixbr0ox6sik6jc6bkv6y6y")
        #expect(own.uri == "spotify:playlist:1iDC1RXVC4nq9xNAIddInd")
    }

    /// The service names sizes rather than measuring them; `xlarge` is the `large` file again.
    @Test func `named cover sizes become sized variants, largest first`() throws {
        let editorial = try page().playlists[0].details
        let images = ImageSet(rootlistPictures: editorial.attributes?.pictureSize)

        #expect(images.variants.map(\.size) == [640, 300, 60])
        #expect(images.variants.first.map(\.url.absoluteString) == "https://i.scdn.co/image/ab67706f000000036df6b201e253b368b4d08486")
    }

    /// A mosaic made earlier stands in for a missing cover, never for a cover of the playlist's
    /// own.
    @Test func `a mosaic is used only where the playlist has no cover`() throws {
        let rows = try page().playlists
        let mosaic = ImageSet(variants: [ImageVariant(url: URL(string: "https://mosaic.scdn.co/300/x")!, size: 300)])
        let editorial = Playlist(rootlist: rows[0].details, id: rows[0].id, ownerName: nil, mosaic: mosaic)
        let own = Playlist(rootlist: rows[1].details, id: rows[1].id, ownerName: nil, mosaic: mosaic)

        #expect(editorial.images.variants.map(\.size) == [640, 300, 60])
        #expect(own.images == mosaic)
    }

    /// A playlist without a cover of its own has none in the list; the mosaic comes later.
    @Test func `a playlist without a cover has no art`() throws {
        let own = try page().playlists[1].details

        let images = ImageSet(rootlistPictures: own.attributes?.pictureSize)

        #expect(images.variants.isEmpty)
    }
}

/// The rootlist read, against a stubbed service.
struct RootlistReadTests {
    /// Rows without their details would be skipped for good, so the page is refused.
    @Test func `a page whose rows lack their details is refused`() async {
        let api = spclientAPI { _ in
            (Data(#"{"length":2,"contents":{"items":[{"uri":"spotify:playlist:a"},{"uri":"spotify:playlist:b"}],"metaItems":[{}]}}"#.utf8), httpResponse(200))
        }

        await #expect(throws: SpclientError.self) {
            try await api.rootlistPage(offset: 0, limit: 50)
        }
    }
}
