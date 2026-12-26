# System menu harness

`Redesigned/ContextMenu/ContextMenu.x` and `Redesigned/Player/PlayerMenu.m` run for real against a mock of
Spotify's player ⋯ and its context menu sheet (`ContextMenu_InternalImpl.ContextMenuViewController` under its
class name, inside a navigation controller): 15 rows, each an Encore-style ListRow control whose identifier is
Spotify's item number and which acts on touch up inside, no `didSelect`, Sleep timer last and below the sheet's
fold, as on the phone. On the iOS 16 simulator the redesign runs as untested (`spotifyglass.redesign.untested`). Speed, pitch, reverb and Animated artwork are stubs that log.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl install <udid> build/SystemMenuHarness.app
    xcrun simctl launch --console-pty <udid> com.vitrine.systemmenuharness <scenario>

The header row is shaped like Spotify's (`trees/clean/player/01.txt`: a 402x48 row, the down arrow 48x48 at x 12
and the ⋯ 48x48 at the trailing edge), each button with a 44pt glass circle first among its subviews taking no
touches, as `PlayerHeader.x` left them until the ⋯ moved to the title row (`harness/player`'s `header`). The player's ⋯ is the mod's own pull-down button over Spotify's ⋯, and
a tap on it is a finger's touch (`../tabbar/touch.m`), down and up at its middle: UIKit opens the button's menu
on the touch down. (Until 2026-10-06 the harness tapped with `-performPrimaryAction`, which opens a button's menu
whether or not the button holds one yet, and so missed that a finger's touch on the mod's button, holding none
until asked, was taken and opened nothing: the phone's ⋯ did nothing.) Each run taps at 1 s and prints `PASS`
or `FAIL` lines, then `done`. A pick, or opening a submenu, goes through the menu view's own
selection (`_UIContextMenuView`'s `_handleSelectionForElement:`), the harness's only private call; the mod's own
lines (`SGLog`) go to the unified log.

Every scenario but `timing` and the songs' first checks the top level: the menu is on screen (within 1 s, the simulator's
first menu of a launch being slow), the mod's ⋯ takes touches, the quick row (Share, Add to Playlist, Add to
Queue), Speed, Pitch & Reverb, Sleep Timer, Customize Player and More are in it and none of Spotify's other rows are;
then that Spotify's ⋯ action ran once, from code, after the menu was up, that Speed and pitch was told the
sheet is the player's, and that the sheet is in the mod's window under the app's, unseen, with the menu still up.

- `arrow`: the mod's ⋯ sits exactly over Spotify's in the window, above its glass circle and glyph, with the ⋯'s
  label for VoiceOver; a finger on the down arrow runs Spotify's arrow action, reaches nothing of the mod's and
  opens no menu; a finger on the ⋯ then sends the mod's button its touch down and opens the menu, and the press
  (what `PlayerHeader.x`'s glyph dims by) holds while the menu is up and is let go as it ends.
- `timing`: ten taps, each closed again; logs the time from the touch down to the menu view in the hierarchy
  (UIKit presents it inside the touch's delivery, so 2 to 4 ms warm), and the median, best and worst of the last
  nine (the first pays for UIKit's menu classes loading).
- `rows`: More holds Go to radio, the grayed-out Lyrics and Sleep timer (below the sheet's fold), not the rows
  the quick row has; picking Go to radio taps Spotify's row and the sheet goes.
- `goto`, `gotoartist`: Spotify's rows for the song's album and artist (items 36 and 38, titled in another language) stand
  in the menu itself as Go to Album and Go to Artist from the first menu on, not a second time under More, and a pick taps
  Spotify's row. `gotoartists`: several artists' row opens a page, which comes up as a menu, and the next song's row does
  not offer the artists before. `gotonone`: a sheet without the two takes them out of the menu. `gotoold`: rows stored by
  a version that kept the two under More.
- `lyrics`: the sheet has Spotify's switch for lyrics (item 29 on, 28 off): Lyrics Line comes into the open menu with the rows, More
  leaves the row out, the next menu has Lyrics Line from the start, and picking it taps Spotify's row, once for
  each state.
- `karaoke`: Karaoke (stubbed as able to run) is in the menu, Off; a pick opens its panel
  (`harness/menu`'s `singpanel`) and switches nothing, and the next menu says On. `rows` checks that the menu has no Karaoke where it cannot run.
- `chapters`, `nochapters`: the first menu of an episode, its Sleep Timer submenu opened before Spotify has said
  whether it has chapters: the submenu is up at once, End of Chapter comes into it with the answer (3 s) and sets the
  timer, or, the answer failing, no row and no loading row is left.
- `loading`: the first menu ever, its rows 1.5 s late: More shows the system's loading row, then the rows come
  into the open More, and Go to radio fires.
- `stored`: a first menu reads and stores the rows and is closed with no pick (its sheet goes); a second menu's
  sheet holds its rows back: More shows the stored rows at once, a pick on them waits, and fires once the live
  rows come.
- `quick`: Add to Queue is picked at once; the rows come 1.2 s after the sheet, and the pick waits for them.
- `quicklate`: Add to Playlist is picked and the rows never come: after 4 s Spotify's sheet is shown.
- `podcast`: a sheet with no Add to playlist row: once its rows are in, the quick row drops Add to Playlist while
  the menu is up, and More holds Go to show.
- `close`: closing the menu with no pick takes the hidden sheet away within 1 s, and a second tap opens again.
- `again`: Go to radio is picked and the ⋯ touched again 0.7 s later, while the pick is still held: the menu opens and
  stays, and the next touch opens it too (UIKit's menu was taken for the picked row's page, after which nothing could
  be presented).
- `song`: two songs of an album, each an Encore ListRow with Spotify's ⋯ under their class names. Two fingers on both ask
  for the first one's sheet alone; its menu opens with its rows and lights its row. The second song's then opens at
  once on the stored rows, and Go to radio, picked before its own rows are in, waits for them and acts on that song.
- `songquick`: 40 taps on the two, 0.12 s apart: no sheet of Spotify's is left, and the next tap opens its song's menu;
  a pick made after a few more quick menus still reaches Spotify's row.
- `songdouble`: a second tap 0.1 to 0.4 s after the first, at the same place, where the menu now is: it picks no row.
- `songnever`: the rows never come: the row is lit while the menu waits, then Spotify's own sheet is shown.
- `credits`: View song credits presents a sheet of its own that is no menu and that is empty once it has been taken down:
  the first pick shows it with what it holds; closed, the hidden sheet goes and the mod's window is back under the app's.
- `creditslate`: the same with the card taken down first and the page 0.9 s later, as Spotify does on a busy phone: the
  page still has to be shown, though the card that held the menu's session is gone.
- `subpage`: the quick Share taps Spotify's Share, which pushes a page inside the sheet: the sheet is shown over
  the player, on that page; closed, the mod's window goes back under the app's.
- `sleep`: More's Sleep timer (item 51) is picked: the menu goes, Spotify's row is tapped on the hidden sheet, which
  pushes its options page (Encore list rows, no table) 0.3 s later, and the page's rows open as a menu of their own
  from the ⋯, under its heading, with Back; the sheet stays hidden, and picking 5 minutes taps it on the page, after
  which the page and the sheet go, unseen.
- `sleeppresent`: the same with Sleep timer presenting a context menu sheet of its own from the player, as on the
  phone: it goes up from the hidden sheet instead, hidden and taking no touches, and its table rows fill the menu.
- `sleepwrapped`: the same, with the sleep timer's sheet inside a container that puts it in only as it appears
  (NavigationUI_SheetImpl.ContainerViewController on the phone), and Spotify's card taken down before it, as on
  the phone: it is still kept hidden and fills the menu, which opens though the card is gone.
- `sleepback`: as `sleepwrapped`, then Back 4.5 s after the times came (past `kPageWait`, when nothing of the pick holds
  the menu's session): the menu opens again though Spotify's card is gone, from a fresh session that asks for a card of
  its own, and the timer's sheet goes.
- `pagepopup`: Voice language (item 0), a row the mod does not know, pushes a page: its rows open as a menu of their
  own, under its heading, with Back and the picked row checked, and the row is kept as one that opens a page; Back pops
  the page and opens the menu again; Voice language is then a submenu of the page's stored rows, opened at once, and
  German picked from it fires Voice language on the hidden sheet and German on the page it opens, and the stored rows
  have the check on German for the next menu.
- `sort`: a row of the mod's own in the sheet's header (as the playlist's Sort) is in More, checked as its control is selected, and fires.
- `modes`: Shuffle and Repeat for the buttons hidden on the player: 20 states of a mock player, what the menu's two rows
  say in each (neither for a shown button, what Spotify refuses, an episode, an ad or a DJ), and the commands a pick sends.
- `customize`: Customize Player, a row of the mod's own, runs once and the sheet goes. The sheet it opens is
  `harness/player`'s `customize`.
- `wrapped`: Spotify presents a controller of its own that puts the sheet in only as it appears
  (NavigationUI_SheetImpl.ContainerViewController on the phone); More and a pick work the same.
- `popover`: Spotify's sheet is a popover from its ⋯, as on an iPad and an open iPhone Duo: UIKit presents it in the window of
  its source, so it has to get one there in the mod's window, or the open menu has it refused; More and a pick work the same.
