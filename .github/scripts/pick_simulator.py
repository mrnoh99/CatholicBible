"""`xcrun simctl list devices available -j`에서 가장 최신 iOS 런타임의 iPhone UDID를 고른다."""
import json
import re
import sys

runtimes = {
    tuple(map(int, re.findall(r"\d+", name.split("SimRuntime.iOS-")[1]))): devices
    for name, devices in json.load(sys.stdin)["devices"].items()
    if "SimRuntime.iOS-" in name and devices
}
if not runtimes:
    sys.exit("No available iOS Simulator found")
devices = runtimes[max(runtimes)]
print(next((d for d in devices if d["name"].startswith("iPhone")), devices[0])["udid"])
