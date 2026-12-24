# Pixie lyrics harness

`build.sh` builds `Shared/Pixie/OfflineLyrics.x` for the Mac with Pixie, the sources and Spotify's lyrics table standing in,
and checks the queue behind Pixie's Lyrics page:

- a song whose request fails is asked about again later, and one song is asked about at a time;
- after Cancel neither the songs that wait nor the one being asked about come back, though lyrics that still arrive are saved,
  and neither do saved songs asked about again because the sources changed;
- Cancel leaves a song that a download asked for itself, also with no network.

    harness/pixie-lyrics/build.sh
