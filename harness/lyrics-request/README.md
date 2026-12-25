# Lyrics request check

`./build.sh` counts, on the Mac as a Mac Catalyst binary, how often a song without lyrics is asked for. It runs
the tweak's own `Shared/Lyrics/KaraokeSource.x` with one reader of its lines at a time: `LockScreenLyrics.x`
(`line`), `LyricsArtwork.x` (`artwork`), and a stand-in that asks from inside `SGKaraokeLinesKeptNotification`
(`inside`), as `LiveActivity.x` and `LockScreenAddonLyrics.x` do. The player, the sources and Spotify's server are
the check's own, so nothing plays and nothing leaves the Mac.

With the sources having nothing and no request of Spotify's seen yet, it checks that:

- the song is asked for once, and by the two lock screen readers once more after 5 s;
- lines the sources have by that next look are shown;
- lines that come in between looks are shown at once;
- Spotify's first request has its server asked at once, and those lines are shown;
- with nothing from Spotify's server either, the song is asked for again after 10 s when a source could not say, and
  not when all were sure of none;
- plain text of the sources does not replace timed lines kept while they were out;
- a music video that nothing has lyrics for has its song's, with their times only when the two are as long;
- a song without lyrics is asked for again as everything is (`SGKaraokeAskAllAgain`) only once the sources let their
  "no lyrics" go;
- the song up next is asked for ahead once the song playing has played for 3 s and its own search is over, once, and
  not on Low Power Mode or after a skip;
- another name that the player gives the track playing is passed on to the sources, once, and stays when a list
  holds the track under the first name.

    THEOS=$HOME/theos ./build.sh

`SRC=<checkout>/tweak/Sources` builds another checkout instead, to see a check fail before its fix. It does not cover
the sources' own walk (`harness/lyrics-walk`), local files, or Pixie's saved lyrics.
