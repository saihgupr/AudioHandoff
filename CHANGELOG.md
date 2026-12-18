# Changelog

All notable changes to AudioHandoff are documented in this file.

## 1.0.0 - 2026-12-18

### Highlights

- **Desired-state handoff reconciler.** Every device now works toward one desired owner instead of trading one-off events. Handoffs start as soon as playback starts, and recover when a claim is lost, a peer goes silent, or the headphones are power-cycled.
- **Verified audio routes.** A Bluetooth link alone no longer counts as connected. Connects confirm a real CoreAudio route and recycle link-only connections instead of leaving the headphones stuck.
- **RemoteCompanion add-on (iOS).** Connect Headphones Here, Summon Headphones to Device, Disconnect Headphones, and Automatic Switching On / Off / Toggle actions, with assistant phrases.
- **Manual control on every platform.** Summon the headphones from the Mac menu bar, the iOS Control Center tile, or the Android dashboard; send them to a named device; release them from the Mac menu or the RemoteCompanion add-on.

### iOS

- Control Center tile: tap toggles automatic switching, long-press brings the managed headphones to the device.
- Settings: automatic switching, notifications, Auto-Transfer When Playing, volume after connection, and managed headphones.
- Handoffs recover after resprings, multipoint reconnects, lost claims, and headphone power cycles.
- Connecting and transfer toasts show immediately; connection failure toasts removed.

### macOS

- New Settings window: general toggles, set volume on connect, managed headphones, device visibility and renaming for the menu bar, and mesh diagnostics with recent decisions.
- The menu bar popover shows which device holds the headphones and offers one action per state.
- Compact handoff notifications (device name plus the action). Connection failures stay in Settings -> Advanced -> Recent decisions.
- The menu bar glyph stays with this Mac while a peer holds the headphones or a transfer is in progress.
- A paused Mac no longer advertises playback, and mesh sends no longer wedge on dead peer addresses.
- Media info comes from a long-lived helper stream instead of spawning `osascript` on every poll.

### Android

- **Connect Headphones Here** button on the Google TV / Android TV dashboard; it becomes **Disconnect Headphones** while connected.
- Excluded Apps manager, Auto-Transfer When Playing, toast alerts, and managed headphones with auto-sort.
- Handoffs survive lost packets and slow connects, and connects verify the audio route.
- Silent, bounded background reconnects when the headphones are powered off; playback detection and claim tracing fixed.

### Tooling and protocol

- Protocol spec covers `RELEASE_ACK`, `SUMMON` directed takeovers, `AUDIO_IN_USE` takeover protection, and the RemoteCompanion actions.
- `scripts/ah_play.sh` controls playback on every device for handoff tests.
- `scripts/package_release.sh` builds the macOS zip, iOS rootless and rootful debs, and a signed Android APK into `dist/`.
