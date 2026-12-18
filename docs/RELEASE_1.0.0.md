# Release plan: 1.0.0

Status: ready to push. Release files are built. Local commit is made only after this plan is reviewed.

## Done

- Version is `1.0.0` in `ios/control`, `android/app/build.gradle`, `macos/build_app.sh`, the three iOS `Info.plist` files, and `CHANGELOG.md`.
- Tag will be `v1.0.0`. The protocol spec keeps its own version, `1.1.0`.
- Script tests pass (`python3 -m unittest discover scripts/tests`: 9 tests OK).
- macOS tests could not run on this Mac: `swift test` needs full Xcode (`XCTest`), and only the command-line tools are installed.
- Release files built with `SKIP_MAC_BUILD=1 ./scripts/package_release.sh`:
  - `dist/AudioHandoff-1.0.0-macOS.zip`
  - `dist/com.saihgupr.audiohandoff_1.0.0_iphoneos-arm64.deb`
  - `dist/com.saihgupr.audiohandoff_1.0.0_iphoneos-arm.deb`
  - `dist/AudioHandoff-1.0.0.apk`
  - `dist/SHA256SUMS`
- Mac build note: a full `swift build` failed because the `SwiftUIMacros` plugin is missing without Xcode. The release zip reuses the Dec 14 Release binary. No Mac source file is newer than that binary.
- Installed and checked on devices: Google TV (`192.168.1.47:5555`, now 1.0.0 / versionCode 4), iPhone, and iPad (both 1.0.0).
- Snapshots are in `assets/screenshots/`: Android TV dashboard (`android-tv.png`), iPhone AudioHandoff settings pane (`ios/iphone-settings.png`), iPad Control Center tile (`ios/ipad-control-center.png`), and 13 Mac popover states (`mac/`).

## Steps

1. Check the working tree.
   - Confirm no secrets or local settings are staged (`scripts/.ah_env`, `deploy.sh`, `dist/` are ignored).
2. Commit the release changes on `main`.
   - Stage the version bumps, README, CHANGELOG, `.gitignore`, `.ignore`, `macos/build_app.sh`, `scripts/package_release.sh`, this plan doc, and `assets/screenshots/`.
   - One local commit, in your voice, with no AI attribution.
3. Tag and push (only with your go-ahead).
   - Create tag `v1.0.0`.
   - Push `main` and the tag to GitHub.
4. Create the GitHub release (only with your go-ahead).
   - Title: `1.0.0`.
   - Body: the 1.0.0 section of `CHANGELOG.md`, plus screenshot links.
   - Attach the four release files and `SHA256SUMS` from `dist/`.
   - Show you the exact draft and wait for a fresh yes before posting.
5. Quick check after publish.
   - Open the release page and confirm the downloads are listed.

## Before push

- Show me the local commit first, then confirm the push, tag, and release draft.
