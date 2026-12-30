# A command-line tool that controls Spotifly

Status: **Open**. Steps 1 and 2 and the settings of step 4 are built (2026-12-30), step 3 is not.
One question is open, and needed before step 3: "Searches in the recent list"
Components: `Spotifly/SpotiflyApp.swift`, `Spotifly/ViewModels/PlaybackViewModel.swift`,
`Spotifly/Store/Services/SearchService.swift`, `Spotifly/Views/PreferencesView.swift`, a new
`Spotifly/CommandLine/`, and `Casks/spotifly.rb` in the tap
Found: 2026-12-30, Ralph's wish to control Spotifly from other apps

## Summary

`spotifly` in a shell controls the running app: play, pause, skip, volume, search, and what plays
now. It is for three uses:

- **An agent**: "play the album Kid A in Spotifly" becomes a search and a play.
- **Other apps** that can run a command, such as launchers and scripts.
- **Our own tests**: start the app, do something, read the state, and measure CPU and memory
  meanwhile.

The tool is the app's own executable, started by a small script in the app. It sends one command to
the running app over a local socket, prints the answer and exits.

## Problem

Outside its window, Spotifly can be controlled only by the media keys and Control Center. They
cannot search, start an album, set the volume or say what plays. The app's URL scheme,
`de.rvdh.spotifly://`, only brings the window forward.

What the code already gives, read on 2026-12-30:

- The app is not sandboxed, so it can listen on a socket and create a link.
- The session, the search service and Soloist start with the sign-in (`AuthViewModel.startSession`)
  and outlive the window. Commands work with the window closed.
- `PlaybackViewModel` has a function for nearly every command.

What is missing:

- **Most commands do not say how they ended.** `sendTransportCommand` returns whether a command was
  issued. A failure goes to `errorMessage`, which the player bar shows, and a refusal by Spotify
  only to the log. The volume drops its error (`try?`), and seek and volume are debounced.
- **Search answers the window, not a caller.** `SearchService.search(query:)` puts its results into
  the store as the page's results. It does nothing while another search loads.

## Solution

### One executable, two roles

A new `@main` type, `Launcher`, looks at the arguments. If the first one is a command, the process is
the tool, and SwiftUI never starts. Otherwise it calls `SpotiflyApp.main()`. Options with a single
dash, such as `-AppleLanguages`, come from macOS and Xcode and are for the app.

The link in the PATH goes to a script, `Contents/Resources/spotifly`, which starts the executable
inside the app. This is how Ralph's other apps do it (his `app-cli` skill, first in Heifify), and so
are the options, the exit codes and the JSON's `schema` number. The first version linked to the
executable and looked at the name it was started by.

Why not a second executable in the bundle: it needs a target, a copy phase and its own signature in
`release/build.sh`, which signs only the app today. With one executable, the tool and the app also
share the command types and cannot differ in version, except while an old app still runs after an
update. An app that does not know a command says so and asks for a restart of Spotifly.

Tried on 2026-12-30:

- Through a link to the executable, `Bundle.main` is the folder of the link, not the app. Through the
  script it is the app. The tool's own texts are in English only.
- A small unsigned program that links SwiftUI, AppKit and MediaPlayer took 7 ms per start, one with
  Foundation only 3 ms. The size of the app's executable does not speak against this.

### The connection

The app listens on `~/Library/Application Support/Spotifly/control.sock` with `NWListener`, as
`LoopbackCallbackServer` does on a port. A throwaway program confirmed that `NWListener` takes a
socket file. The tool sends one line of JSON and gets one line back.

- Only this user can reach the socket: `~/Library` is closed to others. Any program of this user can
  use it. That lets it control the music, and no answer ever holds a token or the Soloist key.
- A socket file left by a crash is replaced. If another Spotifly answers on it, the new one leaves it
  alone and does not listen. A Debug build therefore does not take over from the installed app.
- The unit-test host and the demo mode do not listen.

If no app answers, commands that play start the app the link belongs to, hidden and without
taking the focus. They wait up to 20 seconds until it can play. `status`, `pause` and the others
start nothing and say that Spotifly is not running.

### Commands

| Command | Does |
| --- | --- |
| `play` | Resumes |
| `play <uri or link>` | Plays a track, album, artist or playlist |
| `play --album "Kid A"` | Plays the first match, and prints which; also `--track`, `--artist`, `--playlist` |
| `pause`, `next`, `previous` | As the media keys do |
| `seek 1:30` | Moves within the track |
| `volume`, `volume 40`, `volume +10` | Reads or sets the active device's volume |
| `shuffle on\|off`, `repeat off\|all\|one` | Sets the mode |
| `queue add <uri or link>` | Adds a track, or an album's or playlist's tracks |
| `search "Kid A" [--type album]` | Lists matches with their URIs |
| `devices`, `device <name or id>` | Lists the Connect devices, or moves playback to one |
| `status` | Track, position, device, volume, and whether the app is signed in and Soloist ready |
| `quit` | Quits as ⌘Q does, so Soloist stops too |

Every command takes `--json`. `status --json` includes the process id, for measuring. The exit code
is 0 for success, 1 for a failure, 3 when Spotifly does not run, and 64 for a wrong call. A failure
has a fixed code in the JSON, such as `not_signed_in`, `no_active_device` or `declined`, next to the
text.

Success means that Spotify accepted the command. The new state arrives with the next cluster report,
so a `status` sent at once can still show the old one. A test must poll `status`. Spotify accepts a
play of an album that does not exist, too, and what played before plays on.

Volume needs an active device, as the slider does. Without one the command fails with
`no_active_device`.

Links are `open.spotify.com` addresses. `SpotifyURI.trackId(from:)` reads only those of a track, so
`SpotifyURI` needs the same for the other kinds.

With these commands, the Debug build's `SPOTIFLY_DEBUG_AUTOPLAY` and `SPOTIFLY_DEBUG_PAUSE_AFTER`
(`LoggedInLifecycleModifier`) have no use left and are removed in step 2, with
`SPOTIFLY_DEBUG_NEXT_AFTER`, which needs the autoplay, and `SPOTIFLY_DEBUG_TRANSFER_TO`, which
`device` replaces.

### Commands that answer

The sending part of `PlaybackViewModel` becomes `async throws`, and the window's functions call it
and show the error as they do now. The command layer calls the same part and returns the error to the
tool, so it does not appear in the player bar. Which device a command goes to stays decided in one
place (`playbackDevice`). Seek and volume from the tool skip the debounce.

### Search

The part of `SearchService` that fetches becomes a function that returns `SearchResults`. The search
page and the tool both use it. The tool's results do not replace the page's, and a running search on
the page does not block it. It uses the same source as the page, the listener's own Web API app if
there is one.

### Searches in the recent list

**Open, Ralph's decision.** Should a search from the tool appear among the recent searches on the
search page? The first idea was to keep them out. Ralph is not sure: he usually started the search
himself, through an agent, and wants to know what was searched for.

What matters for the choice:

- The app cannot tell an agent from Ralph typing in a shell. It only knows "window" or "tool".
- The list keeps ten entries. An agent that tries five spellings pushes out half of them.
- `play --album "Kid A"` searches too, though nobody asked for a list of matches.

| Option | For | Against |
| --- | --- | --- |
| A. Same list, no difference | Everything is visible, and a click repeats it. One line of code | An agent's attempts push out the searches typed in the window |
| B. Same list, with a small terminal symbol | As A, and shows where a search came from | The stored list needs an origin per entry; the pushing out stays |
| C. A list of its own below | Nothing is pushed out | A second list on the page, mostly empty for people who don't use the tool |
| D. Not listed | The list stays as it is | Nobody sees what an agent searched for |

Proposal: start with A, for `search` and for `play` by name. It matches the wish to see everything
and is the least code. If the attempts turn out to crowd the list in daily use, B or a longer list
can follow. The choice is made in one place, after the shared fetch, and blocks nothing else.

### The link

- **Homebrew**: the cask gets `binary "#{appdir}/Spotifly.app/Contents/Resources/spotifly"`. It must
  not come before the release that has the tool: 2.1.0 has no such script. `cask.yml` changes only
  the version and the checksum, so this is one commit by hand in the tap, right after that release is
  published.
- **Settings → Command Line**: a tab that links to the script from a folder the user picks, with
  `/opt/homebrew/bin` offered first. It also copies the `sudo` line for `/usr/local/bin`, since that
  folder belongs to root, and the script's full path for use without a link. It replaces a link to a
  Spotifly, and never another file. The tab is the install window of the `app-cli` skill, with the
  texts in the app's own catalog.
- Both make the same link, and Homebrew accepts one that already points to its target, by its source
  code.
- macOS can run an app from a random read-only path until it is moved to Applications. The tab then
  asks to move it, and offers no link.

### Not chosen

- **The URL scheme**: it gives no answer, and any web page can open such an address.
- **AppleScript**: macOS asks for permission for each app that controls another, and it needs a
  scripting definition next to SwiftUI.
- **App Intents**, for Shortcuts and Siri: a possible later addition on the same commands. A shell or
  an agent would need a shortcut made by hand first.

### Steps

One PR each, in this order:

1. Playback commands that report how they ended. Nothing changes in the window.
2. The two roles, the socket, and every command except the ones that search. The link is made by hand.
3. `search` and `play` by name, with the decision on the recent list.
4. The Settings tab, the README and the website. The cask line follows the release.

## Verification

Unit tests:

- [x] Arguments become the right command, and a wrong call names what is wrong.
- [x] Commands and answers survive the way through JSON; an unknown command gets its error.
- [x] A refusal and a missing device each reach the caller with their code.
- [ ] The window still shows a failed command in the player bar, and still only logs a refusal.
- [ ] The tool's search leaves the page's results alone and works while the page searches.
- [x] The link button replaces an old Spotifly link and refuses any other file.

Live, quietly, on Soloist. Done with a Debug build on 2026-12-30 where ticked:

- [x] Every command once, with the window open, and `play`, `pause` and `status` in an app the tool
      started hidden, which shows no window. Moving playback to another device was not tried.
- [x] `play <uri>` and `play` with Spotifly not running: it plays after 1.3 s at most, hidden. The
      screen was locked, so whether the focus stays was not seen.
- [ ] The same commands after closing the window.
- [ ] `play --album` with Spotifly not running: it starts hidden, plays, and does not take the focus.
- [ ] While a phone is active: pause and volume act on the phone, and `play <uri>` plays on Soloist.
- [x] Without Soloist: a clear error, no hanging.
- [ ] Signed out: the same.
- [x] `quit` leaves no Soloist process.
- [x] A second Debug build started beside a running one does not take its socket.
- [ ] From an agent with its own sandbox: whether it may use the socket. Unknown so far; if not, the
      README says what to allow.
- [ ] A release build through the Homebrew link, and through the button on a Mac without Homebrew.
