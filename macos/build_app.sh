#!/bin/bash
# Usage: build_app.sh [--package] [--skip-build]
#   --package builds AudioHandoff.app without installing or launching it.
#   --skip-build reuses the last Release binary (machines without Xcode).
set -e

PACKAGE_ONLY=0
SKIP_BUILD=0
for arg in "$@"; do
    case "$arg" in
        --package) PACKAGE_ONLY=1 ;;
        --skip-build) SKIP_BUILD=1 ;;
        *) echo "Unknown option: $arg"; exit 2 ;;
    esac
done

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

if [ "$SKIP_BUILD" = "0" ]; then
    echo "🔨 Building AudioHandoffMac release binary..."
    swift build -c release
fi

BIN="$DIR/.build/release/AudioHandoffMac"
if [ ! -f "$BIN" ]; then
    BIN="$DIR/.build/arm64-apple-macosx/release/AudioHandoffMac"
fi
if [ ! -f "$BIN" ]; then
    echo "❌ No Release binary at $BIN"
    exit 1
fi

APP_DIR="$DIR/build/AudioHandoff.app"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

echo "📦 Assembling AudioHandoff.app bundle..."
cp "$BIN" "$APP_DIR/Contents/MacOS/AudioHandoffMac"
chmod +x "$APP_DIR/Contents/MacOS/AudioHandoffMac"
if [ -f "$DIR/Resources/AppIcon.icns" ]; then
    cp "$DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
if [ -f "$DIR/Resources/MenuBarIcon.png" ]; then
    cp "$DIR/Resources/MenuBarIcon"*.png "$APP_DIR/Contents/Resources/" 2>/dev/null || true
fi
if [ -f "$DIR/Resources/getMediaInfo.scpt" ]; then
    cp "$DIR/Resources/getMediaInfo.scpt" "$APP_DIR/Contents/Resources/getMediaInfo.scpt"
fi
if [ -f "$DIR/Resources/mediaInfoStream.scpt" ]; then
    cp "$DIR/Resources/mediaInfoStream.scpt" "$APP_DIR/Contents/Resources/mediaInfoStream.scpt"
fi

cat << 'EOF' > "$APP_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>AudioHandoffMac</string>
    <key>CFBundleIdentifier</key>
    <string>com.saihgupr.AudioHandoffMac</string>
    <key>CFBundleName</key>
    <string>AudioHandoff</string>
    <key>CFBundleDisplayName</key>
    <string>AudioHandoff</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>AudioHandoff needs Bluetooth access to detect and switch audio output between your headphones and devices.</string>
    <key>NSBluetoothPeripheralUsageDescription</key>
    <string>AudioHandoff needs Bluetooth access to detect and switch audio output between your headphones and devices.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>AudioHandoff uses local network UDP multicast to synchronize audio handoff states across your Apple and Android devices.</string>
</dict>
</plist>
EOF

# Ad-hoc sign
codesign --force --deep -s - "$APP_DIR" 2>/dev/null || true

if [ "$PACKAGE_ONLY" = "1" ]; then
    echo "✅ Built $APP_DIR (not installed)"
    exit 0
fi

echo "🚀 Installing AudioHandoff.app to /Applications/AudioHandoff.app..."
pkill -9 -f "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac" 2>/dev/null || true
for _ in $(seq 1 20); do
    pgrep -f "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac" >/dev/null || break
    sleep 0.25
done
rm -rf "/Applications/AudioHandoff.app"
cp -R "$APP_DIR" "/Applications/AudioHandoff.app"

echo "✅ Installed to /Applications/AudioHandoff.app!"

# Launch and verify it actually stayed up. `open` can return while the old
# instance is still being replaced, leaving nothing running; retry a few
# times and fail loudly instead of silently claiming success.
up=""
for attempt in 1 2 3; do
    open "/Applications/AudioHandoff.app"
    sleep 2
    if pgrep -f "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac" >/dev/null; then
        up=1
        break
    fi
    echo "⚠️ AudioHandoffMac not running, retrying launch ($attempt/3)..."
done
if [ -z "$up" ]; then
    echo "❌ AudioHandoffMac did not stay running after install"
    exit 1
fi
echo "✅ AudioHandoffMac is up (pid $(pgrep -f "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac" | head -n 1))"
