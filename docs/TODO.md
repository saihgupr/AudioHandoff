# TODO

## Peer-held evidence gate for auto-connect

Right now the TV calls `BluetoothA2dp.connect()` on every legitimate playback start when no
headphones are connected. If the headphones are powered off, that single call kicks the Google TV
Bluetooth stack into a retry loop, and `com.google.android.chromecast.chromecastservice` surfaces
each failure as a "WH-1000XM3 Disconnected" toast every ~10s.

The 5-minute cooldown in `HandoffCoordinator` limits this to one attempt per window, but the app
still attempts blind. The goal is to attempt only when there is evidence the headphones are on.

### Signals

- `lastConnectedAt` on the TV, from the A2DP/ACL broadcasts `BluetoothController` already receives.
  Cheap, no protocol change, covers fast resume.
- A mesh peer reporting it currently holds the headphones. Set on `CLAIM_AUDIO` and `AUDIO_IN_USE`,
  clear on `RELEASE_AUDIO`, keep on `RELEASE_ACK` until the release lands.
- Manual long-press connect, which always bypasses the gate.

### Blocker: freshness

`ANNOUNCE` is only sent once from `HandoffCoordinator.start()`. There is no heartbeat, so any
held-state TTL goes stale while a peer still owns the headphones. Options:

- Periodic ANNOUNCE (every 30-60s) carrying held state. Additive field, protocol stays v1.
- Long TTL with accepted staleness.
- `WHO_HAS` probe with peer replies. Cleanest, most work.

### Suggested order

1. Local `lastConnectedAt` gate. TV-only, no protocol change, covers most of the value.
2. Peer-held tracking with TTL, once a heartbeat exists.
3. Manual override stays unconditional.

### Open decisions

- Cooldown length and whether it survives app restarts (currently in-memory only).
- Behaviour when there is no evidence at all: skip entirely, or allow one attempt.
- Heartbeat cadence and whether iOS, macOS, and Android ship it together.
