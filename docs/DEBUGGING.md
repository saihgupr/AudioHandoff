# Debugging AudioHandoff

A handoff is a six-hop chain plus the yield acknowledgement added in protocol
v1.1.0. Find the first hop that is missing, then fix that hop. Do not start by
reading the arbitration code.

```
playback detected -> REQUEST_AUDIO -> holder sends RELEASE_ACK -> holder yields
       (A)               (B)                  (B2)                    (C)
                                                                      |
                  holder disconnects BT -> initiator connects -> CLAIM_AUDIO
                            (D)                 (E)                 (F)
```

Most "it didn't transfer" reports are A, B, or C. The UI is the worst possible
oracle because it only shows the last thing a peer told it. Logs are the oracle.

## One command first

```bash
./scripts/ah_doctor.sh
```

This checks, for every reachable device:

- app / tweak / SpringBoard process is alive
- master switch and notification switches
- mesh socket is actually bound
- target headphones are connected somewhere
- Mac can send a harmless `ANNOUNCE` probe onto the mesh

Reachability is checked over TCP (SSH port 22, ADB port 5555) because ICMP is
blocked on some home networks even when the devices are reachable.

It writes `report.txt` plus per-device log snapshots to
`/tmp/ah_doctor_<timestamp>/`. Run it before every test and after every deploy.

The `Headphone owner` section is the one line to read first. It shows what each
device reports for the target headphones and ends with either `Headphone owner:
<device>`, `Nobody reports ... connected`, or `Split ownership`. If nobody holds
them, a handoff test cannot succeed no matter what the rest of the report says,
and the summary says so instead of claiming the system is ready.

If the doctor says `HEALTHY`, the next step is a live reproduction.

## Reproduce and classify in one command

```bash
./scripts/ah_repro.sh --initiator iphone --holder mac
```

This is the default way to investigate a failed handoff. It runs the doctor,
starts a tagged capture of every device log, asks you to pause the holder and
start playback on the initiator, then prints the **first missing hop** with a
likely cause and next action. Everything is saved under
`/tmp/ah_repro_<timestamp>/`.

The classifier is `scripts/ah_trace.py`. It can also read a capture you made
yourself:

```bash
./scripts/ah_trace.py --dir /tmp/ah_repro_20261116_211500
./scripts/ah_trace.py --log saved_watch.log --initiator iphone --holder mac --json
```

Useful options for `ah_repro.sh`:

- `--drive` pauses the holder, pauses the initiator so its playback is a fresh
  start, presses play itself, and waits for playback to actually begin before
  capturing. No manual timing. It drives iPhone and iPad through
  RemoteCompanion's `rc-client`, the Google TV through `adb`, and the Mac
  through the Music app.
- `--seconds 30` gives the initiator more time if playback starts slowly.
  The default is 20 seconds; raise it if your music app takes a while to
  begin playing after you press play.
- `--skip-doctor` repeats a test without re-running the health gate

The health check is advisory so an offline device that is not part of this
scenario does not block the test. Read any `[FAIL]` lines before trusting the
classification, and keep the doctor report in the dossier.

`ah_watch.sh` is still available when you need the raw interleaved stream. Use
it when the classifier says the hop is present but you need to see every line.

## Hop reference

| Hop | What should appear |
|---|---|
| A | `iOS Playback Started`, `[PLAY] Media: Playback Started`, or `[MediaRemote] State: ... -> playing` |
| B | `Broadcasting REQUEST_AUDIO`, `Recv REQUEST_AUDIO from`, or `[Mesh] Received 'REQUEST_AUDIO'` |
| B2 | `acknowledged release for`, `Recv RELEASE_ACK` |
| C | `[YIELD] Local: Releasing` or `Disconnecting ... on behalf of remote node` |
| D | `[RELEASE] Local: Disconnected` or `Disconnect result for ... broadcasting RELEASE_AUDIO` |
| E | `Fallback timeout expired`, `[CONNECT] Local: Connected to`, or `Managed device connected` |
| F | `broadcasting CLAIM_AUDIO` or `Remote node '...' claimed audio` |

## Per-device facts

| Device | Log | Tags / markers |
|---|---|---|
| Mac | `/tmp/audiohandoff_mac.log` | `[REQUEST]`, `[RELEASE]`, `[CONNECT]`, `[Mesh] Received` |
| iPhone / iPad | `/tmp/audiohandoff_ios.log` | `Broadcasting REQUEST_AUDIO`, `Fallback timeout`, `[Mesh] Received`, `Preferences loaded` |
| Google TV | `adb logcat -s AHCoordinator:V AHService:V AHMediaSession:V AHMesh:V` | `[PLAY]`, `[REQUEST]`, `[YIELD]`, `[RELEASE]`, `[CLAIM]` |

Logs only write on events. An idle iPhone log is not proof of life. The probe
is the proof of life.

## Triage table

| Symptom | First check | Likely cause |
|---|---|---|
| No toast on the holder, no `[REQUEST]` anywhere | iPhone `enabled` | iPhone master switch off. A disabled iPhone returns before logging mesh traffic, so it looks completely dead. |
| iPhone log has playback events but no `Broadcasting REQUEST_AUDIO` | `_managedHeadphones` in `Preferences loaded` | No managed headphones, or the open/cooldown gate suppressed a repeat request. |
| iPhone never logs playback events at all | Play something, watch `ah_watch.sh` | Tweak not injected, SpringBoard stale, or MediaRemote gave no event. Check the dylib path and respring. |
| `[REQUEST]` on initiator, nothing on holder | `ah_doctor.sh` probe | Wi-Fi client isolation, VPN, different VLAN, or holder app not running. |
| Holder logs `[REQUEST]` but no `[YIELD]` | Holder toggle and audio-flow defence | `AUDIO_IN_USE` is expected if the holder is playing and Auto-Transfer is off. |
| Holder logs `[YIELD]`, but no `[RELEASE]` | Bluetooth disconnect callback | Headphones disconnected elsewhere first, or Android BT stack refused the disconnect. |
| Holder releases, initiator never connects | Initiator's `Fallback timeout` line | `RELEASE_AUDIO` addressed to the wrong peer, or initiator playback flag went false during the 150 ms delay. |
| Transfer works Mac -> TV but not iPhone -> TV | Compare the two `REQUEST_AUDIO` packets in the logs | iPhone is a different transport/state path. Check the iPhone-specific gates first. |
| UI shows a peer "Playing" when it is paused | Peer's last `ANNOUNCE` / `CLAIM` | Presence is event-driven; there is no reliable heartbeat yet. The Mac's holder state can also outlive the claim. |
| Everything works, then stops after 30-60 min | Android process restart | Google TV restarts the foreground service (`has died: prcp FGS`). Re-run the doctor after a restart. |

## Fault injection

`scripts/mesh_probe.py` sends real protocol packets. Use it to test one side
without needing the other device to cooperate.

```bash
# Safe: proves every device is listening (no state changes)
./scripts/mesh_probe.py announce --name "AHProbe-test" \
    --ips 192.168.1.105,192.168.1.2,192.168.1.3

# DESTRUCTIVE: makes the holder think a peer is asking for the headphones.
# The holder will pause playback and disconnect Bluetooth.
./scripts/mesh_probe.py request --headphone "WH-1000XM3" \
    --address "CC:98:8B:F4:97:BA" --ips 192.168.1.105
```

The `request` mode is the fastest way to check the holder's toast, pause, and
yield path without touching the initiator. Expect the toast, then the headphone
to disconnect from the holder. Nothing will reconnect it unless a real device
is playing and wins the follow-up handshake.

## Known traps

- **Android binds UDP 58240 on IPv6.** `/proc/net/udp` can be empty while
  `/proc/net/udp6` has `E380` (58240 in hex). Always check both, or trust the
  probe instead. This produced a false "port not bound" diagnosis once.
- **iOS prefs are cached by `cfprefsd`.** `defaults write ... && sbreload` can
  still load the old value if `cfprefsd` has not flushed. Run `sync` before
  `sbreload`, then confirm with `Preferences loaded: enabled=1` in the log.
- **A disabled iPhone silently ignores the whole mesh.** There is no `enabled`
  bit in `ANNOUNCE` yet, so peers cannot tell "off" from "offline". Query the
  iPhone directly with `ah_doctor.sh` rather than inferring from mesh traffic.
- **A probe can fail for a local routing reason.** Sending to
  `255.255.255.255` can return `EHOSTUNREACH` on a Mac with more than one
  active network interface. `mesh_probe.py` now reports the failed target and
  carries on, so one bad interface does not invalidate the whole probe.
- **`AUDIO_IN_USE` is correct behavior.** If the holder is genuinely playing,
  it refuses to yield. Pause the holder first, or expect no transfer. The
  classifier reports this as a special signal rather than a missing hop.
- **AirPlay senders are not holders.** A Mac/iPad casting to another device
  must not request or claim the headphones. Check for route/AirPlay lines
  before treating it as a bug.
- **Android metadata gate.** A title-less, short-duration stream is treated as
  a splash animation and skipped by design. Look for
  `Skipping handoff: playback has no title metadata`.
- **Duplicate packets are mostly handled.** Each broadcast is sent to
  `255.255.255.255`, the subnet broadcast, and every known peer IP, so one
  event can arrive 2-4 times. Mac and iOS now drop duplicate `msg_id` values,
  and Android dedupes too, but the log can still show a few copies from
  different layers. Do not treat repeated lines as a mesh loop.

## Reproducible test protocol

1. `./scripts/ah_repro.sh --initiator <device> --holder <device>`.
2. Or manually: `./scripts/ah_doctor.sh` -> all green.
3. Confirm the headphones are connected to the intended holder (doctor prints
   the A2DP state).
4. Start `./scripts/ah_watch.sh`.
5. Pause playback on the holder. Wait 3 seconds.
6. Start playback on the initiator.
7. Expected within ~2.5 seconds:
   - initiator: `Broadcasting REQUEST_AUDIO`
   - holder: `[REQUEST] ... Requested audio`, `RELEASE_ACK`, `[YIELD] ... Releasing`
   - holder: toast "Releasing ... to ..."
   - initiator: `Fallback timeout` or `RELEASE_AUDIO` -> `Connected`
   - initiator: `CLAIM_AUDIO`
8. If it fails, stop the watcher and keep the output. The first missing line
   is the bug layer.

## What to capture in a bug report

- `classification.txt` and `watch.log` from `ah_repro.sh`
- `report.txt` from `ah_doctor.sh`
- holder's Bluetooth A2DP state (`dumpsys bluetooth_manager` on Android)
- which device was paused, which started playback, and the app used
- whether the master switch and notifications were on for every device

## 2026-10-27 incident notes

Symptom: TV paused and holding WH-1000XM3, iPhone started playback, no toast,
no transfer.

What the doctor found:

- iPhone master switch was `enabled=0`. The tweak was running and announcing,
  but its mesh handler returns immediately when disabled, so it never sent
  `REQUEST_AUDIO`. No request means no toast on the TV, by design.
- Google TV's socket was bound on IPv6 (`/proc/net/udp6`, `E380`), not IPv4.
  The TV was healthy.
- A Mac-initiated request during the same session produced `[REQUEST]` ->
  `[YIELD]` -> `[RELEASE]` on the TV and a successful Mac connect, proving the
  holder and transport paths were fine.

Fix: enable the iPhone switch, `sync`, respring, confirm
`Preferences loaded: enabled=1`, then repeat the test protocol.

Verified at 21:01 EDT after re-enabling:

```
21:01:31  iPhone  iOS Playback Started -> Broadcasting REQUEST_AUDIO
21:01:31  TV      [REQUEST] -> [YIELD] Releasing WH-1000XM3 to iPhone
21:01:32  TV      [RELEASE] Disconnected -> RELEASE_AUDIO to iPhone
21:01:33  iPhone  RELEASE_AUDIO received -> Connecting immediately
21:01:34  iPhone  Connected -> CLAIM_AUDIO
21:01:34  TV/Mac  [CLAIM] iPhone: Connected to WH-1000XM3
```

Two residual issues showed up in that successful run:

- The iPhone's 600 ms fallback fired before the TV's `RELEASE_AUDIO` arrived,
  because Android pauses and disconnects in about 1 second. The connect still
  won, but the fallback is racing the holder. Either extend the fallback to
  ~1200 ms or send an early release ack before the Bluetooth disconnect.
- The iPhone received four copies of `RELEASE_AUDIO` and emitted five
  `CLAIM_AUDIO` packets. `msg_id` dedupe now exists on iOS and macOS, and the
  iOS claim is debounced, so this should no longer recur. Re-check if it does.

## 2026-11-16 incident notes

Symptom: headphones reportedly not switching to the iPhone while attached to
the Mac mini.

What the tools found:

- The iPhone's mesh receive path had gone quiet. Its last logged mesh receive
  was 13:01, and a unicast probe to `192.168.1.2:58240` produced no log line.
  Without `RELEASE_ACK` or `RELEASE_AUDIO` the iPhone falls back to a direct
  connect after 600ms, which fails while another peer holds the Bluetooth
  link. This matches the `Failed to connect to WH-1000XM3` lines in its log.
- A live reproduction at 17:44 succeeded, but the holder was the **iPad**, not
  the Mac mini. The classifier first reported the wrong result because it
  accepted the iPad's yield and release as proof of the Mac's. It is now
  role-aware and names the third party as a warning.
- The Mac sent `RELEASE_ACK` for the iPhone's request even though it was not
  holding the headphones. It then cancelled its own yield with
  `Yield to 'iPhone' superseded`. The real release came from the iPad. An
  acknowledger that does not hold the link is a protocol smell worth fixing.
- By 17:46 the iPad was playing again and reclaimed the headphones. The
  apparent "not switching to iPhone" is partly two devices taking turns.

Tooling fixed during this investigation:

- `ah_doctor.sh` now checks reachability over TCP, not ICMP, because ping is
  blocked on this network while SSH and ADB work.
- `mesh_probe.py` no longer aborts when a broadcast target returns
  `EHOSTUNREACH`; it reports the failed target and continues.
- `ah_trace.py` scopes evidence to the initiator and holder roles and warns
  when a third device actually performed the handoff.

How to catch this next time: `ah_doctor.sh` now prints the last `[Mesh]
Received` line for the Mac and iPhone. If that line is hours old while the
device is awake and enabled, the receive path has stalled. In the 2026-11-16
incident the iPhone's last receive was 13:01 and nothing arrived until 17:44.
The probe confirms the current path but cannot show when it went quiet.

The iOS tweak now timestamps its file log in UTC, matching the Mac. Until the
tweak is rebuilt and resprung on the phone, iOS log lines remain local time
with a `Z` suffix and cross-device timelines will be five hours apart.

Mac fix deployed 2026-11-16: the REQUEST_AUDIO handler now refuses to send
`RELEASE_ACK` when a different peer claimed the same headphones in the last 60
seconds and has not released them. It logs `Not acknowledging REQUEST_AUDIO`
with the holder name instead. This stops the Mac promising a release it cannot
deliver when IOBluetooth still reports a stale connected device.
