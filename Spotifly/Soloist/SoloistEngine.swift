//
//  SoloistEngine.swift
//  Spotifly
//
//  Runs Spotify's Soloist as this Mac's player, and says whether it is ready
//

import Darwin
import Foundation

/// Spotify's Soloist, run as a child process, is this Mac's player, once the user has set it up
/// with a key. There is no other: nothing plays on this Mac without it.
///
/// Soloist is a Spotify Connect receiver that plays with Spotify's own engine and needs no audio
/// keys. Spotifly starts it, and controls it like any other Connect device: plays and commands
/// go over connect-state, and what it plays, and whether it is active, comes back in the
/// cluster. Its loopback WebSocket says what the cluster cannot, whether it is paired, and
/// takes the one command Connect cannot send in time: play after a restart (`chooseOutput`).
/// Spotifly's own Connect device registers hidden (`SpotifyPlayer.initialize`), so the account
/// sees one device for this Mac, named `deviceName`.
///
/// `plans/done/soloist-playback.md` has the research behind it.
@MainActor
@Observable
final class SoloistEngine {
    static let shared = SoloistEngine()

    enum Status: Equatable {
        case off
        case installing
        case starting
        /// Running, and waiting to be picked once in an official Spotify app.
        case waitingForPairing
        case ready
        case failed(String)
    }

    private(set) var status: Status = .off

    /// Soloist's Connect device id, which the cluster lists it by.
    private(set) var deviceId: String?

    /// The build that runs, or ran last: its version and when it expires.
    private(set) var build = SoloistInstaller.current(in: SoloistEngine.root)

    /// While `reinstall()` downloads, and why its last download failed.
    private(set) var isReinstalling = false
    private(set) var reinstallError: String?

    /// The quality Spotify streams to Soloist at, once read, and why the last change failed.
    /// Spotify stores it for the device (`PlaybackSettings`), so the phone can change it too.
    private(set) var audioQuality: AudioQuality?
    private(set) var audioQualityError: String?

    /// The quality the current song plays at, whatever the setting says.
    private(set) var playingQuality: PlayingQuality?

    /// The name the account's device lists show for this Mac.
    static let deviceName = "Spotifly"

    /// The `UserDefaults` key that records whether the user set Soloist up. Its stored name stays
    /// as it is, so a Mac set up under it stays set up.
    nonisolated static let setUpKey = "soloistEngine"

    nonisolated static var isSetUp: Bool {
        UserDefaults.standard.bool(forKey: setUpKey)
    }

    /// The device to play on: Soloist, while it is set up and ready.
    var readyDeviceId: String? {
        status == .ready ? deviceId : nil
    }

    /// The CoreAudio UID of the device Soloist plays on, or nil for the system output, which
    /// Soloist follows by itself. `plans/done/choose-the-output-device.md` has the probes.
    private(set) var outputDevice = UserDefaults.standard.string(forKey: outputDeviceKey)

    nonisolated static let outputDeviceKey = "soloistOutputDevice"

    /// Whether Soloist takes the output device for itself while it plays (CoreAudio's hog mode).
    /// Measured with 2.1.1.4 on 2026-12-22: it lets go on pause, and keeps the device from song to
    /// song. Where that device is the system output, macOS makes another one the system output
    /// for as long, and Soloist stays where it is.
    private(set) var isOutputExclusive = UserDefaults.standard.bool(forKey: exclusiveOutputKey)

    nonisolated static let exclusiveOutputKey = "soloistExclusiveOutput"

    private(set) var volumeNormalization = VolumeNormalization.stored

    /// Soloist's volume in percent, as it last reported it. It does not remember it itself: 2.1
    /// starts at 40 every time, unless it is told otherwise.
    private var volume = UserDefaults.standard.object(forKey: volumeKey) as? Int

    nonisolated static let volumeKey = "soloistVolume"

    private var process: Process?
    private var socket: URLSessionWebSocketTask?
    private var isStarting = false
    private var restartsInARow = 0
    /// Set by a restart with other options while Soloist played, until it plays again.
    private var playsOnWhenReady = false
    /// Whether Soloist plays, by its own word: Spotify's cluster says so a second or two later.
    private var isPlaying = false
    private var watchesOutputs = false
    /// Counts the stops, so a start that has not launched its process yet gives up after one.
    private var stops = 0

    private init() {}

    // MARK: - Files

    /// Private to this user: Soloist writes its stored login readable by everyone (probe 4 of
    /// the plan), so the folder above it is what keeps others out.
    private static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Spotifly/Soloist")
    }

    private static var data: URL {
        root.appending(path: "data")
    }

    private static func makePrivateDirectories() throws {
        for directory in [root, data, root.appending(path: "cache")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }

    // MARK: - Setting it up

    /// Stores the key, sets Soloist up, and starts it, again if it was running: a changed key
    /// takes effect only at a start. The key goes to Soloist as it starts, so the one running
    /// is stopped first.
    func choose(key: String) async {
        do {
            try KeychainManager.saveSoloistKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        UserDefaults.standard.set(true, forKey: Self.setUpKey)
        restartsInARow = 0
        await stop()
        await startToEnd()
        await start()
    }

    /// Starts Soloist for the account that signed in. One a logout stopped as it was being
    /// downloaded ends first; it gives up.
    func startForSignIn() async {
        await startToEnd()
        await start()
    }

    /// Starts Soloist if it is set up and not running: installs or renews the build first.
    private func start() async {
        #if DEBUG
            // The demo's Soloist only looks ready (`showDemo`); the real one would play for the account.
            if DemoLibrary.isOn { return }
        #endif
        guard Self.isSetUp, process == nil, !isStarting else { return }
        guard let key = KeychainManager.loadSoloistKey(), !key.isEmpty else {
            status = .failed(String(localized: "soloist.error.no_key"))
            return
        }
        isStarting = true
        defer { isStarting = false }
        let stopsBefore = stops

        do {
            try Self.makePrivateDirectories()
            let build = try await currentBuild()
            self.build = build
            let executable = SoloistInstaller.executable(of: build, in: Self.root)
            guard await SoloistInstaller.isSpotifys(executable) else {
                throw SoloistInstaller.Failure.notSpotifys
            }
            guard stops == stopsBefore else { throw CancellationError() }
            status = .starting
            await stopLeftoverChild()
            watchOutputs()
            if Self.isGone(outputDevice, from: AudioOutputs.shared.devices) {
                forgetOutputDevice()
            }
            try await hand(key, to: executable)
            guard stops == stopsBefore else { throw CancellationError() }
            try launch(executable, key: key)
            try await connectSocket()
        } catch is CancellationError {
            // Stopped meanwhile, by a logout, a quit or a new key, or ended on its own. The status
            // either set stands.
            debugLog("Soloist", "Start given up")
        } catch {
            debugLog("Soloist", "Start failed: \(error)")
            await stop()
            status = .failed(error.localizedDescription)
        }
    }

    /// The build to run: the recorded one while it is usable, renewed in its last 30 days. One
    /// that expired or is older than `SoloistBuild.minimumVersion` is replaced first.
    private func currentBuild() async throws -> SoloistBuild {
        let now = Date()
        if let build = SoloistInstaller.current(in: Self.root), build.isUsable(at: now),
           FileManager.default.fileExists(atPath: SoloistInstaller.executable(of: build, in: Self.root).path)
        {
            guard build.isDue(at: now) else { return build }
            // A failed renewal leaves the old build running until the next launch tries again.
            status = .installing
            guard let fresh = try? await SoloistInstaller.install(into: Self.root) else { return build }
            SoloistInstaller.removeBuilds(in: Self.root, except: fresh)
            return fresh
        }
        status = .installing
        let fresh = try await SoloistInstaller.install(into: Self.root)
        SoloistInstaller.removeBuilds(in: Self.root, except: fresh)
        return fresh
    }

    // MARK: - The process

    /// Gives Soloist the key on standard input, which it keeps scrambled in its data directory.
    /// As an argument, `ps` would show it to every local user. At every start, since the keychain's
    /// key is the one that counts, and a logout deletes the directory.
    private func hand(_ key: String, to executable: URL) async throws {
        let saved = try await SoloistInstaller.run(
            executable, ["setup-api-key", "-D", Self.data.path], input: key + "\n",
        )
        guard saved.status == 0 else { throw SoloistInstaller.Failure.keyNotSaved }
    }

    private func launch(_ executable: URL, key: String) throws {
        try? FileManager.default.removeItem(at: Self.data.appending(path: "ws.port"))

        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-n", Self.deviceName,
            "-D", Self.data.path,
            "-C", Self.root.appending(path: "cache").path,
            "-z", "512",
            "-w", "127.0.0.1:0",
            "--volume-normalization", volumeNormalization.rawValue,
        ] + Self.outputArguments(outputDevice) + Self.volumeArguments(volume)
            + (isOutputExclusive ? ["--exclusive"] : [])
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        // Its log names the account and the track; the key is taken out in case it names that too.
        // At end of file the handler would be called again and again with nothing, so it goes.
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                debugLog("Soloist", line.replacingOccurrences(of: key, with: "<key>"))
            }
        }
        process.terminationHandler = { process in
            let (pid, status) = (process.processIdentifier, process.terminationStatus)
            Task { @MainActor in SoloistEngine.shared.processEnded(pid: pid, status: status) }
        }

        try process.run()
        self.process = process
        debugLog("Soloist", "Started pid \(process.processIdentifier)")
    }

    /// Restarts a child that ended on its own; one `stop()` ended is no longer `process`. Exit
    /// code 10 means the build expired, which a fresh download fixes.
    private func processEnded(pid: Int32, status exitStatus: Int32) {
        debugLog("Soloist", "Exited with status \(exitStatus)")
        guard process?.processIdentifier == pid else { return }
        process = nil
        socket?.cancel()
        socket = nil

        if exitStatus == 10 {
            SoloistInstaller.forget(in: Self.root)
            build = nil
        }
        restartsInARow += 1
        guard restartsInARow <= 5 else {
            status = .failed(String(localized: "soloist.error.keeps_stopping"))
            return
        }
        status = .starting
        Task {
            try? await Task.sleep(for: .seconds(2))
            await start()
        }
    }

    /// Stops the child: on quit (`AppDelegate`), on logout (`forgetLogin`), when the user enters
    /// a key, and when a start fails. A moment to leave Spotify Connect cleanly, then it goes
    /// regardless. A crash of the app leaves it running, and the next start stops it
    /// (`stopLeftoverChild`).
    func stop() async {
        stops += 1
        socket?.cancel()
        socket = nil
        playsOnWhenReady = false
        isPlaying = false
        playingQuality = nil
        guard let process else { return }
        self.process = nil
        await Self.end(process.processIdentifier)
    }

    /// Ends a Soloist and waits until it is gone: it locks the data directory until then, and
    /// `setup-api-key` fails on a locked one.
    private static func end(_ pid: Int32) async {
        for signal in [SIGTERM, SIGKILL] {
            guard kill(pid, signal) == 0 else { return }
            for _ in 0 ..< 20 where kill(pid, 0) == 0 {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Stops the child and deletes its data, the stored login with it: on logout, so the next
    /// account does not play through a Soloist still paired to this one. The key and the
    /// build stay; the next start pairs anew.
    func forgetLogin() async {
        await stop()
        for directory in [Self.data, Self.root.appending(path: "cache")] {
            try? FileManager.default.removeItem(at: directory)
        }
        deviceId = nil
        audioQuality = nil
        audioQualityError = nil
        restartsInARow = 0
        status = .off
    }

    /// Downloads the current build again and restarts Soloist with it, deleting every other
    /// build: for a build that misbehaves, or to renew before Spotifly would on its own. The
    /// download comes first, so a failed one leaves the running build as it was.
    func reinstall() async {
        guard !isReinstalling else { return }
        isReinstalling = true
        defer { isReinstalling = false }
        reinstallError = nil
        do {
            let fresh = try await SoloistInstaller.install(into: Self.root)
            await stop()
            SoloistInstaller.removeBuilds(in: Self.root, except: fresh)
            build = fresh
            restartsInARow = 0
            await start()
        } catch {
            debugLog("Soloist", "Download again failed: \(error)")
            reinstallError = error.localizedDescription
        }
    }

    // MARK: - Streaming quality

    /// Reads the quality Spotify has stored for Soloist. An answer that arrives after the user
    /// changed it is dropped: the change is newer.
    func loadAudioQuality() async {
        guard let deviceId else { return }
        let before = audioQuality
        do {
            let stored = try await SpclientAPI().audioQuality(deviceId: deviceId)
            if audioQuality == before {
                audioQuality = stored
                audioQualityError = nil
            }
        } catch {
            debugLog("Soloist", "Reading the streaming quality failed: \(error)")
            if audioQuality == nil {
                audioQualityError = String(localized: "soloist.quality.unreadable")
            }
        }
    }

    /// Stores a new quality for Soloist. The picker shows it at once, and the one before again
    /// if Spotify does not take it.
    func setAudioQuality(_ quality: AudioQuality) async {
        guard let deviceId else { return }
        let previous = audioQuality
        audioQuality = quality
        audioQualityError = nil
        do {
            try await SpclientAPI().setAudioQuality(quality, deviceId: deviceId)
        } catch {
            debugLog("Soloist", "Setting the streaming quality failed: \(error)")
            if audioQuality == quality {
                audioQuality = previous
            }
            audioQualityError = String(localized: "soloist.quality.failed")
        }
    }

    /// A child left over from a run of the app that did not stop it: Soloist refuses to share
    /// its data directory, so it would block this start.
    private func stopLeftoverChild() async {
        guard let text = try? String(contentsOf: Self.data.appending(path: "soloist.pid"), encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else { return }
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        guard length > 0, String(decoding: path.prefix(Int(length)), as: UTF8.self).hasPrefix(Self.root.path)
        else { return }
        debugLog("Soloist", "Stopping leftover pid \(pid)")
        await Self.end(pid)
    }

    // MARK: - The socket

    /// Waits for the port Soloist writes once it listens, while the child still runs.
    private func connectSocket() async throws {
        let portFile = Self.data.appending(path: "ws.port")
        var port: Int?
        for _ in 0 ..< 100 where process != nil {
            if let text = try? String(contentsOf: portFile, encoding: .utf8) {
                port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
                if port != nil {
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        // It ended, and `processEnded` has said so.
        guard process != nil else { throw CancellationError() }
        guard let port, let url = URL(string: "ws://127.0.0.1:\(port)") else {
            throw SoloistInstaller.Failure.unpack
        }
        deviceId = try? String(contentsOf: Self.data.appending(path: ".device_id"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.maximumMessageSize = 4 * 1024 * 1024
        socket.resume()
        self.socket = socket
        Task { await listen(to: socket) }
    }

    private func listen(to socket: URLSessionWebSocketTask) async {
        while let message = try? await socket.receive() {
            guard case let .string(text) = message,
                  let event = try? JSONDecoder().decode(SoloistEvent.self, from: Data(text.utf8))
            else { continue }
            apply(event)
        }
        debugLog("Soloist", "Socket closed")
    }

    func apply(_ event: SoloistEvent) {
        if let quality = event.audioQuality, quality != playingQuality {
            playingQuality = quality
        }
        if let plays = event.plays {
            isPlaying = plays
            if plays {
                playsOnWhenReady = false
            }
        }
        if let reported = event.volume, reported != volume {
            volume = reported
            UserDefaults.standard.set(reported, forKey: Self.volumeKey)
        }
        guard let loggedIn = event.loggedIn else { return }
        status = loggedIn ? .ready : .waitingForPairing
        if loggedIn {
            restartsInARow = 0
        }
        if loggedIn, playsOnWhenReady {
            playOn()
        }
    }

    /// Plays what Soloist restored, as `soloist ctl play` does. A restarted Soloist keeps the
    /// track and the position but is no longer the active device, and Spotify does not list
    /// the new process for a second or two, so a transfer fails; this local command does not
    /// (probe 4 of `plans/done/choose-the-output-device.md`).
    private func playOn() {
        guard let socket else { return }
        Task {
            do {
                try await socket.send(.string(#"{"type":"command","command":"play"}"#))
            } catch {
                debugLog("Soloist", "Playing on after the restart failed: \(error)")
            }
        }
    }

    #if DEBUG
        /// `DemoLibrary`'s Soloist: ready under the device id its device list names as this Mac,
        /// without running.
        func showDemo(deviceId: String) {
            self.deviceId = deviceId
            status = .ready
        }
    #endif

    // MARK: - Output device

    /// Plays on another device, or on the system output for nil.
    func chooseOutput(_ uid: String?) async {
        #if DEBUG
            if DemoLibrary.isOn { return }
        #endif
        guard uid != outputDevice else { return }
        outputDevice = uid
        UserDefaults.standard.set(uid, forKey: Self.outputDeviceKey)
        debugLog("Soloist", "Output: \(uid ?? "system output")")
        await restart()
    }

    func setOutputExclusive(_ isExclusive: Bool) async {
        guard isExclusive != isOutputExclusive else { return }
        isOutputExclusive = isExclusive
        UserDefaults.standard.set(isExclusive, forKey: Self.exclusiveOutputKey)
        debugLog("Soloist", "Exclusive output: \(isExclusive)")
        await restart()
    }

    func chooseVolumeNormalization(_ choice: VolumeNormalization) async {
        guard choice != volumeNormalization else { return }
        volumeNormalization = choice
        UserDefaults.standard.set(choice.rawValue, forKey: VolumeNormalization.key)
        debugLog("Soloist", "Volume normalization: \(choice.rawValue)")
        await restart()
    }

    /// Soloist reads its options only as it starts, so for a changed one a running Soloist starts
    /// again at once, and plays on if it was playing.
    private func restart() async {
        // A start in progress, an earlier choice's included, would fail if its process were
        // stopped under it; once it is done, this one restarts with the latest choice.
        await startToEnd()
        guard process != nil else { return }
        // Another change just before this one may have left it still to play on.
        let playsOn = playsOnWhenReady || isPlaying
        await stop()
        playsOnWhenReady = playsOn
        await start()
    }

    /// Waits for a start in progress.
    private func startToEnd() async {
        while isStarting {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func forgetOutputDevice() {
        debugLog("Soloist", "Output \(outputDevice ?? "") is gone, playing on the system output")
        outputDevice = nil
        UserDefaults.standard.removeObject(forKey: Self.outputDeviceKey)
    }

    /// A chosen device that goes away is forgotten, and Soloist moves to the system output.
    private func watchOutputs() {
        guard !watchesOutputs else { return }
        watchesOutputs = true
        Task {
            for await devices in Observations({ AudioOutputs.shared.devices }) {
                if Self.isGone(outputDevice, from: devices) {
                    await chooseOutput(nil)
                }
            }
        }
    }

    nonisolated static func isGone(_ uid: String?, from devices: [AudioOutput]) -> Bool {
        guard let uid else { return false }
        return !devices.contains { $0.uid == uid }
    }

    nonisolated static func outputArguments(_ uid: String?) -> [String] {
        uid.map { ["-d", $0] } ?? []
    }

    nonisolated static func volumeArguments(_ volume: Int?) -> [String] {
        volume.map { ["-i", String($0)] } ?? []
    }
}

/// The parts of Soloist's socket messages the engine reads: `auth_state` says whether it is
/// paired, `playback_state`, sent on every change, whether it plays, at what quality and how
/// loud, and `volume_changed` the volume alone.
nonisolated struct SoloistEvent: Decodable, Equatable {
    var loggedIn: Bool?
    var status: String?
    var isActive: Bool?
    var audioQuality: PlayingQuality?
    var volume: Int?

    enum CodingKeys: String, CodingKey {
        case status
        case isActive = "is_active"
        case loggedIn = "logged_in"
        case audioQuality = "audio_quality"
        case volume
    }

    /// Whether Soloist plays. It also mirrors what another device plays, as the inactive one.
    var plays: Bool? {
        guard let status, let isActive else { return nil }
        return isActive && ["playing", "buffering"].contains(status)
    }
}
