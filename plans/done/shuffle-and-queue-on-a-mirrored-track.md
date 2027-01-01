# Shuffle, Repeat and Add to Queue on a mirrored track with no device active

Status: **Done** 2027-01-01, verified live
Components: `Spotifly/PartnerAPI/CommandRoute.swift`,
`Spotifly/ViewModels/PlaybackViewModel.swift` (`send(along:)`)
Found: 2026-10-03, in the review of `plans/done/seek-on-a-mirrored-track-fails.md`

## Summary

With no device active, the bar mirrors the track Spotify last heard of, and nothing is loaded
here. Play, a seek, Previous, Next and a queue row now take that track over
(`LibrespotClient.takeOverMirror`). Shuffle and Add to Queue still act on the empty local queue.

## Problem

Read from the code, not yet seen live:

- **Shuffle** shuffles the empty or stale local queue and publishes it over the mirror, so the
  Queue section empties until the next cluster push. The Shuffle button doesn't change, since
  `publishPlaybackStateRefresh` returns while nothing is loaded. A later takeover sets shuffle from
  the mirror again, so the toggle is lost.
- **Repeat**, since the player bar's repeat button (`plans/done/redesign-player-bar.md`), the
  same: `LibrespotClient.setRepeat` sets the empty local queue's mode, the button does not move,
  and the takeover's `continuePlayback` sets the mirror's repeat flags over it. Found by Codex
  reviewing that PR on 2026-10-21; seen live as the button staying on off.
- **Add to Queue** puts the track into the local queue, which replaces the mirror on screen until
  the next push. Any takeover then replaces the local queue with the mirror's queued tracks
  (`continuePlayback`'s `replaceUserQueue(with:)`), so the track never plays.

## Since Soloist plays for this Mac

The code above went with the built-in player. With no device active, every command went to Soloist,
and only Play handed it the last playback first. Measured on 2027-01-01, with a song of Nana
Mouskouri's mirrored in the bar: Shuffle made Soloist active with *its own* last playback, a paused
Oasis song, and Next went through that one's queue.

## What was done

- With nobody active, `CommandRoute.send` transfers the last playback to Soloist before any command
  but a play, a pause and Play, which brings its own transfer. It takes over paused, as the
  bar shows it (`restore_paused: pause`): Spotify still has a song as playing in which Spotifly was
  quit, and without that Shuffle started it. Next plays there by itself.
- The cluster names Soloist active only a moment later, so a second command right behind took the
  playback over again, and lost a play just sent. `PlaybackViewModel.send(along:)` lets a command
  wait for a takeover under way, and then counts the device as active, as a transfer from Speakers
  does.

Next on a single track, before Soloist has its autoplay tracks, stops at the track's start or is
refused. Left as it is.

Shuffle did not take effect in 3 of 45 takeovers, without an error; pressed again, it did. Not
reproduced with a log. Waiting for the cluster to name Soloist active before sending it did not
prevent it, so that was left out.

## Solution as proposed then

Measure the web player first, in the same state: whether Shuffle and Add to Queue take the track
over, and whether they start it. Then take the mirror over before acting, as the transport
commands do, or keep the toggle and the queued track for the takeover to carry. The second needs
care: a plain append could bring back tracks left from an earlier session here.

## Verification

Live on 2027-01-01 through the command, Soloist relaunched before each, so that nobody was active.
The playback shown was Soloist's own last; one from another device was not repeated after the fix.

- [x] Shuffle and Repeat change, and the track stays, paused.
- [x] A seek moves to the new position, Previous to the start, both paused.
- [x] Next plays the next track.
- [x] A track added to the queue plays on the next Next.
- [x] A play with a shuffle right behind it, and a resume with a seek: both take effect.
- [x] Two Nexts at once skip two tracks. Two Plays at once play; the second is refused, unseen.
- [x] Quit in the middle of a song, relaunched: Shuffle and Repeat leave it paused.
