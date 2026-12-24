# Lyrics in Picture in Picture harness

This harness draws the Picture in Picture window's pictures on the Mac with the tweak's own
`SGLyricsPiPFrame.m`, and checks what they say and when the next one is due. Its lines are made up. Run it from
`harness/lyrics-pip/`:

    ./build.sh [cover.jpg]

Core Image gives no picture in a sandboxed shell, such as an agent's, and the cover background then comes out
plain. Run the commands here outside the sandbox.

Each check prints a line that starts with `ok` or `FAIL`. In a run that passes, the last line is `all passed`.
It checks the lines and texts of a scene, the times at which a picture changes, where the skip buttons land, and
that the words stand out from the background. It writes one PNG per shape and state to `build/`, and prints what
a backdrop, a line's layout and one step of a word cost on this Mac's CPU at 320, 720 and 1080 wide,
which says nothing about a phone.

## When it asks, closes and lays out

`logic/` runs the tweak's own `LyricsPiP.m` on the Mac, with a system window, a lock state, a player and lyrics of its
own. Nothing comes on screen and nothing plays, so it needs no simulator:

    logic/build.sh [lyrics | locks | held | video | steps]

`lyrics` counts how often a song without lyrics is asked for, and has a lost request made again. `locks` locks the
phone over Spotify and unlocks it to Spotify or to another app, with a window started from the menu and one the system
started. `held` counts the windows made while one is held ready over pauses, and has nothing run in a pause.
`steps` counts how often the look is read while words fill, checks that a change of what is shown is there at once, and
prints what a step costs on this Mac besides drawing.
`SRC=<path to another tweak/Sources>` runs the checks against that checkout, to see one fail before its fix.

## The window

`window/` is a small app for the simulator with the tweak's own `LyricsPiP.m` in the system's real window, over a
player, lyrics and settings of its own. It plays silence. An iPhone simulator has no Picture in Picture, so give it
the UDID of a booted iPad simulator:

    window/build.sh <udid> [pictures | buttons | leaving | landscape | covers | stay | held]

`pictures`, the default, takes about 75 seconds. It starts and stops the window, pauses, changes to songs without
lyrics, timed by the line and timed by the word, and counts the pictures given to the display layer: about 14 a second
while a word fills, none while paused. A picture given from inside giving a picture fails at once: that recursion
crashed Spotify on 2026-12-22. It also checks that a picture has as many pixels as the screen has under the
window: AVKit reports the window's width in points on the simulator (335 on a screen of two pixels a point).

`buttons` closes the window as its close button does, over a song that plays and one that is paused, and presses pause
and play. Closing must leave the song as it was.

`leaving` goes to Settings and back with the window up, which has to close it, posts what Notification Center does and
locks the phone over the app, which must not, and has the window start by itself. The lock is only SpringBoard's lock
state, set by the app. Locked, no pictures are drawn.

`landscape` starts the window from lyrics in a window over the app's, as the landscape player has them, and takes that
window away: the layer has to be in the app's own.

`covers` counts how often the window looks for a cover that never comes, and with the Black background.

`stay` leaves the window up for its buttons, or the simulator's, to be pressed by hand. `held` has one ready that starts
by itself.

Every run prints the sizes and calls that AVKit makes and what the player is told, each with the time since the one
before, and the ways in which AVKit calls back into the drawing from inside one of the window's own calls.
