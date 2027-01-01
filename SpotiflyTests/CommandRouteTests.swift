//
//  CommandRouteTests.swift
//  SpotiflyTests
//
//  What a playback command sends once its device is known, and how a refusal comes back.
//

import Foundation
@testable import Spotifly
import Testing

struct CommandRouteTests {
    private static let active = CommandRoute(from: "me", to: "phone", isActive: true)
    private static let idle = CommandRoute(from: "me", to: "soloist", isActive: false)

    private static func command(in request: URLRequest) -> [String: Any]? {
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return body?["command"] as? [String: Any]
    }

    /// A spclient that records each request as its path's last parts and its body's endpoint, and
    /// answers the endpoints in `refused` with a 403 and that detail.
    private func spclient(refusing refused: [String: String] = [:], recording sent: Recorder<String>) -> SpclientAPI {
        spclientAPI { request in
            guard request.httpMethod != "OPTIONS" else { return (Data(), httpResponse(200)) }
            let path = request.url?.path ?? ""
            let endpoint = Self.command(in: request)?["endpoint"] as? String
            sent.record(endpoint ?? path)
            if let endpoint, let detail = refused[endpoint] {
                return (Data(detail.utf8), httpResponse(403))
            }
            return (Data("{}".utf8), httpResponse(200))
        }
    }

    @Test func `play resumes the active device`() async throws {
        let sent = Recorder<String>()
        try await Self.active.send(.resume, with: spclient(recording: sent))
        #expect(sent.values == ["resume"])
    }

    /// Soloist has nothing loaded while it is not the active device, so Play hands it the last
    /// playback.
    @Test func `with nobody active, play hands Soloist the last playback`() async throws {
        let sent = Recorder<String>()
        try await Self.idle.send(.resume, with: spclient(recording: sent))
        #expect(sent.values == ["/connect-state/v1/connect/transfer/from/me/to/soloist"])
    }

    /// Handed over as it is, a playback paused last stays paused.
    @Test func `with nobody active, play starts a paused playback`() async throws {
        let sent = Recorder<Data>()
        try await Self.idle.send(.resume, with: spclientAPI { request in
            sent.record(request.httpBody ?? Data())
            return (Data("{}".utf8), httpResponse(200))
        })
        try expectMatch(sent.values.last, #"{"transfer_options":{"restore_paused":"resume"}}"#)
    }

    /// Sent alone, they acted on what Soloist itself had played last, not on the playback shown.
    @Test(arguments: [(ConnectCommand.shuffle(true), "set_shuffling_context"), (.next, "skip_next"), (.seek(toMs: 5), "seek_to")])
    func `with nobody active, a command takes the last playback over first`(command: ConnectCommand, endpoint: String) async throws {
        let sent = Recorder<String>()
        try await Self.idle.send(command, with: spclient(recording: sent))
        #expect(sent.values == ["/connect-state/v1/connect/transfer/from/me/to/soloist", endpoint])
    }

    /// Spotify still has a song as playing in which Spotifly was quit.
    @Test(arguments: [(nil, nil), (true, "resume"), (false, "pause")] as [(Bool?, String?)])
    func `a transfer says whether to play`(playing: Bool?, restored: String?) async throws {
        let bodies = Recorder<String>()
        let api = spclientAPI { request in
            if request.httpMethod == "POST" {
                bodies.record(request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "")
            }
            return (Data(), httpResponse(200))
        }
        try await api.transferPlayback(from: "me", to: "soloist", playing: playing)
        #expect(bodies.values == [restored.map { #"{"transfer_options":{"restore_paused":"\#($0)"}}"# } ?? ""])
    }

    @Test func `with nobody active, a play brings its own playback`() async throws {
        let sent = Recorder<String>()
        try await Self.idle.send(.play(uri: "spotify:album:x"), with: spclient(recording: sent))
        #expect(sent.values == ["play"])
    }

    @Test func `previous on the first track goes to its start`() async throws {
        let sent = Recorder<String>()
        let api = spclient(refusing: ["skip_prev": "skip_to_prev_restricted no_prev_track"], recording: sent)
        try await Self.active.send(.previous, with: api)
        #expect(sent.values == ["skip_prev", "seek_to"])
    }

    @Test func `another refusal reaches the caller`() async {
        let sent = Recorder<String>()
        let api = spclient(refusing: ["skip_next": "restricted"], recording: sent)
        let error = await #expect(throws: SpclientError.self) {
            try await Self.active.send(.next, with: api)
        }
        #expect(error?.isDeclined == true)
        #expect(sent.values == ["skip_next"])
    }

    /// connect-state queues one track per command.
    @Test func `an album is queued as its tracks, in order`() async throws {
        let queued = Recorder<String>()
        let api = spclientAPI { request in
            if let track = Self.command(in: request)?["track"] as? [String: Any], let uri = track["uri"] as? String {
                queued.record(uri)
            }
            let album = #"{"pages":[{"tracks":[{"uri":"spotify:track:a"},{"uri":"spotify:track:b"}]}]}"#
            return (Data(album.utf8), httpResponse(200))
        }
        try await Self.active.queue("spotify:album:x", with: api)
        #expect(queued.values == ["spotify:track:a", "spotify:track:b"])
        queued.record("-")
        try await Self.idle.queue("spotify:album:x", with: api)
        #expect(queued.values.suffix(3) == ["-", "spotify:track:a", "spotify:track:b"])
    }
}
