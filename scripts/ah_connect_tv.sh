#!/bin/bash
#
# Ask the Android TV / Google TV app to take the headphones from any other
# device, even one that is currently playing.
#
#   ./scripts/ah_connect_tv.sh
#   ATV_HOST="192.168.1.50:5555" ./scripts/ah_connect_tv.sh
#
set -euo pipefail

ATV_HOST="${1:-${ATV_HOST:-192.168.1.105:5555}}"

if ! adb devices | awk 'NR > 1 {print $1}' | grep -qx "$ATV_HOST"; then
    echo "Connecting to $ATV_HOST..."
    adb connect "$ATV_HOST" >/dev/null
    sleep 2
fi

adb -s "$ATV_HOST" shell am broadcast \
    -a com.saihgupr.audiohandoff.CONNECT_HERE \
    -n com.saihgupr.audiohandoff/.ConnectHereReceiver
