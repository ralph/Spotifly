//
//  PlaybackIntents.swift
//  Spotifly
//
//  What Spotifly offers in the Shortcuts app.
//

import AppIntents

// Each action is a command of the command-line tool, done by the same `CommandRunner`. People's
// shortcuts store the names of these types, their parameters and their enum cases: once released,
// they stay as they are.

/// Searches for a name and plays the first match, as `spotifly play --album <name>` does.
struct PlayByNameIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.play_name.title"
    static let description = IntentDescription("intent.play_name.description")

    @Parameter(title: "intent.kind", default: .album)
    var kind: MusicKind

    @Parameter(title: "intent.name")
    var name: String

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("Play the \(\.$kind) \(\.$name)")
    }

    func perform() async throws -> some ReturnsValue<MusicItem> {
        let answer = try await runner.performIntent(.playFirst(kind.searchKind, named: name), name: name)
        guard let match = answer.matches?.first else { throw IntentFailure.noMatch(name) }
        return .result(value: MusicItem(match))
    }
}

struct PlayLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.play_link.title"
    static let description = IntentDescription("intent.play_link.description")

    @Parameter(title: "intent.link")
    var link: String

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$link)")
    }

    func perform() async throws -> some IntentResult {
        guard let uri = SpotifyURI.uri(from: link) else { throw IntentFailure.notALink(link) }
        try await runner.performIntent(.play(uri: uri))
        return .result()
    }
}

struct ControlPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.control.title"
    static let description = IntentDescription("intent.control.description")

    @Parameter(title: "intent.control.action", default: .playPause)
    var action: PlaybackAction

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) in Spotifly")
    }

    func perform() async throws -> some IntentResult {
        // Waits for the connection, which reports whether something plays.
        try await runner.performIntent(.devices)
        try await runner.performIntent(action.command(isPlaying: PlaybackViewModel.shared.isPlaying))
        return .result()
    }
}

struct SetVolumeIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.volume.title"
    static let description = IntentDescription("intent.volume.description")

    @Parameter(title: "intent.volume", default: 50, inclusiveRange: (0, 100))
    var percent: Int

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("Set the Spotify volume to \(\.$percent) %")
    }

    func perform() async throws -> some IntentResult {
        try await runner.performIntent(.setVolume(percent: percent))
        return .result()
    }
}

struct SetShuffleIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.shuffle.title"
    static let description = IntentDescription("intent.shuffle.description")

    @Parameter(title: "intent.shuffle", default: true)
    var isOn: Bool

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("Turn shuffle \(\.$isOn)")
    }

    func perform() async throws -> some IntentResult {
        try await runner.performIntent(.shuffle(isOn))
        return .result()
    }
}

/// Moves playback to another Spotify Connect device.
struct ChooseDeviceIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.device.title"
    static let description = IntentDescription("intent.device.description")

    @Parameter(title: "intent.device", optionsProvider: DeviceNames())
    var device: String

    @Dependency private var runner: CommandRunner

    static var parameterSummary: some ParameterSummary {
        Summary("Play on \(\.$device)")
    }

    func perform() async throws -> some IntentResult {
        try await runner.performIntent(.device(device), name: device)
        return .result()
    }

    /// The devices of the moment. One that is off now can still be typed in.
    struct DeviceNames: DynamicOptionsProvider {
        @Dependency private var runner: CommandRunner

        func results() async throws -> [String] {
            try await runner.performIntent(.devices).devices?.map(\.name) ?? []
        }
    }
}

struct GetCurrentSongIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.current.title"
    static let description = IntentDescription("intent.current.description")

    @Dependency private var runner: CommandRunner

    func perform() async throws -> some ReturnsValue<MusicItem> {
        // Waits for the connection, which reports what plays. `status` alone answers at once.
        try await runner.performIntent(.devices)
        guard let playback = try await runner.performIntent(.status).status?.playback, let item = MusicItem(playback) else {
            throw IntentFailure.nothingPlays
        }
        return .result(value: item)
    }
}

private extension CommandRunner {
    /// A command's answer, or its failure in the user's language.
    @discardableResult
    func performIntent(_ command: ToolCommand, name: String = "") async throws -> ToolAnswer {
        do {
            return try await perform(command)
        } catch {
            throw IntentFailure(error, name: name)
        }
    }
}
