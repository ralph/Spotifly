# Spotifly

Spotify client for macOS (and maybe later iPad and iOS).

## Tech Stack

- **Language**: Swift 6 language mode with strict concurrency, built with Xcode 27. The app
  target defaults to `@MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION`), so a type
  used off the main actor, or from the test target, needs `nonisolated`
- **Target Platforms**: macOS 26 and later, on Apple silicon only, as Soloist is. It is built
  with the macOS 27 SDK, so an API new in 27 needs an `#available` check (iOS and visionOS are
  listed at 27)
- **UI Framework**: SwiftUI
- **Playback and Spotify Connect**: Spotify's Soloist plays, run as a child process by
  `Spotifly/Soloist/SoloistEngine.swift` and set up in Settings → Playback with a key from
  Spotify's Soloist dashboard. Connect is Swift, in `Spotifly/SwiftLibrespot/`, ported from
  librespot, which is where its type names come from: a hidden device that mirrors the
  cluster and plays nothing. Plays and commands go over connect-state
  (`PartnerAPI/SpclientAPI.swift`). `DEVELOPMENT.md` has the architecture.

## Development Guidelines

- Use Swift's strict concurrency features (`Sendable`, `@MainActor`, async/await)
- No backwards compatibility needed below macOS 26
- Format all Swift code with: `swiftformat --swiftversion 6.4 .`

Also read `AGENTS-twostraws.md` for general development guidelines and best practices inspired by Paul Hudson's "Two Straws" approach.

## Network Request Logging

All Spotify network requests must include debug logging. Add a log statement after constructing the URL string:

```swift
let urlString = "\(baseURL)/endpoint"
debugLog("SpclientAPI", "[GET] \(urlString)")
```

- Use the appropriate HTTP method: `[GET]`, `[POST]`, `[PUT]`, `[DELETE]`
- The first argument names the module making the request — `"SpclientAPI"`, `"PartnerAPI"`, `"KeymasterAuth"`, and so on
- `debugLog` lives in `DebugLog.swift` and compiles to an empty inlinable function outside DEBUG builds, so it needs no `#if DEBUG` around it

## Track identity is the saved id

**A song can have two ids.** Where a recording is not available in the account's market,
Spotify plays another one, with another id and uri. The **saved id** is the one a playlist, an
album or the library holds; the **substitute** is the one that plays. In one library 108 of 325
liked songs had one. The known pair is Xavier Rudd, "The Letter": saved
`459GknUJgpky3io0y482bi`, substitute in DE `7FcObTmCbQYyC8qzlTL2SE`.

**The rule: the app keys everything on the id the list, the library or the context names, and
never swaps it for another.** Store keys, favorites, queue, playback and writes all use it.
Lists and the library name the saved id, on the Web API and on spclient. A substitute turns up in
two places, the Connect cluster and search with the top tracks. All measured on 2026-12-22;
`plans/open/track-identity-across-spotify-systems.md` has the tables.

**In the Connect cluster** `uri` can be the substitute: for the current track when Soloist
plays, for every row when the web player does. The saved id is beside it, in
`metadata.requested_uri`. Read a cluster's track through `ProvidedTrack.requestedUri`, not
`uri`. The raw uri is kept only as `QueueItem.deviceUri`, for a skip to that row.

**Reads and writes are literal.** Asked about the substitute, the library answers "not saved"
for a song saved under its other id. Saving the substitute makes a second entry, and removing
one leaves the other. "The Letter" is in the library twice because a test here did that.

**Search and the top tracks can name a substitute**, so a song found there can show as not saved
while the library holds it under its saved id. That is a known gap, not something to fix by
rewriting ids; the plan has the option. Albums have the same gap: another edition has its own
id, and nothing in its metadata links the two.

**One identity per track, or the store corrupts.** Two ids for one row mean the queue points at
a key `store.tracks` misses. A song and its substitute are two entries, each with its own album.

**A list can name one track twice**: a playlist or a queue holds what was added to it, and a
library page read after a save repeats a row of the page before. `AppStore` deduplicates
`savedTrackIds` across the whole list, and anything building a dictionary from track ids uses
`uniquingKeysWith:` rather than `uniqueKeysWithValues:`, which traps.

**When adding or changing a track-returning request:**

- take the id as the response gives it, and do not look up or project another one. spclient
  names a substitute under `alternative`, which only says whether the track plays;
- send `market=from_token` where the endpoint supports it, as spclient's metadata and the Web
  API's search do: it decides what is said about playability, not the id;
- build entities through the initializers in `PartnerAPI/PathfinderEntities.swift`,
  `PartnerAPI/SpclientEntities.swift` and `WebAPI/WebAPIEntities.swift`, one per response shape,
  rather than field by field. A hand-written conversion is how `/search` once came to disagree
  with everything around it while looking reasonable.

## State Management Architecture

The app uses a normalized state store pattern (similar to Pinia/Redux) for data management.

### Core Components

**AppStore** (`Store/AppStore.swift`)
- Single source of truth for all entity data
- Normalized entity tables: `tracks`, `albums`, `artists`, `playlists`
- ID arrays for ordered collections: `savedTrackIds`, `userPlaylistIds`, `userAlbumIds`, `userArtistIds`
- Injected via `@Environment(AppStore.self)`

**PlayerModel** (`Store/PlayerModel.swift`)
- What the UI shows of the player: the connection, the Connect devices and the active one,
  and the playback state and the queue with its context, mirrored from the cluster for
  whichever device plays, Soloist included
- Fed by `LibrespotClient.snapshots`: one `PlayerSnapshot` per change, and a slow main thread
  gets the newest rather than a backlog. The client never waits for the UI
- Views read it via `@Environment(PlayerModel.self)`. `QueueService` and `PlaybackViewModel`
  follow it with `Observations`. Nothing subscribes to the client directly, and nothing needs
  a hop to the main queue
- The queue is the player's alone: `queueEntries` gives it as rows of track ids, written in the
  same `apply` as `queue`, and the store holds only the tracks' metadata, which `QueueService`
  asks for on every change of the queue and again when the network returns. No copy of the
  queue is kept anywhere else, so its rows and its context come from one snapshot
- Plays and commands go over connect-state from `PlaybackViewModel`, to the active device or
  to Soloist (`SpclientAPI`, through `CommandRoute`). `SpotifyPlayer` only starts the session for
  the account and clears its credentials at logout

**Command-line tool** (`CommandLine/`)
- The app's executable, started with a command (`Launcher`), sends one `ToolCommand` to the running
  app over a socket and prints the `ToolAnswer`. In a shell it is the script
  `Contents/Resources/spotifly`; a link goes there, never to the executable. `CommandRunner` does
  the commands, through the functions of `PlaybackViewModel` that throw: a failure goes to the
  caller, not to the player bar

**Entities** (`Store/Entities.swift`)
- Unified data models: `Track`, `Album`, `Artist`, `Playlist`, `Device`
- Decoupled from API response types (conversions in `EntityConversions.swift`, and for the
  partner APIs in `PartnerAPI/PathfinderEntities.swift` and `PartnerAPI/SpclientEntities.swift`)

**Services** (`Store/Services/`)
- Handle API calls and update AppStore on success
- Each service takes `AppStore` in its initializer, except `DeviceService`, which only
  transfers playback and writes its guess at the active device into `PlayerModel`
- Injected via `@Environment(XxxService.self)`
- Available services: `TrackService`, `AlbumService`, `ArtistService`, `PlaylistService`, `ProfileService`, `HomeService`, `SearchService`, `DeviceService`, `QueueService`

### Network Request Deduplication

Every fetch goes through `InFlightRequests` (`Store/Services/InFlightRequests.swift`), a
keyed single-flight registry. A second caller for the same key awaits the run the first
one started, and the run is an *unstructured* Task, so it is not cancelled when its
caller is — SwiftUI cancels a view's `.task` on teardown, and the detail views are torn
down routinely (selection changes, section switches, the 2→3 column flip). The result
lands in `AppStore` either way, and whatever view replaces the cancelled one reads it
from there.

```swift
try await albumRequests.run(albumId) {
    try await self.loadAlbum(albumId: albumId)
}
```

Requests that carry **many IDs at once** use `BatchInFlightRequests`
(`Store/Services/BatchInFlightRequests.swift`) instead, because one key to one run does
not fit them: track metadata and saved-status checks each cover a set of IDs, and the next
caller arrives with an overlapping but different set. It joins the runs already carrying
some of its IDs and starts one run for the remainder, which it hands to the operation:

```swift
try await metadataLoads.run(missingTrackIds) { uncoveredTrackIds in
    // fetch only the IDs no current run covers
}
```

Same guarantees as the keyed registry — unstructured runs, cache check before the run,
entries dropped on failure so the next caller retries. `TrackService` owns both batch
registries; route new track metadata through `ensureTracksLoaded(trackIds:)` rather than
adding a second fetch path.

Rules when adding a loading path:

- **A key means one postcondition.** `album:<id>` always means "metadata *and* tracks are
  in the store". Two operations that fetch different amounts may not share a key.
- **Check the cache before the run.** Return early when the store already holds what the
  key promises, as `ensureAlbumLoaded` does, so a cache hit costs no request at all.
- **A superseded run must not write.** `cancel(_:)` only asks; call
  `try Task.checkCancellation()` after the network call, before touching the store.
- **Cache what was fetched, not what is non-empty.** `detailsLoaded` / `tracksLoaded` are
  set by the load, so a genuinely empty album is not re-fetched forever.
- **Views read the store**, never a `@State` copy of an entity.
- **Views do not write the store.** A write belongs to the service that owns the fact, and a
  view calls the service, even for an optimistic write such as the order shown while a
  playlist row is dragged (`PlaylistService.previewMove`). What the player reports is followed
  by a service observing `PlayerModel` (`QueueService`), not by a view's `.onChange`. Navigation
  state, such as the search the sidebar reopens to, is the coordinator's, not the store's.

The store and the services are a `LoggedInSession`, which the app holds for as long as the
account is signed in (`AuthViewModel.sessions`), not a window: closing the window keeps them,
and a reopened one shows the same session. A window keeps only its navigation. So a service's
registries survive any view's recreation; `plans/done/section-request-pattern.md` has why they
must, and `plans/done/menu-commands-lose-the-session-with-the-window.md` why not the window.

## Debug Logging

Everything logs through `debugLog(module, message)` in `DebugLog.swift`. It writes to
**stderr** in Debug builds and compiles away to nothing in Release, so there is no log level
to set and no environment variable to pass — building Debug is the switch.

### Connect Trace Logging

Connect state transitions come from the modules that own them, so narrowing a run down means
filtering on the module prefix:

```bash
./path/to/Spotifly.app/Contents/MacOS/Spotifly 2>&1 \
  | grep -E 'SpircController|DealerConnection|LibrespotSession|Soloist'
```

- `SpircController` — registration, PutState reasons, the cluster it is answered with
- `DealerConnection` — the WebSocket: connection id, cluster pushes, the requests it answers
  without acting on, pings
- `LibrespotSession`, `LibrespotClient` — session lifecycle, recovery, the playback mirrored
  from the cluster
- `PlaybackViewModel` — where each play and command goes: the active device or Soloist
- `Soloist` — the download, the child process starting and exiting, and its own output
- `CommandServer` — the commands of the command-line tool

## Plans

`plans/` holds one Markdown file per problem, named after it, in one of two folders:

- `plans/open/` — not done: problems recorded but not planned, and those with a plan. Status
  says which, and ranks the ones being worked on. A plan being written lives on a
  `plan/<topic>` branch with a draft PR until it is merged.
- `plans/done/` — implemented. Kept because they record why the code does what it does, and
  code comments cite several. Move a plan here in the PR that finishes it, and set its status.

There is no index file; the folders are the index. A plan that no longer describes the code,
and whose reasoning nothing relies on, is deleted rather than kept, since git history has it.
Paths and plan names inside a done plan are as of when it was written, so a plan it names
may since have been deleted.

Every plan has the same structure:

```markdown
# <The problem, or what is built, in one line>

Status: **Open** or **Done**, then the date, PR or commits, and anything unconfirmed
Components: `the/files.swift` it touches
Found: <date>, <how it came up>

## Summary
## Problem
## Solution
## Verification
```

Anything else goes under one of the four as a `###` section. An open plan with no solution
yet says so under Solution and Verification rather than leaving them out.

## Changelog & Releases

### Changelog Management

- Keep `CHANGELOG.md` in this repo up to date with all changes (detailed, technical notes welcome)
- Use [Keep a Changelog](https://keepachangelog.com/) format with sections: Added, Changed, Fixed, Removed
- Add entries under `## [Unreleased]` as you work

### Release Process

When ready to release, run: `/release [version]` (e.g., `/release 1.1.5`)

This gives the version its changelog section, bumps `MARKETING_VERSION`, writes the summary for
`../homebrew-spotifly/CHANGELOG.md` (temporary) and commits both repos.

After the merge, push the tag `vX.Y.Z`. GitHub builds, signs and notarizes the version and
drafts the release; publishing the draft updates the cask. Create neither by hand. `RELEASE.md`
has the steps.

### About homebrew-spotifly

The `../homebrew-spotifly` repo is temporary scaffolding for the Homebrew tap. Once the app is accepted into official Homebrew, it will be deleted. Until then:
- Releases are published to **this repo** (ralph/Spotifly)
- The homebrew-spotifly repo only contains the tap's cask and a user-facing changelog
- Both changelogs are updated during `/release`
