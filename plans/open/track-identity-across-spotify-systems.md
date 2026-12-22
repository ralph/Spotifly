# Which track id each Spotify system uses, and which one the app should key on

Status: **Open**, measured on 2026-12-22. The rule is decided and in `AGENTS.md`, "Track identity
is the saved id", and step 1 is built. Step 2 and the hearts of albums are open.
Components: `Spotifly/SwiftLibrespot/Proto/Connect.swift`,
`Spotifly/SwiftLibrespot/Public/LibrespotClient.swift`, `Spotifly/PartnerAPI/SpclientAPI.swift`,
`Spotifly/PartnerAPI/SpclientEntities.swift`, `Spotifly/WebAPI/`, `AGENTS.md`
Found: 2026-12-22, deciding how the rows of #263 and #264 should be keyed

## Summary

When a recording is not available in the account's market, Spotify plays another one with
another id. Below, **saved id** is the id a playlist, an album or the library holds, and
**substitute** is the one that plays. In Ralph's library 108 of 325 liked songs have a
substitute, exactly one each.

Lists and the library name the saved id, on the Web API, spclient and pathfinder. A substitute
turns up in two places. Search and the top tracks can name one. And Spotify Connect names one for
the track that plays, or for every row while the web player plays, with the saved id beside it as
`requested_uri`. So the app keys on the saved id, and reads `requested_uri` where the cluster
enters.

## Problem

### The old rule in AGENTS.md rested on two claims that do not hold

- **"Pathfinder returns the market recording."** Its Liked Songs do not: of the first 300 rows,
  93 were saved ids that have a substitute. Its search returned the same ids as the Web API's
  search in all three queries compared.
- **"Spotify resolves the relink on write."** It does not. "The Letter" is in the library
  twice: the original since 2026-01-16, and the substitute since 2026-08-13 07:12:40 UTC, the
  second our own test saved it. That test had added a second entry.

So #263 and #264 do not change which ids those lists show. The concern in the body of #263, that
pathfinder gave the market id there, was wrong.

### What went wrong in the app

From the measured ids and from reading the code. Step 1 fixes the first two:

- A playlist, album or Liked Songs row is marked as playing by comparing uris
  (`TrackTableRow.isPlaying`). For a song with a substitute they differ, so no row is marked.
- The heart in the now-playing bar asks about the substitute, and shows unsaved for a saved
  song. Pressing it saves a second entry.
- A search result that is a substitute shows unsaved when the library holds the saved id.

## Solution

### The systems

| System | What for | Access | Official |
|---|---|---|---|
| **Web API** (`api.spotify.com`) | search, top lists; could take over library and playlist reads | the listener's own client id | yes |
| **spclient** (`spclient.wg.spotify.com`) | metadata, library, playlists, profile, recently played | the desktop client's token and a client token | no, undocumented |
| **Connect State** (`connect-state/v1` on spclient) | commands, volume, transfer, device registration; answers with the cluster | as spclient | no, undocumented |
| **Dealer** (WebSocket) | pushes the cluster whenever playback, queue or devices change | desktop token; the handshake also took the own app's | no, undocumented |
| **Soloist** | plays on this Mac; local WebSocket with its own events | Soloist key, paired account | yes |
| pathfinder | being removed | as spclient | no |

### Which id each one gives

Test pair: "The Letter", saved id `459GknUJgpky3io0y482bi`, substitute `7FcObTmCbQYyC8qzlTL2SE`.

| Source | Id | How a substitute shows |
|---|---|---|
| Web API `tracks/{id}` | the one asked for | no `linked_from`; see below |
| Web API `me/tracks` | saved id (108 of 325) | same |
| Web API `playlists/{id}/items`, `albums/{id}/tracks` | saved id | same |
| Web API `search`, `me/top/tracks` | mostly playable ids, some that have a substitute (1 of 10; 4 of 50) | same |
| Web API `me/player/recently-played` | substitute: what played | — |
| Web API `me/player`, `me/player/queue` | the cluster's `uri`, without `requested_uri` | not visible |
| spclient `metadata/4/track`, `extended-metadata` | the one asked for | `alternative`, one entry |
| spclient `playlist/v2`, `collection/v2`, `context-resolve` | saved id | not visible |
| Connect State, Soloist plays: current track | `uri` substitute, `requested_uri` saved id | the two differ |
| Connect State, Soloist plays: rows before and after | saved id in both | not visible |
| Connect State, web player plays: every row | `uri` substitute, `requested_uri` saved id | the two differ |
| Soloist's own WebSocket | saved id, for the playing track too | not visible |

`market` changed nothing on the Web API: no parameter, `from_token`, `DE` and `US` gave the same
ids. This contradicts Spotify's
[relinking page](https://developer.spotify.com/documentation/web-api/concepts/track-relinking),
and matches its [February 2026 changes](https://developer.spotify.com/documentation/web-api/references/changes/february-2026),
which list `linked_from` as removed.

### Reads and writes are literal

| Request | Asked with the saved id | Asked with the substitute |
|---|---|---|
| Web API `me/library/contains`, 20 pairs | saved | not saved, except the one pair saved under both |
| spclient `collection/v2/contains`, same 20 | saved | the same |
| pathfinder `areEntitiesInLibrary`, same 20 | saved | the same |

On a pair not in the library ("Messages"), through `collection/v2/write`: saving the original
left the substitute unsaved, removing the substitute left the original saved, and saving both
made two entries. The pair was removed again. Web API writes were not measured, as the grant
was read-only.

### Tokens do not cross over

| | Web API | spclient | Connect State | Dealer |
|---|---|---|---|---|
| Desktop client id | 429 | works | works | connects |
| Own client id | works | 403 `RBAC: access denied`, nine endpoints, with and without a client token | the same 403 (a command) | connects |

The client id decides whether a system answers. It does not change the ids.

### Where the queue comes from

One source: the **cluster** of Connect State. The app registers as a hidden device, gets the
cluster in that answer, and after that from the dealer on every change.
`LibrespotClient.mirroredQueue(of:)` turns its `prev_tracks`, `track` and `next_tracks` into the
queue. Nothing is compared or merged with another source. Track names come from spclient by id.
Soloist's WebSocket also has a queue, which the app does not read; it covers only this Mac.

So one queue carried both kinds of id before step 1, because the app read `uri` and ignored
`requested_uri`: with Soloist playing, the current track is the substitute and its neighbours
are saved ids.

### Playing by the wrong id

Album of the original, started on Soloist with `skip_to`:

| `skip_to` | Result |
|---|---|
| saved id | plays the row |
| substitute, no index | plays it as an extra track, then the album from the same song again |
| substitute and index | plays the row |

The web player answers the first two the same way (measured with "Messages", the album's second
song): the saved id plays the row with one track before it, the substitute plays an extra track
and then the album from its first song.

### Finding the substitute through spclient

It is cheap, if it is ever needed:

| Request | Time |
|---|---|
| 325 tracks, one `metadata/4/track` each, 8 at a time | 1.7 s |
| the same 325 in one `extended-metadata` request, substitutes named | 0.05 to 0.2 s |
| their 105 distinct substitutes, second request | 0.04 s |
| 1007 tracks of one playlist, one request | 0.07 s |

- `canonical_uri` is **not** the substitute: it differed for 16 of the 108, and of the 65 songs
  without a substitute that name another canonical track, 30 of those tracks are blocked in DE.
- The Web API names no substitute. A track with one has `is_playable: true` and its own country
  missing from `available_markets`; a withheld one has `is_playable: false`. Searching by ISRC
  found the exact substitute for 30 of 36.
- The ISRC is the same on both sides for 91 of 108 pairs.

### Albums

Albums have the same problem without the link. An album the account's country does not have is
restricted like a track, but its metadata names no `alternative`. Its songs still play, each
through its own substitute, and those are on another edition of the album with another id.

Measured on the 48 saved albums, of which 16 are restricted in DE:

| Asked | Result for the 16 |
|---|---|
| spclient `metadata/4/album`, Web API `albums/{id}` | the saved id, all of its songs listed; no `alternative` and no `linked_from` |
| songs without a substitute | 2, on one album |
| editions the substitutes are on | one for 10 albums, two or three for 5, eleven for one compilation |
| Web API album search by title and artist | the saved id never; the edition with most of the substitutes for 12 |
| artist page (spclient) | the saved id never; that edition for all 16 |
| `collection/v2/contains` | the saved id is saved, that edition is not |
| `canonical_uri` | that edition for 8, another album for 8 |

So a third of the saved albums shows as not saved when reached from search or from the artist's
page, and saving it there makes a second entry. Playing is not affected: the cluster keeps the
album's saved id as its context. The step below does not change this, and no single field would:
only the songs' substitutes lead to the other edition.

### The rule

**The app keys on the saved id: the id a list, the library or a context names.**

1. Connect: take `requested_uri` when a row has it, else `uri`. Keep the raw `uri` and the `uid`
   for commands that name a queue row.
2. Lists and writes: use ids as they come. This is what #263 and #264 already do.
3. Hearts on search results and top tracks, which can name a substitute: map the library's
   substitutes back to its saved ids, from `alternative` in one batch. Optional; see "What it
   means for the store".
4. Load metadata through `extended-metadata`. Independent of ids; it answers the cost noted in
   #263, where 1007 rows took 4.4 s.

The other choice, keying on the substitute, needs a lookup for every list, breaks starting a row
without an index, makes hearts and removals miss, and has no direct source in the Web API.

If spclient goes away, the rule still holds, because the Web API lists the same ids. What would
not carry over: only playlists Spotify lets the app read (an editorial one answered 404; five
followed ones worked), no artist top tracks (403), and no `requested_uri` for the playing track.
Soloist's WebSocket could supply that one on this Mac.

### What it means for the store

Read on 2026-12-22, all of `Store/` and every reader and writer of a track id. The store's shape
fits the rule: each table and list keeps the id its source named, and those are saved ids.
**The wrong id enters in one place, the player**, and both ids are needed only there.

| Part | Id today | With the rule |
|---|---|---|
| `tracks` | the id asked for, from every source | no change. A song and its substitute are two entries, each with its own album |
| `savedTrackIds`, `favoriteAddedAt` | saved id (325 rows, 325 different ids) | no change |
| `favoriteTrackIds`, `resolvedFavoriteTrackIds` | whichever id was asked about; the check is literal | no change; the bar then asks about the saved id |
| `Playlist.items`, `Album.trackIds` | saved id, playlist rows with a uid | no change |
| `SearchResults`, `topContent` | mostly playable ids | no change; hearts are the optional step |
| `homeSections` | albums, playlists and artists only | not affected |
| `TrackService.unavailableTrackIds` | the id asked for | no change |
| `PlayerModel.playback`, `queue`, `queueEntries` | the cluster's `uri`: a substitute for the current track, and for every row while the web player plays | **saved id from `requested_uri`, and the raw `uri` beside it** |

#### Step 1, built: both ids in the queue's rows

- `QueueItem` and `QueueEntry` carry the saved id, which the store is asked with, and the
  device's own `uri`, which only `skip_next` to a row sends back. `Queue.nextRows` takes that uri
  from the row (`deviceUri`), since the store's track would send the web player a uri it did not
  list. Whether it would accept one is not measured.
- `PlaybackState.trackUri` becomes the saved uri. Nothing needs the raw one there.
- A row without `requested_uri` goes by its `uri`.

What follows from it, without a further change:

- the playing row is marked in albums, playlists and Liked Songs
- the bar's heart and the row's heart are about the same entry
- "add to playlist", song radio and "go to album" in the bar's menu use the song that was
  started, where they used the substitute before
- no second metadata request, and no change of cover or spelling, when a queued song starts:
  the row and the current track are one entry. The length shown stays the cluster's
- a double-click on an earlier queue row names a track the context holds, where it named the
  substitute without an index before, which played an extra track

One thing gets worse: a search result that names the substitute is no longer marked as playing
while the song plays from a list under its saved id. Before, the search result was marked and the
list's row was not. Step 2 would close this too.

#### Step 2, optional: the substitute as a field of `Track`

`substituteId: String?` on `Track`, filled from `alternative`. The direction says which is which:
the key is the saved id, the field is what plays for it. Nil means none, or not known.

It would light the heart on a search result whose saved recording is another one, and mark that
result while the song plays. A third of the
library (108 of 325) is saved under an id that is not the one that plays. It costs more than the
field:

- `upsertTracks` replaces whole entries, and neither search names a substitute, so it would have
  to keep a known one, as `upsertAlbum` keeps what a summary leaves out
- the way back is not one to one: 3 of the 105 substitutes stand for two saved songs each, and 9
  songs are saved under both ids. Un-hearting a search result has to remove all of them
- it is complete only once all of Liked Songs is loaded, which happens today when Favorites opens.
  With `extended-metadata` the 325 tracks take one request
- without spclient nothing names the substitute, so hearts would fall back to today's behaviour

So it belongs after the batch request, as a change of its own.

#### Not recommended: both ids on every row, or one merged entry

Lists, the library and writes know one id, so a second one beside each row would be empty or need
a lookup. Merging the two entries would lose which album a song was saved from; album names differ
in 41 of the 108 pairs.

#### Comments and tests that said the old rule

Changed with step 1: `AppStore` (`loadLibraryPage`, `setSavedTrackIds`, `appendSavedTrackIds`), `Entities`
(`SearchResults`, `uniqued()`, `PaginationState.advance`), `TrackTableRow.isPlaying`,
`TrackService.toggleFavorite` and `loadAllFavorites`, the headers of `SpclientEntities`,
`PathfinderEntities`, `WebAPIEntities` and `WebAPIClient`, and the test names in
`SpotiflyTests`. The deduplication itself stays: a playlist or a queue can hold one song twice.

### Not measured

- `me/albums` and `me/library/contains` for albums on the Web API: the token used had no library
  scope
- `skip_next` to a row by its saved id while the web player plays
- phone, desktop app and librespot-based speakers as the playing device. librespot's source has
  no `requested_uri`; the fallback to `uri` covers a device that sends none
- Web API writes and its player commands
- another account or market. The dashboard app is an old one, so a new one may be more limited:
  batch reads and followed playlists still answered here, though the changes list says otherwise

## Verification

Step 1, checked on 2026-12-22 in a Debug build with songs that have a substitute:

- Soloist, "Friday I'm In Love" (Phoebe Bridgers) from Liked Songs, whose substitute is not saved:
  its row is marked as playing, and the bar's heart is lit
- web player, "The Letter" from its album: the 12 rows after it show, and a click on the third
  plays that song. The three before it stay in the queue
- an earlier row: the command the app now sends plays the row on the web player, and the old one
  did not (see "Playing by the wrong id"). The double-click itself was not made in the app
- unit tests: a substituted current track and row, and a click on a substituted row

Not checked: the marked row on an album and a playlist page, "add to playlist" from the bar, and
taking a heart out and putting it back.
