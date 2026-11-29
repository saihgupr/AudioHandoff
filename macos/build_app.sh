#!/bin/bash
set -e

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

echo "🔨 Building AudioHandoffMac release binary..."
swift build -c release

APP_DIR="$DIR/build/AudioHandoff.app"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

echo "📦 Assembling AudioHandoff.app bundle..."
cp "$DIR/.build/release/AudioHandoffMac" "$APP_DIR/Contents/MacOS/AudioHandoffMac"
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
    <string>1</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>LSUIElement</key>
    <true/>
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

echo "🚀 Installing AudioHandoff.app to /Applications/AudioHandoff.app..."
pkill -9 -f AudioHandoffMac 2>/dev/null || true
sleep 0.5
rm -rf "/Applications/AudioHandoff.app"
cp -R "$APP_DIR" "/Applications/AudioHandoff.app"

echo "✅ Installed to /Applications/AudioHandoff.app!"
open "/Applications/AudioHandoff.app"
