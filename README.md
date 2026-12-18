<img src="assets/icon.png" align="right" width="64" height="64" alt="AudioHandoff" />

# AudioHandoff

**Seamless AirPods-style Automatic Bluetooth Headphone Switching across macOS, iOS, and Android (TV, Phones & Tablets).**

AudioHandoff brings Apple's seamless AirPods automatic switching experience to **any standard Bluetooth headphones** (Sony WH-1000XM3/XM4/XM5, Bose QuietComfort / Ultra, Sennheiser, Pixel Buds, Beats, etc.).

When you start playing media on your Mac, iPhone, iPad, Android phone, tablet, or Google TV / Android TV, the holding device automatically pauses playback and yields the Bluetooth connection, allowing the active device to capture the audio stream in real time.

---

## Download

Grab the latest builds from [Releases](https://github.com/saihgupr/AudioHandoff/releases):

| Platform | Asset | Install |
| --- | --- | --- |
| iOS (rootless) | `com.saihgupr.audiohandoff_<version>_iphoneos-arm64.deb` | Install with Sileo or Filza on iOS 15-16+ (Dopamine, Palera1n) |
| iOS (rootful) | `com.saihgupr.audiohandoff_<version>_iphoneos-arm.deb` | Install with Sileo, Cydia or Filza on iOS 14+ (Taurine, unc0ver, checkra1n) |
| macOS | `AudioHandoff-<version>-macOS.zip` | Unzip `AudioHandoff.app` into Applications |
| Android | `AudioHandoff-<version>.apk` | Install on Google TV, Android TV, phones or tablets and grant the permissions below |

The macOS app is ad-hoc signed, not notarized. If macOS blocks the first launch, right-click `AudioHandoff.app` and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/AudioHandoff.app`.

---

## Screenshots

<p align="center">
  <img src="assets/screenshots/android-tv.png" width="640" alt="AudioHandoff on Google TV" />
  <img src="assets/screenshots/ios/iphone-settings.png" width="260" alt="AudioHandoff settings on iPhone" />
</p>

---

## Key Features

- **Zero-Configuration Local Mesh**: Peer nodes auto-discover and communicate over your local Wi-Fi network using UDP broadcast on port `58240`.
- **Sub-Second Arbitration Handshake**: Fast peer-to-peer negotiation protocol (`REQUEST_AUDIO` -> `RELEASE_ACK` -> `RELEASE_AUDIO` -> `CLAIM_AUDIO`) that reconciles as soon as playback starts. A holder with real audio flowing answers `AUDIO_IN_USE`, so AirPlay sessions and pause transitions never trigger a false handoff.
- **Universal Android Support**: Adaptive responsive layout runs natively on Google TV & Android TV (D-pad optimized split view) and Android mobile phones/tablets (touch-friendly portrait scroll) with automatic hardware and interface detection.
- **Intelligent Media & Splash Filter**:
  - **Metadata Content Gating**: Distinguishes real playback from cold-launch splash animations (e.g. Tubi opening sting, UI sound effects) by gating handoffs on valid media metadata.
  - **Short Duration Threshold**: Filters out preview clips and trailers (<60s) to prevent unwanted switching while browsing.
- **Multi-Device Target Management**: Manage multiple paired headphones across devices with individual toggles; checked devices automatically sort to the top.
- **Native Glassmorphic HUD & Toast Feedback**:
  - **iOS**: Apple-style Glassmorphism blur HUD (`AHBannerHUD`) with dynamic sizing, SF Symbols, and spring physics.
  - **macOS**: Compact system notifications for handoffs, with the device name on the bold line and the action underneath. Connection failures stay in Settings -> Advanced -> Recent decisions.
  - **Android (Mobile / Google TV / Android TV)**: Clean on-screen toast feedback for explicit user actions; automated background connection attempts fail silently without spamming notifications when headphones are powered off.
  - **Notification Toggles**: Configurable "Show Notifications" switch across all platforms (enabled by default).
- **Idle Bystander Protection**: Devices only connect on audio release if they are actively playing media, preventing idle devices from hijacking headphones or showing unneeded notifications.
- **Control Center Toggle (iOS)**: A Control Center tile turns automatic switching on or off. Long-press the tile to pull your managed headphones onto the iPhone or iPad, the same action as **Connect Headphones Here** on Android TV.
- **AirPlay-Aware Handoffs**: An iPad casting audio to a Mac is detected as "sender, not holder" via `MRAVOutputContext` route inspection, so it never claims the headphones. The receiving Mac defends them with an audio-flow sensor (CoreAudio RMS on the default output) that sees audio `MediaRemote` does not, answering `AUDIO_IN_USE` instead of yielding. Pausing never transfers ownership.
- **Manual Control From Every Device**: Use **Connect Headphones Here**, **Release headphones**, or **Move to** from the Mac menu bar; long-press the iOS Control Center tile to bring the headphones over; or use the **Connect Headphones Here** button on the Android dashboard, which becomes **Disconnect Headphones** while connected.
- **RemoteCompanion Add-On (iOS)**: Bundles an `AudioHandoff: Connect Headphones Here` add-on with **Connect Headphones Here**, **Summon Headphones to Device**, **Disconnect Headphones**, and **Automatic Switching On / Off / Toggle** actions and assistant phrases for each.
- **Device Names and Menu Bar Overrides (macOS)**: Rename devices and hide the ones you do not want in the menu bar without unpairing or disabling them.
- **Verified Handoff Recovery**: A Bluetooth link alone is not treated as connected. Handoffs verify the audio route, recycle link-only connections, and recover from lost claims, resprings, multipoint reconnects, and headphone power cycles.
- **Persistent Background Services**: Starts on boot (`BOOT_COMPLETED`) on Android and runs natively in SpringBoard on iOS and as a menu bar accessory on macOS.

---

## Platform Requirements and Prerequisites

### 1. iOS (iPhone / iPad)
- **Environment**: Jailbroken iOS device running iOS 14 through iOS 16+.
- **Tweak Injection**: `mobilesubstrate` (or `ElleKit` on Dopamine, `libhooker` on Taurine).
- **Settings Bundle**: `PreferenceLoader` (to render the AudioHandoff pane in the native iOS Settings app).
- **Schemes Supported**: 
  - **Rootless**: iOS 15-16+ (Dopamine, Palera1n, Sileo).
  - **Rootful**: iOS 14+ (Taurine, unc0ver, checkra1n, Cydia/Sileo).
- **Frameworks**: Uses native private `MediaRemote.framework` and `BluetoothManager.framework` (loaded dynamically at runtime).
- **Add-On**: Includes a RemoteCompanion add-on with connect, summon, disconnect, and automatic switching actions (voice assistant phrases included).

### 2. macOS (Menu Bar Companion)
- **Environment**: macOS 13.0+ (Ventura or later).
- **Permissions**: Standard Bluetooth permission for `IOBluetooth` device management.
- **Dependencies**: None. 100% standalone native Swift / AppKit binary with zero external package dependencies.
- **Signing**: Ad-hoc signed, not notarized. Use right-click -> Open on first launch if macOS blocks it.

### 3. Android (TV, Phones, Tablets)
- **Environment**: Android 8.0 to 14+ (API 26-34+).
- **Root Access**: **Not Required**. Runs as a standard app and persistent foreground service.
- **Permissions**:
  - `BLUETOOTH_CONNECT` & `BLUETOOTH_SCAN` (device audio routing).
  - **Notification Listener Access** (`NotificationListenerService` for system-wide media playback detection).
  - *Note*: All permissions are automatically granted during ADB installation via `deploy.sh`.

---

## Architecture and Platform Implementations

```
AudioHandoff/
├── protocol/protocol.md           # Shared mesh protocol spec (v1.1.0)
├── macos/                         # Native Swift menu bar companion
│   ├── Package.swift
│   ├── build_app.sh               # Builds AudioHandoff.app; --package skips install
│   ├── Sources/
│   │   ├── AppDelegate.swift      # Menu bar item, popover, settings window
│   │   ├── MenubarViewModel.swift # Screen model, toggles, preferences
│   │   ├── PopoverView.swift      # Menu bar popover UI
│   │   ├── PopoverStore.swift     # Action handling for the popover
│   │   ├── SettingsWindow.swift   # General, Headphones, Devices, Advanced panes
│   │   ├── BluetoothController.swift     # IOBluetooth connection engine
│   │   ├── AudioOutput.swift      # CoreAudio route checks and default output
│   │   ├── AudioActivityMonitor.swift    # Audio-flow defense sensor
│   │   ├── MediaRemoteObserver.swift     # MediaRemote stream observer
│   │   ├── MeshNetworkManager.swift      # UDP mesh broadcaster and listener (port 58240)
│   │   ├── HandoffCoordinator.swift      # Desired-state reconciler
│   │   ├── Model/SnapshotBuilder.swift
│   │   └── Presentation/          # Pure Swift state, copy, presenters, menu bar glyphs
│   └── Tests/AudioHandoffPresentationTests/
├── ios/                           # iOS jailbreak tweak (Theos)
│   ├── Makefile, control
│   ├── Tweak.x                    # SpringBoard hooks and remote commands
│   ├── AHBluetoothManager.{h,m}    # BluetoothManager.framework wrapper
│   ├── AHMeshManager.{h,m}         # iOS UDP mesh socket handler
│   ├── AHHandoffEngine.{h,m}      # Desired-owner resolution
│   ├── AHCoordinator.{h,m}         # Reconciler, glassmorphic AHBannerHUD and toasts
│   ├── ccmodule/                  # Control Center tile
│   ├── prefs/                     # PreferenceLoader settings bundle
│   └── layout/Library/RemoteCompanion/AddOns/handoff.json
├── android/                       # Universal Android app and service (TV, phones, tablets)
│   ├── README.md
│   ├── build.gradle
│   └── app/src/main/
│       ├── res/layout/activity_main.xml       # Portrait scrollable layout (phones)
│       ├── res/layout-land/activity_main.xml  # Split landscape layout (TV, tablets)
│       └── java/com/saihgupr/audiohandoff/
│           ├── MainActivity.kt, AudioHandoffService.kt, BootReceiver.kt
│           ├── BluetoothController.kt, MediaSessionListenerService.kt
│           ├── MeshNetworkManager.kt, HandoffCoordinator.kt, HandoffEngine.kt
│           ├── DeviceAdapter.kt, ExcludedAppsAdapter.kt, AppPickerAdapter.kt, LogAdapter.kt
│           └── ConnectHereReceiver.kt, Prefs.kt
├── scripts/                       # Diagnostics, testing and release tooling
│   ├── ah_repro.sh, ah_doctor.sh, ah_trace.py, ah_play.sh, ah_watch.sh
│   ├── ah_connect_tv.sh, mesh_probe.py, mock_mesh.py
│   └── package_release.sh         # Builds release artifacts into dist/
├── docs/                          # DEBUGGING.md, TODO.md, MACOS_UI_REBUILD.md
├── CHANGELOG.md
└── deploy.sh                      # Local build and install script for each target
```

---

## Quick Start and Deployment

To build the release downloads (macOS zip, iOS rootless and rootful debs, and a signed Android APK) into `dist/`:

```bash
./scripts/package_release.sh
```

### 1. macOS Companion
```bash
cd macos
swift build -c release
.build/release/AudioHandoffMac
```
- The AudioHandoff icon will appear in your menu bar.
- Open the menu bar dropdown to move the headphones between your devices, or open Settings to manage headphones, rename or hide devices in that dropdown, set volume on connect, and see mesh diagnostics.

### 2. iOS Jailbreak Tweak (iPhone / iPad)
Deploy directly over SSH with `deploy.sh`:

```bash
# Deploy to iPhone (Rootless / Sileo / Dopamine)
./deploy.sh iphone

# Deploy to iPad (Rootful / iOS 14 / Taurine / unc0ver)
./deploy.sh ipad
```
- Open **Settings -> AudioHandoff** to toggle automatic switching, notifications, and manage individual headphones.
- The **AudioHandoff** tile in Control Center shows whether automatic switching is on. Tap it to toggle, or long-press it to bring the managed headphones to this device without changing the setting.
- RemoteCompanion picks up the **AudioHandoff: Connect Headphones Here** add-on, with actions to connect the headphones, summon them to a named device, disconnect them, or turn automatic switching on, off, or toggle it.

### 3. Google TV
Deploy directly to your Chromecast / Google TV device via ADB:

```bash
# Deploys to default 192.168.1.105:5555
./deploy.sh android

# Or specify a custom target:
ATV_HOST="192.168.1.50:5555" ./deploy.sh android
```
- Launches the **AudioHandoff** Leanback dashboard to configure managed devices, monitor live connection status, and test network handoffs.
- Use **Connect Headphones Here** on the dashboard to pull the headphones to the TV (it becomes **Disconnect Headphones** while connected), and **Manage** next to Excluded Apps to ignore playback from chosen apps.
- The TV advertises the name set in **Settings -> System -> About -> Device name** (falling back to the hardware model), so it shows up on other devices as e.g. `onn 4K Pro` instead of a generic "Google TV".
- To take the headphones from another device over ADB (same as the **Connect Headphones Here** button):

```bash
./scripts/ah_connect_tv.sh
```

---

## Troubleshooting

If a handoff does not happen, start with the one-shot workflow:

```bash
./scripts/ah_repro.sh --initiator iphone --holder mac
```

It checks device health, captures one attempt, and names the first missing hop
in the handoff chain with a likely cause and next action. See
[docs/DEBUGGING.md](docs/DEBUGGING.md) for the full method.

---

## Protocol Overview (Port 58240)

All messages are exchanged via UDP broadcast as JSON payloads. See [protocol/protocol.md](protocol/protocol.md) for the full specification (v1.1.0):

1. **`REQUEST_AUDIO`**: Broadcast when a device starts playing media and wants the Bluetooth connection.
2. **`RELEASE_ACK`**: Sent immediately by the holder before disconnecting, so the initiator waits for the real release instead of racing the disconnect.
3. **`RELEASE_AUDIO`**: Broadcast by the connected device after it disconnects the headphones and pauses local media.
4. **`CLAIM_AUDIO`**: Broadcast when a device connects to the headphones to notify peers.
5. **`AUDIO_IN_USE`**: Sent when a device is playing, or has audio flowing, and rejects a takeover.
6. **`SUMMON`**: Directed takeover addressed to one device; the recipient connects the headphones and the sender only yields if it holds them.
7. **`ANNOUNCE`**: Presence and ownership heartbeat announcing device name, platform, IP address, playback state, and connected Bluetooth devices.

---

## Performance and Battery Impact

AudioHandoff is **event-driven**: playback changes come from system notifications (`MediaRemote`, `MediaSession`, `AudioPlaybackCallback`), and the mesh sends a small presence heartbeat every 5 seconds so peers can tell live devices from stale ones. It does not poll player state.

- **iOS (iPhone / iPad)**: Hooks directly into the system `MediaRemote` notification stream. Mesh sockets use asynchronous GCD kernel listeners. Consumes **~0% idle CPU** and **~2-3 MB RAM** inside SpringBoard.
- **macOS**: Built with 100% native Swift and Apple's `Network.framework`. Media info comes from a long-lived helper stream instead of spawning `osascript` on every poll. Consumes **~0% idle CPU** and **~15-20 MB RAM**.
- **Google TV**: Relies on system-dispatched `MediaSession` and `AudioPlaybackCallback` notifications with blocking socket threads. Operates at **~0% idle CPU** and **~20-30 MB RAM**.

---

## License
MIT License.
