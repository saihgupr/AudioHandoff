#!/bin/bash
set -e

TARGET_DEVICE="${1:-iphone}"

if [ "$TARGET_DEVICE" = "mac" ] || [ "$TARGET_DEVICE" = "macos" ]; then
    echo "🏗️ Building and deploying AudioHandoff macOS companion..."
    ./macos/build_app.sh
    exit 0
fi

if [ "$TARGET_DEVICE" = "android" ] || [ "$TARGET_DEVICE" = "atv" ]; then
    ATV_HOST="${ATV_HOST:-192.168.1.105:5555}"
    echo "🏗️ Building AudioHandoff Google TV APK..."
    (cd android && ./gradlew assembleDebug)

    APK_FILE="android/app/build/outputs/apk/debug/AudioHandoff.apk"
    if [ ! -f "$APK_FILE" ]; then
        APK_FILE=$(ls -t android/app/build/outputs/apk/debug/*.apk 2>/dev/null | head -n 1)
    fi

    echo "📺 Connecting to Google TV at $ATV_HOST..."
    adb connect "$ATV_HOST" || true

    echo "📦 Installing $APK_FILE on $ATV_HOST..."
    adb -s "$ATV_HOST" install -r "$APK_FILE"

    echo "🔑 Granting Bluetooth and Media Listener permissions..."
    adb -s "$ATV_HOST" shell pm grant com.saihgupr.audiohandoff android.permission.BLUETOOTH_CONNECT 2>/dev/null || true
    adb -s "$ATV_HOST" shell pm grant com.saihgupr.audiohandoff android.permission.BLUETOOTH_SCAN 2>/dev/null || true
    adb -s "$ATV_HOST" shell pm grant com.saihgupr.audiohandoff android.permission.POST_NOTIFICATIONS 2>/dev/null || true
    adb -s "$ATV_HOST" shell cmd notification allow_listener com.saihgupr.audiohandoff/.MediaSessionListenerService 2>/dev/null || true
    adb -s "$ATV_HOST" shell appops set com.saihgupr.audiohandoff SYSTEM_ALERT_WINDOW allow 2>/dev/null || true
    adb -s "$ATV_HOST" shell appops set com.saihgupr.audiohandoff GET_USAGE_STATS allow 2>/dev/null || true

    echo "🚀 Launching AudioHandoff on Google TV..."
    adb -s "$ATV_HOST" shell am start -n com.saihgupr.audiohandoff/.MainActivity

    echo "✅ AudioHandoff Google TV companion successfully deployed to $ATV_HOST!"
    exit 0
fi

if [ "$TARGET_DEVICE" = "ipad" ]; then
    HOST="${RC_HOST:-192.168.1.3}"
    USER="${RC_USER:-root}"
    PASSWORD="${RC_PASSWORD:-alpine}"
    SCHEME="${THEOS_PACKAGE_SCHEME:-}"
else
    HOST="${RC_HOST:-192.168.1.2}"
    USER="${RC_USER:-mobile}"
    PASSWORD="${RC_PASSWORD:-eat1Apple}"
    SCHEME="${THEOS_PACKAGE_SCHEME:-rootless}"
fi

SSH_OPTS="-o ConnectTimeout=5 -o StrictHostKeyChecking=no"
SSHPASS="sshpass -p $PASSWORD"
SSH="$SSHPASS ssh $SSH_OPTS"
SCP="$SSHPASS scp $SSH_OPTS"

echo "🏗️ Building AudioHandoff iOS Tweak for $TARGET_DEVICE (scheme: ${SCHEME:-rootful})..."
(cd ios && make package THEOS_PACKAGE_SCHEME="$SCHEME")

if [ -n "$SCHEME" ]; then
    DEB_FILE=$(ls -t ios/packages/*$SCHEME*.deb 2>/dev/null | head -n 1)
else
    DEB_FILE=$(ls -t ios/packages/*iphoneos-arm.deb 2>/dev/null | head -n 1)
fi

[ -z "$DEB_FILE" ] && DEB_FILE=$(ls -t ios/packages/*.deb | head -n 1)

echo "📦 Uploading $DEB_FILE to $HOST..."
$SCP "$DEB_FILE" "$USER@$HOST:/tmp/audiohandoff.deb"

echo "📱 Installing AudioHandoff tweak on $HOST..."
if [ "$USER" = "root" ]; then
    $SSH "$USER@$HOST" "dpkg -i /tmp/audiohandoff.deb"
else
    $SSH "$USER@$HOST" "echo '$PASSWORD' | sudo -S dpkg -i /tmp/audiohandoff.deb"
fi

# iOS 14 rootful fix: Substrate may fail to parse binary plists — push XML version directly
if [ "$TARGET_DEVICE" = "ipad" ]; then
    echo "🔧 Pushing XML filter plist (iOS 14 Substrate fix)..."
    $SCP ios/layout/Library/MobileSubstrate/DynamicLibraries/AudioHandoff.plist \
        "$USER@$HOST:/Library/MobileSubstrate/DynamicLibraries/AudioHandoff.plist"
    $SSH "$USER@$HOST" "chmod 644 /Library/MobileSubstrate/DynamicLibraries/AudioHandoff.plist && chown root:wheel /Library/MobileSubstrate/DynamicLibraries/AudioHandoff.plist"
    echo "✅ XML plist installed"
fi

if [ "$TARGET_DEVICE" = "ipad" ]; then
    echo "🔄 Fast-respringing iPad (restarting backboardd + SpringBoard together)..."
    $SSH "$USER@$HOST" "killall -9 backboardd"
else
    echo "🔄 Soft-reloading SpringBoard (Respring)..."
    $SSH "$USER@$HOST" "sbreload 2>/dev/null || killall -9 SpringBoard"
fi

echo "✅ AudioHandoff tweak successfully installed and active on $TARGET_DEVICE ($HOST)!"
