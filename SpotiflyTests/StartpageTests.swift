//
//  StartpageTests.swift
//  SpotiflyTests
//
//  The start page's "Zuletzt gehört", read from spclient, and what a second refresh does.
//

import Foundation
@testable import Spotifly
import Testing

/// Real answers taken on 2026-12-22, trimmed: three of the account's recently played contexts
/// (an album, a Spotify playlist and a station), the album's metadata (two of its fifteen
/// tracks), the playlist's details and its owner's profile.
private let recentJSON = #"{"playContexts":[{"uri":"spotify:album:6PRPYATK5VvjZ2p911y6U0","lastPlayedTime":1797853357126,"lastPlayedTrackUri":"spotify:track:6bpmBNPfQ2KFAW0ik6F9Vq"},{"uri":"spotify:playlist:37i9dQZF1DX3h1vasAdBTc","lastPlayedTime":1797702522905,"lastPlayedTrackUri":"spotify:track:3nAp4IvdMPPWEH9uuXFFV5"},{"uri":"spotify:station:track:7FcObTmCbQYyC8qzlTL2SE","lastPlayedTime":1796587053452,"lastPlayedTrackUri":"spotify:track:2Cw42ZrKMP54gJ2wx5IeXH"}]}"#
private let albumJSON = #"{"gid":"e0a0f4bca59049a583f94f19ef89da48","name":"Le Fabuleux destin d'Amélie Poulain (Bande originale du film)","type":"ALBUM","date":{"year":2001,"month":4,"day":23},"artist":[{"gid":"003da4723a97462c9162fb5d5c193536","name":"Yann Tiersen"}],"disc":[{"number":1,"track":[{"gid":"4f5ead602ce54af28bf6de0098735bc4"},{"gid":"ffd1835a636d4015abf2d73e2d5b6528"}]}],"cover_group":{"image":[{"file_id":"ab67616d00001e021b7844a8c73c4d48f0bca1de","size":"DEFAULT","width":300,"height":300}]}}"#
private let playlistJSON = #"{"revision":"AAAAAPk/ax6m49rFSxEaLL5heTgB8gQ+","length":100,"attributes":{"name":"Weihnachtshits","description":"All I Want For Christmas sind diese Weihnachtshits.","format":"editorial","pictureSize":[{"targetName":"default","url":"https://i.scdn.co/image/ab67706f000000022a8a8d19e1b9bb76400e1f39"},{"targetName":"small","url":"https://i.scdn.co/image/ab67706f000000012a8a8d19e1b9bb76400e1f39"},{"targetName":"large","url":"https://i.scdn.co/image/ab67706f000000032a8a8d19e1b9bb76400e1f39"},{"targetName":"xlarge","url":"https://i.scdn.co/image/ab67706f000000032a8a8d19e1b9bb76400e1f39"}]},"contents":{"pos":0,"truncated":true},"ownerUsername":"spotify"}"#
private let spotifyProfileJSON = #"{"uri":"spotify:user:spotify","name":"Spotify","image_url":"https://i.scdn.co/image/ab6775700000ee8555c25988a6ac314394d3fbf5"}"#

/// A spclient answering those, each after `gate` opens when one is given.
private func homeSpclient(gate: AsyncGate? = nil, recent: String = recentJSON) -> SpclientAPI {
    spclientAPI { request in
        guard request.httpMethod != "OPTIONS" else { return (Data(), httpResponse(200)) }
        await gate?.wait()
        let path = request.url?.path ?? ""
        let body = switch true {
        case path.hasSuffix("/recently-played"): recent
        case path.hasSuffix("e0a0f4bca59049a583f94f19ef89da48"): albumJSON
        case path.hasSuffix("/playlist/37i9dQZF1DX3h1vasAdBTc"): playlistJSON
        case path.hasSuffix("/profile/spotify"): spotifyProfileJSON
        default: ""
        }
        return body.isEmpty ? (Data(), httpResponse(404)) : (Data(body.utf8), httpResponse(200))
    }
}

@MainActor
struct StartpageTests {
    @Test func `what was played last becomes one row of albums and playlists, in order`() async throws {
        let store = AppStore()
        let service = HomeService(store: store, spclientAPI: homeSpclient())

        await service.loadHome()

        let recent = try #require(store.recentlyPlayedSection)
        // The station has no page here and is left out.
        #expect(recent.items == [.album("6PRPYATK5VvjZ2p911y6U0"), .playlist("37i9dQZF1DX3h1vasAdBTc")])
        #expect(store.albums["6PRPYATK5VvjZ2p911y6U0"]?.artistName == "Yann Tiersen")
        let playlist = try #require(store.playlists["37i9dQZF1DX3h1vasAdBTc"])
        #expect(playlist.name == "Weihnachtshits")
        #expect(playlist.ownerName == "Spotify")
        #expect(!playlist.images.isEmpty)
    }

    /// Liked Songs plays as a playlist (`LikedSongs`), and a context can come back twice: neither
    /// is a second card. The answer is the real one with two of its own entries repeated.
    @Test func `liked songs and a repeated context are not cards`() async throws {
        let store = AppStore()
        let repeated = recentJSON.replacingOccurrences(
            of: #"{"playContexts":["#,
            with: #"{"playContexts":[{"uri":"spotify:playlist:37i9dQZF1F5p3rmiWPIYgZ"},{"uri":"spotify:album:6PRPYATK5VvjZ2p911y6U0"},"#,
        )
        let service = HomeService(store: store, spclientAPI: homeSpclient(recent: repeated))

        await service.loadHome()

        let recent = try #require(store.recentlyPlayedSection)
        #expect(recent.items == [.album("6PRPYATK5VvjZ2p911y6U0"), .playlist("37i9dQZF1DX3h1vasAdBTc")])
    }

    @Test func `a loaded page is not fetched again unless refreshed`() async {
        let store = AppStore()
        let service = HomeService(store: store, spclientAPI: homeSpclient())

        await service.loadHome()
        let loaded = store.homeSections

        await service.loadHome()

        #expect(store.hasLoadedHome)
        #expect(store.homeSections == loaded)
        #expect(!store.homeIsLoading)
    }

    /// **The loser's cleanup must not run the winner's.** Cancelling a task unblocks its
    /// `await`; it does not stop it where it stands, so the cancelled load reaches its own
    /// teardown *after* the replacement has registered itself. Clearing `loadTask` and
    /// `homeIsLoading` unconditionally there stops the spinner while a load is still running,
    /// and makes the next caller start a third request instead of joining the second. Both
    /// loads are held at a gate so the second supersedes the first while the first is in flight.
    /// Time-limited, so a hang fails rather than stalls every main-actor suite behind it.
    @Test(.timeLimit(.minutes(1)))
    func `a superseded refresh does not clear the one that replaced it`() async {
        let store = AppStore()
        let gate = AsyncGate()
        let service = HomeService(store: store, spclientAPI: homeSpclient(gate: gate))

        let first = Task { await service.refresh() }
        await Task.yield()
        let second = Task { await service.refresh() }
        await Task.yield()

        await gate.open()
        _ = await (first.value, second.value)

        #expect(!store.homeIsLoading)
        #expect(store.hasLoadedHome)
        #expect(!store.homeSections.isEmpty)
    }

    /// A failure has to reach the screen, since the page has nothing else to say for itself.
    @Test func `a rejected page is reported rather than left blank and silent`() async {
        let store = AppStore()
        let service = HomeService(store: store, spclientAPI: homeSpclient(recent: ""))

        await service.loadHome()

        #expect(store.homeErrorMessage != nil)
        #expect(!store.hasLoadedHome)
        #expect(!store.homeIsLoading)
    }
}
