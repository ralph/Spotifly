# Move what spclient can serve off pathfinder

Status: **Done** 2026-12-22, all six steps merged: writes (#258), library (#259, #260), album
(#261), profile (#262), playlist page (#263), Liked Songs (#264), artist page (#265), recently
played (#266), and the listener's own Web API app (#267). Search and the top lists stay on
pathfinder while it answers and no app is connected (Ralph, 2026-12-21). What was not checked is
at the end.
Components: `Spotifly/PartnerAPI/PartnerAPI.swift`, `Spotifly/PartnerAPI/PathfinderOperations.swift`,
`Spotifly/PartnerAPI/Pathfinder*.swift`, `Spotifly/PartnerAPI/SpclientAPI.swift`,
`Spotifly/PartnerAPI/SpclientEntities.swift`, `Spotifly/Store/Services/AlbumService.swift`,
`ArtistService.swift`, `PlaylistService.swift`, `TrackService.swift`, `HomeService.swift`,
`ProfileService.swift`, `SearchService.swift`; for the guided setup also `Spotifly/Views/SearchResultsView.swift`,
`Spotifly/Views/PreferencesView.swift` and the Web API client and grant in `Spotifly/WebAPI/`
Found: 2026-12-21, measuring the rename to Songfly (`plans/open/rename-to-songfly.md` on the
local branch `rename/songfly`, not merged)

## Summary

Almost everything the app shows comes from pathfinder, Spotify's GraphQL API at
`api-partner.spotify.com`. Pathfinder answers the app only because its User-Agent starts with
`Spotifly/`. Under another name it refuses every query. spclient, the REST API the app already
uses for track metadata, playback and playlist attributes, accepts any name and serves albums,
artists, playlists, the library, the profile and the recently played contexts. This plan moves
those to spclient. Search and the top tracks and artists stay on pathfinder: spclient has no
replacement for them. When pathfinder refuses them, the app explains that search needs the
user's own app in Spotify's developer dashboard, walks them through registering it, and then
searches through the Web API with its client id. Everyone pathfinder still answers sees no
change. The app then works without pathfinder; search needs that one-time setup.

## Problem

### Pathfinder accepts the app because of its name

Measured on 2026-12-12 and 2026-12-21 with a Debug build, opening one album page per run:

| User-Agent | pathfinder queries | answered 403 |
|---|---|---|
| `Spotifly/14 CFNetwork/3896.200.61 Darwin/27.2.0` | 8 | 0 |
| `Songfly/14 CFNetwork/3896.200.61 Darwin/27.2.0` | 7 | 7 |
| `Songfly/…` without `App-Platform`, `Origin` and `Referer`, singly or together | 8 per run | 8 per run |

The answer is `403 {"error":{"status":403,"message":"Client/request not allowed"}}`. Spotify's
rule is not known. Probing which User-Agents pass was stopped as getting around an access
control. What the measurements show is enough: the app works because of its name, and Spotify
can change the rule at any time. Spotify's Developer Policy, in force from 7 January 2027,
also asks for a name that does not begin with "Spot". Today the app cannot follow that rule
without losing these pages.

### Persisted queries rotate

Every pathfinder operation carries a SHA-256 hash of a query that Spotify stores. Spotify
changes the hashes when it ships a new web client (`plans/done/single-grant-partner-api.md`).
A rotated hash breaks one operation until the app ships a new one. spclient's REST paths have
no such hash.

### What goes through pathfinder

| Operation | `PartnerAPI` call | Used by |
|---|---|---|
| `searchTracks`, `searchAlbums`, `searchArtists`, `searchPlaylists` | `searchTracks` … `searchPlaylists` | search |
| `getAlbum` | `album` | `AlbumService` |
| `queryArtistOverview`, `queryArtistDiscographyAll` | `artist`, `artistDiscography` | `ArtistService` |
| `fetchPlaylist`, `fetchPlaylistContents` | `playlist`, `playlistDetails`, `likedSongs` | `PlaylistService`, `TrackService` |
| `addToPlaylist`, `removeFromPlaylist`, `moveItemsInPlaylist` | same names, `moveInPlaylist` | `PlaylistService` |
| `libraryV3` | `libraryPlaylists`, `libraryAlbums`, `libraryArtists` | the library services |
| `areEntitiesInLibrary`, `addToLibrary`, `removeFromLibrary` | `entitiesInLibrary`, `addToLibrary`, `removeFromLibrary` | `TrackService`, `AlbumService`, `ArtistService` |
| `home` | `home` | `HomeService`: only its recently played shelf is shown |
| `userTopContent` | `topContent` | `HomeService`: top tracks and artists by time range |
| `profileAttributes` | `profile` | `ProfileService` |

## Solution

### What spclient replaces, measured

Measured on 2026-12-21 with the Debug build of `rename/songfly`, under its own User-Agent
`Songfly/…`, with Ralph's account. Reads only:

| pathfinder today | spclient | answer |
|---|---|---|
| `getAlbum` | `GET metadata/4/album/{gid}?market=from_token` | 200, JSON, tracks as gids |
| artist overview, discography | `GET metadata/4/artist/{gid}?market=from_token` | 200, JSON, top tracks by country, album groups |
| playlist, playlist details | `GET playlist/v2/playlist/{id}?decorate=revision,attributes,length,owner` | 200, JSON, attributes and item uris |
| `libraryV3` playlists | `GET playlist/v2/user/{user}/rootlist?decorate=…&from=&length=` | 200, JSON, in pages |
| `libraryV3` albums, Liked Songs | `POST collection/v2/paging`, set `collection` | 200, protobuf, uris with times added |
| `libraryV3` artists | `POST collection/v2/paging`, set `artist` | 200, protobuf |
| `profileAttributes` | `GET user-profile-view/v3/profile/{user}` | 200, JSON, name and image |
| `home`, recently played shelf | `GET recently-played/v3/user/{user}/recently-played?format=json` | 200, JSON, context uris |
| search | `GET searchview/km/v4/search/{q}`, three sets of parameters | 400 |
| `userTopContent` | none found | — |

The username these paths take is `KeymasterSession.username`, so nothing waits for the profile.

### The writes, measured

Measured on 2026-12-21 with a Debug build of `main`, on a test playlist created for it and
never added to the library (`spotify:playlist:4XvgXXoI69CKVp06OyQPQ5`, still in the account,
not in the rootlist), and on one track not saved before (`0VjIjW4GlUZAMYd2vXMi3b`):

| pathfinder today | spclient | answer |
|---|---|---|
| `addToPlaylist` | `POST playlist/v2/playlist/{id}/changes`, `ADD` with `addLast: true` | 200; a second `ADD` of the same uri adds a second row |
| `moveItemsInPlaylist` | same path, `MOV` with `fromIndex`, `length`, `toIndex` | 200 with `baseRevision`; 400 without |
| `removeFromPlaylist` | same path, `REM` with `fromIndex`, `length: 1` and the row's uri in `items` | 200 with `baseRevision`; removes that row only, not the other copy of the song |
| — | `REM` naming another song than the row holds | 400, nothing removed |
| `addToLibrary` | `POST collection/v2/write`, set `collection`, item with `added_at` in seconds | 200, empty body |
| `removeFromLibrary` | same, item with `is_removed: true` | 200, empty body |
| `areEntitiesInLibrary` | `POST collection/v2/contains`, set `collection`, items by uri | 200, one bool per uri; confirmed false, true after saving, false after removing |

Three details decide whether a change is accepted:

- **`baseRevision` goes at the top of `ListChanges`, beside `deltas`**, not inside a delta. Inside
  a delta it is ignored and a `MOV` or `REM` gets 400. `ADD` needs none, which is why the
  app's attribute changes work without it today. The revision is the one the playlist answered
  last; read it again before a change if the app's copy may be old. Spotifast sends removals
  the same way (`removal_changes` in `src/session_reads.rs`).
- **A removal names the row by index and its song.** Without `itemsAsKey` it removes the rows
  from `fromIndex`, and the service refuses it if the song at that index is not the one named.
  So a playlist that changed under the app fails safely instead of losing the wrong row. With
  `itemsAsKey` it would remove every copy of the song, which the app does not want.
- **Rows have ids.** Every row carries `attributes.itemId`, base64. It is the same value
  pathfinder calls `uid`, in hex: `ulTt4r2FrpM=` is `ba54ede2bd85ae93`. The app's rows can keep
  their uid and convert it.

The rootlist writes (`playlist/v2/user/{user}/rootlist/changes`) and the attribute changes were
already on spclient before this measurement.

### What the move costs

- **Hydration.** spclient names tracks, albums and artists by gid or uri. Pathfinder sends them
  with their names and images. A playlist of 50 tracks becomes one playlist request plus the
  track metadata, which `TrackService.ensureTracksLoaded(trackIds:)` already batches and
  deduplicates. Today it sends one `metadata/4/track` request per track. If that is too slow,
  `extended-metadata/v0/extended-metadata` takes many uris in one protobuf request (libspot
  and Spotifast use it).
- **Images.** Covers and portraits arrive as file ids, not urls (`cover_group`,
  `portrait_group`). The url is built from the id.
- **Protobuf.** `collection/v2` speaks protobuf only. The app's own reader and writer in
  `SwiftLibrespot/Proto/Protobuf.swift`, which `PlaybackSettings.swift` already uses, is
  enough. Use a real response as the test fixture.
- **Track identity: measured, no change.** The app keeps the id a list names (`AGENTS.md`,
  "Track identity is the saved id"). Measured on 2026-12-21 with the known pair ("The Letter", original
  `459GknUJgpky3io0y482bi`, DE substitute `7FcObTmCbQYyC8qzlTL2SE`):

  | request | answer |
  |---|---|
  | `metadata/4/track` for the original | the original, with `restriction` and the substitute under `alternative` |
  | `metadata/4/track` for the substitute | the substitute, no restriction, on album `3daDaRtJ2vfqBLwMYEgRrn` |
  | `metadata/4/album/0Pp0Rf05GuUQfeksQnVV0G`, the original's album | lists the original |
  | `metadata/4/album/3daDaRtJ2vfqBLwMYEgRrn`, the substitute's album | lists the substitute |
  | pathfinder `getAlbum` for each of the two albums | the same as spclient: each lists its own |
  | pathfinder `searchTracks` | the substitute |

  The two are separate albums of the same name, and each names its own recording, in spclient
  and in pathfinder alike. So moving the album page to spclient changes no id the app shows
  today. A track reached on the original's album is the original, as it is now. `alternative`
  is there if the app ever wants to say which recording plays instead.
- **Fields pathfinder has and spclient may not.** Check each view for what it reads: release
  dates in the shape `PathfinderReleaseDate` decodes, playability (spclient gives
  `isWithheld`, which `Track(spclient:id:)` already maps), owner names of playlists, and
  artist images inside album and track rows.

### Whether the move makes anything worse

It should not, and each step ships only once it is shown not to. The goal is the same pages
with the same items, from a source that does not depend on the app's name or on rotating
query hashes. What could make it worse, and what catches it:

- **Speed.** Hydrating ids costs requests pathfinder did not need. Measure the time to a full
  large playlist before and after. Batch through `extended-metadata` if it is slower.
- **Track identity.** Measured: spclient names every recording as pathfinder does, album by
  album (see above). Nothing to catch here beyond the side-by-side check.
- **Missing fields.** A row that loses an image or a date is a regression. The side-by-side
  check in Verification looks for it.
- **Two sources instead of one.** Search stays on pathfinder, so its entities keep their own
  initializers next to the spclient ones. That is code that stays, not a change users see.

### What stays without a spclient replacement

Search, and the top tracks and artists of the start page. Three ways were weighed. Ralph chose
on 2026-12-21 to combine the first two: pathfinder first, and the Web API with the user's own
client id once pathfinder refuses.

**A. Keep pathfinder for them.** No change for users. While the app is called Spotifly, they
work. If Spotify tightens its rule or the app is renamed, search and top content fail and
everything else keeps working.

**B. The Web API with the user's own client id, as Spotifast does.** The user creates an app in
Spotify's developer dashboard, with the redirect URI the app names and "Web API" ticked, and
pastes its client id into Spotifly. Search is then `GET api.spotify.com/v1/search` and top
content is `GET /v1/me/top/tracks` and `/v1/me/top/artists`. What is known about it (Spotify's
documentation, read 2026-12-21, and Spotifast's code):
- the account that creates the app needs Premium, and a Personal-tier app allows at most five
  allowlisted users. One app shared by all Spotifly users is therefore not possible. Each user
  registers their own, as owner and only user;
- quotas are per developer account and not published. Spotifast's code notes that a personal
  app gets at most ten results per type per search request, and pages with `offset`;
- the user's Soloist key is a separate product and gives no Web API access. The dashboard is
  the same place, so a user who set up Soloist already knows it;
- it brings back what `plans/done/single-grant-partner-api.md` removed: a second OAuth flow,
  a second token, and the guard against two grants for two different accounts. The keymaster
  token must never go to `api.spotify.com`, which answers it with 429.
B is optional in the chosen design: the app uses pathfinder while it answers and the Web API
when the user has entered a client id. That keeps A's behaviour for everyone who does nothing.

**C. Business tier.** Since 2026-12-08 any registered business can apply, after a Know Your
Business check, and one client id can then serve all users. Not realistic here: Spotify
reviews the app against its Developer Policy, and the app plays through the desktop client's
id and reads pathfinder, which a reviewed app may not.

### The guided setup when pathfinder refuses

**When it appears.** Only after pathfinder answers a search or top-content query with
`403 Client/request not allowed`. Any other failure (offline, 5xx, a rotated hash) shows the
error it shows today, because a Web API app would not fix it. A user pathfinder still answers
never sees the setup, unless they open it themselves in Settings.

**Where.** In the search view, in place of the results: one sentence on why ("Spotify no longer
lets Spotifly search for you. With your own free registration at Spotify, it can."), and a
button to set it up. On the start page, the top tracks and artists shelf shows the same
sentence and button, smaller. Settings → General gets a "Search" row with the same setup, its
state, and a button to remove it.

**The steps**, in one sheet, modelled on Spotifast's sign-in screen, which has walked its
users through the same registration since 0.14.2:

1. "Open Spotify's developer dashboard" opens <https://developer.spotify.com/dashboard> in
   the browser. The user signs in with the Spotify account they use in Spotifly.
2. "Create app": any name and description. The sheet suggests "Spotifly search" and says that
   nothing is built and nobody else sees it.
3. Redirect URI: the sheet shows `de.rvdh.spotifly://callback` with a **Copy** button. This
   is the address users registered from January 2026 (`2385ca2`) until the single grant in
   August 2026, and Spotify accepted it. The keymaster grant moved to a loopback address only
   because the desktop client's id knows nothing else; a client id the user registers has no
   such limit.
4. Tick **Web API**, accept Spotify's terms, save.
5. Paste the **Client ID**. The field accepts only 32 hex characters, and the sheet asks
   Spotify whether it knows the id before opening the browser, as Spotifast's
   `client_known` does, so a typo fails in the sheet, not on Spotify's page.
6. **Sign in**: a PKCE grant for that client id in an `ASWebAuthenticationSession` with the
   callback scheme `de.rvdh.spotifly`, as the app signed in before the single grant, and the
   scope `user-top-read`. Search needs no scope, only a token.

**Why the URL scheme and not a loopback address**, as Spotifast uses
(`http://127.0.0.1:8989/login`): the dashboard needs the exact address, so a loopback redirect
needs a fixed port and a local server, and another program on the Mac can hold that port. The
session needs neither. It also catches the callback itself instead of handing it to Launch
Services, so a Debug build beside the installed app should get its own callback (check this).
The cost: the session uses Safari's cookies, so a user signed in to Spotify only in another
browser signs in once more.

**A rename changes this address.** The redirect URI contains the app's URL scheme, and
`plans/open/rename-to-songfly.md` (local branch `rename/songfly`) changes the scheme with the
name. After a rename every user who set up search would have to add the new address to their
app in the dashboard, or search stops working for them with "Invalid redirect URI". A rename
therefore has to do one of these:
- keep `de.rvdh.spotifly` as the callback scheme of this session only. A callback the session
  catches itself may not need the scheme in `Info.plist` at all; check that first;
- or tell each user who set up search, once, to add the new address, with the same sheet and
  its **Copy** button.

**Errors the sheet explains in words**, from Spotifast's guide: "Invalid redirect URI" (the
address differs, add it exactly), an unknown client id (copy it again), and an account that
may not use the id (sign in with the account that registered it, which needs Premium). The
grant must be for the account signed in to Spotifly; a grant for another account is refused,
as `KeymasterSession` refuses one today.

**After the setup.** The client id and the grant's tokens go to the keychain under a new
`com.spotifly.*` service. Search runs `GET /v1/search?market=from_token`, ten results per type
and request, more with `offset`, through a `Track(webAPI:)` initializer that takes
the id as given. Top content runs `GET /v1/me/top/{tracks,artists}` with the
time ranges the start page already offers. Rate limits (`429` with `Retry-After`) pause that
client, as Spotifast does. The keymaster token never goes to `api.spotify.com`.

**What it asks of the user**: Premium, which Soloist already needs, and about two minutes
once. Nothing else in the app changes for them.

**What the dashboard shows today**, from Ralph's own app from the dashboard era ("Spotifly
production", seen 2026-12-21): it is in the Personal tier, it still lists
`de.rvdh.spotifly://callback` among its redirect URIs, beside Spotifast's
`http://127.0.0.1:8989/login`, and its refresh tokens live **180 days**. So a user signs in
again at least every half year, and the app must treat a refused refresh token as "set up
search again", not as an error. That app can serve as the test app for this work.

The dashboard accepts the custom-scheme redirect URI for a *new* app too (Ralph, 2026-12-22), so
no loopback address is needed.

### Order of work

1. **Measure what is still unmeasured.** Done on 2026-12-21: track identity and the writes,
   in the tables above.
2. **Library reads**: rootlist and `collection/v2/paging`. The rootlist also holds Spotify's
   playlist folders, which `plans/open/playlist-folder-hierarchy.md` wants. Check that before
   building it.
3. **Album, artist and playlist pages**, one per PR, each behind its own measurement.
4. **Writes**: library save and remove, saved state, playlist add, remove and move.
5. **Profile and the recently played shelf.**
6. **The guided setup** for search and top content: the Web API client, its grant, the sheet,
   and the switch on pathfinder's 403. It can come before steps 2 to 5, since it does not
   depend on them.

### The Web API as built, measured

Measured on 2026-12-22 with Ralph's dashboard app (Personal tier):

- `/v1/search` takes every type in one request, at most **10 per type** (`limit=11` answers 400
  "Invalid limit"), more by `offset`. A page of playlists can hold `null` items.
- Without a market a track names no `is_playable`, so the app sends `market=from_token`, which
  needs the scope `user-read-private`: asked with `user-top-read` alone, search answers 403
  "Insufficient client scope".
- A result can be the recording that plays in place of a saved one, with no `linked_from` ("The
  Letter": `7FcObTmCbQYyC8qzlTL2SE`), the same as pathfinder.
- `/v1/me/top/{tracks,artists}?time_range=short_term|medium_term|long_term` answered 200.

So the grant asks for `user-read-private user-top-read`.

Each step removes its pathfinder operation, its persisted-query hash and its `Pathfinder*`
decoding once nothing uses them.

### As built

Five pathfinder operations are left: the four searches and `userTopContent`. They are not sent
while the listener's own app is connected. A full pass through the app on 2026-12-22 with one
connected made about 1,200 requests, none of them to pathfinder.

The setup is smaller than "The guided setup when pathfinder refuses" describes:

- it is a section in Settings → General, "Your Own Spotify App", with one paragraph of
  instructions and a button to the dashboard, not a sheet with steps;
- a refused search says in words to connect an app there, without a button;
- a refused top list says nothing: the start page only logs it and leaves the shelf out;
- the client id is checked for its form only. An unknown id or a missing redirect URI shows on
  Spotify's own page in the sign-in sheet;
- an app that is connected is used at once, not only after a refusal;
- a 429 is reported in words. `Retry-After` is not read.

Two findings came after the plan was written. A search result can name the recording that plays
instead of the saved one, so its heart can be out although the song is saved
(`plans/open/track-identity-across-spotify-systems.md`, step 2). And the number above Favorites
did not follow a heart (#271).

## Verification

Per step, in a Debug build signed in with a real account:

- the page or list shows the same items as today's release, in the same order, compared side by
  side for one album, one artist, one large playlist, Liked Songs and the library;
- the debug log shows no pathfinder request for the moved operation, and every new request
  logs as `SpclientAPI` per `CLAUDE.md`;
- for step 3, a track saved from search lights its heart on the album page it belongs to;
- for writes, the collection service's Mercury push names the change, as in `CLAUDE.md`;
- the unit tests decode recorded real responses, never invented ones.

For the guided setup:

- with pathfinder answering, no setup appears anywhere but in Settings;
- with pathfinder refusing (a Debug build under another name), the search view offers the
  setup, and after it the same search shows results through the Web API;
- a mistyped client id, a missing redirect URI and a grant for another account each end in the
  sheet's explanation, not in an empty page;
- a track found through the Web API and saved shows its heart in the library and on its album
  page.

Once all steps are done, a build with another User-Agent shows every page except search and
top content.

### Checked on 2026-12-22

In the app, in Debug builds:

- start page, favorites, albums, artists, playlists, account, queue and search, with the listener's
  own app connected;
- moving, adding and removing a playlist row, the added one a second copy of a song: only that
  row went;
- a heart on and off from a playlist, an album, Favorites and the bar, read back from the
  collection service. A song with a substitute was saved under the album's id, not the
  substitute's;
- connecting an app through the sheet, across a relaunch, disconnecting, and connecting again.
  The top lists still loaded hours after the sign-in, past the token's hour, so the refresh works.

Not checked:

- signing in with an app registered now. The app used is an old one. The dashboard does accept
  `de.rvdh.spotifly://callback` for a new app (Ralph, 2026-12-22);
- a refusal by pathfinder in the app itself. The message for a refused search is unit-tested;
- closing the sheet without approving, and a grant for another account;
- a build under another User-Agent since the last step.
