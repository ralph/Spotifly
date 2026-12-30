//
//  SoloistTests.swift
//  SpotiflyTests
//
//  Spotify's Soloist as this Mac's player: its build, its socket, and where plays go
//

import Foundation
@testable import Spotifly
import Testing

struct SoloistBuildTests {
    /// What Soloist 1.3.10.37 printed for `--version` on 2026-11-07.
    @Test func `the version and build date are read from --version`() throws {
        let build = try #require(SoloistInstaller.parse(
            version: "soloist 1.3.10.37 build 1793685705 (20261103) (g19412df6ea) (macos/aarch64)\n",
        ))

        #expect(build.version == "1.3.10.37")
        #expect(build.built == Date(timeIntervalSince1970: 1_793_685_705))
    }

    @Test func `anything else is not a version`() {
        #expect(SoloistInstaller.parse(version: "") == nil)
        #expect(SoloistInstaller.parse(version: "soloist 1.3.10.37") == nil)
        #expect(SoloistInstaller.parse(version: "librespot 0.6.0 build 1793685705") == nil)
    }

    /// A build stops starting 90 days after it was built, and is renewed in its last 30.
    @Test func `a build is renewed in its last 30 days and unusable after 90`() {
        let built = Date(timeIntervalSince1970: 1_793_685_705)
        let build = SoloistBuild(version: SoloistBuild.minimumVersion, built: built)
        let day: TimeInterval = 86400

        #expect(build.isUsable(at: built.addingTimeInterval(59 * day)))
        #expect(!build.isDue(at: built.addingTimeInterval(59 * day)))
        #expect(build.isDue(at: built.addingTimeInterval(60 * day)))
        #expect(build.isUsable(at: built.addingTimeInterval(89 * day)))
        #expect(!build.isUsable(at: built.addingTimeInterval(90 * day)))
    }

    /// The versions Spotify has published, and two that only a comparison by number gets right.
    @Test func `a build older than the minimum version is unusable`() {
        let now = Date()
        func isUsable(_ version: String) -> Bool {
            SoloistBuild(version: version, built: now).isUsable(at: now)
        }

        #expect(!isUsable("1.3.10.89"))
        #expect(!isUsable("1.4.0.32"))
        #expect(!isUsable("2.0.0.51"))
        #expect(isUsable("2.1.1.4"))
        #expect(isUsable("2.10.0.1"))
        #expect(isUsable("10.0.0.1"))
    }

    /// How the key reaches Soloist: on standard input, not among the arguments.
    @Test func `a program run gets its input and says how it ended`() async throws {
        let echoed = try await SoloistInstaller.run(URL(filePath: "/bin/cat"), [], input: "a key\n")
        #expect(echoed.status == 0)
        #expect(echoed.output == "a key\n")

        let failed = try await SoloistInstaller.run(URL(filePath: "/usr/bin/false"), [], input: "a key\n")
        #expect(failed.status == 1)
    }

    @Test func `a binary not signed by Spotify is not run`() async {
        #expect(await !SoloistInstaller.isSpotifys(URL(filePath: "/bin/ls")))
        #expect(await !SoloistInstaller.isSpotifys(URL(filePath: "/nonexistent/soloist")))
    }
}

struct SoloistEventTests {
    private func event(_ json: String) throws -> SoloistEvent {
        try JSONDecoder().decode(SoloistEvent.self, from: Data(json.utf8))
    }

    /// Messages `soloist ctl trace` recorded from Soloist 1.3.10.37 on 2026-11-09.
    @Test func `pairing is read from the socket`() throws {
        let waiting = try event(
            #"{"type":"auth_state","logged_in":false,"is_active":false,"device_name":"Spotifly Soloist Test"}"#,
        )
        let active = try event(#"{"type":"device_changed","is_active":true,"device_name":"Spotifly Soloist Test"}"#)

        #expect(waiting.loggedIn == false)
        #expect(active.loggedIn == nil)
    }

    /// The `audio_quality` of messages recorded from Soloist 2.1.1.4 on 2026-12-22.
    @Test(arguments: [
        (#"{"tier":"lossless","source_bit_depth":24}"#, String(localized: "soloist.quality.lossless_bits \(24)")),
        (#"{"tier":"lossless","source_bit_depth":null}"#, AudioQuality.lossless.title),
        (#"{"tier":"very_high","source_bit_depth":null}"#, AudioQuality.veryHigh.title),
        (#"{"tier":"high","source_bit_depth":null}"#, AudioQuality.high.title),
        (#"{"tier":"normal","source_bit_depth":null}"#, AudioQuality.normal.title),
        (#"{"tier":"unknown","source_bit_depth":null}"#, nil),
    ])
    func `the playing quality is read from the socket`(quality: String, title: String?) throws {
        let state = try event(#"{"type":"playback_state","status":"playing","audio_quality":\#(quality),"volume":0,"is_active":true}"#)

        #expect(state.loggedIn == nil)
        #expect(try #require(state.audioQuality).title == title)
    }

    /// The combinations `playback_state` had in recordings of 2.1.1.4 on 2026-12-22.
    @Test(arguments: [
        ("playing", true, true), ("buffering", true, true), ("paused", true, false),
        ("playing", false, false), ("buffering", false, false), ("paused", false, false),
    ])
    func `Soloist plays only as the active device`(status: String, isActive: Bool, plays: Bool) throws {
        let state = try event(#"{"type":"playback_state","status":"\#(status)","is_active":\#(isActive)}"#)
        #expect(state.plays == plays)
        #expect(try event(#"{"type":"auth_state","logged_in":true,"is_active":\#(isActive)}"#).plays == nil)
    }

    /// Recorded from Soloist 2.1.1.4 on 2026-12-22.
    @Test func `the volume is read from the socket`() throws {
        #expect(try event(#"{"type":"volume_changed","volume":3}"#) == SoloistEvent(volume: 3))
    }

    /// Only `playback_state` names it, so the messages between two of them leave it.
    @MainActor
    @Test func `the playing quality stays until the next one is named`() {
        let engine = SoloistEngine.shared
        let quality = PlayingQuality(tier: "lossless", sourceBitDepth: 16)
        engine.apply(SoloistEvent(audioQuality: quality))
        engine.apply(SoloistEvent())
        #expect(engine.playingQuality == quality)
    }

    @MainActor
    @Test func `the engine is ready once Soloist is paired`() {
        let engine = SoloistEngine.shared
        engine.apply(SoloistEvent(loggedIn: false))
        #expect(engine.status == .waitingForPairing)

        engine.apply(SoloistEvent(loggedIn: nil))
        #expect(engine.status == .waitingForPairing)

        engine.apply(SoloistEvent(loggedIn: true))
        #expect(engine.status == .ready)
    }
}

@MainActor
struct SoloistTargetTests {
    /// Soloist plays for this Mac, so it takes a play even while a phone plays.
    @Test func `a ready Soloist is where plays go`() throws {
        let model = PlaybackViewModel.shared
        #expect(try model.playbackDevice(activeDeviceId: "phone", soloistIsSetUp: true, soloistReadyId: "soloist") == "soloist")
        #expect(try model.playbackDevice(activeDeviceId: nil, soloistIsSetUp: true, soloistReadyId: "soloist") == "soloist")
    }

    /// Set up but not ready, with nothing else to play on, says so.
    @Test func `a Soloist that is not ready is said to be`() {
        let model = PlaybackViewModel.shared
        model.needsSoloist = false
        defer {
            model.needsSoloist = false
            model.errorMessage = nil
        }

        #expect(throws: PlaybackRefusal.soloistNotReady) {
            try model.playbackDevice(activeDeviceId: nil, soloistIsSetUp: true, soloistReadyId: nil)
        }
        model.show(.soloistNotReady)
        #expect(model.errorMessage == String(localized: "soloist.not_ready"))
        #expect(!model.needsSoloist)
    }
}

struct SoloistOutputTests {
    private let speakers = AudioOutput(uid: "BuiltInSpeakerDevice", name: "MacBook Air-Lautsprecher")

    @Test func `a chosen device goes to Soloist as -d, the system output as nothing`() {
        #expect(SoloistEngine.outputArguments("BuiltInSpeakerDevice") == ["-d", "BuiltInSpeakerDevice"])
        #expect(SoloistEngine.outputArguments(nil) == [])
    }

    @Test func `a known volume goes to Soloist as -i, silence included`() {
        #expect(SoloistEngine.volumeArguments(70) == ["-i", "70"])
        #expect(SoloistEngine.volumeArguments(0) == ["-i", "0"])
        #expect(SoloistEngine.volumeArguments(nil) == [])
    }

    @Test func `a chosen device that is no longer listed is gone`() {
        #expect(SoloistEngine.isGone("BuiltInSpeakerDevice", from: []))
        #expect(!SoloistEngine.isGone("BuiltInSpeakerDevice", from: [speakers]))
    }

    @Test func `the system output is never gone`() {
        #expect(!SoloistEngine.isGone(nil, from: []))
    }
}
