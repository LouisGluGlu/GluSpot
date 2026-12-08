# Windows 6.53: 多设备合唱 (synchronized AirPlay group)

Date: 2026-12-08. Branch: `work/win-motion-r1`. Ports the 6.52 multi-device group
([audio-group-sync.md](audio-group-sync.md), [owned-playback-refinements.md](owned-playback-refinements.md),
`api/owned_pcm_process.py`, `api/airplay_discovery.py`) to the C# / WinUI 3 app in `windows/`.

## What the user sees

Player › 更多 › 输出设备 lists the single outputs as before, then a separator and
**多设备合唱…**. It opens a dialog with two lists of checkboxes:

- **这台电脑** — every enabled Windows render endpoint. The output now playing is
  ticked at first (or the running group's members when one is active).
- **AirPlay** — receivers found on the local network in a 4-second browse, with
  **重新查找** to browse again. Owner-only receivers (`act=2`) are shown disabled
  with “只允许主人投放”.

The note under the lists says that every device sounds about 2 seconds late and
that pause and seek also take effect about 2 seconds late, and that the firewall
must let GluSpotAirPlay in. **开始合唱** stays disabled until two to eight valid,
distinct outputs are ticked. It shows “正在连接…” and keeps the dialog open until
the group is armed. A failure is shown in the dialog in Chinese and nothing is
left running. While a group runs, the menu item reads “多设备合唱（n 个设备）…”
and is checked. A **停止合唱** item follows it, and the dialog's buttons become
**更新合唱** and **停止合唱**. Picking any single output ends the group first. When
the helper stops the group on its own, the reason stays in the menu as a disabled line.

## PCM source

`MediaPlayer` exposes no samples, so the group gets its PCM from a second decoder,
`GluSpot.Windows/AirPlay/PcmTap.cs`:

- An `AudioGraph` asks for 44.1 kHz stereo float. If the device refuses that
  format, the graph runs at the device rate and `StereoResampler` converts it to
  44.1 kHz. A `MediaSourceAudioInputNode` reads the same stream URL as the player
  and feeds an `AudioFrameOutputNode`. Each 10 ms quantum is read through
  `IMemoryBufferByteAccess`, converted to PCM16 (`AirPlayGroup.ToStereoPcm16`)
  and handed to the sender.
- **Pacing.** A graph with no device output free-runs. Measured on this machine,
  it produced 45 330 390 frames/s instead of 44 100. An *unconnected*
  `AudioDeviceOutputNode` therefore paces the graph. It renders only silence on
  the default output and puts the graph on that device's clock; measured 44 100
  frames/s exactly. The native helper's shared conditioner corrects the remaining
  drift between that clock and the receivers', as in 6.52.
- The graph keeps running across pauses and song changes. With no song loaded, or
  while a song is paused, it delivers silence, so the helper's timeline never stops.

`MediaPlayer` stays the master clock for the seek bar, the queue, `MediaEnded` →
next and the system media controls. While a group runs it is muted
(`IsMuted`, the app's own stream only; no endpoint mute, no default-device
change). The tap follows it:

| Player event | Tap |
| --- | --- |
| New song (`LoadAsync`) | `SetSourceAsync(url, 0, play)` — the old song stops at once |
| Playing / paused (`PlaybackStateChanged`) | `Follow(playing, player.Position)` |
| `Seek` | `Seek(position)` |
| Every 1 s while playing | if the two decoders differ by more than 250 ms, the tap jumps to the player |

This is the 6.52 “owned player” route, not its process-loopback route. No other
application's sound is captured. No endpoint is muted, no app is re-routed, and
there is no fallback to whole-computer capture.

## Sender process lifecycle

`GluSpot.Windows/AirPlay/GroupSender.cs` runs the unchanged 6.52 native helper,
`native/airplay_sender` (`GluSpotAirPlay.exe`), in its direct-PCM mode:

```text
GluSpotAirPlay.exe --group --pcm-pipe GluSpotPCM-<32 hex> --pcm-parent-pid <our PID>
    --pcm-parent-created-at <our creation FILETIME> --pcm-epoch <random> --source-id <XX:..:XX>
    [--local-endpoint {0.0.0.00000000}.{guid}]...
    [--receiver-id airplay:<ID> --host <IPv4> --port <n> --device-id <ID> --name <name>]...
```

`AirPlayGroup.HelperArguments` builds this line and is unit-tested against the
helper's parser rules. The steps are:

1. **Start.** Fresh random pipe name and epoch. The sender identity is a
   persisted, locally administered MAC-like ID (`airplay.sourceId` in settings).
   If playback was running, it is held (paused) while receivers connect. This is
   6.52's October 17 rule: the introduction is never played locally and then
   again on the group.
2. **Pipe.** We open the helper's inbound pipe with `CreateFileW` and require
   `GetNamedPipeServerProcessId` to equal our child's PID. The helper checks our
   PID and creation time. Either mismatch fails the start.
3. **Ready.** The helper authenticates every receiver (HAP transient), arms one
   RTP/NTP timeline and the local renderers, then prints `waiting_audio`. The
   start waits for this for at most 30 s (the helper's own connect limit is 20 s).
4. **Feed.** The tap is created, the player is muted, the tap is loaded at the
   player's position and both resume. Packets use the 24-byte `GPCM` header
   (epoch, sequence from 1, frames ≤ 16384) followed by PCM16 stereo. Pending
   audio is bounded to 4 s (705 600 bytes), as in 6.52. Past that limit the group
   stops rather than grow.
5. **Run.** The helper's `stats` give `timing.estimated_delay_ms`. While it is
   `valid`, it replaces the 2 000 ms default. `streaming` marks meaningful PCM
   reaching every member's transport. That is sender evidence only.
6. **Stop.** In order: write `stop` on stdin, cancel and close the pipe, wait 4 s,
   then kill the process tree. The player is unmuted. A helper `error`/`stopped`,
   a process exit, a pipe failure, a full queue or a song the tap cannot open each
   stop the whole group. The reason is shown in Chinese (`AirPlayGroup.Explain`).
   Closing the app disposes the group.

Discovery (`AirPlayDiscovery.cs`) uses Windows' own DNS-SD browser
(`DeviceInformation` watcher, AQS on `_airplay._tcp` and `_raop._tcp` in
`local`). It parses the same TXT keys as 6.52 (`deviceid`, `model`/`am`, `act`),
merges both adverts per device and prefers a LAN IPv4 over link-local.

## Latency and sync rules

- Every member, local outputs included, plays the same PCM frame at the same
  presentation time. The helper owns that timeline; this app never schedules
  sound itself.
- What is heard trails the decoder by the group delay: the helper's valid
  estimate, otherwise 2 s. `PlaybackService.Position` subtracts it, so lyrics,
  the seek bar and the island follow what is heard. Song progress and auto-next
  are not delayed.
- Pause, seek and song changes act on the decoder, so they are heard about one
  group delay later. There is no flush command in the helper. Song changes keep
  the same epoch and timeline, so receivers do not reconnect. 6.52 restarted the
  epoch on these events; here the continuous tap makes that unnecessary.
- Because `MediaEnded` comes when the *decoder* reaches the end, the title moves
  on about one group delay before the old song's tail has been heard.
- Changing members restarts the group (new epoch, reconnect). The helper's warm
  `reconfigure_pcm` join is supported natively but not yet used from C#.
- Receiver volume is left as the receiver has it. Neither the helper nor this app
  sends a default volume.

## Verification

- `dotnet build src/GluSpot.App/GluSpot.App.csproj -c Debug -r win-x64 -p:Platform=x64` passes.
- `dotnet test tests/GluSpot.Core.Tests`: 139 passed, including 12 new
  `AirPlayGroupTests` (adverts, merge, endpoint IDs, validation, helper
  arguments, header, PCM16 conversion, 48 → 44.1 kHz resampling, events).
- Smoke harness (scratch console app, actual classes, 2026-12-08):
  - Discovery found HomePod mini “起居室” and an owner-only Mac.
  - The paced tap delivered 88 641 frames in 2 s.
  - Decoding `C:\Windows\Media\Alarm01.wav` with a 0.5 s seek gave meaningful
    PCM, and pausing gave none.
  - The real helper ran with two local endpoints and **silence only**: pipe
    connected and identity-checked in 104 ms, `waiting_audio` at 355 ms, 6 s
    (264 159 frames) fed without error, clean stop with no process left.
- The helper binary is the 6.52 build of byte-identical `native/airplay_sender`
  sources. It is copied from ignored `build/native-airplay/` into the app's
  `native\` folder when present. Release packaging must build it with
  `packaging/windows/build-airplay.ps1`.

## Not verified (needs real hardware and listening)

- **No HomePod session was started from the Windows app.** Authentication,
  encrypted audio and receiver feedback from C# are unverified on a physical
  receiver. The same helper passed these checks in 6.52.
- Audible alignment between a HomePod and the local output, long-session drift,
  pause/seek/song-change behaviour and recovery from receiver loss were not
  checked on hardware or by listening.
- Two or more HomePods together, and stereo-paired HomePods.
- The local renderers were armed but fed silence. No audible local group output
  was checked.
- Drift between the muted `MediaPlayer` and the tap over a whole song is expected
  to be small (same device clock) but was not measured. The 250 ms resync
  covers stalls only.
- Windows Firewall prompts for the helper's inbound UDP on first use were not observed.
