//
//  ProfileService.swift
//  Spotifly
//
//  Who is logged in: the one place that asks Spotify for it.
//

import Foundation

@MainActor
@Observable
final class ProfileService {
    private let store: AppStore
    private let spclientAPI: SpclientAPI

    /// The writes' profile request, one run at a time under one key.
    private let requests = InFlightRequests<UserProfile>()
    private static let key = "user-profile"

    /// Whether a profile request has answered this session. Not `store.userProfile != nil`: the
    /// demo profile is stored without a request.
    private var answered = false
    /// The asking again after a failed launch request; see `loadForSession()`.
    private var sessionLoad: Task<Void, Never>?
    /// The pauses before each time it asks again, the last one repeating.
    private static let retryPauses: [Duration] = [.seconds(5), .seconds(30), .seconds(120), .seconds(300)]
    /// The wait for each of them, injected so tests do not wait.
    private let pause: SpotifyCredentials.Pause
    /// Offline, a timed attempt is skipped: it could only fail, and the network's return asks.
    private let network: NetworkMonitor

    init(
        store: AppStore,
        spclientAPI: SpclientAPI = SpclientAPI(),
        pause: @escaping SpotifyCredentials.Pause = { try await Task.sleep(for: $0) },
        network: NetworkMonitor = .shared,
    ) {
        self.store = store
        self.spclientAPI = spclientAPI
        self.pause = pause
        self.network = network
    }

    isolated deinit {
        sessionLoad?.cancel()
    }

    /// Loads the profile for the session: once now, then, after a failure, again after growing
    /// pauses until a request answers.
    ///
    /// The owner-only actions decide by `store.userId`, read synchronously: Remove from this
    /// playlist, Edit Details, the cover and Delete, and the playlists Add to playlist offers. A
    /// launch request that failed while the network stayed up was asked again only when the
    /// network returned, so until a relaunch they were missing. A failure that may pass soon is
    /// already asked again inside the request (`SpotifyCredentials.retryingPassingFailures`);
    /// this is for the rest, and for one that did not pass in those seconds.
    ///
    /// Returns when the first attempt has ended, so the launch waits for it as long as it did.
    /// The asking again goes on in the background, and ends when any request answers, or with the
    /// service, which is the session's. The network's return also asks at once (`askAgain()`).
    func loadForSession() async {
        guard sessionLoad == nil, !answered else { return }
        do {
            try await reload()
            return
        } catch {
            debugLog("ProfileService", "Profile unavailable: \(error.localizedDescription); asking again in \(Self.retryPauses[0].components.seconds) s")
        }

        sessionLoad = Task { [weak self, pause, network] in
            for attempt in 0... {
                do {
                    try await pause(Self.retryPauses[min(attempt, Self.retryPauses.count - 1)])
                } catch {
                    return
                }
                guard let self, !answered else { return }
                guard network.isOnline else { continue }
                do {
                    try await reload()
                    debugLog("ProfileService", "Profile loaded on asking again")
                    return
                } catch {
                    debugLog("ProfileService", "Profile still unavailable: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Whether no profile request has answered this session, for the network's return to ask.
    var needsProfile: Bool {
        !answered
    }

    /// Asks now, for the network's return. A failure is left to `loadForSession()`'s asking again.
    func askAgain() async {
        do {
            try await reload()
        } catch {
            debugLog("ProfileService", "Profile unavailable: \(error.localizedDescription)")
        }
    }

    /// The logged-in user's profile, fetched when the store does not hold it yet.
    ///
    /// For the playlist library's writes, which address the rootlist by username. Fetching it
    /// rather than refusing is what keeps one transient failure at launch from leaving create,
    /// delete, follow and unfollow throwing `accountUnknown` until a relaunch. Through the
    /// registry, so several writes arriving at once ask for it once.
    func require() async throws -> UserProfile {
        if let profile = store.userProfile {
            return profile
        }

        return try await requests.run(Self.key) {
            try await self.reload()
        }
    }

    /// Asks for the profile, whatever the store holds, and never joins a request in flight.
    ///
    /// For the launch and the network's return. Joining would let the retry join a request the
    /// launch started offline, and fail with it; see
    /// `plans/done/list-failures-the-retry-cannot-see.md`.
    @discardableResult
    func reload() async throws -> UserProfile {
        let profile = try await spclientAPI.ownProfile()
        store.setUserProfile(profile)
        answered = true
        sessionLoad?.cancel()
        return profile
    }

    #if DEBUG
        /// The invented profile of `DemoLibrary`, as if a request had answered with it.
        func showDemo(_ profile: UserProfile) {
            store.setUserProfile(profile)
            answered = true
        }
    #endif
}
