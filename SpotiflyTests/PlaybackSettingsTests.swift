//
//  PlaybackSettingsTests.swift
//  SpotiflyTests
//

import Foundation
@testable import Spotifly
import Testing

/// The streaming quality Spotify keeps for Soloist, read and written over the
/// playback-settings service. The responses are real, from 2026-12-02, with Soloist's device id
/// replaced by zeros of the same length; the requests are the bytes that call was made with.
struct PlaybackSettingsTests {
    private static let deviceId = "00000000-0000-0000-0000-000000000000"
    private static let deviceIdHex = Data(deviceId.utf8).hexString

    @Test func `the read names the device`() {
        // GetDeviceSettingsRequest { devices { device_descriptor { device_id } } }
        #expect(PlaybackSettings.readRequest(deviceId: Self.deviceId).hexString == "0a280a260a24" + Self.deviceIdHex)
    }

    @Test func `the write sets the audio quality field to the enum's number`() {
        // WriteDeviceValueRequest { device_descriptor { device_id }, field { id: AUDIO_QUALITY,
        // value { int_value: 4 } } }: after it, Spotify read back 4 and Soloist streamed 320 kbit/s.
        #expect(
            PlaybackSettings.writeRequest(.veryHigh, deviceId: Self.deviceId).hexString
                == "0a260a24" + Self.deviceIdHex + "1206080112021804",
        )
    }

    @Test func `the quality is read from the device's settings`() throws {
        // Set to lossless from the phone: audio_quality 6, with normalize on.
        let lossless = try #require(Data(hex: "0a280a260a24" + Self.deviceIdHex + "12080806100160016801"))
        #expect(PlaybackSettings.quality(in: lossless) == .lossless)
        // After Spotifly's write of Very High.
        let veryHigh = try #require(Data(hex: "0a280a260a24" + Self.deviceIdHex + "12080804100160016801"))
        #expect(PlaybackSettings.quality(in: veryHigh) == .veryHigh)
    }

    @Test func `an answer without settings has no quality`() {
        #expect(PlaybackSettings.quality(in: Data()) == nil)
    }
}
