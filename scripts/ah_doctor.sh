#!/usr/bin/env bash
#
# AudioHandoff doctor: one-shot health check across Mac, iPhone, iPad and Google TV.
#
#   ./scripts/ah_doctor.sh              # full check + harmless mesh probe
#   ./scripts/ah_doctor.sh --no-probe   # skip the UDP probe
#
# Output is also saved to /tmp/ah_doctor_<timestamp>/report.txt so a failing
# run can be attached to a bug dossier without re-running the test.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Device credentials stay out of git: export them, or put them in scripts/.ah_env
if [ -f "$ROOT/scripts/.ah_env" ]; then
    # shellcheck disable=SC1091
    . "$ROOT/scripts/.ah_env"
fi

# --- Configuration (override with environment variables) -------------------
ATV_HOST="${ATV_HOST:-192.168.1.105:5555}"
ATV_IP="${ATV_HOST%%:*}"
IPHONE_HOST="${IPHONE_HOST:-192.168.1.2}"
IPHONE_USER="${IPHONE_USER:-mobile}"
IPHONE_PASS="${IPHONE_PASS:-}"
IPAD_HOST="${IPAD_HOST:-192.168.1.3}"
IPAD_USER="${IPAD_USER:-mobile}"
IPAD_PASS="${IPAD_PASS:-}"
MAC_LOG="${MAC_LOG:-/tmp/audiohandoff_mac.log}"
IOS_LOG="${IOS_LOG:-/tmp/audiohandoff_ios.log}"
HEADPHONE_NAME="${HEADPHONE_NAME:-WH-1000XM3}"
HEADPHONE_ADDR="${HEADPHONE_ADDR:-CC:98:8B:F4:97:BA}"

PROBE=1
for arg in "$@"; do
    case "$arg" in
        --no-probe) PROBE=0 ;;
        -h|--help)
            sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

STAMP="$(date +%Y%m%d_%H%M%S)"
OUT_DIR="${OUT_DIR:-/tmp/ah_doctor_$STAMP}"
mkdir -p "$OUT_DIR"
REPORT="$OUT_DIR/report.txt"
: > "$REPORT"

FAILURES=0
WARNINGS=0
CHECKS=0

# Last known link state for each device, filled in by its own section.
MAC_LINK="unknown"
MAC_LINK_EVIDENCE=""
IPHONE_LINK="unknown"
IPHONE_LINK_EVIDENCE=""
IPAD_LINK="unknown"
IPAD_LINK_EVIDENCE=""
TV_LINK="unknown"
TV_LINK_EVIDENCE=""

say()  { printf '%s\n' "$*" | tee -a "$REPORT"; }
ok()   { CHECKS=$((CHECKS + 1)); say "  [ OK ] $*"; }
warn() { CHECKS=$((CHECKS + 1)); WARNINGS=$((WARNINGS + 1)); say "  [WARN] $*"; }
bad()  { CHECKS=$((CHECKS + 1)); FAILURES=$((FAILURES + 1)); say "  [FAIL] $*"; }
info() { say "         $*"; }
section() { say ""; say "== $* =="; }

SSH_OPTS=(-o ConnectTimeout=5 -o StrictHostKeyChecking=no -o LogLevel=ERROR)
if command -v sshpass >/dev/null 2>&1 && [ -n "$IPHONE_PASS" ]; then
    SSH_BIN=(sshpass -p "$IPHONE_PASS" ssh "${SSH_OPTS[@]}")
    IPAD_SSH_BIN=(sshpass -p "$IPAD_PASS" ssh "${SSH_OPTS[@]}")
else
    SSH_BIN=(ssh "${SSH_OPTS[@]}")
    IPAD_SSH_BIN=(ssh "${SSH_OPTS[@]}")
fi

iphone() { "${SSH_BIN[@]}" "$IPHONE_USER@$IPHONE_HOST" "$@"; }
ipad()   { "${IPAD_SSH_BIN[@]}" "$IPAD_USER@$IPAD_HOST" "$@"; }

pref_value() {
    # Extract a top-level boolean/number from `defaults read` output.
    local key="$1" text="$2"
    printf '%s\n' "$text" | sed -n -E "s/^[[:space:]]*$key[[:space:]]*=[[:space:]]*([^;]+);.*/\1/p" | head -1
}

reachable() {
    # ICMP is blocked on some home networks even though SSH and ADB work.
    # Prefer a TCP connect to the service we actually use.
    local host="$1" port="${2:-22}"
    if [ "$host" = "127.0.0.1" ]; then return 0; fi
    if command -v nc >/dev/null 2>&1; then
        nc -z -G 2 "$host" "$port" >/dev/null 2>&1 && return 0
    fi
    ping -c 1 -W 1000 "$host" >/dev/null 2>&1
}

ios_link_state() {
    # iOS has no CLI for A2DP state, so use the tweak's own last logged
    # connect/disconnect line for the headphone. Prints "state|evidence".
    local text="$1" line
    line="$(printf '%s\n' "$text" \
        | grep -E "Managed device connected: *${HEADPHONE_NAME}|Device (dis)?connected: *${HEADPHONE_NAME}" \
        | tail -1 || true)"
    if [ -z "$line" ]; then
        printf 'unknown|no connect/disconnect line in the log'
        return
    fi
    case "$line" in
        *disconnected:*) printf 'not connected|%s' "$line" ;;
        *connected:*)    printf 'connected|%s' "$line" ;;
        *)               printf 'unknown|%s' "$line" ;;
    esac
}

say "AudioHandoff doctor  $(date '+%Y-%m-%d %H:%M:%S %Z')"
say "Report: $REPORT"

# ---------------------------------------------------------------------------
section "Host reachability"
# ---------------------------------------------------------------------------
for entry in "Mac:127.0.0.1:22" "iPhone:$IPHONE_HOST:22" "iPad:$IPAD_HOST:22" "Google TV:$ATV_IP:5555"; do
    name="${entry%%:*}"
    rest="${entry#*:}"
    host="${rest%%:*}"
    port="${rest##*:}"
    if reachable "$host" "$port"; then
        ok "$name reachable ($host:$port)"
    else
        bad "$name unreachable ($host:$port)"
    fi
done

# ---------------------------------------------------------------------------
section "macOS companion"
# ---------------------------------------------------------------------------
MAC_PID="$(pgrep -f 'AudioHandoffMac' | head -1 || true)"
if [ -n "$MAC_PID" ]; then
    ok "App running (pid $MAC_PID)"
else
    bad "App not running (/Applications/AudioHandoff.app)"
fi

if lsof -nP -iUDP:58240 2>/dev/null | grep -q AudioHand; then
    ok "Mesh socket bound on UDP 58240"
else
    bad "Mesh socket not bound on UDP 58240"
fi

if [ -f "$MAC_LOG" ]; then
    ok "Log present ($(wc -l < "$MAC_LOG" | tr -d ' ') lines, modified $(date -r "$MAC_LOG" '+%H:%M:%S'))"
    tail -n 400 "$MAC_LOG" > "$OUT_DIR/mac_tail.log"
    LAST_MESH="$(grep '\[Mesh\] Received' "$OUT_DIR/mac_tail.log" | tail -1 || true)"
    if [ -n "$LAST_MESH" ]; then
        info "Last mesh receive: $LAST_MESH"
    else
        warn "No mesh receive in the last 400 Mac log lines"
    fi
else
    warn "No $MAC_LOG yet (app logs only after events)"
fi

if command -v blueutil >/dev/null 2>&1; then
    MAC_ADDR_KEY="$(printf '%s' "$HEADPHONE_ADDR" | tr '[:upper:]' '[:lower:]' | tr ':' '-')"
    if blueutil --connected 2>/dev/null | grep -qiF "$MAC_ADDR_KEY"; then
        MAC_LINK="connected"
    else
        MAC_LINK="not connected"
    fi
    MAC_LINK_EVIDENCE="live Bluetooth link"
fi

# ---------------------------------------------------------------------------
section "iPhone"
# ---------------------------------------------------------------------------
IPHONE_OK=0
if iphone "echo ok" >/dev/null 2>&1; then
    IPHONE_OK=1
    ok "SSH reachable ($IPHONE_USER@$IPHONE_HOST)"
else
    bad "SSH unreachable ($IPHONE_USER@$IPHONE_HOST)"
fi

IPHONE_ENABLED=""
IPHONE_NOTIFY=""
if [ "$IPHONE_OK" = 1 ]; then
    DYLIB=""
    for p in /var/jb/Library/MobileSubstrate/DynamicLibraries/AudioHandoff.dylib \
             /Library/MobileSubstrate/DynamicLibraries/AudioHandoff.dylib; do
        if iphone "test -f '$p'" >/dev/null 2>&1; then DYLIB="$p"; break; fi
    done
    if [ -n "$DYLIB" ]; then ok "Tweak installed ($DYLIB)"; else bad "AudioHandoff.dylib not found (tweak not installed)"; fi

    SB_LINE="$(iphone "ps -A -o pid,comm | grep -i '[S]pringBoard'" 2>/dev/null | head -1 || true)"
    SB_PID="$(printf '%s' "$SB_LINE" | awk '{print $1}')"
    if [ -n "$SB_PID" ]; then ok "SpringBoard running (pid $SB_PID)"; else bad "SpringBoard not running"; fi

    PREFS="$(iphone "defaults read com.saihgupr.audiohandoff 2>/dev/null" || true)"
    IPHONE_ENABLED="$(pref_value enabled "$PREFS")"
    IPHONE_NOTIFY="$(pref_value showNotifications "$PREFS")"
    if [ "$IPHONE_ENABLED" = "1" ]; then
        ok "Master switch ON"
    elif [ "$IPHONE_ENABLED" = "0" ]; then
        bad "Master switch OFF (enabled=0) - iPhone ignores all mesh traffic"
        info "Fix: Settings > AudioHandoff > Automatic Switching, or:"
        info "  ssh $IPHONE_USER@$IPHONE_HOST \"defaults write com.saihgupr.audiohandoff enabled -bool YES && sbreload\""
    else
        warn "Could not read iPhone prefs (default is ON)"
    fi
    if [ "$IPHONE_NOTIFY" = "0" ]; then
        warn "Show Notifications OFF - handoffs still work but no HUD"
    elif [ "$IPHONE_NOTIFY" = "1" ]; then
        ok "Notifications ON"
    fi

    MANAGED="$(printf '%s\n' "$PREFS" | sed -n '/managedHeadphones =/,/);/p' | tr -d '\n' | sed 's/  */ /g')"
    if [ -n "$MANAGED" ]; then
        ok "Managed headphones:${MANAGED#managedHeadphones =}"
    else
        warn "No managed headphones in prefs"
    fi

    if iphone "test -f '$IOS_LOG'" >/dev/null 2>&1; then
        ok "Log present ($(iphone "wc -l < '$IOS_LOG'" | tr -d ' ') lines, modified $(iphone "date -r '$IOS_LOG' '+%H:%M:%S'" 2>/dev/null || echo '?'))"
        iphone "tail -n 250 '$IOS_LOG'" > "$OUT_DIR/iphone_tail.log" 2>/dev/null || true
        LAST_MESH="$(grep '\[Mesh\] Received' "$OUT_DIR/iphone_tail.log" | tail -1 || true)"
        if [ -n "$LAST_MESH" ]; then
            info "Last mesh receive: $LAST_MESH"
        else
            warn "No mesh receive in the last 250 iPhone log lines"
        fi
        LOADED="$(grep 'Preferences loaded:' "$OUT_DIR/iphone_tail.log" | tail -1 || true)"
        if [ -n "$LOADED" ]; then info "Runtime: $LOADED"; fi
        if [ "$IPHONE_ENABLED" = "1" ] && printf '%s' "$LOADED" | grep -q 'enabled=0'; then
            warn "Prefs on disk are ON but SpringBoard still has enabled=0 -> respring required"
        fi
        LAST_EVENT="$(grep -vE 'BT Notification|Preferences loaded|Device (dis)?connected|Managed device|^[[:space:]]*[)"]' "$OUT_DIR/iphone_tail.log" | tail -1 || true)"
        if [ -n "$LAST_EVENT" ]; then info "Last handoff event: $LAST_EVENT"; else info "No handoff events in the last 250 log lines"; fi
    else
        warn "No $IOS_LOG yet (tweak logs only after events)"
    fi

    IPHONE_LINK_STATE="$(ios_link_state "$(iphone "grep -E 'Managed device connected|Device (dis)?connected' '$IOS_LOG' 2>/dev/null | tail -n 20" 2>/dev/null || true)")"
    IPHONE_LINK="${IPHONE_LINK_STATE%%|*}"
    IPHONE_LINK_EVIDENCE="${IPHONE_LINK_STATE#*|}"
fi

# ---------------------------------------------------------------------------
section "iPad (optional)"
# ---------------------------------------------------------------------------
if reachable "$IPAD_HOST"; then
    if ipad "echo ok" >/dev/null 2>&1; then
        ok "SSH reachable ($IPAD_USER@$IPAD_HOST)"
        IPAD_ENABLED="$(ipad "defaults read com.saihgupr.audiohandoff 2>/dev/null" 2>/dev/null | sed -n -E 's/^[[:space:]]*enabled[[:space:]]*=[[:space:]]*([^;]+);.*/\1/p' | head -1 || true)"
        if [ "$IPAD_ENABLED" = "0" ]; then
            warn "Master switch OFF (enabled=0)"
        elif [ "$IPAD_ENABLED" = "1" ]; then
            ok "Master switch ON"
        fi
        if ipad "test -f '$IOS_LOG'" >/dev/null 2>&1; then
            ok "Log present ($(ipad "wc -l < '$IOS_LOG'" | tr -d ' ') lines)"
            ipad "tail -n 120 '$IOS_LOG'" > "$OUT_DIR/ipad_tail.log" 2>/dev/null || true
            IPAD_LINK_STATE="$(ios_link_state "$(ipad "grep -E 'Managed device connected|Device (dis)?connected' '$IOS_LOG' 2>/dev/null | tail -n 20" 2>/dev/null || true)")"
            IPAD_LINK="${IPAD_LINK_STATE%%|*}"
            IPAD_LINK_EVIDENCE="${IPAD_LINK_STATE#*|}"
        fi
    else
        info "iPad at $IPAD_HOST is up but SSH is not reachable; skipping"
    fi
else
    info "iPad not reachable; skipping"
fi

# ---------------------------------------------------------------------------
section "Google TV"
# ---------------------------------------------------------------------------
adb connect "$ATV_HOST" >/dev/null 2>&1 || true
if adb devices | grep -q "^$ATV_HOST[[:space:]]*device"; then
    ok "ADB connected ($ATV_HOST)"
    ATV_OK=1
else
    bad "ADB not connected ($ATV_HOST)"
    ATV_OK=0
fi

ATV_ENABLED=""
ATV_NOTIFY=""
ATV_AUTOTRANSFER=""
if [ "$ATV_OK" = 1 ]; then
    APID="$(adb -s "$ATV_HOST" shell pidof com.saihgupr.audiohandoff 2>/dev/null | tr -d '\r' || true)"
    if [ -n "$APID" ]; then ok "App process running (pid $APID)"; else bad "App process not running"; fi

    SVC="$(adb -s "$ATV_HOST" shell dumpsys activity services com.saihgupr.audiohandoff 2>/dev/null | tr -d '\r' || true)"
    if printf '%s' "$SVC" | grep -q 'AudioHandoffService'; then
        if printf '%s' "$SVC" | grep -q 'isForeground=true'; then
            ok "Foreground service active"
        else
            warn "AudioHandoffService present but not foreground"
        fi
    else
        bad "AudioHandoffService not running"
    fi

    PREFS_XML="$(adb -s "$ATV_HOST" shell run-as com.saihgupr.audiohandoff cat shared_prefs/audio_handoff_prefs.xml 2>/dev/null | tr -d '\r' || true)"
    if printf '%s' "$PREFS_XML" | grep -q 'name="enabled" value="true"'; then
        ATV_ENABLED=1; ok "Master switch ON"
    elif printf '%s' "$PREFS_XML" | grep -q 'name="enabled" value="false"'; then
        ATV_ENABLED=0; bad "Master switch OFF"
    else
        info "Master switch default (ON)"
        ATV_ENABLED=1
    fi
    if printf '%s' "$PREFS_XML" | grep -q 'name="show_notifications" value="false"'; then
        ATV_NOTIFY=0; warn "Show Notifications OFF - no toast on this device"
    else
        ATV_NOTIFY=1; ok "Notifications ON"
    fi
    if printf '%s' "$PREFS_XML" | grep -q 'name="ah_auto_transfer_when_playing" value="true"'; then
        ATV_AUTOTRANSFER=1; ok "Auto-transfer when playing ON"
    elif printf '%s' "$PREFS_XML" | grep -q 'name="ah_auto_transfer_when_playing" value="false"'; then
        ATV_AUTOTRANSFER=0; warn "Auto-transfer when playing OFF (only affects CLAIM_AUDIO re-takeover)"
    fi

    UDP4="$(adb -s "$ATV_HOST" shell cat /proc/net/udp 2>/dev/null | tr -d '\r' || true)"
    UDP6="$(adb -s "$ATV_HOST" shell cat /proc/net/udp6 2>/dev/null | tr -d '\r' || true)"
    if printf '%s' "$UDP4" | grep -qi ':E380'; then
        ok "Mesh socket bound on IPv4 UDP 58240"
    elif printf '%s' "$UDP6" | grep -qi ':E380'; then
        ok "Mesh socket bound on IPv6 UDP 58240 (dual-stack; normal)"
    else
        bad "Mesh socket NOT bound on UDP 58240 (udp or udp6)"
    fi

    BT="$(adb -s "$ATV_HOST" shell dumpsys bluetooth_manager 2>/dev/null | tr -d '\r' || true)"
    printf '%s\n' "$BT" > "$OUT_DIR/atv_bluetooth.txt"
    # The dump masks the MAC, so read the A2DP state machines instead: A2DP is
    # the profile that carries audio, and this app manages one target headset.
    TV_A2DP="$(printf '%s\n' "$BT" | grep -E '^[[:space:]]+mConnectionState: ' | sed 's/.*mConnectionState: //' | cut -d, -f1)"
    # Exact match: "DISCONNECTED" contains "CONNECTED", so a substring test lies.
    if printf '%s\n' "$TV_A2DP" | grep -qx 'CONNECTED'; then
        TV_LINK="connected"; TV_LINK_EVIDENCE="live A2DP state"
    elif printf '%s\n' "$TV_A2DP" | grep -qx 'CONNECTING'; then
        TV_LINK="connecting"; TV_LINK_EVIDENCE="live A2DP state"
    elif [ -z "$TV_A2DP" ]; then
        TV_LINK="unknown"
    else
        TV_LINK="not connected"; TV_LINK_EVIDENCE="live A2DP state"
    fi
    if printf '%s' "$BT" | grep -q 'WH-1000\|Bose\|AirPods\|Headphone\|Buds'; then
        CONNECTED_TARGET="$(printf '%s\n' "$BT" | grep -E 'mConnectionState: CONNECTED' | head -1 || true)"
        if [ -n "$CONNECTED_TARGET" ]; then
            ok "A2DP audio device connected"
        else
            info "Known headphones paired but not shown as A2DP CONNECTED"
        fi
    else
        info "No known headphones in Bluetooth dump"
    fi

    adb -s "$ATV_HOST" logcat -d -v time -s AHCoordinator:V AHService:V AHMediaSession:V AHMesh:V 2>/dev/null | tr -d '\r' > "$OUT_DIR/atv_tail.log" || true
    if [ -s "$OUT_DIR/atv_tail.log" ]; then
        ok "Logcat captured ($(wc -l < "$OUT_DIR/atv_tail.log" | tr -d ' ') lines)"
        LAST_EVENT="$(grep -E '\[(PLAY|PAUSE|REQUEST|RELEASE|YIELD|CLAIM)\]' "$OUT_DIR/atv_tail.log" | tail -1 || true)"
        if [ -n "$LAST_EVENT" ]; then info "Last event: $LAST_EVENT"; fi
    else
        warn "No AH log lines in the current logcat buffer"
    fi
fi

# ---------------------------------------------------------------------------
section "Mesh probe (Mac -> every device)"
# ---------------------------------------------------------------------------
if [ "$PROBE" = 0 ]; then
    info "Skipped (--no-probe)"
else
    TOKEN="AHProbe-$(date +%H%M%S)"
    info "Probe sender: $TOKEN (ANNOUNCE only; no playback or Bluetooth changes)"
    PROBE_SENT=1
    if ! python3 "$ROOT/scripts/mesh_probe.py" announce \
        --name "$TOKEN" \
        --ips "$ATV_IP,$IPHONE_HOST,$IPAD_HOST" \
        --repeat 2 > "$OUT_DIR/probe.log" 2>&1; then
        PROBE_SENT=0
        warn "Probe send failed; skipping receive checks (see $OUT_DIR/probe.log)"
    fi
    sleep 3

    if [ "$PROBE_SENT" = 1 ]; then
        if [ -f "$MAC_LOG" ] && grep -qF "$TOKEN" "$MAC_LOG"; then
            ok "Mac heard the probe"
        else
            warn "Mac did not log the probe (its own traffic may not be logged)"
        fi

        if [ "$ATV_OK" = 1 ]; then
            if adb -s "$ATV_HOST" logcat -d 2>/dev/null | grep -qF "$TOKEN"; then
                ok "Google TV heard the probe"
            else
                bad "Google TV did not hear the probe (mesh receive path broken)"
            fi
        fi

        if [ "$IPHONE_OK" = 1 ]; then
            if iphone "grep -qF '$TOKEN' '$IOS_LOG'" >/dev/null 2>&1; then
                ok "iPhone heard the probe"
            elif [ "$IPHONE_ENABLED" = "0" ]; then
                bad "iPhone ignored the probe (master switch is OFF)"
            else
                warn "iPhone did not log the probe (asleep, or mesh receive path broken)"
            fi
        fi

        if reachable "$IPAD_HOST" 22 && ipad "test -f '$IOS_LOG'" >/dev/null 2>&1; then
            if ipad "grep -qF '$TOKEN' '$IOS_LOG'" >/dev/null 2>&1; then
                ok "iPad heard the probe"
            else
                info "iPad did not log the probe (asleep, off, or ANNOUNCE is silent on iOS)"
            fi
        fi
    fi
fi

# ---------------------------------------------------------------------------
section "Headphone owner"
# ---------------------------------------------------------------------------
say "  $HEADPHONE_NAME ($HEADPHONE_ADDR)"
say "$(printf '  %-10s %-14s %s' "Mac Mini" "$MAC_LINK" "$MAC_LINK_EVIDENCE")"
say "$(printf '  %-10s %-14s %s' "iPhone" "$IPHONE_LINK" "$IPHONE_LINK_EVIDENCE")"
say "$(printf '  %-10s %-14s %s' "iPad" "$IPAD_LINK" "$IPAD_LINK_EVIDENCE")"
say "$(printf '  %-10s %-14s %s' "Google TV" "$TV_LINK" "$TV_LINK_EVIDENCE")"
info "Mac and Google TV are live checks; iPhone and iPad show their last logged state"

OWNERS=""
[ "$MAC_LINK" = "connected" ] && OWNERS="$OWNERS Mac"
[ "$IPHONE_LINK" = "connected" ] && OWNERS="$OWNERS iPhone"
[ "$IPAD_LINK" = "connected" ] && OWNERS="$OWNERS iPad"
[ "$TV_LINK" = "connected" ] && OWNERS="$OWNERS GoogleTV"
OWNER_COUNT="$(printf '%s' "$OWNERS" | wc -w | tr -d ' ')"

if [ "$OWNER_COUNT" -eq 0 ]; then
    warn "Nobody reports $HEADPHONE_NAME connected - a handoff test cannot succeed until the headphones are on and connected to one device"
elif [ "$OWNER_COUNT" -eq 1 ]; then
    ok "Headphone owner:$OWNERS"
else
    warn "Split ownership:$OWNERS all report $HEADPHONE_NAME - this is the churn that needs arbitration"
fi

# ---------------------------------------------------------------------------
section "Summary"
# ---------------------------------------------------------------------------
say "  Checks: $CHECKS   Warnings: $WARNINGS   Failures: $FAILURES"
say "  Artifacts: $OUT_DIR"

if [ "$FAILURES" -eq 0 ]; then
    if [ "$OWNER_COUNT" -eq 0 ]; then
        say "  Result: HEALTHY, but nobody holds $HEADPHONE_NAME (handoff tests will fail)"
    else
        say "  Result: HEALTHY (ready for a handoff test)"
    fi
    exit 0
else
    say "  Result: NEEDS ATTENTION (fix FAIL items above first)"
    exit 1
fi
