//
//  Launcher.swift
//  Spotifly
//
//  Where the process starts, as the app or as its command-line tool.
//

import Foundation
import SwiftUI

/// The executable is both the app and the `spotifly` command: with a command as its first argument
/// it answers in the terminal, otherwise it is the app. One executable for both, so they are one
/// version and need one signature.
@main
enum Launcher {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard isCommand(arguments) else {
            SpotiflyApp.main()
            return
        }
        // Through a symbolic link, the executable does not belong to any app.
        guard Bundle.main.bundleIdentifier != nil else {
            fputs("spotifly: Link to Spotifly.app/Contents/Resources/spotifly instead of the executable\n", stderr)
            exit(EX_USAGE)
        }
        exit(ToolClient.run(arguments))
    }

    /// Options with a single dash, such as `-AppleLanguages`, come from macOS and Xcode and are for
    /// the app. All else is for the command, so a mistyped word does not open the window.
    nonisolated static func isCommand(_ arguments: [String]) -> Bool {
        guard let first = arguments.first else { return false }
        return !first.hasPrefix("-") || first.hasPrefix("--") || first == "-h"
    }
}
