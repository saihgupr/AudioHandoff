#!/usr/bin/env bash
#
# One-shot AudioHandoff reproduction that classifies the failure for you.
#
#   ./scripts/ah_repro.sh --initiator iphone --holder mac
#   ./scripts/ah_repro.sh --initiator iphone --holder mac --seconds 30
#   ./scripts/ah_repro.sh --initiator iphone --holder mac --skip-doctor
#
# What it does:
#   1. runs ah_doctor.sh --no-probe and reports any FAIL (does not block)
#   2. starts a tagged capture of every device log
#   3. asks you to pause the holder, then start playback on the initiator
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

usage() {
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --initiator) INITIATOR="${2:-}"; shift 2 || true ;;
        --holder) HOLDER="${2:-}"; shift 2 || true ;;
        --seconds) DURATION="${2:-}"; shift 2 || true ;;
        --skip-doctor) SKIP_DOCTOR=1; shift ;;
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
        echo "      Health check passed."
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
sleep 1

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
