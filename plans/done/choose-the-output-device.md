# Choosing the Mac's output device for Soloist

Status: **Done**, 2026-12-07, branch `feature/choose-output-device`. Design agreed with Ralph on
2026-12-07 after four probes. Not known: what Soloist itself does when a device given by `-d`
disappears, since Spotifly restarts it first.
Components: new `Spotifly/Soloist/AudioOutputs.swift`, `Spotifly/Soloist/SoloistEngine.swift`
(`launch`, a new `chooseOutput`), `Spotifly/Views/SpeakersView.swift`, the three
`Localizable.strings`
Found: 2026-12-07, Soloist 2.0.0.7 lists `--audio-device` for macOS

## Summary

Soloist always plays on the Mac's system output. To hear Spotifly on other speakers, the user
changes the output for the whole Mac. Since 1.4.0, Soloist has `-d, --audio-device <device>`.
On macOS it takes a CoreAudio device UID. Spotifly can therefore offer its own output picker,
and the rest of the Mac stays on the system output.

## Problem

`plans/done/soloist-playback.md`, decision 2, dropped Spotifly's AirPlay picker: Soloist
could not use Spotifly's AVPlayer route, and macOS had no output option ("(c) ask Spotify for
a macOS output option like `--pipewire-device`"). Spotify has now shipped option (c). Today,
playing on the display's speakers while calls stay on the headset means switching the whole
Mac.

What the help text does not say, and the design depends on:

1. Whether Soloist plays on the given device (checked by `kAudioDevicePropertyDeviceIsRunningSomewhere`).
2. What Soloist does with a UID that is not connected: exits, falls back, or plays nothing.
3. What it does when the device disappears during playback (headphones unplugged, AirPlay
   deselected).
4. Whether it follows a change of the macOS default output without `-d`. The 2.0.0 fix names
   Windows only.
5. Whether AirPlay speakers (HomePods) are CoreAudio devices with a UID. Today this Mac lists
   none: only the LG display, the built-in speakers and Teams' loopback have output streams.
6. Whether playback continues after Soloist restarts. The flag is read only at start, so a
   new choice means a restart. `soloist ctl` has no command to change the device.

## Solution

### What the user sees

In **Speakers**, a section of its own, **Output on this Mac**, sits between Spotify Connect and
Connection. It shows only when Soloist is set up. It holds one picker, **Output**, and a footer:
"Only Spotifly plays there. The rest of the Mac keeps the system output." The picker offers:

- **System output** (the default), with the current macOS output in brackets, for example
  "System output (LG UltraFine Display-Audio)".
- Then the same devices as System Settings → Sound → Output, by the name macOS gives them,
  without icon or type: every device that can be the default output
  (`kAudioDevicePropertyDeviceCanBeDefaultDevice` in output scope), the property macOS's own
  list follows. That includes virtual devices made for it (BlackHole, Loopback) and a
  multi-output device. Microsoft Teams Audio has output streams but cannot be the default, so
  it is left out, as in System Settings. Decided with Ralph on 2026-12-07: matching macOS
  needs no rule of our own.
- Not AirPlay: macOS creates an AirPlay device only while it is the system output, so a
  HomePod is reached through System output (probe 3).
- A chosen device that goes away is forgotten: the picker returns to System output, and
  Spotifly plays there. The same at launch, when the chosen device is not connected. Decided
  with Ralph on 2026-12-07, over keeping the choice as "<name> – not connected" and moving back
  when the device returns: no extra state, no stored name, no automatic move during playback.
  The cost is choosing Bluetooth headphones again after they were switched off.

Decided with Ralph on 2026-12-07: Speakers, in a section of its own. Speakers answers "where
does it play". The section keeps the choice apart from the Connect rows, where a click moves
playback to that device; this is a local CoreAudio choice, and it works differently. Rejected:
inside this Mac's row under its volume (mixes the two kinds of choice), and a row in Settings →
Playback under Streaming quality (easy to find for a set-and-forget choice, but far from where
you look when the sound comes from the wrong speaker).

### How it works

- **`AudioOutputs`** (new, `@Observable`, main actor) lists the output devices: those that
  can be the default output, without AirPlay. For each, it keeps the UID and the name, plus
  the system output's name for the picker's first entry. It updates on `kAudioHardwarePropertyDevices` and
  `kAudioHardwarePropertyDefaultOutputDevice` through `AudioObjectAddPropertyListenerBlock`.
  This is the only CoreAudio code.
- **The choice** is a UID in `UserDefaults` (`soloistOutputDevice`), or nothing for the system
  output. A UID is stable across reboots. A name is not unique.
- **At start**, `SoloistEngine.launch` adds `-d <uid>` when a device is chosen and connected.
  If it is not connected, Spotifly clears the choice and omits the flag, so Soloist never
  sees a missing UID (question 2).
- **A new choice** restarts Soloist through `chooseOutput(_:)`: `stop()`, then `start()`. If
  Soloist was the active device and playing, the engine sends `{"type":"command","command":"play"}`
  on its socket as soon as Soloist reports `logged_in`. Soloist restores the track and the
  position itself (probe 4), and the gap is about 0.6 s. Otherwise the restart is silent and
  nothing resumes. Decided with Ralph on 2026-12-07: restart at once, with no dialog, over
  waiting for a pause or the next track, which would need a pending state and a hint.
- **When the chosen device goes**, `AudioOutputs` sees it leave the device list. Spotifly
  clears the choice and restarts Soloist without `-d`, onto the system output; while it
  plays, it continues as above. Whether Soloist falls back by itself when a `-d` device goes
  was not measured, so Spotifly restarts regardless. A device that comes back changes
  nothing.
- **System output** needs no restart: without `-d`, Soloist follows a change of the macOS
  default output by itself, without a pause (probe 3).

The volume stays as it is: the bar's slider sets Soloist's volume, and the device keeps its
own.

### Not in scope

- Several devices at once (a multi-output device). The user can build one in Audio MIDI
  Setup, and it then shows up in the list as a device.
- A picker in the now-playing bar like the old AirPlay button. Speakers is one click away.

## Verification

### Step 1: probe (before implementing)

This needs the installed Spotifly to be closed. A Debug build passes `-d` from the launch
argument `-soloistOutputDevice <uid>` and plays quietly through `SPOTIFLY_DEBUG_AUTOPLAY`. The
device list with its running flags shows where it plays, so the probe needs no listening.

1. `-d BuiltInSpeakerDevice` while the LG display is the default: do the built-in speakers run?
2. `-d` with an unknown UID: exit code, log, and playback.
3. The user picks the Küche HomePod as the Mac's output in Control Center. Does a device appear,
   and with which UID and transport? Without `-d`, does Soloist follow? With `-d <HomePod
   uid>` after switching the Mac back to the LG: does it still play there? Then deselect the
   HomePod during playback: what does Soloist do? (Never WohnzimmerStereo; the HomePod at
   about 35 %.)
4. Restart Soloist during playback: does it continue, pause, or become inactive, and at which
   position?

### Probe results (2026-12-07, Soloist 2.0.0.7, Debug build)

Where Soloist plays was read from CoreAudio: the device's `DeviceIsRunningSomewhere` flag, and
for Soloist's pid its process object's `IsRunningOutput` and output `Devices`. The LG runs
regardless, because another process holds it, so only the per-process reading tells whether
Soloist uses it. The tools are in the session scratchpad (`audiodev/list`, `audiodev/proc`).

1. **`-d BuiltInSpeakerDevice` works.** The built-in speakers started running when playback
   started. The LG stayed the default output.
2. **An unknown UID is ignored without a word.** Soloist starts, logs nothing about it, and
   plays on the system output (`outputDevices=["LG UltraFine Display-Audio"]`). So Spotifly
   could pass `-d` for a device that is not connected. Soloist would play on the system
   output, but the UI must still say so, and the device coming back needs a restart.
4. **A restart loses the active state, but Soloist keeps the track and position.**
   - After `stop()` and `start()` (SIGTERM, exit 0, about 0.4 s until logged in), no device
     is active. The cluster mirror shows the track at 26 ms.
   - Soloist itself restores the track paused at its position ("paused … [0:21]", seen
     when the next command activated it).
   - A **transfer** sent at once fails with HTTP 502 `COMMAND_FAILED`, because Spotify does
     not list the new process yet. A connect-state seek about 2 s later activated it, but
     paused.
   - A **local `play` on Soloist's WebSocket** (`{"type":"command","command":"play"}`, what
     `soloist ctl play` sends) right after `logged_in` made it active and playing at 0:21,
     about 0.6 s after the stop, on the chosen device.
   - So a restart that should keep playing sends that one command on the engine's own socket.
     It needs no Spotify round trip and no saved position. The queue was not checked.

3. **AirPlay exists only as the system output, and Soloist follows the default.**
   - Choosing the Küche HomePod in Control Center created a CoreAudio device named "AirPlay"
     (not the speaker's name), transport `airp`, with a generated UID
     (`ae156d53-…-Audio`). It became the default output.
   - Without `-d`, Soloist moved to it within the second and kept playing (0:50, 1:00, 1:10
     in its log, no pause). Switching back to the LG moved Soloist back the same way.
   - The AirPlay device disappeared as soon as the LG was the output again. So `-d` cannot
     keep Soloist on a HomePod while the Mac uses another output, and the picker leaves
     AirPlay out.
   - While on AirPlay, Soloist logged "volume changed to 27 % … 35 %" as the Control Center
     slider moved: macOS's AirPlay volume reached Soloist's own volume.

Not measured: what Soloist does when a device given by `-d` disappears. The AirPlay device
leaves only when it stops being the default, which Soloist follows anyway. Spotifly restarts
Soloist onto the system output before it matters (Step 2).

### Step 2: after implementing

Unit tests (`SoloistOutputTests`): `-d` only for a chosen device, and when a chosen device
counts as gone. The suite ran green, 460 tests.

Live, on 2026-12-07 in the Debug build, where Soloist played read from CoreAudio as in the
probes:

- Ralph switched in Speakers during playback: built-in speakers, the LG by name, then System
  output. Each time Soloist restarted and was active and playing again 0.5 to 0.7 s after the
  choice, on the chosen device.
- A launch with the built-in speakers chosen passed `-d BuiltInSpeakerDevice` and played there.
- A launch with an unknown UID chosen logged "Output NoSuchDevice is gone", started without
  `-d`, played on the system output, and removed the stored choice.
- A device going away during playback: a temporary multi-output device on the built-in
  speakers (made with `AudioHardwareCreateAggregateDevice`, uid `SpotiflyProbe`) was chosen at
  launch, then destroyed while it played at 0:07. Spotifly logged "Output: system output",
  restarted Soloist, and it played on at 0:07 on the LG 0.7 s later.
- Not tried: Bluetooth headphones and a real unplug; the multi-output device stands in for
  them, since a device leaving the list is the same event.
