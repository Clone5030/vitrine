# Go back harness

`SGFollowing.m` (Shared/Player) as the tweak compiles it, on the Mac: how long the listener has settled into what plays
(pauses, songs that follow by themselves, a crossfade, skips), when an album counts as listened to, which taps end
something and get the offer to go back, and which place of an album is kept, for whom, how long and how many.

    ./build.sh

`SOURCE=<a copy with a rule broken> ./build.sh` shows that the checks see it. The player call itself (`SGPlace.m`) and the
hooks (`GoBack.x`) need Spotify.
