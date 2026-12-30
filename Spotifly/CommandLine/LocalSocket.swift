//
//  LocalSocket.swift
//  Spotifly
//
//  The command-line tool's end of the socket the app listens on.
//

import Foundation

/// A connection to the app over its socket file, for one question and its answer. It blocks, as
/// the tool has nothing else to do.
final nonisolated class LocalSocket {
    /// Beside Soloist's data. `~/Library` keeps other users out.
    static let path = URL.applicationSupportDirectory.appending(path: "Spotifly/control.sock").path

    private let descriptor: Int32

    /// Nil if nobody listens at `path`. In a sandbox without network access, such as an agent's, it
    /// throws: macOS forbids the connection there, whether somebody listens or not.
    init?(path: String = LocalSocket.path) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        // An app that quits meanwhile is an error to report, not a signal that ends the tool.
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Only for an app that hangs; one that ends closes the connection. Queueing a playlist
        // takes long, at one request per track.
        var limit = timeval(tv_sec: 300, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard Self.withAddress(of: path, { connect(descriptor, $0, $1) }) == 0 else {
            if errno == EPERM { throw ToolAnswer.Failure.sandboxed }
            return nil
        }
    }

    deinit {
        close(descriptor)
    }

    /// Sends one line and returns what comes back until the app closes the connection; nil if
    /// that is nothing.
    func ask(_ question: Data) throws -> Data? {
        let connection = FileHandle(fileDescriptor: descriptor)
        try connection.write(contentsOf: question + Data("\n".utf8))
        return try connection.readToEnd()
    }

    static func withAddress(of path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let fits = withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            // One byte stays zero, which ends the path.
            guard path.utf8.count < buffer.count else { return false }
            buffer.copyBytes(from: path.utf8)
            return true
        }
        guard fits else {
            errno = ENAMETOOLONG
            return -1
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
