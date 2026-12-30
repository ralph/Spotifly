# Development Guide

How Spotifly is put together, and how to build, run and debug it.

## Architecture

Spotifly is a SwiftUI app with no dependencies outside Apple's SDKs. It plays no audio
itself: Spotify's Soloist, which it downloads from Spotify and runs as a child process, is
this Mac's player. Everything else it needs from Spotify — signing in, the library, search
and Spotify Connect — it speaks itself, in Swift.

```
 SwiftUI views ── view models ── AppStore + services (Store/)
                                      │
   ┌──────────────────┬───────────────┴──────┬──────────────────────────┐
   │                  │                      │                          │
   Auth/              PartnerAPI/            SpotifyPlayer (facade)     Soloist/
   one OAuth grant,   pathfinder GraphQL,    │                          SoloistEngine runs
   loopback redirect  spclient REST and      SwiftLibrespot/            Spotify's Soloist,
                      connect-state          LibrespotClient            the player, as a
                      commands               └── LibrespotSession       child process
                                                 ├── DealerConnection (WebSocket)
                                                 └── SpircController (hidden device)
```

| Where | What it does |
|---|---|
| `Spotifly/Auth/` | One OAuth grant (PKCE) against Spotify's own desktop client id, redirected to a one-shot listener on a loopback port. That single token is the bearer for every HTTP API and the dealer; tokens live in the keychain. |
| `Spotifly/PartnerAPI/` | The APIs Spotify's own clients use: pathfinder GraphQL at `api-partner.spotify.com` for search and the start page, and spclient REST for the library, the album, artist and playlist pages, and everything else. Every play, transport command and transfer goes over spclient's connect-state (`SpclientAPI.swift`). |
| `Spotifly/WebAPI/` | The public Web API, with the listener's own app: its grant (`WebAPIAccount`, PKCE in an `ASWebAuthenticationSession`, tokens in the keychain) and the client for search and the top tracks and artists. Used instead of pathfinder for those once the app is connected in Settings → General. Its token is the only one sent to `api.spotify.com`; the keymaster token never is. |
| `Spotifly/Store/` | The normalized `AppStore` and the services that fill it, and `PlayerModel`, which holds what the UI shows of the player — see `AGENTS.md`. |
| `Spotifly/SpotifyPlayer.swift` | The static facade over `LibrespotClient.shared`: the session's lifecycle, transfers, and the tracks an album or playlist queues as. The client publishes its state as snapshots, which `PlayerModel` applies on the main actor. Plays and commands do not go through it: `PlaybackViewModel` sends them over connect-state, to the active device or to Soloist. |
| `Spotifly/Soloist/` | `SoloistEngine` runs Spotify's Soloist, the only player, as a child process, with the key the user enters in Settings → Playback, from Spotify's Soloist dashboard. `SoloistInstaller` downloads it from Spotify and checks that Spotify signed it. Soloist is a Connect device like any other; its loopback WebSocket only says whether it is paired. See `plans/done/soloist-playback.md`. |
| `Spotifly/SwiftLibrespot/` | Spotify Connect, as a controller. A Swift port of [librespot](https://github.com/librespot-org/librespot)'s protocol handling, which is where the type names come from. It plays nothing. |
| `…/Core/`, `…/Public/` | `LibrespotSession` owns the dealer and Spirc for one login. `LibrespotClient` mirrors the cluster into `PlayerSnapshot`s, with the device list, and recovers the session after sleep or a lost connection. |
| `…/Network/` | `APResolver`, for the dealer and spclient endpoints, and `SPClient`, spclient's context resolver, which says what tracks an album or playlist queues as. |
| `…/Dealer/`, `…/Connect/` | The dealer WebSocket, which pushes the cluster and whose requests are answered without being acted on, and `SpircController`, which registers this session's hidden device and keeps it on the cluster with a heartbeat. |
| `…/Proto/` | A small hand-written protobuf reader and writer, and the messages built with it. |

## Prerequisites

- Xcode 27 or later, for the macOS 27 SDK
- A Mac with Apple silicon. The app runs on macOS 26 and later; Xcode 27.3 needs 26.6
- A Spotify Premium account, and a key from Spotify's Soloist dashboard for Settings →
  Playback, to play on this Mac

## Building

Open `Spotifly.xcodeproj` and build (⌘B), or:

```bash
xcodebuild -scheme Spotifly -destination 'platform=macOS' build
```

The unit tests:

```bash
xcodebuild -scheme Spotifly -configuration Debug test -destination 'platform=macOS' -only-testing:SpotiflyTests GENERATE_INFOPLIST_FILE=YES
```

They run inside the app (`TEST_HOST`). Hosting them, it opens an empty window and does not sign
in, so a test run leaves the Debug app you have open, and its Connect device, alone.

Format Swift before committing:

```bash
swiftformat --swiftversion 6.4 .
```

## Running and debugging

Debug builds log to stderr through `debugLog`, which compiles away in Release. Run the
binary directly to read it, and filter by module — `AGENTS.md` lists the prefixes:

```bash
"$(xcodebuild -scheme Spotifly -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{print $3}')/Spotifly.app/Contents/MacOS/Spotifly" 2>&1 | grep -E 'Soloist|SpircController'
```

### The command-line tool

Started with a command, the app's executable is the command-line tool instead
(`Spotifly/CommandLine/`). A script in the app, `Contents/Resources/spotifly`, starts it, and a link
in your PATH goes to the script. Settings → Command Line makes that link. The tool controls the
running app, so playback can be tested without the UI:

```bash
ln -s "<the build>/Spotifly.app/Contents/Resources/spotifly" ~/.local/bin/spotifly
spotifly play https://open.spotify.com/album/4m2880jivSbbyEGAKfITCa
spotifly status --json
```

`spotifly --help` lists the commands. A command that worked was accepted by Spotify, and its effect
shows a moment later, so a test polls `status`. That also names the process id, for measuring. The
first Spotifly to start answers, and one started beside it does not.

`SpotiflyTests/test-cli.sh <the build>/Spotifly.app` tests the script and the tool's own part. It
reaches no running Spotifly.

### Debug switches

Debug builds also read a few environment variables that drive playback without the UI:

| Variable | Effect |
|---|---|
| `SPOTIFLY_DEBUG_QUEUE_AFTER=<s>` | Queues a track, then an album |
| `SPOTIFLY_DEBUG_OPEN=<uri>` | Opens a `spotify:album:`, `spotify:artist:` or `spotify:playlist:` page, for an id nothing in the app leads to |
| `SPOTIFLY_DEBUG_DEVICE_ID=<id>` | Registers the hidden device under another id, so a second instance is a second controller |
| `SPOTIFLY_DEBUG_REINIT_AFTER=<s>` | Rebuilds the session as Speakers → Reconnect does, and logs the bar's track before and after |
| `SPOTIFLY_DEBUG_RESUME_AFTER=<s>` | Presses Play, as the bar's button does: a resume on the active device, or with none, a transfer of the last playback to Soloist |
| `SPOTIFLY_DEBUG_DEMO=<folder>` | Signs in to the invented library in `<folder>`, normally `demo/`, with no account, no network and no Soloist: the README's screenshots. See below |

Connect only shows its problems with a second device, such as Spotify's web player. A
second instance under `SPOTIFLY_DEBUG_DEVICE_ID` is not a second player: it runs Soloist
from the same folder, and stops the first instance's Soloist to start its own.

### Screenshots

The README's screenshots show the demo mode, so they show no one's real music and look the
same on every Mac. `demo/library.json` lists the invented artists, albums, playlists, liked
songs, devices and the song playing; `demo/make-covers.swift` draws every cover from it:

```bash
swiftc -O demo/make-covers.swift -o /tmp/make-covers && /tmp/make-covers demo
```

Launch the Debug build through LaunchServices, so its window is the active one, in English
and in the look you want (`-appearanceMode light` or `dark`, the app's own setting):

```bash
open -n --env SPOTIFLY_DEBUG_DEMO="$PWD/demo" -a "$(xcodebuild -scheme Spotifly -showBuildSettings 2>/dev/null | awk '/ BUILT_PRODUCTS_DIR /{print $3}')/Spotifly.app" \
  --args -AppleLanguages "(en)" -AppleLocale en_US -appearanceMode light
```

The song restarts every minute, so the bar stays mid-song. Capture a window with its shadow
and without the pointer by its window id (`screencapture -x -l<id> shot.png`), and convert it
for the README with `cwebp -q 90 -m 6 -alpha_q 100`. Nothing plays and nothing is fetched,
so search and playing show nothing. Nothing reaches the
account either: there is no access token, Soloist does not start, and Sign Out leaves the
real login alone. The demo shares the real app's keychain and defaults.

Three things to know about signing in:

- **One grant per account.** Spotify keeps a single live refresh token per account and
  client id, and rotates it on every refresh. Anything else signed in with the same
  client id — Spotifly on another Mac, a probe — revokes this one's when it refreshes, and
  the app then signs out.
- **Release and development builds share their data.** The app is not sandboxed, and both
  builds have the bundle id `rvdh.Spotifly`. So they use the same folder,
  `~/Library/Application Support/Spotifly/`, and the same preferences,
  `~/Library/Preferences/rvdh.Spotifly.plist`. They also share the keychain items. A
  Developer ID build and a locally signed one have different signatures, so macOS can ask
  whether one may read the item the other wrote. The app waits until someone answers.
- **Soloist signs in on its own**, through Connect pairing: choose "Spotifly" once in the
  Spotify app on a phone on the same network. It keeps that login in its data folder,
  `~/Library/Application Support/Spotifly/Soloist/`.

## Performance

[`docs/cpu-benchmark.md`](docs/cpu-benchmark.md) records CPU measurements of the removed
built-in player. Its scripts are in git history.
