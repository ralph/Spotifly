//
//  CommandRoute.swift
//  Spotifly
//
//  Where a playback command goes, and what is sent there.
//

import Foundation

/// Where a playback command goes: from the session's own device to the active one, or with nobody
/// active to Soloist, which plays for this Mac.
nonisolated struct CommandRoute: Sendable {
    let from: String
    let to: String
    /// Whether `to` is the active device, or about to be. If not, it is Soloist, and nothing is
    /// loaded there.
    let isActive: Bool

    /// Hands Soloist the last playback, which the bar mirrors. Without it a command for that
    /// playback acted on whatever Soloist itself had played last. Paused, as the bar shows it:
    /// Spotify still has it as playing when Spotifly was quit in the middle of a song.
    private func takeOver(with api: SpclientAPI) async throws {
        try await api.transferPlayback(from: from, to: to, playing: false)
    }

    /// Sends `command`, or what it stands for there. With nobody active, a command for the
    /// playback shown takes it over first, as in Spotify's web player.
    func send(_ command: ConnectCommand, with api: SpclientAPI = SpclientAPI()) async throws {
        if !isActive {
            switch command.endpoint {
            case .resume: return try await api.transferPlayback(from: from, to: to, playing: true)
            case .play, .pause: break
            default: try await takeOver(with: api)
            }
        }
        switch command.endpoint {
        case .skipPrev:
            do {
                try await api.sendCommand(command, from: from, to: to)
            } catch let error as SpclientError where error.isNoPreviousTrack {
                // With no earlier track, restarting this one is what pressing Previous means.
                // A Connect device does not do that: it answers `403 no_prev_track`.
                try await api.sendCommand(.seek(toMs: 0), from: from, to: to)
            }
        default:
            try await api.sendCommand(command, from: from, to: to)
        }
    }

    /// Queues a track, or an album's or playlist's tracks in order: connect-state queues one
    /// track per command.
    func queue(_ uri: String, with api: SpclientAPI = SpclientAPI()) async throws {
        let tracks = try await api.queueableTracks(for: uri, deviceId: from)
        if !isActive {
            try await takeOver(with: api)
        }
        for track in tracks {
            try await api.sendCommand(.addToQueue(trackUri: track), from: from, to: to)
        }
    }
}

/// Why a playback command was not sent.
nonisolated enum PlaybackRefusal: LocalizedError {
    /// No device is active, and Soloist, which would play for this Mac, is not set up.
    case soloistNotSetUp
    /// No device is active, and Soloist is set up but still starting, or failed.
    case soloistNotReady
    /// There is no session to send from.
    case notConnected
    /// The volume is the active device's, and none is active.
    case noActiveDevice
    /// The active device lets nobody else change its volume, as an iPhone does.
    case volumeFixed

    /// What the player bar says; it never shows the others.
    var errorDescription: String? {
        switch self {
        case .soloistNotReady: String(localized: "soloist.not_ready")
        case .notConnected: String(localized: "error.player_not_initialized")
        case .soloistNotSetUp, .noActiveDevice, .volumeFixed: nil
        }
    }
}
