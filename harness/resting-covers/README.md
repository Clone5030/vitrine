# Resting covers harness

`build.sh` builds `Redesigned/Kit/SGRRestingCovers.m` and `Redesigned/Home/HomeMovingCovers.m` into `main.m` for the Mac,
with the catalog, the clips and the page standing in, and checks which album is asked about next:

- albums the catalog gives no answer for do not hold up the ones below them, and each has its turn again in a later rest;
- the artist read off a card of Home, also for an album named after its artist.

The lookup itself is checked in `harness/catalog/`. What a card of Spotify's looks like is seen only in Spotify.

    harness/resting-covers/build.sh
