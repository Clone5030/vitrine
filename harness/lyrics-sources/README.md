# Lyrics sources check

`./build.sh` checks, on the Mac as a Mac Catalyst binary, with no simulator and no network:

- the word splitting in `Shared/Lyrics/KaraokeTiming.m`: long Thai, Lao, Khmer and Burmese lines with no
  spaces come apart at the dictionary's words, the pieces make up the line exactly, and Latin, Chinese and
  Japanese lines split as before. The pieces are printed, so a script the system does not split shows;
- KuGou's KRC (`KuGou.m`, read by `SGLyricsPieceLines` in `NetEase.m`): packed here the way KuGou packs
  it, then unpacked and read, with the word times, the joining and the line ends checked;
- NetEase's yrc and Musixmatch's richsync (`Musixmatch.m`), whose pieces `SGKaraokePieceLine` in
  `KaraokeTiming.m` runs together into words, as the Lyricsfile's are: which pieces join, and where each
  word and line ends;
- the QQ Music and KuGou asks against made-up search replies: titles, singers and lengths that do not
  fit are passed over, the closest KuGou lengths are tried first and at most three, and QQ's LRC is read.
- which of LRCLIB's copies is taken (`LrcLib.m`), against a made-up server: a word timed one past the exact line timed one, in at
  most three requests, and none with another song's words;
- titles (`SongMatch.m`) against made-up NetEase, BiniLyrics and Unison records: the artist's other song as long as
  the track is passed over, one song under two ways of writing its title (guests, versions, accents, punctuation,
  traditional characters, a censored letter, a translated name) is taken, and another part of it is not;
- the credits a song opens and ends with, each form of them, and lines like them that are sung (`LyricsCredits.m`);
- a TTML's translation with "Any": in one of the iPhone's languages, else none, but for a file the listener chose;
- romanised titles both ways round against 40 or so pairs of other songs one letter apart, singers in another script or
  word order, and covers (`SGLyricsRecordFit`);
- LRCLIB's Lyricsfile (`Lyricsfile.m`): the spec's example and LRCLIB's own way of writing it read as word
  timed lines, segments run together into words, a file timed only by the line left to the LRC, a broken
  or unknown file refused whole, and the LRCLIB ask taking the words over the LRC and a record with words
  over a closer one without, passing over a search record that is not the track (another song, another
  artist), and counting a record's words only once its Lyricsfile reads. The ask reads a Lyricsfile off the
  main queue and answers on it, later than a record without one.
- LRCLIB's other copies of a song, asked for when the one shown has words dashed out: searched for without the album,
  one of the song and its length with no word dashed out taken.
- AMLL (`AMLL.m`, read by `SGTTML.m`): made-up TTML in AMLL's form read with its second voice, backing line,
  translation and romanization; lines past the track's end refused; a miss and a broken file remembered until
  forgotten; a slow server waited for, and a lost request, a 429 or a 503 asked again.
- PetitLyrics (`PetitLyrics.m`): its binary timing sheet read from made-up sheets and from the first three starts
  of a real one (as plain numbers), swapped and unswapped keys, a start past 65535 centiseconds, and sheets of
  another shape or cut short refused; its word timed XML read from a made-up document (letters run into words,
  Japanese characters joined, an empty time, other roots and a DOCTYPE refused); its word timed XML read from a made-up document (letters run into words,
  Japanese characters joined, an empty time, other roots and a DOCTYPE refused); and the ask against made-up replies: a song in another script taken by
  title and length, another title or length refused, and text kept untimed when its line count differs.

`./build.sh krc.json qq.json lrclib.json` also reads real replies saved from `lyrics.kugou.com/download`,
QQ's `GetPlayLyricInfo` and LRCLIB's `/api/get/<id>`, and prints how many lines each has; an LRCLIB record
must read as word timed exactly when it says `hasWordSync`. None are kept here, since they are real lyrics.

It does not cover the requests themselves, the order on the Lyrics page, or the lines on the lyrics view.
