# AudioHandoff: Android TV & Mobile Companion

## Overview
AudioHandoff integrates seamlessly with your existing [AndroidTVBluetooth](https://github.com/saihgupr/AndroidTVBluetooth) app (`com.saihgupr.btcontrol`).

When media playback starts on Android TV / Google TV, it broadcasts `REQUEST_AUDIO` over the mesh network (UDP 58240). When another device requests audio, it executes the `ACTION_DISCONNECT` broadcast intent.

---

## 1. Integration via `AndroidTVBluetooth` Intents

AudioHandoff controls Android TV Bluetooth connections using the broadcast intents exposed by `AndroidTVBluetooth`:

### Connect Headphone:
```bash
adb shell am broadcast -a com.saihgupr.btcontrol.ACTION_CONNECT \
  -n com.saihgupr.btcontrol/.BluetoothControlReceiver \
  -e name "Sony WH-1000XM5"
```

### Disconnect Headphone:
```bash
adb shell am broadcast -a com.saihgupr.btcontrol.ACTION_DISCONNECT \
  -n com.saihgupr.btcontrol/.BluetoothControlReceiver \
  -e name "Sony WH-1000XM5"
```

---

## 2. Background Daemon for Android TV (Termux / Python / Native Service)

A lightweight UDP daemon running on Android TV listens for `REQUEST_AUDIO` and `RELEASE_AUDIO` events:

```python
# audio_handoff_atv.py (Runs on Android TV via Termux or background runner)
import socket
import json
import os

UDP_PORT = 58240
TARGET_DEVICE = "Sony WH-1000XM5"

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("", UDP_PORT))

print(f"[*] AudioHandoff Android TV listener ready on UDP {UDP_PORT}")

while True:
    data, addr = sock.recvfrom(65535)
    try:
        msg = json.loads(data.decode("utf-8"))
        msg_type = msg.get("type")
        sender = msg.get("sender", {}).get("name", "Unknown")
        
        if msg_type == "REQUEST_AUDIO":
            print(f"[-] Remote {sender} requested audio. Disconnecting BT...")
            os.system(f'am broadcast -a com.saihgupr.btcontrol.ACTION_DISCONNECT -n com.saihgupr.btcontrol/.BluetoothControlReceiver -e name "{TARGET_DEVICE}"')
    except Exception as e:
        pass
```
