#!/usr/bin/env python3
"""
AudioHandoff mesh probe.

Sends harmless test packets (ANNOUNCE by default) so you can verify which
devices actually receive on UDP 58240. ANNOUNCE does not change playback,
Bluetooth, or arbitration state.

Examples:
  # Verify that every device hears the mesh (sender name is unique per run)
  ./scripts/mesh_probe.py announce --name "AHProbe-1201" \
      --ips 192.168.1.105,192.168.1.2,192.168.1.3

  # Watch the mesh for 30 seconds
  ./scripts/mesh_probe.py listen --seconds 30

  # Fault injection: pretend an iPhone is asking for the headphones
  ./scripts/mesh_probe.py request --headphone "WH-1000XM3" \
      --address "CC:98:8B:F4:97:BA" --ips 192.168.1.105
"""

import argparse
import json
import socket
import sys
import time
import uuid

PORT = 58240
BROADCAST = "255.255.255.255"


def build_packet(event_type, sender_name, sender_id, headphone, address, state,
                 recipient_id="", recipient_name=""):
    payload = {
        "playback_state": state,
        "app_id": "com.audiohandoff.probe",
        "priority": 10,
    }
    if recipient_id:
        payload["recipient_id"] = recipient_id
    if recipient_name:
        payload["recipient_name"] = recipient_name
    return {
        "v": 1,
        "type": event_type,
        "msg_id": str(uuid.uuid4()),
        "timestamp": time.time(),
        "sender": {
            "id": sender_id,
            "name": sender_name,
            "platform": "probe",
        },
        "target_bt": {
            "name": headphone,
            "address": address or "",
        },
        "payload": payload,
    }


def send_packet(packet, ips, repeat):
    raw = json.dumps(packet).encode("utf-8")
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    errors = 0
    unicast_sent = 0
    try:
        for _ in range(repeat):
            # Broadcast sendto succeeds locally even when the packet never
            # leaves the machine, so it is not proof of a usable mesh path.
            for target in [BROADCAST] + ips:
                try:
                    sock.sendto(raw, (target, PORT))
                    print(f"[+] {packet['type']} -> {target}:{PORT} ({len(raw)} bytes)")
                    if target != BROADCAST:
                        unicast_sent += 1
                except OSError as exc:
                    errors += 1
                    print(f"[!] {packet['type']} -> {target}:{PORT} failed: {exc}")
            if repeat > 1:
                time.sleep(0.2)
    finally:
        sock.close()
    return unicast_sent, errors


def listen(seconds):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.bind(("", PORT))
    sock.settimeout(1.0)
    print(f"[*] Listening on UDP {PORT} for {seconds}s ...")
    deadline = time.time() + seconds
    while time.time() < deadline:
        try:
            data, addr = sock.recvfrom(65535)
        except socket.timeout:
            continue
        try:
            packet = json.loads(data.decode("utf-8"))
        except Exception as exc:
            print(f"[!] {addr[0]}: undecodable packet ({exc})")
            continue
        sender = packet.get("sender", {})
        print(
            f"[{time.strftime('%H:%M:%S')}] {addr[0]:15s} "
            f"{packet.get('type', 'UNKNOWN'):13s} "
            f"{sender.get('name', 'Unknown')} ({sender.get('platform', '?')})"
        )
    sock.close()
    print("[*] Done.")


def main():
    parser = argparse.ArgumentParser(description="AudioHandoff mesh probe")
    parser.add_argument(
        "mode", choices=["announce", "request", "release", "ack", "listen"], nargs="?", default="announce"
    )
    parser.add_argument("--name", default=None, help="Sender name (use a unique token for probes)")
    parser.add_argument("--id", default="audiohandoff-probe", help="Sender id")
    parser.add_argument("--headphone", default="WH-1000XM3", help="Target headphone name")
    parser.add_argument("--address", default="", help="Target headphone MAC")
    parser.add_argument("--ips", default="", help="Comma-separated unicast destinations")
    parser.add_argument("--repeat", type=int, default=1, help="Send each packet N times")
    parser.add_argument("--recipient-id", default="", help="Address a release ack to this device id")
    parser.add_argument("--recipient-name", default="", help="Address a release ack to this device name")
    parser.add_argument("--seconds", type=int, default=15, help="Listen duration")
    args = parser.parse_args()

    if args.mode == "listen":
        listen(args.seconds)
        return

    ips = [ip.strip() for ip in args.ips.split(",") if ip.strip()]
    name = args.name or f"AHProbe-{int(time.time())}"
    state = "idle" if args.mode == "announce" else "playing"
    if args.mode == "release":
        state = "paused"
    elif args.mode == "ack":
        state = "yielding"

    event_type = "ANNOUNCE" if args.mode == "announce" else (
        "RELEASE_ACK" if args.mode == "ack" else args.mode.upper() + "_AUDIO"
    )

    packet = build_packet(
        event_type,
        name,
        args.id,
        args.headphone,
        args.address,
        state,
        args.recipient_id,
        args.recipient_name,
    )
    unicast_sent, errors = send_packet(packet, ips, args.repeat)
    if errors:
        print(f"[!] {errors} send(s) failed; receive checks may be unreliable.", file=sys.stderr)
    if unicast_sent == 0 and errors:
        print("[!] No unicast probe packet could be sent.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
