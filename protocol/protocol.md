# AudioHandoff Mesh Protocol Specification

Version: `1.1.0`  
Transport: UDP Broadcast / Multicast  
Default Port: `58240`  
Encoding: JSON (UTF-8)

> **v1.1.0 note:** Added `RELEASE_ACK` yield acknowledgment. Holder sends it immediately on `REQUEST_AUDIO` (before BT disconnect/pause) so the initiator extends its fallback wait instead of racing the disconnect.

---

## 1. Overview
The AudioHandoff protocol coordinates automatic audio and Bluetooth headphone routing across multiple devices on the same local network (LAN / Wi-Fi).

Every participant node (iOS, macOS, Google TV) runs an AudioHandoff service that:
1. Monitors local media playback state.
2. Manages local Bluetooth connections to target headphones.
3. Broadcasts and listens for state changes over UDP port `58240`.

---

## 2. Message Format

All packets sent over the mesh are JSON payloads formatted as follows:

```json
{
  "v": 1,
  "type": "REQUEST_AUDIO",
  "msg_id": "uuid-v4-or-random-string",
  "timestamp": 1724083200.123,
  "sender": {
    "id": "chris-macbook-pro",
    "name": "Chris's MacBook Pro",
    "platform": "macos"
  },
  "target_bt": {
    "name": "Sony WH-1000XM5",
    "address": "CC:98:8B:F4:97:BA"
  },
  "payload": {
    "playback_state": "playing",
    "app_id": "com.apple.Music",
    "reason": "user_initiated_play"
  }
}
```

### Fields:
- `v` *(integer)*: Protocol version (currently `1`).
- `type` *(string)*: Message type (see [Event Types](#3-event-types)).
- `msg_id` *(string)*: Unique identifier to deduplicate broadcasts.
- `timestamp` *(float)*: Unix epoch time with millisecond precision (`seconds.milliseconds`).
- `sender` *(object)*:
  - `id`: Persistent unique device identifier (e.g. stored UUID, hostname or hardware id). MUST stay the same across app launches, restarts and reboots for a given installation; peers use it as the device's identity.
  - `name`: Human-readable, user-facing device name (e.g., "Chris's iPhone"). SHOULD be the name the user set for the device (Apple: Settings → General → About → Name; Android/TV: Settings → System → About → Device name), falling back to the hardware model when no such name is available.
  - `platform`: `ios`, `macos`, or `android`.
- `target_bt` *(object, optional)*:
  - `name`: Bluetooth device name matching target headphones.
  - `address`: Bluetooth MAC address (e.g., `CC:98:8B:F4:97:BA`) when known.
- `payload` *(object)*: Contextual data specific to the event type.

---

## 3. Event Types

### `ANNOUNCE` (Periodic Heartbeat & Presence)
Broadcast every 30–60 seconds, or on app startup / network change.
- **Payload**:
  - `playback_state`: `"playing"` | `"paused"` | `"stopped"` | `"idle"`
  - `holding`: `true` | `false` (optional) — this node is currently the active audio route for the target headphones. A playing peer may treat a `false` → `true` transition as a pull trigger if the one-shot `CLAIM_AUDIO` was lost. Optional and additive: older peers ignore it, so the protocol stays v1.
  - `connected_bt`: Array of currently connected Bluetooth devices (name, address, is_audio_sink).

### `REQUEST_AUDIO` (Handoff Initiation)
Broadcast when a device starts media playback.
- **Trigger**: Local `MediaRemote` or `AudioPlaybackCallback` signals active playback.
- **Immediate handoff**: Playback start triggers an immediate `STATE` broadcast and ownership reconciliation without an artificial AirPlay stabilization delay. Steady-state polling never re-bumps the intent clock: handoffs only start on a fresh playback start or manual summon.
- **Payload**:
  - `playback_state`: `"playing"`
  - `app_id`: Bundle ID or package name of the active player.
  - `priority`: Optional integer priority (e.g., `100` for phone call, `10` for normal media).

### `AUDIO_IN_USE` (Active Playback In-Use Protection)
Broadcast by the holding device if it receives a `REQUEST_AUDIO` while it is **actively playing audio**.
- **Effect**: The requesting device cancels its takeover attempt so ongoing playback is never interrupted.
- **Takeover protection**: When the holder's "Auto-Transfer When Playing" toggle is OFF (all platforms) and the request is a normal auto-handoff (`priority: 10`), a playing holder replies `AUDIO_IN_USE` and keeps the headphones instead of yielding. The initiator suppresses its request when it already knows a peer is playing, and also backs off on `AUDIO_IN_USE`.
- **Bypass**: Explicit steal signals always yield: manual menu Connect (`priority: 50`) and phone calls (`priority: 100`). Pause the holder first, or enable Auto-Transfer, or use manual Connect.
- **Audio-flow defense**: Also sent when the holder's default output is actively producing audio that `MediaRemote` cannot see (e.g. AirPlay Receiver playback, or an unregistered player). The holder confirms over a short window before releasing, and aborts the yield if audio started flowing.
- **Payload**:
  - `playback_state`: `"playing"`
  - `success`: `false`

### `RELEASE_ACK` (Yield Acknowledgment)
Broadcast by the holding device **immediately** on receiving `REQUEST_AUDIO`, before BT disconnect/pause.
- **Purpose**: Cancels the initiator's 600ms fallback race and extends the wait to ~4s for the real `RELEASE_AUDIO`.
- **Payload**:
  - `playback_state`: `"yielding"`
  - `success`: `true`
  - `recipient_id` / `recipient_name`: Addresses the ACK to the requester. Initiators must ignore it if not addressed to them.
- **Note**: Holders must still send `RELEASE_AUDIO` after disconnect completes.

### `RELEASE_AUDIO` (Acknowledge & Yield)
Broadcast by the previously connected device when it is in a **paused/idle** state after it disconnects the Bluetooth connection.
- **Payload**:
  - `released_device`: Target Bluetooth address / name.
  - `success`: `true` | `false`

### `SUMMON` (Directed Takeover)

Broadcast when the user explicitly sends the headphones to one named device (Mac menu device list,
or "connect headphones to mac mini" spoken to the iPhone's assistant). Unlike `REQUEST_AUDIO`, the
**recipient** connects the headphones; the sender only releases its own link if it holds them.

- **Payload**: `recipient_id` / `recipient_name` addresses exactly one device (receivers that don't
  match ignore it), `intent_clock` (the sender's bumped clock), `manual_summon: true`,
  `priority: 50`.
- **Effect**: The addressed device does its own manual takeover for its managed headphones, as if
  its menu's Connect was used. Older peers ignore the unknown type.

The RemoteCompanion add-on also has a Disconnect Headphones action ("disconnect headphones" spoken
to the iPhone's assistant). It asks the iPhone to release its own local headphone link through the
same user-released session the Mac menu's release uses, so the reconciler does not immediately
reconnect. If a peer currently holds the headphones, this version only names that device in a
banner instead of releasing the link remotely.

### `CLAIM_AUDIO` (Handshake Complete)
Broadcast by the winning device once it has successfully connected to the target Bluetooth headphones.
- **Reliability**: This claim is the only trigger for a playing peer's automatic pull, so it may be sent as a short burst (up to 3 packets about 600ms apart). Receivers MUST treat repeated claims for the same connection as idempotent.
- **Payload**:
  - `connected`: `true`
  - `latency_ms`: Time taken from `REQUEST_AUDIO` to successful connection.

---

## 4. State Machine & Flow

```
Device A (Initiator - macOS)               Device B (Current Holder - iOS)
          │                                              │
  [Playback Starts]                                      │
          │                                              │
          ├─── REQUEST_AUDIO ───────────────────────────>│
          │                                       [Receive REQUEST]
          │<── RELEASE_ACK ─────────────────────────────┤
          │                                       [Pause Playback]
          │                                       [Disconnect BT Link]
          │                                              │
          │<── RELEASE_AUDIO ────────────────────────────┤
          │                                              │
   [Connect BT Link]                                     │
   [Verify Route]                                        │
          │                                              │
          ├─── CLAIM_AUDIO (Broadcast) ─────────────────>│
```

### Conflict Resolution Rules
1. **Timestamp Arbitration**: If both devices broadcast `REQUEST_AUDIO` within 500ms of each other, the device with the newest user-initiated timestamp wins.
2. **Phone Call Override**: An incoming/active phone call (`priority: 100`) always preempts standard media (`priority: 10`).
3. **Fallback Timeout**: If Device B fails to send `RELEASE_AUDIO` within 600ms, Device A proceeds to force the Bluetooth connection hijack directly. If Device B sends `RELEASE_ACK`, Device A extends the wait to ~4s for the real `RELEASE_AUDIO` instead.
