//
//  ToolAnswer.swift
//  Spotifly
//
//  What the app answers the command-line tool, and how the tool prints it.
//

import Foundation

/// The app's answer to a `ToolCommand`. Without an error, the command was done; a command that
/// changes what plays has been taken by Spotify, and shows in the next `status` or the one after.
nonisolated struct ToolAnswer: Codable, Equatable, Sendable {
    /// The JSON is an interface for scripts and agents: raise this before a key is changed or
    /// removed. A new key is fine.
    var schema = 1
    var ok = true
    var error: Failure?
    var status: Status?
    var devices: [Device]?
    var volume: Int?
    /// What a search found, or the one match that plays.
    var matches: [Match]?

    init() {}

    init(_ error: Failure) {
        ok = false
        self.error = error
    }

    /// Why a command failed: a code that stays as it is, for scripts, and a sentence.
    struct Failure: Error, Codable, Equatable {
        let code: String
        let message: String

        init(code: String, message: String) {
            self.code = code
            self.message = message
        }

        init(_ error: any Error) {
            let (code, message) = switch error {
            case PlaybackRefusal.soloistNotSetUp: ("soloist_not_set_up", "Soloist, which plays on this Mac, is not set up")
            case PlaybackRefusal.soloistNotReady: ("soloist_not_ready", "Soloist, which plays on this Mac, is not ready")
            case PlaybackRefusal.notConnected: ("not_connected", "Spotifly is not connected to Spotify")
            case PlaybackRefusal.noActiveDevice: ("no_active_device", "No device is active")
            case PlaybackRefusal.volumeFixed: ("volume_fixed", "The active device controls its own volume")
            case WebAPIError.needsOwnApp:
                ("needs_own_app", "Spotify no longer answers this search for Spotifly. Connect your own Spotify app in Settings → General")
            case let error as SpclientError where error.isDeclined: ("declined", error.localizedDescription)
            default: ("failed", error.localizedDescription)
            }
            self.init(code: code, message: message)
        }

        static let notSignedIn = Failure(code: "not_signed_in", message: "Spotifly is not signed in")
        static let unknownCommand = Failure(
            code: "unknown_command",
            message: "The running Spotifly does not know this command. Restart it if it was just updated",
        )
        static let notRunning = Failure(code: "not_running", message: "Spotifly is not running")
        static let sandboxed = Failure(
            code: "sandboxed",
            message: "The sandbox this command runs in does not let it reach Spotifly. Run it outside the sandbox",
        )
        static let noAnswer = Failure(code: "no_answer", message: "Spotifly did not answer")
    }

    struct Device: Codable, Equatable {
        let id: String
        let name: String
        let type: String
        let active: Bool
        let volume: Int?
    }

    struct Match: Codable, Equatable {
        /// `track`, `artist`, `album` or `playlist`.
        let type: String
        let uri: String
        let name: String
        var artist: String?
        /// A track's.
        var album: String?
        /// An album's.
        var year: String?
        /// A playlist's.
        var owner: String?
    }

    struct Status: Codable, Equatable {
        /// For measuring the app's CPU and memory.
        var pid: Int32
        var version: String
        var signedIn: Bool
        var connected: Bool
        /// `SoloistEngine.Status`, in a word.
        var soloist: String
        var device: Device?
        var playback: Playback?
    }

    struct Playback: Codable, Equatable {
        let playing: Bool
        let uri: String
        /// Missing until the track's metadata has loaded.
        let name: String?
        let artist: String?
        let album: String?
        let positionMs: Int
        let durationMs: Int?
        let shuffle: Bool
        let repeatMode: String
    }
}

// MARK: - Printing

nonisolated extension ToolAnswer {
    func json(indented: Bool) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if indented { encoder.outputFormatting.insert(.prettyPrinted) }
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The answer as text; nothing for a command that was only to be done.
    var text: String? {
        if let error {
            error.message
        } else if let status {
            status.text
        } else if let devices {
            devices.isEmpty ? "No devices." : devices.map(\.text).joined(separator: "\n")
        } else if let matches {
            matches.isEmpty ? "No matches." : matches.map(\.text).joined(separator: "\n")
        } else {
            volume.map(String.init)
        }
    }
}

nonisolated extension ToolAnswer.Device {
    var text: String {
        [active ? "* " : "  ", name, " (", type, ")", volume.map { ", volume \($0)" } ?? "", "  ", id].joined()
    }
}

nonisolated extension ToolAnswer.Match {
    var text: String {
        let detail = (album ?? year).map { " (\($0))" } ?? ""
        return type.padding(toLength: 10, withPad: " ", startingAt: 0)
            + [name, artist ?? owner].compactMap(\.self).joined(separator: " – ") + detail + "  " + uri
    }
}

nonisolated extension ToolAnswer.Status {
    var text: String {
        guard signedIn else { return "Spotifly is not signed in." }
        guard let playback else { return "Nothing is loaded." }

        let track = [playback.name ?? playback.uri, playback.artist].compactMap(\.self).joined(separator: " – ")
        let length = playback.durationMs.map { " of " + formatTrackTime(milliseconds: $0) } ?? ""
        let place = device.map { device in
            ", on \(device.name)" + (device.volume.map { " at volume \($0)" } ?? "")
        } ?? ""
        return """
        \(playback.playing ? "Playing" : "Paused"): \(track)
        \(formatTrackTime(milliseconds: playback.positionMs))\(length)\(place)
        Shuffle \(playback.shuffle ? "on" : "off"), repeat \(playback.repeatMode)
        """
    }
}
