# Native player harness

The native look's player fixes on the simulator, without the phone: `Native/Player/PlayerScrub.x` and
`PlayerDeclutter.x`, and `Shared/Player/ProgressBarSteps.x`, run through `logos.pl -c generator=internal` over mocks under Spotify's class names,
linked with the real `Core/`.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl install <udid> build/NativePlayerHarness.app
    xcrun simctl launch <udid> com.vojta.nativeplayerharness
    xcrun simctl spawn <udid> log show --last 1m --style compact --predicate 'process == "NativePlayerHarness"' | grep harness

`SRC=<another checkout>/tweak/Sources OUT=<dir> ./build.sh` builds it against other sources, for example
main before the fixes, to see the checks fail.

It checks, a line each with `ok` or `WRONG`:

- the scrub (issue #172): the player list's pan off while a mock of the progress bar's slider tracks, back
  at its end, at a cancel and when the slider leaves the window, a pan off already left off, and a sideways
  list between the slider and the player's list left alone.
- the progress bar's steps: told the position 20 times a second it moves once a pixel, once a second in a long
  episode, and at once for a seek, a new song and a finger.
- the display link behind that bar: Spotify's handler runs once a pixel and at each new second of either time, so both
  times are right at every tick, and at once for a new state, a seek, a finger and no player.
  A bar with no window and no width gets each new second, and so does a link that moves no bar.
- the cover's room (issue #77): with Lyrics preview shown nothing moves; with it hidden the preview takes
  no room and the cover is the centered square of the view it sits in, again after a later pass of
  Spotify's; a small cover and a tilt view outside the player's cover cell are left alone.
- the footer: Connect, Share and Queue each gone at the first layout pass, where the unit lays out before
  its row has given the buttons a width. Each comes back, and goes again, at the next opening of the player
  after its switch was turned, which lays nothing out.

The log ends with `native player checks: n of 32 right -- PASS` or `FAIL`.

What it does not cover: Spotify's real Auto Layout in the cover cell, its open and close transition, and
a real touch on the slider.
