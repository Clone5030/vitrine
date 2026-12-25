# Lyrics words check

`./build.sh` checks, on the Mac as a Mac Catalyst binary, with no simulator and no network, how a word one source
stars out is found in another source's lyrics (`Shared/LyricsSources/LyricsWordMatch.m`) and put in the lines shown
(`SGKaraokeLinesTakingWords` in `Shared/Lyrics/KaraokeTiming.m`). Every line in it is made up, with harmless words
starred out:

- each form of starred word the sources send (`gr**n`, `gre*n`, `g****`, `*****`, `****`, `****'s`), and the stars
  that hide nothing (a footnote, `*hums*`, `5 * 5`);
- a dash for the word (`–ed`, `–s`, `–'s`, `–,`, and beside those `–` and `(–`), with an en dash or a hyphen; and the
  dashes that are none (a pause, `I–`, `uh-huh`, a line of dialogue, `–and`, an em dash, `--`): a song with only those
  has no word to look for;
- a word that does not fit the letters or their number, that the other source stars out too, or that stands between
  other words, is refused;
- a repeated line takes the word of its own turn, by order and by time;
- a letter with its accent written apart, ß, a ligature, a full width letter and one outside the BMP each count as
  one letter, and a word with another number of letters than the starred one is refused;
- 40,000 random words of such letters (a fixed seed), starred out and cut into pieces anywhere: nothing but stars
  changes, and to nothing but the word;
- another song's words (`SGLyricsAreOtherSongs`, the made-up songs in `songs.h`): two songs are told apart, and starred,
  translated, romanised, traditional, cut, reordered, remixed and very short words are not taken for another song's;
- word times, joined pieces, backing vocals, the translation and the line's case stay;
- one source's words on another's timing (`SGLyricsJoinedLines`): one to three words that differ are replaced one for one, longer
  runs, another number of words, starred words and runs across two lines stay, and so does every time.

It prints `lyrics-words: all checks passed`, or `FAILED line N` with the check that failed. Which sources are asked,
and when, is checked by `../lyrics-walk/`.
