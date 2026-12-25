# Lock screen motion harness

What the system's now playing is given as songs change with a moving lock screen artwork on.
`Shared/AnimatedArtwork/LockScreenMotion.x`, `SGMotionFollower.m` and `Shared/Player/NowPlayingExtras.x` run on the Mac as
a Mac Catalyst tool, over a made-up player, store and list of clips. No video is read or written, and nothing plays.

Every info the system gets is checked: a song's info never carries another song's clip. The cases are a next song made
ready, one that was not, two songs with one clip, two quick skips with the first answer late, a next song that changed
after it was made ready, the lock screen asking for a video while the next one is cut, going back, a song or ad with
no clip, two songs with one title, Spotify writing the last song's info afresh after a skip, an album's cover clip
under Every song, Moving artwork with lyrics, Low Power Mode and a hot phone. Skips are made in both orders: Spotify's
info before the player's state, and after it.

    THEOS=$HOME/theos ./build.sh

`SRC=<checkout>/tweak/Sources` builds another checkout instead, to see a bug before its fix.
