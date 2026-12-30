//
//  TrackOrderTests.swift
//  SpotiflyTests
//
//  The order a track table's headers sort by.
//

import Foundation
@testable import Spotifly
import Testing

@MainActor
struct TrackOrderTests {
    private func row(_ number: Int, title: String = "", album: String? = nil, addedAt: Date? = nil, durationMs: Int = 0) -> TrackTableRow {
        let track = Track(
            id: "t\(number)", name: title, uri: "spotify:track:t\(number)", durationMs: durationMs, trackNumber: nil,
            albumId: nil, artistId: nil, artistName: "", albumName: album, images: .empty,
        )
        return TrackTableRow(id: "\(number)", number: number, track: track, addedAt: addedAt)
    }

    private func numbers(_ rows: [TrackTableRow], by column: TrackOrder.Column, _ order: SortOrder = .forward) -> [Int] {
        var trackOrder = TrackOrder(column)
        trackOrder.order = order
        return rows.sorted(using: [trackOrder]).map(\.number)
    }

    /// What the table sorted by before it had a comparator of its own, and what a `TableColumn`
    /// with a key path uses: the Finder's order, both ways.
    @Test func `names sort as the standard comparator sorts them`() {
        let names = [
            "", "a", "A", "ä", "Song 2", "Song 10", "song 10", "Straße", "Strasse", "é", "e\u{301}", "日本", "Ω", "(Intro)",
            "'Til", "“Heroes”", "Heroes", "1999", "99 Luftballons", "007", "7", "…Baby", "Björk", "Bjork", "Привет", "🎵 Song", "A-B", "AB", "10.000",
        ]
        let rows = names.enumerated().map { row($0.offset, title: $0.element, album: $0.element) }

        for order in [SortOrder.forward, .reverse] {
            let expected = rows.sorted(using: [KeyPathComparator(\.track.name, order: order)]).map(\.number)
            #expect(numbers(rows, by: .title, order) == expected)
            #expect(numbers(rows, by: .album, order) == expected)
        }
    }

    @Test func `numbers, durations and dates sort by value, and a missing date comes first`() {
        let rows = [
            row(1, addedAt: Date(timeIntervalSince1970: 200), durationMs: 30),
            row(2, addedAt: nil, durationMs: 10),
            row(3, addedAt: Date(timeIntervalSince1970: 100), durationMs: 20),
        ]

        #expect(numbers(rows.reversed(), by: .number) == [1, 2, 3])
        #expect(numbers(rows, by: .number, .reverse) == [3, 2, 1])
        #expect(numbers(rows, by: .duration) == [2, 3, 1])
        #expect(numbers(rows, by: .duration, .reverse) == [1, 3, 2])
        #expect(numbers(rows, by: .added) == [2, 3, 1])
        #expect(numbers(rows, by: .added, .reverse) == [1, 3, 2])
    }

    /// Clicking a second header keeps the first as the tiebreaker, and equal rows keep the
    /// list's order either way.
    @Test func `equal rows go by the next order, then by the list's`() {
        let rows = [row(1, title: "b", album: "x"), row(2, title: "a", album: "x"), row(3, title: "a", album: "w")]

        #expect(rows.sorted(using: [TrackOrder(.album), TrackOrder(.title)]).map(\.number) == [3, 2, 1])
        #expect(numbers(rows, by: .title) == [2, 3, 1])
        #expect(numbers(rows, by: .title, .reverse) == [1, 2, 3])
    }
}
