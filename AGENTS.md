# Vitrine

A Theos tweak (Objective-C + Logos) injected into the decrypted Spotify iOS app. The full guide is
`docs/tweaks.md`; read it before changing code.

## Two looks, never both

**Redesigned UI** (the first row of Mod Settings) picks one of two looks, read once at launch:

- **Native**: Spotify's own screens with the mod's tweaks on them (hide switches, glass header buttons,
  Home gradient, AMOLED switch, accent color...).
- **Redesigned**: the mod's own Liquid Glass look, from a clean sheet. It includes the glass tab bar,
  search field and now playing bar, the redesigned player and lyrics page with Apple Music style lyrics
  always on, a decluttered Home, Search's categories on tinted glass, a Library with one large title, the
  playlist, album and artist pages the way the Music app lays them out with one pinned ⋯ over each, black
  throughout, and its own accent color. No native tweak runs.

Anything that doesn't draw on Spotify's screens works the same under both: ads, privacy, lyrics
sources, gestures, blocked artists, flags, Vibrations, Speed and pitch, and the Live Activity. Those
last three were the redesign's until they moved to `Shared/`, so their keys lost the `.redesign.` and
`Core/SGPrefs.h`'s `SGMigrateKey` carries the old ones over at launch.

**The redesign is built for iOS 26.** It is Liquid Glass, which the system draws from 26 on and no older OS
can be given. `SGRedesignAvailable()` (`Core/SGUIMode.h`) says whether this OS has it. Below 26 the
redesign runs only after a warning that it is untested there (`SGKeyRedesignUntested`, stored by
`SGSetRedesignedUI` in `App/Pages.m`), and a launch with it that hangs (issue #37) is followed by one in
the native look with both switches off. The native look's floor is iOS 16.1, which is
the iOS version that Spotify 9.2.10 and 9.1.90 both require. Vitrine is made for Spotify 9.2.10, also supports 9.1.90,
and likely works on 9.2.0, 9.2.2, 9.2.4 and 9.2.6 (a supported version is one the mod is kept working on and that skips the
install warning). 9.1.90 is supported because Spotify changed parts of the app in 9.2.x
that the mod may not fully handle yet, so 9.1.90 is the version to fall back to. Spotify 9.1.78 and 9.1.88
are not supported or tested and get the install warning. The tweak keeps its code for 9.1.78, 9.1.88 and 9.1.90
(9.1.x class names, selectors and fallbacks, and the 9.1 side of each check of `SGSpotifyUses92Architecture()`, which
is YES on 9.2.0 and later), so 9.1.90 keeps working and a user who injects Vitrine into 9.1.78 or 9.1.88 may get a
working mod. Remove 9.1.x code only in a change made for that purpose, after checking with the `spotify-version-check` skill that
9.1.90 does not run it, and never in passing.
Spotify 9.2.10 is the daily test build. The install warning skips supported versions. A new version goes in one of the two lists
in `App/Onboarding/Onboarding.h` (`SGSpotifySupportedVersions`, `SGSpotifyLikelyWorksVersions`), and the warning's text
and About follow. The IPA build reads
Spotify's flag table from the IPA it builds, and again when the version changes.

## Where code goes (`tweak/Sources/`)

| Layer | What | Gate at the top of every `%ctor` |
|---|---|---|
| `Shared/` | behavior and data, either look | none |
| `Native/` | Spotify's screens tweaked | `if (!SGNativeUI()) return;` |
| `Redesigned/` | the redesign (`Kit/` + parts) | `if (!SGRedesignedUI()) return;` |
| `App/` | Mod Settings root and combined pages, About page, tour | none |
| `Core/`, `Settings/`, `Headers/`, `Diagnostics/` | infrastructure | none |

Rules:

- Imports run one way: `Core <- Settings <- Shared <- Native | Redesigned <- App`. Native and
  Redesigned never import each other.
- Change one look without touching the other. When both need the same thing, each side keeps its own
  copy under its own names (`SG…` native, `SGR…` redesign) and its own keys. Examples are the tab bar
  composition and editor, AMOLED and the accent color. Don't merge copies back into
  a shared file.
- A lower layer that needs something from a higher one gets it through a registry in `Core`
  (forced flags: `Core/SGFlagForce.h`) or a function declared low and defined high.
- Settings: each layer builds its own rows and sections. `App/Pages.m` and `App/ModSettings.x`
  decide what to show from `SGRedesignedUIStored()`, so native-only pages disappear in the redesign.
- Keys start with `spotifyglass.` (redesign-only ones with `spotifyglass.redesign.`). Switches are
  read live through the `Core/SGPrefs.m` memo, but Redesigned UI and any feature whose `%ctor` installs
  its hooks only when it is on take effect at the next launch.

## Rules and what enforces them

`make check` runs the checks below on any machine, `make check-harnesses` the harnesses that run on a Mac with Theos.
`scripts/check-harnesses.sh <folder>...` runs or builds those that a change touched, simulator apps too. Every build
runs the source checks first, and every pull request runs both. An error names what to use instead. Don't work around a check.

| Rule | Enforced by |
|---|---|
| Imports run one way between the layers | `scripts/check-layers.sh` |
| A `%ctor` in `Native/` or `Redesigned/` opens with its gate; no other load-time code there | `scripts/check-layers.sh` |
| Settings keys use the mod's prefixes | `scripts/check-layers.sh` |
| A setting that holds a list or a dictionary has its shape in `App/About/ImportShape.m`, or is this install's own (`SGPrefsKeyIsInstallState`) | `scripts/check-settings.py` |
| No main-queue observer of a notification another thread may post | `scripts/check-traps.sh` |
| A repeating timer has a tolerance | `scripts/check-traps.sh` |
| `alloc`/`init` through a cast `objc_msgSend` ends in `CFBridgingRelease` | `scripts/check-traps.sh` |
| No display link is capped at 60 Hz | `scripts/check-traps.sh` |
| A screen of the mod goes through `SGPresentDark` before it is presented | `scripts/check-traps.sh`; `SGPresentAfterMenu` and `SGShowNotice` do it themselves |
| The log names no file of the user's and prints no `NSError`: `SGErrorCode(error)` (`Core/SGLog.h`), a count or an extension. Share diagnostics hands the log on | `scripts/check-traps.sh`; `SGLog` takes the address of a local file (`spotify:local:…`) out of a line itself, and a song's title, artist or album goes through `SGLogName`, `SGTrackLogName` or `SGLyricsLogName`, which leave out a local file's |
| Text the user sees or VoiceOver speaks goes through `SGL` and has a line in every language table | `scripts/check-languages.py` and `scripts/check-mistakes.py`, for text written in a call or a property they know; not for text that comes through a variable or a function |
| An ivar is not read through a pointer that was weak and may be nil | `scripts/check-mistakes.py`, where no test of the pointer comes before in the block |
| What is laid out or found by x asks for the layout direction, for Arabic and Hebrew | `scripts/check-mistakes.py`, for a file that never asks; each frame, and a control's VoiceOver name and state: nothing |
| A repeating timer or a display link says why no event will do and what ends it: `// repeats: <why>; ends <when>` on the line before | `scripts/check-mistakes.py`; not for a `dispatch_after` that starts itself again |
| An SF Symbol that iOS 16.1 lacks is not asked for there, or `// symbol: <why>` stands on the line before | `scripts/check-mistakes.py` on a Mac, whose macOS lists the symbols; not for a name put together at run time |
| What is kept of one account's listening is kept with `SGAccount()` and listed in `accounts` (`SGPrefsKeyIsInstallState`) | `scripts/check-mistakes.py`, for the keys listed there |
| A fix to `ContextMenu.x` or `ContextMenuNative26.x`, or to the native `Album.x` or `Artist.x`, is in both | `scripts/check-change.py` warns, for functions of the same name; other copies: nothing |
| A name that the iOS 26 SDK lacks (GitHub builds with it) is declared in the file that uses it, behind its `@available` | `scripts/check-sdk.sh`, on a Mac with the macOS 26 SDK in its Command Line Tools; not for the Live Activity's extension. Else only the build job of a pull request |
| Nothing that may be nil goes where nil may not, such as a font descriptor or a dictionary's value | `scripts/check-nullable.py`, from the warnings of `check-sdk.sh` and of GitHub's build; not for a nil that goes through a local variable or a function of ours first, as neither says that it may be nil |
| A harness builds after a change to the sources it compiles | `scripts/check-harnesses.sh` |
| An alert after a file or photo picker waits for the picker: `SGShowNotice` or `SGPresentAfterMenu` | nothing |
| An answer that comes late is dropped when the song, page or account it was asked for is gone, and a failed request is not kept or shown as "nothing found" | `SGAsk` (`Core/SGAsked.h`) does both, for what its question names: ask through it, with `SGAccount()` in the question where the answer is the account's. Nothing for a request made without it |
| What saves only when Spotify ends or leaves the front saves at `SGWillRestartNotification` too (a restart from the settings sends neither), and has it on disk when its observer returns | `harness/restart/` for the files it builds |
| No pull request is merged while GitHub's newest finished check of one is red, unless its own has passed | `scripts/merge-gate.sh`, called by a script before it merges, and by a Claude Code hook (`.claude/hooks/merge-gate.py`) when an agent types the merge; the hook lets the third try of a merge through |
| Many cells are not hidden with a height of 0, since the list then builds them all at once: take them out of the data | nothing |

A deliberate exception to a rule of `check-traps.sh` says why in a comment on the line before:
`// posted on main: <who posts it>`, `// timer: exact (<why>)`, `// alloc: <why>`, `// display link: 60 Hz (<why>)`,
`// appearance: <why not dark>` or `// logged: <why it is safe>`. A timer that repeats says `// repeats:` as well, above that line.
The cases that were there before the rules of `scripts/check-mistakes.py` are in `scripts/known-mistakes.txt`, which only gets shorter: run the
script with `--fixed` after you correct one. `scripts/known-nullable.txt` is the same for `check-nullable.py`, a count for each file. A new exception is a maintainer's to agree to, and ends on a date: `// allowed <rule> until 2027-03-01: <why>, <who agreed>` at the end of the
line. The other rules have no exception. When a mistake happens a second time, add its rule here with a check that fails on it.

## Working on it

- Lossless (`Shared/Lossless/`, `SGLossless.h`; off unless `spotifyglass.lossless` is set): a local FLAC or ALAC of
  the same recording plays in place of Spotify's sound. The anchor comes from cross-correlating 4 s of Spotify's
  output with the file, never from Spotify's position reports, and every seek, skip, pause or route change drops it
  (`SGSourceEvents.x`). Spotify still streams its own copy, so the switch lowers its quality only while the next song
  has a file. Sources (providers, downloads) are a design only: `docs/lossless-sources.md`. Do not take Sing's
  `SGPlayerSetStage` slot. After audio edits, run the handoff harness (`harness/lossless/handoff-build.sh`).

- Build: `make install` (signs and pushes to the phone), `make quick` (a tweak-only change, in seconds), `make release` (IPA only). Tweak only:
  `env -u MAKELEVEL gmake -C tweak clean package`.
- Look at Spotify's views through recorded trees (`make session` records clean ones into
  `trees/clean/`) before hooking anything. Prove every class and selector against the tree or the binary.
- Device log: `make log` (`[spotifyglass]` lines).
- Before a test on a phone or a simulator, read `.claude/rules/device-testing.md`: test songs, taps in menus, the saved log.
- Releases: Release Please (`.github/workflows/release.yml`). Commit as `feat:` / `fix:` / `perf:` (they bump
  `version.txt` and fill `CHANGELOG.md`; `chore:`, `refactor:` and `docs:` stay out). Merging its
  release PR tags `vX.Y.Z` and builds the tweak to check it compiles; nothing is attached. Never edit `version.txt` by hand.
- A hook, timer or audio callback does no work while its feature is off, or while its setting has the value that
  changes nothing (speed at 1x, an equalizer band at 0 dB). Make that test the first line, before any string, lookup,
  lock or view walk. Hooks on `SPTPlayerState -position`, `SPTPlayerTrack -metadata`, `UISlider`, `UILabel`, layout
  passes, `steady_clock::now` and render callbacks run many times a second, so they also keep their result: the
  `-metadata` hook in `Shared/LyricsSources/LyricsHook.x` stores what it read on the track with the dictionary it read
  it from, and reads again only when `%orig` returns another dictionary. After adding such an early return to one
  hook, give the other hooks of the same Spotify class the same early return. To check one of these hooks, record
  the simulator twice with `xctrace record --template 'Time Profiler' --attach <pid>`: with the feature off, the
  hook's own frames should hold almost no samples; with it on, they should hold only the feature's work.
- A result kept on one of Spotify's objects is right only while Spotify replaces that object when something in it
  changes, and never changes it in place. Two hooks rely on this for the player state: `trackOf` in
  `Shared/Player/SpeedPitch.x` keeps the playing track's URI on the state with `objc_setAssociatedObject`, and the
  state hook in `Shared/AdBlock/RadioModes.m` keeps on each player the last state whose radio restrictions it
  read, so it reads them once for each state. Prove such a result on every Spotify
  version it ships to: add a temporary `NSLog` that also reads the value from Spotify again at each call and counts the calls
  where the two differ, play through several track changes, read the count with `make log`, then remove the
  `NSLog`. As of 2026-12-11 both were proved on Spotify 9.2.6 only; 9.2.4 is owed the same run.
- Per-frame writes and reads from the system also happen only when the value can have changed. An animation rounds its value to a step too
  small to see and skips the write when the rounded value is unchanged, so a view at rest is not written again:
  `floatAt:` in `Shared/Lyrics/KaraokeLines.m`, which lifts each lyric word a little as it is sung, moves it in
  steps of 1/8 pt. A list from a system service
  is read once and the object found in it is kept for a set time: the `Known` struct in
  `Shared/LiveActivity/LiveActivityBridge.swift` keeps the Live Activity for 10 s, so ActivityKit's list of activities is read at most once in 10 s.
- A hook on a class that every screen uses (`UICollectionView`, `CALayer`) runs for objects the feature has nothing
  to do with, even while the feature is on. After the feature-off test above, its next test is the cheapest one that
  rules those objects out. The `UICollectionView -layoutSubviews` hook in `App/ModSettings.x` places the Mod Settings
  row in Spotify's settings list: it compares the list's class with the class it recorded when it made the row, and
  returns for every other list. The `CALayer -setBackgroundColor:` hook in `Redesigned/Kit/SGRRepaint.x` undoes
  Spotify's paint on areas the redesign made transparent, and walks the superviews to learn whether the layer is in
  one. A fully clear color needs no undoing, so the hook returns for it before the walk.
- A block that follows a setting runs on every settings write in the app. Register it with `SGObservePrefs`
  (`Core/SGPrefs.h`), read the feature's setting on the posting thread, and dispatch to the main
  thread only when that setting has a new value, as in `Shared/AnimatedArtwork/LockScreenStar.x`.
- Write a setting only when the new value differs from the stored one. Every write posts
  `NSUserDefaultsDidChangeNotification` and empties the memo in `Core/SGPrefs.m` through which the mod's settings
  are read. `SGAutoEqOutputChanged` in `Shared/AudioEffects/AutoEq.m` stores the audio output's id only when the
  output changed.
- A repeating `NSTimer` gets a `tolerance` of 10% of its interval (0.1 s on a 1 s timer), so the system can fire it
  together with other timers. A repeating GCD timer gets at least 10% as the leeway of `dispatch_source_set_timer`.
  A short poll whose delay the user sees, and which ends on its own (the 0.1 s wait for a menu's rows in
  `Redesigned/ContextMenu/ContextMenu.x`), keeps exact timing and says so with `// timer: exact (<why>)` on the
  line before. A timer that only refreshes what is on screen returns at once while Spotify is in the background, as
  `tick` in `Settings/SGModPage.m` does.
- A walk over every view of a sheet or list tests classes with the cached helpers in `Core/SGViewTree.h`
  (`SGClassIs`, `SGClassEndsWith`, `SGClassNamed`), not `NSStringFromClass`, which builds a new string for each view
  on each pass: `clearFade` in `Redesigned/NowPlaying/ConnectGlass.x`. For one exact class, resolve it once with
  `NSClassFromString` before the walk and compare pointers, as `glassPills` in `QueueGlass.x` does.
- A file read into an in-memory cache from layout code is read at most once per launch. When the file is missing,
  the cache stays empty and each later layout would read the disk on the main thread again. `SGRDJDraw` in
  `Redesigned/Home/DJArtwork.x` reads the file only until it first starts the download; the download fills the
  cache before it writes the file, so no later read could find anything new.
- Work the user does not wait for runs at `QOS_CLASS_UTILITY` or lower. Keep `USER_INITIATED` and above for work
  whose result the user waits to see (the photo the player shows behind the cover, the measuring of karaoke lyric
  lines) and for audio and haptics that must land on the beat.
- Each layer mask, layer shadow without a `shadowPath`, and blur view costs an offscreen render pass on every
  frame in which it is on screen. A rectangle or rounded-rect clip uses `masksToBounds` with `cornerRadius`, not a
  mask layer, and a shadow on a shape the code knows gets a `shadowPath` that is set again when the bounds change.
  A gradient mask that fades content out has no cheaper form and is fine. The redesign's Liquid Glass is a blur the
  look needs; do not stack a second blur view under or over it.
- Work done only for a log line happens when what the line reports can have changed, not on every layout pass. The
  pinned ⋯ button in `Redesigned/ContextMenu/ContextMenu.x` hit-tests the window for its log line only when the
  button is added or its frame changes.
- When profiling with the `xctrace` recording above: relaunch after turning a feature on, since most hooks are
  installed at launch. Sampled times differ from one recording to the next, so to compare two versions of a code
  path, count its events (writes, list reads) for both with a temporary `NSLog` in the same build and the same
  recording. Time sampled under a hook while it waits in `%orig` or in Spotify's code is not the tweak's. The
  mute command of `scripts/phone.py` (`gain 0`; the script drives the app on the phone and on the simulator) makes the tweak's audio render
  callback scale every sample, so mute both recordings of a comparison or neither. Delete each `.trace` bundle
  (the folder given to `--output`) once it is read; they can reach 800 MB.
- Known traps: anything pushed onto Spotify's nav stack must conform to `SPTPageController`
  (`Settings/SGPage.m`). Setting `hidden` on views inside Spotify's `OverflowStackView` or its Encore
  stacks crashes, so use alpha. A `CADisplayLink` capped at 60 Hz drags the player's 120 Hz
  transitions down with it. Never observe a notification that other threads post (`NSUserDefaultsDidChangeNotification`,
  `AVAudioSessionRouteChangeNotification`) with `queue:NSOperationQueue.mainQueue`: the posting thread waits
  for main, and at launch main waits on Spotify's CoreThread, so Spotify hangs and is killed. Use `queue:nil`
  and `dispatch_async` to main. Glass takes the appearance it inherits, and outside Spotify's navigation
  stacks (the tab bar, the now playing bar, the player) that is the system's: set every pane of the
  mod's to `overrideUserInterfaceStyle = UIUserInterfaceStyleDark`, or it goes light in light mode. Present a
  controller of the mod's through `SGPresentDark` (`Core/SGGlass.h`): a sheet's glass is its presentation's, and the
  controller's own override does not reach it. ARC does not know that `init` consumes its receiver: calling
  `alloc`/`init` through a cast `objc_msgSend` over-releases when `init` returns another object, so do both on
  `void *` and hand the result to `CFBridgingRelease`. A Logos hook on an `init…` that returns another object
  returns it with `CFBridgingRetain`, or the app crashes at launch. `__weak` holds for the first pointer of a
  declaration only: in `__weak UIView *a = x, *b = y;` `b` is strong, which kept every album page opened, so declare
  each on a line of its own. iOS 26's scroll edge effect blurs any header
  that sits inside its own scroll view; hide that list's `topEdgeEffect` (`Redesigned/Player/PlayerScroll.x`).
