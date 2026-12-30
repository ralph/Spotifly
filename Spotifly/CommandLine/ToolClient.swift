//
//  ToolClient.swift
//  Spotifly
//
//  The app's executable as `spotifly` in a shell.
//

import Foundation

/// `spotifly` in a shell: sends the running app one command and prints its answer
/// (`ToolCommand.usage`), in English only.
enum ToolClient {
    private enum ExitCode {
        static let done = EXIT_SUCCESS
        static let failed = EXIT_FAILURE
        static let wrongCall = EX_USAGE
        static let notRunning: Int32 = 3
    }

    static func run(_ given: [String]) -> Int32 {
        // Not every dash is an option: `volume -10`.
        let options = given.filter { $0.hasPrefix("--") || $0 == "-h" }
        let arguments = given.filter { !options.contains($0) }
        let asJSON = options.contains("--json")

        if options.contains("--help") || options.contains("-h") || arguments == ["help"] {
            print(ToolCommand.usage)
            return ExitCode.done
        }
        if options.contains("--version") {
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
            print("spotifly \(DeviceInfo.appVersion) (\(build))")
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

    /// JSON goes to standard output whatever it says, on one line for a program and indented for a
    /// person; as text, an error goes to standard error.
    private static func show(_ answer: ToolAnswer, asJSON: Bool) {
        if asJSON {
            print(answer.json(indented: isatty(STDOUT_FILENO) == 1))
        } else if let text = answer.text {
            fputs(answer.ok ? "\(text)\n" : "spotifly: \(text)\n", answer.ok ? stdout : stderr)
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
        // Right after a quit, macOS still takes the app for running and refuses.
        var tries = 1
        while try !open(Bundle.main.bundleURL) {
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
