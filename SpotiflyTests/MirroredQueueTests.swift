//
//  MirroredQueueTests.swift
//  SpotiflyTests
//
//  The queue another device reports, as the Queue section shows it.
//

import Foundation
@testable import Spotifly
import Testing

struct MirroredQueueTests {
    private func row(_ id: String, provider: String = "context", hidden: Bool = false) -> ProvidedTrack {
        var track = ProvidedTrack(uri: "spotify:track:\(id)", uid: "uid-\(id)", provider: provider)
        track.metadata = hidden ? ["hidden": "true"] : [:]
        return track
    }

    private let delimiter: ProvidedTrack = {
        var track = ProvidedTrack(uri: "spotify:delimiter")
        track.metadata = ["hidden": "true"]
        return track
    }()

    /// The shape the web player sent on 2026-09-30 for an album: its rows, a delimiter, then
    /// the album again as the next iteration, hidden unless repeat is on.
    private func album(repeating: Bool) -> PlayerState {
        var state = PlayerState()
        state.contextUri = "spotify:album:a"
        state.track = row("t1")
        state.options.repeatingContext = repeating
        state.nextTracks = [row("t2"), row("t3"), delimiter]
            + ["t1", "t2", "t3"].map { row($0, hidden: !repeating) }
            + [delimiter]
        return state
    }

    private func uris(_ ids: String...) -> [String] {
        ids.map { "spotify:track:\($0)" }
    }

    @Test func `with repeat off, the queue ends with the context's last track`() {
        let queue = LibrespotClient.mirroredQueue(of: album(repeating: false))

        #expect(queue.nextTracks.map(\.uri) == uris("t2", "t3"))
        #expect(queue.currentTrack?.uri == "spotify:track:t1")
        #expect(queue.currentTrack?.uid == "uid-t1")
        #expect(queue.context == "spotify:album:a")
    }

    /// One round, as the web player's queue panel lists it.
    @Test func `with repeat on, one round shows, up to the first delimiter`() {
        let queue = LibrespotClient.mirroredQueue(of: album(repeating: true))

        #expect(queue.nextTracks.map(\.uri) == uris("t2", "t3"))
    }

    /// librespot lists autoplay after a delimiter, which may not be hidden; unmeasured.
    @Test func `rows after a delimiter that are not the context stay`() {
        var state = album(repeating: false)
        state.nextTracks = [row("t2"), row("t3"), delimiter, row("a1", provider: "autoplay")]

        #expect(LibrespotClient.mirroredQueue(of: state).nextTracks.map(\.uri) == uris("t2", "t3", "a1"))
    }

    /// Whatever the options say: how a device encodes repeat-one is unmeasured.
    @Test func `the context again after a delimiter is left out, whatever the options say`() {
        var state = album(repeating: true)
        state.options.repeatingContext = false

        #expect(LibrespotClient.mirroredQueue(of: state).nextTracks.map(\.uri) == uris("t2", "t3"))
    }

    @Test func `a hidden row before the current track is left out too`() {
        var state = PlayerState()
        state.track = row("t2")
        state.prevTracks = [row("t1"), delimiter]

        #expect(LibrespotClient.mirroredQueue(of: state).previousTracks.map(\.uri) == uris("t1"))
    }

    /// A row as the cluster named it on 2026-12-22, playing "Food In The Belly" by its saved id,
    /// whose songs play in Germany through another edition's.
    private func row(playing uri: String, requested: String) -> ProvidedTrack {
        var track = ProvidedTrack(uri: uri)
        track.metadata = ["requested_uri": requested]
        return track
    }

    /// Soloist names the substitute for the current track only; the row after it has one id.
    @Test func `a substituted current track goes by the id its context names`() {
        var state = PlayerState()
        state.contextUri = "spotify:album:0Pp0Rf05GuUQfeksQnVV0G"
        state.track = row(playing: "spotify:track:7FcObTmCbQYyC8qzlTL2SE", requested: "spotify:track:459GknUJgpky3io0y482bi")
        state.nextTracks = [row(playing: "spotify:track:2hXgZdNNnIOOfXmWDzF05n", requested: "spotify:track:2hXgZdNNnIOOfXmWDzF05n")]
        let queue = LibrespotClient.mirroredQueue(of: state)

        #expect(queue.currentTrack?.uri == "spotify:track:459GknUJgpky3io0y482bi")
        #expect(queue.currentTrack?.deviceUri == "spotify:track:7FcObTmCbQYyC8qzlTL2SE")
        #expect(queue.nextTracks == [QueueItem(uri: "spotify:track:2hXgZdNNnIOOfXmWDzF05n", provider: "context")])
    }

    /// The web player names a substitute for every row, and a skip to one names it back.
    @Test func `a substituted row ahead keeps the uri its device listed`() {
        var state = PlayerState()
        state.track = row("t1")
        state.nextTracks = [row(playing: "spotify:track:56kvKKzQ0PL4EFmU2oo2D3", requested: "spotify:track:2hXgZdNNnIOOfXmWDzF05n")]
        let next = LibrespotClient.mirroredQueue(of: state).nextTracks.first

        #expect(next?.uri == "spotify:track:2hXgZdNNnIOOfXmWDzF05n")
        #expect(next?.deviceUri == "spotify:track:56kvKKzQ0PL4EFmU2oo2D3")
    }

    @Test(arguments: ["", "spotify:episode:e1"])
    func `a requested uri that names no track is not used`(requested: String) {
        let track = row(playing: "spotify:track:t1", requested: requested)

        #expect(track.requestedUri == "spotify:track:t1")
    }

    @Test func `the queue carries the name the cluster gives its context`() {
        var state = album(repeating: false)
        state.contextMetadata = ["context_description": "Not Bad for New Jersey"]

        #expect(LibrespotClient.mirroredQueue(of: state).contextName == "Not Bad for New Jersey")
    }

    @Test func `an empty context description names nothing`() {
        var state = album(repeating: false)
        state.contextMetadata = ["context_description": ""]

        #expect(LibrespotClient.mirroredQueue(of: state).contextName == nil)
    }
}
