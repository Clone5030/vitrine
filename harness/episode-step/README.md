# Rewind after a pause, and the way back to where a sleep timer was set

`EpisodeStep.m`, `SleepTimer.m`, `SpotifySleepTimer.m` and `SGSponsorBlockSkipper.m` as the tweak compiles them, over one
player stood in for by `main.m`, whose clock can be moved on. Checked: the step by the length of the pause, once for a
pause, never before the start, none for a song, after a seek, on another device, with the switch off or where the episode
starts earlier by itself; songs in between; a restart (a second run of the program); that End of chapter keeps its chapter
and SponsorBlock neither takes the step for the listener's seek nor is sent back into a segment; and what the offer goes
back to after either timer. `offer/` runs `EpisodeOffer.x` beside a stand-in for the notice: it waits for the way back after
a stray tap, returns when another notice took its place, and is kept for the next episode when a song plays by then.

    ./build.sh
