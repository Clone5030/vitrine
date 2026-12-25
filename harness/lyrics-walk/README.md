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
- in Lyrics Source, a source whose request was lost or refused is told from one without the song, and is asked again;
- with Musixmatch's words on NetEase's timing, the two are asked together and joined at the place of the first in the order:
  a source above them wins, one of them off, silent, slow, failing, turned down or unlike the other leaves the walk as without
  the switch, a late one takes the shown lines' place only when it is timed finer, and a pick, an imported file and lyrics saved
  under the other setting are not joined (`settings.m` checks the switch's row);
- Automatic for a track whose record is gone (40 picks later) asks for the track again as on a first play,
  and never drops the lines shown for none.

- the first timed answer goes out while the walk asks on for words timed, once, and the walk's own answer replaces it: not
  lines that are not judged yet, plain text, or a picked source's;
- the song up next is asked for one source at a time and stands still before Musixmatch until it plays; a saved one asks nothing.

- a slow connection, with the walk's waits a tenth as long (`SGLyricsSecond`, set by `build.sh`):
  - with every source answering, one is asked at a time, in the order, and none after the first timed answer;
  - with the first or the first two hanging, the next is asked after its head start and its answer goes out, unsaved;
  - a source above that answers after the walk's end replaces the kept answer and the lines in the views when its
    lines are timed finer or there were none: not with lines timed the same or less finely, nothing, a failure or
    "instrumental", not over a pick made meanwhile or a newer walk, and not in the views over Spotify's finer lines;
    its page text alone is taken when there was none; who asked for the lyrics is still answered once;
  - a source above that answers just after one below still wins, unless its lines are timed less finely;
  - with all hanging the walk ends at its limit, and nothing is not kept as "no lyrics";
  - nor is it when the limit comes with a source out that was only just asked, or when a source below one still
    out says the song is instrumental;
  - a picked source that is out is waited for until it answers, fails or is dropped, and at most until 4 s after the
    walk began; then the order's answer goes out as the order's, and the pick is shown when it answers after all;
  - a failed request of one source does not make another's "nothing" uncertain.

- the saved lyrics (`LyricsCache.m`, the walk's answers written to disk), kept in a temporary folder made
  for the run:
  - a walk's answer is read back from its file with no source asked, with its credit;
  - a pick and an answer found while a request failed are not saved, and a local file's id writes no file;
  - "no lyrics" and an instrumental are saved in a folder of their own, and no source is asked for a week: not after a
    failed or refused request, not from a damaged file, one of another order or version or one asked for under other
    names, and not once the song is fetched again or the saved lyrics are deleted;
  - a file saved under another sources order is not read;
  - an imported LRC file wins over a saved file;
  - lyrics that are not timed word by word are asked for again once their file is 30 days old, and the saved
    ones are returned until the sources answer;
  - a read sets the file's access date and leaves its modification date, which is when it was fetched;
  - Fetch Lyrics Again deletes the file, the pick and the sources' kept answers;
  - 500 files are kept: of 501 saved, the one read longest ago is deleted.

- a track that plays under another name or length than it was asked for under:
  - it is asked for again and the lines that show are replaced; who waits for its first walk gets the second's;
  - names the player gives for a moment as the track starts are not asked under, and two names in turn are asked under
    three times at most;
  - an artist more or a second's difference changes nothing, nor does it with a source picked for the track;
  - saved lyrics asked for under the right names are used whatever the track was listed as;
  - with nothing under the new name, or a request that failed, the lyrics there were stand.

- lyrics found for a track once kept as having none take it off the ones without lyrics;
- while Spicy Lyrics refuses the key, a walk that asked it saves nothing, and the song is asked for again once the key works;
- a change of the translation language or of Prefer word-by-word timing drops the kept answers but the user's picks and
  "no lyrics", starts a walk under way over, and tells the lyrics page of the song playing alone;
- a change of the sources' order does the same and lets "no lyrics" go too, and deleting the saved lyrics leaves none of
  them in memory.

- starred words (`LyricsWords.m`), with made-up lines:
  - the lyrics go out as they are, the words come in after them in the lines shown and in the page's text, and
    the other sources are asked in order only until every word is in; the credit and the timing stay;
  - the words are read back from the saved file with no source asked, and the file keeps its fetch date;
  - the switch puts the stars back and the words in again without asking, and with it off nothing is asked;
  - a word no source has is asked about once, also after a relaunch, and again a day later when a request failed;
  - dashes that pause ask nothing, one that stands for a word asks as a star does, LRCLIB as the only source is asked for
    another of its copies, and a song saved before dashes were looked at is filled when it next plays;
  - a date to ask again after that an older matcher left does not hold back saved lyrics or a pick, expired or not: they
    are asked about once more, and kept when no source has the word;
  - an imported file is left as it is;
  - page text from another source than the lines gets the same words;
  - a pick and Automatic each have their own words, and a pick made while words are looked for ends the look;
- a source with another song's words: turned down when Spotify's are known, also after they were shown or saved, never
  when picked, and by two agreeing sources where Spotify has none. Two that agree also outweigh Spotify's words;
- the explicit version's words for a track that is not explicit: swapped for Spotify's in the lines, the page's text and the saved
  file, also after they were shown or saved, with no source asked; turned down when they cannot be. An explicit track, one with an
  unknown or wrong mark and a pick keep the source's words, and no star is filled with a strong word.

`./build.sh` prints `lyrics-walk: all checks passed`, or `FAILED line N` with the check that failed. Run it
outside the Claude Code sandbox: the sandbox blocks the atomic file writes the saved lyrics use, and the
first saved-lyrics check then fails.

It does not cover the sources' own requests, what Spotify's request is answered with (LyricsHook.x, see
`../lyrics-reply/`), or the menu.
