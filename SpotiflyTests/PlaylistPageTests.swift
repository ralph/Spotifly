//
//  PlaylistPageTests.swift
//  SpotiflyTests
//
//  The playlist page, read from spclient's playlist service and the metadata of its tracks.
//

import Foundation
@testable import Spotifly
import Testing

/// `playlist/v2/playlist/<id>?decorate=revision,attributes,length,owner` for the test playlist,
/// measured 2026-12-22 and trimmed to the fields read.
private let pageJSON = #"{"revision":"AAAADZoskRyzaOZD+2dQ1oqszq0+3YrH","length":3,"attributes":{"name":"Spotifly test (measurement)","description":"Created by a measurement, safe to delete"},"ownerUsername":"qixixbr0ox6sik6jc6bkv6y6y","contents":{"items":[{"uri":"spotify:track:3n3Ppam7vgaVa1iaRUc9Lp","attributes":{"addedBy":"qixixbr0ox6sik6jc6bkv6y6y","timestamp":"1797885919467","itemId":"fxACZeGJcAY="}},{"uri":"spotify:track:0VjIjW4GlUZAMYd2vXMi3b","attributes":{"addedBy":"qixixbr0ox6sik6jc6bkv6y6y","timestamp":"1797885919467","itemId":"AYh0WXSRWkg="}},{"uri":"spotify:track:4uLU6hMCjMI75M1A2tKUQC","attributes":{"addedBy":"qixixbr0ox6sik6jc6bkv6y6y","timestamp":"1797885919467","itemId":"ulTt4r2FrpM="}}]}}"#

/// `metadata/4/track/<gid>` for its three tracks, measured 2026-12-22 and trimmed.
private let trackJSON = [
    "6ecac90c03f74dcba9e21b408e14719f": #"{"gid":"6ecac90c03f74dcba9e21b408e14719f","name":"Mr. Brightside","number":2,"disc_number":1,"duration":222200,"album":{"gid":"9e4c9dd5f8d641e0aaff6b2a560b45af","name":"Hot Fuss","cover_group":{"image":[{"file_id":"ab67616d00001e029c284a6855f4945dc5a3cd73","size":"DEFAULT","width":300,"height":300}]}},"artist":[{"gid":"142571008feb40c881095ffe591b793a","name":"The Killers"}]}"#,
    "1e6028dab84d4a17a1b3fb28ad51df5d": #"{"gid":"1e6028dab84d4a17a1b3fb28ad51df5d","name":"Blinding Lights","number":9,"disc_number":1,"duration":200040,"album":{"gid":"95e1b4a3e0a142d1979ed214246ba7e9","name":"After Hours","cover_group":{"image":[{"file_id":"ab67616d00001e028863bc11d2aa12b54f5aeb36","size":"DEFAULT","width":300,"height":300}]}},"artist":[{"gid":"406af4e8976a43fe849bca0e227fc88b","name":"The Weeknd"}]}"#,
    "93bc414a606747b2b612491ef83d5a3e": #"{"gid":"93bc414a606747b2b612491ef83d5a3e","name":"Never Gonna Give You Up","number":1,"disc_number":1,"duration":213573,"album":{"gid":"df3156a41c9e4dffa89173acf19354fa","name":"Whenever You Need Somebody","cover_group":{"image":[{"file_id":"ab67616d00001e02255e131abc1410833be95673","size":"DEFAULT","width":300,"height":300}]}},"artist":[{"gid":"08c41b6999304e0595e03913a1566059","name":"Rick Astley"}]}"#,
]

/// A spclient with that playlist, its tracks, and its owner's name.
private func pageSpclient(paths: Recorder<String> = Recorder()) -> SpclientAPI {
    metadataSpclient(trackJSON, paths: paths) { path in
        if path.hasSuffix("playlist/v2/playlist/4XvgXXoI69CKVp06OyQPQ5") {
            return (Data(pageJSON.utf8), httpResponse(200))
        }
        if path.contains("user-profile-view") {
            return (Data(#"{"name":"llralphj"}"#.utf8), httpResponse(200))
        }
        return nil
    }
}

@MainActor
struct PlaylistPageTests {
    @Test func `the playlist page holds its rows, their tracks, and the owner's name`() async throws {
        let store = AppStore()
        let service = PlaylistService(store: store, spclientAPI: pageSpclient())

        try await service.ensurePlaylistLoaded(playlistId: "4XvgXXoI69CKVp06OyQPQ5")

        let playlist = try #require(store.playlists["4XvgXXoI69CKVp06OyQPQ5"])
        #expect(playlist.tracksLoaded)
        #expect(playlist.name == "Spotifly test (measurement)")
        #expect(playlist.ownerId == "qixixbr0ox6sik6jc6bkv6y6y")
        #expect(playlist.ownerName == "llralphj")
        // The uids are the service's itemIds in hex, which the writes name rows by.
        #expect(playlist.items.map(\.uid) == ["7f100265e1897006", "0188745974915a48", "ba54ede2bd85ae93"])
        #expect(playlist.trackIds == ["3n3Ppam7vgaVa1iaRUc9Lp", "0VjIjW4GlUZAMYd2vXMi3b", "4uLU6hMCjMI75M1A2tKUQC"])
        #expect(playlist.totalDurationMs == 222_200 + 200_040 + 213_573)
        #expect(store.tracks["3n3Ppam7vgaVa1iaRUc9Lp"]?.name == "Mr. Brightside")
    }

    @Test func `a track already in the store is not read again`() async throws {
        let store = AppStore()
        let paths = Recorder<String>()
        let service = PlaylistService(store: store, spclientAPI: pageSpclient(paths: paths))
        let stored = try #require(try await pageSpclient().trackEntities(ids: ["3n3Ppam7vgaVa1iaRUc9Lp"]).values.first)
        store.upsertTracks([stored])

        try await service.ensurePlaylistLoaded(playlistId: "4XvgXXoI69CKVp06OyQPQ5")

        #expect(paths.values.count { $0.contains("metadata/4/track/") } == 2)
        #expect(store.playlists["4XvgXXoI69CKVp06OyQPQ5"]?.items.count == 3)
    }
}
