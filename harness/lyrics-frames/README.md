# Lyrics frames check

`./build.sh` checks on the Mac, as a Mac Catalyst binary with no simulator, that a sung line looks the same with the work
its resting words are spared (`trim` in `Shared/Lyrics/KaraokeLines.m`). A frame for every 41 ms of a line is drawn twice by Core Animation's
own renderer, as the code left it and with every word lit behind its mask, and the pixels are compared: at most 2 of 255
apart, which a layer drawn through a mask is rounded by. The lines are made up:

- words with a pause and a row break, held words that glow and wave, joined syllables, right to left, a backing row with
  a translation, furigana with a pronunciation, each sung through and then again from the start after a seek back;
- a line left early and late: its words fading, and sung again before they have faded.

A mask dropped while the glow or the end of the word is still behind it, a word shown too late, or a mask not put back
after a seek fails it, and so does a mask that lags the sweep by an animation of its own. It prints how many masks a frame has, and what setting and drawing a frame costs on this Mac.

`KARAOKE_LINES=/path/KaraokeLines.m ./build.sh` runs it on another version of the file, for a before and after.
It needs a GPU and the window server, so run it outside the Claude Code sandbox.
