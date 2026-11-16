#!/usr/bin/env bash
#
# Playback control for every AudioHandoff device, so a test never depends on
# someone pressing play at the right second.
#
#   ./scripts/ah_play.sh status mac
#   ./scripts/ah_play.sh pause mac
#   ./scripts/ah_play.sh play iphone
#
# Devices: mac, iphone, ipad, tv (or android).
#
# The Mac is driven by the Keyboard Maestro "Play Pause Mac Mini" macro, which
# toggles the system-wide now-playing app rather than only Music. Because it is
# a toggle, the current state is read from the companion's own log first.
#
# Sourced by ah_repro.sh so --drive and this CLI share one implementation.

set -uo pipefail

AH_PLAY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -f "$AH_PLAY_ROOT/scripts/.ah_env" ]; then
    # shellcheck disable=SC1091
    . "$AH_PLAY_ROOT/scripts/.ah_env"
fi

ATV_HOST="${ATV_HOST:-192.168.1.105:5555}"
IPHONE_HOST="${IPHONE_HOST:-192.168.1.2}"
IPHONE_USER="${IPHONE_USER:-mobile}"
IPHONE_PASS="${IPHONE_PASS:-}"
IPAD_HOST="${IPAD_HOST:-192.168.1.3}"
IPAD_USER="${IPAD_USER:-mobile}"
IPAD_PASS="${IPAD_PASS:-}"
MAC_LOG="${MAC_LOG:-/tmp/audiohandoff_mac.log}"
MAC_PLAY_PAUSE_BIN="${MAC_PLAY_PAUSE_BIN:-/usr/local/bin/keyboardmaestro}"
MAC_PLAY_PAUSE_UUID="${MAC_PLAY_PAUSE_UUID:-1ABD1207-C79C-408E-998B-D27517546F8D}"
MAC_BASELINE="${MAC_BASELINE:-0}"

SSH_OPTS=(-o ConnectTimeout=5 -o StrictHostKeyChecking=no -o LogLevel=ERROR)
if command -v sshpass >/dev/null 2>&1 && [ -n "$IPHONE_PASS" ]; then
    IPHONE_SSH=(sshpass -p "$IPHONE_PASS" ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(sshpass -p "$IPAD_PASS" ssh "${SSH_OPTS[@]}")
else
    IPHONE_SSH=(ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(ssh "${SSH_OPTS[@]}")
fi

device_kind() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        iphone|ios) echo iphone ;;
        ipad) echo ipad ;;
        mac|macos|macmini|mac-mini|macmini*) echo mac ;;
        android|atv|tv|googletv|google-tv) echo android ;;
        *) echo unknown ;;
    esac
}

rc_client() {
    # $1 = iphone|ipad, $2 = single-word rc-client command
    local dev="$1" cmd="$2" host user
    local -a ssh_cmd
    if [ "$dev" = "ipad" ]; then
        ssh_cmd=("${IPAD_SSH[@]}"); host="$IPAD_HOST"; user="$IPAD_USER"
    else
        ssh_cmd=("${IPHONE_SSH[@]}"); host="$IPHONE_HOST"; user="$IPHONE_USER"
    fi
    "${ssh_cmd[@]}" "$user@$host" \
        "PATH=/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin:\$PATH; rc-client $cmd" 2>/dev/null | tr -d '\r' | tail -1
}

mac_media_state() {
    # The companion logs "[Route] bt=[...] output=... media=playing holder=..."
    # on every playback or route change, so the last one is the current state.
    local line
    line="$(grep -oE '\[Route\].*media=(playing|paused)' "$MAC_LOG" 2>/dev/null | tail -1 || true)"
    case "$line" in
        *media=playing*) echo playing ;;
        *media=paused*)  echo paused ;;
        *)               echo unknown ;;
    esac
}

mac_toggle() {
    [ -x "$MAC_PLAY_PAUSE_BIN" ] || return 1
    "$MAC_PLAY_PAUSE_BIN" "$MAC_PLAY_PAUSE_UUID" >/dev/null 2>&1
}

device_playing() {
    case "$1" in
        iphone|ipad)
            [ "$(rc_client "$1" is-playing)" = "YES" ]
            ;;
        android)
            # Android prints the state name, e.g. state=PlaybackState {state=PLAYING(3)
            adb -s "$ATV_HOST" shell dumpsys media_session 2>/dev/null | grep -q 'state=PlaybackState {state=PLAYING'
            ;;
        mac)
            # Only lines written after the play command count.
            tail -n "+$((MAC_BASELINE + 1))" "$MAC_LOG" 2>/dev/null | grep -q 'Playback Started'
            ;;
        *)
            return 1
            ;;
    esac
}

device_pause() {
    case "$1" in
        iphone|ipad)
            rc_client "$1" pause >/dev/null 2>&1 || true
            ;;
        android)
            adb -s "$ATV_HOST" shell cmd media_session dispatch pause >/dev/null 2>&1 || true
            ;;
        mac)
            local state attempt
            state="$(mac_media_state)"
            if [ "$state" = "unknown" ]; then
                echo "      (Mac playback state unknown; not toggling)"
                return 0
            fi
            if [ "$state" = "playing" ]; then
                mac_toggle || { echo "      (play/pause macro not found)"; return 0; }
                for attempt in 1 2 3 4 5; do
                    [ "$(mac_media_state)" = "paused" ] && return 0
                    sleep 1
                done
                echo "      (Mac still reports playing after the toggle)"
            fi
            ;;
    esac
}

device_play() {
    case "$1" in
        iphone|ipad)
            rc_client "$1" play >/dev/null 2>&1 || true
            ;;
        android)
            adb -s "$ATV_HOST" shell cmd media_session dispatch play >/dev/null 2>&1 || true
            ;;
        mac)
            if [ "$(mac_media_state)" != "playing" ]; then
                mac_toggle || { echo "      (play/pause macro not found)"; return 1; }
            fi
            ;;
    esac
}

device_status() {
    case "$1" in
        iphone|ipad)
            if device_playing "$1"; then echo playing; else echo paused; fi
            ;;
        android)
            if device_playing android; then echo playing; else echo paused; fi
            ;;
        mac)
            mac_media_state
            ;;
        *)
            echo unknown
            ;;
    esac
}

ah_play_usage() {
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    if [ "$#" -ne 2 ]; then
        ah_play_usage >&2
        exit 2
    fi
    ACTION="$1"
    KIND="$(device_kind "$2")"
    if [ "$KIND" = "unknown" ]; then
        echo "Unknown device: $2" >&2
        ah_play_usage >&2
        exit 2
    fi
    case "$ACTION" in
        play)   device_play "$KIND" ;;
        pause)  device_pause "$KIND" ;;
        status) echo "$KIND: $(device_status "$KIND")" ;;
        *)      echo "Unknown action: $ACTION" >&2; ah_play_usage >&2; exit 2 ;;
    esac
fi
