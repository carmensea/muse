# Muse

A lightweight iPad songwriting journal. Think Voice Memos for MIDI: plug in a piano, play, and capture the idea right away.

**Status: Milestone 3, playback.** It detects the keyboard, shows what you play on a grand staff, records MIDI (notes and pedal with their original timing) into a local session library, optionally records the iPad microphone alongside, and plays sessions back: microphone audio, MIDI through the connected piano, or MIDI through a built-in piano sound when nothing is connected. Tap the red button to record, the books icon to open saved sessions, the mic icon to turn the microphone on, and Play inside a session.

## Architecture

```
CoreMIDI thread                     Main actor
───────────────                     ──────────────────────────────────────────
MIDIManager.receiveBlock            LivePerformanceModel ──► LiveView (SwiftUI)
  UMPParser (pure) ──► AsyncStream<MIDIInput> ──►   LiveNoteState (pure)
                         ▲                       (M2: MIDIRecordingEngine)
MIDISimulator ───────────┘
```

- Every event carries **CoreMIDI's own host-time timestamp**, taken when the event arrives. A slow main thread therefore can't change the recorded timing. The same clock is used by `AVAudioTime`, which is how audio will line up with MIDI in Milestone 3.
- The receive callback only decodes and yields. It never takes locks, touches UI state or blocks.
- The simulator feeds the **same stream** as real hardware, so nothing downstream can tell them apart.
- Parsing and note-state logic are plain value types with unit tests.

```
Muse/
  App/        MuseApp (entry, scene lifecycle), AppModel (wires services)
  MIDI/       MIDIManager (CoreMIDI client, hot-plug), UMPParser, MIDIEvent,
              MIDINote (names + octave conventions), HostClock, MIDISimulator
  Live/       LiveNoteState (held/sustained notes), LivePerformanceModel
  Views/      LiveView, PianoKeyboardView, MIDILogView, SimulatorPanel
MuseTests/    Swift Testing: parser, note names, note state, CoreMIDI round trip
```

```
  Recording/  RecordingContracts (SessionTimeline, RecordedMIDIEvent, AudioTrack,
              RecordingSession, SessionStore, AudioRecording), MIDIRecorder,
              FileSessionStore (Application Support/Muse/Sessions/<id>/session.json + audio.m4a),
              RecordingController (Record/Stop, saves the session)
  Audio/      AudioRecordingManager (AVAudioEngine tap → M4A, host-time aligned), MicrophoneToggle
  Staff/      StaffLayout (pure pitch → staff position logic), StaffView
  Playback/   PlaybackClock (host-time anchored position), MIDIPlaybackScheduler + MIDICleanup
              (pure), MIDIOutput (CoreMIDIOutput → piano, SamplerOutput → bundled SoundFont),
              PlaybackController (play/pause/stop/seek, audio + MIDI from one clock)
  Resources/  YDP-GrandPiano.sf2 (the iPad piano sound, when present), GeneralUser-GS.sf2
              (fallback) and their licenses
  Views/Sessions/  RecordingControls, SessionListView, SessionDetailView, PlaybackBar
```

**Playback.** One `PlaybackClock` anchors session time to host time, so position never drifts. MIDI events are sent to CoreMIDI with future host timestamps (CoreMIDI does the precise timing) or to the sampler when due. Audio starts from `AudioTrack.startOffset` with `AVAudioPlayer`, scheduled with `play(atTime:)` when the offset is still ahead. Every pause, stop, seek, mute, interruption and device loss first sends Note Offs for everything sounding and pedal-up on every channel used. Playback only happens inside the session screen, which is modal, so it can't be recorded back. If the connected piano echoes incoming MIDI, switch its MIDI Thru off.

The built-in piano is the FreePats **YDP Grand Piano** (Yamaha Disklavier Pro samples by Zenph Studios), CC BY 3.0, which requires credit; see `Muse/Resources/YDP-GrandPiano-LICENSE.txt` for the attribution text. Its SoundFont is 113 MiB, over GitHub's 100 MiB file limit, so it is not committed: download it from <https://freepats.zenvoid.org/Piano/YDP-GrandPiano/YDP-GrandPiano-SF2-20160804.tar.bz2> and save the `.sf2` inside as `Muse/Resources/YDP-GrandPiano.sf2`. Without it, `SamplerOutput.bundledPiano()` falls back to **GeneralUser GS** by S. Christian Collins, bundled under its own license (see `Muse/Resources/GeneralUser-GS-LICENSE.txt`).

**Timing.** One clock, Mach host time. Every MIDI event and the first captured audio buffer are stamped with it, and a `SessionTimeline` fixed at Record converts both to seconds from the same instant. Stored data uses those seconds, never raw ticks. The audio offset subtracts the input latency reported by `AVAudioSession`; this has not yet been calibrated against hardware (see `AudioTimingMath`).

The Xcode project uses **folder-synced groups**. Any file added under `Muse/` or `MuseTests/` is picked up automatically, with no need to edit the project file.

## 1. Open and configure the project

1. You need Xcode 16 or newer (this was written with Xcode 26.6).
2. Install the iOS platform: **Xcode › Settings › Components › iOS**. Xcode can't build or deploy without it.
3. Open `Muse.xcodeproj`.

## 2. Signing and running on your iPad

1. **Xcode › Settings › Accounts**: add your Apple ID. A free account works, but its builds expire after 7 days. A paid developer account lasts a year.
2. Select the **Muse** target › **Signing & Capabilities**, then choose your **Team**. If Xcode says the bundle ID is taken, change `com.carmensea.muse` to something unique.
3. Connect the iPad to the Mac, unlock it and tap **Trust**.
4. On the iPad, go to **Settings › Privacy & Security › Developer Mode**, turn it on and restart.
5. Pick your iPad as the run destination and press **⌘R**. On first launch, if iOS blocks the app, go to **Settings › General › VPN & Device Management** and trust your developer certificate.
6. **Enable wireless debugging.** The piano needs the iPad's only USB-C port. While the iPad is still cabled to the Mac, open **Window › Devices and Simulators**, select the iPad and tick **Connect via network**. After that you can unplug, connect the piano, and still run and debug from Xcode over Wi-Fi. A powered USB-C hub that carries data also works.

## 3. Configure the RD-2000 for Generic USB MIDI

1. On the RD-2000, open **MENU › SYSTEM** and find the **USB Driver** setting. Set it to **GENERIC**. (VENDOR mode needs Roland's computer driver, which iPadOS doesn't have.) If you can't find it, the *USB Driver* section of the RD-2000 Reference Manual gives the exact path.
2. **Turn the piano off and on again.** The driver setting only takes effect after a restart.

## 4. Connect the keyboard

Use a USB-C ↔ USB-B **data** cable (some cables only carry power). Plug it into the RD-2000's rear **USB COMPUTER** port, which is the square Type-B socket, not the USB MEMORY port. The piano powers itself, so the iPad doesn't need to supply power.

## 5. Verify incoming MIDI

1. Launch Muse. The top-left status should show a green dot and the device name (for example "RD-2000"). If you plug in after launch, it should appear within a second or so.
2. Play a chord. The note names appear in large type and the keys light up.
3. Tap the **list icon** to open the MIDI log, then check each of these:
   - **Note On / Note Off** pairs. Some keyboards send "Note On vel 0" to release a note; Muse treats that as Note Off.
   - Pressing the damper pedal logs **CC 64 (Sustain)**, and the **Pedal** badge lights up. Notes you release while the pedal is down stay on screen, dimmed.
   - Every key you release disappears. No notes should get stuck.
   - Unplug the cable while holding notes. The log shows "Disconnected — released N sounding notes" and the display clears.
4. Use **… › Octave Naming** to switch between Middle C = C4 and Middle C = C3. The second matches Ableton.

**Without hardware:** tap the **piano-keys icon** to open the simulator. You can drag on the keyboard, or run the scripted tests: chord progression, rapid repeats, pedal arpeggio, sustain toggle and simulated disconnect.

## 6. Troubleshooting device detection

| Symptom | Try |
|---|---|
| "No MIDI input" | Check USB Driver = GENERIC and power-cycle the piano. Use the USB COMPUTER port. Try another cable (it must carry data). Unplug and replug. |
| Still nothing | Open GarageBand or another MIDI app. If that also sees nothing, the problem is the cable, the iPad or the piano, not Muse. |
| Device listed but no notes | Watch the log while playing. If nothing arrives, check the RD-2000's zone settings: the zone you play must transmit to external/USB MIDI. |
| Events arrive on an unexpected channel | That's fine. Muse accepts all 16 channels. The log shows which one is in use. |
| Several sources listed | Muse connects to all of them. That's harmless. |
| Notes stuck on screen | Screenshot the MIDI log and report it, because that's a bug. Backgrounding and reopening the app clears the display. |

## Tests

Run **⌘U** in Xcode. This needs the iOS platform from step 1.

The tests cover: UMP decoding (including Note On vel 0, Active Sensing and skipping multi-word messages), octave naming, simultaneous and rapidly repeated notes, sustain-pedal behaviour (including the half-pedal threshold and re-striking a note under the pedal), channel separation, all-notes-off, disconnecting a source mid-chord, and a real CoreMIDI virtual-source round trip.

## Notes

- The screen stays awake while Muse is in the foreground, so it won't lock while you're at the piano.
- Notes are spelled C, C#, D, Eb, E, F, F#, G, Ab, A, Bb, B. Spelling them correctly for the key needs harmonic context, which may come with chord detection later.
