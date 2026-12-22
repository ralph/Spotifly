//
//  QueueTests.swift
//  SpotiflyTests
//
//  The player's queue as the app's rows, the metadata asked for them, which row is drawn as
//  playing, and which refused commands are declines.
//

import Foundation
@testable import Spotifly
import Testing

@MainActor
private func item(_ id: String, provider: String = "context") -> QueueItem {
    QueueItem(uri: "spotify:track:\(id)", deviceUri: "spotify:track:\(id)", provider: provider)
}

/// The queue's rows, worked out from what the player last published.
@MainActor
struct QueueEntriesTests {
    /// Before the first snapshot, and after a logout clears it.
    @Test func `no snapshot is an empty queue`() {
        let queue = Queue(nil)

        #expect(queue.currentTrack == nil)
        #expect(queue.length == 0)
        #expect(queue.trackIds.isEmpty)
    }

    @Test func `history comes with the rest, in play order`() {
        let queue = Queue(QueueState(
            contextUri: "",
            currentTrack: item("playing"),
            nextTracks: [item("pending"), item("later")],
            previousTracks: [item("earlier"), item("played")],
        ))

        #expect(queue.previousTracks.map(\.trackId) == ["earlier", "played"])
        #expect(queue.currentTrack?.trackId == "playing")
        #expect(queue.nextTracks.map(\.trackId) == ["pending", "later"])
        #expect(queue.length == 5)
        #expect(queue.trackIds == ["earlier", "played", "playing", "pending", "later"])
    }

    /// Nothing is playing but the cluster still knows what is queued.
    @Test func `pending tracks alone are a queue`() {
        let queue = Queue(QueueState(contextUri: "", currentTrack: nil, nextTracks: [item("pending")], previousTracks: []))

        #expect(queue.currentTrack == nil)
        #expect(queue.nextTracks.map(\.trackId) == ["pending"])
        #expect(queue.length == 1)
    }

    /// Another device's rows keep the cluster's uid, which a skip to one of them names.
    @Test func `a row keeps its uid`() {
        var next = item("next")
        next.uid = "c3e1a9d6"
        let queue = Queue(QueueState(contextUri: "", currentTrack: item("playing"), nextTracks: [next], previousTracks: []))

        #expect(queue.nextTracks.map(\.uid) == ["c3e1a9d6"])
        #expect(queue.currentTrack?.uid == nil)
    }

    /// The store is asked with the saved id, and the device with the uri it listed.
    @Test func `a click on a substituted row names the device's uri`() {
        let next = QueueItem(uri: "spotify:track:saved", deviceUri: "spotify:track:substitute", provider: "context")
        let queue = Queue(QueueState(contextUri: "", currentTrack: item("playing"), nextTracks: [next, item("plain")], previousTracks: []))
        let rows = queue.nextRows(in: ["saved": track(id: "saved"), "plain": track(id: "plain")])

        #expect(rows.map(\.track.id) == ["saved", "plain"])
        let uris = rows.map { if case let .next(_, uri, _) = $0.row { uri } else { "" } }
        #expect(uris == ["spotify:track:substitute", "spotify:track:plain"])
    }

    /// The cluster can name things this app has no row for, and a queue is not a reason to
    /// invent one.
    @Test func `items that are not tracks are dropped`() {
        let episode = QueueItem(uri: "spotify:episode:e1", deviceUri: "spotify:episode:e1", provider: "context")
        let queue = Queue(QueueState(
            contextUri: "",
            currentTrack: item("playing"),
            nextTracks: [episode, item("pending")],
            previousTracks: [],
        ))

        #expect(queue.nextTracks.map(\.trackId) == ["pending"])
    }

    /// The queue view tells a track queued by hand from one the context supplied.
    @Test func `the provider survives the conversion`() {
        let queue = Queue(QueueState(contextUri: "", currentTrack: nil, nextTracks: [item("queued", provider: "queue")], previousTracks: []))

        #expect(queue.nextTracks.first?.provider == .queue)
    }

    /// A bare list of tracks has an empty context uri, and names no context.
    @Test func `a queue names its context, and a bare list none`() {
        let album = QueueState(contextUri: "spotify:album:alive", currentTrack: item("a1"), nextTracks: [], previousTracks: [])
        let bareList = QueueState(contextUri: "", currentTrack: item("t1"), nextTracks: [], previousTracks: [])

        #expect(album.context == "spotify:album:alive")
        #expect(bareList.context == nil)
    }

    /// The rows are written with the snapshot the model holds, so they change with it, and a
    /// logout, which clears the snapshot's queue, leaves none.
    @Test func `the model's rows follow its snapshots`() {
        let model = PlayerModel()
        var snapshot = PlayerSnapshot()
        snapshot.queue = QueueState(contextUri: "", currentTrack: item("playing"), nextTracks: [], previousTracks: [])
        model.apply(snapshot)

        #expect(model.queueEntries.currentTrack?.trackId == "playing")

        snapshot.queue = nil
        model.apply(snapshot)

        #expect(model.queueEntries.length == 0)
    }
}

/// The metadata the queue's rows need, which the store is asked to hold.
@MainActor
struct QueueHydrationTests {
    /// A fetch that failed is not retried by the queue's observation when the queue comes back
    /// unchanged, as after a reconnect; `hydrate()` is what asks again.
    @Test func `hydrate asks again for what a failed fetch left missing`() async throws {
        let store = AppStore()
        let player = PlayerModel()
        var snapshot = PlayerSnapshot()
        snapshot.queue = QueueState(
            contextUri: "",
            currentTrack: item("playing"),
            nextTracks: [],
            previousTracks: [],
        )
        player.apply(snapshot)
        let attempts = MainActorCounter()
        let trackService = TrackService(
            store: store,
            metadataFetcher: { trackIds in
                attempts.count += 1
                if attempts.count == 1 {
                    throw URLError(.notConnectedToInternet)
                }
                return Dictionary(uniqueKeysWithValues: trackIds.map { ($0, track(id: $0)) })
            },
        )
        let queueService = QueueService(store: store, trackService: trackService, player: player)

        queueService.activate()
        try await waitUntil { attempts.count == 1 }
        await settle()
        #expect(store.tracks["playing"] == nil)

        queueService.hydrate()
        try await waitUntil { store.tracks["playing"] != nil }
        #expect(attempts.count == 2)
    }
}

extension QueueHydrationTests {
    /// With the window closed too: the service is the session's, and Control Center shows the
    /// queue's tracks.
    @Test func `the network's return asks again for what a failed fetch left missing`() async throws {
        let store = AppStore()
        let player = PlayerModel()
        var snapshot = PlayerSnapshot()
        snapshot.queue = QueueState(contextUri: "", currentTrack: item("playing"), nextTracks: [], previousTracks: [])
        player.apply(snapshot)
        let attempts = MainActorCounter()
        let trackService = TrackService(
            store: store,
            metadataFetcher: { trackIds in
                attempts.count += 1
                if attempts.count == 1 {
                    throw URLError(.notConnectedToInternet)
                }
                return Dictionary(uniqueKeysWithValues: trackIds.map { ($0, track(id: $0)) })
            },
        )
        let network = NetworkMonitor(satisfied: false)
        let queueService = QueueService(store: store, trackService: trackService, player: player, network: network)

        queueService.activate()
        try await waitUntil { attempts.count == 1 }
        await settle()
        #expect(store.tracks["playing"] == nil)

        network.update(satisfied: true)
        try await waitUntil { store.tracks["playing"] != nil }
        #expect(attempts.count == 2)
    }
}

/// Which row of a list is drawn as playing.
///
/// A list can legitimately hold the same recording twice, as a playlist a track was added to
/// twice. Deciding by uri lights up all of them, which is what drew two rows of an 11-track
/// queue green while only one of them advanced.
@MainActor
struct CurrentRowIdentityTests {
    private let rows = ["street", "away", "street"].enumerated().map { index, id in
        TrackTableRow(id: "row\(index)", number: index + 1, track: track(id: id))
    }

    /// The queue knows a current *position*, so position is what it uses.
    @Test func `only the current row is current`() {
        let flags = rows.map { $0.isPlaying(currentRowId: "row0", playingUri: "spotify:track:street") }

        #expect(flags == [true, false, false])
    }

    @Test func `a later row is current when playback has advanced`() {
        let flags = rows.map { $0.isPlaying(currentRowId: "row2", playingUri: "spotify:track:street") }

        #expect(flags == [false, false, true])
    }

    /// Lists with no current position — an album page, a playlist — have nothing better than
    /// the uri to go on.
    @Test func `without a current row the uri decides`() {
        let flags = rows.map { $0.isPlaying(currentRowId: nil, playingUri: "spotify:track:street") }

        #expect(flags == [true, false, true])
    }
}

/// Telling Spotify declining from something being wrong.
///
/// Thirteen of twenty-eight commands in one measured session failed, and every one was a
/// control the user had pressed deliberately against a device or a state that would not take
/// it. Reporting those as errors makes a working app look broken.
struct DeclinedCommandTests {
    @Test func `a restricted skip is a decline, not a failure`() {
        let error = SpclientError.requestFailed(
            403,
            #"{"error_code":"9","error_description":"skip_to_prev_restricted","reasons":["no_prev_track"]}"#,
        )

        #expect(error.isDeclined)
        #expect(error.isNoPreviousTrack)
    }

    /// An iPhone will not take a remote volume change — iOS policy, not a Spotify one.
    @Test func `an unsupported command is a decline, not a failure`() {
        let error = SpclientError.requestFailed(400, #"{"error_type":"DEVICE_DOES_NOT_SUPPORT_COMMAND"}"#)

        #expect(error.isDeclined)
        #expect(!error.isNoPreviousTrack)
    }

    @Test func `a genuine failure is still a failure`() {
        let missing = SpclientError.requestFailed(404, #"{"error_type":"DEVICE_NOT_FOUND"}"#)
        let broken = SpclientError.requestFailed(500, "")

        #expect(!missing.isDeclined)
        #expect(!broken.isDeclined)
    }

    @Test func `the body is carried into the message so a log says why`() {
        let error = SpclientError.requestFailed(400, #"{"error_type":"DEVICE_DOES_NOT_SUPPORT_COMMAND"}"#)

        #expect(error.localizedDescription.contains("400"))
        #expect(error.localizedDescription.contains("DEVICE_DOES_NOT_SUPPORT_COMMAND"))
    }
}
