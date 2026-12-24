---
name: phone-check
description: >
  Install a Vitrine build on the paired iPhone, or run it in the iOS Simulator, and check it there: relaunch, drive it
  with the phone driver, take screenshots, read the view tree and stream the log. Use whenever a change has to be seen
  or measured on a device, or a user reports something on the phone that needs evidence.
---

# Checking a build on the phone

First read `.claude/rules/device-testing.md`: test songs, taps in menus, and the saved log.

Values that belong to your phone are in `.phone.env` at the repo root (git ignores it; copy `.phone.env.example`).
Signing is in `.signing.env` (copy `.signing.env.example`). Load the phone's values in each shell:

    set -a; . ./.phone.env; set +a    # PHONE_UDID, PHONE_HOST, APP_BUNDLE, and PHONE_LOG if set

An agent whose shell runs in a sandbox needs these outside it: a full build (its App Intents step fails inside with
"Exception during writing compiled data"), an install, and every command that reaches the phone or the simulator.

## Install

- `make install FLEX=1` builds, signs and installs a build with FLEX, which carries the phone driver. With several IPAs in
  `ipa/`, name one: `IPA="ipa/<file>.ipa"`. Use a decrypted Spotify of a supported version (`AGENTS.md` lists them).
- `make quick` then rebuilds only the tweak and installs it in seconds, into the Spotify of the newest IPA in `out/`. It
  stops when the extension, a plist or an icon changed since the full build, or when the flag table is another
  Spotify's, and says what to run.
- An install replaces the app on the phone, its Spotify version included. An older Spotify can lose the login. Ask the
  phone's owner before you install, and before you change the version.
- An install quits the app. Relaunch it and wait for the driver:

      xcrun devicectl device process launch --terminate-existing --device "$PHONE_UDID" "$APP_BUNDLE"
      for i in $(seq 1 15); do sleep 2; scripts/phone.py state >/dev/null 2>&1 && break; done

- After a change of the mod's version, What's New covers the screen. Close it with `scripts/phone.py tap --text Continue`.
- An install that fails before it copies anything can be an expired signing profile. Read the date:
  `security cms -D -i <profile>.mobileprovision | grep -A1 ExpirationDate`. A profile with a new app id installs
  a second app with empty data: the user logs in again, and Karaoke's voice model has to be downloaded again.
- A launch on a locked phone fails with `BSErrorCodeDescription = Locked`, and every driver call after it
  says the app did not answer. That is not a crash. Ask for the phone to be unlocked.

## Drive

`scripts/phone.py --help` lists every command. Over USB it opens its own tunnel. Over Tailscale it needs `PHONE_HOST` and
the token that the app logs at launch, which it reads from the log file below. Over the cable with no token in the log,
clear the host: `PHONE_HOST= scripts/phone.py state`.

- Run `scripts/phone.py state` before anything else. Its `top` and `presented` say what is on screen. "Connection
  reset" while the app runs means that the phone is locked or Spotify is not in front.
- After two failed lookups of a settings page or a view, ask the user to open it instead of probing further.
- `scroll` only sets the list's offset, which does not trigger what follows a finger, like the tab bar's minimize. Use
  `swipe` with a duration for that.
- `scripts/phone.py previous` goes back a track. The help does not list it.
- If `play` answers ok and nothing plays (seen on Spotify 9.2.4), open the player and
  `scripts/phone.py tap --id SPTNowPlayingPlayButton`. With the player closed the id matches only hidden views.
- `sing` and `landscape` without a value turn the feature off.
- `pref --value` stores a whole number, so `0.2` becomes 0. Read the `now` it answers with.
- The redesign's lyrics line in the player follows Spotify's own lyrics switch. In the redesign it is **Lyrics Line** in
  the player's ⋯ menu, over Lyrics Source, with On or Off under it. With Vitrine's own Lyrics line setting off, and in the
  native look, it is Spotify's row "Lyrics • On" (in the redesign under More).
- Read a setting before a test changes it and put it back after: Vitrine's settings, the tab layout, shuffle (three
  states on a playlist page), repeat, saved songs, Spotify's lyrics switch.

## Simulator

`SG_DRIVER=1 scripts/sim-build.sh <decrypted.ipa>` runs Spotify with the tweak in a simulator of its own, for a second
Spotify version and for layout checks that need no phone. The header of the script lists its options (device, port,
volume, no launch). It prints the commands for the log, a screenshot and the driver: `PHONE_PORT=8086 scripts/phone.py state`.

- It cannot show the volume slider, haptics, the Live Activity or the Neural Engine. Those stay checks for the phone.
- It is silent on purpose: the simulator's volume is 0 (`SIM_VOLUME=60`) and the driver's `gain` is 0 from launch.
- Most hooks are installed at launch, so after a `pref` relaunch: `xcrun simctl terminate` and `launch`.
- It reads the flag table from its own IPA. If that is another version than the phone's, `make quick` stops until
  `make flags IPA=…` with the phone's IPA. A second worktree avoids that.
- Nothing plays, and the log shows `audio: Spotify connects mixer …` followed at once by `audio: output …
  disposed` with no `started` line between, and `dsp: Spotify's output renders 0 Hz`: the simulator lost its audio
  device. `xcrun simctl shutdown <udid>`, then `boot`, brings it back.
- Karaoke's voice model is too slow there. "In Spotify, on the simulator" in `harness/sing/README.md` runs Karaoke with a
  stand-in for the model.

## Screenshots

The driver's `screenshot` can come back blank, or without what another process draws. Take it from the system then
(Xcode 27; it needs no app in front, so check `state` first and take none while the user is in another app):

    xcrun devicectl device capture screenshot --device "$PHONE_UDID" --destination "$TMPDIR/shot.png"

With an older Xcode: `uvx pymobiledevice3 developer dvt screenshot --udid "$PHONE_UDID" "$TMPDIR/shot.png"` over USB.

A full-height image is hard to judge. Crop to the part in question and look at that:

    uv run -q --no-project --with pillow python -c "from PIL import Image; im=Image.open('$TMPDIR/shot.png'); w,h=im.size; im.crop((0,int(h*.8),w,h)).save('$TMPDIR/crop.png')"

Measure from the full-resolution PNG (3 px to the point on most iPhones) when the question is "a little off":

- Alignment: the first and last rows in a column band that have pixels brighter than a threshold give an
  element's vertical center. Compare the centers of two elements.
- Blur: the mean absolute difference between pixels 3 px apart, across a band of rows. A blurred header row read
  0.72 and a sharp one about 5.

## Log

- `scripts/phone.py log` holds only the latest lines of the current launch, and every relaunch starts it over. For
  anything across a relaunch or a lock, stream the log in the background: `scripts/dump-log.sh > out/spotifyglass.log`
  over USB, or this over the network while `sudo "$(which uvx)" pymobiledevice3 remote tunneld` runs (the user starts
  that):

      mkdir -p out
      uvx pymobiledevice3 syslog live --tunnel "$PHONE_UDID" -m '[spotifyglass]' >> out/spotifyglass.log 2>&1

  `scripts/phone.py` reads the token from that file, or from `PHONE_LOG`. `idevicesyslog -n` often cannot find the phone
  over Wi-Fi.
- Grep the file for the feature's log prefix (`lock lyrics:`, `sing:`, `redesign home:`). When a feature
  says nothing about why it did nothing, add one log line per track or per change and rebuild, rather than
  guessing. A line on a path that runs per event or per tick pushes every other line out and costs battery: log the
  first few of a launch, and cap or remove it before you commit.

## Crashes

When the driver stops answering and the app's process is gone (`xcrun devicectl device info processes
--device "$PHONE_UDID" | grep Spotify.app`), copy the crash reports off the phone:

    mkdir -p out/crash && idevicecrashreport -k -f Spotify out/crash

Every copied file gets the same modification time. Pick the newest by the timestamp in its name
(`Spotify-<date>-<time>.ips`), then print the faulting thread:

    python3 - out/crash/Spotify-<stamp>.ips <<'PY'
    import json, sys
    d = json.loads(open(sys.argv[1]).read().split('\n', 1)[1])
    print(d['captureTime'], d['exception'])
    images = d['usedImages']
    for f in d['threads'][d['faultingThread']]['frames'][:20]:
        print(images[f['imageIndex']].get('name'), f.get('symbol'), hex(f['imageOffset']))
    PY

Frames in `spotifyglass.dylib` carry symbols. Frames in `Spotify` carry only an offset: add `0x100000000` and
find the method with the nearest start address at or below it in that version's dump (`spotify-version-check` makes one).

## View tree

`scripts/phone.py tree` prints the visible screen's tree as indented text with frames, `hidden`, `a=` (alpha)
and `clips`. To see a view's ancestors, walk up by indentation:

    n=$(grep -n 'SGRBarText' tree.txt | head -1 | cut -d: -f1)
    awk -v n=$n 'NR<=n {match($0,/^ */); d[NR]=RLENGTH; l[NR]=$0} END{w=d[n]; for(i=n;i>0;i--) if(i==n||d[i]<w){print l[i]; w=d[i]}}' tree.txt

Capture the tree in the exact state being judged. A tree taken after another gesture describes a different
layout.

## Before blaming the code

- Spotify playing on another device through Connect (a laptop or speaker glyph on the bar) leaves the phone
  a remote. The lock screen's full-screen artwork and anything that needs local audio do nothing then.
- Karaoke's status "Held, too hot" means that it holds back on purpose. "As sung" means that it rests, because the vocals
  are at their full level: lower them for a test.
- A label `find` reports as shown can sit in a card collapsed to 0 pt. Check the cell's height in the tree before you call
  it visible.
- FLEX's toolbar can cover the top of the screen. The user closes it with its ✕.
- Say what the phone showed and what it did not. A build that compiled is not a check on the phone.
