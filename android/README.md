# AudioHandoff: Android TV Companion App & Service

## Overview
AudioHandoff for Android TV is a native TV application and persistent background service (`com.saihgupr.audiohandoff`) that coordinates automatic Bluetooth headphone switching across macOS, iOS, and Android TV / Google TV.

---

## Features

- **Native Leanback TV Dashboard**: Visual interface for Android TV with D-Pad navigation, live connection & mesh state, and real-time mesh activity stream.
- **Sub-100ms Media Playback Tracking**: Listens for system-wide media playback (SmartTube, YouTube, Netflix, Plex, Spotify, Prime Video, Kodi, etc.) via `NotificationListenerService` / `MediaSessionManager` and `AudioManager.AudioPlaybackCallback`.
- **Zero-Config Local Mesh**: Broadcasts and listens on UDP `58240` with `WifiManager.MulticastLock` and `PowerManager.WakeLock`.
- **Automatic Headphone Negotiation**:
  - When media playback starts on Android TV, broadcasts `REQUEST_AUDIO` to prompt Mac/iOS nodes to yield the Bluetooth audio link.
  - When remote nodes request audio, automatically disconnects the target headphones, pauses active media, and broadcasts `RELEASE_AUDIO`.
  - When remote nodes release audio, connects immediately to the target headphones.
- **Background Foreground Service & Boot Support**: Automatically starts on TV boot (`BOOT_COMPLETED`) and stays active in the background.

---

## 1. Quick Deployment via ADB

Deploy directly to your Android TV / Google TV using `deploy.sh`:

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
