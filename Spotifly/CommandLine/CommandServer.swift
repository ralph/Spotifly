//
//  CommandServer.swift
//  Spotifly
//
//  Listens for the command-line tool.
//

import Foundation
import Network

/// Takes the command-line tool's commands on a socket file and answers them: one line of JSON in,
/// one answer out, and the connection closes.
///
/// Whoever can open the file can control the music, and that is this user's programs only. No
/// answer holds a token or a key.
@MainActor
final class CommandServer {
    private let path: String
    private let answer: (ToolCommand) async -> ToolAnswer
    private var listener: NWListener?

    init(path: String = LocalSocket.path, answer: @escaping (ToolCommand) async -> ToolAnswer) {
        self.path = path
        self.answer = answer
    }

    func start() {
        // Another Spotifly has it, such as the installed one beside a Debug build.
        guard (try? LocalSocket(path: path)) == nil else {
            debugLog("CommandServer", "Another Spotifly listens at \(path)")
            return
        }
        // What a crash or the last quit left there, which cannot be listened on again.
        unlink(path)
        try? FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
        )

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: path)
        do {
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                Task { await self?.serve(connection) }
            }
            listener.start(queue: .global(qos: .userInitiated))
            self.listener = listener
            debugLog("CommandServer", "Listening at \(path)")
        } catch {
            debugLog("CommandServer", "Cannot listen at \(path): \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func serve(_ connection: NWConnection) async {
        connection.start(queue: .global(qos: .userInitiated))
        guard let line = await Self.line(from: connection) else {
            connection.cancel()
            return
        }

        let reply: ToolAnswer
        if let command = try? JSONDecoder().decode(ToolCommand.self, from: line) {
            debugLog("CommandServer", "\(command)")
            reply = await answer(command)
        } else {
            reply = ToolAnswer(.unknownCommand)
        }

        connection.send(content: try? JSONEncoder().encode(reply), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// The first line, or nil if the other side goes before it ends, or sends far too much.
    private nonisolated static func line(from connection: NWConnection) async -> Data? {
        var received = Data()
        while received.count < 65536 {
            let part = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
            guard let part else { return nil }
            received += part
            if let end = received.firstIndex(of: UInt8(ascii: "\n")) {
                return received[..<end]
            }
        }
        return nil
    }
}
