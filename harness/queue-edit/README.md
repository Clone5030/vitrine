# Edits of the queue lose no song

`SGQueueEdit.m`, as the tweak compiles it, over a made-up player: a list, and a list of answers it holds back until the
check lets them go. Checked: which part a track is in, with `spotify:delimiter` and what is behind it; keys of a song that
is there more than once; remove, clear and move, inside a part and across parts; a song added, or the song changed, between
the screen and the write (nothing is written and the new queue is shown); songs added behind the ones shown (kept);
two edits in a row; Move to Top; a song added between edits, or with edits around it that are dropped; a refusal, a report of the old queue right after the write, and a player that never answers.

    ./build.sh
