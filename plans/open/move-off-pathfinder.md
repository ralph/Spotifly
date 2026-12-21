# Move what spclient can serve off pathfinder

Status: **Open**, planned on 2026-12-21, nothing built. The reads in the table under Solution
were measured; the writes were not. Search and top content have no spclient replacement.
Components: `Spotifly/PartnerAPI/PartnerAPI.swift`, `Spotifly/PartnerAPI/PathfinderOperations.swift`,
`Spotifly/PartnerAPI/Pathfinder*.swift`, `Spotifly/PartnerAPI/SpclientAPI.swift`,
`Spotifly/PartnerAPI/SpclientEntities.swift`, `Spotifly/Store/Services/AlbumService.swift`,
`ArtistService.swift`, `PlaylistService.swift`, `TrackService.swift`, `HomeService.swift`,
`ProfileService.swift`, `SearchService.swift`
Found: 2026-12-21, measuring the rename to Songfly (`plans/open/rename-to-songfly.md` on the
local branch `rename/songfly`, not merged)

## Summary

Almost everything the app shows comes from pathfinder, Spotify's GraphQL API at
`api-partner.spotify.com`. Pathfinder answers the app only because its User-Agent starts with
`Spotifly/`. Under another name it refuses every query. spclient, the REST API the app already
uses for track metadata, playback and playlist attributes, accepts any name and serves albums,
artists, playlists, the library, the profile and the recently played contexts. This plan moves
those to spclient. Search and the top tracks and artists stay on pathfinder: spclient has no
replacement for them. The only other source is the Web API with a client id each user
registers. That source is described here as an option, not chosen.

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

Not measured, because they write: `collection/v2/write` for saving and removing,
`collection/v2/contains` for `areEntitiesInLibrary` (a read, but sent as a POST, and
Spotifast uses it), and the add, remove and move operations of
`playlist/v2/playlist/{id}/changes`. The app already sends attribute changes to that path, and
rootlist changes to `playlist/v2/user/{user}/rootlist/changes`.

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
- **Track identity.** This is the main risk. `CLAUDE.md` requires one id per track: the market
  id. Search stays on pathfinder and returns market ids. spclient is id-faithful: it answers
  with the id it was asked for. An album read through `metadata/4/album` may list a track by
  its original gid, where search lists the same song by its substitute. Measure this with the
  known pair from `CLAUDE.md` ("The Letter", `459GknUJgpky3io0y482bi` and
  `7FcObTmCbQYyC8qzlTL2SE`) before moving the album page.
- **Fields pathfinder has and spclient may not.** Check each view for what it reads: release
  dates in the shape `PathfinderReleaseDate` decodes, playability (spclient gives
  `isWithheld`, which `Track(spclient:id:)` already maps), owner names of playlists, and
  artist images inside album and track rows.

### What stays without a spclient replacement

Search, and the top tracks and artists of the start page. There are three ways to handle them:

**A. Keep pathfinder for them.** No change for users. While the app is called Spotifly, they
work. If Spotify tightens its rule or the app is renamed, search and top content fail and
everything else keeps working. This is the default of this plan.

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
B can be optional: the app uses pathfinder while it answers and the Web API when the user has
entered a client id. That keeps A's behaviour for everyone who does nothing.

**C. Business tier.** Since 2026-12-08 any registered business can apply, after a Know Your
Business check, and one client id can then serve all users. Not realistic here: Spotify
reviews the app against its Developer Policy, and the app plays through the desktop client's
id and reads pathfinder, which a reviewed app may not.

### Order of work

1. **Measure what is still unmeasured**, before any code: the relinked pair through
   `metadata/4/album` and `metadata/4/track`, and the writes on a test playlist and a test
   track. Never with Ralph's real library entries without asking.
2. **Library reads**: rootlist and `collection/v2/paging`. The rootlist also holds Spotify's
   playlist folders, which `plans/open/playlist-folder-hierarchy.md` wants. Check that before
   building it.
3. **Album, artist and playlist pages**, one per PR, each behind its own measurement.
4. **Writes**: library save and remove, saved state, playlist add, remove and move.
5. **Profile and the recently played shelf.**
6. **Decide A or B** for search and top content, with the results of steps 1 to 5 in hand.

Each step removes its pathfinder operation, its persisted-query hash and its `Pathfinder*`
decoding once nothing uses them.

## Verification

Per step, in a Debug build signed in with a real account:

- the page or list shows the same items as today's release, in the same order, compared side by
  side for one album, one artist, one large playlist, Liked Songs and the library;
- the debug log shows no pathfinder request for the moved operation, and every new request
  logs as `SpclientAPI` per `CLAUDE.md`;
- for steps 1 and 3, a track saved from search lights its heart on the album page, with the
  relinked pair;
- for writes, the collection service's Mercury push names the change, as in `CLAUDE.md`;
- the unit tests decode recorded real responses, never invented ones.

Once all steps are done, a build with another User-Agent shows every page except search and
top content.
