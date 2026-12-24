# Podcast chapter harness

`PodcastChapters.m` (Shared/Player) as the tweak compiles it, on the Mac, over replies built here in the shape of
Spotify's extended-metadata endpoint. `build.sh` builds and runs it. It checks the chapters read from display segments
and from timestamps in an episode's description, what is no chapter list (one segment as long as the episode, fewer than
three timestamps, times in running text), that a refused or broken reply counts as no answer rather than as no chapters,
that an episode is asked for once while a request is out, and that no title reaches the diagnostics.

    ./build.sh
