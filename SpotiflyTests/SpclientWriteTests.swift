//
//  SpclientWriteTests.swift
//  SpotiflyTests
//
//  Editing a playlist's rows and the library through spclient, against answers measured on
//  2026-12-21.
//

import Foundation
@testable import Spotifly
import Testing

/// A playlist's rows as the playlist service answered for the test playlist, which held one
/// song twice: A, B, C, A.
private let measuredRows = """
{"revision":"AAAAAwo/tMeFJcQgxwHBs+LLrv9sk8Wp","length":4,"contents":{"pos":0,"truncated":false,"items":[
  {"uri":"spotify:track:4uLU6hMCjMI75M1A2tKUQC","attributes":{"timestamp":"1797885919467","itemId":"ulTt4r2FrpM="}},
  {"uri":"spotify:track:3n3Ppam7vgaVa1iaRUc9Lp","attributes":{"timestamp":"1797885919467","itemId":"fxACZeGJcAY="}},
  {"uri":"spotify:track:0VjIjW4GlUZAMYd2vXMi3b","attributes":{"timestamp":"1797885919467","itemId":"AYh0WXSRWkg="}},
  {"uri":"spotify:track:4uLU6hMCjMI75M1A2tKUQC","attributes":{"timestamp":"1797885919467","itemId":"lkZKDKkjsTk="}}]}}
"""

/// A spclient that answers reads with `rows` and accepts every change, recording each request.
private func playlistService(_ recorded: Recorder<URLRequest>, rows: String = measuredRows) -> SpclientAPI {
    spclientAPI { request in
        recorded.record(request)
        return (Data((request.httpMethod == "GET" ? rows : "{}").utf8), httpResponse(200))
    }
}

/// The body of the one change sent, as JSON.
private func change(_ recorded: Recorder<URLRequest>) throws -> [String: Any] {
    let posts = recorded.values.filter { $0.httpMethod == "POST" }
    try #require(posts.count == 1)
    let body = try #require(posts[0].httpBody)
    return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
}

private func ops(_ change: [String: Any]) throws -> [[String: Any]] {
    let deltas = try #require(change["deltas"] as? [[String: Any]])
    return try #require(deltas.first?["ops"] as? [[String: Any]])
}

struct PlaylistRowTests {
    /// pathfinder's `uid` and the service's `itemId` are the same eight bytes, measured on the
    /// same row of the same playlist.
    @Test func `a row's uid is its itemId in hex`() throws {
        let rows = try JSONDecoder().decode(PlaylistRows.self, from: Data(measuredRows.utf8))

        #expect(rows.rows.map(\.uid) == ["ba54ede2bd85ae93", "7f100265e1897006", "0188745974915a48", "96464a0ca923b139"])
        #expect(rows.index(ofUid: "96464a0ca923b139") == 3)
    }

    /// The second copy of A is removed and the first stays, highest index first, against the
    /// revision read, which sits beside the deltas: inside one it is ignored and the service
    /// answers 400.
    @Test func `a removal names each row by index and song, against the revision`() async throws {
        let recorded = Recorder<URLRequest>()

        try await playlistService(recorded).removeFromPlaylist(id: "p", uids: ["ba54ede2bd85ae93", "96464a0ca923b139"])

        let change = try change(recorded)
        #expect(change["baseRevision"] as? String == "AAAAAwo/tMeFJcQgxwHBs+LLrv9sk8Wp")
        let removals = try ops(change).map { op in
            let rem = op["rem"] as? [String: Any]
            let items = rem?["items"] as? [[String: Any]]
            return "\(op["kind"] ?? "") \(rem?["fromIndex"] ?? "") \(rem?["length"] ?? "") \(items?.first?["uri"] ?? "") \(rem?["itemsAsKey"] ?? "unset")"
        }
        #expect(removals == [
            "REM 3 1 spotify:track:4uLU6hMCjMI75M1A2tKUQC unset",
            "REM 0 1 spotify:track:4uLU6hMCjMI75M1A2tKUQC unset",
        ])
    }

    /// A move goes before the row now at `toIndex`, and to the end as the length.
    @Test func `a move names the rows by index, the end as the length`() async throws {
        let before = Recorder<URLRequest>()
        try await playlistService(before).moveInPlaylist(id: "p", uid: "96464a0ca923b139", beforeUid: "7f100265e1897006")
        let toEnd = Recorder<URLRequest>()
        try await playlistService(toEnd).moveInPlaylist(id: "p", uid: "ba54ede2bd85ae93", beforeUid: nil)

        for (recorded, from, to) in [(before, 3, 1), (toEnd, 0, 4)] {
            let change = try change(recorded)
            #expect(change["baseRevision"] as? String == "AAAAAwo/tMeFJcQgxwHBs+LLrv9sk8Wp")
            let move = try #require(ops(change).first?["mov"] as? [String: Any])
            #expect(move["fromIndex"] as? Int == from)
            #expect(move["length"] as? Int == 1)
            #expect(move["toIndex"] as? Int == to)
        }
    }

    /// A row that is gone is not guessed at: nothing is sent.
    @Test func `a row that is no longer there sends no change`() async {
        let recorded = Recorder<URLRequest>()

        await #expect(throws: SpclientError.self) {
            try await playlistService(recorded).removeFromPlaylist(id: "p", uids: ["ffffffffffffffff"])
        }
        #expect(recorded.values.allSatisfy { $0.httpMethod == "GET" })
    }

    /// Adding puts the tracks at the end and needs no revision.
    @Test func `an add appends without a revision`() async throws {
        let recorded = Recorder<URLRequest>()

        try await playlistService(recorded).appendToPlaylist(id: "p", uris: ["spotify:track:t1"])

        let change = try change(recorded)
        #expect(change["baseRevision"] == nil)
        let add = try #require(ops(change).first?["add"] as? [String: Any])
        #expect(add["addLast"] as? Bool == true)
        #expect(add["addFirst"] == nil)
        #expect(recorded.values.count == 1)
    }

    /// The library keeps a playlist once, so its removal still names it as the key.
    @Test func `a playlist leaves the library by key`() throws {
        let encoded = try JSONEncoder().encode(PlaylistListChanges(.remove(uris: ["spotify:playlist:p"])))
        let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let rem = try #require(ops(json).first?["rem"] as? [String: Any])

        #expect(rem["itemsAsKey"] as? Bool == true)
        #expect(rem["fromIndex"] == nil)
        #expect(json["baseRevision"] == nil)
    }
}

struct LibraryCollectionTests {
    @Test func `a check names the set and each uri`() {
        let request = LibraryCollection.containsRequest(username: "ralph", set: "collection", uris: ["spotify:track:t1"])

        #expect(request.hexString == "0a0572616c7068120a636f6c6c656374696f6e1a120a1073706f746966793a747261636b3a7431")
    }

    @Test func `a save carries the second it was added, a removal is_removed`() {
        let save = LibraryCollection.writeRequest(
            username: "ralph", set: "collection", uris: ["spotify:track:t1"], removed: false,
            at: Date(timeIntervalSince1970: 1_797_885_919),
        )
        let removal = LibraryCollection.writeRequest(
            username: "ralph", set: "artist", uris: ["spotify:artist:a1"], removed: true, at: Date(),
        )

        #expect(save.hexString == "0a0572616c7068120a636f6c6c656374696f6e1a180a1073706f746966793a747261636b3a743110df9fa6d906")
        #expect(removal.hexString == "0a0572616c706812066172746973741a150a1173706f746966793a6172746973743a61311801")
    }

    /// The answers as the service sent them: packed, for two uris and for one.
    @Test func `the answer is one bool per uri, packed or not`() throws {
        #expect(try LibraryCollection.found(in: #require(Data(hex: "0a020001"))) == [false, true])
        #expect(try LibraryCollection.found(in: #require(Data(hex: "0a0101"))) == [true])
        #expect(try LibraryCollection.found(in: #require(Data(hex: "08000801"))) == [false, true])
    }

    @Test func `artists are kept apart from tracks and albums`() {
        #expect(LibraryCollection.set(of: "spotify:artist:a") == "artist")
        #expect(LibraryCollection.set(of: "spotify:album:a") == "collection")
        #expect(LibraryCollection.set(of: "spotify:track:a") == "collection")
    }

    /// One request per set, each answer matched to its own uris and keyed by id.
    @Test func `a check of several kinds asks each set and keys the answers by id`() async throws {
        let recorded = Recorder<URLRequest>()
        let api = spclientAPI { request in
            recorded.record(request)
            let set = ProtobufReader.firstString(field: 2, in: request.httpBody ?? Data())
            return (Data(hex: set == "artist" ? "0a0101" : "0a020100")!, httpResponse(200))
        }

        let found = try await api.libraryContains(uris: ["spotify:track:t1", "spotify:artist:a1", "spotify:album:b1"])

        #expect(found == ["t1": true, "a1": true, "b1": false])
        #expect(recorded.values.count == 2)
        #expect(recorded.values.allSatisfy { $0.value(forHTTPHeaderField: "Content-Type") == LibraryCollection.format })
    }

    /// The collection is addressed by the account, so nothing is sent before it is known.
    @Test func `nothing is sent before the account is known`() async {
        let recorded = Recorder<URLRequest>()
        let api = spclientAPI(username: nil) { request in
            recorded.record(request)
            return (Data(), httpResponse(200))
        }

        await #expect(throws: SpclientError.self) {
            try await api.saveToLibrary(uris: ["spotify:track:t1"])
        }
        #expect(recorded.values.isEmpty)
    }
}
