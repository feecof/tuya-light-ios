import json
import time
import tinytuya

with open("tuyadevices.json", "r", encoding="utf-8") as f:
    data = json.load(f)

devices = data if isinstance(data, list) else data.get("devices", [])
dev = next(d for d in devices if d["id"] == "d7c4b8ba96d5622f0d1t1x")
local_key = dev.get("local_key") or dev.get("key")

bulb = tinytuya.BulbDevice(
    dev_id=dev["id"],
    address=dev.get("ip", "192.168.7.3"),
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