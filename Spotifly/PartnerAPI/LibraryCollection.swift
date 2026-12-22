//
//  LibraryCollection.swift
//  Spotifly
//
//  The collection service: which tracks, albums and artists are in the library, and saving
//  and removing them.
//

import Foundation

/// The messages of `spclient.wg.spotify.com/collection/v2`, which speaks protobuf only.
///
/// The schema is `collection2v2.proto`, which librespot vendors. The library is kept in named
/// sets: saved tracks and saved albums together in `collection`, followed artists in `artist`.
/// One request names one set, so a call with uris of both kinds sends one request per set.
///
/// Measured on 2026-12-21 against a real account: `contains` answered false, then true after a
/// `write`, then false after a `write` with `is_removed`, for a track and an album in
/// `collection` and for an artist in `artist`. A write answers 200 with an empty body.
nonisolated enum LibraryCollection {
    /// What the body is in and what the answer is asked in.
    static let format = "application/vnd.collection-v2.spotify.proto"

    /// The set an entity is kept in.
    static func set(of uri: String) -> String {
        uri.hasPrefix("spotify:artist:") ? "artist" : "collection"
    }

    /// `ContainsRequest`: 1 username, 2 set, 3 the items, each by uri.
    static func containsRequest(username: String, set: String, uris: [String]) -> Data {
        ProtobufWriter.message { message in
            message.string(field: 1, username)
            message.string(field: 2, set)
            for uri in uris {
                message.message(field: 3) { $0.string(field: 1, uri) }
            }
        }
    }

    /// `WriteRequest`: 1 username, 2 set, 3 the items. An item carries the second it was added,
    /// or `is_removed` to take it out.
    static func writeRequest(username: String, set: String, uris: [String], removed: Bool, at date: Date) -> Data {
        ProtobufWriter.message { message in
            message.string(field: 1, username)
            message.string(field: 2, set)
            for uri in uris {
                message.message(field: 3) { item in
                    item.string(field: 1, uri)
                    if removed {
                        item.bool(field: 3, true)
                    } else {
                        item.varint(field: 2, Int64(date.timeIntervalSince1970))
                    }
                }
            }
        }
    }

    /// `ContainsResponse`: field 1, one bool per item asked for, in order. The service sends
    /// them packed (`0a 02 00 01` for false, true); unpacked is read too, as the wire format
    /// allows either.
    static func found(in response: Data) -> [Bool] {
        var found: [Bool] = []
        for field in ProtobufReader.fields(in: response) where field.number == 1 {
            if field.wireType == 2 {
                found += field.bytes.map { $0 != 0 }
            } else {
                found.append(field.bool)
            }
        }
        return found
    }

    /// One entry of a set, as `paging` lists it: the uri and the second it was saved.
    struct Item: Equatable, Sendable {
        let uri: String
        let addedAt: Int64
    }

    /// `PageRequest`: 1 username, 2 set, 3 the token of the page before, 4 the most items to
    /// return.
    static func pageRequest(username: String, set: String, token: String?, limit: Int) -> Data {
        ProtobufWriter.message { message in
            message.string(field: 1, username)
            message.string(field: 2, set)
            if let token {
                message.string(field: 3, token)
            }
            message.varint(field: 4, limit)
        }
    }

    /// `PageResponse`: 1 the items, each 1 uri and 2 the second it was added; 2 the token of
    /// the next page, absent on the last. The set comes sorted by uri, not by date (measured
    /// 2026-12-22: 373 items in `collection`, tracks and albums mixed, in one page of 5000).
    static func page(in response: Data) -> (items: [Item], next: String?) {
        let fields = ProtobufReader.fields(in: response)
        let items = fields.filter { $0.number == 1 }.compactMap { field -> Item? in
            let item = field.fields
            guard let uri = item.last(1)?.string, !uri.isEmpty else { return nil }
            return Item(uri: uri, addedAt: item.last(2)?.int64 ?? 0)
        }
        let next = fields.last(2)?.string
        return (items, next?.isEmpty == false ? next : nil)
    }
}
