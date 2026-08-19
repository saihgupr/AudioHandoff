#!/bin/bash
set -e

HOST="${RC_HOST:-192.168.1.2}"
USER="${RC_USER:-mobile}"
PASSWORD="${RC_PASSWORD:-eat1Apple}"
SSH_OPTS="-o ConnectTimeout=5 -o StrictHostKeyChecking=no"
SSHPASS="sshpass -p $PASSWORD"
SSH="$SSHPASS ssh $SSH_OPTS"
SCP="$SSHPASS scp $SSH_OPTS"

echo "🏗️ Building AudioHandoff iOS Tweak..."
(cd ios && make package THEOS_PACKAGE_SCHEME=rootless)

DEB_FILE=$(ls -t ios/packages/*.deb | head -n 1)

echo "📦 Uploading $DEB_FILE to $HOST..."
$SCP "$DEB_FILE" "$USER@$HOST:/tmp/audiohandoff.deb"

echo "📱 Installing AudioHandoff tweak..."
$SSH "$USER@$HOST" "echo '$PASSWORD' | sudo -S dpkg -i /tmp/audiohandoff.deb"

echo "🔄 Soft-reloading SpringBoard (Respring)..."
$SSH "$USER@$HOST" "sbreload 2>/dev/null || killall -9 SpringBoard"

echo "✅ AudioHandoff tweak successfully installed and active!"
