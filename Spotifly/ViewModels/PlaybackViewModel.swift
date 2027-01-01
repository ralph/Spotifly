//
//  PlaybackViewModel.swift
//  Spotifly
//
//  Created by Ralph von der Heyden on 30.12.25.
//

import Combine
import MediaPlayer
import SwiftUI

// MARK: - Playback View Model

@MainActor
@Observable
final class PlaybackViewModel {
    /// Shared singleton instance - ensures only one timer runs
    static let shared = PlaybackViewModel()

    /// What the player last published.
    private let player = PlayerModel.shared

    /// The session's store, for reading the current track's metadata; see `attach`.
    private weak var store: AppStore?

    /// What ⌘L's favorite toggle goes through. Weak like the store, so a logout does not keep
    /// the old account's service and store alive in this process-wide model.
    private weak var trackService: TrackService?

    /// Set when a play request arrived with nowhere to serve it: Soloist, which plays for this
    /// Mac, is not set up, and no other device is active. The view presents the alert that
    /// opens Settings on this.
    var needsSoloist = false

    var isLoading = false

    /// What the bar shows of the player's playback: its last report that had any, stopped if
    /// a later one had none. A nil report keeps the track, for a failed load or another device
    /// taking over, and with it the options it played with, which reading `player.playback`
    /// lost.
    ///
    /// A copy, deliberately, written in the same call as the position anchor
    /// (`handlePlaybackStateUpdate`) and cleared with it (`clearPlaybackState`): read from
    /// `player.playback` instead, it would change at the player model's `apply`, one
    /// `Observations` delivery before the anchor, and a frame drawn in between runs a paused
    /// anchor on or stops a playing one. It holds no position, so a report that only moves the
    /// position is an equal write, which the lists that mark the playing row do not hear; a
    /// pause, a change of shuffle or a length arriving still reach them, once each.
    private var shown: ShownPlayback?

    private struct ShownPlayback: Equatable {
        var trackUri: String
        /// `trackUri`'s id, parsed once with the report rather than on each read.
        var trackId: String?
        /// Whether the active device plays, as the cluster reports it; Soloist is one like any
        /// other.
        var isPlaying: Bool
        /// Zero until the cluster reports this track's length, and never the previous track's:
        /// a report that names none keeps the one this track had, or none on a new track.
        /// `clampedToTrack` and `positionAnchor(forPosition:takenAt:)` rely on it.
        var durationMs: UInt32
        var shuffle: Bool
        var repeatMode: RepeatMode
        /// See `PlaybackState.canSkipNext`.
        var canSkipNext: Bool
        /// See `PlaybackState.canShuffle`.
        var canShuffle: Bool
        /// See `PlaybackState.canRepeat`.
        var canRepeat: Bool
    }

    var isPlaying: Bool {
        shown?.isPlaying ?? false
    }

    var currentTrackUri: String? {
        shown?.trackUri
    }

    /// The error the now-playing bar shows in place of the track's title. Views set it too,
    /// for favorite and playlist failures. It clears itself after five seconds, here rather
    /// than in the bar, because the bar is not always mounted: with the window closed, media
    /// keys and ⌘L still reach this model, and an error from then must not greet its reopening.
    var errorMessage: String? {
        didSet {
            guard let errorMessage, errorMessage != oldValue else { return }
            errorMessageExpired = false
            // A caption changing in place is not announced by itself.
            AccessibilityNotification.Announcement(errorMessage).post()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.errorMessage == errorMessage else { return }
                if isErrorMessageHeld {
                    errorMessageExpired = true
                } else {
                    self.errorMessage = nil
                }
            }
        }
    }

    /// Set by the bar while the pointer is on the error. The bar cuts off what does not fit,
    /// and the error is read in full by pointing at it, so it stays past its five seconds
    /// until the pointer leaves.
    var isErrorMessageHeld = false {
        didSet {
            if !isErrorMessageHeld, errorMessageExpired {
                errorMessage = nil
            }
        }
    }

    /// Whether the error's five seconds ran out while it was held.
    private var errorMessageExpired = false

    /// Length of the current track, as the cluster reports it; see `ShownPlayback.durationMs`.
    /// The position that goes with it is derived from the anchor rather than stored alongside;
    /// see `interpolatedPositionMs`.
    private var trackDurationMs: UInt32 {
        shown?.durationMs ?? 0
    }

    /// What the bar's slider shows: the active device's volume, Soloist's while it plays for
    /// this Mac, which keeps its own. Nothing while no device is active.
    ///
    /// Read from the player model, not kept: a copy kept up by the window's `onChange`s went
    /// stale in the mini player, which has none, and showed one device's volume while moving
    /// the other's. A drag shows its own value until the device reports that, or 2 s later.
    var sliderVolume: Double {
        guard let deviceId = player.activeDeviceId else { return 0 }
        if let dragged = draggedVolume, dragged.deviceId == deviceId {
            return dragged.volume
        }
        // Unknown only while the device list has not caught up with the active id.
        return player.activeDevice?.volumePercent.map { Double($0) / 100 } ?? 0
    }

    /// Whether the slider moves nothing: no device is active, or the active one refuses volume
    /// changes. An iPhone says so, as iOS will not let one app set system volume for another.
    var sliderRefused: Bool {
        player.activeDevice?.disableVolume ?? true
    }

    /// Moves the active device's volume, which is what the slider shows.
    func setVolumeFromSlider(_ newVolume: Double) {
        guard let deviceId = player.activeDeviceId, !sliderRefused else { return }
        showVolume(newVolume, of: deviceId)
        volumeSubject.send(newVolume)
    }

    /// Shows a volume on its way to the device, until the device reports it. Its reports of the
    /// volumes before, sent a moment earlier in the same drag, do not end it, or the slider jumps
    /// back and a quick second ⌘↑ steps from the old volume. After 2 s the device's own counts.
    private func showVolume(_ volume: Double, of deviceId: String) {
        draggedVolume = DraggedVolume(deviceId: deviceId, volume: volume)
        draggedVolumeExpiry?.cancel()
        draggedVolumeExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.draggedVolume = nil
        }
    }

    /// Moves what the slider shows by `delta`, held to 0–1, as ⌘↑ and ⌘↓ do. A step at either
    /// end sends nothing.
    func stepVolume(by delta: Double) {
        let stepped = min(1, max(0, sliderVolume + delta))
        guard stepped != sliderVolume else { return }
        setVolumeFromSlider(stepped)
    }

    /// A drag of the active device's volume, which the slider shows ahead of the device's report.
    private struct DraggedVolume {
        let deviceId: String
        let volume: Double

        var percent: Int {
            Int((volume * 100).rounded())
        }
    }

    private var draggedVolume: DraggedVolume?
    private var draggedVolumeExpiry: Task<Void, Never>?

    var isShuffleEnabled: Bool {
        shown?.shuffle ?? false
    }

    var repeatMode: RepeatMode {
        shown?.repeatMode ?? .off
    }

    /// Whether the client has completed at least one usable initialization: the session that
    /// controls playback, wherever it plays. This stays true through transient disconnects,
    /// because `LibrespotClient` recovers from those itself.
    private(set) var isInitialized = false

    /// Whether the session is up, and with it the cluster that reports the playback shown.
    private var isConnectionReady = false

    /// Whether the displayed position runs on. It arrives over the session, from whichever
    /// device plays, and holds while the session is down.
    private var positionRuns: Bool {
        isPlaying && isConnectionReady
    }

    private var lastAlbumArtURL: String?
    /// The active device's volume changes, debounced on their way to it
    private let volumeSubject = PassthroughSubject<Double, Never>()
    /// Subscription for the debounced volume
    private var volumeSubscription: AnyCancellable?
    /// Subject for debouncing seek requests
    private let seekSubject = PassthroughSubject<UInt32, Never>()
    /// Subscription for debounced seek operations
    private var seekSubscription: AnyCancellable?
    /// The in-flight initialization or restart, so concurrent callers coalesce onto one
    private var initializationTask: Task<Void, Never>?

    /// Bumped when a logout invalidates whatever the player lifecycle is doing. Mirrors
    /// the client's own lifecycle generation: an initialization already inside
    /// `SpotifyPlayer.initialize` is not cancelled, so it has to be caught on the way out
    /// instead.
    private var lifecycleGeneration: UInt64 = 0

    /// True while a logout teardown is running. Suppresses the readiness adoption below: a
    /// snapshot published before the client's connection state catches up would mark the player
    /// initialized again, and the disconnected snapshots that follow deliberately do not
    /// clear that flag — so the next account would skip initialization entirely.
    private var isLoggingOut = false

    /// The logout teardown in flight, if any. Later callers await it rather than starting a
    /// second one — two would each reset `isLoggingOut` on their own way out, so the first
    /// to finish would reopen the door while the other was still tearing down.
    private var logoutTask: Task<Void, Never>?

    private init() {
        observePlayer()
        setupVolumeSubscription()
        setupSeekSubscription()
        setupRemoteCommandCenter()
        observeSystemSleep()

        // Set initial Now Playing info to claim media controls
        var initialInfo: [String: Any] = [:]
        initialInfo[MPMediaItemPropertyTitle] = Self.unresolvedTrackTitle
        initialInfo[MPNowPlayingInfoPropertyPlaybackRate] = 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = initialInfo
    }

    /// Tears down and rebuilds the player even if it is already initialized.
    /// Used by the manual connection retry and by the wake fallback when the client has no
    /// session to reconnect.
    func forceReinitialize() async {
        await runInitialization(force: true)
    }

    /// Initializes the player unless it is already up.
    func initializeIfNeeded() async {
        await runInitialization(force: false)
    }

    /// Tears the streaming session down on logout, and forgets what it played: every way out
    /// of the account comes through here (`AuthViewModel.logout`), a revoked grant as well as
    /// Log Out.
    ///
    /// Deliberately does not wait for an initialization that may be in flight. Waiting would
    /// hang the logout behind a stalled network setup, and it is not needed: `shutdown()`
    /// raises the teardown flag before it touches Spirc, and an initialization finishing
    /// afterwards sees that flag and clears what it built instead of publishing it.
    ///
    /// Ordering against a *replacement* session is the caller's job — it awaits this before
    /// clearing the auth state, so no login can start a rebuild until this has returned.
    func shutdownForLogout() async {
        // Invalidate an initialization in flight without waiting for it and without
        // cancelling it. Waiting would hang the logout behind a stalled network setup. The run
        // is left in place so a replacement login still serializes behind it — it just no
        // longer owns the outcome, and tears down whatever it built once it notices the
        // generation moved.
        if let existing = logoutTask {
            await existing.value
            return
        }

        let task = Task { @MainActor in
            lifecycleGeneration &+= 1
            isInitialized = false
            isLoggingOut = true
            defer { isLoggingOut = false }

            await endSession()
        }
        logoutTask = task
        await task.value
        logoutTask = nil
    }

    /// Serializes every initialization and restart through one in-flight task.
    ///
    /// `@MainActor` stops two of these running *simultaneously*, but not from
    /// *overlapping*: every `await` is a suspension point where another caller can enter,
    /// and `SpotifyPlayer.initialize` tears the session down before rebuilding it. Two
    /// overlapping calls can therefore interleave one call's teardown with the other's
    /// rebuild, which is how this view model ends up holding state belonging to a session
    /// that has already been replaced.
    ///
    /// Late callers await the in-flight run instead of starting a competing one. That also
    /// coalesces concurrent explicit rebuild requests, for which one rebuild is the correct
    /// response.
    private func runInitialization(force: Bool) async {
        // Nothing may build a player while one is being torn down. The view is still mounted
        // during a logout, so a playback action or a startup task can land here — and it
        // would capture the already-bumped lifecycle generation, so the stale-run check
        // would wave it through while `LibrespotClient.initialize` clears its own shutdown
        // flag on the way in, re-announcing the account that just logged out.
        guard !isLoggingOut else { return }

        // Wait out whatever is in flight, then decide again. Coalescing onto it and
        // returning is right when it was a healthy initialization — but it may equally have
        // been a run for an account that has since logged out, and that one leaves the work
        // undone. `isInitialized` distinguishes the two.
        let generationBeforeWaiting = lifecycleGeneration
        var waitedForAnother = false
        while let existing = initializationTask {
            await existing.value
            if initializationTask == existing {
                initializationTask = nil
            }
            waitedForAnother = true
        }

        // A run we waited for that left a healthy player has already served this caller,
        // forced or not: what a forced rebuild asks for is a working session, and tearing
        // the fresh one down to build another would be pure destruction.
        if waitedForAnother, isInitialized {
            return
        }

        // A logout can land while this caller is suspended above. Its access token belongs
        // to the account that just left, so building with it would put that account straight
        // back on Spotify Connect — and the lifecycle check inside `performInitialization`
        // would not catch it, because by then the bumped generation is the current one.
        guard generationBeforeWaiting == lifecycleGeneration, force || !isInitialized else { return }

        let task = Task { @MainActor in
            await performInitialization()
        }
        initializationTask = task
        await task.value
        // Only clear the slot while it is still ours: a logout drops the handle, and a
        // replacement login may already have installed its own by the time this resumes.
        if initializationTask == task {
            initializationTask = nil
        }
    }

    private func performInitialization() async {
        // We are about to tear the session down, so nothing is initialized until the
        // rebuild proves otherwise. Matters when initialize() throws on a restart.
        isInitialized = false
        isLoading = true
        // Cleared before the rebuild, not after: the new session can report a track while it
        // is being built, such as another device's paused one, and the player model passes on
        // changes only, so a later reset would erase it for good.
        clearPlaybackState()
        let generation = lifecycleGeneration
        do {
            try await SpotifyPlayer.initialize()

            // The client publishes the connected session before it returns, so this reads
            // what it built. A session that dropped since leaves the flag false, so the next
            // caller retries, and the client's recovery is adopted if it gets there first
            // (`adoptConnectedSession`).
            isInitialized = LibrespotClient.shared.currentConnectionState?.sessionConnected == true
            if isInitialized {
                errorMessage = nil
            } else {
                debugLog("PlaybackViewModel", "Session dropped before initialization returned")
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        // Checked on both paths on purpose. `LibrespotClient.initialize` clears its own
        // shutdown flag on the way in, so an initialization that overlapped a logout can
        // bring a session up for an account that is gone. The client notices that itself
        // only when its generation moved before it finished — and then it throws, which is
        // why the failure path has to be checked too. A logout landing after its last check
        // leaves a live session behind, and only this view model knows one happened.
        if generation != lifecycleGeneration {
            debugLog("PlaybackViewModel", "Initialization outlived a logout — tearing it back down")
            await endSession()
            isInitialized = false
            errorMessage = nil
        }
        isLoading = false
    }

    /// Takes this Mac off Spotify Connect and forgets what the session played, which belongs
    /// to an account that is leaving.
    ///
    /// Forgets after the teardown, whose last report has no playback: a report still on its
    /// way would otherwise put the track back, and one without playback keeps it.
    private func endSession() async {
        await LibrespotClient.shared.shutdownAndCleanup()
        clearPlaybackState()
    }

    /// Forgets the track: publishes the stopped rate before clearing the URI, then removes
    /// the old track's metadata.
    private func clearPlaybackState() {
        shown?.isPlaying = false
        updateNowPlayingPosition()
        shown = nil
        updateNowPlayingInfo()
        anchorPosition(0)
    }

    /// The device a play goes to.
    ///
    /// Soloist plays for this Mac, so a ready Soloist takes every play, even while a phone is
    /// active. Until it is ready, an active device serves the request, so a phone still plays
    /// while Soloist starts. Only when neither exists is there anything to tell the user, and
    /// what depends on whether Soloist is set up at all (`show(_:)`).
    ///
    /// The cluster is the only source of the active device, and it needs the dealer socket the
    /// session holds: with no session there are no devices, and a play has nowhere to go but a
    /// ready Soloist, which needs the session too, to send from (`commandSource`).
    func playbackDevice(
        activeDeviceId: String?,
        soloistIsSetUp: Bool = SoloistEngine.isSetUp,
        soloistReadyId: String? = SoloistEngine.shared.readyDeviceId,
    ) throws(PlaybackRefusal) -> String {
        if soloistIsSetUp, let soloistReadyId {
            return soloistReadyId
        }
        if let activeDeviceId {
            return activeDeviceId
        }
        throw soloistIsSetUp ? .soloistNotReady : .soloistNotSetUp
    }

    /// Shows the window why its command was not sent: in the bar, or with the alert that opens
    /// Settings while Soloist is not set up.
    func show(_ refusal: PlaybackRefusal) {
        if refusal == .soloistNotSetUp {
            needsSoloist = true
        } else {
            errorMessage = refusal.localizedDescription
        }
    }

    /// Plays a track or a context, wherever `playbackDevice` says. A row in a list passes its
    /// index and its track, which the device starts at.
    func play(uri: String, trackIndex: Int? = nil, startingAtUri: String? = nil) async {
        // A track or a context alike: `ConnectCommand.Context` tells them apart.
        await start(.play(uri: uri, trackIndex: trackIndex, trackUri: startingAtUri))
    }

    /// Plays a context shuffled, as the pages' Zufällig buttons do: shuffle on, then the context
    /// from a random one of `trackUris`. A device keeps shuffle across a new context, so the two
    /// commands end the same in either order.
    func playShuffled(uri: String, trackUris: [String]) async {
        guard let index = trackUris.indices.randomElement() else { return }
        // After the play, so the context that plays now is the one asked: one that refuses
        // shuffle, as a radio does, refused it while it still played. Set, not toggled: the
        // state shown may still be the old context's.
        await start(.play(uri: uri, trackIndex: index, trackUri: trackUris[index]), then: .shuffle(true))
    }

    /// Starts song radio: the track's radio playlist, played wherever `play` plays, as Spotify's
    /// web player does. Its first song is the track; the `spotify:station:track:` context
    /// played before started on Soloist with another one (2026-12-06).
    func playRadio(trackUri: String) async {
        guard let trackId = SpotifyURI.trackId(from: trackUri) else { return }
        // A track Spotify will not play starts no radio either.
        if let message = store?.tracks[trackId]?.unplayableMessage {
            errorMessage = message
            return
        }
        do {
            try await play(uri: SpclientAPI().radioPlaylist(seedTrackUri: "spotify:track:\(trackId)"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Starts content on the device `playbackDevice` names, once the session is up. The
    /// cluster reports what it plays, and the bar and the queue follow it through the player
    /// model.
    ///
    /// `next` goes to the same device, once that took the play.
    private func start(_ command: ConnectCommand, then next: ConnectCommand? = nil) async {
        await initializeIfNeeded()

        isLoading = true
        errorMessage = nil

        do {
            try await perform(command)
            if let next {
                do {
                    try await perform(next)
                } catch let error as SpclientError where error.isDeclined {
                    debugLog("PlaybackViewModel", "\(next.endpoint.rawValue) declined: \(error.localizedDescription)")
                }
            }
        } catch let refusal as PlaybackRefusal {
            show(refusal)
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    func addToQueue(uri: String) async {
        await initializeIfNeeded()

        guard isInitialized else {
            errorMessage = String(localized: "error.player_not_initialized")
            return
        }

        errorMessage = nil

        // Queued where playback is: the queue on screen is the active device's, mirrored.
        sendTransportCommand("addToQueue()") { try await $0.queue(uri) }
    }

    // MARK: - Session

    /// Gives the model the session's store and track service (`LoggedInSession`), as the account
    /// signs in (`AuthViewModel.startSession`). Held weakly, so ending the session at a logout
    /// frees them.
    func attach(store: AppStore, trackService: TrackService) {
        self.store = store
        self.trackService = trackService
    }

    // MARK: - Playback Control (via connect-state)

    /// The session's own device, which every command is sent from; nil without a session, when
    /// nothing can be sent.
    ///
    /// The backend does not validate that segment — it derives the source from the session,
    /// which is why librespot's transfer passes its own id for both sides — so this is an
    /// identifier for their logs rather than a routing decision.
    private var commandSource: String? {
        guard let id = player.ownDeviceId, !id.isEmpty else { return nil }
        return id
    }

    /// The command under way that makes Soloist the active device: a play, or one that takes the
    /// last playback over.
    private var takeover: Task<Void, any Error>?

    /// Sends along `route`, once a takeover under way is through: a command that overtook it found
    /// Soloist idle still, or took the old playback over again. The device is active from then on,
    /// ahead of the cluster, as after a transfer (`DeviceService`).
    private func send(
        along route: () throws(PlaybackRefusal) -> CommandRoute,
        takesOver: Bool = true,
        _ send: @escaping (CommandRoute) async throws -> Void,
    ) async throws {
        while let takeover {
            _ = await takeover.result
        }
        let route = try route()
        guard takesOver, !route.isActive else { return try await send(route) }

        let activeBefore = player.activeDeviceId
        let task = Task {
            defer { takeover = nil }
            try await send(route)
            // Another one the cluster has named meanwhile is newer.
            if player.activeDeviceId == activeBefore {
                player.setActiveDevice(route.to)
            }
        }
        takeover = task
        try await task.value
    }

    /// Where every command but a play goes: to the active device, or with nobody active to
    /// Soloist, which plays for this Mac.
    ///
    /// The cluster names one active device or **nobody**, and nobody is reached routinely: a
    /// paused device drops out after a while, and Soloist starts out inactive. While Soloist is
    /// not ready, or not set up, the command is refused as a play is (`playbackDevice`).
    ///
    /// Nobody active is checked here, before any request: connect-state addresses the target in
    /// the *url*, so with nobody active there is no url to build.
    private func commandRoute() throws(PlaybackRefusal) -> CommandRoute {
        if let active = player.activeDeviceId {
            return try route(to: active)
        }
        return try route(to: playbackDevice(activeDeviceId: nil))
    }

    private func route(to device: String) throws(PlaybackRefusal) -> CommandRoute {
        guard let from = commandSource else { throw .notConnected }
        return CommandRoute(from: from, to: device, isActive: device == player.activeDeviceId)
    }

    /// Sends a play where `playbackDevice` says, and any other command along `commandRoute`. Its
    /// failure is the caller's to show. Returning means that Spotify took it: what plays then
    /// arrives with the cluster's next report.
    func perform(_ command: ConnectCommand) async throws {
        try await send(along: { () throws(PlaybackRefusal) in
            try command.endpoint == .play
                ? route(to: playbackDevice(activeDeviceId: player.activeDeviceId))
                : commandRoute()
        }, takesOver: command.endpoint != .pause) { try await $0.send(command) }
    }

    /// `perform(_:)` for adding to the queue, which can be more than one command.
    func queue(uri: String) async throws {
        try await send(along: commandRoute) { try await $0.queue(uri) }
    }

    /// Sends a transport command for one of the window's controls, along `commandRoute`. Returns
    /// whether the command was issued at all.
    ///
    /// With nowhere to send it, nothing is issued, and the callers that move the UI
    /// optimistically must not do so for a command that never happened, hence the `Bool`
    /// rather than a plain dispatch. A failure is reported through `errorMessage`; the
    /// resulting playback state is left to what the cluster reports.
    ///
    /// `promisesPosition` marks the commands whose caller moves the display ahead of
    /// playback — skips and seeks — and so have a promise to withdraw if they fail. Any
    /// other command leaves a promise standing, including one a seek still in flight made.
    @discardableResult
    private func sendTransportCommand(_ command: ConnectCommand, promisesPosition: Bool = false) -> Bool {
        sendTransportCommand(command.endpoint.rawValue, promisesPosition: promisesPosition) {
            try await $0.send(command)
        }
    }

    /// `sendTransportCommand(_:)` for what is more than one command, as queueing an album is,
    /// one per track. `name` names it in the log.
    @discardableResult
    private func sendTransportCommand(
        _ name: String,
        promisesPosition: Bool = false,
        send: @escaping (CommandRoute) async throws -> Void,
    ) -> Bool {
        let route: CommandRoute
        do {
            route = try commandRoute()
        } catch .notConnected {
            debugLog("PlaybackViewModel", "\(name) dropped - session not connected")
            return false
        } catch {
            debugLog("PlaybackViewModel", "\(name) had no active device, and Soloist is not ready")
            show(error)
            return false
        }
        if !route.isActive {
            debugLog("PlaybackViewModel", "\(name) had no active device - sending it to Soloist")
        }

        Task {
            // Where the caller moved the display ahead of playback for this command.
            // Callers anchor after this returns, and this runs after them.
            let promise = promisesPosition ? optimisticAnchorTime : nil
            do {
                try await self.send(along: commandRoute, send)
            } catch is CancellationError {
                // A newer load took over, as a second skip does; it reports for itself.
            } catch {
                if let error = error as? SpclientError, error.isDeclined {
                    // Spotify refusing on its own terms — a device that will not take the
                    // command, or a context that does not allow it. The user pressed a control
                    // deliberately and nothing is broken, so this is a log line rather than an
                    // error banner.
                    debugLog("PlaybackViewModel", "\(name) declined: \(error.localizedDescription)")
                } else {
                    debugLog("PlaybackViewModel", "\(name) failed: \(error.localizedDescription)")
                    errorMessage = error.localizedDescription
                }
                withdraw(promise)
            }
        }
        return true
    }

    /// Puts the display back where playback is, after a command that moved it ahead failed.
    ///
    /// Nothing reports back a command that did not happen, so the display stayed where the
    /// command had promised. It used to be put back by chance, when the next cluster push
    /// re-sent the unchanged playback state; the player model passes on only what changed.
    /// Left alone once a newer command has moved the display, or a measurement has replaced
    /// the promise.
    private func withdraw(_ promise: Double?) {
        guard let promise, optimisticAnchorTime == promise else { return }
        debugLog("PlaybackViewModel", "Withdrawing the position a failed command promised")
        handlePlaybackStateUpdate(player.playback)
    }

    func next() {
        skip(.next)
    }

    /// Previous track, or with none the start of this one (`CommandRoute.send`), so the bar
    /// enables it whenever a track is loaded.
    func previous() {
        skip(.previous)
    }

    /// A row of the queue, as a double-click names it: which list, where in it, and its track.
    enum QueueRow {
        case previous(index: Int, trackUri: String)
        case current
        /// One of the next tracks, with its row's uid where it has one.
        case next(index: Int, trackUri: String, uid: String?)
    }

    /// Plays a row of the queue and keeps the queue. Another device gets the web player's
    /// `skip_next` naming the row. Connect has no way back to a named track, so there a
    /// previous row starts the context from it.
    func play(queueRow row: QueueRow) {
        switch row {
        case .current:
            seek(to: 0)
            if !isPlaying {
                resume()
            }
        case let .next(_, uri, uid):
            skip(.skipNext(to: uri, uid: uid))
        case let .previous(_, uri):
            skip(.play(uri: player.queue?.context ?? uri, trackUri: uri))
        }
    }

    /// A command that moves to another track, whose start the display shows at once.
    private func skip(_ command: ConnectCommand) {
        guard sendTransportCommand(command, promisesPosition: true) else { return }

        anchorPosition(0, optimistic: true)
        updateNowPlayingInfo()
    }

    func seek(to positionMs: UInt32) {
        // Update anchor immediately for smooth UI feedback during scrubbing
        anchorPosition(positionMs, optimistic: true)
        updateNowPlayingPosition()

        // Debounce the actual seek operation to avoid flooding the API with requests
        seekSubject.send(positionMs)
    }

    func pause() {
        // The cluster reports the paused state; nothing is asserted here.
        sendTransportCommand(.pause)
    }

    /// Resumes the active device, or with nobody active the last playback on Soloist
    /// (`CommandRoute.send`).
    func resume() {
        guard sendTransportCommand(.resume) else { return }

        // The position we already hold is correct from the paused state, since only the clock
        // restarts.
        restartPositionClock()
        updateNowPlayingPosition()
    }

    func toggleShuffle() {
        setShuffle(!isShuffleEnabled)
    }

    func setShuffle(_ enabled: Bool) {
        sendTransportCommand(.shuffle(enabled))
    }

    /// Steps repeat on to its next mode; see `RepeatMode.next`.
    func cycleRepeat() {
        sendTransportCommand(.repeatMode(repeatMode.next))
    }

    /// Whether Next goes anywhere; see `PlaybackState.canSkipNext`.
    var hasNext: Bool {
        shown?.canSkipNext ?? false
    }

    /// Whether shuffle may be switched on; see `PlaybackState.canShuffle`.
    var canShuffle: Bool {
        shown?.canShuffle ?? true
    }

    /// Whether repeat may be switched on; see `PlaybackState.canRepeat`.
    var canRepeat: Bool {
        shown?.canRepeat ?? true
    }

    // MARK: - Media Keys & Now Playing

    private func setupRemoteCommandCenter() {
        let commandCenter = MPRemoteCommandCenter.shared()

        // Remove any existing handlers to prevent duplicates
        commandCenter.playCommand.removeTarget(nil)
        commandCenter.pauseCommand.removeTarget(nil)
        commandCenter.togglePlayPauseCommand.removeTarget(nil)
        commandCenter.nextTrackCommand.removeTarget(nil)
        commandCenter.previousTrackCommand.removeTarget(nil)
        commandCenter.changePlaybackPositionCommand.removeTarget(nil)

        // Enable commands
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true

        // Play command
        commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                debugLog("PlaybackViewModel", "Media command: play")
                if !self.isPlaying {
                    self.resume()
                }
            }
            return .success
        }

        // Pause command
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                debugLog("PlaybackViewModel", "Media command: pause")
                self.pauseFromMediaControls()
            }
            return .success
        }

        // Toggle play/pause command
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                debugLog("PlaybackViewModel", "Media command: play/pause")
                if self.isPlaying {
                    self.pauseFromMediaControls()
                } else {
                    self.resume()
                }
            }
            return .success
        }

        // Next track command
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            debugLog("PlaybackViewModel", "Media command: next")
            next()
            return .success
        }

        // Previous track command
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            debugLog("PlaybackViewModel", "Media command: previous")
            previous()
            return .success
        }

        // Seek command
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            Task { @MainActor in
                guard let self, let seekEvent = event as? MPChangePlaybackPositionCommandEvent else { return }
                let positionMs = UInt32(seekEvent.positionTime * 1000)
                debugLog("PlaybackViewModel", "Media command: seek to \(positionMs)ms")
                self.seek(to: positionMs)
            }
            return .success
        }
    }

    // MARK: - System Sleep

    /// When the system last said it would sleep, until it says it woke.
    private var systemWillSleepAt: Date?

    /// How long after the system says it will sleep a pause is taken as the sleep's. Seen half
    /// a second after it; long enough for that, and short enough that a sleep which never
    /// happened, so never woke, does not silence the pause key for long.
    private nonisolated static let sleepPauseWindow: TimeInterval = 10

    /// For the life of the process, rather than a window's, whose observers would go with it
    /// when it closes.
    private func observeSystemSleep() {
        guard !SpotiflyApp.hostsUnitTests else { return }
        let center = NSWorkspace.shared.notificationCenter
        // On the main queue, so the mark is set before a command that follows it is handled.
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemWillSleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
    }

    private func systemWillSleep() {
        systemWillSleepAt = Date()
        debugLog("PlaybackViewModel", "System will sleep, disconnecting from Spotify")
        Task { await LibrespotClient.shared.disconnect() }
    }

    /// Reconnects rather than rebuilds; see `LibrespotClient.forceReconnectSync`. A rebuild that then
    /// failed would also leave nothing retrying.
    private func systemDidWake() {
        systemWillSleepAt = nil
        switch LibrespotClient.shared.forceReconnectSync() {
        case .started, .alreadyRecovering:
            debugLog("PlaybackViewModel", "System wake detected, reconnect under way")
        case .noSession:
            // Never initialized, or signed out. Only the first wants a rebuild, and no recovery
            // is running for it to disturb.
            Task {
                guard await KeymasterSession.shared.hasGrant else {
                    debugLog("PlaybackViewModel", "System wake detected, signed out — nothing to reconnect")
                    return
                }
                debugLog("PlaybackViewModel", "System wake detected, no session — rebuilding")
                await forceReinitialize()
            }
        }
    }

    /// A pause from the media controls, unless it is the one macOS sends the now-playing app as
    /// the Mac goes to sleep while another device plays: `pause()` would send that on to the
    /// device, and the sleep stops nothing that plays elsewhere. This Mac's own playback still
    /// takes it; the sleep stops that audio anyway.
    private func pauseFromMediaControls() {
        guard isPlaying else { return }
        if Self.isSleepPause(willSleepAt: systemWillSleepAt, now: Date(), playsHere: player.isPlayingHere) {
            debugLog("PlaybackViewModel", "Pause ignored: the Mac is going to sleep, and another device plays")
            return
        }
        pause()
    }

    /// Whether a pause is the sleep's: another device plays, and the system said it will sleep
    /// less than `sleepPauseWindow` ago and has not woken since.
    nonisolated static func isSleepPause(willSleepAt: Date?, now: Date, playsHere: Bool) -> Bool {
        guard !playsHere, let willSleepAt else { return false }
        return now.timeIntervalSince(willSleepAt) < sleepPauseWindow
    }

    /// Title published while no track resolves.
    ///
    /// The app claims the media controls at init by publishing a Now Playing entry, and
    /// that claim is only as good as the entry: removing the title outright leaves a
    /// nameless row in Control Center. Falling back to the app name keeps the claim
    /// intact between tracks, after logout, and while metadata is still loading.
    private static let unresolvedTrackTitle = "Spotifly"

    /// The id of the track the bar shows, as the cluster names it, whose store entry holds the
    /// displayed metadata.
    var currentTrackId: String? {
        shown?.trackId
    }

    /// The store's entry for the track the bar shows, for the bar and Control Center alike; nil
    /// until its metadata has loaded.
    var currentTrack: Track? {
        currentTrackId.flatMap { store?.tracks[$0] }
    }

    /// The current track's length as the bar's scrubber and Control Center show it, or nil
    /// while none is known; see `displayedDuration(reportedMs:storedMs:)`.
    var displayedDurationMs: UInt32? {
        Self.displayedDuration(reportedMs: trackDurationMs, storedMs: currentTrack?.durationMs)
    }

    /// The length the cluster reports, which is authoritative, or the store's until it reports
    /// one: a new track can start without it (`handlePlaybackStateUpdate`), and the store's
    /// bridges that gap, so the first frames show a length. Nil while neither is known. The
    /// store is asked only then, as the scrubber reads this on each tick.
    nonisolated static func displayedDuration(reportedMs: UInt32, storedMs: @autoclosure () -> Int?) -> UInt32? {
        if reportedMs > 0 {
            return reportedMs
        }
        guard let storedMs = storedMs(), let stored = playbackMilliseconds(Int64(storedMs)), stored > 0
        else { return nil }
        return stored
    }

    /// Writes duration, elapsed time, and playback rate into `info`.
    ///
    /// Duration and elapsed time move together: an elapsed time standing next to the
    /// *previous* track's duration is worse than no timing at all, so an unknown
    /// duration removes both keys rather than leaving one behind.
    private func applyNowPlayingTiming(to info: inout [String: Any]) {
        if let durationMs = displayedDurationMs {
            info[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000.0
            // Where the bar is now, not the anchor: macOS runs the elapsed time on from the
            // moment it is published, and an anchor can be seconds old by then, or back-dated
            // by a report's age.
            let validPosition = min(interpolatedPositionMs, durationMs)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(validPosition) / 1000.0
        } else {
            info.removeValue(forKey: MPMediaItemPropertyPlaybackDuration)
            info.removeValue(forKey: MPNowPlayingInfoPropertyElapsedPlaybackTime)
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
    }

    /// Full Now Playing update — sets track metadata, duration, position, rate, and artwork.
    /// Call on: track start, next/prev, and when the queue's metadata arrives.
    func updateNowPlayingInfo() {
        let track = currentTrack

        var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]

        if let track {
            nowPlayingInfo[MPMediaItemPropertyTitle] = track.name
            nowPlayingInfo[MPMediaItemPropertyArtist] = track.artistName
        } else {
            nowPlayingInfo[MPMediaItemPropertyTitle] = Self.unresolvedTrackTitle
            nowPlayingInfo.removeValue(forKey: MPMediaItemPropertyArtist)
            // Drop the cover unconditionally rather than leaving it to the URL
            // comparison below. `lastAlbumArtURL` is not a reliable witness for what is
            // installed: a failed download clears it without uninstalling artwork that an
            // earlier, overlapping download for the same URL may have published. When the
            // two disagree here nothing else would ever clear the cover, and it would sit
            // beside the placeholder title indefinitely.
            nowPlayingInfo.removeValue(forKey: MPMediaItemPropertyArtwork)
            lastAlbumArtURL = nil
        }

        applyNowPlayingTiming(to: &nowPlayingInfo)

        // Artwork arrives late — it has to be downloaded — so a changed cover is dropped
        // from the entry we publish now and reinstated by the download below. A missing
        // URL counts as a change: it drops the previous track's cover and downloads none.
        let artworkURL = track?.images.mediumURL
        let artworkChanged = artworkURL?.absoluteString != lastAlbumArtURL
        if artworkChanged {
            nowPlayingInfo.removeValue(forKey: MPMediaItemPropertyArtwork)
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo

        guard artworkChanged else { return }
        lastAlbumArtURL = artworkURL?.absoluteString
        if let artworkURL {
            downloadAlbumArt(from: artworkURL)
        }
    }

    /// Downloads `url` and publishes it as the Now Playing artwork.
    private func downloadAlbumArt(from url: URL) {
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let image = NSImage(data: data) else { return }

                // Update Now Playing on main actor
                await MainActor.run {
                    // The track may have moved on while this was downloading; publishing
                    // now would put the old cover next to the new title.
                    guard self.currentTrack?.images.mediumURL == url else { return }
                    var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    // Mark closure as @Sendable to fix crash - MPNowPlayingInfoCenter executes
                    // the closure on an internal dispatch queue, not on MainActor
                    info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in
                        image
                    }
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                }
            } catch {
                // Forget the URL so the next update retries instead of treating the
                // failed download as the cover already on screen.
                if self.lastAlbumArtURL == url.absoluteString {
                    self.lastAlbumArtURL = nil
                }
            }
        }
    }

    /// Lightweight Now Playing update — writes elapsed time, duration, and playback rate.
    /// No title, artist, or artwork processing. Call on: seek, play/pause, drift correction, and
    /// every playback state update.
    ///
    /// Duration belongs here even though it is metadata: a new track can start without a
    /// reported duration, so a path that only wrote elapsed time would leave
    /// the previous track's duration standing against the new track's position.
    func updateNowPlayingPosition() {
        var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        applyNowPlayingTiming(to: &nowPlayingInfo)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    // MARK: - Player State

    /// Follows the connection and the playback state in the player model. Each observation
    /// gives the value as it stands, then every change, on the main actor.
    ///
    /// The playback state is the cluster's, mirrored from whichever device plays, Soloist
    /// included: a pause from a phone arrives here exactly as one sent from this Mac.
    private func observePlayer() {
        Task { [weak self, player] in
            for await _ in Observations({ player.connection }) {
                self?.adoptConnectedSession()
            }
        }
        Task { [weak self, player] in
            for await state in Observations({ player.playback }) {
                self?.handlePlaybackStateUpdate(state)
            }
        }
        Task { [weak self, player] in
            for await reported in Observations({ player.activeDevice?.volumePercent }) {
                // For good, or the drag would show again once the device is back at the volume
                // it had before.
                guard let self, let dragged = draggedVolume, dragged.percent == reported else { continue }
                draggedVolume = nil
            }
        }
    }

    /// Takes a session the client brought up on its own as this model's, rather than
    /// rebuilding it: a recovery after an explicit initialization failed.
    ///
    /// Do not clear `isInitialized` on a not-ready snapshot: a transient disconnect belongs
    /// to `LibrespotClient`'s auto-recovery, and clearing it would make the next user
    /// command start a destructive rebuild from here. An explicit initialization clears it
    /// itself before rebuilding.
    private func adoptConnectedSession() {
        syncConnectionReadiness()

        guard isConnectionReady,
              !isInitialized,
              !isLoggingOut,
              initializationTask == nil
        else {
            return
        }

        debugLog("PlaybackViewModel", "Adopting the session the client brought up on its own")
        isInitialized = true
        errorMessage = nil
    }

    /// Brings `isConnectionReady` in line with the player model's connection, freezing the
    /// position when it drops. Called on every change of it, which the snapshot stream never
    /// drops: a consumer that falls behind gets the newest snapshot, not none.
    private func syncConnectionReadiness() {
        let isReady = player.connection?.isConnected == true
        guard isReady != isConnectionReady else { return }

        // The position arrives over the session, so it holds while the session is down.
        if !isReady {
            freezePositionClock()
            debugLog("PlaybackViewModel", "Connection not ready, position frozen at \(positionAnchorMs)ms")
        }
        isConnectionReady = isReady
    }

    /// Subscribe to debounced seek requests
    /// Debounces rapid seek events (e.g., slider scrubbing) to avoid flooding the API with requests
    private func setupSeekSubscription() {
        seekSubscription = seekSubject
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] positionMs in
                self?.performSeek(to: positionMs)
            }
    }

    /// Perform the actual seek operation (called after debouncing)
    private func performSeek(to positionMs: UInt32) {
        let issued = sendTransportCommand(.seek(toMs: Int(positionMs)), promisesPosition: true)

        // seek(to:) already moved the anchor so scrubbing feels immediate. If the command
        // could not be issued at all, go back to where the cluster says playback is instead of
        // leaving the UI parked at a position playback never reached.
        if !issued {
            handlePlaybackStateUpdate(player.playback)
            updateNowPlayingPosition()
        }
    }

    /// Handle a playback state published by the client.
    private func handlePlaybackStateUpdate(_ state: PlaybackState?) {
        guard let state else {
            // Nothing is reported any more: the session went. The bar keeps the track, and the
            // clock stops where it had got to.
            if isPlaying {
                freezePositionClock()
                shown?.isPlaying = false
                updateNowPlayingPosition()
            }
            return
        }

        debugLog(
            "PlaybackViewModel",
            "Playback state update: playing=\(state.isPlaying), position=\(state.positionMs)ms, duration=\(state.durationMs)ms, shuffle=\(state.shuffle), uri=\(state.trackUri)",
        )

        // Every report names its track: the mirror skips a cluster's without one. Track
        // metadata (name, artist, etc.) comes from the store.
        let trackChanged = state.trackUri != currentTrackUri
        // Connect snapshots carry these as signed 64-bit integers, so do not let a malformed
        // one turn a narrowing conversion into a process trap.
        let reportedDurationMs = Self.playbackMilliseconds(state.durationMs).flatMap { $0 > 0 ? $0 : nil }
        shown = ShownPlayback(
            trackUri: state.trackUri,
            trackId: SpotifyURI.trackId(from: state.trackUri),
            isPlaying: state.isPlaying,
            durationMs: reportedDurationMs ?? (trackChanged ? 0 : trackDurationMs),
            shuffle: state.shuffle,
            repeatMode: .init(context: state.repeatContext, track: state.repeatTrack),
            canSkipNext: state.canSkipNext,
            canShuffle: state.canShuffle,
            canRepeat: state.canRepeat,
        )

        // Sync position anchor on state changes. Every device that plays is a remote one, and
        // position_ms is the position at timestamp_ms, which can be minutes old.
        if let posMs = Self.playbackMilliseconds(state.positionMs) {
            let anchor = positionAnchor(forPosition: state.positionMs, takenAt: state.timestampMs)
            debugLog("PlaybackViewModel", "Position anchor: \(positionAnchorMs) -> \(posMs)\(anchor.logSuffix)")
            anchorPosition(posMs, at: anchor.time)
        } else {
            debugLog("PlaybackViewModel", "Ignoring out-of-range playback position: \(state.positionMs)ms")
        }

        // The anchor moved, so Control Center has to move with it: it runs on from the last
        // elapsed time published, and a seek on another device changes no rate and no track.
        if trackChanged {
            updateNowPlayingInfo()
        } else {
            updateNowPlayingPosition()
        }
    }

    // MARK: - Position Tracking

    /// Narrows milliseconds from a Connect snapshot without trapping on malformed state.
    ///
    /// Positions and durations enter Swift as `Int64`, while the player and UI use
    /// `UInt32`. Spotify has produced a remote snapshot whose position was the current Unix
    /// time in milliseconds; a direct `UInt32` conversion traps on that value. Keeping the
    /// conversion exact lets the caller ignore a bad measurement and preserve its last
    /// usable anchor.
    nonisolated static func playbackMilliseconds(_ milliseconds: Int64) -> UInt32? {
        UInt32(exactly: milliseconds)
    }

    // Anchor-based position tracking, timed by positionClockNow()
    // UI reads interpolatedPositionMs (computed)
    private var positionAnchorMs: UInt32 = 0
    private var positionAnchorTime: Double = PlaybackViewModel.positionClockNow()

    /// Now, in seconds, on the clock that every anchor time is read from and compared with.
    ///
    /// It has to count the time the Mac sleeps, as the wall clock does: a report's age is
    /// wall-clock time (`positionAnchor(forPosition:takenAt:)`), and another device plays on
    /// while this Mac sleeps. On Darwin, `CLOCK_MONOTONIC` is the wall-clock time since boot.
    nonisolated static func positionClockNow() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    /// When the anchor was last written by a transport command rather than by a
    /// measurement, and so is a promise about where playback is *going*. Cleared by the
    /// next authoritative anchor, which is what "the command landed" looks like from here.
    private var optimisticAnchorTime: Double?

    /// Re-anchors the displayed position: `positionMs` is where playback is, `time` is the
    /// moment it was there.
    ///
    /// The pair is one fact, written only here, so every caller caps the position at the track
    /// length the same way.
    ///
    /// `time` defaults to now. A caller holding a snapshot that was true *earlier* — a
    /// cluster state carrying a timestamp — passes that moment instead, so
    /// interpolation accounts for the delay rather than restarting the clock.
    ///
    /// `optimistic` marks the anchors that transport commands write ahead of playback, to
    /// keep scrubbing and skipping responsive. Those are promises rather than
    /// measurements, and `withdraw` has to know the difference — so every other caller, all
    /// of which anchor something measured, clears the mark by writing.
    private func anchorPosition(
        _ positionMs: UInt32,
        at time: Double = PlaybackViewModel.positionClockNow(),
        optimistic: Bool = false,
    ) {
        positionAnchorMs = positionMs
        positionAnchorTime = time
        optimisticAnchorTime = optimistic ? Self.positionClockNow() : nil
    }

    /// Restarts interpolation at the position already held, without claiming to have
    /// measured it.
    ///
    /// Resume is the only caller: it moves neither the position nor its truth, just the
    /// clock. Going through `anchorPosition` instead would re-assign the position to
    /// itself and, worse, clear the optimistic mark — telling `withdraw` that a seek made
    /// while paused had been confirmed, when resuming confirms nothing.
    private func restartPositionClock() {
        positionAnchorTime = Self.positionClockNow()
    }

    /// Pins the position where the clock had got to, before something that stops it, such as
    /// `isPlaying` turning false. Afterwards the display would fall back to the last anchor;
    /// see `positionRuns`.
    private func freezePositionClock() {
        anchorPosition(interpolatedPositionMs)
    }

    /// Computed position using anchor interpolation - UI should bind to this
    /// Read by the bar's TimelineView on each tick
    var interpolatedPositionMs: UInt32 {
        guard positionRuns else { return clampedToTrack(positionAnchorMs) }
        let elapsed = Self.positionClockNow() - positionAnchorTime
        let elapsedMs = UInt32(max(0, min(elapsed * 1000, Double(UInt32.max - 1))))
        return clampedToTrack(positionAnchorMs.addingReportingOverflow(elapsedMs).partialValue)
    }

    /// Where to start the anchor clock for a snapshot, and what to say about it in the log.
    private struct PositionAnchor {
        let time: Double
        /// Trails the caller's own log line, which names the source. Empty when the snapshot
        /// carried no timestamp and there was nothing to compensate for.
        let logSuffix: String
    }

    /// Works out the anchor time for a position that was true at `timestampMs`.
    ///
    /// A snapshot carries a position and the moment it was measured, so the anchor is
    /// back-dated by the time since — otherwise interpolation reports a stale position as
    /// the current one. That is the ordinary case, and it is what keeps the progress bar in
    /// step with a remote device that Spotify last reported on some seconds ago.
    ///
    /// The compensation is **discarded** when it would carry the position past the end of
    /// the track. A snapshot that stale cannot describe what is playing now, and back-dating
    /// by it parks the bar at the track end, where it reads as broken rather than as behind.
    /// Anchoring at the raw position instead shows something genuinely measured, merely out
    /// of date, and the next update corrects it. Clamping the compensation to land exactly
    /// on the track end was considered and rejected: `clampedToTrack` already bounds the
    /// display, so it looks identical to no guard at all — it tidies the arithmetic without
    /// changing what the user sees.
    ///
    /// The bound reads `trackDurationMs` rather than taking a duration, so it is by
    /// construction the same length the display clamps against; its caller refreshes it from
    /// the same snapshot before anchoring. Cluster updates forward `player_state.timestamp`
    /// unchanged, so it can be minutes old.
    private func positionAnchor(forPosition positionMs: Int64, takenAt timestampMs: Int64) -> PositionAnchor {
        let now = Self.positionClockNow()
        guard timestampMs > 0 else { return PositionAnchor(time: now, logSuffix: "") }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let elapsedMs = max(0, nowMs - timestampMs)
        let overshootsTrack = trackDurationMs > 0
            && positionMs + elapsedMs > Int64(trackDurationMs)

        guard !overshootsTrack else {
            return PositionAnchor(
                time: now,
                logSuffix: " (timestamp was \(elapsedMs)ms ago, stale — ignoring compensation)",
            )
        }

        return PositionAnchor(
            time: now - Double(elapsedMs) / 1000.0,
            logSuffix: " (timestamp was \(elapsedMs)ms ago)",
        )
    }

    /// Caps a position at the track length, leaving it untouched while no length is known.
    ///
    /// The unknown case is what makes a track change safe; see `ShownPlayback.durationMs`.
    private func clampedToTrack(_ positionMs: UInt32) -> UInt32 {
        trackDurationMs > 0 ? min(positionMs, trackDurationMs) : positionMs
    }

    // MARK: - Favorite Management

    /// Toggles the current track's favorite status, for the now-playing bar's heart and the Like
    /// menu item (⌘L), which works without the bar.
    func toggleCurrentTrackFavorite() async {
        guard let trackId = currentTrackId, let trackService else { return }

        // Unknown until the heart of a track was first asked for, and read as not saved: ⌘L then
        // saved a favorite a second time instead of removing it.
        await trackService.ensureFavoriteStatuses(trackIds: [trackId])
        do {
            try await trackService.toggleFavorite(trackId: trackId)
        } catch {
            errorMessage = String(localized: "error.update_favorite \(error.localizedDescription)")
        }
    }

    // MARK: - Volume

    /// Debounces the slider on its way to the active device, so a drag does not flood
    /// spclient with requests. The device keeps its own volume, Soloist included, and reports
    /// it in the cluster.
    private func setupVolumeSubscription() {
        volumeSubscription = volumeSubject
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] newVolume in
                Task { await self?.sendDraggedVolume(newVolume) }
            }
    }

    /// Sets the active device's volume, and never goes on to Soloist as a transport command does:
    /// a volume is the active device's, and one that has gone inactive has nothing to set.
    /// The slider shows it at once.
    func setVolume(percent: Int) async throws {
        if let deviceId = player.activeDeviceId, !sliderRefused {
            showVolume(Double(percent) / 100, of: deviceId)
        }
        do {
            try await sendVolume(percent: percent)
        } catch {
            draggedVolume = nil
            throw error
        }
    }

    private func sendDraggedVolume(_ volume: Double) async {
        do {
            try await sendVolume(percent: Int((volume * 100).rounded()))
        } catch is PlaybackRefusal {
            // The device went inactive or takes no volume, which greys the slider.
        } catch {
            draggedVolume = nil
            errorMessage = error.localizedDescription
        }
    }

    private func sendVolume(percent: Int) async throws {
        guard let device = player.activeDeviceId else { throw PlaybackRefusal.noActiveDevice }
        guard player.activeDevice?.disableVolume != true else { throw PlaybackRefusal.volumeFixed }
        let route = try route(to: device)
        try await SpclientAPI().setVolume(percent: percent, from: route.from, to: route.to)
    }
}
