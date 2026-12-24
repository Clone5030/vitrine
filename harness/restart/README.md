# Restart harness

A restart from Vitrine's settings (`SGRestartSpotify`, `Core/SGPrefs.m`) ends the process itself, so iOS says neither that
Spotify ends nor that it leaves the front. `build.sh` builds `main.m` for the Mac with what saves at those moments, plays a
song of an album in it, lets it restart, and reads in a second process what is on disk:

- the song that played is in Listening stats (`ListeningStats.x`), also after a reset of all settings;
- the album's place is where it was left (`GoBack.x`);
- what Ad block stopped since its counts were last written is counted (`AdBlock.m`);
- a reset leaves nothing in the settings but its mark, though the same files save just before it.

Vitrine DJ, Privacy's counts and the parts of a song that Karaoke keeps save at the same notification and are not built here.

The reset is `main.m`'s own, as `AboutSettings.m` is not built here either.

    harness/restart/build.sh
