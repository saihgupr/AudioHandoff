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

---

## Home Assistant headphone location sensor (macOS)

**Ask:** track where the headphones are from Home Assistant. The mac app already knows the answer
(`RouteSnapshot.owner`), so it can publish that as a sensor. Settings gets a Home Assistant section
for the base URL and a long-lived token, a Test Connection button, and a toggle that creates and
keeps the sensor updated.

### Settings surface

- Base URL (`http://homeassistant.local:8123`) and a long-lived access token.
- Token goes in the Keychain, never `UserDefaults`, and never into diagnostics or the log.
- Editable entity id, default `sensor.audiohandoff_headphones`.
- Test Connection (`GET /api/`), Enable toggle, and a "last published" line so a failure is visible
  without opening the HA log.
- App Transport Security needs `NSAllowsLocalNetworking` in the Info.plist that `build_app.sh`
  writes; plain HTTP to `homeassistant.local` is blocked otherwise.

### Payload

`POST {base}/api/states/{entity_id}`

```json
{
  "state": "iPhone",
  "attributes": {
    "friendly_name": "Headphones location",
    "headphone": "WH-1000XM4",
    "platform": "ios",
    "media_app": "Apple Music",
    "playback": "playing",
    "local": false,
    "reporting_device": "Mac Mini",
    "updated_at": "2026-11-25T10:00:00Z"
  }
}
```

- `state`: the device holding the headphones, `This Mac` when local, `disconnected` when there is
  no route.
- Icon `mdi:headphones`. No device class.

### When it publishes

- On every route change, debounced ~2s.
- On app launch, on wake, and a 5-minute heartbeat, so HA recovers after its own restart.
- On failure: backoff 30s → 5min and a line in Settings → Advanced diagnostics.

### Caveats

- States written through `POST /api/states` do not survive an HA restart until the next push. The
  heartbeat covers the gap. If a permanently restored entity is wanted, switch to MQTT discovery
  (or a template sensor over an `input_text`) before building this.
- One reporter only: two Macs would fight over the same entity. Either one entity per Mac
  (`sensor.audiohandoff_<host>`) or a "publish from this Mac" switch.
- Long-lived tokens are full-access. Redact on every diagnostic path.

### Open decisions

- Sensor vs `device_tracker` (the ask is a sensor; a tracker needs zone matching).
- Entity per Mac vs one shared entity.
- Whether iOS/Android should report when the Mac is asleep, since they hold the truth then.
