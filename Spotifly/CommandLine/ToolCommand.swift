//
//  ToolCommand.swift
//  Spotifly
//
//  What `spotifly` in a shell can ask of the app.
//

import Foundation

/// A command of the command-line tool, read from its arguments and sent to the app as JSON.
nonisolated enum ToolCommand: Codable, Equatable, Sendable {
    case resume
    case play(uri: String)
    /// Searches one kind for a name and plays the first match.
    case playFirst(SearchKind, named: String)
    /// Searches one kind, or all.
    case search(String, kind: SearchKind?)
    case pause
    case next
    case previous
    case seek(toMs: Int)
    case volume
    case setVolume(percent: Int)
    case changeVolume(by: Int)
    case shuffle(Bool)
    case repeatMode(RepeatMode)
    case queue(uri: String)
    case devices
    /// Moves playback to the device of this name or id.
    case device(String)
    case status
    case quit

    /// Whether the command is worth starting the app for: one that plays is, and a search, which
    /// finds what to play.
    var startsApp: Bool {
        switch self {
        case .resume, .play, .playFirst, .search: true
        default: false
        }
    }

    static let usage = """
    Controls Spotifly from a shell.

    spotifly play                    Resume
    spotifly play <uri or link>      Play a track, album, artist or playlist
    spotifly play --album <name>     Play the first match, and print it
    spotifly search <name>           List matches with their URIs, five of each kind
    spotifly search --album <name>   List more matches of one kind
    spotifly pause
    spotifly next
    spotifly previous
    spotifly seek <1:30>             Go to a position in the track
    spotifly volume [40 | +10 | -10] Show or set the active device's volume
    spotifly shuffle on | off
    spotifly repeat off | all | one
    spotifly queue add <uri or link>
    spotifly devices                 List the Spotify Connect devices
    spotifly device <name or id>     Move playback to a device
    spotifly status                  Show what plays
    spotifly quit

    Playing and searching start Spotifly if it does not run.

    --track, --album, --artist, --playlist
                                     What to look for by name
    --json                           Print the answer as one JSON object
    --version
    -h, --help

    Exit codes: 0 done, 1 failed, 3 Spotifly does not run, 64 wrong call.
    """
}

// MARK: - Reading the arguments

nonisolated extension ToolCommand {
    /// A call the tool does not understand, and why.
    struct UsageError: LocalizedError {
        let errorDescription: String?

        init(_ description: String) {
            errorDescription = description
        }
    }

    /// Reads the arguments after the tool's name, without the options that suit every command.
    init(arguments: [String]) throws(UsageError) {
        let options = arguments.filter { $0.hasPrefix("--") }
        let kinds = try options.map(Self.kind)
        let words = arguments.filter { !$0.hasPrefix("--") }
        guard let name = words.first else { throw UsageError("No command given") }
        let rest = Array(words.dropFirst())

        switch (name, rest.count) {
        case ("search", _) where kinds.count <= 1: self = try .search(Self.query(rest), kind: kinds.first)
        case ("play", _) where kinds.count == 1: self = try .playFirst(kinds[0], named: Self.query(rest))
        case _ where !options.isEmpty: throw UsageError("\(name) does not take \(options.joined(separator: " "))")
        case ("play", 0): self = .resume
        // Several words are no link either, and this says so.
        case ("play", _): self = try .play(uri: Self.uri(rest.joined(separator: " ")))
        case ("pause", 0): self = .pause
        case ("next", 0): self = .next
        case ("previous", 0): self = .previous
        case ("seek", 1): self = try .seek(toMs: Self.milliseconds(rest[0]))
        case ("volume", 0): self = .volume
        case ("volume", 1): self = try Self.volume(rest[0])
        case ("shuffle", 1): self = try .shuffle(Self.choice(rest[0], of: ["on": true, "off": false]))
        case ("repeat", 1): self = try .repeatMode(Self.choice(rest[0], of: RepeatMode.words))
        case ("queue", 2) where rest[0] == "add": self = try .queue(uri: Self.uri(rest[1]))
        case ("devices", 0): self = .devices
        case ("device", 1): self = .device(rest[0])
        case ("status", 0): self = .status
        case ("quit", 0): self = .quit
        default: throw UsageError("Not a command: \(arguments.joined(separator: " "))")
        }
    }

    private static func uri(_ text: String) throws(UsageError) -> String {
        guard let uri = SpotifyURI.uri(from: text) else {
            throw UsageError("Not a Spotify URI or link: \(text)")
        }
        return uri
    }

    private static func kind(_ option: String) throws(UsageError) -> SearchKind {
        guard let kind = SearchKind.allCases.first(where: { "--" + $0.word == option }) else {
            throw UsageError("Not an option: \(option)")
        }
        return kind
    }

    /// A name to search for, in quotation marks or not.
    private static func query(_ words: [String]) throws(UsageError) -> String {
        let query = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { throw UsageError("No name given to search for") }
        return query
    }

    private static func choice<Value>(_ word: String, of values: [String: Value]) throws(UsageError) -> Value {
        guard let value = values[word] else {
            throw UsageError("\(word) is none of \(values.keys.sorted().joined(separator: ", "))")
        }
        return value
    }

    /// `90`, `1:30` or `1:00:05`.
    private static func milliseconds(_ text: String) throws(UsageError) -> Int {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        // Only the first part may go past 59.
        guard parts.count <= 3, parts.allSatisfy({ 0 ..< 100_000 ~= $0 }), parts.dropFirst().allSatisfy({ $0 < 60 }) else {
            throw UsageError("Not a position: \(text)")
        }
        return parts.reduce(0) { $0 * 60 + $1 } * 1000
    }

    /// `40`, or with a sign a change of the volume.
    private static func volume(_ text: String) throws(UsageError) -> ToolCommand {
        guard let number = Int(text), -100 ... 100 ~= number else {
            throw UsageError("Not a volume from 0 to 100, or a change of it: \(text)")
        }
        return text.hasPrefix("+") || text.hasPrefix("-") ? .changeVolume(by: number) : .setVolume(percent: number)
    }
}

nonisolated extension RepeatMode {
    /// The modes as the tool names them.
    static let words = Dictionary(uniqueKeysWithValues: [off, context, track].map { ($0.word, $0) })

    var word: String {
        switch self {
        case .off: "off"
        case .context: "all"
        case .track: "one"
        }
    }
}
