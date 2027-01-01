//
//  ShortcutsActionTests.swift
//  SpotiflyTests
//
//  The actions in the Shortcuts app, as far as they go without an account.
//

import Foundation
@testable import Spotifly
import Testing

@MainActor
struct ShortcutsActionTests {
    private func text(_ error: any Error, name: String = "") -> String {
        String(localized: IntentFailure(error, name: name).localizedStringResource)
    }

    @Test func `play or pause does the other of what happens`() {
        #expect(PlaybackAction.playPause.command(isPlaying: true) == .pause)
        #expect(PlaybackAction.playPause.command(isPlaying: false) == .resume)
        #expect(PlaybackAction.play.command(isPlaying: true) == .resume)
    }

    @Test func `a match keeps its album and gets a link`() {
        let item = MusicItem(ToolAnswer.Match(
            type: "track", uri: "spotify:track:2kRFrWaLWiKq48YYVdGcm8",
            name: "Everything In Its Right Place", artist: "Radiohead", album: "Kid A",
        ))
        #expect(item.name == "Everything In Its Right Place")
        #expect(item.artist == "Radiohead")
        #expect(item.album == "Kid A")
        #expect(item.link?.absoluteString == "https://open.spotify.com/track/2kRFrWaLWiKq48YYVdGcm8")
    }

    /// The command-line tool's own words are English, so each failure it names needs one here.
    @Test func `a failure names what was looked for`() {
        #expect(text(ToolAnswer.Failure(code: "no_match", message: ""), name: "Kid Z").contains("Kid Z"))
        #expect(text(ToolAnswer.Failure(code: "no_such_device", message: ""), name: "Attic").contains("Attic"))
        #expect(text(ToolAnswer.Failure.notSignedIn) != ToolAnswer.Failure.notSignedIn.message)
    }

    /// Spotify's own words can have anything in them.
    @Test func `another error keeps its words`() {
        let error = ToolAnswer.Failure(code: "failed", message: "100 % of %@ failed")
        #expect(text(error) == "100 % of %@ failed")
    }
}
