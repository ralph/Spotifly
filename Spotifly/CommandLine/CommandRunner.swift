//
//  CommandRunner.swift
//  Spotifly
//
//  Does what the command-line tool asks.
//

import AppKit

/// Does the commands of the command-line tool and of the actions in the Shortcuts app, for the
/// account signed in, with a window or without.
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
            return try await perform(command)
        } catch let failure as ToolAnswer.Failure {
            return ToolAnswer(failure)
        } catch {
            return ToolAnswer(ToolAnswer.Failure(error))
        }
    }

    func perform(_ command: ToolCommand) async throws -> ToolAnswer {
        var answer = ToolAnswer()
        try await prepare(for: command)

        switch command {
        case .resume: try await playback.perform(.resume)
        case let .play(uri): try await playback.perform(.play(uri: uri))
        case let .playFirst(kind, name): answer.matches = try await [playFirst(kind, named: name)]
        case let .search(name, kind): answer.matches = try await matches(for: name, kind: kind)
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

    private func matches(for name: String, kind: SearchKind?) async throws -> [ToolAnswer.Match] {
        guard let session = auth.sessions.current else { throw ToolAnswer.Failure.notSignedIn }
        let results = try await session.searchService.results(for: name, kind: kind)
        return ToolAnswer.Match.all(in: results, of: session.store, perKind: kind == nil ? SearchResults.overviewLimit : .max)
    }

    private func playFirst(_ kind: SearchKind, named name: String) async throws -> ToolAnswer.Match {
        guard let match = try await matches(for: name, kind: kind).first else {
            throw ToolAnswer.Failure(code: "no_match", message: "No \(kind.word) matches \(name)")
        }
        try await playback.perform(.play(uri: match.uri))
        return match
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
        if case .search = command { return }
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

extension ToolAnswer.Match {
    /// The first `perKind` results of each kind, without tracks that do not play.
    static func all(in results: SearchResults, of store: AppStore, perKind: Int) -> [Self] {
        SearchKind.allCases.flatMap { kind in
            results.ids(for: kind).compactMap { match(kind, id: $0, of: store) }.prefix(perKind)
        }
    }

    private static func match(_ kind: SearchKind, id: String, of store: AppStore) -> Self? {
        switch kind {
        case .tracks:
            store.tracks[id].flatMap { $0.isPlayable ? $0 : nil }
                .map { Self(type: kind.word, uri: $0.uri, name: $0.name, artist: $0.artistName, album: $0.albumName) }
        case .artists:
            store.artists[id].map { Self(type: kind.word, uri: $0.uri, name: $0.name) }
        case .albums:
            store.albums[id].map { Self(type: kind.word, uri: $0.uri, name: $0.name, artist: $0.artistName, year: $0.releaseYear) }
        case .playlists:
            store.playlists[id].map { Self(type: kind.word, uri: $0.uri, name: $0.name, owner: $0.ownerName) }
        }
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
