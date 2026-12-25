# Lyrics reply check

`./build.sh` (with `THEOS` set) checks, on the Mac as a Mac Catalyst binary, with no simulator, no Spotify and no
network, what Spotify's network delegate is handed for a lyrics request and when (`Shared/LyricsSources/LyricsHook.x`).
The hooks go on a stand-in for the delegate class, the check makes the tasks and the server's replies, and answers
every source itself, with made-up lines:

- lyrics with nothing starred out are answered as soon as the sources have answered;
- with a starred word, the mod's lyrics view gets the lines at once, and Spotify's page is answered once, with the word
  in it, when another source has given it: for Spotify's own 200, for a 404 (whose made-up 200 is as long as its body)
  and for the donor's 200;
- with that source slow, the page is answered with its stars 2 s after the server's reply, and the word still goes into
  the saved lyrics and the view when it comes;
- nothing more is waited for when the sources took that long themselves, when only the lines have a star and the page's
  text none, when the words are in already, or with Fill in censored words off;
- the view has Spotify's own timed lines as soon as its server has answered, and two songs of a slow evening are replayed in
  real time with the delays of a device log (made-up lines): when the view and the page get which lines is printed;
- with the sources slower than 3 s, Spotify's own timed lines go to its page and to the view as they are, and finer
  or equal ones the sources find later go to the view alone; Spotify's plain text waits for the sources, and a source
  picked meanwhile is the answer;
- another song's words from the first source: Spotify's page and the lyrics view get the next source's, and Spotify's own
  in between when the wrong ones were shown already;
- a request that ends or is canceled while its answer waits gets nothing after that.

It prints `lyrics-reply: all checks passed`, or `FAILED line N` with the check that failed.

It does not cover the card list, the forced `has_lyrics`, sending a request to the donor track, Spotify's own lines
weighed against the sources' (its 200 has one line here, or the whole song for another song's words), or Spotify itself: that its page and the line under
the cover show the answer has to be seen in the app.
