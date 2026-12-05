import json
import sys
import time

import tinytuya

with open("tuyadevices.json", "r", encoding="utf-8") as f:
    data = json.load(f)

devices = data if isinstance(data, list) else data.get("devices", [])

# Pick device: CLI arg device ID wins, else the first entry with a local key,
# else the very first entry. No hardcoded device IDs.
if len(sys.argv) > 1:
    wanted_id = sys.argv[1]
    dev = next((d for d in devices if d.get("id") == wanted_id), None)
    if dev is None:
        sys.exit(f"No device with id {wanted_id!r} in tuyadevices.json")
else:
    dev = next(
        (d for d in devices if d.get("local_key") or d.get("key")),
        devices[0] if devices else None,
    )
if dev is None:
    sys.exit("tuyadevices.json contains no devices")

local_key = dev.get("local_key") or dev.get("key")
if not local_key:
    sys.exit(f"Device {dev.get('id')!r} has no local_key/key field")

bulb = tinytuya.BulbDevice(
    dev_id=dev["id"],
    address=dev.get("ip", ""),
    local_key=local_key,
    version=float(dev.get("version", 3.5)),
)

# Calling status() first lets tinytuya auto-detect your batten's DP layout (Type A vs Type B)
status = bulb.status()
print("Live DPS:", json.dumps(status, indent=2))

bulb.turn_on()
bulb.set_colour(255, 0, 0)
time.sleep(1.5)
bulb.set_white_percentage(100, 50)