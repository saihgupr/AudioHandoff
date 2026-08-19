#!/usr/bin/env python3
"""
AudioHandoff Mesh Monitor & CLI Simulator
Listens on UDP 58240 for AudioHandoff packets and allows sending test events.
"""

import socket
import json
import time
import uuid
import sys
import argparse

UDP_PORT = 58240
BROADCAST_ADDR = "255.255.255.255"

def listen():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.bind(("", UDP_PORT))
    print(f"[*] AudioHandoff Monitor listening on 0.0.0.0:{UDP_PORT} ...")
    
    while True:
        data, addr = sock.recvfrom(65535)
        try:
            payload = json.loads(data.decode("utf-8"))
            ts = payload.get("timestamp", time.time())
            sender = payload.get("sender", {}).get("name", "Unknown")
            platform = payload.get("sender", {}).get("platform", "unknown")
            msg_type = payload.get("type", "UNKNOWN")
            print(f"[{time.strftime('%H:%M:%S', time.localtime(ts))}] [{addr[0]}] [{platform.upper()}: {sender}] -> {msg_type}")
            print(json.dumps(payload, indent=2))
            print("-" * 50)
        except Exception as e:
            print(f"[!] Raw from {addr}: {data} (err: {e})")

def broadcast_event(event_type, headphone_name, headphone_addr=None, state="playing"):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    
    packet = {
        "v": 1,
        "type": event_type,
        "msg_id": str(uuid.uuid4()),
        "timestamp": time.time(),
        "sender": {
            "id": socket.gethostname(),
            "name": f"CLI Simulator ({socket.gethostname()})",
            "platform": "macos" if sys.platform == "darwin" else "linux"
        },
        "target_bt": {
            "name": headphone_name,
            "address": headphone_addr or ""
        },
        "payload": {
            "playback_state": state,
            "app_id": "com.cli.simulator",
            "priority": 10
        }
    }
    
    raw = json.dumps(packet).encode("utf-8")
    sock.sendto(raw, (BROADCAST_ADDR, UDP_PORT))
    print(f"[+] Broadcasted {event_type} to {BROADCAST_ADDR}:{UDP_PORT}")
    print(json.dumps(packet, indent=2))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="AudioHandoff Mesh Monitor & Simulator")
    parser.add_argument("mode", choices=["listen", "request", "release", "announce"], default="listen", nargs="?")
    parser.add_argument("--headphone", default="Bluetooth Headset", help="Target headphone name")
    parser.add_argument("--mac", default="", help="Target headphone MAC address")
    args = parser.parse_args()
    
    if args.mode == "listen":
        listen()
    elif args.mode == "request":
        broadcast_event("REQUEST_AUDIO", args.headphone, args.mac, state="playing")
    elif args.mode == "release":
        broadcast_event("RELEASE_AUDIO", args.headphone, args.mac, state="paused")
    elif args.mode == "announce":
        broadcast_event("ANNOUNCE", args.headphone, args.mac, state="idle")
