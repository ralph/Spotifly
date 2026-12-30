//
//  CommandLineSettingsView.swift
//  Spotifly
//
//  The settings tab that sets up the `spotifly` command
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Three ways to the command: a link in a folder the listener picks, a line for the terminal where
/// that takes an administrator, and the full path without a link.
struct CommandLineSettingsView: View {
    @State private var isChoosingFolder = false
    @State private var message: Message?

    private enum Message {
        case success(LocalizedStringKey)
        case failure(LocalizedStringKey)
    }

    var body: some View {
        Form {
            Section {
                Text("cli.intro")
            }
            Section {
                if let script = CommandLineTool.script {
                    row("cli.folder", hint: "cli.folder.hint", button: "cli.folder.button") {
                        isChoosingFolder = true
                    }
                    row("cli.admin", hint: "cli.admin.hint", button: "cli.admin.button") {
                        copy(CommandLineTool.installCommand(script: script.path))
                    }
                    row("cli.direct", hint: "cli.direct.hint", button: "cli.direct.button") {
                        copy(CommandLineTool.quoted(script.path))
                    }
                } else {
                    label("cli.move_app", systemImage: "exclamationmark.triangle.fill", color: .orange)
                }
            } footer: {
                Text("cli.footer")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch message {
            case let .success(text):
                Section { label(text, systemImage: "checkmark.circle.fill", color: .green) }
            case let .failure(text):
                Section { label(text, systemImage: "exclamationmark.triangle.fill", color: .orange) }
            case nil:
                EmptyView()
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder], onCompletion: install)
        .fileDialogDefaultDirectory(URL(filePath: "/opt/homebrew/bin", directoryHint: .isDirectory))
        .fileDialogMessage(Text("cli.panel.message"))
        .fileDialogConfirmationLabel(Text("cli.panel.confirm"))
    }

    private func row(
        _ title: LocalizedStringKey, hint: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void,
    ) -> some View {
        LabeledContent {
            Button(button, action: action)
        } label: {
            Text(title)
            Text(hint)
        }
    }

    private func label(_ text: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(color)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = .success("cli.copied")
    }

    private func install(_ result: Result<URL, any Error>) {
        guard let folder = try? result.get(), let script = CommandLineTool.script else { return }
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        do {
            try CommandLineTool.install(in: folder, script: script)
            message = .success("cli.installed \(path)")
        } catch .nameTaken {
            message = .failure("cli.name_taken \(path)")
        } catch {
            message = .failure("cli.not_writable \(path)")
        }
    }
}
