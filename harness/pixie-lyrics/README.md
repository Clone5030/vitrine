# Pixie lyrics harness

`build.sh` builds `Shared/Pixie/OfflineLyrics.x` for the Mac with Pixie, the sources and Spotify's lyrics table standing in,
and checks the queue behind Pixie's Lyrics page:

- a song whose request fails is asked about again later, and one song is asked about at a time;
- after Cancel neither the songs that wait nor the one being asked about come back, though lyrics that still arrive are saved,
  and neither do saved songs asked about again because the sources changed;
- Cancel leaves a song that a download asked for itself, also with no network;
- a song whose lyrics could not be written is asked about again later;
- when what is saved could not be read, changed sources wait for the next read, and the table is not read over and over.

`store/main.swift` runs `OfflineLyricsStore.swift` itself on a table that cannot be opened.

    harness/pixie-lyrics/build.sh
