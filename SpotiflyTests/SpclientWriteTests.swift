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

private func playlist(_ recorded: Recorder<URLRequest>) -> SpclientAPI {
    playlistRowsStub(rows: measuredRows, recording: recorded)
}

/// The body of the one change sent.
private func change(_ recorded: Recorder<URLRequest>) throws -> Data? {
    let posts = recorded.values.filter { $0.httpMethod == "POST" }
    try #require(posts.count == 1)
    return posts[0].httpBody
}

/// A change to the test playlist with these ops, against the revision it answered.
private func expected(_ ops: String) -> String {
    #"{"baseRevision":"AAAAAwo/tMeFJcQgxwHBs+LLrv9sk8Wp","deltas":[{"ops":[\#(ops)],"info":{"source":{"client":"WEBPLAYER"}}}]}"#
}

struct PlaylistRowTests {
    /// pathfinder's `uid` and the service's `itemId` are the same eight bytes, measured on the
    /// same row of the same playlist.
    @Test func `a row's uid is its itemId in hex`() throws {
        let rows = try JSONDecoder().decode(PlaylistRows.self, from: Data(measuredRows.utf8))

        #expect(rows.rows.map(\.uid) == ["ba54ede2bd85ae93", "7f100265e1897006", "0188745974915a48", "96464a0ca923b139"])
        #expect(try rows.indices(ofUids: ["96464a0ca923b139", "ba54ede2bd85ae93"]) == [3, 0])
    }

    @Test func `one answer gives a playlist's details and its rows`() async throws {
        let api = playlistRowsStub(rows: #"{"revision":"r","length":1,"attributes":{"name":"Mix"},"ownerUsername":"o","contents":{"items":[{"uri":"spotify:track:a"}]}}"#)

        let (details, rows) = try await api.playlist(id: "p")

        #expect(details.attributes?.name == "Mix")
        #expect(details.ownerUsername == "o")
        #expect(details.length == 1)
        #expect(rows.revision == "r")
        #expect(rows.rows.map(\.uri) == ["spotify:track:a"])
    }

    /// A list cut short would put the wrong song at an index; a read of the first rows is short
    /// on purpose.
    @Test func `a read of every row is refused when the answer is cut short`() async throws {
        let api = playlistRowsStub(rows: #"{"revision":"r","contents":{"truncated":true,"items":[{"uri":"spotify:track:a"}]}}"#)

        await #expect(throws: SpclientError.self) { try await api.playlist(id: "p") }
        await #expect(throws: SpclientError.self) { try await api.playlistRows(id: "p") }
        #expect(try await api.firstRows(id: "p", length: 1).rows.count == 1)
    }

    @Test func `an answer that is no playlist is malformed`() async {
        await #expect(throws: SpclientError.self) { try await playlistRowsStub(rows: "[]").playlist(id: "p") }
    }

    /// The second copy of A is removed and the first stays, highest index first, against the
    /// revision read, which sits beside the deltas: inside one it is ignored and the service
    /// answers 400.
    @Test func `a removal names each row by index and song, against the revision`() async throws {
        let recorded = Recorder<URLRequest>()

        try await playlist(recorded).removeFromPlaylist(id: "p", uids: ["ba54ede2bd85ae93", "96464a0ca923b139"])

        let row = #"{"kind":"REM","rem":{"fromIndex":%d,"length":1,"items":[{"uri":"spotify:track:4uLU6hMCjMI75M1A2tKUQC"}]}}"#
        try expectMatch(change(recorded), expected(String(format: row, 3) + "," + String(format: row, 0)))
    }

    /// A move goes before the row now at `toIndex`, and to the end as the length.
    @Test func `a move names the rows by index, the end as the length`() async throws {
        let before = Recorder<URLRequest>()
        try await playlist(before).moveInPlaylist(id: "p", uid: "96464a0ca923b139", beforeUid: "7f100265e1897006")
        let toEnd = Recorder<URLRequest>()
        try await playlist(toEnd).moveInPlaylist(id: "p", uid: "ba54ede2bd85ae93", beforeUid: nil)

        try expectMatch(change(before), expected(#"{"kind":"MOV","mov":{"fromIndex":3,"length":1,"toIndex":1}}"#))
        try expectMatch(change(toEnd), expected(#"{"kind":"MOV","mov":{"fromIndex":0,"length":1,"toIndex":4}}"#))
    }

    /// A uid named twice is one row, removed once: a second removal at the same index would
    /// take the row that moved up into it.
    @Test func `a row named twice is removed once`() async throws {
        let recorded = Recorder<URLRequest>()

        try await playlist(recorded).removeFromPlaylist(id: "p", uids: ["7f100265e1897006", "7f100265e1897006"])

        let row = #"{"kind":"REM","rem":{"fromIndex":1,"length":1,"items":[{"uri":"spotify:track:3n3Ppam7vgaVa1iaRUc9Lp"}]}}"#
        try expectMatch(change(recorded), expected(row))
    }

    /// A row that is gone is not guessed at: nothing is sent.
    @Test func `a row that is no longer there sends no change`() async {
        let recorded = Recorder<URLRequest>()

        await #expect(throws: SpclientError.self) {
            try await playlist(recorded).removeFromPlaylist(id: "p", uids: ["ffffffffffffffff"])
        }
        #expect(recorded.values.allSatisfy { $0.httpMethod == "GET" })
    }

    /// Adding puts the tracks at the end, needs no revision and reads nothing first.
    @Test func `an add appends without a revision`() async throws {
        let recorded = Recorder<URLRequest>()

        try await playlist(recorded).appendToPlaylist(id: "p", uris: ["spotify:track:t1"])

        let sent = try change(recorded)
        let body = try String(decoding: #require(sent), as: UTF8.self)
        #expect(body.contains(#""addLast":true"#))
        #expect(!body.contains("addFirst"))
        #expect(!body.contains("baseRevision"))
        #expect(recorded.values.count == 1)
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

    /// The collection is addressed by the account, so nothing is sent before it is known. A
    /// grant without a username leaves it empty, which is no better.
    @Test(arguments: [nil, ""])
    func `nothing is sent before the account is known`(username: String?) async {
        let recorded = Recorder<URLRequest>()
        let api = spclientAPI(username: username) { request in
            recorded.record(request)
            return (Data(), httpResponse(200))
        }

        await #expect(throws: SpclientError.self) {
            try await api.saveToLibrary(uris: ["spotify:track:t1"])
        }
        #expect(recorded.values.isEmpty)
    }
}
