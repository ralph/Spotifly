//
//  CommandLineTool.swift
//  Spotifly
//
//  Puts the `spotifly` command where the shell finds it.
//

import Foundation

nonisolated enum CommandLineTool {
    static let name = "spotifly"

    /// The script in the app that the command links to. None while macOS runs the app from a
    /// random read-only path, as it can until the app is moved: the link would lead nowhere later.
    static let script: URL? = Bundle.main.bundlePath.contains("/AppTranslocation/")
        ? nil : Bundle.main.url(forResource: name, withExtension: nil)

    enum InstallError: Error, Equatable {
        /// The folder has a file with this name that is not a link to this app.
        case nameTaken
        case notWritable
    }

    /// Links to `script` from `folder`, which the user chose. Replaces an earlier link to the app,
    /// but nothing else.
    static func install(in folder: URL, script: URL) throws(InstallError) {
        let files = FileManager.default
        let link = folder.appending(path: name, directoryHint: .notDirectory)
        if (try? files.attributesOfItem(atPath: link.path)) != nil {
            guard let destination = try? files.destinationOfSymbolicLink(atPath: link.path),
                  destination.split(separator: "/").suffix(4) == script.path.split(separator: "/").suffix(4)
            else { throw .nameTaken }
            guard (try? files.removeItem(at: link)) != nil else { throw .notWritable }
        }
        guard (try? files.createSymbolicLink(at: link, withDestinationURL: script)) != nil else { throw .notWritable }
    }

    /// For the terminal: links to `script` from a folder every shell searches, which takes an
    /// administrator. Without `-f`, so it fails if there is a file with this name already.
    static func installCommand(script: String) -> String {
        "sudo mkdir -p /usr/local/bin && sudo ln -ns \(quoted(script)) /usr/local/bin/\(name)"
    }

    /// For a shell, with quotation marks only if it needs them.
    static func quoted(_ text: String) -> String {
        if text.wholeMatch(of: #/[A-Za-z0-9/._-]+/#) != nil { return text }
        return "'" + text.replacing("'", with: #"'\''"#) + "'"
    }
}
