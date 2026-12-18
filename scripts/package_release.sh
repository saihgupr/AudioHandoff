#!/bin/bash
# Builds the release artifacts into dist/ without installing anything on devices.
#
#   ./scripts/package_release.sh
#
# SKIP_MAC_BUILD=1 reuses the last macOS Release binary (for machines without Xcode).
#
# Artifacts:
#   dist/AudioHandoff-<version>-macOS.zip
#   dist/com.saihgupr.audiohandoff_<version>_iphoneos-arm64.deb   (rootless)
#   dist/com.saihgupr.audiohandoff_<version>_iphoneos-arm.deb     (rootful)
#   dist/AudioHandoff-<version>.apk
#   dist/SHA256SUMS
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
mkdir -p "$DIST"

plist_version() {
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1"
}

VERSION="$(awk '/^Version:/ {print $2}' "$ROOT/ios/control")"
ANDROID_VERSION="$(sed -n 's/.*versionName "\(.*\)"/\1/p' "$ROOT/android/app/build.gradle" | head -n 1)"
MAC_VERSION="$(grep -A1 'CFBundleShortVersionString' "$ROOT/macos/build_app.sh" | tail -n 1 | sed -E 's/.*<string>(.*)<\/string>.*/\1/')"

fail_version() {
    echo "❌ Version mismatch: $1 is $2, ios/control is $VERSION"
    exit 1
}

[ "$ANDROID_VERSION" = "$VERSION" ] || fail_version "android/app/build.gradle" "$ANDROID_VERSION"
[ "$MAC_VERSION" = "$VERSION" ] || fail_version "macos/build_app.sh" "$MAC_VERSION"
for plist in ios/prefs/Info.plist ios/prefs/Resources/Info.plist ios/ccmodule/Resources/Info.plist; do
    PLIST_VERSION="$(plist_version "$ROOT/$plist")"
    [ "$PLIST_VERSION" = "$VERSION" ] || fail_version "$plist" "$PLIST_VERSION"
done

echo "📦 Packaging AudioHandoff $VERSION"

echo "🏗️  Building macOS companion..."
if [ "${SKIP_MAC_BUILD:-0}" = "1" ]; then
    "$ROOT/macos/build_app.sh" --package --skip-build
else
    "$ROOT/macos/build_app.sh" --package
fi
xattr -cr "$ROOT/macos/build/AudioHandoff.app" 2>/dev/null || true
rm -f "$DIST/AudioHandoff-$VERSION-macOS.zip"
ditto -c -k --keepParent --norsrc --noextattr "$ROOT/macos/build/AudioHandoff.app" "$DIST/AudioHandoff-$VERSION-macOS.zip"

echo "🏗️  Building iOS tweak (rootless)..."
(cd "$ROOT/ios" && make clean >/dev/null && make package THEOS_PACKAGE_SCHEME=rootless)
ROOTLESS_DEB="$(ls -t "$ROOT/ios/packages/com.saihgupr.audiohandoff_${VERSION}_iphoneos-arm64.deb" 2>/dev/null | head -n 1 || true)"
if [ -z "$ROOTLESS_DEB" ]; then
    echo "❌ Rootless .deb not found in ios/packages"
    exit 1
fi
cp "$ROOTLESS_DEB" "$DIST/"

echo "🏗️  Building iOS tweak (rootful)..."
(cd "$ROOT/ios" && make clean >/dev/null && make package THEOS_PACKAGE_SCHEME=)
ROOTFUL_DEB="$(ls -t "$ROOT/ios/packages/com.saihgupr.audiohandoff_${VERSION}_iphoneos-arm.deb" 2>/dev/null | head -n 1 || true)"
if [ -z "$ROOTFUL_DEB" ]; then
    echo "❌ Rootful .deb not found in ios/packages"
    exit 1
fi
cp "$ROOTFUL_DEB" "$DIST/"

echo "🏗️  Building Android APK..."
(cd "$ROOT/android" && ./gradlew assembleRelease)
APK_SRC="$ROOT/android/app/build/outputs/apk/release/AudioHandoff.apk"
if [ ! -f "$APK_SRC" ]; then
    APK_SRC="$(ls -t "$ROOT/android/app/build/outputs/apk/release/"*.apk 2>/dev/null | head -n 1 || true)"
fi
if [ -z "$APK_SRC" ] || [ ! -f "$APK_SRC" ]; then
    echo "❌ Release APK not found in android/app/build/outputs/apk/release"
    exit 1
fi

SDK_DIR="$(sed -n 's/^sdk.dir=//p' "$ROOT/android/local.properties" 2>/dev/null || true)"
SDK_DIR="${SDK_DIR:-${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}}"
APKSIGNER="$(ls -d "$SDK_DIR"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1 || true)"
if [ -z "$APKSIGNER" ]; then
    echo "❌ apksigner not found under $SDK_DIR/build-tools"
    exit 1
fi
ZIPALIGN="$(dirname "$APKSIGNER")/zipalign"

# Same debug key deploy.sh installs with, so the release APK updates over it.
KEYSTORE="${ANDROID_DEBUG_KEYSTORE:-$HOME/.android/debug.keystore}"
if [ ! -f "$KEYSTORE" ]; then
    echo "❌ Android debug keystore not found at $KEYSTORE"
    exit 1
fi

OUT_APK="$DIST/AudioHandoff-$VERSION.apk"
rm -f "$OUT_APK"
"$ZIPALIGN" -f -p 4 "$APK_SRC" "$OUT_APK"
"$APKSIGNER" sign --ks "$KEYSTORE" --ks-key-alias androiddebugkey \
    --ks-pass pass:android --key-pass pass:android --v4-signing-enabled false "$OUT_APK"
"$APKSIGNER" verify "$OUT_APK"

echo "🧾 Writing dist/SHA256SUMS..."
(
    cd "$DIST"
    shasum -a 256 \
        "AudioHandoff-$VERSION-macOS.zip" \
        "com.saihgupr.audiohandoff_${VERSION}_iphoneos-arm64.deb" \
        "com.saihgupr.audiohandoff_${VERSION}_iphoneos-arm.deb" \
        "AudioHandoff-$VERSION.apk" > SHA256SUMS
)

echo "✅ Release artifacts in dist/:"
ls -lh "$DIST"
