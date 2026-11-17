#!/usr/bin/env python3
"""
AudioHandoff trace classifier.

Reads the tagged capture from one handoff attempt and reports the first
missing hop, with a likely cause and next action.

Evidence is scoped to device roles. A line from a third device describing its
own handoff is not accepted as proof that the initiator and holder completed
theirs. Hops must also appear in order in the merged stream, so evidence from
two different attempts cannot be stitched into one verdict.

Usage:
  ./scripts/ah_trace.py --dir /tmp/ah_repro_20261116_211500 \
      --initiator iphone --holder mac

  ./scripts/ah_trace.py --log watch.log --initiator iphone --holder mac --json
"""

import argparse
import json
import os
import re
import sys

HOP_ORDER = ["A", "B", "B2", "C", "D", "E", "F"]

# The merged capture interleaves streams from separate machines, so events
# milliseconds apart can appear in the opposite order. A hop may look this far
# back in the stream, but only when the evidence comes from a different device.
CROSS_DEVICE_WINDOW = 30

HOP_TITLES = {
    "A": "Playback detected on the initiator",
    "B": "REQUEST_AUDIO reached the mesh",
    "B2": "RELEASE_ACK sent by the holder",
    "C": "Holder began yielding",
    "D": "Holder released (RELEASE_AUDIO)",
    "E": "Initiator connected or fallback fired",
    "F": "CLAIM_AUDIO broadcast",
}

# Each hop needs evidence from a specific role. A hop is found when any
# (role, pattern) pair matches a line logged by a device in that role.
HOP_PATTERNS = {
    "A": [
        ("initiator", [
            r"iOS Playback Started",
            r"Playback Started \(app:",
            r"\[PLAY\]\s+Media:\s+Playback Started",
            r"\[MediaRemote\]\s+State:.*->\s*playing",
        ]),
    ],
    "B": [
        ("initiator", [
            r"Broadcasting REQUEST_AUDIO",
            r"\[REQUEST\]\s+Local:\s+Requesting audio",
            r"\[REQUEST\]\s+Local:\s+Manual takeover",
        ]),
        ("holder", [
            r"Recv REQUEST_AUDIO from",
            r"\[REQUEST\]\s+[^:]+:\s+Requested audio for",
            r"\[Mesh\]\s+Received 'REQUEST_AUDIO'",
        ]),
    ],
    "B2": [
        ("holder", [
            r"Sent RELEASE_ACK",
            r"broadcastType:@\"RELEASE_ACK\"",
        ]),
        ("initiator", [
            r"acknowledged release for",
            r"Acknowledged release for",
            r"Recv RELEASE_ACK",
        ]),
    ],
    "C": [
        ("holder", [
            r"Disconnecting .* on behalf of remote node",
            r"\[YIELD\]\s+Local:\s+Releasing",
        ]),
    ],
    "D": [
        ("holder", [
            r"Disconnect result for .* broadcasting RELEASE_AUDIO",
            r"\[RELEASE\]\s+Local:\s+Disconnected",
        ]),
        ("initiator", [
            r"\[RELEASE\]\s+[^:]+:\s+Released audio for",
            r"Recv RELEASE_AUDIO from",
            r"Released audio for .*Connecting immediately",
        ]),
    ],
    "E": [
        ("initiator", [
            r"Fallback timeout expired",
            r"\[CONNECT\]\s+Local:\s+Connecting to",
            r"\[CONNECT\]\s+Local:\s+Connected to",
            r"Managed device connected",
            r"Direct connect start",
        ]),
    ],
    "F": [
        ("initiator", [
            r"broadcasting CLAIM_AUDIO",
            r"\[CLAIM\]\s+Local:\s+Already connected",
        ]),
        ("holder", [
            r"Remote node '.*' claimed audio",
            r"\[Mesh\]\s+Received 'CLAIM_AUDIO'",
            # Android logs a received claim as "[CLAIM] <peer>: Connected to ...",
            # so an Android holder proves hop F without a Mesh line.
            r"\[CLAIM\]\s+[^:]+:\s+(?:Connected to|Took headphone audio)",
        ]),
    ],
}

SPECIAL_SIGNALS = [
    (
        "holder-defended",
        r"Defending headphones|Defending .*Rejecting REQUEST_AUDIO|\[DEFEND\]|replied AUDIO_IN_USE",
        "holder",
        "The holder was actively playing and refused to yield. This is the "
        "AUDIO_IN_USE rule working as designed, not a mesh or Bluetooth bug.",
        "Pause the holder first, enable Auto-Transfer When Playing on the "
        "holder, or use a manual Connect (priority 50).",
    ),
    (
        "takeover-protection",
        r"suppressed: \d+ peer\(s\) playing and Auto-Transfer OFF",
        "initiator",
        "The initiator saw another peer playing and Auto-Transfer was off, so "
        "it deliberately did not request the headphones.",
        "Pause the playing peer or enable Auto-Transfer When Playing on the "
        "initiator, then retry.",
    ),
    (
        "airplay-sender",
        r"suppressing REQUEST_AUDIO|system output is AirPlay to peer",
        "initiator",
        "The initiator is routing to an AirPlay peer, so it is a sender rather "
        "than a holder and correctly does not request the headphones.",
        "Stop AirPlay output on the initiator and retry.",
    ),
    (
        "metadata-gate",
        r"Skipping handoff: playback has no title metadata",
        "initiator",
        "Android treated the stream as a launch animation or idle stream.",
        "Play real media with a title and a duration over 60 seconds.",
    ),
    (
        "route-gate",
        r"Deferred REQUEST_AUDIO canceled",
        "initiator",
        "The ~2s AirPlay route-stabilisation gate cancelled a fresh playback "
        "start before it could broadcast.",
        "Read the cancellation reason on that line (playback stopped, peer "
        "playing, already connected, or connect in progress) and resolve it.",
    ),
    (
        "wrong-recipient",
        r"RELEASE_ACK was for|Recv RELEASE_ACK for .*Ignoring|RELEASE_AUDIO was for",
        None,
        "A yield packet was addressed to a different peer, so this device "
        "correctly ignored it.",
        "Check recipient_id and recipient_name on the holder's RELEASE_ACK "
        "and RELEASE_AUDIO packets.",
    ),
    (
        "yield-superseded",
        r"Yield to .* superseded|Cancelling pending yield",
        "holder",
        "The holder started to yield but a newer generation or another peer's "
        "release cancelled it.",
        "Check which peer actually released the headphones. If it was not the "
        "configured holder, the headphone owner has moved to another device.",
    ),
]

CAUSES = {
    "A": (
        "No playback detection reached the tweak or app on the initiator. "
        "Common reasons are a master switch that is off or stale in SpringBoard, "
        "no managed headphones configured, or the route-stabilisation gate "
        "cancelling a fresh start.",
        "On iPhone check 'Preferences loaded: enabled=1'. If disk and runtime "
        "disagree, sync then sbreload. Confirm managed headphones are set.",
    ),
    "B": (
        "The initiator detected playback but the holder never logged receiving "
        "REQUEST_AUDIO. Broadcast traffic is being blocked, the holder's mesh "
        "socket is not listening, or the peers are on different networks.",
        "Run ./scripts/ah_doctor.sh, check for Wi-Fi client isolation or VPN, "
        "and confirm the holder's socket is bound. Check the holder's own log.",
    ),
    "B2": (
        "The holder sent no RELEASE_ACK. Either it never received the request, "
        "it is not the current holder, or it deliberately defended the "
        "headphones.",
        "Run ./scripts/ah_doctor.sh and confirm the probe reached the holder. "
        "Check the holder's bound socket and its A2DP connection state.",
    ),
    "C": (
        "The configured holder received the request but did not begin yielding. "
        "Its Auto-Transfer toggle or audio-flow defence may have rejected it, "
        "or another peer was the real holder and released the headphones first.",
        "Check the configured holder's toggle and any Defending headphones or "
        "AUDIO_IN_USE line. If another peer performed the yield, check that "
        "device's connection state instead.",
    ),
    "D": (
        "The holder started to yield but never sent RELEASE_AUDIO. This is "
        "usually a Bluetooth disconnect callback that never completed.",
        "Check the holder's 'Disconnect result' line and its Bluetooth A2DP "
        "state after the attempt.",
    ),
    "E": (
        "The holder released but the initiator never connected. RELEASE_AUDIO "
        "may be addressed to the wrong peer, or playback on the initiator went "
        "false during the fallback window.",
        "Check recipient_id on the release packet and the initiator's "
        "playback flag during the 600ms to 4s fallback window.",
    ),
    "F": (
        "The connection won but no CLAIM_AUDIO was broadcast. Likely the "
        "claim debounce suppressed it.",
        "Check 'Skipping duplicate CLAIM_AUDIO' on the initiator and confirm "
        "peers were told who now holds the headphones.",
    ),
}

TIME_PATTERNS = [
    re.compile(r"(\d{2}:\d{2}:\d{2}(?:\.\d+)?)"),
    re.compile(r"T(\d{2}:\d{2}:\d{2})Z"),
]

DEVICE_ALIASES = {
    "macos": "mac", "mac": "mac", "macmini": "mac", "macstudio": "mac",
    "macbook": "mac", "iphone": "iphone", "ipad": "ipad", "ios": "iphone",
    "android": "android", "tv": "android", "atv": "android",
    "googletv": "android",
}

SOURCE_PREFIXES = (
    ("mac", "mac"), ("iphone", "iphone"), ("ipad", "ipad"),
    ("atv", "android"), ("tv", "android"), ("android", "android"),
)


def normalize_device(name):
    key = re.sub(r"[^a-z0-9]", "", (name or "").strip().lower())
    return DEVICE_ALIASES.get(key, (name or "").strip().lower())


def device_of(source, text):
    name = source.lower()
    for prefix, device in SOURCE_PREFIXES:
        if name.startswith(prefix):
            return device
    head = text[:14].lower()
    for prefix, device in SOURCE_PREFIXES:
        if "[" + prefix in head:
            return device
    return ""


def attributed_device(text, initiator, holder):
    """Return a device explicitly named as the actor of this line, if any."""
    names = re.findall(r"'([^']{2,40})'", text)
    named = set()
    for raw in names:
        device = normalize_device(raw)
        if device in {initiator, holder, "iphone", "ipad", "mac", "android"}:
            named.add(device)
    return named - {initiator, holder}


def _short_time(text):
    for pattern in TIME_PATTERNS:
        match = pattern.search(text)
        if match:
            return match.group(1)
    return ""


def load_logs(paths):
    """Return a list of (source, line_number, text) records."""
    records = []
    for path in paths:
        if not os.path.isfile(path):
            continue
        source = os.path.basename(path)
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            for number, line in enumerate(handle, start=1):
                if line.strip():
                    records.append((source, number, line.rstrip("\n")))
    return records


def collect_from_dir(directory):
    # watch.log is the tagged capture of exactly one attempt. Raw per-device
    # tails in the same dossier contain older attempts and must not be mixed
    # in, or evidence from different times gets stitched into one verdict.
    watch = os.path.join(directory, "watch.log")
    if os.path.isfile(watch) and os.path.getsize(watch) > 0:
        return load_logs([watch])
    names = ["mac.log", "iphone.log", "ipad.log", "tv.log", "android.log"]
    paths = [os.path.join(directory, name) for name in names]
    paths += [
        os.path.join(directory, name)
        for name in sorted(os.listdir(directory))
        if name.endswith(".log") and name not in names
    ]
    return load_logs(paths)


def classify(records, initiator="iphone", holder="mac"):
    """Classify a single attempt. Returns a plain dict."""
    initiator = normalize_device(initiator)
    holder = normalize_device(holder)

    def role_for(device):
        if device == initiator:
            return "initiator"
        if device == holder:
            return "holder"
        return "other"

    # Walk hops in order. Within one device's stream, line order is reliable
    # and is required. Across devices the merged capture interleaves separate
    # SSH buffers, so an event that happened milliseconds later can appear a
    # few lines earlier. Allow that small backward step, which is what a
    # buffered holder yield looks like, but not a jump to another attempt.
    found = {}
    cursor = -1
    cursor_device = ""
    for hop in HOP_ORDER:
        for required_role, raw_patterns in HOP_PATTERNS[hop]:
            regexes = [re.compile(pattern, re.IGNORECASE) for pattern in raw_patterns]
            for source, number, text in records:
                device = device_of(source, text)
                if number < cursor:
                    if device == cursor_device or cursor - number > CROSS_DEVICE_WINDOW:
                        continue
                if role_for(device) != required_role:
                    continue
                if attributed_device(text, initiator, holder):
                    continue
                if any(regex.search(text) for regex in regexes):
                    found[hop] = {
                        "source": source,
                        "device": device,
                        "line": number,
                        "time": _short_time(text),
                        "text": text.strip(),
                    }
                    # RELEASE_ACK can be logged by the initiator after the
                    # holder's yield line, so it must not move the cursor.
                    if hop != "B2":
                        cursor = number
                        cursor_device = device
                    break
            if hop in found:
                break

    specials = []
    for name, pattern, required_role, explanation, action in SPECIAL_SIGNALS:
        regex = re.compile(pattern, re.IGNORECASE)
        for source, number, text in records:
            device = device_of(source, text)
            if required_role and role_for(device) != required_role:
                continue
            if not regex.search(text):
                continue
            if name == "wrong-recipient":
                # RELEASE_ACK and RELEASE_AUDIO are broadcasts. A peer other
                # than the addressee ignoring one is normal, so only flag it
                # when the packet named neither the initiator nor the holder.
                first = re.search(r"'([^']{2,40})'", text)
                if first and normalize_device(first.group(1)) in {initiator, holder}:
                    continue
            specials.append(
                {
                    "name": name,
                    "source": source,
                    "device": device,
                    "line": number,
                    "text": text.strip(),
                    "explanation": explanation,
                    "action": action,
                }
            )
            break

    other_holder = None
    for source, number, text in records:
        device = device_of(source, text)
        if role_for(device) != "other":
            continue
        if re.search(
            r"\[YIELD\]\s+Local:\s+Releasing|Disconnect result for .* broadcasting RELEASE_AUDIO",
            text,
            re.IGNORECASE,
        ):
            other_holder = {
                "device": device,
                "source": source,
                "line": number,
                "text": text.strip(),
            }
            break

    skipped = set()
    if any(
        signal["name"] == "holder-defended" and signal["device"] == holder
        for signal in specials
    ):
        skipped.add("B2")

    missing = [hop for hop in HOP_ORDER if hop not in found and hop not in skipped]
    first_missing = missing[0] if missing else None
    cause, action = CAUSES.get(first_missing, ("", "")) if first_missing else ("", "")

    # A handoff can complete with a different device as holder. The user's
    # question is "did the headphones move", so that is a success, with a
    # warning that the configured holder was wrong.
    completed_by_other = bool(
        other_holder and "E" in found and "F" in found
    )
    if completed_by_other:
        first_missing = None
        missing = []
        cause = ""
        action = ""

    attributed = sum(1 for source, _, text in records if device_of(source, text))
    low_confidence = attributed == 0

    return {
        "initiator": initiator,
        "holder": holder,
        "record_count": len(records),
        "attributed_lines": attributed,
        "low_confidence": low_confidence,
        "skipped": sorted(skipped),
        "other_holder": other_holder,
        "completed_by_other_holder": completed_by_other,
        "timeline": [
            {
                "hop": hop,
                "title": HOP_TITLES[hop],
                "present": hop in found,
                "skipped": hop in skipped,
                **found.get(hop, {}),
            }
            for hop in HOP_ORDER
        ],
        "first_missing": first_missing,
        "missing": missing,
        "cause": cause,
        "action": action,
        "specials": specials,
    }


def render(result):
    lines = []
    lines.append("AudioHandoff trace classification")
    lines.append(
        "Scenario: {} initiates -> {} holds".format(
            result["initiator"], result["holder"]
        )
    )
    lines.append("Log lines read: {}".format(result["record_count"]))
    lines.append("")
    lines.append("Timeline")
    for item in result["timeline"]:
        if item["present"]:
            mark = "OK"
            detail = "{}  {}  {}".format(
                item.get("time", ""), item.get("device", ""), item.get("text", "")
            )
        elif item["skipped"]:
            mark = "NA"
            detail = "not applicable (holder defended)"
        else:
            mark = "--"
            detail = "not seen"
        lines.append("  {}  {:<2}  {:<42}  {}".format(mark, item["hop"], item["title"], detail))

    lines.append("")
    if result["low_confidence"]:
        lines.append("Verdict: cannot classify. No lines carry a device tag; check that this is a captured watch.log with [mac], [iphone], [ipad] or [tv] prefixes.")
    elif result["completed_by_other_holder"]:
        lines.append("Verdict: handoff completed, but by a different holder than this scenario assumes.")
    elif result["first_missing"]:
        hop = result["first_missing"]
        lines.append("First missing hop: {} ({})".format(hop, HOP_TITLES[hop]))
        lines.append("Likely cause: {}".format(result["cause"]))
        lines.append("Next action: {}".format(result["action"]))
    else:
        lines.append("Verdict: full chain observed. The handoff completed.")

    other = result["other_holder"]
    if other:
        lines.append("")
        lines.append(
            "Warning: {} (not the configured holder) performed the yield/release. "
            "The headphones were held by a different peer than this scenario assumes.".format(
                other["device"] or "an unidentified peer"
            )
        )

    if result["specials"]:
        lines.append("")
        lines.append("Special signals")
        for signal in result["specials"]:
            lines.append("  - {}: {}".format(signal["name"], signal["text"]))
            lines.append("    {}".format(signal["explanation"]))
            lines.append("    {}".format(signal["action"]))
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Classify the first missing hop in one AudioHandoff attempt."
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--dir", help="directory containing captured .log files")
    source.add_argument("--log", action="append", help="a captured log file (repeatable)")
    parser.add_argument("--initiator", default="iphone", help="device that started playback")
    parser.add_argument("--holder", default="mac", help="device holding the headphones")
    parser.add_argument("--json", action="store_true", help="emit JSON instead of text")
    args = parser.parse_args(argv)

    if args.dir:
        if not os.path.isdir(args.dir):
            parser.error("not a directory: {}".format(args.dir))
        records = collect_from_dir(args.dir)
    else:
        records = load_logs(args.log)

    if not records:
        print("No log lines found. Nothing to classify.", file=sys.stderr)
        return 2

    result = classify(records, initiator=args.initiator, holder=args.holder)
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(render(result))

    return 1 if result["first_missing"] or result["low_confidence"] else 0


if __name__ == "__main__":
    sys.exit(main())
