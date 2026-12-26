# Playlist harness

Spotify's playlist page mocked under its own class names and accessibility identifiers
(from `trees/clean/playlist/01.txt`), so `Redesigned/Playlist/` can be laid out and looked at
on the Mac without the phone.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl install booted build/PlaylistHarness.app
    xcrun simctl launch booted com.vojta.playlistharness
    xcrun simctl io booted screenshot shot.png

`build.sh` runs `logos.pl -c generator=internal` over the five `.x` files and links them with the
real `Core/` and `Redesigned/Kit/` sources; `stubs.m` stands in for the two hook files the harness
does not compile (`SGRAccent.x`, `SGRRepaint.x`).

Two seconds after launch the mock puts Spotify's own frames back on the column and the action row
and asks both for a layout pass, which is what the redesign's `SGRObserveLayout` watch has to survive.

The page opens mid load, with the cover smaller and the block higher than they settle at, so the
picture has to grow to its final height and then hold it. Then it plays the three states the header is ever in, with the frames Spotify sets in each
(`trees/continuous/1.txt`, `2.txt` and `4.txt`): at rest at 4 s, collapsed at 8 s, pulled down past the
top at 12 s (block moved down and grown, as on the phone). Each logs where the hero landed in the window; collapsed it belongs off the top of the
screen, not pinned to it. At 16 s it fades Spotify's cover square and color wash back in the way a
scroll does, with nothing laid out, and reports what the redesign's scroll pass made of them.
Back at rest the hero must be the height it had at 4 s: a hero that kept its pulled height is clipped by the plane and loses its dissolve.

What it does not cover: the real element framework's autolayout, and the flags `PlaylistField.x` forces.

`other` on the launch line makes it someone else's playlist (with both Add and Download, and a
description with an HTML entity); the header controller's view model is mocked from the device's values (2026-09-18).

`other late` opens it with no save in the row, the way a first open has it, and adds save at 2.5 s as an arranged
subview of HeaderActionsRow, which lays out nothing above the row. At 3 s the log says which library action `PlaylistHeader.x` shows — Add, Download, or Like;
the expected value is "Like" (the playlist is unsaved at this point). The scripted states from 4 s on lay the header out and change
which action is shown, so check the log before then.

`other saved` verifies separate Add and Download controls, one native action per tap, and no action after
Spotify disables its own download button. It also verifies that Add follows the saved state and remains
available when the header returns to its full layout (shuffle, Play, library controls in a row). Add
`plain-download` to run the same checks with a button whose download state is unavailable.

`mix` on the launch line builds a playlist Spotify makes (Indie Rock Mix), from `trees/continuous/4.txt`
(2026-09-20): no cover square anywhere, and in its place a `HeaderFullbleedCentralView` holding the picture,
the fade under it and Spotify's own 45pt title. Before any other pass it runs the one the page opens with,
where the block has no width yet and that view is the only child of the layout wide enough to be taken for
it — which is what used to conceal the picture for good and leave the hero black.

`liked` on the launch line builds the Liked Songs page in place of a playlist, from `trees/continuous/1.txt`
(2026-09-18), and runs none of the scripted states above. Spotify's page has no cover there: a 238pt header, the song
count in a stack of its own, the play button 80x48, and `LiquidGlass.gradientContainer`, which the mock fades in at 3 s as a
scroll does. The redesign adds a cover, so the mock's header is taller by the room `PlaylistLiked.x` asks for. In
the app that cover is by default the Liked Songs picture from Spotify's image server. The harness blocks every request,
so it always shows the gradient and heart that the redesign draws until the picture has come.

With `liked`, `-spotifyglass.redesign.liked.colors <n>` picks the cover's colors: 0 Spotify (the default), 1 Sunset, 2 Ocean,
3 Forest, 4 Berry, 5 Graphite, 6 from the accent color. With 6, `-spotifyglass.redesign.accent <n>` sets the accent, as
the decimal value of its RRGGBB hex. For a yellow accent, #FFD60A:

    xcrun simctl launch booted com.vojta.playlistharness liked -spotifyglass.redesign.liked.colors 6 -spotifyglass.redesign.accent 16766474

`liked change` opens on Spotify's colors and picks Ocean at 8 s. The cover, the page's color and the Play button's
glyph and label must all turn blue while the page stays open.

`settings` on the launch line shows the redesign's Library page of Mod Settings. Its Liked
Songs colors row has a card for each of the seven choices, more than fit, so the row scrolls sideways.

`download` on the launch line plays the download button's states instead of the header's (issue #65), from
`../download-mock.h`: Spotify's button drawn by Lottie with no image view, its state in its accessibility
identifier and in a mock of the Encore object behind it (`currentState`, `progress`), and shuffle's "on" dot.
None, waiting, downloading (held at 50%), downloaded, shuffle on, removed with shuffle off, error, each held a
few seconds and announced with a `[harness] state:` line to take a screenshot on. Nothing in it lays anything
out, as on the phone.

`rebuilt` on the launch line rebuilds the curation row at 4.5 s, before the ⋯ sheet opens at 5 s: the row the page
was handed leaves the window and a new one, in a cell the redesign never hears about, takes its place. The sheet's
log line has to read "Mix (rebuilt)" and the fired pill has to be "still on screen: yes". Before the sheet looked
again, it fired the old row's Mix ("still on screen: no").

`select` on the launch line gives the page Spotify 9.2.10's row of chips, a collection view that builds only the chips in
its width, with Select past the page's edge. The PASS lines: the sheet has a Select row, and it fires Spotify's chip once,
after the sheet has gone; the next sheet has the row checked, as the mode is on. With `-spotifyglass.redesign.playlist.glassChips 1` the chips stay on the page and the sheet
has no Select. Every other mode checks that too, as 9.1.90's row has no Select chip.

The extender paint line at 3 s also covers a recommendations heading mounted the way This Is playlists have it,
a plain UICollectionViewCell straight in the list: "plain heading a=0" once the list's pass has cleared it.

The owner's picture is an image view inside the creator button's facepile, filled at 1.5 s, after the header has
laid out. At 2.2 s the log line "owner picture" says where the redesign drew it: round, a line high, just before
the name, the two centered together. "none" means the late image was missed.

"whole page" lines, in every mode: just after launch the page is under the field's veil, below the pinned ⋯, and at
3 s there is "no veil". The redesign's own line says why it lifted (`log stream`, "page shown whole"): "its artwork
was read" for a playlist and a mix, "it has no artwork" for Liked Songs, a few tens of ms after its title.
