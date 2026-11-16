#!/usr/bin/env bash
#
# Live-tail all AudioHandoff logs with one timestamped stream.
# Run this, then reproduce the handoff. Capture the output if it fails.
#
#   ./scripts/ah_watch.sh
#   ./scripts/ah_watch.sh --no-ipad
#
# Ctrl-C stops every local and remote tail.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Device credentials stay out of git: export them, or put them in scripts/.ah_env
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

WATCH_IPAD=1
for arg in "$@"; do
    case "$arg" in
        --no-ipad) WATCH_IPAD=0 ;;
        -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

SSH_OPTS=(-o ConnectTimeout=5 -o StrictHostKeyChecking=no -o LogLevel=ERROR)
if command -v sshpass >/dev/null 2>&1 && [ -n "$IPHONE_PASS" ]; then
    IPHONE_SSH=(sshpass -p "$IPHONE_PASS" ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(sshpass -p "$IPAD_PASS" ssh "${SSH_OPTS[@]}")
else
    IPHONE_SSH=(ssh "${SSH_OPTS[@]}")
    IPAD_SSH=(ssh "${SSH_OPTS[@]}")
fi

PIDS=()
cleanup() {
    trap - EXIT INT TERM
    # Kill direct children, not just the last command of each pipeline.
    # A remote `tail -F` ignores TERM, so never block on an unbounded wait.
    local kids
    kids="$(ps -eo pid=,ppid= | awk -v p="$$" '$2 == p { print $1 }')"
    for pid in $kids; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    sleep 1
    kids="$(ps -eo pid=,ppid= | awk -v p="$$" '$2 == p { print $1 }')"
    for pid in $kids; do
        kill -KILL "$pid" 2>/dev/null || true
    done
    echo ""
    echo "[watch] stopped"
}
trap cleanup EXIT INT TERM

prefix() { awk -v p="$1" '{ print p " " $0; fflush(); }'; }

echo "[watch] Mac=$MAC_LOG  iPhone=$IPHONE_HOST  iPad=$IPAD_HOST  TV=$ATV_HOST"
echo "[watch] Reproduce the handoff now. Ctrl-C to stop."
echo ""

tail -n 0 -F "$MAC_LOG" 2>/dev/null | prefix "[mac   ]" &
PIDS+=($!)

"${IPHONE_SSH[@]}" "$IPHONE_USER@$IPHONE_HOST" "tail -n 0 -F '$IOS_LOG' 2>/dev/null" | prefix "[iphone]" &
PIDS+=($!)

if [ "$WATCH_IPAD" = 1 ]; then
    "${IPAD_SSH[@]}" "$IPAD_USER@$IPAD_HOST" "tail -n 0 -F '$IOS_LOG' 2>/dev/null" | prefix "[ipad  ]" &
    PIDS+=($!)
fi

adb connect "$ATV_HOST" >/dev/null 2>&1 || true
# -T 1 avoids replaying the whole logcat buffer into a fresh capture.
adb -s "$ATV_HOST" logcat -T 1 -v time -s AHCoordinator:V AHService:V AHMediaSession:V AHMesh:V 2>/dev/null | prefix "[tv    ]" &
PIDS+=($!)

wait
