# Lyrics rows check

`./build.sh` checks on the Mac, as a Mac Catalyst binary with no simulator, how a line of the lyrics is broken into rows
(`breakRows` in `Shared/Lyrics/KaraokeLines.m`) and what a stored look reads as (`Redesigned/Lyrics/LyricsLook.m`). The lines are made up.

- Every way to break 400 random lines is tried: the rows are never more than the fewest there can be, and none holds one word
  alone where another break avoids it.
- Named lines: English, syllables, a word wider than the row, Japanese, Thai, Korean, Arabic, a second voice, a translation,
  Latin letters under the line, and a pronunciation wider than its row.
- Lines of two directions: English words in an Arabic or Hebrew line and the other way round, with numbers, dashes and
  syllables, and an Arabic line spelled out in Latin letters. A held Arabic word is never cut into letters.
- A line shown in Latin letters keeps the times of its own words.
- A line's height is the one the song was stacked with, and VoiceOver reads the texts without the breaks.
- A look never stored, and one stored as Apple Music's before it was 34 pt, read as Apple Music. Any other stored look, and
  30 pt and 24 pt set by hand since, stay as they are.
