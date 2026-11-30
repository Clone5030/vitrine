#!/usr/bin/env python3
"""Exercise the Mod Settings search using the real SG_DRIVER touch path.
Run against a simulator with the driver listening on the supplied port.
No preference changes, no USB tunnel, no injected test hooks.
"""
import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
FIELD = "vitrine.settings.search.field"
CLOSE = "vitrine.settings.search.close"
GLASS = "vitrine.settings.search.glass"
LIST = "vitrine.settings.root"

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--port", type=int, default=8087)
parser.add_argument("--expect", choices=("legacy", "native", "blur"))
args = parser.parse_args()
# Check the simulator socket before starting the UI test.
with socket.create_connection(("127.0.0.1", args.port), timeout=2):
    pass
env = dict(os.environ, PHONE_PORT=str(args.port))
env.pop("PHONE_HOST", None)
env.pop("PHONE_TOKEN", None)


def phone(*words):
    proc = subprocess.run([sys.executable, str(ROOT / "scripts/phone.py"), *map(str, words)],
                          env=env, capture_output=True, text=True, timeout=30)
    answer = json.loads(proc.stdout)
    if proc.returncode or not answer.get("ok"):
        raise RuntimeError(f"{words}: {answer}")
    return answer


def check(name, condition, evidence=None):
    print(f"{'PASS' if condition else 'FAIL'} {name}", flush=True)
    if not condition:
        raise AssertionError(name if evidence is None else (name, evidence))


def shown(ident):
    return [v for v in phone("find", "--id", ident)["views"] if v.get("shown")]


def wait_id(ident, gone=False):
    words = ["wait", "--id", ident, "--timeout", "5"]
    if gone:
        words += ["--gone", "1"]
    return phone(*words)


def pull(distance):
    frame = shown(LIST)[0]["frame"]
    x = frame[0] + frame[2] * 0.30
    y = frame[1] + min(150, frame[3] * 0.22)
    phone("swipe", "--from", f"{x:.1f},{y:.1f}", "--to", f"{x:.1f},{y+distance:.1f}", "--duration", "0.55")
    time.sleep(0.65)


def fresh_root():
    phone("settings.open")
    wait_id(LIST)
    time.sleep(0.65)


fresh_root()
check("initially no search field", not shown(FIELD))
phone("scroll", "--id", LIST, "--by", "0,300")
phone("scroll", "--id", LIST, "--by", "0,-10000")
check("normal scroll to top does not reveal search", not shown(FIELD))
pull(22)
check("short pull stays closed", not shown(FIELD))
pull(190)
field = wait_id(FIELD)["view"]
glass = wait_id(GLASS)["view"]
check("compact field is revealed", 36 <= field["frame"][3] <= 40, field)
check("no dismiss button before editing", not shown(CLOSE))
root = shown(LIST)[0]["frame"]
check("glass stays inside settings card margins", glass["frame"][0] >= root[0] + 15 and
      glass["frame"][0] + glass["frame"][2] <= root[0] + root[2] - 15, glass)
if args.expect:
    expected = "SGLegacyGlassView" if args.expect == "legacy" else "UIVisualEffectView"
    check("correct glass view", glass["class"] == expected, glass)
    if args.expect == "native":
        effect = phone("get", "--id", GLASS, "--path", "effect")
        check("real UIGlassEffect", "UIGlassEffect" in effect.get("class", ""), effect)
phone("scroll", "--id", LIST, "--by", "0,300")
time.sleep(0.4)
check("inactive search scrolls away", not shown(FIELD))
phone("scroll", "--id", LIST, "--by", "0,-10000")
time.sleep(0.4)
check("returning to top does not reveal search again", not shown(FIELD))
pull(190)
wait_id(FIELD)
phone("tap", "--id", FIELD)
wait_id(CLOSE)
time.sleep(0.25)
check("focus shows empty search instead of root settings", not any(v.get("shown") for v in
      phone("find", "--text", "Redesigned UI")["views"]))
phone("type", "zzqqzzqqnoresult")
phone("wait", "--text", "No settings found", "--timeout", "5")
check("no-results state", True)
phone("tap", "--id", CLOSE)
wait_id(FIELD, gone=True)
check("close restores root", bool(shown(LIST)) and not shown(FIELD))
pull(190)
wait_id(FIELD)
prior = phone("pref", "--key", "spotifyglass.speed.remember")["now"]
phone("tap", "--id", FIELD)
phone("type", "remember speed pitch")
phone("wait", "--text", "Remember Speed & Pitch", "--timeout", "5")
check("multiword nested setting match", True)
phone("settings.page", "Remember Speed & Pitch")
time.sleep(0.7)
state = phone("state")
check("result opens the original Player settings", state.get("topTitle") == "Player", state)
row = phone("wait", "--text", "Remember Speed & Pitch", "--timeout", "5")["view"]
check("original setting is in view", row.get("shown"), row)
check("navigation did not change the setting", phone("pref", "--key", "spotifyglass.speed.remember")["now"] == prior)
fresh_root()
pull(190)
wait_id(FIELD)
phone("tap", "--id", FIELD)
phone("type", "equalizer")
phone("wait", "--text", "Equalizer", "--timeout", "5")
phone("settings.page", "Equalizer")
time.sleep(0.7)
state = phone("state")
check("custom editor alias opens Audio effects", state.get("topTitle") == "Audio effects", state)

fresh_root()
pull(190)
wait_id(FIELD)
phone("tap", "--id", FIELD)
phone("type", "player")
phone("scroll", "--id", LIST, "--by", "0,900")
time.sleep(0.4)
check("active search and Close stay visible while scrolling",
      bool(shown(FIELD)) and bool(shown(CLOSE)))

sponsorblock_key = "spotifyglass.sponsorblock.enabled"
if not phone("pref", "--key", sponsorblock_key)["now"]:
    fresh_root()
    pull(190)
    wait_id(FIELD)
    phone("tap", "--id", FIELD)
    phone("type", "Categories & behavior")
    row = phone("wait", "--text", "Categories & behavior", "--timeout", "5")["view"]
    x, y, width, height = row["frame"]
    phone("tap", "--at", f"{x + width / 2:.1f},{y + height / 2:.1f}")
    time.sleep(0.65)
    state = phone("state")
    check("search respects the disabled page link",
          state.get("topTitle") == "Premium, ads & privacy", state)
    check("search leaves SponsorBlock off", not phone("pref", "--key", sponsorblock_key)["now"])
