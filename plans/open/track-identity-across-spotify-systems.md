# Which track id each Spotify system uses, and which one the app should key on

Status: **Open**, measured on 2026-12-22. The rule below is proposed, not decided: it reverses
`AGENTS.md`, "Track identity is the market id". Nothing is built.
Components: `Spotifly/SwiftLibrespot/Proto/Connect.swift`,
`Spotifly/SwiftLibrespot/Public/LibrespotClient.swift`, `Spotifly/PartnerAPI/SpclientAPI.swift`,
`Spotifly/PartnerAPI/SpclientEntities.swift`, `Spotifly/WebAPI/`, `AGENTS.md`
Found: 2026-12-22, deciding how the rows of #263 and #264 should be keyed

## Summary

When a recording is not available in the account's market, Spotify plays another one with
another id. Below, **saved id** is the id a playlist, an album or the library holds, and
**substitute** is the one that plays. In Ralph's library 108 of 325 liked songs have a
substitute, exactly one each.

Every system that lists or stores tracks uses the saved id: the Web API, spclient, pathfinder,
and the queue. Only the track that is playing is named by its substitute, and Spotify Connect
sends the saved id beside it, as `requested_uri`. So the app should key on the saved id, and
read `requested_uri` in the one place that needs it.

## Problem

### The rule in AGENTS.md rests on two claims that do not hold

- **"Pathfinder returns the market recording."** Its Liked Songs do not: of the first 300 rows,
  93 were saved ids that have a substitute. Its search returned the same ids as the Web API's
  search in all three queries compared.
- **"Spotify resolves the relink on write."** It does not. "The Letter" is in the library
  twice: the original since 2026-01-16, and the substitute since 2026-08-13 07:12:40 UTC, the
  second our own test saved it. That test had added a second entry.

So #263 and #264 do not change which ids those lists show. The concern in the body of #263, that
pathfinder gave the market id there, was wrong.

### What goes wrong in the app today

From the measured ids and from reading the code, not yet reproduced in the app:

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

So one queue carries both kinds of id today, because the app reads `uri` and ignores
`requested_uri`: with Soloist playing, the current track is the substitute and its neighbours
are saved ids.

### Playing by the wrong id

Album of the original, started on Soloist with `skip_to`:

| `skip_to` | Result |
|---|---|
| saved id | plays the row |
| substitute, no index | plays it as an extra track, then the album from the same song again |
| substitute and index | plays the row |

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

### Proposed rule

**The app keys on the saved id: the id a list, the library or a context names.**

1. Connect: take `requested_uri` when a row has it, else `uri`. Keep the raw `uri` and the `uid`
   for commands that name a queue row.
2. Lists and writes: use ids as they come. This is what #263 and #264 already do.
3. Hearts on search results and recently played songs, which can name a substitute: map the
   library's substitutes back to its saved ids, from `alternative` in one batch. Optional.
4. Load metadata through `extended-metadata`. Independent of ids; it answers the cost noted in
   #263, where 1007 rows took 4.4 s.

The other choice, keying on the substitute, needs a lookup for every list, breaks starting a row
without an index, makes hearts and removals miss, and has no direct source in the Web API.

If spclient goes away, the rule still holds, because the Web API lists the same ids. What would
not carry over: only playlists Spotify lets the app read (an editorial one answered 404; five
followed ones worked), no artist top tracks (403), and no `requested_uri` for the playing track.
Soloist's WebSocket could supply that one on this Mac.

### Not measured

- phone, desktop app and librespot-based speakers as the playing device. librespot's source has
  no `requested_uri`; the fallback to `uri` covers a device that sends none
- Web API writes and its player commands
- another account or market. The dashboard app is an old one, so a new one may be more limited:
  batch reads and followed playlists still answered here, though the changes list says otherwise

## Verification

For the rule, in a Debug build with "The Letter" played from its album, from Liked Songs and from
a playlist, on Soloist and on the web player:

- the row is marked as playing, and the bar's heart is lit
- the heart takes that entry out and puts it back, with no second entry in the library
- a double-click on a queue row plays that row on both devices
- unit tests decode a recorded cluster of each device
