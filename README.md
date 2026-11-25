<img src="assets/icon.png" align="right" width="64" height="64" alt="AudioHandoff" />

# AudioHandoff

**Seamless AirPods-style Automatic Bluetooth Headphone Switching across macOS, iOS, and Android (TV, Phones & Tablets).**

AudioHandoff brings Apple's seamless AirPods automatic switching experience to **any standard Bluetooth headphones** (Sony WH-1000XM3/XM4/XM5, Bose QuietComfort / Ultra, Sennheiser, Pixel Buds, Beats, etc.).

When you start playing media on your Mac, iPhone, iPad, Android phone, tablet, or Google TV / Android TV, the holding device automatically pauses playback and yields the Bluetooth connection, allowing the active device to capture the audio stream in real time.

---

## Key Features

- **Zero-Configuration Local Mesh**: Peer nodes auto-discover and communicate over your local Wi-Fi network using UDP broadcast on port `58240`.
- **Sub-Second Arbitration Handshake**: Fast peer-to-peer negotiation protocol (`REQUEST_AUDIO` -> `RELEASE_AUDIO` -> `CLAIM_AUDIO`), preceded by a ~2s route-stabilization check on fresh playback starts so AirPlay sessions and pause transitions never trigger a false handoff.
- **Universal Android Support**: Adaptive responsive layout runs natively on Google TV & Android TV (D-pad optimized split view) and Android mobile phones/tablets (touch-friendly portrait scroll) with automatic hardware and interface detection.
- **Intelligent Media & Splash Filter**:
  - **Metadata Content Gating**: Distinguishes real playback from cold-launch splash animations (e.g. Tubi opening sting, UI sound effects) by gating handoffs on valid media metadata.
  - **Short Duration Threshold**: Filters out preview clips and trailers (<60s) to prevent unwanted switching while browsing.
- **Multi-Device Target Management**: Manage multiple paired headphones across devices with individual toggles; checked devices automatically sort to the top.
- **Native Glassmorphic HUD & Toast Feedback**:
  - **iOS**: Apple-style Glassmorphism blur HUD (`AHBannerHUD`) with dynamic sizing, SF Symbols, and spring physics.
  - **macOS**: Native system notifications for connection and release events.
  - **Android (Mobile / Google TV / Android TV)**: Clean on-screen toast feedback for explicit user actions; automated background connection attempts fail silently without spamming notifications when headphones are powered off.
  - **Notification Toggles**: Configurable "Show Notifications" switch across all platforms (enabled by default).
- **Idle Bystander Protection**: Devices only connect on audio release if they are actively playing media, preventing idle devices from hijacking headphones or showing unneeded notifications.
- **Control Center Toggle (iOS)**: A Control Center tile turns automatic switching on or off. Long-press the tile to pull your managed headphones onto the iPhone or iPad, the same action as **Connect Headphones Here** on Android TV.
- **AirPlay-Aware Handoffs**: An iPad casting audio to a Mac is detected as "sender, not holder" via `MRAVOutputContext` route inspection, so it never claims the headphones. The receiving Mac defends them with an audio-flow sensor (CoreAudio RMS on the default output) that sees audio `MediaRemote` does not, answering `AUDIO_IN_USE` instead of yielding. Pausing never transfers ownership.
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

### 2. macOS (Menu Bar Companion)
- **Environment**: macOS 12.0+ (Monterey, Ventura, Sonoma, Sequoia).
- **Permissions**: Standard Bluetooth permission for `IOBluetooth` device management.
- **Dependencies**: None. 100% standalone native Swift / AppKit binary with zero external package dependencies.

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
├── protocol/                     # Shared mesh network protocol specification
│   └── protocol.md
├── macos/                        # macOS Native Swift Menu Bar App
│   ├── Package.swift
│   └── Sources/
│       ├── AppDelegate.swift     # Menu bar UI, recent activity log, device checklists
│       ├── BluetoothController.swift # IOBluetooth connection engine
│       ├── MediaRemoteObserver.swift # MediaRemote playback observer
│       ├── MeshNetworkManager.swift  # UDP mesh broadcaster & listener (port 58240)
│       ├── HandoffCoordinator.swift  # Arbitration state machine
│       └── main.swift
├── ios/                          # iOS Jailbreak Tweak (Theos)
│   ├── Makefile
│   ├── control
│   ├── Tweak.x                  # SpringBoard MediaRemote hooks
│   ├── AHBluetoothManager.m     # BluetoothManager.framework wrapper
│   ├── AHMeshManager.m          # iOS UDP mesh socket handler
│   ├── AHCoordinator.m          # Arbitration coordinator & Glassmorphism AHBannerHUD
│   ├── ccmodule/                # Control Center tile (tap toggles, long press connects here)
│   └── prefs/                   # PreferenceLoader settings bundle (Settings app)
│       └── AHPRootListController.m
├── android/                      # Native Android Universal App & Service (TV, Mobile, Tablets)
│   ├── README.md
│   ├── app/
│   │   └── src/main/
│   │       ├── res/
│   │       │   ├── layout/activity_main.xml       # Portrait scrollable layout (Phones)
│   │       │   └── layout-land/activity_main.xml  # Split landscape layout (TV & Tablets)
│   │       └── java/com/saihgupr/audiohandoff/
│   │           ├── MainActivity.kt               # Universal dashboard with adaptive platform UI
│   │           ├── AudioHandoffService.kt        # Persistent foreground service
│   │           ├── BluetoothController.kt        # Hidden Bluetooth reflection (A2DP / HFP / HID)
│   │           ├── MediaSessionListenerService.kt # System-wide playback tracker & duration filter
│   │           ├── MeshNetworkManager.kt         # UDP multicast socket manager & platform detector
│   │           ├── HandoffCoordinator.kt         # State machine, metadata gating & toast engine
│   │           ├── DeviceAdapter.kt              # RecyclerView adapter with auto-sort
│   │           └── BootReceiver.kt               # Auto-start on boot
│   └── build.gradle
└── deploy.sh                     # Unified build & deployment script for all targets
```

---

## Quick Start and Deployment

### 1. macOS Companion
```bash
cd macos
swift build -c release
.build/release/AudioHandoffMac
```
- The AudioHandoff icon will appear in your menu bar.
- Open the menu bar dropdown to move the headphones between your devices, or open Settings to manage headphones, choose which devices appear in that dropdown, and see mesh diagnostics.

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

### 3. Google TV
Deploy directly to your Chromecast / Google TV device via ADB:

```bash
# Deploys to default 192.168.1.105:5555
./deploy.sh android

# Or specify a custom target:
ATV_HOST="192.168.1.50:5555" ./deploy.sh android
```
- Launches the **AudioHandoff** Leanback dashboard to configure managed devices, monitor live connection status, and test network handoffs.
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

All messages are exchanged via UDP broadcast as JSON payloads:

1. **`REQUEST_AUDIO`**: Broadcasted when a device starts playing media and needs the Bluetooth connection.
2. **`RELEASE_AUDIO`**: Broadcasted by the currently connected device after disconnecting the headphones and pausing local media.
3. **`CLAIM_AUDIO`**: Broadcasted when a device successfully connects to the headphones to notify peers.
4. **`AUDIO_IN_USE`**: Sent if a device is actively playing and rejects a takeover.
5. **`ANNOUNCE`**: Heartbeat packet announcing device presence and IP address.

---

## Performance and Battery Impact

AudioHandoff is strictly **event-driven** with **zero background polling loops or periodic wakeups**:

- **iOS (iPhone / iPad)**: Hooks directly into the system `MediaRemote` notification stream. Mesh sockets use asynchronous GCD kernel listeners. Consumes **0.0% idle CPU** and **~2-3 MB RAM** inside SpringBoard, resulting in undetectable battery impact (<0.2%/day).
- **macOS**: Built with 100% native Swift and Apple's `Network.framework`. Consumes **0.0% idle CPU** and **~15-20 MB RAM** with 0.0 energy impact in Activity Monitor.
- **Google TV**: Relies on system-dispatched `MediaSession` and `AudioPlaybackCallback` notifications with blocking socket threads. Operates at **0.0% idle CPU** and **~20-30 MB RAM**.

---

## License
MIT License.
