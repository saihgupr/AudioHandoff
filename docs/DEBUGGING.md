# Debugging AudioHandoff

A handoff is a five-hop chain. Find the first hop that is missing, then fix that
hop. Do not start by reading the arbitration code.

```
playback detected -> REQUEST_AUDIO sent -> holder receives + yields
       (A)                  (B)                       (C)
                              |
              holder disconnects BT -> initiator connects -> CLAIM_AUDIO
                          (D)                 (E)                 (F)
```

Most "it didn't transfer" reports are A, B, or C. The UI is the worst possible
oracle because it only shows the last thing a peer told it.

## One command first

```bash
./scripts/ah_doctor.sh
```

This checks, for every reachable device:

- app / tweak / SpringBoard process is alive
- master switch and notification switches
- mesh socket is actually bound
- target headphones are connected somewhere
- Mac can send a harmless `ANNOUNCE` that every device logs

It writes `report.txt` plus per-device log snapshots to
`/tmp/ah_doctor_<timestamp>/`. Run it before every test and after every deploy.

If the doctor says `HEALTHY`, the next step is a live reproduction:

```bash
./scripts/ah_watch.sh    # Mac + iPhone + iPad + TV in one stream
```

Then pause the holder, wait ~2 seconds, start playback on the initiator.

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
| Holder logs `[REQUEST]` and `[YIELD]`, but no `[RELEASE]` | Bluetooth disconnect callback | Headphones disconnected elsewhere first, or Android BT stack refused the disconnect. |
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
  bit in `ANNOUNCE` yet, so peers cannot tell "off" from "offline".
- **`AUDIO_IN_USE` is correct behavior.** If the holder is genuinely playing,
  it refuses to yield. Pause the holder first, or expect no transfer.
- **AirPlay senders are not holders.** A Mac/iPad casting to another device
  must not request or claim the headphones. Check for route/AirPlay lines
  before treating it as a bug.
- **Android metadata gate.** A title-less, short-duration stream is treated as
  a splash animation and skipped by design. Look for
  `Skipping handoff: playback has no title metadata`.
- **Duplicate packets are normal.** Each broadcast is sent to
  `255.255.255.255`, the subnet broadcast, and every known peer IP. One event
  can therefore arrive 2-4 times. Android dedupes by `msg_id`; iOS and macOS
  currently process every copy, so duplicate log lines are expected. Do not
  treat them as a mesh loop.

## Reproducible test protocol

1. `./scripts/ah_doctor.sh` -> all green.
2. Confirm the headphones are connected to the intended holder (doctor prints
   the A2DP state).
3. Start `./scripts/ah_watch.sh`.
4. Pause playback on the holder. Wait 3 seconds.
5. Start playback on the initiator.
6. Expected within ~2.5 seconds:
   - initiator: `Broadcasting REQUEST_AUDIO`
   - holder: `[REQUEST] ... Requested audio`, `[YIELD] ... Releasing`
   - holder: toast "Releasing ... to ..."
   - initiator: `Fallback timeout` or `RELEASE_AUDIO` -> `Connected`
   - initiator: `CLAIM_AUDIO`
7. If it fails, stop the watcher and keep the output. The first missing line
   is the bug layer.

## What to capture in a bug report

- `report.txt` from `ah_doctor.sh`
- the full `ah_watch.sh` output covering the attempt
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
  `CLAIM_AUDIO` packets. Dedupe by `msg_id` on iOS/macOS and debounce the iOS
  claim broadcast.

