# Player harness

Spotify's full screen player mocked under its own class names and accessibility identifiers
(from `trees/clean/player/01.txt`), so the redesign's player can be laid out, animated and
looked at on the Mac without the phone.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl install <udid> build/PlayerHarness.app
    SIMCTL_CHILD_HARNESS_SCENARIO=artwork xcrun simctl launch --console-pty <udid> com.vojta.playerharness
    xcrun simctl io <udid> screenshot shot.png

Launch it on a simulator by UDID; it has a scene delegate (`../scene.m`), so the iOS 27 runtime runs it
too. `SRC=<another checkout>/tweak/Sources OUT=<dir> ./build.sh` builds it against other
sources, for example an older commit, to see a bug before its fix.

`build.sh` runs `logos.pl -c generator=internal` over `PlayerLyrics.x`, `PlayerArtwork.x`,
`PlayerControls.x`, `PlayerFooter.x`, `PlayerScroll.x`, `PlayerField.x`, `PlayerTitle.x`, `PlayerHeader.x` (the grabber
and the ⋯ of the title row, over a mocked `HeaderElementsUnit`) and the Kit's `SGRBridges.x`, and links them with
the real `Core/`, `Redesigned/Kit/`, `SGRKaraokeView`, `Settings/`, the Player page and the Visualizer (`PlayerVisualiser.m`, `SGRSpectrum.m`). `stubs.m` stands in for the hooks the harness
does not compile (the Kit's accent and repaint, the rest of the player, the lyrics store, the haptics,
Sing's mic) and plays a mock player: `SGRHarnessSetTrack` reports a track, with the image ids Spotify's
metadata carries, to every state observer. A song of ten timed lines plays on from launch. `main.m` also answers
for i.scdn.co through an `NSURLProtocol` handed to every session, so each picture the Kit fetches can
come late, out of order, or not at all.

`HARNESS_SCENARIO` picks what the harness does:

- `lyrics` (default) opens the lyrics at 2 s, closes them at 6 and opens them again at 10.
- `look` plays one track, then a track from another album at 8 s, whose picture reaches the screens
  0.4 s later. It shows the field, the moving background and its crossfade, and the footer row. At 3 s
  it logs whether touches on the lowered footer row (issue #54) still reach it.
- `artwork` is issue #58. Tracks change while the covers on screen lag behind (3.5 s late, past the
  Kit's last look), two skips come in a row with the older picture answering last, and one track plays
  offline. Each step checks by color that the Kit and the field show that track's picture, and the log
  ends with `artwork checks: n of 4 right -- PASS` or `FAIL`. Before the fix it read 1 of 4.
- `landscape` checks the landscape player, a window of its own that comes up over the player as the phone turns.
  Keep the simulator upright: the scenario turns the app itself. With the lyrics open the window has two states,
  the buttons up or, a few seconds after the last touch, the lines alone. In order: the window opens at 3 s,
  clear at first, then dark and fully drawn, every button with a label and 44 pt; the lyrics open; at 4 s a
  line's meanings (the app's own `MeaningSheet.m`) come up over them and must keep the buttons up; at 6 s the
  sheet's frame is logged; the sheet goes at 9 s and the lines rest alone; a pause at 14.5 s brings the buttons
  back and a resume at 15.5 s lets the lines rest again. In both states the sung line must stay at one height,
  the one logged after `want`. At 21.5 s the lyrics close. Then the progress bar is dragged, which must seek
  once, to where it was let go, and at 22.5 s VoiceOver's escape must take the window away and make the player's
  window the key window again. Each check logs `ok` or `WRONG`; there is no summary line.
- `queue` is the queue in the player (`queue.m`), over a made-up player with made-up songs. The queue button must open it
  in the cover's place, with what was queued first at the top and what played above; a song moved, removed, cleared,
  tapped and played on must leave the player's list as it should be, and the lyrics button must swap the two. Then a row is
  held: what its menu offers for a song to come, a played one, a file on the phone and a song without a name, and that each
  choice acts on the song it was opened on when the queue has moved on. `HARNESS_HOLD="Night Ferry"` leaves that row's menu
  open for a picture instead (`HARNESS_LIGHT=1` in light mode). The log ends with
  `queue checks: n of m right -- PASS` or `FAIL`, and the queue stays open for a picture. `HARNESS_QUEUE=empty` has
  nothing to come, launched with `-NSForceRightToLeftWritingDirection YES -AppleTextDirection YES` it is laid out right to left.
- `podcast` is that queue over an episode whose transcript is in the cover's place, with episodes in the list. It must open,
  with the thumbnail and the title where a song's stand, and give the transcript back. An episode has its show under its name
  and Go to Show in its menu, also one that Spotify gives as an address alone. The log ends as that of `queue` does.
- `autoplay` is the switch at the end of that queue's Autoplay heading, over a made-up product state: a tap writes Spotify's
  setting once, songs Spotify still has stay in the list, the heading stays without songs while the setting is off, a change
  from elsewhere is followed, a write that changes nothing or that the account does not take says so, and there is no switch
  without personalized recommendations, for an episode or before the account is known. The log ends as that of `queue` does.
  `HARNESS_AUTOPLAY=on`, `off`, `empty` or `full` leaves the list open for a picture instead.
- `scroll` moves the list up and down in code and logs whether it stayed at its top, then scrubs a mock of
  the progress bar's slider in code (issue #172): the list's pan off while it tracks, back at its end, at a
  cancel and when the slider leaves the window, and a pan that was off already left off. The log ends
  with `scrub checks: ... -- PASS` or `FAIL`.
- `cover` is issue #77. The cover is checked untouched first, then given Spotify's layout for a track with
  lyrics, a smaller cover over the lyric preview, and must take its room back as a centered square the
  Kit also reports. The log ends with `cover checks: n of 5 right -- PASS` or `FAIL`.
  The fifth is large text, where the cover is smaller than its tilt view from its first pass.
- `height` gives a music video's player, which Spotify makes only as high as its parts, twice with a song between, and
  checks that it takes the screen's height each time. The log ends with `height checks: n of 3 right`, PASS or FAIL.
- `video` is the player of a music video: no large cover, a small one before the title. Opening the lyrics must hide the
  video's band and the small cover, with the 72 pt thumbnail and the title where a song's stand, and closing them must
  bring both back. The log ends with `video checks: n of 4 right -- PASS` or `FAIL`.
- `late` opens the lyrics page while a song's lines are still being looked for: the button works, the page says so after a
  moment and keeps its controls, the lines take the words' place when they come, and the page closes when there are none.
  The log ends with `late checks: n of 10 right -- PASS` or `FAIL`.
- `voice` shows the DJ in the song's place and then the song again (`PlayerVoice.h`). Open lyrics must go for the DJ and come back with the song,
  also after two sentences and in landscape, and must stay closed after a touch on the player, after the player was closed, and under a sheet.
  The log ends with `voice checks: n of 8 right -- PASS` or `FAIL`.
- `immersive` opens the lyrics and waits past the rest: everything but the lines fades and they grow up and down, or,
  with `HARNESS_KEEP_TITLE=1` (Hide controls at Keep the title), only the bottom stack under the title row (progress
  bar, buttons, volume row, footer) fades and they grow down. A touch where the buttons were lands on the lines, the
  thumbnail takes its own only while it is shown, and a tap seeks only where the lines were with the controls up. Then
  the tap that wakes them (fired in code), a scroll that hides them again and the thumbnail, which closes the lyrics
  only once they are awake and leaves the footer's lyrics button the only one. Then,
  opened again, a sheet over the player keeps the controls up past the rest and they fade once it has
  gone, Sing's mic stays with the lines and takes its own touch, and a finger held on the player (its
  touch watcher driven in code) keeps the controls up until it lifts. The log ends with
  `immersive checks: n of 17 right -- PASS` or `FAIL`.
- `fill` is Cover shape at Full width, with covers made up in code: where the picture stands, its fade, that no player,
  blur or held field comes with it, and that it goes for the lyrics, an episode, a coarse or missing cover, a music video
  and a wide player, crosses over on a skip and stays over every background. `HARNESS_CANVAS_FILE` (any mp4) adds a song
  with a clip. The log ends with `fill checks: n of 38 right -- PASS` or `FAIL` (36 without the clip). For a picture: `still` with
  `HARNESS_SHAPE=2`, `HARNESS_COVER=busy`, `white` or `dark`, and `HARNESS_BACKGROUND`, an index.
- `badge` shows the hold's 2× badge on the cover by hand, holds again while it fades out and lets go.
  The log ends with `badge checks: n of 3 right -- PASS` or `FAIL`.

- `motion` is Animated artwork. The clip, `HARNESS_CANVAS_FILE` (any mp4, `harness/fluid-clip` writes one),
  is served as the track's Canvas before the player's background has laid out; then the background lays
  out, the lyrics open and close, the background is built again, and the ⋯ menu's switch goes off, on, and
  off with the player out of its window. Each step is checked (the clip on the field, the cover hidden, the
  poster under the video and the Fluid field held under it, the foot and the blur, the thumbnail, the clip
  and the cover crossing over half way through the switch). Then the song pauses and plays (the clip's rate
  0, then 1), a mock of Spotify's video unit attaches and detaches its video (the clip goes and comes back),
  a track comes with no Canvas and then again with one (the clip comes in late), and a skip to a track whose
  clip is in the store keeps the last clip until the new one is over it, the cover hidden throughout. The clip's
  dim is checked over the clip and 0.15 darker under the lyrics, with the rule at its ends; `HARNESS_DIM` is the
  dim the clip should get (`ffmpeg -f lavfi -i "color=c=white:s=360x640:d=4"` gives 0.54, black 0.10). Uninstall
  the app between clips, or the store answers with the last one. Then Low Power Mode, which the process is made
  to report (the simulator has none; Reduce Motion takes the same path), takes the clip away for the cover over
  Fluid and gives it back once off, and a track change with the app made to report the background takes the clip
  away at once, with no fade. The log ends with `motion checks: n of 25 right -- PASS` or `FAIL`.
  `HARNESS_CANVAS_FAILS=n` fails the first n requests for the clip on the way: with 1 the store tries again and
  every check passes, with 2 the clip never comes.
- `catalog` is Apple Music's catalog (`SGMotionCatalog.m`) behind a stub of its search: the names searched
  without their edition, an album search for "Midnights (3am Edition)" asking "Taylor Swift Midnights" and taking
  the edition of that same name before the standard album, then a 429 and the next album finding nothing at once
  with nothing asked. The log ends with `catalog checks: n of 5 right -- PASS` or `FAIL`.

- `styles` stores no player style and then Record, and counts the Player page's rows. Run it on an iPhone and on an iPad:
  the iPad has no style row, and a style stored there does not take the cover's rows away.
- `settings` opens the redesign's Player page (`PlayerSettings.m`, with the real `Settings/` framework) over the
  player at 3 s, with the clip of `motion` in. It checks the card leads the page with a
  swatch for each background in the row under it, every name whole, the Mini player section's rows are on the
  page, and then, as a tap on a card picks each in turn, that the card shows Animated (the clip, the sources and Low Data Mode's rows
  in), Fluid, Colors, Still, Visualizer (the hills over Fluid held still) and Animated again, with a note for
  each, the Standard player style's card drawn again and the header the same height throughout. The log ends with `settings checks: n of 8 right -- PASS` or
  `FAIL`.
- `taps` taps five of the Background row's swatches with a finger's touches and follows the green ring on every frame:
  it stays within 1 pt of its place in the row and on its picture. The log ends with `taps checks: n of 5 right -- PASS` or
  `FAIL`; with the cards placed by their frame it read 0 of 5, the ring 2.3 pt up for half a second after each tap.
- `preview` opens the Player page with the background Still at launch, so the player looks up no clip, and picks
  Animated on it. The card looks the track's clip up itself: nothing is asked for before the page or while Still
  shows, the card is Fluid while the clip comes (`HARNESS_CANVAS_DELAY`, 2 s), then the clip is in it with its
  poster and the field held, the player behind the page has it too, and the file in the store, where `SGMotionFile` finds
  it without asking the server again. Fluid and then Animated again bring it back at once. The clip's address is
  the run's own, so the store never has it from a run before. The log ends with
  `preview checks: n of 7 right -- PASS` or `FAIL`; on the sources before the fix it read 5 of 7.
- `indicator` counts the volume rows' own volume views that are shown, which keep iOS's volume indicator away: one while a row
  can be seen, none with the lyrics alone, in the landscape player's lyrics or under a style without the row. For an iPhone: the
  wide landscape player keeps its controls beside the lines. The log ends with `indicator checks: n of 10 right -- PASS` or `FAIL`.
||||||| 8941535e0
- `volume` drags the volume row in code and reads the taps it asks for: the progress bar's grab, tick at each tenth, end, the
  volume's own tap at full, and release, none at the song's chorus, and none when the volume moves without a finger. It never moves the simulator's
  volume. The log ends with `volume checks: n of 11 right -- PASS` or `FAIL`.
- `turnedtitle` touches the landscape player's title and artist: a tap fires the upright one's own, a swipe skips, and a drag
  down, on the progress bar or on the volume does neither. The player is a mock. The log ends with
  `turnedtitle checks: n of 20 right -- PASS` or `FAIL`. Not checked: Reduce Motion and right to left.
- `next` begins songs whose lines are kept already, while the player itself still names the song before, and looks at
  the lines of a player style (`Theme/SkinView.m`), the player's own line (`SGRLyricLine.m`) and at whether there are lyrics to open. The log ends with
  `next checks: n of 4 right -- PASS` or `FAIL`.
- `retro` puts Classic Amp, Media 9 and Media 11 up with made up lyrics lines: the line too long for its place scrolls, the
  others stand still at the same size, and a song without lines dims the Lyrics button. A visualization with no
  sound to draw rests. `HARNESS_STYLE` (`SGRSkinAmp`,
  `SGRSkinMedia9`, `SGRSkinMedia11`) is the one in front for a picture in the first 12 seconds. The log ends with
  `retro checks: n of 13 right -- PASS` or `FAIL`.
- `switch` turns Spotify's own switch for lyrics in the player off and on (the bool its "Hide lyrics" chip writes) and
  follows the line over the progress bar on every frame (`PlayerLyricLine.x`): it fades out and in, stays away on the next
  song and sideways, the title never moves, and the lyrics button keeps its lyrics. At a change of line the
  two are never seen together. The log ends with `switch checks: n of 10 right -- PASS` or `FAIL`; with
  `HARNESS_SWITCH=off` it launches with the switch off, `3 of 3`.
- `styled` opens and closes the lyrics as if a player style (`Theme/PlayerSkin.x`, a stub here) were on, and looks 60
  times a second: the thumbnail and the lines fade at one size and the title is never between its two places. The log
  ends with `styled checks: n of 2 right -- PASS` or `FAIL`; `HARNESS_STYLED=0` is the Standard player, which fails both.
- `customize` opens Customize Player as the ⋯ menu does. The sheet starts under the cover's room; its rows are the ones
  that change what is up (the cover, a style, the lyrics), as each comes and goes under it; Square and 80 % are on the
  cover at once and still there after the lyrics; Photo with none picked changes the background only once one is. The log
  ends with `customize checks: n of 10 right -- PASS` or `FAIL`.
- `card` plays nothing and opens the Player page at 1 s, then logs the card's title, artist and cover size: with
  no track ever played, Not Playing over the accent's gradient; with `HARNESS_LAST=1`, a last track played with a
  long title (gliding), its cover from the picture server and a Canvas of the run's own (`HARNESS_CANVAS_FILE`).
  `HARNESS_BACKGROUND` is the background's index, Fluid if unset. For screenshots: 2026-10-06 on an iPhone 17 Pro,
  iOS 27.0, the card read Not Playing over a dim green field, and Holocene with its cover over Fluid.
- `visualiser` plays the Visualizer background, fed by `stubs.m`'s stand-in for the audio effects' reader: a song
  of its own at 120 beats a minute, handed over in buffers of 1024 at 48 kHz. It checks the hills stand on the
  Fluid field held still with the reader on and the link at up to 60 fps, blur behind the lyrics with the link at
  30, settle and stop with the reader off on a pause, come back on play, and go and come back through the ⋯
  menu's switch to Fluid and back. The log ends with `visualizer checks: n of 7 right -- PASS` or `FAIL`.

- `header` is the grabber and the ⋯ of the title row (`PlayerHeader.x`), by a finger's taps (`../tabbar/touch.m`). It
  checks that Spotify's arrow and ⋯ are at alpha 0 and not hidden, that the grabber takes a touch 44 pt high on a view
  that is no control and leaves the name under it alone, that its tap and VoiceOver's escape press the arrow and the ⋯
  presses Spotify's, that title, add and ⋯ stand clear of each other, closed, with the lyrics open and without an add
  button, that a faded header takes no touch, and that both keep their places when Spotify puts the header back on top
  and lays the title row out at another width. The log ends with `header checks: n of 16 right -- PASS` or `FAIL`.
  The menu's own button over the ⋯ is `harness/system-menu`'s.
- `dj`, with `HARNESS_DJ=1` and a `HARNESS_REASON`, is the DJ's name in the header (`Shared/VitrineDJ/DJLabels.x`, moved by `PlayerHeader.x`). It checks one line,
  level with the ordinary name and in the middle with its mark, the mark before the name in a right to left launch, the reason for
  VoiceOver, where a finger reaches it and that a tap at its lower edge opens the menu. The log ends with
  `dj checks: n of 9 right -- PASS` or `FAIL`, 8 in the native look (`-spotifyglass.redesign 0` after the bundle's name).
- `refuse`, with `HARNESS_DJ=1`, is the DJ's X in the title row (`PlayerHeader.x`). It checks its place between the title and the add
  button, that the title ends before it, its 44 pt of touch and a tap, closed and with the lyrics open, and that it goes and the title
  gets its room back on a song the listener asked for. Launch it with `-AppleTextDirection YES -NSForceRightToLeftWritingDirection YES`
  for right to left. `HARNESS_PLAIN=1` is Save button's No circle, `HARNESS_STAR=1` its Star, and `HARNESS_ASKED=1` a song that was asked for, in every scenario.
  The log ends with `refuse checks: n of 12 right -- PASS` or `FAIL`.
- `device` is Device name (`PlayerDeviceName.m`), the name under the footer's device button. The audio session reports made-up
  Bluetooth headphones: nothing while the switch is off, the name in its place with the row's glyphs unmoved, its touches and a tap, one too
  long, and none for the phone's own speaker. The log ends with `device checks: n of 13 right -- PASS` or `FAIL`.
  `HARNESS_ROUTE=<name>` turns the switch on over headphones of that name in every other scenario, and
  `HARNESS_STYLE=SGRSkinHandheld` or `SGRSkinWater` lays that player style over the player.
- `still` does nothing to the player, for a picture of it. `HARNESS_TOP` is where the header begins (59 on an iPhone 15 Pro, 62 if unset),
  `HARNESS_SONG`, `HARNESS_BY` and `HARNESS_NAME` the title, the artist and what plays (Spotify writes "Queue" or nothing over the DJ's songs), `HARNESS_REASON` why the DJ picked the set,
  `HARNESS_COVER=light` a light cover and `HARNESS_LYRICS=0` a song without lyrics. They work in every scenario.
- `title` is the title's and the artist's type (`PlayerTitle.x`) over a mock of Encore's marquee label, which writes a new
  text in a font of its own only when it is asked for its height or laid out. It checks SF 20 semibold and regular with
  the labels as wide as that type, again after a new song, a higher
  line for Thai marks, the artist's color over black and over a red cover, 17 and
  15 pt beside the lyrics' cover, with a badge and right to left, and full size again after. An explicit badge stands after
  the title, short or too long, and is left to Spotify beside a Jam's. The log ends with
  `title checks: n of 18 right -- PASS` or `FAIL`.
- `rows` puts a stack like Spotify's bottom one in a player of 440 x 956 and of 375 x 667 (`PlayerRows.m`): its content
  ends 32 points from the sides, the title goes 70 to 74 points up on the first (what the sung line leaves) and nowhere on the second, and a second pass
  changes nothing. Then it pauses and plays the song and samples the cover: no bounce on the way down to 0.73, a tenth
  too far on the way back, the shadow with it. The log ends with `rows checks: n of 8 right -- PASS` or `FAIL`.

- `seek` is the tap around the progress bar (`PlayerControls.x`): a mock slider with Spotify's identifier and
  the two times beside it. It checks that a tap counts below the bar and up to 12 pt past its ends, not on the
  thumb or the times, that the ends of the thumb's travel are the song's start and end, that a tap is played
  to the slider as touch down, value changed and touch up with the slider still tracking, that a drag nobody
  seeks for is seeked directly after a second, and that the slider lets go once the position is there. The
  log ends with `seek checks: n of 9 right -- PASS` or `FAIL`.

`HARNESS_VOLUME=0` leaves out the volume row that the phone has and the tree does not.

A screen recording is the way to see a move:

    xcrun simctl io <udid> recordVideo -f run.mp4      # ^C to stop
    ffmpeg -ss 7.4 -t 2.2 -i run.mp4 -vf "fps=5,scale=180:-1,tile=11x1" -frames:v 1 strip.png

It also lays every unit out once a second, which is what the transforms on Spotify's title row and the
narrowed marquee labels have to survive.

What it does not cover: the real element framework's autolayout, Spotify's own scrolled layout, the
player's open and close transition, and Spotify's real image loading.
