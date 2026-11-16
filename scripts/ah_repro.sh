#!/usr/bin/env bash
#
# One-shot AudioHandoff reproduction that classifies the failure for you.
#
#   ./scripts/ah_repro.sh --initiator iphone --holder mac
#   ./scripts/ah_repro.sh --initiator iphone --holder mac --seconds 30
#   ./scripts/ah_repro.sh --initiator iphone --holder mac --drive
#
# What it does:
#   1. runs ah_doctor.sh --no-probe and reports any FAIL (does not block)
#   2. starts a tagged capture of every device log
#   3. pauses the holder, then starts playback on the initiator (--drive does
#      this for you; without it the script waits for you to press play)
#   4. stops the capture and runs ah_trace.py on it
#
# Everything is saved under /tmp/ah_repro_<timestamp>/ so a failed attempt is
# one self-contained dossier, not a pile of terminals.
#
# Ctrl-C stops the capture early and still produces the dossier.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -f "$ROOT/scripts/.ah_env" ]; then
    # shellcheck disable=SC1091
    . "$ROOT/scripts/.ah_env"
fi

ATV_HOST="${ATV_HOST:-192.168.1.105:5555}"
IPHONE_HOST="${IPHONE_HOST:-192.168.1.2}"
IPHONE_USER="${IPHONE_USER:-mobile}"
IPHONE_PASS="${IPHONE_PASS:-}"
IPAD_HOST="${IPAD_HOST:-192.168.1.3}"
IPAD_USER="${IPAD_USER:-mobile}"
IPAD_PASS="${IPAD_PASS:-}"
MAC_LOG="${MAC_LOG:-/tmp/audiohandoff_mac.log}"
IOS_LOG="${IOS_LOG:-/tmp/audiohandoff_ios.log}"

INITIATOR="iphone"
HOLDER="mac"
DURATION=20
SKIP_DOCTOR=0
DRIVE=0

usage() {
    sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --initiator) INITIATOR="${2:-}"; shift 2 || true ;;
        --holder) HOLDER="${2:-}"; shift 2 || true ;;
        --seconds) DURATION="${2:-}"; shift 2 || true ;;
        --skip-doctor) SKIP_DOCTOR=1; shift ;;
        --drive) DRIVE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "$DURATION" in
    ''|*[!0-9]*) echo "--seconds must be a positive integer" >&2; exit 2 ;;
esac
if [ "$DURATION" -lt 3 ]; then
    echo "--seconds must be at least 3" >&2
    exit 2
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
OUT_DIR="${OUT_DIR:-/tmp/ah_repro_$STAMP}"
mkdir -p "$OUT_DIR"
WATCH_LOG="$OUT_DIR/watch.log"
DOCTOR_LOG="$OUT_DIR/doctor.txt"
TRACE_LOG="$OUT_DIR/classification.txt"

SSH_OPTS=(-o ConnectTimeout=5 -o StrictHostKeyChecking=no -o LogLevel=ERROR)
if command -v sshpass >/dev/null 2>&1 && [ -n "$IPHONE_PASS" ]; then
    IPHONE_SSH=(sshpass -p "$IPHONE_PASS" ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(sshpass -p "$IPAD_PASS" ssh "${SSH_OPTS[@]}")
else
    IPHONE_SSH=(ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(ssh "${SSH_OPTS[@]}")
fi

# --- playback driver (used by --drive) --------------------------------------
# RemoteCompanion's rc-client lives on the phones; the Mac has no equivalent,
# so a Mac is driven through the Music app only.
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

device_pause() {
    case "$1" in
        iphone|ipad)
            rc_client "$1" pause >/dev/null 2>&1 || true
            ;;
        android)
            adb -s "$ATV_HOST" shell cmd media_session dispatch pause >/dev/null 2>&1 || true
            ;;
        mac)
            if pgrep -x Music >/dev/null 2>&1; then
                osascript -e 'tell application "Music" to pause' >/dev/null 2>&1 || true
            else
                echo "      (Music is not running on the Mac, nothing to pause)"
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
            open -a Music >/dev/null 2>&1 || true
            sleep 1
            osascript -e 'tell application "Music" to play' >/dev/null 2>&1 || true
            ;;
    esac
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

wait_for_playback() {
    # A fresh iOS playback start can take ~15s to register. Prints elapsed seconds.
    local kind="$1" limit="$2" started elapsed
    started="$(date +%s)"
    while :; do
        if device_playing "$kind"; then
            elapsed=$(( $(date +%s) - started ))
            echo "$elapsed"
            return 0
        fi
        if [ $(( $(date +%s) - started )) -ge "$limit" ]; then
            return 1
        fi
        sleep 1
    done
}

wait_for_stream() {
    # ah_watch.sh prints a "[watch] <device> stream live" marker once that
    # tail is actually connected. Starting playback before it arrives loses
    # the first seconds of the attempt.
    local marker="$1" limit="$2" started
    started="$(date +%s)"
    while [ $(( $(date +%s) - started )) -lt "$limit" ]; do
        if grep -qF "$marker" "$WATCH_LOG" 2>/dev/null; then
            return 0
        fi
        sleep 1
    done
    return 1
}

WATCH_PID=""
stop_capture() {
    trap - EXIT INT TERM
    if [ -n "$WATCH_PID" ]; then
        kill -TERM "$WATCH_PID" 2>/dev/null || true
        for _ in 1 2 3 4 5; do
            kill -0 "$WATCH_PID" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$WATCH_PID" 2>/dev/null || true
        wait "$WATCH_PID" 2>/dev/null || true
    fi
}
trap stop_capture EXIT INT TERM

echo "AudioHandoff reproduction  $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "Scenario: $INITIATOR initiates -> $HOLDER holds"
echo "Artifacts: $OUT_DIR"

# --- Step 1: health gate -----------------------------------------------------
if [ "$SKIP_DOCTOR" -eq 0 ]; then
    echo ""
    echo "[1/3] Checking health..."
    if ! "$ROOT/scripts/ah_doctor.sh" --no-probe > "$DOCTOR_LOG" 2>&1; then
        echo "      Health check reported problems (continuing anyway):"
        grep -E '\[FAIL\]' "$DOCTOR_LOG" | sed 's/^/        /' || true
        echo "      Full report: $DOCTOR_LOG"
    else
        OWNER_LINE="$(grep -E 'Nobody reports|Split ownership|Headphone owner:' "$DOCTOR_LOG" | head -1 || true)"
        echo "      Health check passed."
        if [ -n "$OWNER_LINE" ]; then
            echo "      $(printf '%s' "$OWNER_LINE" | sed 's/^[[:space:]]*//')"
        fi
        if printf '%s' "$OWNER_LINE" | grep -q 'Nobody reports'; then
            echo "      NOTE: no device holds the headphones, so this attempt cannot complete."
        fi
    fi
else
    echo ""
    echo "[1/3] Health check skipped."
fi

# --- Step 2: tagged capture --------------------------------------------------
echo ""
echo "[2/3] Starting capture."
"$ROOT/scripts/ah_watch.sh" > "$WATCH_LOG" 2>&1 &
WATCH_PID=$!

HOLDER_KIND="$(device_kind "$HOLDER")"
INITIATOR_KIND="$(device_kind "$INITIATOR")"

STREAMS=""
case "$INITIATOR_KIND" in iphone|ipad) STREAMS="$STREAMS $INITIATOR_KIND" ;; esac
case "$HOLDER_KIND" in iphone|ipad) STREAMS="$STREAMS $HOLDER_KIND" ;; esac
for stream in $STREAMS; do
    if wait_for_stream "[watch] $stream stream live" 20; then
        echo "      $stream capture is live."
    else
        echo "      WARNING: $stream capture did not confirm it is live; early lines may be missing."
    fi
done

if [ "$DRIVE" = 1 ]; then
    if [ "$HOLDER_KIND" = "unknown" ] || [ "$INITIATOR_KIND" = "unknown" ]; then
        echo "      --drive does not know '$HOLDER' or '$INITIATOR'; falling back to manual start."
        DRIVE=0
    elif [ "$HOLDER_KIND" = "mac" ] && ! command -v osascript >/dev/null 2>&1; then
        echo "      --drive cannot control the Mac here; falling back to manual start."
        DRIVE=0
    fi
fi

if [ "$DRIVE" = 1 ]; then
    echo "      Pausing $HOLDER..."
    device_pause "$HOLDER_KIND"
    sleep 1
    echo "      Pausing $INITIATOR so its playback is a fresh start..."
    device_pause "$INITIATOR_KIND"
    sleep 2
    MAC_BASELINE=0
    if [ "$INITIATOR_KIND" = "mac" ]; then
        MAC_BASELINE="$(wc -l < "$MAC_LOG" 2>/dev/null | tr -d ' ')"
        [ -n "$MAC_BASELINE" ] || MAC_BASELINE=0
    fi
    echo "      Starting playback on $INITIATOR..."
    device_play "$INITIATOR_KIND"
    if ELAPSED="$(wait_for_playback "$INITIATOR_KIND" 45)"; then
        echo "      Playback started after ${ELAPSED}s."
    else
        echo "      Playback did not start within 45s; classifying what was captured."
    fi
    echo "      Capturing ${DURATION}s more."
    sleep "$DURATION"
else
    echo "      Pause playback on $HOLDER now."
    echo "      Capturing for ${DURATION}s. Start playback on $INITIATOR as soon as"
    echo "      the 'GO' line appears."
    echo ""
    for ((remaining = 3; remaining > 0; remaining--)); do
        printf '      GO in %s...\r' "$remaining"
        sleep 1
    done
    printf '      GO. Start playback on %s now.        \n' "$INITIATOR"

    sleep "$DURATION"
fi

# --- Step 3: classify --------------------------------------------------------
echo ""
echo "[3/3] Classifying attempt..."
stop_capture

# Keep raw tails as well as the merged stream, so the dossier is self-contained.
if [ -f "$MAC_LOG" ]; then
    tail -n 300 "$MAC_LOG" > "$OUT_DIR/mac.log"
fi
if [ -n "$IPHONE_PASS" ] && command -v sshpass >/dev/null 2>&1; then
    "${IPHONE_SSH[@]}" "$IPHONE_USER@$IPHONE_HOST" "tail -n 300 '$IOS_LOG'" > "$OUT_DIR/iphone.log" 2>/dev/null || true
fi
adb connect "$ATV_HOST" >/dev/null 2>&1 || true
adb -s "$ATV_HOST" logcat -d -v time -s AHCoordinator:V AHService:V AHMediaSession:V AHMesh:V 2>/dev/null \
    | tr -d '\r' > "$OUT_DIR/tv.log" || true

python3 "$ROOT/scripts/ah_trace.py" --dir "$OUT_DIR" \
    --initiator "$INITIATOR" --holder "$HOLDER" | tee "$TRACE_LOG"
RESULT="${PIPESTATUS[0]}"

echo ""
echo "Dossier: $OUT_DIR"
exit "$RESULT"
