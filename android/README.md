# AudioHandoff: Android Universal Companion App & Service

## Overview
AudioHandoff for Android is a native application and persistent background service (`com.saihgupr.audiohandoff`) that coordinates automatic Bluetooth headphone switching across macOS, iOS, Google TV / Android TV, and Android mobile phones and tablets.

---

## Features

- **Universal Responsive Interface**:
  - **Google TV & Android TV**: Split landscape dashboard with D-Pad navigation, live connection & mesh state, and real-time mesh activity stream. Dynamically detects Google TV vs standard Android TV interface.
  - **Phones & Tablets**: Touch-friendly scrollable portrait layout with adaptive badges and controls.
- **Intelligent Playback Filtering & Splash Protection**:
  - **Content Metadata Gating**: Distinguishes actual video/audio content from cold-launch splash animations (e.g., Tubi launch sting) and UI audio by requiring valid media metadata before initiating audio handoffs.
  - **Short Duration Threshold**: Bypasses preview clips and trailers (<60s) via `MediaMetadata` duration analysis.
- **Sub-100ms Media Playback Tracking**: Listens for system-wide media playback (SmartTube, YouTube, Netflix, Tubi, Plex, Spotify, Prime Video, Kodi, etc.) via `NotificationListenerService` / `MediaSessionManager` and `AudioManager.AudioPlaybackCallback`.
- **Zero-Config Local Mesh**: Broadcasts and listens on UDP `58240` with `WifiManager.MulticastLock` and `PowerManager.WakeLock`.
- **Silent Background Reconnections**: Background auto-switching connects smoothly without visual toast interruptions when target headphones are offline or powered off. Automated attempts are bounded (up to 5 tries with backoff) and then stop until playback restarts, so powered-off headphones never trigger an endless reconnect loop. Toasts remain active for direct manual UI actions.
- **Automatic Headphone Negotiation**:
  - When media playback starts on Android, broadcasts `REQUEST_AUDIO` to prompt Mac/iOS nodes to yield the Bluetooth audio link.
  - When remote nodes request audio, automatically disconnects the target headphones, pauses active media, and broadcasts `RELEASE_AUDIO`.
  - When remote nodes release audio, connects immediately to the target headphones.
- **Background Foreground Service & Boot Support**: Automatically starts on device boot (`BOOT_COMPLETED`) and stays active in the background.

---

## 1. Quick Deployment via ADB

Deploy directly to your Google TV using `deploy.sh`:

```bash
# Deploys to default 192.168.1.105:5555
./deploy.sh android

# Or deploy to a custom host:
ATV_HOST="192.168.1.50:5555" ./deploy.sh android
```

This command builds the APK (`./gradlew assembleDebug`), installs it on the TV, automatically grants required permissions (`BLUETOOTH_CONNECT`, `BLUETOOTH_SCAN`, notification listener), and launches the app.

---

## 2. Manual Permissions via ADB (if needed)

```bash
adb shell pm grant com.saihgupr.audiohandoff android.permission.BLUETOOTH_CONNECT
adb shell pm grant com.saihgupr.audiohandoff android.permission.BLUETOOTH_SCAN
adb shell pm grant com.saihgupr.audiohandoff android.permission.POST_NOTIFICATIONS
adb shell cmd notification allow_listener com.saihgupr.audiohandoff/.MediaSessionListenerService
```
