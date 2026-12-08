# The README's screenshots come from a demo mode with invented music

Status: **Done**, 2026-12-08, branch `feature/readme-demo-mode`
Components: `Spotifly/Store/DemoLibrary.swift`, `Spotifly/ViewModels/AuthViewModel.swift`,
`Spotifly/Store/Services/ProfileService.swift`, `Spotifly/Soloist/SoloistEngine.swift`,
`demo/`, `README.md`, `images/`
Found: 2026-12-08, Ralph asked for a README that is "welcoming and beautiful and sexy and fun"

## Summary

A Debug-only demo mode, `SPOTIFLY_DEBUG_DEMO=<folder>`, signs the app in to an invented
library: six artists, twelve albums, four playlists, liked songs, four Connect devices and a
song playing. Every cover is drawn in code. The new README's screenshots, light and dark,
are taken in it.

## Problem

The README's screenshots showed Ralph's own library, with real artists and their artwork,
and only in light mode. Retaking them with real music would put other people's artwork into
the repo. Faking it by hand would need retouching every time the UI changes.

## Solution

### Invented music, drawn in code

`demo/library.json` holds the library. `demo/make-covers.swift` draws every album cover, artist
picture, playlist cover and the profile picture with CoreGraphics and CoreText, in ten
styles (sunset, waves, glow, type, stripes, grid, blobs, rings, orbit, playlist), seeded by
the id, so a run always gives the same pictures. No AI image generation and no stock art.
Album covers do not imitate real albums. Ralph chose this over Figma's paid image generation.

Artist pictures use another style than the artist's own albums. Silhouettes were tried and
read as a missing profile picture.

### The demo session

`DemoLibrary` is compiled only in Debug. When the variable is set:

- `AuthViewModel.loadFromKeychain` reports signed in without reading the keychain, and
  `startSession` fills the session's store instead of initializing the player and starting
  Soloist.
- The store gets the entities and every flag a load checks before it fetches:
  `detailsLoaded` and `tracksLoaded`, the library lists' pagination loaded to the end,
  `hasLoadedHome`, the top content for every range, and the profile through
  `ProfileService.showDemo`, which also sets its private `answered`. So a view's load finds
  its answer in the store, and no request is made: the demo run's log has no `[GET]` or
  `[POST]` line.
- `PlayerModel.apply` gets a snapshot: connected, the four devices with this Mac active, the
  song playing at 1:37, and its album as the queue. It is applied again every minute, so the
  bar stays mid-song while the screenshots are taken.
- `SoloistEngine.showDemo` sets the device id the device list names as this Mac, and the
  status to ready, so Playing On shows "This Mac" without running Soloist.

Covers are file URLs in `ImageSet`s, which `AsyncImage` loads like any other.

### Nothing reaches the account

The Debug build shares the release app's keychain, defaults and Application Support folder,
and the demo may run beside it. The code review found that the first version let a click
reach the real account: Next sent a real connect-state command with the keychain's grant,
the output picker restarted the real Soloist, and Sign Out cleared the real login. So, in
demo mode:

- `KeymasterSession.accessToken` throws `noGrant`, so no Spotify request can be sent. A skip
  fails with "not authorized", which the bar already handles.
- `SoloistEngine.start` and `chooseOutput` return at once.
- `AuthViewModel.logout` only ends the demo, and stops its replay loop.

### The README

A centred hero (icon, tagline, download link, the `brew` line, badges, and a light/dark
`<picture>` of the album with the Now Playing panel), "Why Spotifly", a gallery, a
five-minute setup, the shortcuts, an FAQ, and a call to star the repo. The 18 screenshots,
nine views in light and dark, are WebP with alpha (3.7 MB together) in `images/screenshots/`.
The README uses twelve of them. The rest are for the website (`plans/open/product-website.md`).

## Verification

- Next pressed in the demo: the log shows the command failing before it is sent, "This Mac
  has not been authorized for playback yet".
- Debug build, run with `SPOTIFLY_DEBUG_DEMO=demo` in light and dark: the start page, an
  album, the Now Playing panel, Playing On with the output picker, the queue, a playlist, an
  artist, Favorites and the miniplayer all show the invented library. No request in the log.
- Without the variable nothing changes: every hook is inside `#if DEBUG` and returns early
  only when `DemoLibrary.isOn`. The test suite passes. A normal launch was not run for
  this, as it would use the account's grant.
- `DEVELOPMENT.md` has the commands, under Running and debugging → Screenshots.
