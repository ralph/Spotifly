//
//  CommandLineToolTests.swift
//  SpotiflyTests
//
//  What `spotifly` in a shell understands, sends and prints.
//

import Foundation
@testable import Spotifly
import Testing

struct ToolCommandTests {
    private static let understood: [(line: String, command: ToolCommand)] = [
        ("play", .resume),
        ("play spotify:album:4u8aQo4fvnjCiQGQcITG85", .play(uri: "spotify:album:4u8aQo4fvnjCiQGQcITG85")),
        ("play https://open.spotify.com/album/4u8aQo4fvnjCiQGQcITG85?si=x", .play(uri: "spotify:album:4u8aQo4fvnjCiQGQcITG85")),
        ("play --album Kid A", .playFirst(.albums, named: "Kid A")),
        ("play Kid A --track", .playFirst(.tracks, named: "Kid A")),
        ("play --artist Radiohead", .playFirst(.artists, named: "Radiohead")),
        ("play --playlist Focus", .playFirst(.playlists, named: "Focus")),
        ("search Kid A", .search("Kid A", kind: nil)),
        ("search --album Kid A", .search("Kid A", kind: .albums)),
        ("pause", .pause),
        ("next", .next),
        ("previous", .previous),
        ("seek 90", .seek(toMs: 90000)),
        ("seek 1:30", .seek(toMs: 90000)),
        ("seek 1:00:05", .seek(toMs: 3_605_000)),
        ("volume", .volume),
        ("volume 40", .setVolume(percent: 40)),
        ("volume +10", .changeVolume(by: 10)),
        ("volume -10", .changeVolume(by: -10)),
        ("shuffle on", .shuffle(true)),
        ("shuffle off", .shuffle(false)),
        ("repeat off", .repeatMode(.off)),
        ("repeat all", .repeatMode(.context)),
        ("repeat one", .repeatMode(.track)),
        ("queue add spotify:track:6rqhFgbbKwnb9MLmUQDhG6", .queue(uri: "spotify:track:6rqhFgbbKwnb9MLmUQDhG6")),
        ("devices", .devices),
        ("device iPhone", .device("iPhone")),
        ("status", .status),
        ("quit", .quit),
    ]

    @Test(arguments: understood.indices) func `a line is read as its command`(index: Int) throws {
        let (line, command) = Self.understood[index]
        #expect(try ToolCommand(arguments: line.split(separator: " ").map(String.init)) == command)
    }

    /// The tool sends the command to the app, which reads it again.
    @Test(arguments: understood.indices) func `a command arrives as it was sent`(index: Int) throws {
        let command = Self.understood[index].command
        #expect(try JSONDecoder().decode(ToolCommand.self, from: JSONEncoder().encode(command)) == command)
    }

    @Test(arguments: [
        "", "dance", "play this", "play a b", "pause now", "seek", "seek abc", "seek 1:-30", "seek 1:75", "volume loud",
        "volume 101", "volume -", "shuffle", "shuffle maybe", "repeat always", "queue", "queue spotify:track:x",
        "queue add", "device", "status x", "search", "search --album", "play --album", "play --album --track x",
        "search --typo x", "pause --album", "status --typo",
    ])
    func `a wrong call is refused`(line: String) {
        #expect(throws: ToolCommand.UsageError.self) {
            try ToolCommand(arguments: line.split(separator: " ").map(String.init))
        }
    }
}

struct LauncherTests {
    /// macOS and Xcode start the app with options of their own, or with none.
    @Test(arguments: [
        ([], false), (["-AppleLanguages", "(de)"], false), (["-soloistVolume", "0"], false),
        (["play"], true), (["typo"], true), (["--help"], true), (["-h"], true),
    ] as [([String], Bool)])
    func `only a command keeps the app closed`(arguments: [String], isCommand: Bool) {
        #expect(Launcher.isCommand(arguments) == isCommand)
    }
}

/// The link the settings make.
struct CommandLineToolTests {
    private let script = URL(filePath: "/Applications/My Apps/Spotifly.app/Contents/Resources/spotifly")

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func `the app ships an executable script`() throws {
        let script = try #require(CommandLineTool.script)
        #expect(FileManager.default.isExecutableFile(atPath: script.path))
    }

    /// An app that has moved since leaves a link that leads nowhere.
    @Test func `a link to an earlier Spotifly is replaced`() throws {
        try withFolder { folder in
            let link = folder.appending(path: "spotifly").path
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/Old/Spotifly.app/Contents/Resources/spotifly")
            try CommandLineTool.install(in: folder, script: script)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == script.path)
        }
    }

    /// None stands for a file that is no link.
    @Test(arguments: [nil, "/bin/ls", "/Applications/Other.app/Contents/Resources/spotifly"])
    func `another file of that name stays`(linkedTo destination: String?) throws {
        try withFolder { folder in
            let path = folder.appending(path: "spotifly").path
            if let destination {
                try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destination)
            } else {
                try Data("mine".utf8).write(to: URL(filePath: path))
            }
            #expect(throws: CommandLineTool.InstallError.nameTaken) { try CommandLineTool.install(in: folder, script: script) }
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == destination)
            #expect((try? FileManager.default.attributesOfItem(atPath: path)) != nil)
        }
    }

    @Test func `a folder that cannot be written to is said to be`() {
        #expect(throws: CommandLineTool.InstallError.notWritable) {
            try CommandLineTool.install(in: URL(filePath: "/System"), script: script)
        }
    }

    @Test func `the terminal's command quotes the path`() {
        #expect(CommandLineTool.installCommand(script: script.path)
            == "sudo mkdir -p /usr/local/bin && sudo ln -ns '\(script.path)' /usr/local/bin/spotifly")
        #expect(CommandLineTool.quoted("/Ralph's Apps/x") == #"'/Ralph'\''s Apps/x'"#)
    }
}

struct SpotifyLinkTests {
    @Test func `a link names the uri it leads to`() {
        #expect(SpotifyURI.uri(from: "https://open.spotify.com/album/4u8aQo4fvnjCiQGQcITG85?si=abc") == "spotify:album:4u8aQo4fvnjCiQGQcITG85")
        #expect(SpotifyURI.uri(from: "https://open.spotify.com/intl-de/track/6rqhFgbbKwnb9MLmUQDhG6") == "spotify:track:6rqhFgbbKwnb9MLmUQDhG6")
        #expect(SpotifyURI.uri(from: " spotify:playlist:3z9hP42BTLFUL6dxNMHyHe ") == "spotify:playlist:3z9hP42BTLFUL6dxNMHyHe")
    }

    @Test func `anything else is no link`() {
        for text in ["Kid A", "https://example.com/album/x", "https://open.spotify.com/", "https://open.spotify.com/search/x", "spotify:", ""] {
            #expect(SpotifyURI.uri(from: text) == nil, "\(text)")
        }
    }
}

struct ToolAnswerTests {
    @Test func `each failure has its code`() {
        #expect(ToolAnswer.Failure(PlaybackRefusal.soloistNotSetUp).code == "soloist_not_set_up")
        #expect(ToolAnswer.Failure(PlaybackRefusal.soloistNotReady).code == "soloist_not_ready")
        #expect(ToolAnswer.Failure(PlaybackRefusal.notConnected).code == "not_connected")
        #expect(ToolAnswer.Failure(PlaybackRefusal.noActiveDevice).code == "no_active_device")
        #expect(ToolAnswer.Failure(PlaybackRefusal.volumeFixed).code == "volume_fixed")
        #expect(ToolAnswer.Failure(SpclientError.requestFailed(403, "restricted")).code == "declined")
        #expect(ToolAnswer.Failure(WebAPIError.needsOwnApp).code == "needs_own_app")
        #expect(ToolAnswer.Failure(SpclientError.requestFailed(500, "")).code == "failed")
        #expect(ToolAnswer.Failure(URLError(.notConnectedToInternet)).code == "failed")
    }

    @Test func `the status reads as text`() {
        var status = ToolAnswer.Status(pid: 1, version: "2.2", signedIn: true, connected: true, soloist: "ready")
        #expect(status.text == "Nothing is loaded.")

        status.playback = .init(
            playing: true, uri: "spotify:track:x", name: "Idioteque", artist: "Radiohead", album: "Kid A",
            positionMs: 62000, durationMs: 309_000, shuffle: false, repeatMode: "all",
        )
        status.device = .init(id: "d", name: "Spotifly", type: "computer", active: true, volume: 40)
        #expect(status.text == """
        Playing: Idioteque – Radiohead
        1:02 of 5:09, on Spotifly at volume 40
        Shuffle off, repeat all
        """)

        status.signedIn = false
        #expect(status.text == "Spotifly is not signed in.")
    }

    @Test func `matches read as text, each with its uri`() {
        var answer = ToolAnswer()
        answer.matches = [
            .init(type: "track", uri: "spotify:track:1", name: "Idioteque", artist: "Radiohead", album: "Kid A"),
            .init(type: "artist", uri: "spotify:artist:2", name: "Radiohead"),
            .init(type: "album", uri: "spotify:album:3", name: "Kid A", artist: "Radiohead", year: "2000"),
            .init(type: "playlist", uri: "spotify:playlist:4", name: "Focus", owner: "Spotify"),
        ]
        #expect(answer.text == """
        track     Idioteque – Radiohead (Kid A)  spotify:track:1
        artist    Radiohead  spotify:artist:2
        album     Kid A – Radiohead (2000)  spotify:album:3
        playlist  Focus – Spotify  spotify:playlist:4
        """)

        answer.matches = []
        #expect(answer.text == "No matches.")
    }

    @Test func `JSON is written with fixed names`() {
        var answer = ToolAnswer()
        answer.volume = 40
        #expect(answer.json(indented: false) == #"{"ok":true,"schema":1,"volume":40}"#)
    }
}

@MainActor
struct CommandRunnerTests {
    @Test func `a play waits while Soloist is on its way`() {
        func isSettled(_ status: SoloistEngine.Status, isListed: Bool = false, isSetUp: Bool = true) -> Bool {
            CommandRunner.isSettled(status, isListed: isListed, isSetUp: isSetUp)
        }
        #expect(!isSettled(.off))
        #expect(!isSettled(.installing))
        #expect(!isSettled(.starting))
        #expect(!isSettled(.waitingForPairing))
        #expect(!isSettled(.ready))
        #expect(isSettled(.ready, isListed: true))
        #expect(isSettled(.failed("")))
        #expect(isSettled(.off, isSetUp: false))
    }
}

/// The socket between the tool and the app, on a file of its own.
@MainActor
struct CommandServerTests {
    private let path = NSTemporaryDirectory() + "s\(UInt16.random(in: 0 ... .max)).sock"

    /// On a dispatch queue, as it blocks: a few at once on Swift's own threads leave a Mac with
    /// few cores none for the server.
    private func ask(_ line: String) async throws -> ToolAnswer? {
        let path = path
        let answer = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try LocalSocket(path: path)?.ask(Data(line.utf8)) })
            }
        }
        return try answer.map { try JSONDecoder().decode(ToolAnswer.self, from: $0) }
    }

    /// Asks until the listener is up, which takes a moment.
    private func answer(to line: String) async throws -> ToolAnswer {
        for _ in 0 ..< 100 {
            if let answer = try await ask(line) { return answer }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw URLError(.timedOut)
    }

    private func server(volume: Int) -> CommandServer {
        CommandServer(path: path) { command in
            var answer = ToolAnswer()
            answer.volume = command == .volume ? volume : nil
            return answer
        }
    }

    @Test func `a command gets its answer`() async throws {
        let server = server(volume: 7)
        server.start()
        defer { server.stop() }
        #expect(try await answer(to: #"{"volume":{}}"#).volume == 7)
        #expect(try await answer(to: #"{"pause":{}}"#).ok)
    }

    /// As a newer tool sends while the app from before an update still runs.
    @Test func `a command the app does not know is said to be`() async throws {
        let server = server(volume: 7)
        server.start()
        defer { server.stop() }
        #expect(try await answer(to: #"{"dance":{}}"#).error?.code == "unknown_command")
    }

    @Test func `with no app there is no socket`() async throws {
        #expect(try await ask(#"{"volume":{}}"#) == nil)
    }

    /// A crash leaves the file behind.
    @Test func `a dead socket is replaced`() async throws {
        let dead = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(LocalSocket.withAddress(of: path) { bind(dead, $0, $1) } == 0)
        close(dead)
        #expect(FileManager.default.fileExists(atPath: path))

        let server = server(volume: 7)
        server.start()
        defer { server.stop() }
        #expect(try await answer(to: #"{"volume":{}}"#).volume == 7)
    }

    @Test func `a second app leaves the first one's socket alone`() async throws {
        let first = server(volume: 1)
        first.start()
        defer { first.stop() }
        _ = try await answer(to: #"{"volume":{}}"#)

        let second = server(volume: 2)
        second.start()
        defer { second.stop() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await answer(to: #"{"volume":{}}"#).volume == 1)
    }
}
