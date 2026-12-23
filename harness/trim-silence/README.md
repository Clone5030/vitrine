# Trim silence harness

`SGTrimSilence.m` run on the Mac, and `SpeedPitch.x`'s clock with it. Nothing plays aloud.

    THEOS=~/theos ./build.sh && build/trim-silence && build/clock

`build/trim-silence` plays three minutes of made-up speech with pauses of 0.25 to 3.5 s through the trimmer, at 44.1 and
48 kHz, in IO buffers of 1024, 4096, odd and 9001 frames, over digital silence, a studio, a noisy room, hum, and beds of
a pad, a piano and drums. A failed check exits 1. It checks that:

- no cut takes speech, and at least 300 ms of every pause stay
- a crossfade bends the sound no more than the same room noise does by itself (no clicks)
- the frame that plays is the one the held time says, after every buffer
- a music bed is left alone
- off, and on with nothing pulled ahead, the output is the source bit for bit; switched off halfway, the rest plays whole
- a seek drops what is held
- with Spotify's queue refilling at 2.4x, 1.2x and 1.02x, reading ahead never leaves a gap in what plays
- a render allocates and frees nothing and takes no lock (`calls.m` counts them in every library of the process, and is
  itself checked first); `build.sh` lists every function the trimmer can call

It ends with the cost of a render. With a recording as its argument it lists the cuts in that and writes what plays to
`build/trimmed.wav`. In true digital silence that list can be wrong, as one zero looks like another; the total is right.

`build/clock` runs `SpeedPitch.x` as a Catalyst tool against stand-ins for Spotify's mixer and its rare state reports, on
a clock of its own. `-[SPTPlayerState position]` has to be the place in the episode that played last, at the mod's speeds
and the episode's own, over a pause, a seek, a change of speed, the switch, and a move to another device.

Neither says whether Spotify's core keeps up with 2x in a pause, nor how the cuts sound in a real show.
