//
//  PlaybackSettings.swift
//  Spotifly
//
//  Spotify's per-device playback settings: the streaming quality a Connect device plays at
//

import Foundation

/// The quality a Connect device streams at, as Spotify's playback-settings service stores it
/// (`spotify.common.media.AudioQuality`). It is a setting of the device on Spotify's side, not
/// of Soloist: Soloist has no option for it and plays whatever the service says, from the next
/// song on. The Spotify app on a phone sets it under Settings → Media quality.
///
/// Measured on 2026-12-02 with Soloist 1.4.0.32: unset, Soloist streamed Ogg Vorbis at
/// 160 kbit/s; set to lossless from the phone, the next track came as FLAC; then set to very
/// high from Spotifly, the service read back 4 and the next track came as 320 kbit/s Vorbis.
/// The phone's own page went on showing lossless, even after the app was restarted: it shows
/// what it wrote, not what the service holds.
///
/// Lossless is `HIFI_24` (6), the one the Spotify app writes; the service's `HIFI` (5) and
/// `PETREL` (7) are left out, and read as no quality.
nonisolated enum AudioQuality: Int, CaseIterable, Sendable {
    case automatic = 0
    case low = 1
    case normal = 2
    case high = 3
    case veryHigh = 4
    case lossless = 6
}

/// The two calls of `spotify.playbacksettings.PlaybackSettingsService` the app makes, on
/// spclient as protobuf over HTTP. The schema is Soloist's own: its binary embeds the
/// descriptors of `playback-settings.proto` and `media.proto`.
nonisolated enum PlaybackSettings {
    static let path = "playback-settings/spotify.playbacksettings.PlaybackSettingsService/"

    /// `GetDeviceSettingsRequest`: one `Device`, named by its `DeviceDescriptor`.
    static func readRequest(deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { device in
                device.message(field: 1) { $0.string(field: 1, deviceId) }
            }
        }
    }

    /// `WriteDeviceValueRequest`: the device, and one `Field` whose id is `AUDIO_QUALITY` (1),
    /// with the enum's number as its `int_value` (3).
    static func writeRequest(_ quality: AudioQuality, deviceId: String) -> Data {
        ProtobufWriter.message {
            $0.message(field: 1) { $0.string(field: 1, deviceId) }
            $0.message(field: 2) { field in
                field.varint(field: 1, 1)
                field.message(field: 2) { $0.varint(field: 3, quality.rawValue) }
            }
        }
    }

    /// The quality in `GetDeviceSettingsResponse`'s first `DeviceSettings` (field 2), whose
    /// `audio_quality` is field 1. Unset reads as automatic, as protobuf's default does; a
    /// response with no settings at all is nil.
    static func quality(in response: Data) -> AudioQuality? {
        guard let settings = ProtobufReader.firstBytes(field: 2, in: response) else { return nil }
        let number = ProtobufReader.firstVarint(field: 1, in: settings) ?? 0
        return AudioQuality(rawValue: Int(number))
    }
}
