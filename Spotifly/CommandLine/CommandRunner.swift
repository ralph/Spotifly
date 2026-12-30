//
//  CommandRunner.swift
//  Spotifly
//
//  Does what the command-line tool asks.
//

import AppKit

/// Does the command-line tool's commands, for the account signed in, with a window or without.
@MainActor
final class CommandRunner {
    private let auth: AuthViewModel
    private var playback: PlaybackViewModel { .shared }
    private var player: PlayerModel { .shared }
    private var soloist: SoloistEngine { .shared }

    init(auth: AuthViewModel) {
        self.auth = auth
    }

    func run(_ command: ToolCommand) async -> ToolAnswer {
        do {
            return try await answer(command)
        } catch let failure as ToolAnswer.Failure {
            return ToolAnswer(failure)
        } catch {
            return ToolAnswer(ToolAnswer.Failure(error))
        }
    }

    private func answer(_ command: ToolCommand) async throws -> ToolAnswer {
        var answer = ToolAnswer()
        try await prepare(for: command)

        switch command {
        case .resume: try await playback.perform(.resume)
        case let .play(uri): try await playback.perform(.play(uri: uri))
        case .pause: try await playback.perform(.pause)
        case .next: try await playback.perform(.next)
        case .previous: try await playback.perform(.previous)
        case let .seek(positionMs): try await playback.perform(.seek(toMs: positionMs))
        case let .shuffle(enabled): try await playback.perform(.shuffle(enabled))
        case let .repeatMode(mode): try await playback.perform(.repeatMode(mode))
        case let .queue(uri): try await playback.queue(uri: uri)
        case .volume: answer.volume = try volume()
        case let .setVolume(percent): try await playback.setVolume(percent: percent)
        case let .changeVolume(change): try await playback.setVolume(percent: min(100, max(0, volume() + change)))
        case .devices: answer.devices = player.devices.map(ToolAnswer.Device.init)
        case let .device(name): try await move(to: name)
        case .status: answer.status = status
        case .quit: try await quit()
        }
        return answer
    }

    private func volume() throws -> Int {
        guard player.activeDevice != nil else { throw PlaybackRefusal.noActiveDevice }
        // The slider's, which is ahead of the device's report, so two quick steps add up.
        return Int((playback.sliderVolume * 100).rounded())
    }

    private func move(to name: String) async throws {
        guard let device = player.devices.first(where: {
            $0.id == name || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else {
            throw ToolAnswer.Failure(code: "no_such_device", message: "No device is named \(name)")
        }
        try await auth.sessions.current?.deviceService.transferPlayback(to: device)
    }

    /// Ends the app, and with it the connection, which tells the tool that it worked.
    private func quit() async throws {
        // From the run loop, as ⌘Q comes. `terminate` waits there for `AppDelegate` to stop
        // Soloist, which needs the main actor, and this task would hold it.
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        try await Task.sleep(for: .seconds(10))
        throw ToolAnswer.Failure(code: "failed", message: "Spotifly did not quit")
    }

    private var status: ToolAnswer.Status {
        ToolAnswer.Status(
            pid: ProcessInfo.processInfo.processIdentifier,
            version: DeviceInfo.appVersion,
            signedIn: auth.isSignedIn,
            connected: player.connection?.isConnected == true,
            soloist: soloist.status.word,
            device: player.activeDevice.map(ToolAnswer.Device.init),
            playback: playback.currentTrackUri.map { uri in
                let track = playback.currentTrack
                return ToolAnswer.Playback(
                    playing: playback.isPlaying,
                    uri: uri,
                    name: track?.name,
                    artist: track?.artistName,
                    album: track?.albumName,
                    positionMs: Int(playback.interpolatedPositionMs),
                    durationMs: playback.displayedDurationMs.map(Int.init),
                    shuffle: playback.isShuffleEnabled,
                    repeatMode: playback.repeatMode.word,
                )
            },
        )
    }

    // MARK: - Waiting for a launch to finish

    /// Waits until `command` can go where it belongs, 20 seconds at most in all: then it is tried
    /// as things are, and says itself what is missing.
    private func prepare(for command: ToolCommand) async throws {
        guard command != .quit else { return }
        let deadline = ContinuousClock.now + .seconds(20)
        // Launched a moment ago, the app has not read its grant yet.
        await wait(until: deadline) { !auth.isLoading }

        guard command != .status else { return }
        guard auth.sessions.current != nil else { throw ToolAnswer.Failure.notSignedIn }
        await playback.initializeIfNeeded()
        await wait(until: deadline) { player.connection?.isConnected == true && player.hasDevices }
        // Without an active device, only Soloist can play.
        if command.startsApp, command != .resume || player.activeDevice == nil {
            await wait(until: deadline) {
                Self.isSettled(soloist.status, isListed: player.devices.contains { $0.id == soloist.deviceId })
            }
        }
    }

    /// Whether waiting for Soloist longer changes nothing: Spotify lists it, or it will not come.
    /// Until Spotify lists it, a second or two after its start, a transfer to it fails. Every
    /// start passes through `waitingForPairing` for a moment, before Soloist has signed in.
    static func isSettled(_ status: SoloistEngine.Status, isListed: Bool, isSetUp: Bool = SoloistEngine.isSetUp) -> Bool {
        switch status {
        case .off: !isSetUp
        case .installing, .starting, .waitingForPairing: false
        case .ready: isListed
        case .failed: true
        }
    }

    private func wait(until deadline: ContinuousClock.Instant, for condition: () -> Bool) async {
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

private extension ToolAnswer.Device {
    init(_ device: Device) {
        self.init(id: device.id, name: device.name, type: device.type, active: device.isActive, volume: device.volumePercent)
    }
}

private extension SoloistEngine.Status {
    var word: String {
        switch self {
        case .off: "off"
        case .installing: "installing"
        case .starting: "starting"
        case .waitingForPairing: "waiting_for_pairing"
        case .ready: "ready"
        case .failed: "failed"
        }
    }
}
