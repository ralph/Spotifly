//
//  CommandLineTool.swift
//  Spotifly
//
//  The app's executable as `spotifly` in a shell, and where the process starts.
//

import Foundation
import SwiftUI

/// Where the process starts: as the command-line tool or as the app, by the name it was started
/// under. One executable for both, so they are one version and need one signature.
@main
enum EntryPoint {
    static func main() {
        let arguments = CommandLine.arguments
        // The app's own name is written with a capital S. Its link in a shell is not.
        if let name = arguments.first?.split(separator: "/").last, name == "spotifly" {
            exit(CommandLineTool.run(Array(arguments.dropFirst())))
        }
        SpotiflyApp.main()
    }
}

/// `spotifly` in a shell: sends the running app one command and prints its answer
/// (`ToolCommand.usage`).
///
/// In English only: `Bundle.main` is the folder of the link here, so the app's texts are out of
/// reach.
enum CommandLineTool {
    private enum ExitCode {
        static let done: Int32 = 0
        static let failed: Int32 = 1
        static let wrongCall: Int32 = 2
        static let notRunning: Int32 = 3
    }

    static func run(_ given: [String]) -> Int32 {
        let options = given.filter { $0.hasPrefix("--") }
        let arguments = given.filter { !$0.hasPrefix("--") }
        let asJSON = options.contains("--json")

        if options.contains("--help") || arguments == ["help"] {
            print(ToolCommand.usage)
            return ExitCode.done
        }

        do {
            if let unknown = options.first(where: { $0 != "--json" }) {
                throw ToolCommand.UsageError("Not an option: \(unknown)")
            }
            let answer = try ask(ToolCommand(arguments: arguments))
            show(answer, asJSON: asJSON)
            return answer.ok ? ExitCode.done : ExitCode.failed
        } catch let error as ToolCommand.UsageError {
            show(ToolAnswer(.init(code: "wrong_call", message: "\(error.localizedDescription). See spotifly --help")), asJSON: asJSON)
            return ExitCode.wrongCall
        } catch let failure as ToolAnswer.Failure {
            show(ToolAnswer(failure), asJSON: asJSON)
            return failure == .notRunning ? ExitCode.notRunning : ExitCode.failed
        } catch {
            show(ToolAnswer(.noAnswer), asJSON: asJSON)
            return ExitCode.failed
        }
    }

    /// JSON goes to standard output whatever it says; as text, an error goes to standard error.
    private static func show(_ answer: ToolAnswer, asJSON: Bool) {
        if asJSON {
            print(answer.json)
        } else if let text = answer.text {
            fputs(text + "\n", answer.ok ? stdout : stderr)
        }
    }

    private static func ask(_ command: ToolCommand) throws -> ToolAnswer {
        guard let socket = try LocalSocket() ?? (command.startsApp ? launch() : nil) else {
            throw ToolAnswer.Failure.notRunning
        }
        guard let answer = try socket.ask(JSONEncoder().encode(command)) else {
            // The app closed the connection by ending, as a quit asks it to.
            if command == .quit { return ToolAnswer() }
            throw ToolAnswer.Failure.noAnswer
        }
        return try JSONDecoder().decode(ToolAnswer.self, from: answer)
    }

    /// Starts the app this executable belongs to, hidden and behind the others, and connects
    /// once it listens.
    private static func launch() throws -> LocalSocket {
        // Contents/MacOS/Spotifly, whatever link led here.
        let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let app, app.pathExtension == "app" else { throw ToolAnswer.Failure.notRunning }

        // Right after a quit, macOS still takes the app for running and refuses.
        var tries = 1
        while try !open(app) {
            guard tries < 10 else { throw ToolAnswer.Failure(code: "failed", message: "Spotifly could not be started") }
            tries += 1
            usleep(200_000)
        }
        for _ in 0 ..< 200 {
            if let socket = LocalSocket() { return socket }
            usleep(100_000)
        }
        throw ToolAnswer.Failure.noAnswer
    }

    private static func open(_ app: URL) throws -> Bool {
        let open = Process()
        open.executableURL = URL(filePath: "/usr/bin/open")
        open.arguments = ["-g", "-j", app.path]
        open.standardError = FileHandle.nullDevice
        try open.run()
        open.waitUntilExit()
        return open.terminationStatus == 0
    }
}
