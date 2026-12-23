# Furigana check

`./build.sh` checks the Lyrics page's Furigana on the Mac as a Mac Catalyst binary, with no simulator: which kana go over
which kanji (`Shared/Lyrics/Furigana.m`) and where they are drawn (`Shared/Lyrics/KaraokeLines.m`). Every line is made up.

- okurigana and kana inside a word stay bare, a counter is read without its digits, Latin text and lines of only kana
  get nothing, and a Chinese song gets nothing even with a の or a line of Japanese in it;
- a source's pronunciation decides a reading where it fits the line, however it spells particles and long vowels;
- kanji written with the code points of radicals are read, and shown, as the ordinary ones;
- lines without kanji keep their height, words keep their places, no reading leaves its line or covers another, a
  reading is shared out between words timed one by one and between rows, and VoiceOver's label is the line alone;
- a word wider than the row is cut between its letters into rows, with its time, color and reading shared out.

It leaves `build/furigana.png`, lines part way through being sung, to look at. The readings come from the Mac's own
tokenizer; the phone's can differ in a word.
