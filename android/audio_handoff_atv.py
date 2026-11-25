#!/usr/bin/env python3
"""
AudioHandoff Google TV Daemon
Listens on UDP 58240 and integrates with com.saihgupr.btcontrol
"""

import socket
import json
import os
import subprocess
import argparse
import time

UDP_PORT = 58240
BROADCAST_ADDR = "255.255.255.255"

def run_cmd(cmd):
    try:
        subprocess.run(cmd, shell=True, check=True)
    except Exception as e:
        print(f"[!] Error running command '{cmd}': {e}")

def run_cmd_output(cmd):
    """Run a shell command and return its trimmed stdout, or "" on failure."""
    try:
        result = subprocess.run(cmd, shell=True, check=True,
                                stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL,
                                text=True)
        return (result.stdout or "").strip()
    except Exception as e:
        print(f"[!] Error reading command output '{cmd}': {e}")
        return ""

def resolve_device_name():
    """User-facing device name, resolved once at startup."""
    name = run_cmd_output("settings get global device_name")
    if name and name != "null":
        return name
    model = run_cmd_output("getprop ro.product.model")
    if model and model != "null":
        return model
    return "Android TV"

def resolve_device_id():
    """Stable sender id, resolved once at startup so it survives restarts."""
    android_id = run_cmd_output("settings get secure android_id")
    if android_id and android_id != "null":
        return "android-tv-" + android_id
    serial = run_cmd_output("getprop ro.serialno")
    if serial and serial != "null":
        return "android-tv-" + serial
    return "android-tv"

def connect_bt(target_name, target_addr=None):
    if target_addr:
        cmd = f'am broadcast -a com.saihgupr.btcontrol.ACTION_CONNECT -n com.saihgupr.btcontrol/.BluetoothControlReceiver -e address "{target_addr}"'
    else:
        cmd = f'am broadcast -a com.saihgupr.btcontrol.ACTION_CONNECT -n com.saihgupr.btcontrol/.BluetoothControlReceiver -e name "{target_name}"'
    print(f"[BT] Connecting to {target_name} on Google TV...")
    run_cmd(cmd)

def disconnect_bt(target_name, target_addr=None):
    if target_addr:
        cmd = f'am broadcast -a com.saihgupr.btcontrol.ACTION_DISCONNECT -n com.saihgupr.btcontrol/.BluetoothControlReceiver -e address "{target_addr}"'
    else:
        cmd = f'am broadcast -a com.saihgupr.btcontrol.ACTION_DISCONNECT -n com.saihgupr.btcontrol/.BluetoothControlReceiver -e name "{target_name}"'
    print(f"[BT] Disconnecting from {target_name} on Google TV...")
    run_cmd(cmd)

def main():
    parser = argparse.ArgumentParser(description="AudioHandoff Google TV Daemon")
    parser.add_argument("--headphone", default="Sony WH-1000XM5", help="Target headphone name")
    parser.add_argument("--mac", default="", help="Target headphone MAC address")
    args = parser.parse_args()

    device_id = resolve_device_id()
    device_name = resolve_device_name()

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.bind(("", UDP_PORT))

    print(f"[*] AudioHandoff Google TV daemon listening on UDP {UDP_PORT}")
    print(f"[*] Advertised as: {device_name} ({device_id})")
    print(f"[*] Target Headphone: {args.headphone} ({args.mac or 'Name Match'})")

    while True:
        data, addr = sock.recvfrom(65535)
        try:
            msg = json.loads(data.decode("utf-8"))
            msg_type = msg.get("type")
            sender = msg.get("sender", {}).get("name", "Unknown")
            platform = msg.get("sender", {}).get("platform", "unknown")

            if platform == "android":
                continue

            if msg_type == "REQUEST_AUDIO":
                print(f"[-] Remote {platform.upper()} ({sender}) requested audio. Yielding connection...")
                disconnect_bt(args.headphone, args.mac)
                
                # Broadcast release
                rel_packet = {
                    "v": 1,
                    "type": "RELEASE_AUDIO",
                    "msg_id": f"atv-rel-{int(time.time()*1000)}",
                    "timestamp": time.time(),
                    "sender": {
                        "id": device_id,
                        "name": device_name,
                        "platform": "android"
                    },
                    "target_bt": {
                        "name": args.headphone,
                        "address": args.mac
                    },
                    "payload": {
                        "playback_state": "paused",
                        "success": True
                    }
                }
                sock.sendto(json.dumps(rel_packet).encode("utf-8"), (BROADCAST_ADDR, UDP_PORT))

            elif msg_type == "RELEASE_AUDIO":
                print(f"[+] Remote {sender} released audio.")

        except Exception as e:
            print(f"[!] Error handling packet: {e}")

if __name__ == "__main__":
    main()
