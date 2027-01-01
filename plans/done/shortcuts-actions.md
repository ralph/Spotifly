# Actions for the Shortcuts app

Status: **Done** 2027-01-01, tried in the Shortcuts app with a notarized build of 2.3.0
Components: `Spotifly/Shortcuts/`, `Spotifly/CommandLine/CommandRunner.swift`,
`Spotifly/SpotiflyApp.swift`, `Spotifly/{en,de,fr}.lproj/Localizable.strings`
Found: 2027-01-01, a next step after the `spotifly` command

## Summary

Seven actions in the Shortcuts app: Play by Name, Play Link, Control Playback, Set Spotify Volume,
Set Shuffle, Play on Device, and Get Current Song.

## Problem

The `spotifly` command serves a shell and agents. A shortcut could use it only through "Run Shell
Script", which has to be allowed first and gives the next action text instead of a song.

## Solution

- Each action is a command of the tool, done by the same `CommandRunner`, so both behave alike.
- Play by Name and Get Current Song return a `MusicItem` with name, artist, album and link.
- A failure is in the user's language (`IntentFailure`). The tool's messages stay English.
- The names of the types, parameters and enum cases are stored in people's shortcuts. Once released,
  they stay.

**No Siri.** There are no phrases (`AppShortcutsProvider`), and no text mentions it: Ralph's
experience is that it does not work well enough to promise it.

## Verification

- [x] Unit tests: links, the play/pause toggle, failures, and a translation for every text.
- [x] The metadata in the built app has all seven actions and their texts.
- [x] Each action in the Shortcuts app, also with a wrong value.
- [x] One action with Spotifly not running: it plays, and no window opens.

The last two, by Ralph on 2027-01-01, need the build in `/Applications`: macOS lists the actions of only one copy of an app,
and a release there hides those of a Debug build.
