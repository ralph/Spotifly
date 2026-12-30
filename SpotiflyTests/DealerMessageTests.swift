//
//  DealerMessageTests.swift
//  SpotiflyTests
//

import Foundation
@testable import Spotifly
import Testing

/// The wire shape of a dealer websocket message.
///
/// Taken from librespot's `WebsocketMessage` / `WebsocketRequest`
/// (`core/src/dealer/protocol.rs`), which is the deserializer these messages
/// are actually written for. The distinction that matters: a **message**
/// carries `payloads`, an array whose elements are bare base64 strings, while
/// a **request** carries a single `payload` *object* with a `compressed` key,
/// and names its topic in `message_ident`. Modelling the first like the second
/// means every cluster push is dropped.
struct DealerMessageTests {
    private func decode(_ json: String) throws -> DealerMessage {
        try JSONDecoder().decode(DealerMessage.self, from: Data(json.utf8))
    }

    @Test func `a cluster push carries its payload as a bare base64 string`() throws {
        let payload = Data("cluster-protobuf-bytes".utf8)
        let json = """
        {
          "type": "message",
          "uri": "hm://connect-state/v1/cluster",
          "headers": {},
          "payloads": ["\(payload.base64EncodedString())"]
        }
        """

        let message = try decode(json)

        #expect(message.uri == "hm://connect-state/v1/cluster")
        #expect(DealerConnection.payloadData(from: message, headers: message.headers) == payload)
    }

    /// The gzip variant, which is how the large pushes actually arrive.
    ///
    /// The fixture is a real gzip stream rather than one this app produced —
    /// `printf 'cluster-protobuf-bytes' | gzip -n | base64` — so it exercises
    /// inflating what Spotify sends rather than round-tripping our own
    /// compressor and agreeing with ourselves.
    @Test func `a gzipped payload is inflated`() throws {
        let json = """
        {
          "type": "message",
          "uri": "hm://connect-state/v1/cluster",
          "headers": {"Transfer-Encoding": "gzip"},
          "payloads": ["H4sIAAAAAAAAA0vOKS0uSS3SLSjKL8lPKk3TTaosSS0GAJFcKGcWAAAA"]
        }
        """

        let message = try decode(json)

        #expect(
            DealerConnection.payloadData(from: message, headers: message.headers)
                == Data("cluster-protobuf-bytes".utf8),
        )
    }

    /// 400,000 bytes, more than the 256 KB the output was once cut off at. Fixture from
    /// `yes cluster | head -c 400000 | gzip -n -9 | base64`.
    @Test func `a large gzipped payload is inflated whole`() throws {
        let message = try decode(gzippedPush(Self.largeGzip))

        let payload = DealerConnection.payloadData(from: message, headers: message.headers)

        #expect(payload == Data(String(repeating: "cluster\n", count: 50000).utf8))
    }

    /// Half a payload would be read as a cluster with fewer tracks or devices.
    @Test func `a gzipped payload that ends early is refused`() throws {
        let gzip = try #require(Data(base64Encoded: Self.largeGzip))
        let message = try decode(gzippedPush(gzip.prefix(gzip.count / 2).base64EncodedString()))

        #expect(DealerConnection.payloadData(from: message, headers: message.headers) == nil)
    }

    private func gzippedPush(_ payload: String) -> String {
        """
        {
          "type": "message",
          "uri": "hm://connect-state/v1/cluster",
          "headers": {"Transfer-Encoding": "gzip"},
          "payloads": ["\(payload)"]
        }
        """
    }

    private static let largeGzip = """
    H4sIAAAAAAACA+3FoQ0AMAgAMM+bBIfaxv+7AteaZs99dSJt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt27Zt\
    27Zt27Zt27Zt27Zt27Zt2178A7Qx5iWAGgYA
    """

    /// librespot accepts a raw byte array here too, so neither form may throw.
    @Test func `a payload sent as a byte array is accepted`() throws {
        let json = """
        {
          "type": "message",
          "uri": "hm://connect-state/v1/cluster",
          "headers": {},
          "payloads": [[104, 105]]
        }
        """

        let message = try decode(json)

        #expect(DealerConnection.payloadData(from: message, headers: message.headers) == Data("hi".utf8))
    }

    /// A message with no payloads at all must still decode — plenty arrive that
    /// way, and dropping them took the routing for every other URI with it.
    @Test func `a message without payloads still decodes`() throws {
        let json = """
        {"type": "message", "uri": "hm://some/other/topic", "headers": {}}
        """

        let message = try decode(json)

        #expect(message.uri == "hm://some/other/topic")
        #expect(DealerConnection.payloadData(from: message, headers: message.headers) == nil)
    }

    /// Requests keep their own shape: one object, under `payload.compressed`, which is not
    /// read, and the key the reply names. Fixture from
    /// `printf '{"message_id":7}' | gzip -n | base64`.
    @Test func `a request is routed by its message_ident and keeps its key`() throws {
        let json = """
        {
          "type": "request",
          "key": "abc",
          "message_ident": "hm://connect-state/v1/player/command",
          "headers": {"Transfer-Encoding": "gzip"},
          "payload": {"compressed": "H4sIAAAAAAAAA6tWyk0tLk5MT43PTFGyMq8FAMw8JsAQAAAA"}
        }
        """

        let message = try decode(json)

        #expect(message.type == "request")
        #expect(message.key == "abc")
        // Routed by `message_ident`: requests have no `uri`.
        #expect(message.uri == "hm://connect-state/v1/player/command")
    }
}
