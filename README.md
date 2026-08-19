# AudioHandoff 🎧⚡

**Automatic Bluetooth Device Switching for Any Headphones across iOS, macOS, and Android TV.**

AudioHandoff replicates Apple's seamless AirPods automatic switching experience for **any standard Bluetooth headphones** (Sony, Bose, Sennheiser, Pixel Buds, Beats, etc.).

When you start playing media on your Mac, iPhone, or Android TV, other devices automatically pause or yield the audio route, and the active device captures the Bluetooth connection in real time.

---

## Features
- **Zero-Config Local Mesh**: Discovers and coordinates active devices across your local Wi-Fi network via UDP broadcast (port 58240).
- **Sub-Second Handshake**: Fast peer-to-peer negotiation (`REQUEST_AUDIO` &rarr; `RELEASE_AUDIO` &rarr; `CLAIM_AUDIO`).
- **macOS Menu Bar App**: Native Swift menu bar companion with target device selector, live status, and one-click manual override.
- **iOS Jailbreak Tweak**: Rootless SpringBoard tweak hooking `MediaRemote` playback and `BluetoothManager.framework`.
- **Android TV Companion**: Direct integration with [AndroidTVBluetooth](https://github.com/saihgupr/AndroidTVBluetooth) (`com.saihgupr.btcontrol`).
- **Smart Debouncing**: Avoids connection thrashing from short notification dings or muted autoplay previews.

---

## Architecture & Components

```
AudioHandoff/
├── protocol/                     # Shared mesh network protocol specification
│   └── protocol.md
├── macos/                        # macOS Swift Menu Bar App & Core Mesh
│   ├── Package.swift
│   └── Sources/
│       ├── AppDelegate.swift     # Menu bar UI and user settings
│       ├── BluetoothController.swift # IOBluetooth connection engine
│       ├── MediaRemoteObserver.swift # Playback observer
│       ├── MeshNetworkManager.swift  # UDP mesh broadcaster & listener
│       ├── HandoffCoordinator.swift  # Arbitration state machine
│       └── main.swift
├── ios/                          # iOS Jailbreak Tweak (Theos)
│   ├── Makefile
│   ├── control
│   ├── AudioHandoff.plist
│   ├── Tweak.x                  # SpringBoard MediaRemote hooks
│   ├── AHBluetoothManager.m     # BluetoothManager.framework wrapper
│   ├── AHMeshManager.m          # iOS UDP mesh socket handler
│   └── AHCoordinator.m          # iOS arbitration coordinator
├── android/                      # Android TV / Mobile Companion
│   ├── README.md
│   └── audio_handoff_atv.py     # UDP daemon for Android TV (com.saihgupr.btcontrol)
└── scripts/
    └── mock_mesh.py             # CLI monitor and packet simulator
```

---

## Quick Start

### 1. macOS Companion
```bash
cd macos
swift build -c release
.build/release/AudioHandoffMac
```
- Click the 🎧 headphones icon in the menu bar.
- Under **Target Headphone**, select your paired headphones.

### 2. iOS Jailbreak Tweak
```bash
cd ios
make package install
```
- The tweak runs automatically inside SpringBoard and connects to the same local Wi-Fi mesh.

### 3. Android TV
```bash
adb push android/audio_handoff_atv.py /data/local/tmp/
adb shell python3 /data/local/tmp/audio_handoff_atv.py --headphone "Sony WH-1000XM5"
```

### 4. Testing & Simulating Mesh Events
You can monitor the live local mesh or simulate playback events with the included CLI tool:
```bash
# Monitor all network handoff packets in real time:
./scripts/mock_mesh.py listen

# Simulate an audio request from a test device:
./scripts/mock_mesh.py request --headphone "Sony WH-1000XM5"
```

---

## License
MIT License.
