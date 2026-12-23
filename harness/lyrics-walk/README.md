# Lyrics walk check

`./build.sh` checks, on the Mac as a Mac Catalyst binary, with no simulator and no network, the walk down
the sources' order (`Shared/LyricsSources/LyricsSources.m`) and a source picked for a track from the
redesigned player's ⋯ (`LyricsPick.m`, issue #67). Every source is answered by the check itself, by key:

- the walk stops at the order's first timed answer, which is nobody's pick;
- a pick keeps the source's answer as the track's, marked as the pick's, and shows it;
- a later walk, once the walk's answers have been forgotten (40 tracks), asks the pick first and keeps
  its lines as the pick's; with the pick's request failing, the pick stands and the walk's answer is kept
  as the order's, not the pick's, and the next walk asks the pick again; with the pick answering nothing,
  the pick is dropped;
- a pick made while a walk runs stands, and when that walk began on an earlier pick, Automatic puts back
  what the track showed before any pick and the next request walks the order again;
- with Prefer word-by-word timing, a timed imported LRC first in the order ends the walk (#111), and one below
  a source timed as finely does not;
- Automatic for a track whose record is gone (40 picks later) asks for the track again as on a first play,
  and never drops the lines shown for none.

- the saved lyrics (`LyricsCache.m`, the walk's answers written to disk), kept in a temporary folder made
  for the run:
  - a walk's answer is read back from its file with no source asked, with its credit;
  - "no lyrics", a pick and an answer found while a request failed are not saved, and a local file's id
    writes no file;
  - a file saved under another sources order is not read;
  - an imported LRC file wins over a saved file;
  - lyrics that are not timed word by word are asked for again once their file is 30 days old, and the saved
    ones are returned until the sources answer;
  - a read sets the file's access date and leaves its modification date, which is when it was fetched;
  - Fetch Lyrics Again deletes the file, the pick and the sources' kept answers;
  - 500 files are kept: of 501 saved, the one read longest ago is deleted.

- starred words (`LyricsWords.m`), with made-up lines:
  - the lyrics go out as they are, the words come in after them in the lines shown and in the page's text, and
    the other sources are asked in order only until every word is in; the credit and the timing stay;
  - the words are read back from the saved file with no source asked, and the file keeps its fetch date;
  - the switch puts the stars back and the words in again without asking, and with it off nothing is asked;
  - a word no source has is asked about once, also after a relaunch, and again a day later when a request failed;
  - an imported file is left as it is;
  - page text from another source than the lines gets the same words;
  - a pick and Automatic each have their own words, and a pick made while words are looked for ends the look.

`./build.sh` prints `lyrics-walk: all checks passed`, or `FAILED line N` with the check that failed. Run it
outside the Claude Code sandbox: the sandbox blocks the atomic file writes the saved lyrics use, and the
first saved-lyrics check then fails.

It does not cover the sources' own requests, what Spotify's request is answered with (LyricsHook.x, see
`../lyrics-reply/`), or the menu.
