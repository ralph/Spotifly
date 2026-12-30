//
//  PreferencesView.swift
//  Spotifly
//
//  The settings window: General, Playback, Shortcuts and Command Line, with the version at its foot
//

import SwiftUI

/// The redesign's settings window (`plans/done/redesign-settings.md`): only what the app acts on.
/// The handoff's offline cache, Dock and notification switches, volume levelling and Autoplay
/// have nothing behind them here, so they are not offered.
struct PreferencesView: View {
    var body: some View {
        // Each tab its own height, so the window fits the tab shown, as a settings window does.
        TabView {
            Tab("preferences.general", systemImage: "gearshape") {
                GeneralSettingsView()
                    .settingsPage(height: 290)
            }

            Tab("preferences.playback", systemImage: "speaker.wave.3") {
                PlaybackSettingsView()
                    .settingsPage(height: 330)
            }

            Tab("preferences.shortcuts", systemImage: "command") {
                ShortcutsSettingsView()
                    .settingsPage(height: 420)
            }

            Tab("preferences.command_line", systemImage: "terminal") {
                CommandLineSettingsView()
                    .settingsPage(height: 380)
            }
        }
    }
}

private extension View {
    /// A tab of the window: 600 pt wide, the height given, and the version at its foot.
    func settingsPage(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            frame(height: height)
            VersionFooter()
        }
        .frame(width: 600)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @AppStorage(AppearanceMode.storageKey) private var appearanceMode: AppearanceMode = .system

    var body: some View {
        Form {
            Picker("preferences.appearance", selection: Binding(
                get: { appearanceMode },
                set: { newValue in
                    appearanceMode = newValue
                    newValue.apply()
                },
            )) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.titleKey).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            WebAPISection()
        }
        .formStyle(.grouped)
    }
}

/// The listener's own Web API app, which search and the top tracks and artists run on once it
/// is connected (`WebAPIAccount`).
private struct WebAPISection: View {
    private let account = WebAPIAccount.shared
    @State private var clientId = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            if account.isSetUp {
                LabeledContent("webapi.client_id") {
                    Text(verbatim: account.tokens?.clientId ?? "")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("webapi.status") {
                    HStack {
                        // A dot and grey text, so the state does not read as a second button.
                        Image(systemName: "circle.fill")
                            .imageScale(.small)
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Text("webapi.connected")
                            .foregroundStyle(.secondary)
                        Button("webapi.sign_out") { account.signOut() }
                            .padding(.leading, 8)
                    }
                }
            } else {
                HStack {
                    TextField("webapi.client_id", text: $clientId, prompt: Text("webapi.client_id.prompt"))
                        .textContentType(.none)
                        .autocorrectionDisabled()
                    if account.isSigningIn {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("webapi.sign_in") {
                        Task { await account.signIn(clientId: clientId) }
                    }
                    .disabled(account.isSigningIn || WebAPIAccount.clientId(from: clientId) == nil)
                }
                Button("webapi.open_dashboard") { openURL(WebAPIAccount.dashboardURL) }
            }
            if let failure = account.failure {
                Text(verbatim: failure)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("webapi.section")
        } footer: {
            Text("webapi.footer")
        }
    }
}

// MARK: - Playback

/// What plays on this Mac: Spotify's Soloist, the only player, and its key.
private struct PlaybackSettingsView: View {
    var body: some View {
        Form {
            SoloistSection()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Spotify's Soloist as this Mac's player: the key, the download, and where it stands
/// (`SoloistEngine`), with the build it runs and how long that has left. Once set up, the key
/// shows as saved, never as itself, and Change opens the field again: a new key restarts
/// Soloist with it.
private struct SoloistSection: View {
    @AppStorage(SoloistEngine.setUpKey) private var isSetUp = false
    @State private var key = ""
    @State private var isChangingKey = false
    private let engine = SoloistEngine.shared

    var body: some View {
        Section {
            if isSetUp {
                LabeledContent("soloist.status") {
                    Text(statusText)
                        .foregroundStyle(isFailed ? .red : .secondary)
                }
            }
            if !editsKey {
                LabeledContent("soloist.key") {
                    HStack {
                        Text("soloist.key_saved")
                            .foregroundStyle(.secondary)
                        Button("soloist.edit_key") { isChangingKey = true }
                    }
                }
            } else {
                SecureField("soloist.key", text: $key)
                HStack {
                    Link("soloist.get_key", destination: URL(string: "https://developer.spotify.com/dashboard/soloist")!)
                    Spacer()
                    if isChangingKey {
                        Button("action.cancel") {
                            key = ""
                            isChangingKey = false
                        }
                    }
                    Button(isSetUp ? "soloist.change_key" : "soloist.use") {
                        let entered = key
                        key = ""
                        isChangingKey = false
                        Task { await engine.choose(key: entered) }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if isSetUp, let build = engine.build {
                LabeledContent("soloist.version") {
                    HStack {
                        if engine.isReinstalling {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(verbatim: build.version)
                            .foregroundStyle(.secondary)
                        Button("soloist.reinstall") {
                            Task { await engine.reinstall() }
                        }
                        .disabled(engine.isReinstalling || engine.status == .installing || engine.status == .starting)
                    }
                }
                if let reinstallError = engine.reinstallError {
                    Text(verbatim: reinstallError)
                        .foregroundStyle(.red)
                }
                LabeledContent("soloist.validity") {
                    Text("soloist.validity_value \(Self.daysLeft(until: build.expires)) \(build.expires.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary)
                }
            }
            if let deviceId = engine.readyDeviceId {
                QualityPicker()
                    .task(id: deviceId) { await engine.loadAudioQuality() }
            }
            if isSetUp {
                NormalizationPicker()
            }
        } header: {
            Text(verbatim: "Spotify Soloist")
        } footer: {
            Text("soloist.footer")
        }
    }

    /// "89 days": a build runs for 90 days, and Spotifly renews it in its last 30.
    private static func daysLeft(until expiry: Date) -> String {
        dayFormatter.string(from: Date(), to: max(expiry, Date())) ?? ""
    }

    private static let dayFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day]
        formatter.unitsStyle = .full
        return formatter
    }()

    /// The field shows until a key is set up, while the user changes it, and while Soloist has
    /// failed, since its errors ask for the key again.
    private var editsKey: Bool {
        !isSetUp || isChangingKey || isFailed
    }

    private var isFailed: Bool {
        if case .failed = engine.status {
            true
        } else {
            false
        }
    }

    private var statusText: String {
        switch engine.status {
        case .off: String(localized: "soloist.status.off")
        case .installing: String(localized: "soloist.status.installing")
        case .starting: String(localized: "soloist.status.starting")
        case .waitingForPairing: String(localized: "soloist.status.pairing")
        case .ready where PlayerModel.shared.isPlayingHere: String(localized: "soloist.status.playing")
        case .ready: String(localized: "soloist.status.ready")
        case let .failed(message): message
        }
    }
}

/// The quality Spotify streams to Soloist at. Spotify stores it for the device, as the phone's
/// Settings → Media quality does. Soloist takes it from the next song on, but keeps what it has
/// already loaded in a higher quality (`PlayingQuality`). Empty until read.
private struct QualityPicker: View {
    private let engine = SoloistEngine.shared

    var body: some View {
        Picker("soloist.quality", selection: Binding(
            get: { engine.audioQuality },
            set: { quality in
                guard let quality else { return }
                Task { await engine.setAudioQuality(quality) }
            },
        )) {
            ForEach(AudioQuality.allCases, id: \.self) { quality in
                Text(verbatim: quality.title).tag(Optional(quality))
            }
        }
        .disabled(engine.audioQuality == nil)
        Text(verbatim: engine.audioQualityError ?? String(localized: "soloist.quality.next_song"))
            .font(.caption)
            .foregroundStyle(engine.audioQualityError == nil ? .secondary : Color.red)
    }
}

/// Whether songs are brought to one loudness. A choice restarts Soloist (`restart()`).
private struct NormalizationPicker: View {
    private let engine = SoloistEngine.shared

    var body: some View {
        Picker("soloist.normalization", selection: Binding(
            get: { engine.volumeNormalization },
            set: { choice in Task { await engine.chooseVolumeNormalization(choice) } },
        )) {
            ForEach(VolumeNormalization.allCases, id: \.self) { choice in
                Text(verbatim: choice.title).tag(choice)
            }
        }
    }
}

// MARK: - Shortcuts

/// The app's shortcuts, read-only, from the table the menus bind (`AppShortcut`).
private struct ShortcutsSettingsView: View {
    var body: some View {
        Form {
            ForEach(AppShortcut.allCases, id: \.self) { shortcut in
                LabeledContent(shortcut.title) {
                    Text(verbatim: shortcut.glyphs)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Footer

/// The version and where the source lives, under every tab.
private struct VersionFooter: View {
    private var version: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(DeviceInfo.appVersion) (\(build))"
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "\(String(localized: "app.name")) \(version)")
            Text("metadata.separator")
            Link(destination: URL(string: "https://github.com/ralph/Spotifly")!) {
                Text(verbatim: "github.com/ralph/Spotifly")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.vertical, 10)
    }
}
