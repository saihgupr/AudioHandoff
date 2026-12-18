<img src="assets/icon.png" align="right" width="64" height="64" alt="AudioHandoff" />

# AudioHandoff

Automatic Bluetooth headphone switching for macOS, iOS, and Android.

AudioHandoff brings AirPods-style automatic switching to regular Bluetooth
headphones like Sony, Bose, Sennheiser, Pixel Buds, and Beats. Start playing
media on one device and the device that holds the headphones pauses and hands
them over, so the new device can pick up the audio.

<p align="center">
  <img src="assets/screenshots/android-tv.png" width="640" alt="AudioHandoff on Google TV" />
  <img src="assets/screenshots/android-tv-toast.png" width="640" alt="Connecting to headphones on Google TV" />
</p>
<p align="center">
  <img src="assets/screenshots/ios/iphone-settings.png" width="260" alt="AudioHandoff settings on iPhone" />
  <img src="assets/screenshots/ios/iphone-transferring.png" width="260" alt="Transferring headphones on iPhone" />
</p>

## Download

For jailbroken iOS, add `https://saihgupr.github.io` in Sileo or Zebra, or grab
individual builds from the [Releases](https://github.com/saihgupr/AudioHandoff/releases) page.

| Platform | Asset | Notes |
| --- | --- | --- |
| iOS (rootless) | `com.saihgupr.audiohandoff_<version>_iphoneos-arm64.deb` | Sileo or Filza, iOS 15–16+ (Dopamine, Palera1n) |
| iOS (rootful) | `com.saihgupr.audiohandoff_<version>_iphoneos-arm.deb` | Sileo, Cydia, or Filza, iOS 14+ (Taurine, unc0ver, checkra1n) |
| macOS | `AudioHandoff-<version>-macOS.zip` | Unzip AudioHandoff.app into Applications (Apple Silicon / arm64, macOS 13+) |
| Android | `AudioHandoff-<version>.apk` | Google TV, Android TV, phones, and tablets |

The macOS app is ad-hoc signed and not notarized. If macOS blocks the first
launch, right-click `AudioHandoff.app` and choose **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/AudioHandoff.app
```

The iOS package needs a jailbroken device with PreferenceLoader and
MobileSubstrate (ElleKit and libhooker work too). The Android app needs
Bluetooth and Notification Listener access.

## How it works

Devices on the same Wi-Fi network find each other over UDP broadcast on port
58240. When a device starts playing media it asks for the headphones; the
current holder pauses, disconnects, and releases them. The protocol is
documented in [protocol/protocol.md](protocol/protocol.md).

Each platform has a few ways to take or hand over the headphones by hand: the
Mac menu bar, the iOS Control Center tile (long-press to pull the headphones
over), and the **Connect Headphones Here** button on the Android dashboard.

## Building

Build every release artifact into `dist/`:

```bash
./scripts/package_release.sh
```

Build and install a single target from this machine:

```bash
./deploy.sh iphone   # iOS
./deploy.sh ipad     # iOS
./deploy.sh mac      # macOS
./deploy.sh atv      # Google TV / Android
```

## Troubleshooting

If a handoff does not happen, run the one-shot check:

```bash
./scripts/ah_repro.sh --initiator iphone --holder mac
```

It checks device health, captures one attempt, and names the first step that
failed. Set your device addresses and SSH passwords in `scripts/.ah_env` (or
via `IPHONE_HOST`, `IPAD_HOST`, `ATV_HOST`, `IPHONE_PASS`, and `IPAD_PASS`).
See [docs/DEBUGGING.md](docs/DEBUGGING.md) for more.

## License

MIT

---

## Support & Feedback

If you encounter any issues, bugs, or have feature requests, please [open an issue on GitHub](https://github.com/saihgupr/AudioHandoff/issues).

AudioHandoff is open-source and free. If you find it useful, consider giving it a star on GitHub or making a donation to support development!

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/saihgupr)
