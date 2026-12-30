//
//  PlaylistChanges.swift
//  Spotifly
//
//  Creating playlists, renaming them, editing their rows, and adding or removing them from the
//  library.
//

import Foundation

/// One operation inside a change, in the shape the playlist service takes it.
///
/// **A playlist's own existence is not pathfinder's business.** The web client's bundle ships no
/// `createPlaylist` and no `renamePlaylist` operation — harvested on 2026-08-14, which lists
/// every `(name, kind, hash)` triple it constructs — so there is no GraphQL mutation to call.
/// Playlists and the list of them belong to the playlist service at
/// `spclient.wg.spotify.com/playlist/v2`, the service upstream librespot reads them from.
///
/// **These are protobuf messages sent as JSON.** The schema is `playlist4_external`, which
/// librespot vendors in `protocol/proto/playlist4_external.proto`, and the service speaks
/// proto3's JSON mapping in both directions — so plain `Codable` covers it and no protobuf
/// runtime is involved. Worth measuring rather than assuming: the app carries a hand-rolled
/// `Protobuf.swift` for connect-state and the client-token handshake, and reaching for it here
/// would have been the obvious wrong move.
///
/// Only the kinds this app sends are modelled, and the unused payloads encode as absent. The
/// factories exist so no call site can name a `kind` without the payload that goes with it.
nonisolated struct PlaylistOp: Encodable, Sendable {
    /// `ListAttributes` — the fields of a playlist that can be edited.
    struct Attributes: Encodable, Sendable {
        var name: String?
        var description: String?
        /// The cover's image id, as `register-image` answers it: the `bytes` field in proto3's
        /// JSON, base64.
        var picture: String?
    }

    /// `ListAttributesPartialState`, which is a partial by design: the fields it names are the
    /// fields that move. A nil is omitted by the encoder and the existing value stands, so an
    /// empty string is how a description is cleared and not the same thing as leaving it alone.
    /// A field with no value is named in `noValue`, by its `ListAttributeKind`: the web player
    /// removes a cover so, `LIST_PICTURE` (2026-10-02).
    struct PartialState: Encodable, Sendable {
        var values: Attributes
        var noValue: [String]?
    }

    struct AttributeUpdate: Encodable, Sendable {
        var newAttributes: PartialState
    }

    /// `ItemAttributes`, of which only the added-at time is ever set here.
    struct ItemAttributes: Encodable, Sendable {
        /// **A string, not a number.** The field is an `int64`, and proto3's JSON mapping
        /// renders 64-bit integers as strings so they survive languages whose numbers do not go
        /// that far. The web client sends `"1786645835061"`, quotes included.
        var timestamp: String
    }

    /// `Item`, which names a playlist by uri.
    struct Item: Encodable, Sendable {
        var uri: String
        var attributes: ItemAttributes?
    }

    /// `Add`. `addFirst` puts a new or newly followed playlist at the top of the library, which
    /// is where the web client puts it; `addLast` puts tracks at the end of a playlist, where
    /// adding to a playlist has always put them.
    struct ItemAddition: Encodable, Sendable {
        var items: [Item]
        var addFirst: Bool?
        var addLast: Bool?
    }

    /// `Rem`, in two forms. With `itemsAsKey` the removal names *what* to drop rather than
    /// *where* it sits, which is right for the library: a playlist is in it once. Without it the
    /// message means "remove `length` items from `fromIndex`", and `items` names the songs found
    /// there, which the service checks: a row that holds another song is refused with 400, so a
    /// playlist that changed underneath fails rather than losing the wrong row. That is the form
    /// for a playlist's rows, where one song can sit twice and `itemsAsKey` would drop every
    /// copy (measured 2026-12-21).
    struct ItemRemoval: Encodable, Sendable {
        var fromIndex: Int?
        var length: Int?
        var items: [Item]
        var itemsAsKey: Bool?
    }

    /// `Mov`: `length` rows from `fromIndex` go before the row that sits at `toIndex` *before*
    /// the move, or to the end when `toIndex` is the length (measured 2026-12-21: moving row 0
    /// of three to `toIndex` 2 put it second, not last).
    struct ItemMove: Encodable, Sendable {
        var fromIndex: Int
        var length: Int
        var toIndex: Int
    }

    var kind: String
    var updateListAttributes: AttributeUpdate?
    var add: ItemAddition?
    var rem: ItemRemoval?
    var mov: ItemMove?

    private init(
        kind: String,
        updateListAttributes: AttributeUpdate? = nil,
        add: ItemAddition? = nil,
        rem: ItemRemoval? = nil,
        mov: ItemMove? = nil,
    ) {
        self.kind = kind
        self.updateListAttributes = updateListAttributes
        self.add = add
        self.rem = rem
        self.mov = mov
    }

    static func attributes(name: String?, description: String?) -> PlaylistOp {
        attributes(PartialState(values: Attributes(name: name, description: description)))
    }

    /// Sets the cover to an image `register-image` named.
    static func picture(_ picture: String) -> PlaylistOp {
        attributes(PartialState(values: Attributes(picture: picture)))
    }

    /// Takes the cover away, so the playlist shows Spotify's own again.
    static let removePicture = attributes(PartialState(values: Attributes(), noValue: ["LIST_PICTURE"]))

    private static func attributes(_ state: PartialState) -> PlaylistOp {
        PlaylistOp(kind: "UPDATE_LIST_ATTRIBUTES", updateListAttributes: AttributeUpdate(newAttributes: state))
    }

    /// Puts `uris` at the top of a list: a playlist into the library. `addedAt` is injectable so
    /// a test can pin the encoded body; nothing else passes it.
    static func add(uris: [String], addedAt: Date = Date()) -> PlaylistOp {
        PlaylistOp(kind: "ADD", add: ItemAddition(items: items(uris, addedAt: addedAt), addFirst: true))
    }

    /// Puts `uris` at the end of a list: tracks into a playlist.
    static func append(uris: [String], addedAt: Date = Date()) -> PlaylistOp {
        PlaylistOp(kind: "ADD", add: ItemAddition(items: items(uris, addedAt: addedAt), addLast: true))
    }

    private static func items(_ uris: [String], addedAt: Date) -> [Item] {
        // Rounded rather than truncated: a whole number of milliseconds is not exactly
        // representable as a Double, so truncation lands a millisecond early about half the time.
        let timestamp = String(Int64((addedAt.timeIntervalSince1970 * 1000).rounded()))
        return uris.map { Item(uri: $0, attributes: ItemAttributes(timestamp: timestamp)) }
    }

    /// Drops `uris` wherever they sit: a playlist from the library.
    static func remove(uris: [String]) -> PlaylistOp {
        PlaylistOp(kind: "REM", rem: ItemRemoval(items: uris.map { Item(uri: $0) }, itemsAsKey: true))
    }

    /// Drops the one row at `index`, which must hold `uri`.
    static func removeRow(at index: Int, uri: String) -> PlaylistOp {
        PlaylistOp(kind: "REM", rem: ItemRemoval(fromIndex: index, length: 1, items: [Item(uri: uri)]))
    }

    /// Moves the row at `index` before the row now at `toIndex`, or to the end.
    static func moveRow(at index: Int, to toIndex: Int) -> PlaylistOp {
        PlaylistOp(kind: "MOV", mov: ItemMove(fromIndex: index, length: 1, toIndex: toIndex))
    }
}

/// `ListChanges`: the body every write to an *existing* list takes, whether that list is a
/// playlist or the rootlist holding them all.
///
/// One envelope, two endpoints — `playlist/v2/playlist/{id}/changes` for a playlist's own
/// attributes and `playlist/v2/user/{username}/rootlist/changes` for library membership. Both
/// measured from the web client on 2026-08-14.
nonisolated struct PlaylistListChanges: Encodable, Sendable {
    struct Source: Encodable, Sendable {
        var client: String
    }

    struct Info: Encodable, Sendable {
        var source: Source
    }

    struct Delta: Encodable, Sendable {
        var ops: [PlaylistOp]
        var info: Info
    }

    /// The revision the change was made against. A move or a removal by position needs it, or
    /// the service answers 400; an add or an attribute change goes without. It sits beside
    /// `deltas`, not in a delta, where it is ignored (measured 2026-12-21).
    var baseRevision: String?
    var deltas: [Delta]

    /// What the change reports itself as having come from.
    ///
    /// `SourceInfo.Client` also defines `CLIENT`, which is arguably what a desktop app is. The
    /// measured value is kept anyway: this whole surface is reached by looking like the client
    /// Spotify serves, and every other header the app sends — `Origin: xpui.app.spotify.com`
    /// above all — already says web player. A value nobody has watched work is not an
    /// improvement on one that has.
    static let client = "WEBPLAYER"

    init(_ ops: [PlaylistOp], baseRevision: String? = nil) {
        self.baseRevision = baseRevision
        deltas = [Delta(ops: ops, info: Info(source: Source(client: Self.client)))]
    }
}

/// The body `POST playlist/v2/playlist` takes: a bare `OpList`.
///
/// **Creating does not use the envelope above**, which is the detail to get right. A new
/// playlist has no revision to base a delta on and no source to record, so the request is ops
/// and nothing else.
nonisolated struct PlaylistCreation: Encodable, Sendable {
    var ops: [PlaylistOp]

    init(name: String, description: String? = nil) {
        ops = [.attributes(name: name, description: description)]
    }
}

/// What creating a playlist answers with: `CreateListReply`.
///
/// The uri is the only part anything reads — it is how the caller learns the id Spotify
/// assigned, and there is no other way to find out. `revision` belongs to the change protocol
/// this app does not otherwise participate in.
nonisolated struct PlaylistCreationReply: Decodable, Sendable {
    let uri: String
}

/// A playlist's revision and rows as the playlist service lists them, which a move or a removal
/// works from: both name rows by position, and both are made against a revision.
///
/// Read with `decorate=revision`, which lists every row with its uri and id: 1007 rows came back
/// whole in one answer of 155 KB (measured 2026-12-21).
nonisolated struct PlaylistRows: Decodable, Sendable {
    struct Row: Decodable, Sendable {
        struct Attributes: Decodable, Sendable {
            let itemId: String?
            /// When the row was added, in milliseconds since 1970, as a string.
            let timestamp: String?
        }

        let uri: String
        let attributes: Attributes?

        /// The row's id as the app holds it: pathfinder's `uid`, which is the same eight bytes as
        /// the service's `itemId`, in hex where the service writes base64. `ulTt4r2FrpM=` is
        /// `ba54ede2bd85ae93` (measured 2026-12-21).
        var uid: String? {
            attributes?.itemId.flatMap { Data(base64Encoded: $0) }?.hexString
        }

        var addedAt: Date? {
            attributes?.timestamp.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        }
    }

    struct Contents: Decodable, Sendable {
        let items: [Row]?
        let truncated: Bool?
    }

    let revision: String
    /// How many rows the playlist holds, where the read asked for it.
    let length: Int?
    let contents: Contents

    var rows: [Row] {
        contents.items ?? []
    }

    /// The most rows a playlist can hold, and so the most a read asks for.
    static let maximum = 10000

    /// The indices of the rows named by `uids`, in the same order. Each must still be in the
    /// playlist; a row that is gone means the playlist changed since the app read it.
    func indices(ofUids uids: [String]) throws -> [Int] {
        var byUid: [String: Int] = [:]
        for (index, row) in rows.enumerated() {
            if let uid = row.uid, byUid[uid] == nil {
                byUid[uid] = index
            }
        }
        return try uids.map { uid in
            guard let index = byUid[uid] else { throw SpclientError.playlistChanged }
            return index
        }
    }
}

/// A playlist read whole, in one pass over the answer: the rootlist's details for one playlist,
/// with its rows beside them.
nonisolated struct PlaylistRead: Decodable, Sendable {
    let details: RootlistPage.Details
    let rows: PlaylistRows

    init(from decoder: any Decoder) throws {
        details = try RootlistPage.Details(from: decoder)
        rows = try PlaylistRows(from: decoder)
    }
}
