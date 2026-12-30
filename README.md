<div align="center">

<img src="images/icon.png" width="128" alt="Spotifly icon">

# Spotifly

**Spotify, but it feels like a Mac app.**

A small, fast, native Spotify player for macOS, written in SwiftUI.
Open source, free, and made for people who like their Mac apps to feel like Mac apps.

[![Latest release](https://img.shields.io/github/v/release/ralph/Spotifly?label=release&color=1db954)](https://github.com/ralph/Spotifly/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/ralph/Spotifly/total?color=1db954)](https://github.com/ralph/Spotifly/releases)
[![Stars](https://img.shields.io/github/stars/ralph/Spotifly?style=flat&color=1db954)](https://github.com/ralph/Spotifly/stargazers)
![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-black?logo=apple)
[![MIT License](https://img.shields.io/github/license/ralph/Spotifly?color=blue)](LICENSE)

[**Download for Mac**](https://github.com/ralph/Spotifly/releases/latest) · [Website](https://spotifly.saltybytes.de) · [What's new](CHANGELOG.md)

```bash
brew install ralph/spotifly/spotifly
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/nowplaying-dark.webp">
  <img src="images/screenshots/nowplaying-light.webp" alt="Spotifly showing an album, the Now Playing panel and the player bar">
</picture>

</div>

## Why Spotifly

🍏 **A real Mac app.** SwiftUI from top to bottom: sidebar, toolbar, menus, light and dark
mode, the way macOS apps look and behave. No web view, no Electron.

🪶 **Small and quick.** It starts fast, scrolls smoothly, and stays out of the way.

🎧 **Spotify's own sound.** Spotifly plays through Soloist, Spotify's official player, so
what you hear is what Spotify sends. Choose the quality, up to lossless, in Settings →
Playback. Even out the loudness between songs, or give Spotifly an output device to itself.

📱 **The remote for everything.** Spotify Connect is built in: see every device on your
account, move playback to your phone or your speakers, and set their volume, all from the
Mac.

🔈 **Your choice of speaker.** Play Spotify on a different output than the rest of your Mac,
for example the headphones while everything else stays on the display's speakers.

🪟 **A miniplayer** that sits in a corner while you work, and a **Now Playing** panel with
the cover and what comes next.

⌨️ **Keyboard first.** Play, skip, like, search and move around without touching the
mouse.

<details>
<summary><b>And also…</b></summary>

- Your whole library: playlists, albums, followed artists and liked songs
- A start page with what you played recently and your top tracks and artists
- The queue, with drag-and-drop reordering
- Search across songs, artists, albums and playlists
- Media keys and the macOS Now Playing widget
- English, German and French

</details>

## Gallery

<table>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/home-dark.webp">
        <img src="images/screenshots/home-light.webp" alt="The start page">
      </picture>
      <p align="center"><b>Start page</b>: what you played, and what you play most</p>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/album-dark.webp">
        <img src="images/screenshots/album-light.webp" alt="An album">
      </picture>
      <p align="center"><b>Your library</b>, in a three-column layout</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/playingon-dark.webp">
        <img src="images/screenshots/playingon-light.webp" alt="Playing On: Spotify Connect devices and the output on this Mac">
      </picture>
      <p align="center"><b>Playing On</b>: every device, and the speaker on this Mac</p>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/playlist-dark.webp">
        <img src="images/screenshots/playlist-light.webp" alt="A playlist">
      </picture>
      <p align="center"><b>Playlists</b>, with every track a click away</p>
    </td>
  </tr>
</table>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="images/screenshots/miniplayer-dark.webp">
    <img src="images/screenshots/miniplayer-light.webp" width="600" alt="The miniplayer">
  </picture>
  <br><b>The miniplayer</b> (⌥⌘M)
</p>

<sub>The artists, albums and covers in these screenshots are invented. See
[Screenshots](#screenshots) below.</sub>

## Up and running in 5 minutes

You need a Mac with Apple silicon, **macOS 26** or later, and a **Spotify Premium** account.

**1. Install.** With [Homebrew](https://brew.sh):

```bash
brew install ralph/spotifly/spotifly
```

Or [download the latest release](https://github.com/ralph/Spotifly/releases/latest), unzip
it, and move `Spotifly.app` to your Applications folder.

**2. Sign in.** Open Spotifly, click **Connect with Spotify**, and allow it in the browser.
You can now browse your library and play on your other Spotify devices.

**3. Play on this Mac.** Spotifly plays through Soloist, Spotify's own player, which needs a
free key from Spotify. Spotifly downloads Soloist from Spotify and runs it for you:

1. Open **Settings → Playback**
2. Click **Get a Key from Spotify**, and create a key on Spotify's Soloist dashboard
3. Paste the key, and click **Download and Use**
4. Once, in the Spotify app on your phone (on the same network), choose **Spotifly** as the
   device

That's it. From then on, Spotifly plays on your Mac on its own.

## Keyboard shortcuts

Settings → Shortcuts lists them all.

| Playback | | Navigation | |
|---|---|---|---|
| Play / Pause | Space | Favorites | ⌘1 |
| Next track | ⌘→ | Playlists | ⌘2 |
| Previous track | ⌘← | Albums | ⌘3 |
| Like / Unlike | ⌘L | Artists | ⌘4 |
| Volume up / down | ⌘↑ / ⌘↓ | Search | ⌘F |
| Miniplayer | ⌥⌘M | Back / Forward | ⌘[ / ⌘] |
| Now Playing panel | ⌥⌘I | Refresh the start page | ⌘R |

## FAQ

<details>
<summary><b>Is this an official Spotify app?</b></summary>

No. Spotifly is an independent open-source project and is not affiliated with or endorsed by
Spotify. It uses your own Spotify account, and it plays with Spotify's own player, Soloist.
</details>

<details>
<summary><b>Do I need Spotify Premium?</b></summary>

Yes. Playing on demand, on this Mac or on your other devices, needs Premium.
</details>

<details>
<summary><b>Why do I need a key for Soloist?</b></summary>

Soloist is Spotify's player for third-party apps, and Spotify hands out a key for it on its
Soloist dashboard. The key is yours: Spotifly keeps it in your Mac's keychain. Without a key,
Spotifly still works as a remote for your phone, speakers and other Spotify devices.
</details>

<details>
<summary><b>Can I play on AirPlay speakers?</b></summary>

Yes, when macOS sends its sound there: choose the AirPlay speaker as the Mac's output in
Control Center. Spotify Connect speakers appear in Spotifly's **Playing On** list directly.
</details>

<details>
<summary><b>How do I update?</b></summary>

`brew upgrade spotifly`, or download the latest release again. [CHANGELOG.md](CHANGELOG.md)
says what changed.
</details>

<details>
<summary><b>Does Spotifly collect any data?</b></summary>

No. There are no analytics and no tracking. Spotifly talks to Spotify, and to nothing else.
</details>

## Development

Spotifly is SwiftUI with Swift 6 strict concurrency, built with Xcode 27. Its Spotify Connect
is written in Swift, following the protocol work of
[librespot](https://github.com/librespot-org/librespot). [DEVELOPMENT.md](DEVELOPMENT.md)
has the build instructions and the architecture.

Issues and pull requests are welcome.

### Screenshots

The screenshots come from a Debug build's demo mode: `SPOTIFLY_DEBUG_DEMO=<absolute path to demo/>` signs the
app in to an invented library with no account and no network. [`demo/`](demo/) holds the
library and the covers, which [`demo/make-covers.swift`](demo/make-covers.swift) draws.

## Acknowledgements

Spotifly's Spotify Connect follows the protocol work of
[librespot](https://github.com/librespot-org/librespot). Playback on this Mac is Spotify's
[Soloist](https://developer.spotify.com/dashboard/soloist), which Spotifly downloads from
Spotify.

---

<div align="center">

**If Spotifly makes your Mac a little nicer, give it a ⭐.** It helps other people find it.

MIT License, see [LICENSE](LICENSE).

</div>
