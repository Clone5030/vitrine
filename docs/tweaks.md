# Working on the mod

## Layout

    tweak/                      the Theos project: Makefile, control, the bundle filter plist
    tweak/Sources/Core/         what every file builds on: logging, preferences, view-tree walking, glass panes, the
                                look this launch runs (SGUIMode.h), the forced-flag registry (SGFlagForce.h), C
                                functions Spotify imports hooked by rebinding its import slots (SGRebind.h), and the
                                translations of the settings pages (SGLanguage.h, Languages/)
    tweak/Sources/Headers/      reverse-engineered Spotify classes, one header each, only the selectors used
    tweak/Sources/Settings/     the Mod Settings framework: SGPage (a page on Spotify's stack), SGModPage (sections
                                of rows: switches, choices, picture cards, sliders, links, rows shown only while a choice
                                asks for them, and rows grayed out while the switch they wait on is off, a tap
                                on one nudging that switch, an ⓘ on some switches' rows that shows two
                                drawings of Spotify, with the setting off and with it on, a tap on one choosing it
                                (SGModRow.looks), a preview pinned over the rows), SGPageStyle (the system
                                Settings look), SGRestartBar (the bar that counts what waits for a restart), SGGlowSwitch
                                (and SGGlowRing, its rainbow, for other views; it goes round once as its page opens and as it is switched on),
                                SGMarquee (a title that scrolls round as iOS's do when it is too long, for every layer: two turns, then it rests at its start; "…" in Low Power Mode),
                                SGMotion.h (the switches that bring back motion a speed change took away)
    tweak/Sources/Shared/       what works the same with either look, see Layers below
    tweak/Sources/Native/       tweaks on Spotify's own screens, running only while Redesigned UI is off
    tweak/Sources/Redesigned/   the redesign, running only while Redesigned UI is on
    tweak/Sources/App/          what brings the layers together: Mod Settings' root and composed pages, the About page,
                                backup and signing, the welcome tour
    tweak/Sources/Diagnostics/  screen dumps, the tree server, the phone driver and the main thread hang sampler of FLEX builds
    extension/LiveActivity/     the Live Activity widget, a WidgetKit extension of its own
    extension/SafariLinks/      the Safari extension that opens Spotify links in the app, in --safari-links builds only
                                (docs/safari-links.md); build-safari-extension.sh builds it
    extension/AppGroups/        a dylib loaded by Spotify and its widget, Siri and notification extensions that moves
                                Spotify's App Groups and its extension-credentials keychain group into groups the
                                re-signed IPA has; without it the widget stays a placeholder and Siri asks to verify
    scripts/                    pipeline.sh (build + inject), build-extension.sh (the widget extension, without an
                                Xcode project), merge-appintents.py (the widget's intents into Spotify's), insert-dylib.py (a load command into
                                Spotify's extensions), install.sh (sign + install), find-ipa.sh (the IPA
                                the Makefile builds from), record-trees.py, record-session.py,
                                dump-log.sh, extract-flags.py, make-rhymes.py (Highlight rhymes' table, from the CMU
                                Pronouncing Dictionary), check.sh (every check below but Clover's and Pixie's, and the C tests: `make
                                check`), check-harnesses.sh (runs the harnesses that run on the Mac; --apps builds the simulator ones), check-layers.sh (the one-way imports between layers),
                                check-traps.sh (the known traps of AGENTS.md a script can see), check-clover.py (what
                                Clover looks up in the tweak is there; --clover builds only), check-pixie.py (the same for
                                Pixie; --pixie builds only), check-settings.py (each list
                                or dictionary setting has its place in an export), check-mistakes.py and check-change.py (mistakes made more than once), check-languages.py
                                (checks that the translation tables hold the same English lines), phone.py (the
                                phone driver's client, see Diagnostics); tests/, C tests of plain C code that build
                                without Theos or a Mac (scripts/tests/shim stands in for the Accelerate calls)
    trees/                      recorded view trees, one per screen; the input for every new hook. trees/clean/ holds
                                the numbered snapshots per screen of record-session.py, taken of Spotify as it came
    plist/                      Info.plist overrides merged into the app (turns UIDesignRequiresCompatibility off; the
                                Bonjour services are added to Spotify's own list by pipeline.sh)
    vendor/                     AutoFLEX deb; audio/, the third-party C of the audio effects (libbs2b, WDL's EEL2) and
                                the EEL2 parser of the mod's own, built by its own Makefile into a static library the
                                tweak links (its README names the upstream commits and the licenses); vitrine-pixie/ and clover/, the two
                                optional extras (docs/pixie.md, docs/clover.md)
    ipa/, out/                  decrypted Spotify IPA in, built IPAs out (both gitignored)

`tweak/Sources/Shared/Flags/SGFlagList.m` is generated from the IPA and gitignored, as are the
recorded trees: both are read out of Spotify's own binary and belong to whoever built them.

`scripts/pipeline.sh <decrypted.ipa> --pixie` adds the Pixie companion and its native patches.
The build first uses an exact executable profile when available. Otherwise it discovers candidates
from instruction patterns and related functions, validates their layouts and allocates executable
padding within branch range. It stops if a required match is missing or ambiguous. A match and a
successful build do not establish that Spotify's behavior works on that version; test it on device.
For discovered targets, queue-flag diagnostics, audio source-graph diagnostics and the test-only
provider lookup remain unavailable until their layouts are independently verified.
Pixie finds the tweak's functions by name, and `scripts/check-pixie.py` stops such a build when one is gone.
See [Pixie integration and version updates](pixie.md) for the build flow, runtime paths,
device checks and instructions for adapting a new Spotify build.

`scripts/pipeline.sh <decrypted.ipa> --clover` adds Clover's shader effects, a dylib of its own that finds the tweak's
functions, classes and ivars by name. `scripts/check-clover.py` stops such a build when a name it needs is gone, so a
rename in the player or the lyrics can fail it. See [Clover](clover.md).

`scripts/pipeline.sh <decrypted.ipa> --eevee-icons` adds EeveeSpotify's app icons, fetched during the build. See
[EeveeSpotify's app icons](eevee-icons.md).

`scripts/pipeline.sh <decrypted.ipa> --safari-links` adds a Safari extension that opens open.spotify.com links in the
app, and the `vitrine:` scheme it does that with. See [Safari links](safari-links.md).

## Layers

The mod has two looks, picked by Redesigned UI at the top of Mod Settings: Spotify's own screens with the mod's
tweaks on them, or the redesign, which starts from a clean sheet. What does not draw on Spotify's
screens works under both. So the sources are four layers, each a directory of features:

    Shared/       works the same with either look
    Native/       Spotify's own screens tweaked; every %ctor starts with `if (!SGNativeUI()) return;`
    Redesigned/   the redesign; every %ctor starts with `if (!SGRedesignedUI()) return;`
    App/          Mod Settings' root and the pages that combine the layers, the About page, the tour

One exception: the Redesigned %ctors that register forced flags call `SGRedesignForceFlags` before the gate,
because the settings rows need that list whichever look is on (Redesigned/Kit/SGRedesign.h). check-layers.sh
allows that form while no hook is installed before the gate.

`SGRedesignAvailable()` (Core/SGUIMode.h) says whether the OS has the redesign's material, iOS 26 and up:
it is Liquid Glass, and `UIGlassEffect` is the system's, so on an older OS the glass calls fall back to
Legacy Liquid Glass (Core/SGLegacyGlass.h, an approximation on private backdrop-layer API, while its switch
on the Appearance page is on and the device has that API; `SGUseLegacyGlass`) or else a plain blur, and the
redesign runs untested against an older UIKit (issue #37, an iOS 17 scene-update watchdog).
Below 26 the Redesigned UI switch stores `SGKeyRedesignUntested` instead, and turning it on shows what
the redesign risks there and restarts Spotify from the alert; the tour offers the redesign card too, Legacy
picked, with the same warning under the cards. `SGRedesignedUIStored()` answers YES below 26 only with
that key set. A launch with the redesign below 26 leaves a mark that the main queue takes off after 15 s
or as Spotify first leaves the front, so a launch that hung is followed by one in the native look, with both switches off. A prewarmed launch (`ActivePrewarm=1`) is watched only from the start of its run loop, since iOS may end it before that. The stored key
is left alone on iOS 26, so a phone that updates gets its redesign back.

The two looks never run together, so each hooks the same Spotify class in its own way, and a part of
the look is edited on its own side without touching the other: where both need the same thing, each
has its own copy (the tab bar's composition and its editor, the lyrics page's glass, the soft top edge,
AMOLED, the accent color), under its own names (SG… native, SGR… redesign) and its own keys. The imports run
one way, Core <- Settings <- Shared <- Native | Redesigned <- App, and `scripts/check-layers.sh`, run
by tweak/Makefile before every build, fails on any other import, whether in quotes or angle brackets or by a
path that climbs out of its layer. It also fails on a %ctor in Native/ or Redesigned/ that does not open with its gate (an
inverted gate or one only in a comment does not count), on load-time code there outside a gated %ctor (a C
constructor or a +load), and on a settings key outside the mod's prefixes. A layer below that needs something from one
above takes it through a registry in Core (forced flags, SGFlagForce.h) or a function declared low and
defined high (SGOpenModSettings).

A feature is a directory in its layer holding everything about one area of the app:

    <Feature>.h            the keys of its switches, and the functions other files may call
    <Something>.x          the hooks, one file per screen or mechanism, each ending in its own %ctor
    <Feature>Settings.m    its Mod Settings page, or its sections for the page of the part it changes, built from
                           the rows in Settings/SGModPage.h; App/Pages.m puts them on the page
    <Model>.m              plain Objective-C the hooks and the page share, where there is any

Shared:

    AdBlock/      EeveeSpotify's ad blocking: the ad and upsell services silenced (AdServices.x), ad components out of the
                  Hub JSON (AdHubs.x) and the feeds (Feeds.m, by the identifiers in a section and never its titles), Premium pop-ups dropped (AdPopups.x), and the responses
                  rewritten on the way in (AdNetwork.x, Premium.m over the protobuf walker in Protobuf.m; the account requests it
                  holds back go through while nobody is signed in and for 30 s after, checked by harness/ad-network/). The core's ad
                  config gets a valid answer with no ad slots, since the core asks again and again after an empty one, and the ad
                  tracking it saved to send again is dropped at launch. Crossfade and automix are switched on in the player core, the core and Settings both kept on the audio.crossfade
                  prefs rather than the account's Playback Settings, and crossfade's switch kept in step with its
                  slider (Crossfade.x). The same rewrite switches music videos on: the core plays them without its
                  Premium check and the player draws Switch to video (the chip on 9.1.78 on the Simulator, the
                  video itself on 9.2.4 on a phone).
                  With Spoof Premium on, RadioModes.m enables shuffle and repeat for radio/autoplay in either look:
                  only restrictions made entirely of radio, endless_context and autoplay are allowed.
                  Raw reason sets remain intact when Spotify copies its state. Positive radio evidence survives
                  empty optimistic updates only for the same playbackId/contextURI; explicit non-radio reasons revoke it. The matching
                  command's ESP request gets overrideRestrictions before the core receives it; other restrictions
                  and commands stay as Spotify supplied them. The hooks install together only when the expected
                  runtime signatures match. Checked by harness/radio-modes/; its README records device evidence.
    SponsorBlock/ skipping sponsored segments and filler in podcasts via the community API (sponsor.ajay.app),
                  observed through PlayerState.x and skipped via SPTPlayer/SGKaraokeSeek, with an undo toast
                  (SGSponsorBlockToast.m) and category settings. The banner is dimmed as the tab bar is over something bright
                  (SGKeepGlassReadable, Core/SGBackdropLuma.h, as the mod's notes are). While VoiceOver or Switch Control runs it
                  does not go by itself, and the Undo banner has the Skip prompt's close button then. The server is asked once an episode and launch. Its answer is saved
                  (SGCatalogStore.h, 30 days, per server and categories): the next play skips by it until the server has
                  answered, and when it cannot be reached, so an episode started online skips offline too. Ported from EeveeSpotify Reincarnated (GPL-3.0).
                  Submit and vote (`spotifyglass.sponsorblock.contribute`, off) adds a SponsorBlock sheet to the
                  player's ⋯ menu for episodes and a vote button to the banner (SGSponsorBlockEditor.m): mark
                  start and end, check each edge, confirm, send. Marking is off while an ad or another episode
                  plays. Drafts (`.drafts`) stay on the phone until sent or deleted and are drawn outlined on the
                  bar; an end past the episode's length is refused. While a submission is on its way the back button,
                  the back swipes and the sheet's swipe down wait, and no other page sends. Without an answer (a
                  network error, a timeout, a proxy's 502 or 504) it says that it is not known whether the segment
                  arrived, keeps the draft and loads the segments again. The sheet lists Skip, Mute and Whole
                  episode segments (it alone asks for `actionTypes`); the skipper and the player's bar get Skip only.
                  A private id is made at the first send or vote, is kept in the Keychain (service
                  `Vitrine.SponsorBlock`, one item per server origin) and is removed by Reset ID or Delete saved keys,
                  not by Reset all settings. A changed address asks before anything is sent, and no redirect is
                  followed. No export, import or diagnostics carries ids or drafts. Nothing is sent or retried on
                  its own. Requests are SGSponsorBlockContribute.m, checked by harness/sponsorblock/ against a local
                  mock; never test against a real server.
    PinOrder/     Hold a pinned item in Your Library and drag it to its place, in the list, the grid or the redesign's row of
                  covers, under either look and with no switch. The order is kept on the phone, by account, from the
                  first drag on (`spotifyglass.pinOrder`). Spotify has an order of its own on the account (PinRequest
                  and MovePinRequest in its core); Vitrine never changes it. The answers to `YourLibraryService`
                  `StreamAll` are put into the listener's order before Spotify reads them (SGPinOrder.m), so a row is
                  always the item it opens, and after a drag each list Spotify still listens to gets its last answer
                  again. A filtered list keeps the same order, and a pin moved in it goes beside the pin it was put
                  next to. A new pin goes first when Spotify has it above every pin the order knows, last otherwise;
                  a pin taken away is forgotten. The drag is UIKit's own through Spotify's drag and drop delegate
                  (PinOrder.x). A hold without a move still opens the ⋯ menu, at the same time as before. VoiceOver
                  has Move earlier and Move later on each pin. A settings export leaves the order out
    AlbumQueue/   With Spoof Premium on, adds Add to Queue to an album page's header menu when Spotify leaves
                  that row out, under either look. The Creative Work page's template.creativeWork.uri is read
                  by named Swift reflection and checked against the header's menu button; a track menu is
                  never inferred from the page it happens to be on. Native marks the header button just before
                  UIKit dispatches its registered touch-up or primary action (target/selector or UIAction);
                  the redesign marks the original button before its pinned mirror fires it. One marker is
                  consumed by one menu. Spotify's context resolver supplies the ordered track URIs, including
                  repeats, then SPTPlayerQueueWrapperImpl's queueMultipleTracks:loggingParams: submits them
                  with Spotify's own queue handling. Account attributes and restrictions are unchanged.
                  A missing page or malformed response fails before submission; paginated answers are
                  currently rejected rather than queueing part of an album. Checked by harness/album-queue/;
                  Spotify 9.1.90 simulator evidence and the remaining device checks are in its README.
    Privacy/      telemetry blocking and its counters, and the tracking taken off shared open.spotify.com links
                  (CleanLinks.x over the cleaner in CleanLinks.m). Keep Jam auto-invite off (JamInvites.x over
                  JamInvites.m, off by default): the server pushes each device's auto-invite state on
                  social-connect/v2/broadcast_status_update, and the app's Bluetooth and local network invitations
                  follow it. The push is changed from on to off, without its tokens, before Spotify parses it.
                  Nothing is written to the account, and a speaker that invites by itself is not covered
                  (harness/jam-invites)
    ArtistBlock/  blocked songs and tracks by blocked artists skipped as they start (ArtistSkip.x), at most 10 in a row, then
                  one plays; Block This Song in a song's menu (SongBlockMenu.x; the song is read off the menu's own rows,
                  SheetSong.swift), kept by URI and by ISRC (SGSpotifyISRC in Haptics/SpotifyISRC.m), so the
                  recording is blocked on every album; the lists and the Blocked artists & songs page under Player (harness/artist-block)
    Flags/        Spotify's remote-config flags: the provider hook, the generated table, the All flags page and the Labs page;
                  the provider pins 9.1.88's ios-reprise-liquid-glass-override.mode to default in both looks (after an All flags
                  override) and logs the server's own value once, as a force_disabled would take the glass off the redesign.
                  It also pins 9.1.90's ios-navigationui-tabbar-impl.is_liquid_glass_tab_bar_enabled off in both looks.
                  AIBadges.m: one switch on the Appearance page forces Spotify's own AI labels on (the "AI Persona" badge in
                  search, on the artist page and, from 9.1.88, on track rows; AI in a song's credits). Spotify decides who
                  gets one. The redesign's artist page shows it under the name (ArtistHeader.x).
    Gestures/     the double tap zones on the player: the grid, what each cell does (Like adds to Liked Songs, never removes), the recognizer (each look hooks it on)
                  Double tap and hold (TapActions.h): an action for a double tap and a hold on each tab and on the now
                  playing bar, none by default, stored by the tab's identity (TapActionStore.m, whose wait tells one tap
                  from two and is checked in harness/stock-tabs). A single tap waits 0.3 s only where a double tap is
                  set, and an action that does not apply (lyrics in the native look, Vitrine DJ while off) counts as none. The hold on Home stays Mod Settings. The now playing bar is hooked here (TapActions.x):
                  -didPerformTap waits, and Spotify's own hold (drag to resize) yields to ours. The tabs are each look's:
                  recognizers on Spotify's items in the native look, the bar's own selection and hold in the redesign's
                  two bars. VoiceOver gets each as an action of the element. Lyrics is offered by the redesign alone
                  (Redesigned/Player/PlayerLyricsTap.x)
    Lyrics/       the lyrics engine for the redesign's Apple Music style lyrics and the lock screen: lines read from
                  color-lyrics and the player's clock (KaraokeSource.x), words timed by estimate inside Spotify's line
                  times (KaraokeTiming.m, which splits Thai, Lao, Khmer and Burmese at the system's dictionary words), which line to name where two voices sing at once (the one that came in first,
                  for the lock screen and the Live Activity), a line in another alphabet in Latin letters, offline by Apple's
                  transforms, kanji read the Japanese way in a song with kana (Romanise.m; checked on the simulator by
                  harness/lyrics' -romanise), how a Japanese song's kanji read, for Furigana (Furigana.m; checked on the Mac by
                  harness/lyrics-furigana/), kanji that a source writes with a look-alike radical's code point put as the ordinary
                  ones as a word is made (SGKaraokeWord), the search for the words that rhyme, which the redesign's lyrics view colors when the
                  Lyrics page's Highlight rhymes is on (Rhymes.m: English lyrics, on the phone, from the table Rhymes.bin that
                  scripts/make-rhymes.py makes; checked on the Mac by harness/rhymes/), and the Lyrics page's parts. Lines are kept in time order
                  whatever order a source lists them in. The Lyrics page's General delay (Timing, 0 to 1000 ms, either look)
                  shows every line that much later than the song, for Bluetooth headphones: whatever times lines
                  against the position takes it off first (the redesign's lyrics view and its word sweep, the lock
                  screen's line and artwork, the Live Activity, the native look's lyrics page for local files), and a
                  tap on a line seeks to its start plus the delay. Delay for this output, set to Custom, gives the output that plays now one
                  of its own (LyricsDelay.m, spotifyglass.lyricsOutputDelays: the last 20, by the audio session port's
                  UID), which stands in for the General delay whenever that output plays; the others keep the general one. Which output
                  plays is what the audio effects follow (AutoEq.m). SGLyricsDelayDidChangeNotification wakes what sleeps
                  until the next line, so a change of output moves every surface at once. The redesigned player's ⋯, and a hold on its lyrics button, also have Lyrics Timing for the song
                  playing (±2 s in steps of 0.1 and 0.5 s, shown for timed lyrics only): that song's offset, added to the Delay
                  inside SGKaraokeDelayMs, so every reader above follows it; kept as track id -> ms for the last 300 songs
                  (KaraokeSource.x) and cached for the track playing. Karaoke's audio, the scrubber and the lyrics preview
                  are left alone. It is read at every use, so a change applies at once (checked by harness/lyrics' -check). With EeveeSpotify injected (SGEeveeSpotifyInjected), its lyrics
                  answer Spotify's requests and the mod's sources and its own requests stand aside. A timed line is
                  drawn by KaraokeLines (its words swept, glow and wave, backing row, pronunciation, Latin letters and
                  translation, the dots of a break) for both columns of lyrics there are, the redesign's lyrics page and
                  the lock screen's large cover in Vitrine Addon, which builds the file into MediaRemoteUI; the model
                  builds without the protobuf reader, whose bodies KaraokeBody.m reads. In the line being sung, only the word or two
                  the sweep is on are drawn through a mask: a word before it is hidden and one behind it has none, which
                  looks the same (checked against every word masked by harness/lyrics-frames/)
    LyricsSources/ the sources lyrics come from, asked in the order the Lyrics page puts them in and merged into the
                  best answer (LyricsSources.m, the list to drag built by SGSourcesPageMake in Settings/SGSourcesPage.m): Apple Music's TTML from
                  BiniLyrics.m (now lrc.red: first the TTML filed under Spotify's ISRC for the track, from
                  SGSpotifyISRC in Haptics/SpotifyISRC.m, else its search by name), Unison.m and
                  AMLL.m (the AMLL TTML DB's API, api.amll.dev, by Spotify's track id alone; a
                  small CC0 collection timed by the word, after BiniLyrics, which files most of the same songs; a miss is
                  kept for an hour, and lines running more than 4 s past the track are refused), all read by SGTTML.m,
                  which carries a second voice and the backing vocals, and in its head Apple's translation and its
                  pronunciation of a line, each keyed to the line by its itunes:key or lrc:key, the pronunciation
                  timed word by word (the translation taken in the Lyrics page's language, or with Any in one of the iPhone's, else none;
                  AMLL's are mostly Chinese. One that names no language is judged by its text, from 200 characters on or by its Chinese script, SGKaraokeDropForeignTranslations,
                  as are those of files saved before and Spicy Lyrics'); from a file made with AMLL's
                  TTML tool, the x-translation and x-roman spans inside a line as its translation and pronunciation,
                  never its sung text, and the <amll:meta> that name the song (SGTTMLLinesWithMeta); Musixmatch.m, matched by
                  Spotify's track id with an anonymous token, word timed where it has richsync; NetEase.m, word timing from yrc for what the others only line time; LrcLib.m, open and
                  keyless and timed by the line, by the word where a record carries a Lyricsfile (Lyricsfile.m reads its YAML), the floor under the rest; its search answers with whole songs, so only a record that is the track (SongMatch.m) can win. With Prefer word-by-word timing on,
                  a line timed exact copy is followed by a search for a word timed one, by title, artist and album together and then by
                  the names without the album; near copies are ranked by timing, no starred words, length and the words most copies share. SpicyLyrics.m, Spicy Lyrics' Developer Platform
                  by track id on the user's own publishable key (Keychain), syllable timed where it has a sync, with
                  its pronunciations and translations; its credit, which its terms require, shows whatever Show source
                  says and opens the uploader's and maker's pages from a tap (both looks), its answers and misses are
                  kept per track, a rate limit is waited out and a refused key is left for 10 min, its reason on the
                  source's row; checked on the Mac against harness/spicy-lyrics/. QQMusic.m (line timed LRC) and KuGou.m (word timed KRC, unpacked with
                  zlib and read by NetEase.m's parser) for Chinese and other Asian songs, matched by title, singer
                  and length. A title in traditional characters matches the same title in simplified ones. When Spotify
                  names the singer in Latin letters ("JJ Lin") and the source names them in another script
                  (林俊杰), the two names are not compared and the title and length decide (the song's length within 6 s of
                  the track's for QQ Music, 3 s for NetEase, 8 s for KuGou). Every source that
                  searches by name asks SongMatch.m whether a record is the track (SGLyricsRecordFit), and takes the best first
                  (SGLyricsBestFirst): NetEase's search also has the artist's other songs, some as long as the track. Guests, a
                  version ("- Remastered 2011", "(Live)"), accents and punctuation do not count, another part ("Pt. 2") and a
                  version in another language do. A second name in brackets, after a slash or in another script is a name too.
                  Romanised words are compared by a loose key (Tōkyō, Toukyou; Annyeong, Annyŏng), and a title or name in
                  another script by its reading (夜に駆ける, "Yoru ni Kakeru"). An English title and a romanised one cannot be told
                  to be one song, unless the catalog lists both. NetEase, BiniLyrics and Unison take a title that cannot be read
                  when no other fits; a singer in another script needs a title that does, and a cover is never taken. The right record can still hold another
                  song's words, so an answer is held against Spotify's own (SGLyricsIsAnotherSong, SGLyricsAreOtherSongs in
                  LyricsWordMatch.m): with next to nothing in common in the same script and language it does not count, and
                  the walk goes on to the next source. No request is made for this. LyricsHook.x and KaraokeSource.x hand
                  Spotify's lines over as they come in (SGLyricsNoteSpotifyLines); lyrics already shown or saved that turn out
                  wrong are let go, Spotify's go up, and the sources are asked again; the file stays until others take its place.
                  Two answers that agree outweigh Spotify's own (saved as `agreed`; Musixmatch has no say, whose words Spotify's
                  most likely are), or a third answer where Spotify has none. Each answer's words are read once, off the main
                  queue (SGLyricsPrepareWords). A track that Spotify does not mark explicit
                  (`is_explicit` in the player's metadata, logged as each walk starts) gets Spotify's word where a source has a strong
                  one (the list in LyricsWordMatch.m) between the same words, on the source's timing: one for one, or up to three for
                  up to three that share the time (SGLyricsCleanLines). Nothing else of the source changes, and a word that Spotify's
                  text leaves out stays. The source is turned down only when that cannot be done: a strong word in a run of more than
                  three words, or in one over a line's end where the two have not as many words, under 0.4 of the runs of three words shared (the share by which two songs are
                  one), or lines more than 1 s from Spotify's. One strong or starred word in Spotify's text turns all of this off for the song, as
                  its mark is then taken as wrong. The source's own result keeps its words beside the swapped ones (`clean`), for a
                  pick. The order's file gets the swapped ones, so they are there offline; Fetch Lyrics Again asks the source anew.
                  On such a track stars are filled from Spotify's words alone. KuGou's, QQ Music's and NetEase's
                  answers lose the lines nobody sings (LyricsCredits.m): "Title - Artist", roles ("作词：…", "Produced by: …") and a rights
                  notice at the start, roles at the end, as an unbroken run only. "和声：…" can name who sings the line, so it counts only
                  beside another credit. Files saved before are cut the first time they are read (SGLyricsCacheCutLines).
                  A pick and the user's own files are never turned down, and a translation, a
                  short song or anything else that cannot be told is kept. QQMusic.m takes its candidates from QQ's search suggestions, asked
                  with title and artist and then with the title alone, because QQ's full search refuses most
                  requests; it asks each candidate's length together with its lyrics. KuGou's search knows a
                  Chinese song by its simplified title only, so KuGou.m asks it with the title as Spotify has
                  it and, when that finds nothing, with the simplified one (the title as it is goes first, because
                  the simplified form of a Japanese title is not that song's title). NetEase.m sends its requests
                  without cookies: a search sent with the cookie NetEase sets comes back with
                  the wrong songs. Some of its yrc lacks the space between two words, which the lrc of the same reply has: a word is
                  parted where the lrc's line with the same letters has a space and one of its timed pieces ends (SGKaraokeSpacedLines).
                  Lines saved before have no lrc and no pieces. They get the spaces of the page's text and of Spotify's words once those
                  are in, a word's time shared by its letters, and are saved so, with no source asked (mendSpaces in LyricsSources.m).
                  PetitLyrics.m, a Japanese catalog, line timed: its search (a form POST,
                  SGLyricsPostFormThen) maps a romanized artist to the Japanese name itself, so it is asked with title and
                  artist first and with the title alone only when nothing it found fits (an artist it spells another
                  way); of the songs that fit the same title, artist and 8 s length rules, the official copy is taken,
                  else the one nearest the track's length. Timing is asked for as word timed XML (lyricsType 3, read by
                  SGPetitLyricsWordLines), which public client ids no longer get: the server sends a binary sheet of line
                  starts (MHDROBJT, XORed with a key from its header) in its place, and the text comes apart as
                  lyricsType 1, so lines are paired with starts only when the counts agree, and the text is kept untimed
                  otherwise. Checked on the Mac against
                  harness/lyrics-sources/. Genius.m, last: untimed words for a track no
                  other source has, the song found by the search the line meanings share (SGGeniusSongIn in SongMatch.m, whose match LRCLIB's search shares too)
                  and the words read from its embed script, which is scraping (no API gives the text); checked on
                  the Mac against harness/genius-lyrics/. color-lyrics is answered with whichever won
                  (LyricsHook.x): Spotify's own 200 gets our lines swapped in; a track Spotify's metadata says has none has
                  its request sent to a donor track that does, so the reply is a real 200 (a 404 answered as a 200 in the
                  delegate alone never showed the card on 9.1.78); a 404 for a track not seen yet is held until the chain
                  answers. The card list the server sends per track (scrollsita) carries a lyrics section only for tracks
                  Spotify has lyrics for, so one is added to any list without it: that is what makes the player ask for the
                  lyrics and show the card. has_lyrics is forced on for every track, the walk starts at the track change
                  for it and the next. Spotify can list the next track under another recording's name and length, and give
                  its own under the same id 0.1 s after it starts; once they have stood for 0.5 s the lyrics are asked
                  for again under those (SGLyricsPlaying). Spotify's own page reads its lyrics once, so for a track that has
                  just begun its answer waits that 0.5 s (SGLyricsFetchForPage). The player's card-loading timeout flag is forced to its 5 s maximum while a
                  source is on. A music video is a track of its own with a length of its own. Spotify gives its lyrics without
                  times and Musixmatch gives the song's, so Musixmatch's times are kept only when the two lengths are
                  within 2 s; a video nothing has timed lyrics for shows its song's, by the same rule and without times when the
                  player has not told the song's length (KaraokeSource.x). In the redesign, with a translation language chosen, lines kept for the lyrics view with
                  no translation of their own take Musixmatch's community translations (Musixmatch.m), whichever
                  source won, Spotify's own included: matched by the line's folded text, as copies kept in place of the
                  lines (KaraokeSource.x), which the view picks up. They are saved in Lyrics/Translations for the last language asked
                  for (500 songs, asked for again after a month, or a week when Musixmatch had none), so a song played again has them
                  with no request; a refusal is not saved. When Musixmatch says that it is asked too often (hint "captcha", 402, 403 or 429)
                  its token is kept and nothing is asked of it for 5 minutes, twice as long each time in a row up to an hour; the songs
                  asked for meanwhile count as lost, not as having no lyrics. The walk asks one source at a time and stops at the first timed answer. A source
                  still out after 2 s no longer holds the next one, which is asked beside it. The order stays the
                  priority: the answers are merged in the order asked, and one from below waits 0.5 s for a source above it
                  that is still out, or until 4 s after the walk began when that is the source picked for the track. After 20 s the walk ends with the best it has. A source still out counts as a failed
                  request, so its walk is not saved and its "nothing" is not kept as no lyrics; lyrics it
                  has later replace the walk's, in the mod's views too, only when they are timed finer, there were none, or
                  it is the pick, and not when a source was picked or a newer walk began since (takeLate()). The mod's own surfaces get the first
                  timed lines there are at once: Spotify's own as its server answers (showAtOnce() in LyricsHook.x), or a source's while the
                  walk goes on for better ones (offerEarly()). The walk's answer then replaces them, so the lines change at most
                  twice in a song, once more for a finer late one. The redesign's lyrics page measures the new lines first and
                  crossfades to them with the sung line at its place, and not while the list is scrolled by hand or a tapped line is
                  being sought (isHeld in SGRKaraokeView.m). Its button works, and the page opens, while the lines are still looked for
                  (SGRPlayerLyricsComing). Only Spotify's own page and card, whose text is read once, wait for the walk, at most 3 s after the
                  server's reply (kSourcesWait in LyricsHook.x). The song up next is searched ahead 3 s after a song starts, when its own search is
                  over and not on Low Power Mode, up to but not including Musixmatch (SGLyricsPrefetchNext). With
                  Prefer word-by-word timing (off by default, read by every walk) it asks on to the first source with
                  words timed and else keeps the finest it saw, the highest among equals (merge()); a timed imported
                  file above every source as finely timed ends it too (#111), and the user's own file for the track
                  (LocalFiles/ below) ends it whatever its timing. The redesigned
                  player's ⋯ has Lyrics Source (LyricsPick.m): every source asked at once for the song playing, a pick
                  shown at once and kept for the song, and Automatic putting back what the order chose. A
                  source that could not say (lost, refused, or on a pause) is listed with the reason, cannot be chosen, and is asked
                  again as the list next opens; one without the song has no row. A pick is on disk with
                  its lyrics in Lyrics/Picked (the 500 songs used last), so it shows at once after a relaunch and offline, and is
                  asked for again as saved lyrics are. With its source off the song has the order's lyrics, and the pick is back when
                  the source is. When the source answers that it has no lyrics for the song, the order's show, it is asked once more
                  a week later, and with nothing then the pick goes. Automatic, Fetch Lyrics Again, an imported file linked to the
                  song and the Saved lyrics row's Delete remove it at once. A pick for a local file lasts until Spotify quits.
                  Saved lyrics (LyricsCache.m, always on): the lyrics the sources gave for a song are written to
                  Caches/Vitrine/Lyrics, one plist a track, so the song shows them after a relaunch and offline
                  with no source asked. Not saved there: a source picked from Lyrics Source; not at all: the lines of an imported
                  .lrc or .ttml file (which is asked first and wins over a saved file), a local file's lyrics,
                  untimed text found while a request failed, and anything found while Spicy Lyrics refused the key or a source was still
                  out. Timed lyrics found while a source above them failed, or Musixmatch was on a pause, are saved for a day and then
                  asked for again, as that source may only have been busy; if it fails again, the walk's lyrics take their place, or the
                  saved ones stand for another day when their own source could not say either. A source that has not answered by the
                  walk's end is still out, however its request ends. Each
                  file records the sources order it was made under, the Prefer word-by-word timing switch, whether
                  Musixmatch and NetEase were joined and whether Spicy Lyrics had its key. When any of these differs the file is ignored and the sources are asked, until a new answer
                  overwrites it. Lyrics that are not timed word by word (line timed or untimed) are
                  asked for again 30 days after they were fetched, and lyrics saved under another
                  translation language at once; the saved ones show until the sources answer. The 500 files read most recently are kept: each read sets the file's access date.
                  Saves and deletes run at QOS_CLASS_UTILITY. The Lyrics page's Saved lyrics row shows their count and
                  size and deletes them all; the count, the size and the pruning see the plists alone.
                  That a song has no lyrics is saved too, for a week, in Lyrics/None (1000 songs, not in the row's count), when every
                  source answered: none failed, sent an error status, refused a token or key, or answered in another form than its own
                  (SGLyricsNoteRefusal), and the song's length was known. It holds for the same order and for the mod's version. Spotify is still asked for its
                  own lyrics, and once it has them, an answer for which a source was left out in favor of Spotify's does not hold without them.
                  Fetch lyrics again and the row's Delete forget it.
                  A change of the translation language, of Prefer word-by-word timing or of the join below applies at once: the lyrics kept
                  in memory go, but for the ones the user picked, the song playing is asked for again, and any other
                  when it plays next. With EeveeSpotify answering the lyrics, the lines there are stay. The last
                  row of Lyrics Source, Fetch Lyrics Again, deletes the song's saved files, its pick with them, drops
                  what is kept in memory for it, and asks every source.
                  Musixmatch's words on NetEase's timing (SGKeyLyricsJoinPair, off): when the walk comes to the first of the two, it asks
                  the other beside it (askSource()), and the two make one answer at that place, credited to both. SGLyricsJoinedLines
                  (LyricsWordMatch.m) keeps NetEase's lines and times and lays the two texts side by side; a run of up to three words
                  that differ, as many in both and inside one line, takes Musixmatch's when the words around it are the same.
                  A strong word of NetEase's, or one made up from it, stays when Musixmatch has a tame one there (a clean version's, or
                  misheard), unless Spotify marks the track as not explicit.
                  A run with a starred word is left to the filling below. Chinese and Japanese go by the letter. No join without word timing
                  at NetEase, with either turned down as another song's words, or with less than half of the shorter text in common; then
                  the walk's answer is what it was. The first one's answer waits the usual 0.5 s for the other, and joined lines that come
                  later replace it as any late source's do; timed no finer than the shown ones, they are only saved, for when the song is
                  next read from the saved lyrics. When the other is out or its request failed, the first one's lyrics are saved for a
                  day (askAgain in the file). NetEase needs the song's length: when it is not known, it is asked once Musixmatch's
                  answer has brought it, or else at its own turn (askBeside()). With Prefer word-by-word timing on, a line timed source above does not end
                  the walk, so more songs come to the two; joined lines have words timed, so they end it. A pick is never joined. Both
                  switches are part of what a saved file is made under. The rule comes from a trial in December 2026: in the 31
                  of 60 songs where both could be judged it put 122 words right and made 22 wrong.
                  Fill in censored words (SGKeyLyricsFillWords, on): sources star out words (BiniLyrics, Unison, NetEase,
                  QQ Music, KuGou and PetitLyrics did in songs checked in December 2026; Musixmatch and LRCLIB did not), and some
                  LRCLIB copies have a dash (– or -) for the word, alone or with its ending (–ed, –s). A dash counts only when
                  nothing but a space or an opening mark is before it and the song has one that keeps an ending or has a comma
                  right after it, which a pause never does. Then the song's lone dashes count too, as **** does; a song with
                  only lone dashes is left as it is, and so are I–, uh-huh, an em dash and --.
                  When the lyrics that won have one, they show as they are, and LyricsWords.m then asks the other sources
                  that are on, in order and one at a time, until every word is filled; answers the walk or Lyrics Source
                  already has are used first. When the lines are LRCLIB's, its turn is a search without the album for another copy of
                  the song and length with no censored word (SGLrcLibCopiesAsk). LyricsWordMatch.m lays the two songs
                  side by side word by word and takes a word only when it fits the letters that show and their number (**** alone stands for any length) and
                  the words around it are the same, within 8 s; a word no source has stays starred. Only the stars or dashes
                  change: timing, backing vocals, translation and credit stay. The words are put in the kept answer
                  and in the lines shown (SGKaraokeTakeWords, copies as for translations), so the lock screen, the Live
                  Activity and sharing have them too. Spotify reads the text of its own page once, for
                  the page and for the line under the cover (both looks), so while a word of that text is being looked for the
                  answer to its request waits, at most until 2 s after the server's reply (kWordsWait in LyricsHook.x; the
                  player gives the lyrics card 5 s). The mod's own lyrics view never waits. Words that come later are on
                  Spotify's page from the next time it asks for the song's lyrics. The saved file holds both versions, so the switch works both ways without asking
                  a source, and a date before which no source is asked about the song's stars again: 30 days, or one day when
                  a request failed. The date counts only with the matcher's number beside it (SGLyricsMatcherForms, raised when
                  the matcher learns a form), so an older build's date does not keep a saved song from being asked about
                  once more. Imported files are never changed. Checked on the Mac by harness/lyrics-words/,
                  harness/lyrics-walk/ and harness/lyrics-reply/ (the wait).
    LyricsTranslation/ a song's lines translated from the lyrics' corner menu, for the lines no source translated, three
                  ways, each its own item: on the iPhone by Apple's Translate (iOS 26, the song's language told by
                  NaturalLanguage, both languages downloaded: a missing pair brings up Apple's download sheet, and if they are
                  still missing the alert offers Open Settings) and by Apple
                  Intelligence's model (iOS 26 where it is on and speaks the language; permissive guardrails for changing
                  the user's own text, 12 lines a session, greedy and capped at 60 tokens a line, exactly one string a line by a generation schema; Translate retried once, as its first ask can fail while it loads), both in
                  OnDeviceTranslation.swift (prepareLanguageDownload, openTranslateSettings), the frameworks weak linked; and by a translator on the user's own key, picked in the Lyrics page's Translator row (SGKeyAITranslator), its key, server, model, thinking level and the timeout set on the API keys page (SGAIKeySections, laid out by App/Pages.m; see API keys below): an AI, Gemini, an OpenAI-compatible server (chat completions; OpenAI's unless a server URL is given, such as OpenRouter's or an Ollama on the network, which Spotify's ATS allows for local addresses) or Anthropic (the Messages API), or a machine translator, DeepL (/v2/translate, on api-free.deepl.com for a Free plan's key, which ends in ":fx", with preserve_formatting so a line is not made a sentence) or Google Translate (Cloud Translation Basic, v2, the key in x-goog-api-key rather than the URL, format text). Each provider is one entry of LyricsTranslation.m's table: its Keychain slot (one key each, never in the settings, so an export never has one), its model presets (the cheapest first; OpenAI-compatible has none and needs a model), its request and its reply's reader; a machine translator's entry has instead how many lines go in a request (DeepL 50, Google 128), the code it takes for the language (SGTranslationCodes.h turns the language's BCP-47 tag into DeepL's target_lang and Google's target, plain C checked by scripts/tests/translation-language-codes.c), its request and its reader. A machine translator takes the lines themselves, with no model or prompt, so the prompt and batch rows go while one is chosen: only lines with words are sent, one request after another, a song is kept whole or not at all (a failed request, or an answer with another number of lines, ends it with the reason), and an album or a playlist is translated a song at a time: a song whose answer does not fit is passed over, a failed request ends the run. The answer's shape is forced where the API can (Gemini a bare array, the others {"lines": [...]} by a strict schema), the reader takes either, and a 400 that names an optional field (Gemini's thinking level, OpenAI's schema or reasoning effort, Anthropic's output_config) is asked once more without them. The prompt is shared (Vitrine's with {language} and {count}, editable in a sheet, SGKeyAIPrompt, whose Style menu fills the field with one of four prompts, Natural, the default, Literal, Singable or Casual, each the same frame with its own sentence on how to translate) and the provider adds its sentence on the answer's shape; the model (spotifyglass.lyrics.<id>.model), the server, Gemini's thinking level (SGKeyAIThinking: Low, Medium or High, unset low, as 3.8 Flash refuses minimal) and the request timeout (SGKeyAITimeout: 30 to 300 s, unset 120, the request's timeoutInterval) are read at each ask and checked as they are read, a new thinking level asks again, and the log names the provider, the model, the host and the prompt's SHA-256 prefix, never the key. Temperature is not offered: Anthropic's API turns it down and OpenAI's reasoning models take only the default. The menu item says where the lyrics go. Translate on iPhone and Apple Intelligence each have a switch that leaves them out of the menu (SGKeyLyricsTranslateOnDevice, SGKeyLyricsAppleIntelligence, both on). A translation that reads the same as its line (SGLyricsBareText) is not drawn under it, and the line still counts as translated. The translate items show for every song with Translate any song on (SGKeyLyricsTranslateEverySong, off), else only for a song NaturalLanguage finds in another language than the Lyrics page's (or the iPhone's): one distinct line in five it is at least 80% sure of, or two in another script (a verse in Hangul among English), not the whole song's guess (short lines sway that: Havana reads as Dutch), so songs half in English count and a repeated chorus weighs as one line; Translate on iPhone translates from the language most of those lines are in and leaves lines already in the target as they are. Apple Intelligence's lines show and are saved a batch at a time, only lines without a translation are sent, and a batch it turns down is skipped (asking again sends only those lines). Every finished translation is kept by SavedTranslations.m in Caches/Vitrine/Translations, one JSON file a song and language with each line's text to its translation under "lines" and who made it and when ("by", "model", "made"; a file from before has the lines alone and reads as Unknown), up to 64 MB of them and then the oldest go, synced when the song's lines are shown: each line knows whether its translation was made here (SGKaraokeLine.translationMade), and a made one with nothing saved is taken off, so the Lyrics page's Saved translations row deletes them at once, posting SGLyricsTranslationsDidChangeNotification as Translate any song does for the open lyrics to sync and redraw. The translate menu names who made a saved translation and when, and for one an AI made (or no one known) offers Delete This Translation, which removes the song's file and the launch's answer for it, so asking again sends the song. Translate Album and Translate Playlist (BatchTranslation.x) read every page of the list, on Spotify's spclient host only, ask for the lyrics of four songs at a time, and send an AI the songs in batches (SGKeyLyricsBatchSize, 20). A batch that comes back with songs missing goes on to the next; the run ends on a batch with nothing in it when the network, the status or an empty answer is the reason, or when it is the second in a row. A song Apple Intelligence translated in part is saved and counted as partly translated. The last notice counts what was left out, lyrics that did not load apart from songs without any, and SGLyricsTranslationsDidChangeNotification is posted once the last file is written. Gemini's reply read and checked on the Mac
                  against harness/lyrics-translation/
    LockScreenLyrics/ the line being sung in the system's now playing (Lock screen translation, SGKeyLockScreenTranslation,
                  off: a translation the line has in its place, its words timed over the line's and cut in pieces
                  by its own length), and on iOS 26 the lyrics as the lock screen's
                  full-screen artwork (LyricsArtwork.x). Mod Settings > Lock screen > Lyrics style picks one of five
                  styles from picture cards (SGKeyLockScreenLyricsStyle, default Still; the row shows while Full-screen artwork shows lyrics).
                  Still: the words over the blurred cover. Animated: Still, with the cover slowly breathing behind the
                  words. Poster: large bold words on a flat color, the hue the cover has most of (gray for a cover without
                  color). Record: the cover as the label of a vinyl record, above serif words on near-black. Chat: the line
                  as a sent message bubble. Under the line goes the next line, or with Translation under the line the
                  line's own translation: dimmed in Still and Animated, dimmed at half the line's size in Poster, in a
                  smaller, dimmed regular serif in Record, and in Chat as dim text in a received bubble. Chat shows three
                  dots when there is neither a current nor a next line. Each card is the style's own first
                  frame over a cover of ours (SGLyricsClipPicture, Shared/AnimatedArtwork).
                  Each line gets a new artwork ID, and its 3:4 H.264 clip (SGLyricsClip.m) is written only when the lock
                  screen asks for it. Over the cover a clip lasts 2 s, or 4 s for Animated (15 fps); the other styles are
                  one frame. Clips go into Caches/Vitrine/LyricsClips, a folder that holds nothing
                  else, as it is emptied at every track. With Translation under the line
                  (SGKeyLockScreenLyricsTranslation, off) a line's translation takes the dimmed place under it, where
                  the next line goes, unless it reads the same as the line. This switch, Lock screen translation
                  and the Live Activity's Translations each sync a saved translation onto the lines themselves
                  (SGLyricsSyncSavedTranslationOnce, once for a set of lines until a saved file or the language
                  changes), so it shows without the lyrics page opened for the song. Still's and Animated's backdrop is blurred small and drawn large, on the CPU as the
                  lock screen asks in the background; previews are drawn on a queue apart from the clips, and while the
                  lock screen is asking, the next line's preview and clip are drawn ahead at QOS_CLASS_UTILITY and a
                  ready preview is handed over at once. iOS still shows the plain cover for about half a second at each change of artwork. Picking it or another artwork applies at once.
                  Moving artwork with lyrics (the choice's fifth value, 4) draws each line over the track's moving
                  artwork, which LockScreenMotion.x finds and hands over (SGLyricsArtworkSetMotion): the clip is the
                  stretch of the video the song is at while the line shows (its start taken round the video's length,
                  from the line's start to the next's plus a second, 2 to 8 s; a video no longer than that is written
                  whole, turned to start there, so its loop has no seam), at the video's own 3:4 cut and frame rate up
                  to 30 fps, with the line sung last dimmed above (dim, bright, dim). The video is decoded as BGRA, the
                  rows behind the words are blurred (Accelerate's tent blur) and faded in, every row of the cut is
                  darkened in one pass (0.25, and 0.6 across the words), and the words with a tight dark shadow are
                  drawn on; the encoder cuts the 3:4 middle as SGMotionClip.m does, so nothing is scaled on the CPU.
                  The IDs end in the style and, over moving artwork, m and the first 16 characters of the file's name
                  (SGLyricsClipLook), t with Translation under the line, and over the cover the cover's mark, so the clip
                  arriving, a Canvas after an animated cover, the cover after its placeholder, a change of style or of the translation switch re-offers the line showing. Lines over a
                  video always look like Still, whatever the style. A song without a video uses the chosen style, and so do
                  the lines until the video comes, and over a video that will not draw (turned, its
                  frames another size than it states, as a video with non-square pixels has, cut short or gone from the
                  store), which is remembered for the launch and tried again only when handed over again. A track with
                  no synced lines, or whose lines are not in yet, shows its moving artwork plain, as Moving artwork does:
                  LyricsArtwork.x says so (SGLockMotionShowPlain) and LockScreenMotion.x shows it and takes it off for
                  the lyrics' clips. Rendered on the Mac against harness/lyrics-clip/ (`motion`, over a
                  bright busy, a dark and any given videos). What reaches the
                  system's now playing through this hook and Player/NowPlayingExtras.x is checked by harness/now-playing/
    LyricsPiP/    the song's lyrics in the system's Picture in Picture window, over other apps, under either look
                  (LyricsPiP.h). Started and closed from the player's ⋯
                  (PlayerMenu.m, and a row in SpeedPitchMenu.x's block where the sheet itself shows), offered only for a
                  song with timed lyrics. Start by itself (spotifyglass.lyricsPiP.auto, off) starts it when
                  Spotify is left with the lyrics open: a window is held ready for that from the first play, through any
                  pause, with nothing running. However it was started, it closes when Spotify comes back to
                  the front. One started from the menu stays when Spotify was in front all along and only the phone was
                  locked: Spotify is then active within 2 s of the unlock. Any later, the phone was unlocked to another app.
                  LyricsPiP.m is an AVPictureInPictureController over a sample buffer display layer, which needs only
                  the audio background mode Spotify has; the video call kind of window takes no touches. The layer sits
                  in Spotify's window behind everything. SGLyricsPiPFrame.m draws on the CPU, as no GPU work is allowed
                  in the background, and only when the picture changes: at a line, a break, a word, or 15 times a second
                  while a word fills (whole words in Low Power Mode and on a hot phone). A line is laid out once, and again
                  when a notification says that what it shows changed: a step of a word reads no setting of the look and
                  walks no lines. The strict timer stands still
                  while the song is paused, has no timed lyrics, or the window is stowed away or the phone locked. Play
                  and pause go to Spotify's player, a turn of the main queue late: the close button says pause too, and the song
                  is to play on. A skip goes about as far as its button says, to the start of the
                  line there. It touches neither the audio session nor the now playing info. A window that is up
                  stays when the song is switched to its music video; none is held ready over a video, whose own window
                  comes up as Spotify is left (SGPlayerVideoShowing, VideoPiP.x). An ad,
                  an episode, a song without lyrics and one without timing each say so. A song whose lyrics are not in and
                  not being looked for is asked for every 5 s while the window is seen and the song plays. What a line shows with it is the
                  lyrics' own setting; the Lyrics page's Lyrics in Picture in Picture page has the shape, background and
                  text size, and is not there in the native look with nothing on that gets the lyrics. Drawn and checked on the Mac against harness/lyrics-pip/, and in the real window on an
                  iPad simulator against harness/lyrics-pip/window/; when it asks for lyrics, closes and lays out on the Mac against
                  harness/lyrics-pip/logic/. AVKit reports the window's size from inside
                  enqueueSampleBuffer: and from the last picture's own, so a picture is never drawn from that report.
                  It is in points there, so the picture is that times the screen's scale, 720 to 1080 pixels wide
    AnimatedArtwork/ moving artwork (AnimatedArtwork.h): the track's Canvas, else Apple Music's animated album cover
                  (SGMotionCatalog.m). Apple Music's catalog is searched by the album's name without its edition, the
                  "(Deluxe)" or "(3am Edition)" after it, so the search finds every edition of the album, and each may
                  have an animated cover of its own. The one with the album's exact name shows, else the first in the
                  catalog's order that has an animated cover. A person can choose another in the redesign: holding the
                  album page's cover opens a menu, and its Animated cover item (Redesigned/Album/AlbumHeader.x) lists
                  the editions that have one. The native look has no such menu. The choice is kept in
                  spotifyglass.motion.editions, a dictionary from the artist's and the album's name (lowercased, the
                  edition left off) to the chosen edition's name, and it holds in either look; an edition the catalog
                  no longer lists falls back to the rule above. What the search found for an album is kept on disk for a
                  week, so a relaunch skips the search (500 albums). So are the artists' logos, for 30 days, what Apple says of an album, and that there is
                  no logo or no note, for a week each, in Caches/Vitrine/Catalog (SGCatalogStore.m, 20 MB, checked by harness/catalog/); only an
                  answer of the catalog's own is kept. A new choice drops what was kept for that album, which is the
                  clip of the edition shown before. The list holds every edition with an animated cover, the one
                  shown by default too, so picking that one undoes a choice.
                  After a 403 or 429, or a web player page or script with no token in it, the catalog is not asked for 10 minutes. The clips are kept as local files (SGMotionStore.m, a download that
                  fails on the way tried once more; 200 MB, the ones used longest ago go first, never one that a view plays or the lock screen has, SGMotionHold) and are, on iOS 26, the lock screen's full-screen
                  artwork (LockScreenMotion.x). With Every song, a song with neither gets its cover over copies of it
                  blurred and swaying, a seamless 8 s 3:4 loop drawn on the CPU only when the lock screen asks for it
                  and kept per picture and its look (SGFluidClip.m), so a clip drawn from the placeholder Spotify hands
                  over before a cover is not shown for the cover (SGNowPlayingCover, Player/NowPlayingExtras.x). Rendered on the Mac against harness/fluid-clip/. A track whose
                  metadata names no Canvas has it asked of Spotify's Canvas service (MotionSources.m). For the first
                  three songs of a launch it has none for, one log line each gives the song's status in Spotify's
                  metadata, asked without a country: 404 is no Canvas, 451 one withheld for legal reasons. Each track is
                  looked up again when its Canvas comes in a later state or, at launch, once Spotify's first request
                  lets the service be asked, and the next track's clip is fetched ahead (SGMotionFollower.m). For the lock
                  screen that clip is also made ready: its still, and its cut where its shape needs one, one next track at
                  a time, in the background, once per clip, not in Low Power Mode or on a hot phone, and no cut with
                  the lyrics over it. A skip to that track hands it over in the turn the player tells of the song. Songs
                  with one clip share one artwork under one ID, as Apple asks for a new ID only when the still or the
                  video changes, and an album's songs under Every song keep the cover's clip, so neither goes through
                  the still cover. A clip that is not ready leaves the still cover up until it is, never the last
                  song's. Spotify writes the last song's info afresh some 20 ms after a skip and the new song's half a
                  second later, so the last song's clip stays on its own info until then (sg_left in
                  NowPlayingExtras.x); without it the lock screen showed the last song's still cover in between. A skip to another song stops the cut, and whatever the lock screen asks for goes before it. Each hand-over logs how long after the change it
                  came ("lock motion: … handed over … ms after the song changed"). Checked by harness/lock-motion/. The
                  lock screen takes a clip under a key the system lists, cut to that key's
                  shape when it is not, with its still filled to the size asked (SGMotionClip.m), and a change of the
                  choice applies at once, Lyrics too. Switch with the star (spotifyglass.lockscreen.star, off;
                  LockScreenStar.x) puts a star on the lock screen widget, MediaPlayer's like command, whose tap swaps
                  the choice for the one the star last left (kept under spotifyglass.lockscreen.star.back) when that one
                  is on the other side, with lyrics or without, else for Lyrics or Moving artwork: Lyrics swaps with the
                  moving artwork it left (Moving artwork or Every song), and Moving artwork with lyrics counts as lyrics,
                  so it swaps with Moving artwork. The star is filled while the lyrics show; the choice is the setting, so the
                  mode outlives a relaunch and the page's row follows it. The star takes the slot of Spotify's like
                  and dislike buttons, so their flag is forced off at launch while the switch is on, over the row's
                  own override, and the row shows it locked. The cut and the service's wire format are checked on
                  the Mac against harness/motion/. Below iOS 26 with a jailbreak, Vitrine Addon draws the Canvas in
                  place of the lock screen's large cover (LockScreenAddonClip.x hands it the clip) and, with Lyrics on
                  the large cover, the song's lines over it from a button in the lock screen player's header, in the
                  place of its small cover while the large one is open (LockScreenAddonLyrics.x hands it the lines with
                  the lyrics page's look, and the song's clock in a notification's state, only while the lyrics are
                  picked; SpringBoard catches the touches over them, as the cover sheet takes every touch there).
                  The add-on knows Spotify by its bundle id, com.spotify.client: a Vitrine signed with another id gets
                  none of this on the lock screen
    LocalFiles/   local files (LocalFiles.h lists its files): Edit info in the player's ⋯ menu, the table's footer
                  under Speed and pitch, which closes the menu and opens a form sheet (the three names, the cover
                  with a menu to change it, Restore file's info; nothing is stored before Save, and a swipe away
                  with changes asks first), storing a title, artist, album and cover by the file's URI and laying them
                  over -[SPTPlayerTrack metadata] and the cover's image request (the redesign's artwork reads the
                  stored cover itself, Redesigned/Kit/SGRBridges.x); the file is never written. Their
                  lyrics are kept under the URI and asked of the sources by name, since Spotify never asks for them;
                  with no source switched on, of LRCLIB alone, which then gets the file's title, artist, album and
                  length. A rename gives a new key (a cover alone does not), asked for at once while the file plays.
                  A miss is asked again a few times, in case it was a lost request. The user's own .lrc and .ttml
                  files (LocalLyrics.m), imported from Files on the Imported lyrics page under Lyrics' sources and kept
                  as UTF-8 in Documents/Vitrine/Lyrics, come before any source, for local files and Spotify's songs
                  alike. A TTML is read by SGTTML.m as Apple Music's is, with AMLL's x-translation and x-roman spans as
                  the line's translation and pronunciation; with Any and no translation in one of the iPhone's languages, its first
                  one all the same. Import for current track links a file to the song
                  playing, a local file by its URI or a Spotify track as spotify:track:<id>, in
                  spotifyglass.localFiles.lrcLinks (SGKeyImportedLRCLinks). That file, and a TTML whose AMLL spotifyId
                  names the track, is the track's whatever its tags say (SGImportedLyricsLinkFor): the walk asks it
                  first (after a source picked from Lyrics Source, if there is one), even before the track is
                  named, ends with it and keeps it as picked (SGLyricsResult's linked), so it stands over every source and over Spotify's own lines.
                  Any other file is matched by [ti:] and [ar:], AMLL's musicName and artists, or a name of
                  "Artist - Title", folded, through an index of the folder (by Spotify id and by folded title) built
                  at QOS_CLASS_UTILITY a second after launch and again when the folder's modification date moves, so
                  a lookup reads only the files that may be the track's. A lookup before the first build finds
                  nothing, and once the index is built a song it has a file for is asked again. An import or a delete
                  waits for the index, then has the engine forget what it kept for local files and ask again; the
                  Spotify songs whose link or spotifyId file came or went, and the song playing, have their kept
                  lyrics forgotten and are asked again, and their saved lyrics stay. SGImportedLRCAsk is the same as a
                  source for the order, which moves it on top at the first import and at every link once
                  LyricsSources lists it.
                  Where Spotify's player shows its placeholder for a local file, the file's own cover is found
                  (LocalCover.m) in the image fields of its metadata or, while the titles and artists agree, in the
                  system's now playing artwork, which the lock screen shows; the native look puts it into the front
                  cover's empty image view (Native/LocalFiles/LocalCover.x), the redesign's artwork bridge takes it
                  as the picture of a local file whose metadata names none. The covers used last are kept in memory, the playing song's always. A cover picked in Edit info wins.
                  The model and the LRC and TTML reading are checked on the Mac against harness/local-files/, the row and
                  the editor in the simulator against its sim/
    Navigation/   the page transition fix (PageTransition.x), opening a spotify: link or a vitrine: one from the Safari
                  extension (Links.x, harness/safari-links), the Safari links page (SafariLinks.m: the steps, and from
                  iOS 26.2 On or Off and a way to Safari's settings), and either look's
                  Add a Tab sheet (AddTabSheet.m) with the icons a tab can wear, Encore's glyphs or SF Symbols
                  (TabIcons.m). The sheet runs in the simulator in harness/addtab/
                  Which of Spotify's own tabs a tab is comes from its label, looked up in Spotify's string tables, so
                  a composed bar keeps its order in every language (StockTabs.m, harness/stock-tabs),
                  the items on the bar found by that identity (BarTabs.m), and the Start page (StartPage.x): the tab
                  Spotify starts on, tapped the way a finger does as soon as the bar has it, for a tab the user added
                  once the link dispatcher says the main screen is loaded too. Only the first page of a launch: a scene
                  that connects with a link, a notification, a user activity or a shortcut, or gets one before the page opened, drops it for that launch, and
                  coming back from the background brings no scene. With Home picked its %ctor reads the setting and
                  installs nothing. A tab not on the bar within 5 s of its first pass leaves Spotify on Home
    Player/       the player's open and close announced (PlayerEvents.x; in a wide window, an iPad's, the player is part
                  of the page and stays in it closed, below the screen: whenever the page and not the
                  player itself brings it up, its place says whether it is open), what the player is doing read through
                  one hook for every feature that wants it (PlayerState.x), the DJ shown in the song's place while it speaks before one
                  (PlayerVoice.m, PlayerVoiceViews.x), the last track played for the settings
                  pages' previews to show when nothing plays (SGLastTrack.m, not after another account signed in), Spotify's own now playing bar asked for as soon
                  as the main screen is up and the player has a song, which Spotify does some 2 s later at launch
                  (BarAtLaunch.x: nothing is stored or drawn, and it asks once), the lock screen widget's flags, and in the
                  more button's menu Speed and pitch: both done to Spotify's audio by Apple's time and pitch unit, put
                  between its mixer and its RemoteIO unit by taking over the connection Spotify makes between them
                  (SpeedPitchMenu.x, SpeedPitch.x, SGTimePitch.m). Spotify runs a chain per sample rate, so a local
                  file at another rate can have two RemoteIO units running at once: SpeedPitch.x keeps a record
                  per unit (its own mixer, sample time, largest slice and formats; AudioOutputUnitStop and
                  AudioComponentInstanceDispose rebound too, a disposed unit forgotten after its render in progress)
                  and names one the music's (SGPlayerMusicOutput), the one Spotify started or connected last, or
                  one with sound when that one has had none for a second; speed and pitch, Karaoke's stage, the audio
                  effects and Music Haptics follow it (SGPlayerWatchMusicOutput), and the other plays as Spotify
                  made it. A connection whose formats the callback cannot take (not float with a buffer per channel,
                  more than two channels, or a mixer at another rate than the unit) gets Spotify's own connection
                  back. Each start, stop and dispose is logged as `audio:` with its formats and where the processors
                  are. At speed s the time and pitch unit pulls s seconds of sound from the mixer each second, but
                  Spotify's C++ playback engine caps its mixer with a token bucket: it starts with 10 s of sound,
                  then allows 1.2 s more for every second that passes on std::chrono::steady_clock::now. Above 1.2x
                  the 10 s run out (after about 12 s at 2x), and from then on the sound pauses every couple of
                  seconds. So at launch, when speed can be offered at all, SGMixerLimit.m rebinds Spotify's import
                  of that clock. The bucket's two clock calls (time since the last refill, and this refill's time)
                  are told apart from every other caller by the instructions at their return address. Those two get
                  a clock that runs max(1, s) times as fast and carries on from its current value when s changes, so
                  the bucket allows 1.2 x s; every other caller gets the real time. Each speed change logs
                  `mixer limit: follows 2.00x (Spotify's bucket seen)` when it works. After a song has played, "not
                  seen yet" or "half seen" in place of "seen" means this Spotify build's bucket code differs and
                  the cap stays at 1.2x.
                  The speed is this iPhone's sound's alone: with no sound from the mixer for 2 s while Spotify reports
                  that it plays, the song is on another device, and SPTPlayerState's speed and position are Spotify's own
                  until the mixer has sound again.
                  Pitch follows speed (on until switched off,
                  spotifyglass.speed.pitchFollows) plays the speed through Apple's Varispeed instead, faster and higher
                  together like a record; Varispeed also carries 1x while it is on, so a return to normal speed changes
                  nothing, and the stretch is left for pitch alone at 1x, the two swapped only through a reset. Under it, Keep
                  speed & pitch for song gives the song playing its own speed and pitch (spotifyglass.speed.songs, the last 300
                  songs; not the reverb, and not for an episode): it starts with them each time, and the sliders change
                  them alone while it plays. The general speed and pitch, which every other song plays at, go back to what
                  they were as the song began. Off forgets the song's. SpeedPitch.x changes over on the player's report of
                  the new song, after what Karaoke holds ahead has played (songBegan), through the setter the slider uses,
                  so the clock, the bucket's limit and the trimmer follow. Until then the switch and the sliders mean the song still
                  heard, and a slider under a finger as the songs change lets go. Spotify reports nothing of the new
                  speed, so its last state goes to the observers again and the now playing info is sent with the new rate
                  (takeUp), for the lyrics that sleep until the next line and the system's bar. In a Mix crossfade both songs come out of the one
                  mixer, so the old one's end plays at the new one's speed. The hold on the cover is no choice of a speed
                  (SGPlayerHoldSpeed): lifted, it goes to the speed of the song playing by then. A new
                  format on either side of the output while it runs (a route to another rate, Spotify handing it
                  another one) makes the unit again for it, and until then the sound passes as it is. harness/speed's
                  `two` runs a 44.1 and a 48 kHz chain at once. Under the
                  sliders a Reverb slider sets the audio effects' reverb amount (spotifyglass.dsp.reverb.amount), turning
                  the effects and the reverb on with it. The block goes into Spotify's own context menu sheet
                  and is drawn from its own measures, not the Kit's, so it sits there under either look. Tested on the
                  Mac against harness/pitch/ and in the simulator against harness/speed/ and harness/menu/. Right under
                  the block is a Karaoke switch with the vocals' level under it while it is on, under either look, only while Karaoke can run on what plays (SGSingMenuOffered: its
                  voice model is in, a song plays on this iPhone, not over AirPlay); in the redesign's ⋯ menu Karaoke is the row after
                  Speed, Pitch & Reverb, On or Off under its name, or the Karaoke page's words where it is on and the song plays as it is, such as Too slow (PlayerMenu.m; harness/system-menu's `karaoke`).
                  It opens a popover (KaraokePanel.m, harness/menu's `singpanel`) with the switch, the vocals' level and, with Instruments or Combined, the
                  drums', the bass's and the rest's. A level moved off as recorded turns Karaoke on. Combined runs Instruments while those three are on
                  screen and Karaoke is on (SGSingInstrumentsShown), but at As sung Karaoke rests all the same. What comes up that Karaoke cannot run on dims the levels and says why (SGSingRefusedText). Under the
                  redesign, with the player's background Fluid or Animated, a row under the block switches Animated
                  artwork at once, through functions the redesign's PlayerMotion.x defines. The redesign shows that
                  sheet as the system menu (Redesigned/ContextMenu), whose own items stand in for the block, so the
                  block stays out of it unless the sheet itself is shown (SGPlayerMenuReplaced). Switch to video,
                  the chip over the title of a song with a music video, is hidden under either look on request
                  (VideoSwitch.x, spotifyglass.hide.videoSwitch), by its identifier in FloatingElementsUnit: the view around
                  it is made clear, since Spotify sets the chip's own alpha back at a change of track.
                  Picture in Picture (VideoPiP.x, spotifyglass.pictureInPicture, on until switched off) is Spotify's own:
                  the switch only answers whether the player's video surface allows it, which Spotify leaves to a server
                  flag on the iPhone and refuses for music videos on the iPad. It applies from the next video. The lyrics' own
                  window is LyricsPiP/.
                  Tap the cover for full screen, off (spotifyglass.hide.fullScreenCover), stops a tap on the cover from opening
                  Spotify's full screen cover, under either look: each look's handleTap hook on CoverArtTiltView
                  (PlayerGestures.x) returns before Spotify's, as it does while Double tap the player is on. Spotify's own flag
                  (cover_art_tilt_enabled) is left alone: with it off the cover is built without CoverArtTiltView,
                  and every hook on that view (the redesign's rounding and shadow, the hold to 2x) has nothing to reach.
                  Going back after a stray tap (GoBack.x): a tapped song of another album or playlist ends what played, and a
                  notice (SGAlbumQueueNotice with an action) goes back to the song and second for 6 s. It needs 30 s of
                  listening since the last choice, and stays away for Play buttons, episodes, songs from a search, the DJ, a Jam,
                  another device and an ad. An album left part way is kept there too (SGAlbumPlaces.h: on this iPhone, for
                  each account by SGAccount.x's hash, 100 albums, six weeks, never exported), and its page offers to go on:
                  a line under the redesign's header buttons (Redesigned/Album/AlbumContinue.m), a notice in the native look
                  (Native/Album/AlbumContinue.x). The rules are SGFollowing.m, tested on the Mac by harness/go-back/.
                  Every play command passes SPTEsperantoCosmosTransport's callSingle: with the method Play (a playlist's rows
                  reach no method of the player), and one that names the song which then plays is a tapped row.
                  SGPlayPlace (SGPlace.h) starts a context at a song and second, for any caller.
                  The sleep timer (SleepTimer.m, set from the Live Activity, PlayerMenu.m's Sleep Timer menu, or
                  PodcastSleepTimerSheet.x's End of chapter row on Spotify's sleep timer sheet) pauses Spotify at a time,
                  at the end of the track, at the end of the podcast chapter (PodcastChapters.m reads DisplaySegments,
                  PodcastSegments, and description timestamps via SGSpotifyMetadata only when the menu or sheet opens,
                  follows a new chapter if the listener seeks past the current chapter's end, or was within a second of it
                  when the timer was set (where the last one paused), but pauses when SponsorBlock's own skip passes it, hides End of chapter and
                  falls back to end of episode if chapters are absent or fail to load, and toggles off on a second tap in
                  Spotify's sheet), or at the end of the album or playlist, the last track of it found by the tracks to come
                  that are neither queued by hand nor autoplay's (SPTPlayerTrack's provider), with repeat off while
                  it waits and on again after, since a repeating queue does not mark its end. Over the last seconds (the Live Activity page's Fade out: Off,
                  10 s, 30 s, 1 minute or 2 minutes, 30 s unless picked; at the end of a track, over the whole track
                  when it is shorter) it fades the sound 60 dB through a gain of the mod's own, applied by SpeedPitch.x's notify on the music's RemoteIO unit (never the system
                  volume), and puts the gain back a second after the pause. Both timers check on a strict GCD timer, since
                  the main run loop's are throttled with the screen off, and wait in one go for a time far off. The
                  player's state, track or context lost for a moment is no end: the timer waits for it to come back.
                  Spotify's own timer, from the player's
                  ⋯ menu, fades by the same choice and gain (SpotifySleepTimer.m): the core reports it in the player's
                  state (SPTPlayerState's sleepTimer: type 1 at a timestamp, 2 at the end of the track), checked four
                  times a second while Spotify plays; Spotify pauses, the gain is held down from its end until that
                  pause and back a second later, at once on a cancel or a later time. It stands aside while the mod's
                  own timer runs and while Spotify's own Fade out flag (its DuckHandlerImpl's duck) is forced on.
                  Tested on the Mac against harness/sleep-timer/, the gain in the simulator against harness/speed/
                  Trim silence (TrimSilence.x, SGTrimSilence.m, spotifyglass.trimSilence, off until switched on; its row
                  is under SponsorBlock on Podcasts) leaves out part of the long pauses in podcasts and
                  audiobooks (spotify:episode:). Spotify's own flag for it,
                  ios-playbackcontrol-playbackspeed-impl.enable_trim_silence, does nothing on 9.1.78, 9.1.90 and 9.2.10:
                  its value is stored in the properties object and no code reads it. The trimmer sits right after
                  Spotify's mixer, before Karaoke's stage. 200 ms into a pause it pulls up to 2x, and when the next
                  word turns up in what it holds, or it holds a second, it goes there in a 20 ms crossfade, so 320 ms of
                  a pause always play and about half of a long one goes. A pause is a level near the show's own noise
                  floor and 22 dB under its speech; one with a moving level or a tone in it (a music bed) is left alone.
                  The chain never pulls more than 2x in all, so at the mod's 2x nothing is left out (an episode's own
                  speed is applied before the mixer and does not count). A pull that comes up short stops the reading
                  ahead for 1 to 10 s, and a buffering report for a minute, except in the 5 s after a seek or a new
                  episode, which only loads then. It stands aside for Karaoke and Lossless.
                  What is left out moves the position with no report, so SpeedPitch.x's own clock runs at 1x too while it
                  is on, reports go to the mod's observers again (SGReportPlayerStateAgain) and the lock screen is sent its
                  elapsed time once it is 2 s behind. Tested on the Mac against harness/trim-silence/.
                  Spotify's progress bar, in the now playing bar and the player, is drawn again only once the song has moved it a
                  pixel, or a second, in place of 20 times a second, and the times beside it are written out again only then
                  or when one of them shows another second (ProgressBarSteps.x).
                  What turns for ever on the page under the open player (a list's playing indicator, the ring of a waiting
                  download) stands still until the player starts to close: each frame of
                  it had the whole player drawn again. Hiding it is not enough, a hidden Lottie animation still asks for
                  frames (UnderPlayer.x).
                  Rewind after a pause (EpisodeStep.m, spotifyglass.episodeStep, on until switched off; its row is under Trim
                  silence): an episode (audiobook chapters too) starts 5 s earlier after 5 minutes, 10 s after an hour and
                  15 s after six. The last episode that stopped, its second and the time are stored
                  (spotifyglass.episodePause, with the account's hash: another account does not get it), so it holds after a
                  restart and with songs in between; it counts once,
                  half a second into the play, as Spotify reports a paused video episode as playing for a moment. No step
                  after a seek during the pause, on another Connect device, or where the episode starts earlier by itself
                  (Spotify's core has audiobook_enable_smart_resumption, set by its server). SponsorBlock and End of chapter
                  are told, so neither takes it for the listener's seek, and it never goes back into a skipped segment.
                  When a sleep timer, the mod's or Spotify's, ended an episode, the next play offers the way back to
                  where the timer was set (EpisodeOffer.x, the notice of SGAlbumQueueNotice with an action): by a seek, or
                  with SGPlayPlace once another episode plays. With Spotify out of sight it waits ten minutes for it to come
                  to the front. It waits while the notice of a stray tap is up, comes back when another notice took its
                  place, and with a song playing by then it is kept for the next episode. Tested on the Mac by
                  harness/episode-step/.
    AudioEffects/ the audio effects on Spotify's sound (AudioEffects.h has the keys and the page's calls): a render
                  notify on the music's RemoteIO unit (SGPlayerMusicOutput, Shared/Player) runs each finished buffer through the mod's own engine, re-blocked to 1024 frames one block late,
                  in place (AudioEffects.x, SGDSPEngine.m), then hands it, mixed to mono, to one reader that only
                  reads it, switch on or off (SGAudioSetOutputReader: the player's Visualizer). The buffers are in the unit's output format, the
                  hardware's, not the client format Spotify sets. The music can move to another output while the old
                  one's render is still in the notify, so a flag lets one render thread in at a time and the other's
                  buffer passes untouched: one engine never runs on two threads. A flat Graphic EQ curve installs no
                  stage, the compander with every amount at 0 is not run, and a frequency a GraphicEQ text gives twice
                  keeps the gain given last (SGDSPFilters.m). The effects are the SGDSP*.m files, on Accelerate,
                  Apple's Reverb2 unit, libbs2b and EEL2 (vendor/audio). A Liveprog script runs on the render
                  thread with a limit on its steps for each block (SGDSPLiveprog.m); one that passes it is
                  turned off and the page says so, as it does for an @init that never ends. Ambient sound (SGDSPAmbient.m) adds rain,
                  waves, wind or a colored noise to the music, made from random numbers as it plays, so there are no
                  sound files. It runs last, so no other effect changes it. Music Haptics
                  hears the music without it (SGAudioMusicAlone). Settings apply as they change, on a queue of
                  its own; the file effects read their files from Documents/Vitrine/Audio effects
                  (AudioEffectsFiles.m). Presets and Headphones (AudioEffectsPresets.h lists their files): seven
                  built-in presets over a reset that keep the Graphic EQ, the user's own as a copy of every dsp key, the
                  settings from before the page's first pick saved as one of them, Before presets, and AutoEq's
                  corrections, its INDEX.md fetched from GitHub and cached a month in Caches/Vitrine/AutoEq, a
                  headphone's GraphicEQ file put into the Graphic EQ (AutoEq.m), None taking it off; a pick turns the
                  master switch on. A pick can be kept per output (spotifyglass.audioOutputs, by the port's UID): on
                  every AVAudioSessionRouteChangeNotification to another output (AudioEffects.x), a remembered output
                  gets its correction or None, and on any other output a correction that came on for one goes. The
                  user's own Graphic EQ (text, headphone and switch) that such a correction replaced is kept in
                  spotifyglass.audioOutputs.own, over launches too, and comes back when the correction goes; text written
                  over the correction is the user's and stays. A launch on the output of last time changes nothing.
                  A pick made with nothing remembered and a curve of the user's own stay, and the master switch is
                  never touched. Checked on the Mac by `harness/audio-effects/build.sh route`. A balance, -100 to 100,
                  is kept the same way for each output (spotifyglass.audioBalance, {UID: percent}, no entry for
                  centre; the slider is off until an output is known): SGDSPEngineSetBalance turns the far side down
                  after the effects and before the limiter, over a block, and does no work at centre; it is set when
                  the engine starts, and alone (SGDSPApply(SGKeyDSPBalance)) when the output changes
                  (SGAutoEqOutputChanged) or the slider moves, and only sounds while the master switch is on. The
                  engine's side is checked by `harness/audio-effects/build.sh` (checkBalance); route.m does not
                  check it.
                  An output can also keep a preset, built-in or one of the user's, by its name (spotifyglass.audioOutputPresets,
                  {UID: preset name}). It is picked in the "Preset for this output" row of the Audio effects page's Output
                  control section, for the output playing now, and the pick loads at once; picking the preset the output
                  already has does nothing. When audio moves to that output
                  the preset loads again and replaces the effects' settings, edits made since included. Every such load
                  first saves what it replaces as Before presets, as the Presets page does, so it can be undone. It turns nothing
                  on: with the master switch off it is loaded and not heard. The output's own remembered correction is
                  applied after it: a remembered correction replaces the preset's Graphic EQ, a remembered None turns the
                  Graphic EQ off, and an output with nothing remembered keeps the Graphic EQ of one of the user's presets (a built-in preset has none
                  and leaves the Graphic EQ alone). A pick in the row leaves the same result as a move, and None in the row
                  removes the output's preset.
                  A launch is a move only when the output differs from the last one (spotifyglass.audioOutputLast), so
                  relaunching on the same output keeps the edits. A preset that was deleted or renamed no longer matches
                  its name: the row shows None and the entry is removed at the next move to that output.
                  Checked on the Mac by `harness/audio-effects/build.sh route`.
                  Tested on the Mac against harness/audio-effects/ and harness/autoeq/, the hook in the simulator
                  against its sim/, the page against harness/audio-effects-page/
    AutoMix/      Spotify's own Automix and Crossfade, which its player core does, set from one page (AutoMix.h lists
                  its files): Style picks Beat-matched (Automix and crossfade on) or Crossfade (Automix off), Blend
                  length is Spotify's crossfade time (1 to 12 s, kept in milliseconds as Spotify does). Every write goes
                  through Spotify's preferences object (SpotifyPrefs/), so Settings > Playback shows the same values,
                  and the player takes a change at the next track change, with no restart. Turning the switch on saves
                  Spotify's three settings; turning it off puts them back, and so does Reset all settings. A switch
                  flipped before Spotify has read its settings takes effect once it has. While the switch
                  is on, one log line per track change (the probe) gives the current and next track's automix.* and md_*
                  metadata and the settings, and how much of the last song was left: about the blend length when the
                  songs overlapped (7 s on 9.1.78), 0 when they did not (9.1.90 in the simulator, 2026-12-22; see
                  Vitrine DJ)
    SpotifyMetadata/ what the mod asks Spotify's own servers about its catalog, with the headers of Spotify's own
                  requests (SpotifyMetadata.h): an album's track URIs from context-resolve, which AlbumQueue/ uses too, and
                  messages about tracks from extended-metadata (SGExtendedMetadata.m builds the request and reads the
                  reply). Music Haptics takes a track's ISRC from it, the redesign's album page each track's play count
                  (SGPlayCounts.m: extension kind 185, OnPlatformReputationTrait, field 3), and its podcast page the show's large cover (SGShowCover.m: kind 11, ShowV4). Checked by harness/haptics/track.m and
                  harness/album-queue/
    SpotifyPrefs/ Spotify's preferences object, the one Settings > Playback writes, captured as Spotify makes it at
                  launch, for Lossless's streaming quality and AutoMix. Its user's settings read 0 until they are read
                  in, about 3 s into a launch, so SGSpotifyPreferences is nil until the playback speed (a percent, never
                  0) is set; then what Lossless and AutoMix left to do is done.
                  Each getter waits for Spotify's CoreThread, which can be held up while the sound starts: main then
                  waited until CoreAudio aborted Spotify (once, simulator). So what comes with a song or a timer reads them on SGSpotifyPreferencesQueue, and the DJ and
                  AutoMix's page and probe use the last Automix and Crossfade read (SGSpotifyKeptBlends)
    ModelDownload/ files a feature runs on, downloaded by choice: the store that downloads, checks, keeps and removes
                  them (SGModelStore.m), and the card that shows it (SGModelPicker.m). Karaoke's voice models and Vitrine DJ's match files use it.
                  iOS runs the requests (a background URLSession named after the app's own bundle id), all made at the start, as iOS puts off
                  the ones made in the background, so a download goes on with Spotify suspended or closed by iOS; SGModelBackground.x puts handleEventsForBackgroundURLSession on Spotify's app
                  delegate, takes the stores' sessions and passes every other one on, and the next launch picks the download up
                  from downloading.plist in the store's folder. Under LiveContainer they stop with the app.
                  Checked by harness/sing/download and harness/stage-page
    Sing/         Karaoke (Sing in the code and its keys), a song's vocals turned down while it plays (Sing.h lists
                  its files): the voice model Voice model chooses (spotifyglass.sing.model, read live: Best quality,
                  the default, is Mel-Band RoFormer, MIT, exported by Vitrine for the Neural Engine and palettized to
                  6 bits: separator-ane.mlmodelc, 210 MB; Light is the vocals of HiDolen's Mini-BS-RoFormer-18M, MIT,
                  exported in float16 by harness/sing/export_light.py with the same input and output:
                  separator-light.mlmodelc, 31 MB, more of the voice left in and the music dipping under it; Instruments is
                  SCNet, MIT, exported in float16 by harness/sing/export_stems.py: separator-stems.mlmodelc, 22 MB, which finds
                  the drums and the bass besides the vocals, so the page shows a level for each and for the rest of the song
                  (SGSingSeparator tells from the name of a model's output which kind it is and which STFT it takes); Combined has no files of its own and
                  runs two of them for each window, Best quality and then Instruments on what that leaves, so it has Instruments' levels,
                  needs both downloads (232 MB, only the missing one fetched) and counts both models' time as the window's; the three from
                  the same Hugging Face repo, each with its own pins, staging folder, resume data and paused
                  bytes; on a FLEX build a copy of the chosen one in Sing/dev/<its folder> comes first; a switch
                  stops a running download, keeping what came in, and Sing.x loads the chosen model at once, no
                  restart, or lets the old one go if the chosen one is not downloaded) downloaded and checked file by
                  file over Wi-Fi unless cellular is allowed,
                  a stop keeping what came in for the next download to carry on from; the 489 MB model downloaded
                  before is kept and loaded on the CPU alone until this one is in (the Voice model card then
                  offers Update), and deleted as its download ends or at a launch that finds both
                  (SGSingRemoveOldModel, which logs the space freed), Sing moving to the new one at its next load;
                  loaded only while Spotify
                  is active (SGSingLoader.m), on any iPhone with iOS 18, a CPU copy first and warmed, only with 1 GB left to the
                  process (0.4 GB for Light and Instruments, and 1.6 or 0.65 GB beside a load still out, Combined's Instruments its own room, once the voice model is in; no floor on the iPhone's memory: both copies warm add 0.1 GB of footprint), then on Automatic, where the iPhone has a
                  Neural Engine, a Neural Engine copy of the same model beside it, which takes every window once it is
                  in, in the background too, one load of each copy at a time and each with a deadline, kept a minute after the mic goes off; the
                  Neural Engine copy loads only with 0.5 GB left to the process (0.25 GB for Light and Instruments), looked at again at
                  each return to Spotify, its first load after every install
                  compiling it for up to ten minutes while Karaoke runs on the CPU (while it loads, the CPU's falling
                  behind spends none of the 8 s after which Karaoke gives a song up, nor counts toward its three in a
                  row), unless Prepare after updates (on by default) compiled it already: with the model in and the mic off, 15 s after
                  Spotify comes to the front and below the thermal state Serious, the Neural Engine copy alone loads once for this
                  iOS and install and is let go (22 s on a fair iPhone 15 Pro, 48-65 s on a serious one; a want meanwhile takes that
                  load over), so the mic's copy loads in 0.3 s; Combined's
                  Instruments loads beside the voice model only while a level or place of the drums, the bass or the rest, or a page with
                  their controls, needs it, stops at once after and is kept a minute; Karaoke's status reads "On, Neural Engine" or "On, CPU", and "Off ·
                  preparing for the Neural Engine" while it compiles ahead, and it is dropped for the launch, the CPU copy carrying on, once it fails to load, warm up or
                  run a window (one that falls behind keeps its place); Runs on is Automatic or CPU only, the GPU and
                  Neural Engine choices stored before read as Automatic; the STFT around it on Accelerate,
                  and an engine that stands in Speed and pitch's chain between Spotify's mixer and its output
                  (SGPlayerSetStage), pulls the mixer a few seconds ahead of what plays, never past sound Spotify has not
                  decoded yet (a part of a pull ahead its mixer marks silent is left out of the lead and read again at the
                  next render, so a slow network fills the lead more slowly and a stall plays through on it; "sing: read
                  ahead:" in the log, the first three times and then a count a minute), separates two-second windows
                  there on a worker thread and mixes the vocals down on the render thread. Spotify's clock has the lead
                  taken off (SPTPlayerState's positionAsOfTimestamp): the lead held when that line of the clock began
                  (the same position run on at the same speed, however often a state is stamped again), less what was
                  dropped since, as the player reports on a change and not as it plays (SGSingLeadOf, read by every
                  correction); run on (-position), the lead comes off after running on and never below 0, so a track
                  reached as the last one ends, reported while the lead still holds that end, stays at 0 until its first
                  frame plays rather than running on from the title change (every 5 s a "sing: clock:" log line sets Spotify's clock against what the engine pulled
                  and played, and every lyrics seek logs where it was sent and where it landed), and a seek, a skip or a stop drops it.
                  Until the seek or skip lands (Spotify reports the target or the new track, or 5 s pass) nothing is
                  read ahead, as Spotify's mixer still hands over what came before it; the queue's next track arriving
                  up to 12 s early is crossfade and keeps the lead, another track arriving early drops it; on the
                  queue's last track (no next, no repeat) the lead drains at half speed so it has played out a second
                  before Spotify's decoder reaches the end (SGSingEngineSetLeadCap). Not separating (stopped, held, resting at As sung,
                  standing aside), the engine plays the lead it holds on as it is, dry, the clock still corrected, so no
                  part of the song is skipped; it lets it go at a pause, where Sing.x seeks Spotify back to what was
                  heard (and so when the headphones it played on go), or with a seek, a skip or the output stopping, and builds one only when it separates.
                  Karaoke stands aside, the model kept, over AirPlay, for what is not a song, and while Spotify plays
                  but its output has not rendered for 3 s (Connect to another device: "Not on this iPhone"); an
                  interruption (a call, Siri, another app's audio) holds the worker and keeps the lead until iOS says it
                  ended or the sound comes back, Spotify deciding whether to resume. At As
                  sung with nothing on the stage it rests (held as for the heat, the model kept a minute as for a mic
                  switched off, "sing: rests" in the log) unless the Karaoke page's card is on screen with Spotify in
                  front: its reads of its two lines (SGSingReadLevels; the card's traces, not the lyrics, which are no
                  viewer) keep Karaoke separating the playing song, so the lines move and the slider is heard at once
                  ("sing: separates again"), and a second after the page is popped, covered or in the background it
                  rests again. Three settings follow the song's timed lyrics (SingParts.m says who sings when,
                  Sing.x's updatePart acts on it), all off until chosen, and only with the vocals below As sung. Your
                  part (spotifyglass.sing.part) takes out one singer of a duet and leaves the other. The singers are
                  told apart by the lines' voice, in the order heard, or by their align where the lyrics name none; a
                  line everyone sings (Apple's v1000) is always the user's. Keep backing vocals leaves them in where
                  no lead is sung over them. Rest in long breaks lets the model rest where nothing is sung for 8 s or
                  more (SGSingEngineSetBreak). It rests through the other singer's long parts whatever that switch
                  says, and never near a line, within 12 s of either end of the song (a crossfade may play another one
                  there), with the stage in use or with an instrument below 1. A song with no timed lyrics plays as
                  with all three off. From the thermal state Serious up Karaoke is held and lets the model go,
                  unless Ignore heat warnings is on, and runs again at Fair. The
                  stage (SGSingStage.m the sound, StageSettings.m and SGStageView.m the page) places each part the model
                  tells apart around the listener, in a venue; the engine runs while Karaoke or the stage is on
                  (SGSingRuns), Karaoke's levels only while Karaoke is. Each part has a home where it plays exactly as the
                  song has it, so with all of them home, Venue off, the width at 100% and no head to follow nothing is done
                  to the song and the model rests. Head tracking counts only while motion comes (readHead): on the speaker,
                  without Motion & Fitness or with iOS's own spatial audio the model rests all the same. Stage is a switch
                  of its own, apart from the Karaoke mic, also for a user carried over from Spatial voice. Moved, a part's
                  middle is panned at equal power, the far ear up to 0.65 ms late and low-passed, louder near and quieter
                  far; under 150 Hz all but the voice stays in the middle. The Light and Best quality models give the voice
                  alone, so the rest is one part, the band; Instruments and Combined give every part. The venues (Voice only, Studio, Club, Concert hall, Open air;
                  stored by number) are early reflections and a feedback delay network of Vitrine's own. Head tracking turns
                  the whole stage off HeadGestures' yaw and a front that follows the head (Recenter, 5 s unless set), and
                  stands down for iOS's own spatial audio, which the line under the drawing then says, as it does with
                  Motion & Fitness off. While the page is on screen with Stage on the engine separates whatever is on the
                  stage (SGStageShown), as it does for the Karaoke page's lines, so the first part dragged is heard at once;
                  until then the Status row says what it waits for. The drawing (SGStageArt.m the floor, the parts and the
                  venues, all paths) lights each part by its own loudness, read with SGStageReadLoudness 10 times a second
                  (the engine's worker has measured it, so a read is a few atomic loads), only while the page is in a
                  window, the parts are heard apart (SGStageSounds) and Spotify is not in the background. Paused, too slow,
                  held or failed, in Low Power Mode and under Reduce Motion nothing is read, and the lights fade to their
                  rest. The stage took over Spatial voice, whose switch, distance, room, front and width keys it keeps: at
                  launch Sing.x's takeOverSpatialVoice stores what that had on by default for a user who had it on (or
                  switches the stage off where Karaoke was off, as it was not heard then).
                  What the model finds in a song is kept (SGSingCache.m, always on), so a song sung again plays without it:
                  no sound, but how the model turned the song's spectrum into each part (592 bands every 23 ms, loudness
                  and phase in a byte) beside a print of the sound, in one file a song and model under Caches/Vitrine/Sing,
                  about 2.5 MB for four minutes. SGSingMasks.m finds the place in the song by the print, to the sample,
                  within 3 s of Spotify's position, and gives nothing where the sound does not match it, so another
                  recording under the same track, or a crossfade, goes to the model. Each window looks there first, and the
                  model runs for the gaps only, which are kept in turn. A window of silence is kept as silence without a run. The model is loaded only when sound that is not kept
                  comes within 25 s, and let go once none does for 60 s; as Spotify leaves the front it is loaded unless the
                  song is kept and the queue's last, since no load starts in the background. Written every 40 s of new song,
                  at a pause and as Spotify leaves the front, at QOS_CLASS_UTILITY; a damaged end is cut off; past 500 MB
                  the songs played longest ago go. Windows rested through in long breaks are not kept. Heat holds Karaoke
                  for a kept song too. "sing: 212 of 240 s from the cache" in the log, once a track. The Karaoke page's
                  Saved Karaoke row shows the count and size and deletes them.
                  The mic is on the redesign's lyrics (Redesigned/Lyrics/SGRSingButton.m). Tested on the Mac
                  against harness/sing/ (the lead, its cap, a slow decoder, a track boundary, the stage and its front without the model: `build/sing spatial`, or `check.sh` for the same checks side by side; who sings when: `parts/run.sh`; the
                  model as both copies with `ane`, as the CPU's alone with `cpu`), the download against its download/
                  (`update` for the old model kept until it, `dev` for the dev folder), the pages in the simulator against harness/stage-page/
    Haptics/      Vibrations (Haptics.h lists its files): a tap of UIKit's feedback generators for the player's and the now
                  playing bar's controls, the scrubber's tenths, chorus starts and ends, the same grab, tenths, ends and release on the
                  redesigned player's volume slider under a finger, with one heavy tap of its own at full volume (Redesigned/Player/PlayerVolume.m), the redesign's landscape player's play, previous, next and progress bar,
                  which carry no identifier of Spotify's and play their own (PlayerLandscape.x, PlayerScrubber.m), cover swipes, gestures and the lyrics page's tap to
                  seek, at the strength set for them (ControlHaptics.x, SGFeedback.m), with a light one as a
                  finger opens another tab or taps the open one to go to the top of its list (TabHaptics.m); and Music Haptics, Core Haptics
                  playing along with the song: the music's RemoteIO output unit (SGPlayerMusicOutput, Shared/Player)
                  gets a render notify, the samples, in the unit's output format (the hardware's), go through a drum
                  and bass analyzer on the render thread, one thread at a time as in AudioEffects/ (SGMusicAnalyzer.m,
                  plain C), and a thread of its own schedules
                  the taps and the rumble for when the sound is heard, at their strength and leaving out what Follows
                  leaves out (MusicHaptics.x). Everything applies at once; nothing plays while Spotify is not the active
                  app. Beside it, In the background (iOS 18 and up) asks Spotify's extended-metadata for the track's
                  ISRC with Spotify's own spclient headers, asks Apple Music's catalog for that ISRC (the phone's own country first, then the US), and names the
                  matched song's catalog id (same ISRC, length within 2 s, a haptic track) or else the ISRC in the now
                  playing info for iOS's own Music Haptics, which plays on the lock screen and in other apps too
                  (SystemMusicHaptics.x, its pure steps in SGHapticTrack.m). Both may be on: while iOS reports the named song
                  playing, the mod's own stays quiet, since iOS plays the track in front of Spotify too, and also while
                  it asks (10 s at most) and for 3 s after a song is named; with no report by then, once iOS has none,
                  while iOS's is paused in Control Center or in an install iOS does not list, the mod's own plays while
                  Spotify is in front. The analyzer is
                  scored on the Mac against harness/haptics/, as are the pure steps (build/track), the hook, the two
                  switches, the stand-down and the move from the old choice in the simulator against its sim/, the
                  settings against harness/haptics-page/
    HeadGestures/ AirPods gestures (HeadGestures.h lists its files): CMHeadphoneMotionManager's attitudes, while the
                  switch is on and Spotify plays, read for a double nod and a shake, each doing what its pull-down
                  says: Nothing, back or forward 15 s, play or pause (which listens with the song paused too), next or
                  previous track, shuffle, repeat, or Like, which adds the track to Liked Songs through Spotify's
                  collection platform (addURL:showUIConfirmation:completion:); Like and Next track until changed. A
                  tone played through Spotify's playback session confirms each, whatever the Ring/Silent switch says,
                  unless Chime on activation is off (spotifyglass.headgestures.chime; Try it and teaching always sound).
                  Try it listens a few seconds and names in its row what it picked up, doing nothing to the song. A
                  sheet teaches one's own nod and shake, five of each after a tone, a ring showing the head live (a dot
                  that moves with it, ticks lighting toward where it went; SGHeadMotionListen) and five dots counting
                  what landed, with Redo last; the threshold kept is the one that fires on all five but one at least, the nod
                  stored before the shakes begin, so Cancel keeps it. Leaving Spotify stops the lesson, and Try again starts the
                  gesture over. Forget shows only while something is learned.
                  The one CMHeadphoneMotionManager is lent to other features
                  (SGHeadMotionListen: the stage), and runs for them with the switch off, the detector then
                  unfed. The detector is
                  tested on the Mac against harness/head-gestures/, the hook and the page in the simulator against its sim/
    LiveActivity/ a Live Activity on the lock screen and in the Dynamic Island in one of three views, the line being
                  sung with the next one under it, the tracks up next (a tap on one skipping ahead to it), or a control
                  menu of tabs, Controls (previous, play and pause, next, shuffle, repeat), Queue and a sleep Timer of
                  the mod's own (Player/SleepTimer.m: 15 min, 30 min, 1 hour, End of track, End of album) that fades
                  the sound out and pauses Spotify, and stays set when the card is switched off (LiveActivity.h lists its files): a timer polls the player and
                  sends a new state only when what the view shows changes, local updates only, no push, and asks ActivityKit
                  only then. It ticks four times a second in the lyrics view and once a second in the others. The card
                  is tinted with the cover's color and shows the cover itself, a JPEG of a few dozen pixels inside
                  the state, which ActivityKit caps at 4 KB (the bridge sends it without the cover when it would
                  not fit); the color is darkened to a luminance of 0.04 at most, so the white text keeps 4.5:1 on any
                  cover, and the cover is read only once the now playing title is the new track's. The page's options
                  ride in the state too, read on every tick, so they apply within a tick: the lines' alignment, what the
                  lyrics view shows on a track with no timed lyrics (a note under the track, or the track large), the
                  colors (Spotify's green; Artwork, the cover's color lightened to about the green's luminance in its
                  place; Plain, white on the system's own background), and the progress bar. Artwork off sends no
                  cover at all. The page's preview (SGLiveActivityPreview.m) is a mock of the card in UIKit, not the
                  widget, checked in the simulator against harness/live-activity-page/. Taps are
                  LiveActivityIntents run inside Spotify and take a second or two to show on the card. The widget is extension/LiveActivity; ActivityKit pairs the two
                  by the attributes' type in LiveActivityShared.swift, compiled into both. It starts only with Spotify
                  in front; its settings apply at once. It ends when Spotify is swiped away while running; killed
                  while suspended, Spotify cannot end it, so each state goes stale a minute on (an unchanged card is
                  sent again every 20 s) and a launch ends any left over before it starts a new one. The same folder
                  gives Siri, the Shortcuts app and the Action button Like This Song, Play or Pause, Next and Previous
                  Track, Start Vitrine DJ, Ask Vitrine DJ, Karaoke and Sleep Timer (AppShortcuts.swift lists them as Spotify's App Shortcuts), and iOS 18
                  controls for Control Center and the lock screen of Like, Vitrine DJ, Karaoke and the sleep timer
                  (extension/LiveActivity/Controls.swift), buttons, as the extension cannot read Karaoke's state. Each is
                  a LiveActivityIntent or AudioPlaybackIntent, so it runs inside Spotify, launched in the background
                  when needed, and LiveActivity.x answers it with the activity on or off, Like through
                  HeadGestures.x's collection platform and Karaoke through SGSetSingOn; the sleep timer (15 min, 30 min,
                  1 hour, End of track, End of album or Off) is the card's own, Player/SleepTimer.m, which keeps its
                  own clock with the activity off. The intent asks again for 8 s while the player is not up (the DJ's for 15 or 20 s, until its music plays),
                  then tells Siri to open Spotify. Checked in the simulator against harness/shortcuts/

    ListeningStats/ listening stats kept on the phone (ListeningStats.h lists its files): each music track timed while
                  it plays through PlayerState's observer and written to a text log in Application Support once it ran 30 s
                  or half the track (ListeningStats.x; not while Spotify buffers, as at a song it does not get to play; the
                  time between two reports of the player counts as at most the track once through, as Spotify can be suspended while another device plays; the song
                  that plays is written down too when Spotify ends or Vitrine's settings restart it, harness/restart/), Spotify's data export read in, either shape, loose or zipped, plays
                  already there skipped one for one, so quick repeats of a song stay (SGPlayLog.m; merge's comment in SGPlayLog.h
                  says what makes two plays the same), and a page (ListeningStatsPage.m) that opens one for today, the past week, month and year,
                  all time and two dates picked on it (SGPeriodPage.m): the listening time and plays, with those of as many days before
                  up to the same time of day, once the plays on record go back that far; bars of the listening time by day, month
                  or year, by weekday (the average of such a day, from two weeks on) and by hour (SGBarsChart.m); and the top tracks,
                  artists or albums, by plays or by listening time. A line of a top list opens all there is on record of that song, artist or album
                  (SGOnePage.m), and so does Your plays in the ⋯ menu of a song, album or artist when Your plays in menus is on (StatsMenu.x;
                  what the menu is for is read off its rows, SheetSong.swift, and the row shares the menu's foot with the mod's others, Core/SGMenuFooter.m). Periods begin at midnight and are cut by the calendar, so a day the clock changes on is one day,
                  the hours are those of the phone's time zone now, and a play counts as a whole at the moment it ended (SGTimes.m, which adds up 100,000 plays in a few ms). The log has no genres.
                  Over the tops of a period a chart shows which place its first five
                  tracks, artists or albums had on the days before (SGPlacesChart.m), and a line of a top list has an arrow with
                  the places gained or lost since the chart's first day, or New. A day's place is the one the page would have shown
                  that day: SGStats.m adds up the period ending on each of the 7 to 13 days in one pass over the plays, off the main
                  thread (100,000 plays in 0.1 to 0.2 s on a Mac), and the page keeps the result until a play comes in or ten minutes
                  passed. With too little history to compare, a row says the day the chart starts. All time has no arrows.
                  Recently played on that page lists every play in the log, the newest first, day by day (SGRecentPage.m; the idea is
                  michaelmelita1's). A tap plays the song (SGPlaySong, Player/SGPlace.m). Spotify is asked for the covers of the rows on
                  screen only, in one request at a time and never while the list coasts. A play of the basic export has no address: it takes
                  that of the same song elsewhere in the log, and without one a tap says to search for it.
                  Plays from other devices, off until switched on (OtherDevices.m, SGOtherPlays.m): the list of recent plays that
                  Spotify's Recents page shows (GET playlist/v2/list/recents/page) is asked for as the page opens, at most once an hour, and
                  kept in Vitrine/OtherDevices.tsv, never in the log. An entry is a song and the moment the next one began; it names no
                  device and no listened time. SGOtherPlays.h has the rules: which entries are the phone's own plays, what an export
                  takes over, and the time: a song whose gap to the one before is its length was heard whole, and every other play counts
                  with no time, as a pause cannot be told from listening. A song played again in one sitting is listed once, so repeats are missing.
                  The file also keeps when this phone left a song it did not count or had paused, to know its entry by, and when Record
                  plays was off. The export and Vitrine DJ take only the log's own plays.
                  The plays are not in the settings backup, so the page's Export
                  listening history shares them as a Streaming_History_Audio file of Spotify's extended streaming history
                  shape, oldest first (SGExtendedHistoryJSON, built off the main thread; a play the recorder counted
                  under 30 s is marked vitrine_counted, or the import would drop it as a skip), which the import reads back and
                  which adds nothing imported again. Tested on the Mac against harness/listening-stats/, the page and the recorder in the
                  simulator against its sim/
    Connect/      Connect speakers on the Wi-Fi for a build signed without the multicast entitlement (Connect.h lists
                  its files): Bonjour, which needs only NSBonjourServices (plist/, merged with Spotify's own list by
                  pipeline.sh) and the Local Network permission, finds and resolves _spotify-connect._tcp; Spotify's
                  imports of sendto, sendmsg and recvfrom are rebound, a Connect query the system refused is sent by
                  unicast to each receiver's port 5353 instead, and each answer is passed to Spotify's socket over
                  loopback with recvfrom reporting the receiver as its source. Spotify asks the same question from four
                  sockets, two for each address family, every two seconds or so; it is relayed once every 3 s for each
                  family (on a busy Wi-Fi with 21 receivers, 124 rounds a minute became 31), and a new question goes at once. In the
                  background it is relayed once a minute, and never with no receiver known; a failed Bonjour browse, which is
                  what a denied Local Network permission gives, is tried again five times in a minute and a half and then when
                  Spotify next comes to the front. No setting. Tested on the Mac against
                  harness/connect/
                  Google's Cast SDK (seen on 9.1.90; it was not running when 9.2.10 was tried) asked every Cast device again every two seconds in the
                  background; its scan is left out there unless there is a Cast session (CastScan.x). harness/cast/
    AppIcon/      the home screen icon, picked on the Appearance page from the alternate icons the IPA carries
                  (Vitrine's, which pipeline.sh adds from icons/, EeveeSpotify's with
                  --eevee-icons, and any other mod's), each with its picture; iOS keeps the choice, so the row reads it back from iOS rather than from the settings
    Fonts/        one font for the whole app (Fonts.x), chosen on the Appearance page under either look, and a font
                  file of the user's own as one of the choices (FontImport.m)
    KeyCommands/  keyboard shortcuts for an iPad or a phone with a keyboard, the Music app's: Space plays or pauses,
                  ⌘→ and ⌘← skip, added to the root view controller's commands and given back while text is typed
    LyricsMeanings/ what the lines mean: Genius's annotations on the song, from its web endpoints, which take no key,
                  matched by their text to the lines the lyrics view shows, whichever source those came from
    SongDNA/      Spotify's SongDNA flags forced on while Spoof Premium is on (SongDNA.x)
    Toasts/       Spotify's toast timer put in the run loop's common modes as well, so a toast goes when its time is
                  up while a finger holds the screen (ToastTimer.x)
    RatingPrompt/ Spotify's own rate-the-app prompt never shown: its service is kept from starting the controller that
                  asks (RatingPrompt.x)
    Lossless/     a local FLAC or ALAC file of the same recording played in place of Spotify's sound (SGLossless.h
                  lists its files); see Lossless below
    Pixie/        Pixie's functions that either look calls, found with dlsym as Pixie may not be in the IPA (the
                  player menu's track download, the artist header's picker; PixieDownloads.h), and the lyrics of
                  Pixie's downloads written into Spotify's offline lyrics table (OfflineLyrics.x), and Pixie's list in Spotify's
                  Download Center (DownloadCenter.x); see docs/pixie.md

    VitrineDJ/    a DJ made on the phone, played in Spotify's DJ screen in place of Spotify's own: the picker
                  (SGDJSets.m), what a request means (SGDJRequest.m, SGDJReading.swift), the sentences and the voice
                  that says them (SGDJLines.m, SGDJVoice.m, SGDJTalk.m), Spotify's two messages it answers (SGDJMessages.m), what it
                  remembers (SGDJMemory.m), the sessions and hooks (VitrineDJ.x), the heading with its menu and the greeting (DJLabels.x), the region dialog closed (RegionDialog.x),
                  and the match files, downloaded by choice, with which songs that go together are picked (SGDJMatch.m, SGDJMatches.m); see Vitrine DJ below. Checked by harness/vitrine-dj/

Native:

    Appearance/   AMOLED (Amoled.x), the accent color (Accent.x), the soft top edge (EdgeEffect.x), and Repaint.x, which
                  keeps what the native tweaks stripped transparent
    Navbar/       Spotify's tab bar composed (Navbar.x, NavbarLayout.m, hooked from TabBarHooks.x), the Navbar and Add a tab pages
    NowPlayingBar/ the device button hidden, the bar's flags
    NowPlaying/   the Next DJ Set button drawn for this look (DJQueueButton.m); playing it and when it shows are Shared's
    Player/       the full screen player (Player.x), its cards and buttons hidden and a hidden lyric preview's room given
                  to the cover (PlayerDeclutter.x), the glass lyrics card (LyricsCard.x), the gestures' hookup and the hold
                  on either side of the cover that plays at 2x until the finger lifts (PlayerGestures.x), the list's pull
                  held off while the progress bar is scrubbed (PlayerScrub.x), the Queue & devices flags. The scrub and
                  the cover's room are checked in the simulator against harness/native-player/
    Lyrics/       the full screen lyrics page on glass, and a tap on the lyrics' footer opening the pages a credit
                  links to (LyricsPage.x)
    LocalFiles/   a lyrics button on the player's footer for a local file with an LRC file linked to it, a fifth of the
                  way in from the leading edge, which opens a page of the lines on black that follows the song
                  (LocalLyrics.h lists its files); the file's metadata says has_lyrics. Checked in the simulator
                  against harness/local-files/lyrics/. And the file's own cover where the player shows
                  Spotify's placeholder (LocalCover.x)
    Home/         the Home gradient, Home's sections and pills hidden (HomeDeclutter.x; the previews are taken out of the feed, as the
                  redesign's are: Shared/AdBlock/HomePreviews.m), the Home and Library pages
    Playlist/     the playlist header and pills, hidden one switch each
    Artist/       Pixie's optional artist picker opens from the header when its presenter is loaded, the artist
                  URI resolves and there is room beside More. The redesign checks the same presenter in its own
                  header. Both pass the artist URI, display name and presenting controller.
    Album/, Artist/ their pages' parts hidden, and the cover or photo behind their headers

Redesigned:

    Kit/          what the redesign builds on (SGRKit.h lists it), the flags it forces (SGRedesign.h, SGRGlassDesign.x for
                  Spotify's own glass design), its repaint hook (SGRRepaint.x), soft top edge (hard where a page asks for
                  it, SGRHardTopEdge), AMOLED black (always on, SGRAmoled.x) and its own accent color (SGRAccent.x, stored
                  apart from the native look's). The playlist, album and artist pages take their field's color from the
                  cover's main color (checked on the Mac by harness/palette/), and come in whole: a black veil over the
                  page until the cover has been read, at most SGRFieldHoldLimit (1 s), then faded away (SGRField.h).
                  Those pages keep the color to the last song: a luminance of 0.08 at the top of the screen and 0.05 at its
                  foot (0.04 at the top with Increase Contrast), and never black, a black cover's being a dark gray
                  (SGRPageColorFor). Text under a title is SGRPageSecondary there, for 4.5:1. The player keeps its own limit
                  From iOS 26 on their name shows in the bar by where the page's own title is, over 24pt and the same way
                  down and up, on a shade in the page's color (SGRBarTitle.h, checked on the Mac by harness/bar-title/).
                  Spotify's own name there is one of two: a label in HeaderNavigationBar (album), masked, and the
                  navigation item's title (playlist, artist), which an empty title view stands in for
                  (SGRBarTitleItem.x gives it back when Spotify 9.2.10 takes it away)
                  The whole app turns sideways with a phone when Landscape app on the Appearance page is on
                  (`spotifyglass.redesign.landscape`, off by default, read at launch; with it off nothing is hooked, and an
                  iPad, whose Spotify turns by itself, does not show the row). iOS asks two objects which way the app may
                  turn: Pages/AppLandscape.x answers for Spotify's root controller, and SGROrientation.m for the app
                  delegate, which the sideways player uses too. Any other window, such as one of the mod's menus, gets the
                  root controller's answer, so it cannot turn an app that is to stay upright.
                  The app stays upright while signing in and while the player is open (the sideways player is a window of
                  its own, PlayerLandscape.x). It also stays upright under anything presented over it, with these exceptions,
                  listed in `turns()` in Pages/AppLandscape.x: Spotify's sheets, the system's menus, share sheet and alerts, and
                  the mod's own pages and popovers. So a camera, a web page or a system file or photo picker turns the app
                  upright until it closes, and so does the mod's own alert below iOS 26. To add a kind of screen, let it
                  turn in a test build, open it with the phone on its side, turn both ways, and keep it only if it looks right.
                  SGRSideways.h says whether a view is on its side and where a header goes then: an album, artist and
                  playlist put the cover beside the title and the buttons (SGRHeaderInfo's `leading`), since upright the
                  cover alone is taller than a phone on its side. A list at its top stays there through a turn, and a
                  scrolled playlist goes back to the song that was in the middle. The places are kept from before
                  the player opens too, since the app can turn twice under it. What a header measured of itself is dropped as a phone
                  turns back upright and as an iPad's page changes width (SGRForgetSideways). The sideways header follows a design by
                  the GitHub user michaelmelita1, from pull request 199
                  Where an album's or a playlist's page is at least 700 pt wide and wider than tall (an iPad on its side, an iPhone Duo
                  open on its side), it has two columns: the cover, the title and the buttons stay in a pane of ours, and the songs
                  scroll beside it (Kit/SGRWide.h, which has the size rule, checked by harness/wide-pages). The songs' part is
                  Spotify's own view with its leading constraint moved in, so Spotify lays the rows out at the narrower width: rows we
                  resized ourselves have frozen the iPad. A Duo's fold (SGFoldIn in Core/SGViewTree.h) is the split. Podcasts, Local
                  Files and the songs liked by one artist keep one column. Playlist/PlaylistWide.x keeps a playlist's header low
                  and its list's margins right
                  Below iOS 26 every UIAlertController (alert or action sheet) comes up as Telegram's alert, a glass
                  card with 35pt corners and capsule buttons (SGRAlertScreen.m, swapped in at presentViewController by
                  SGRAlertHook.x); the system's alert is never shown, its handlers and text fields are used as they are.
                  Buttons that do not fit the screen scroll, and Cancel stays under them.
                  The page behind it is only dimmed a little (kScrimAlert, kScrimSheet), never blurred
                  Spotify's own white pop-up dialogs (Get smoother transitions, Discard changes?, Make this playlist private?,
                  Update preferred location: id=PopUp.Dialog and PopUpConfirmationDialog, each in a window of its own) are
                  shown the same way below iOS 26: the window goes invisible the moment the dialog comes into it, the dialog's
                  title, text and buttons are read once Spotify has filled them in, and a UIAlertController made of them is
                  presented over the app's window (SGRDialogPopups.x), its actions firing Spotify's own buttons. Nothing of
                  Spotify's is repainted, so there is no frame of the white dialog first; one that cannot be read in a second
                  is shown as Spotify's and dressed. A dialog that was answered or given up is not read again while it stays up
                  Reduce Motion: what would move fades. SGRAnimateLayout puts the new layout in place at once under a picture of the
                  old one that fades in 0.2 s, and the player opens, closes and leaves a finger the same way (PlayerMorph.x's
                  "Reduce Motion"; Spotify 9.1.78's transition keeps Spotify's own slide). Text sizes: our text grows with the
                  system's up to a cap for each place (SGRFont's last argument), the page headers' and the lyric lines' into the
                  accessibility sizes. There a header's title takes up to three lines and an album's rows drop their number.
    Navbar/       the glass tab bar (TabBar.x) over its own composition (Navbar.x, NavbarLayout.m) and editor, the glass search field.
                  TabBarSystem.x does the same on UIKit's own bar, which Spotify 9.2.10 has on an iPhone Duo.
                  Spotify is made to leave the glass bar its height where its own bar is shorter (a phone with a home button,
                  Offline or Private Session under the bar), so the now playing bar and the pages move up with it. Under both
                  bars the pages fade to half black (SGRBarFade, the stock bar's own subview), unless the Navbar page's Fade under the bar is off (on by default; iOS 26's glass bar only, the capsule bar below iOS 26 keeps SGRLegacyBottomFade; the bar's next layout drops the fade, and Spotify's own stays hidden, so no fade at all). A page scrolled down
                  minimizes the bar to two circles, the first or current tab and the last, with the now playing card
                  between them, and a scroll back up, its top or another tab brings it back
                  (TabBarMinimize.x, MinimizeStep.h; the Tab bar & mini player page's Minimize on scroll). It stays minimized while the
                  player opens and closes; upright with Stay minimized in player off or under Reduce Motion, and always at an iPad's
                  width, the player brings it back too (SGRTabBarKeepsMinimized). On a phone on its side the bar is
                  minimized as soon as the app turns, whatever the tab bar switches say, so the bar and the card take one
                  row. A scroll up does not open it there. A tap on its circle, another tab or the search field does, and the
                  next scroll down minimizes it again (made for iOS 26's bar; the capsule bar below iOS 26 was not checked on its side). Spotify's container is no
                  UITabBarController, so UIKit's tabBarMinimizeBehavior and bottomAccessory cannot do it. On Spotify 9.2.10 with
                  iOS 27 they can: Apple's tab bar, a row of the same page, off unless set and read at launch, has Spotify make the
                  controller it makes on an iPhone Duo (TabBarUIKit.x; one of Spotify's 20 questions "is this a Duo?" is
                  answered yes, on the device, and the other 19 truly). UIKit then minimizes the bar, and an empty view as its
                  bottomAccessory says where the card stands. The mod's scroll steps and its spring do not run.
                  Each page is told its list (UIKit loses its own guess when a page above is closed), the accessory's own glass is
                  clear, and its height is taken out of the pages' insets, where Spotify's room for the card already is. UIKit opens
                  the bar again only at the top of a page or on a tap. Search field in the tab bar needs the mod's bar, so each of
                  the two rows turns the other off. An iPhone Duo has this bar already and gets no row.
                  (A minimized bar comes back when an iPad's window is widened past compact, SGRExpandInWideWindow. The capsule
                  bar below iOS 26 asks on every pass which page is on screen and lights its tab, except under a finger, for a
                  moment after a tap and while Create's menu is up: lightOpenTab in TabBarLegacy.x.) The bars,
                  their circles and the card move as one, on one spring of their own (SGRMotionBar, 0.26 s, no
                  overshoot; at once under Reduce Motion), from what is on screen, so a change turned back half way
                  carries on from there. Each glass tab carries its name for VoiceOver and the large content viewer, labels
                  hidden or not, and the leading circle says it shows all tabs. Laid out on
                  the Mac against harness/tabbar/ (`mini`; a tap on the leading circle `tap`, real flings that turn
                  the bar half way `turns`, a minimize from inside Spotify's own animations `nested`, every frame of
                  the move sampled `motion`), the scroll's steps checked by harness/tabbar/minimize-check.c
    NowPlayingBar/ the glass now playing bar (NowPlayingBar.x), with Spotify's device button on it hidden on request
                  (BarConnect.x, its own key and its own row on the Tab bar & mini player page, apart from the native look's). On an iPhone, and
                  an iPhone Duo while it is closed (SGRBarSlim), it is 48 pt high with a rounded square cover of 32 pt, and its
                  buttons are the device, play and Next; the Like button is an option, and the progress line stands in 24 pt from
                  each end. These are defaults: Compact mini player (not at the accessibility text sizes, where Spotify's card grows),
                  Artwork shape, Next button and Like button say otherwise, and Reset all settings, an iPad and an open Duo have the 56 pt card with Spotify's buttons and cover. The card's text is the Music
                  app's, the title over the artists with no device line, drawn inside Spotify's own text on each swipe page
                  so it slides and fades with it. A line too long for the card scrolls round only while the song plays and the page is in sight, not under the open player, and the two rest at the same
                  time, since a line that moves keeps the screen drawing (harness/tabbar/, marquee). Spotify lays a page out as "title • artists" over the device line or as
                  title over artists, and both are read. Above the bar the card is as wide as the glass bar's row under it
                  (SGRTabBarGlassRow, 21 pt in from each side where Spotify keeps 8; below iOS 26 no wider than that row or 360 pt, SGRTabPinnedCardWidth), as the Music app's mini player is. On an open iPhone Duo
                  it is wider and in the middle, and half open it stays on the half where Spotify puts it, as wide as that leaves. In the minimized row
                  the card drops its device and add buttons, faded out as it heads there and back in as it leaves. The compact card keeps both lines in the row, the 56 pt one only the title. In a Jam the
                  glass stays on the track and Spotify's Jam strip gets a pane of the same glass above it, and the fade under
                  the bars reaches above the strip while the card is above the bar; in the minimized row the card docks as it does outside a Jam and the strip
                  rides above it at its width (harness/tabbar/, jam). Another hat on the bar keeps the card above the tab bar.
                  While something bright is behind a pane, its glass is darkened by SGRBarDim, 45%, so that the artists' line
                  reads over a white cover (UIKit's luminance trackers under the pane, for the card a row of them close around its
                  two lines, so one cover there is enough, Core/SGBackdropLuma.m; always darkened where UIKit has none): at 82% white
                  it has 5:1 there, against 1.8:1 at 65% on the system's own glass (9.2.10, iOS 27); with Clear glass or Increase
                  Contrast it is 90% white. From iOS 26 the dark is the
                  glass's own tint (SGRBarTint, Navbar/TabBarColor.m), the same in the card, the Jam strip, the tab bar, the search
                  fields docked beside it, the stand-ins and the player's morph; below it SGRDarkenGlass's layer
                  Buttons in the cover's color (Player/PlayerCoverAccent.x) paints the card's lit device and like buttons too
                  In a wide window (an iPad on its side, where it stands beside the tab bar, and an iPhone Duo open on its side)
                  the card is up to 530 pt wide and has previous, next and the queue (SGRWideCardWidth, checked by
                  harness/tabbar/wide-card-check.c); upright it is Spotify's width with today's buttons
                  As another album starts to play, its cover moves once where Apple Music has an animated one
                  (BarMotion.m, on until switched off, on the Tab bar & mini player page), in the catalog's smallest
                  stream (SGMotionSmallCover). The next song of the same album, the minimized row and the open player leave it still
    ContextMenu/  the player's ⋯ and the pinned ⋯ on entity pages. On iOS 26 and later, UIKit presents the menus.
                  Earlier versions use the redesign's own dropdown for button-triggered menus, including an
                  anchored transition with Legacy Glass enabled. Both read Spotify's hidden sheet for row titles,
                  glyphs, enabled states and actions. The player's menu opens immediately and fills More from
                  cached rows until the sheet has loaded. Entity menus open after Spotify supplies their sheet.
                  Share, Add to Playlist and Add to Queue stand at its top, and Go to Album and Go to Artist under them, not
                  a second time under More (SGRMenuGoGroup). The last two are told by the item numbers of Spotify's rows
                  alone, 36 and 38 on 9.1.90 and 9.2.10, and are left out for a track whose sheet lacks them (a local
                  file). With several artists Spotify's row opens a page of them, which comes up as a menu.
                  From iOS 26 the ⋯ of a song or an episode in a list (albums, playlists, artists, shows, Search) opens the same
                  menu, and its row is lit while it is up, or its whole card where the row sits in one. The songs of a page have
                  the same rows, so the menu opens at the touch on those of the song before and takes its own 0.25 s later (9.2.10
                  and 9.1.90, simulator); the first menu of a kind of page waits for them. A pick waits for the song's own rows. While
                  one song's sheet is on its way, another song's ⋯ does nothing, or that sheet would be taken for its. If the
                  rows never come, Spotify's sheet is shown after 3 s. Queue rows have no ⋯. The menu
                  comes up over the ⋯, so a pick counts only 0.5 s after that: a second quick tap closes the menu.
                  A pick finds its row in the sheet again by title and identifier, and shows Spotify's sheet if the row is
                  gone. A menu says that its options did not load when the sheet has no rows after 4 s.
                  Close dismisses the hidden sheet, and picks that open a Spotify sheet keep that presentation.
                  On an iPad and an open iPhone Duo Spotify's sheets are popovers. UIKit presents a popover in the window of its
                  source view, so a sheet that goes up in another window gets the ⋯ as its source there (the hook on
                  NavigationUI_SheetImpl's TransitionController). On iPadOS 18 and older this is not done.
                  Spotify's sheets that only pick one value are menus too (SGRChoiceMenu.x): the library's sort, a playlist's
                  and Liked Songs' sort from iOS 26, and a show's sort and filter. The sheet comes up unseen, its rows are
                  read off it and a pick is made on it; a sheet that does not read, or a menu that does not come up, shows the
                  sheet (`redesign choice menu:` in the log). From iOS 26 the menu's button sits in a window of the mod's over
                  the app: UIKit presents a menu from its button's controller, and the sheet's is busy until its slide is over,
                  which held the menu back by half a second (iOS 27.0). That window also keeps a second quick tap from the page
                  behind, and a pick counts only 0.5 s after the menu, as under the ⋯. A page sheet also dims
                  the page under it from inside that page, so that dimming is masked while the menu is up.
    Player/       the redesigned full screen player (Player.h lists its files); its more button opens the system
                  menu (ContextMenu/), Spotify's rows and then Speed, Pitch & Reverb, which opens the sliders and
                  Pitch follows speed in a popover from the ⋯ (SpeedPitchMenu.x; below iOS 26 its background is the ⋯ menu's
                  glass, PlayerPanelGlass.m). Customize Player in the ⋯ (PlayerCustomize.m) opens the player's look in a glass
                  sheet that ends under the cover, so each pick is seen on the player above: Player style, Background, Cover
                  shape and Cover size; while a style covers the player only the style, and while the lyrics are open their
                  presets and the background. Its rows are the Player page's own and store where those do, and only what
                  applies at once is in it. A tap on the player closes it. On a phone on its side and on an iPad it is a
                  popover without the style. A hold on either side of the
                  cover plays at 2x until the finger lifts (PlayerArtwork.x), an octave higher while Pitch follows
                  speed is on. For a podcast episode the footer's lyrics button opens the episode's transcript:
                  Spotify's Read Along page (Transcript_ReadAlongImpl.ReadAlongViewController) at
                  spotify:readalong:<episode id>, the page the episode page's Episode Transcript row pushes
                  (PlayerFooter.x). Hide on the player's Shuffle and Repeat (spotifyglass.redesign.player.hideShuffle,
                  .hideRepeat, read at launch) take those buttons off the controls by alpha in their slots, as the
                  Music app keeps them off its own (PlayerControls.x). With both off, previous and next are
                  translated to 106 points either side of play, the Music app's spacing (issue #162). Device name
                  (PlayerDeviceName.m, off by default) writes the name of the headphones, speaker or other device under the
                  footer's device button, and under that of the Handheld and Deep water styles; the phone's own speaker has none,
                  and the landscape player always shows it. While a hidden one is on, a small disc
                  on the footer's queue button and its VoiceOver value say so (PlayerFooter.x).
                  A hidden one is in the ⋯ after Sleep Timer (PlayerMenu.m): Shuffle, and Repeat with its three states. It is
                  left out where Spotify refuses the change (the reasons in SPTPlayerRestrictions, asked as the menu
                  opens), for episodes and ads, and in Spotify's DJ and Vitrine DJ.
                  The queue button shows the queue in the
                  lyrics' place (PlayerQueue.m, on until switched off, spotifyglass.redesign.player.queue): what played, out of sight
                  above, then what the listener queued, the rest of the album or playlist and autoplay's. A tap plays a song, the handle
                  moves it inside its part, a swipe removes it, and Clear queue empties the listener's part. A held
                  row opens the system's menu: Move to Top (of its part), Go to Album, Go to Artist, Share and Remove, and for a song that
                  played Add to Queue in place of the first and the last. An episode has its show's name under its own and Go to Show
                  for the album and the artist. A file on the phone has no page and no link. VoiceOver has the
                  menu's actions, and Move up and Move down. Every edit goes through Shared/Player/SGQueueEdit.h, which fetches Spotify's queue again right before it writes
                  and writes nothing when that no longer begins with the songs shown (harness/queue-edit). The view is made as it opens and
                  let go as it closes. The switch at the end of the Autoplay heading (Shared/Player/Autoplay.h) is Spotify's own setting, the product
                  state's `autoplay`, which belongs to the account: only a tap writes it, Spotify's method sends it, and the view hears of a change
                  from Spotify's observer. While it is off, and until the list closes after it was, the heading stays without songs, and songs Spotify still has in its queue stay shown. It is
                  gone while personalized recommendations are off (`user_access_personalized_recs`), as Spotify disables its own, and for an episode.
                  An episode's transcript (Transcript_ReadAlongImpl.ReadAlongContentLayerCell, recorded on 9.1.90) is in the
                  cover's place with no cover anywhere, so the thumbnail fades in where it stands. With Spotify's DJ or Vitrine DJ, in a Jam and in landscape the button opens Spotify's page.
                  A Free account gets it too: Spotify's Reinvented Free player mode, whose units none of
                  the hooks reach, declines while the redesign runs, so the track falls to Spotify's other Free mode,
                  built from the units the redesign styles (PlayerFree.x, read from the binary, not yet seen on a Free
                  account). Animated artwork (PlayerMotion.x)
                  runs the clip edge to edge from the top over the color of its last rows drawn on down, with a blur coming in
                  from the seam under the controls and over the whole clip behind the lyrics. The clip and the cover
                  cross over as one comes and the other goes, the clip from its poster frame before the video has
                  decoded one, and the Fluid field under a clip holds still and, once the clip has faded in, is hidden
                  (SGRArtworkField's covered); the menu switches between Animated, Fluid, the Visualizer and Black without
                  a restart (not when the player launched on Still, Colors or Photo). The clip holds its frame while the song is paused, goes while
                  Spotify's music video shows, is given up when it has drawn nothing in 5 s on screen, and on a skip
                  stays a moment for the next track's to cross over it. Under Reduce Motion and in Low Power Mode no
                  clip plays: the cover stays over Fluid. A black gradient dims the clip by its brightness (the 75th
                  percentile of the linear luminance of three frames), so white text keeps 4.5:1 (7:1 with Increase
                  Contrast), from 0.10 to 0.80, only where text is: a band under the header and from above the title
                  down; behind the lyrics it covers the whole clip, 0.15 darker (issue #101). A track that changes
                  while the player cannot be seen (no window, or the app not in front) takes the last clip away at
                  once. Checked in the simulator against harness/player/ (`motion`). Cover shape at Full width
                  (spotifyglass.redesign.player.coverShape 2, iPhone only) gives a song without a clip its still cover the same way:
                  edge to edge from the top to the title, cut at its sides, eased into the field, which goes on under it, and kept as
                  one bitmap, so it adds no frame. It uses the 640 pixel picture the Kit has already read, fades away behind the lyrics
                  and the queue, and does not shrink on a pause. An episode, an ad, a music video, the DJ speaking, a cover under
                  300 pixels, a song with none and a player less than 1.6 times as tall as wide (an open iPhone Duo) keep the
                  rounded card. Checked against harness/player/ (`fill`). The Visualizer
                  (PlayerVisualiser.m) draws two soft hills of the song's spectrum across the foot of the player, the kick
                  a mound in the middle (the two bands under 80 Hz are left out, and the kick's bands stand at least as
                  tall as the bands beside them, so the middle is never a notch), as light in the cover's flow colors
                  added to the Fluid field held still (plusL, every color at one luminance with its saturation lifted, so
                  a red cover glows warm and a black one is a gray mist, never a silhouette), clear toward the tallest crest so a peak
                  thins out instead of ending in an edge, the front hill brightening on the kick, blurred behind the
                  lyrics: the audio effects'
                  render notify on the music's output hands what it plays, mixed to mono, to one reader (SGAudioSetOutputReader), and
                  SGRSpectrum.m cuts it into 24 bands with Accelerate's FFT on the render thread, without allocating or
                  locking, and publishes them atomically; a display link of at most 60 Hz (30 behind the lyrics, 15
                  with Reduce Motion, where the bands ease over seconds) draws them while the player is on screen,
                  Spotify is in front, the player is not opening or closing and Low Power Mode is off, and stops once
                  a paused song's hills have settled. The spectrum is checked on the Mac against harness/visualiser/,
                  the view in the simulator against harness/player/ (`visualiser`).
                  The top of the player and its title row are the Music app's (PlayerHeader.x): a grabber in place of the down
                  arrow, closing the player on a tap, and the ⋯ after the add button. Spotify's arrow and ⋯ stay in
                  their stacks at alpha 0 and do the work, so the styles, the landscape player and the menu still find
                  them. The room for the ⋯ is a margin in the title row's stack. Over a song that Vitrine DJ chose, an X stands before the add button, in a
                  spacing of that stack. The styles and the landscape player
                  keep buttons of their own. Checked against harness/player/ (`header`).
                  The title and the artist are in the Music app's type (PlayerTitle.x): SF 20 semibold over 20 regular,
                  the artist in a light tint of the player's color, and 17 over 15 beside the lyrics' cover. The type goes
                  onto the label inside each of Spotify's marquees right after Spotify writes it and before it measures it,
                  so its height follows. Spotify's label then stays at alpha 0, its fade mask off, and an SGMarqueeLabel draws the line
                  in the marquee's place, since Spotify's glides to the end and back, stands still while the song is paused and starts again as the player opens; beside the lyrics' cover it is given the room
                  the row has there (SGRPlayerTitleRoom). The styles keep their own type.
                  An explicit song's badge stands after the title in the artist's tint, and the title's window ends before it;
                  Spotify's own badge goes to alpha 0. Beside a Jam or a speed badge it stays Spotify's, before the artist.
                  Checked against harness/player/ (`title`).
                  Under the cover everything ends 32 points from the sides on an iPhone, and the title, the progress bar
                  and the controls stand up to 74 points higher than Spotify puts them (PlayerRows.m). Both are the
                  bottom stack's own: its margins, and its spacing after the progress bar and after the controls. The
                  cover keeps its size first, so a small screen, or a chip over the title, lifts them less or not at all; the empty row Spotify keeps after a
                  chip has gone is closed. A video's player and
                  an iPad's, which scroll, and the AI DJ's keep Spotify's measures.
                  A paused song's cover shrinks to 0.73 without a bounce and its shadow draws in; played again it goes a
                  tenth too far and settles (PlayerArtwork.x). Checked against harness/player/ (`rows`).
                  The player turns sideways with the phone onto a screen of its own (PlayerLandscape.x). That screen
                  is a separate window above Spotify's, and only it allows landscape, so Spotify's own windows stay
                  upright (unless Landscape app is on; see Kit/ above). The cover or its clip is on the leading side from edge to edge and fades into the field
                  toward the controls (PlayerLandscapeCover.m, one gradient mask, no blur). In a right to
                  left language ⋯ and + are on the left of the title, as upright. Beside it are
                  the title, the progress bar (PlayerScrubber.m), the controls and the volume (PlayerVolume.m, whose hidden
                  MPVolumeView keeps iOS's volume indicator away only while a row is in sight), or the lyrics in their
                  place. It opens as the phone turns with the player open, or as the player opens on a phone already
                  on its side; not under a sheet, nor over Spotify's music video unless the lyrics are open, and on an
                  iPad, where Spotify turns by itself, only for the lyrics. Whether the lyrics are open is the
                  portrait player's state, and add, shuffle, repeat, Connect, the queue and the ⋯ fire Spotify's
                  buttons there. So does a tap on the title or the artist: it fires the tap Spotify has on the upright one. A
                  swipe across the two skips; the upright title takes no swipe. A sheet of Spotify's turns the screen back, and so does its music video while the
                  lyrics are closed; the screen returns once that has gone if the phone is still on its side. For
                  Sleep timer the ⋯ menu opens Spotify's sheet out of sight to read its rows, and that one turns
                  nothing (SGRSystemMenuHolds). A sheet the menu shows in its own window (Show Spotify Code) comes up
                  over the screen, still sideways (SGRSystemMenuShowsSheet). Exit Full Screen in the ⋯ menu turns it
                  back until the phone has stood upright again. Once it covers the portrait player, that one's field,
                  clip, visualizer and lines hold still (SGRSetCoveringWindow). The landscape screen's progress timer
                  runs only while its bar shows and the song plays. Its clip does not play while the song is paused,
                  under Reduce Motion or in Low Power Mode. On an iPad on its side and an iPhone Duo open on its side, opening the lyrics gives that screen two
                  sides: the cover with the controls under it, and the lyrics beside them, where nothing fades and the
                  sung line above the progress bar goes. PlayerSides.h is the rule and the places, numbers alone, checked by
                  harness/player-sides/: two sides from 700 pt of width and 600 of height, and an iPhone Duo's fold is
                  always between them. Without the lyrics Spotify's own player stays there. An open iPhone Duo's
                  UIDevice orientation is the opposite of how its app stands, so the scene's is read.
                  The Lyrics page's Landscape player switch
                  (`spotifyglass.redesign.lyrics.landscape`, on by default) was Landscape lyrics and kept its key, so
                  whoever had that off has no player that turns. The layout is michaelmelita1's (PR 199). Checked
                  against harness/player/ (`landscape`)
    Theme/        player styles (PlayerSkin.h lists its files), iPhone only, picked on the Player page or in Customize Player, at once: Print, Record,
                  Handheld, Deep water, Classic Amp, Media 9 and Media 11. Each is one opaque view in the player's list, over Spotify's own controls, which
                  stay laid out under it and are fired from the style's buttons. It shows for songs and local files on an
                  upright iPhone; podcasts, ads, the AI DJ, a music video, iPad and the open lyrics keep the
                  Standard player. The landscape screen has one look in every style; the style waits under it, still. Each style's colors, type and measures are at the top of its own file (SkinPrint.m and so on),
                  in points of a 440 wide screen. Every drawing is made in code, once, off the main thread
                  (SkinTextures.m). The last three (SkinRetro.m is their shared base, SkinArt.m their drawing) are a late nineties pixel player and two
                  Windows media players, each page drawn as one picture with touch areas over it, with shuffle and repeat, a
                  maximized view (the two Windows ones) and menus that pick another style from the player. Classic Amp shows the quality
                  Spotify reports (PlayerQuality.x), whatever the Streaming quality switch says. Media 9's View, Play and Tools
                  are menus. Vitrine's mark on the title bars is Core/SGVitrineMark.m's. Their
                  visualizations (SkinVis.m) are drawn from Spotify's sound (SGRSpectrum.h, the Visualizer's reader) on the
                  GPU (Metal, its shaders compiled from the source in the file), 30 a second, and hold the last frame while paused or while the sound comes from another device; tap one for the next, and the pick is kept
                  (spotifyglass.redesign.player.visAmp, .vis9, .vis11).
                  What moves is Core Animation at 15 to 30 frames a second, and stops when the song is paused,
                  the player hidden, opening, closing or under a sheet that dims it, the phone hot, or with Low Power Mode or Reduce Motion. While a style shows, the
                  field, the clip and the visualizer under it stop, the cover does not fly between the bar and the player, and the lyrics page fades in and out in place (PlayerLyrics.x). Until
                  another style than Standard is in effect no hook of PlayerSkin.x is installed
                  App looks (AppLook.h lists their files), picked on the Appearance page and read at launch: Home, Library, the
                  tab bar and the now playing bar drawn as something else, with every other screen as it is. A look is one SGRLook
                  in AppLook.m, which holds its colors, type and shapes. It draws under or over Spotify's own views, which keep
                  their touches and VoiceOver. The backdrop is one picture, drawn once per page size off the main thread, and it
                  stands still: scrolling moves it only on Home, and only until its water fills the page. A light look puts dark
                  text on Library and on Home's title and tiles (the UILabel hooks of LookPages.x). Pixel night has Core
                  Animation keep a small picture of each cover and show its pixels (SGRLookCoarsen), and sets the pages in
                  the system's monospaced type. Bubbles cuts small covers round, gives large ones soft corners, and draws its backdrop from the playing cover, once
                  for each cover, off the main thread. With Standard no hook of
                  LookPages.x is installed
    Lyrics/       the full screen lyrics page on glass with Apple Music style lyrics over it, always on (SGRKaraokeView,
                  which the player shows in itself too, Player/PlayerLyrics.x; over a music video the small cover before
                  the title grows into the thumbnail and the video fades out where it is, plays on unseen, and is back as
                  the lyrics close; Player/PlayerCards.x makes that player as high as the screen, since Spotify makes it
                  only as high as its parts for the cards to follow. In the player, with Hide the controls set to
                  Everything, everything else -- the header row, the thumbnail, the title row and the controls --
                  fades a few seconds after the last touch and the lines take the whole safe area until a tap where
                  the rest was or a scroll back, and stays while VoiceOver or Switch Control runs; set
                  to Keep the title, only the controls under the title row and the lyrics' own button fade and the
                  lines grow down into their room): lines sung over each other lit together, the stack moving on
                  once the first is sung out (under Reduce Motion the old place fades into the new one, and no word lifts); an
                  instrumental break of 7 s or more held by three dots
                  that breathe and fill over its length on a Core Animation timeline laid against the song's clock; and
                  a line's pronunciation (under the words it spells) and translation, switched on from a glass button in
                  the lyrics' corner, in the order of sizes the Lyrics page sets (LyricsText.h). That button's menu ends in
                  Share Lyrics; for a song with nothing to pronounce or translate it is a share button. A hold on a line
                  opens a menu with Copy (the translation too while it shows), Share Lyrics and, when Genius has one,
                  Show Meaning; VoiceOver has the same three as the line's actions. Share Lyrics (LyricsShare.m) is a list
                  of the song's lines to choose up to five of, starting on the held or the sung one, and shares a picture of
                  them with the cover, title and artist. Spotify's own line picker is not used: it has no way in from
                  Objective-C and knows only Spotify's lines, and these can come from another source. With the Lyrics page's Romanized lyrics on, a line in another alphabet has the same
                  again in Latin letters right under its words (the source's own pronunciation where it is hidden, none
                  where it shows), before the translation, at the pronunciation's size, lit with its line but never swept.
                  With the Lyrics page's Furigana on (`spotifyglass.lyricsFurigana`, off by default), small hiragana sit
                  over the kanji of a Japanese song: over the kanji alone, never over okurigana. A song counts as Japanese when
                  at least a fifth of its kana and kanji are kana, so a Chinese song has none. The reading is
                  taken from the source's own pronunciation where the line has one that fits, else from the
                  system's tokenizer, off the main thread before the lines are measured, and kept on each line.
                  Only a row with a reading is taller. A reading belongs to its word's view, so it dims, lights,
                  rises and waves with it. It is squeezed where it would run into the next one, so words and row breaks
                  stay as they are without it. VoiceOver leaves it out. Share cards, Picture in Picture, the lock
                  screen and the Live Activity do not show it.
                  With the Lyrics page's Highlight rhymes on (`spotifyglass.lyricsRhymes`, off by default), words of
                  English lyrics that rhyme share one of six colors, each on a chip of it: the ends of lines at most
                  four apart, or two where they only nearly rhyme (time, line), and the words inside those lines that
                  fully rhyme with them. They are found with the lines' measuring, off the main thread, and the
                  chips are plain layers with no work per frame.
                  A word held 0.9 s or more glows and its letters rise in a wave as the sweep reaches
                  them. With the Lyrics page's Show backing vocals on cue on (`spotifyglass.redesign.lyrics.backingOnCue`,
                  off by default), a backing vocal's row is out of the stack until 0.6 s before its first word, grows
                  in under everything else of its line while the lines below move down, and goes again 0.4 s after its
                  last word, as Apple Music's do: the rows on cue are part of the arrangement the clock gives, placed by
                  the same spring as a line change (no timer), at once after a seek or with Reduce Motion, and held as
                  they are while the page is scrolled by hand. It applies to the next song.
                  The size, the room between lines, the blur, the glow and the wave are the Lyrics page's look
                  (LyricsLook.h): five presets and a sheet of sliders, applied at once to every view, under a live
                  preview of the view playing a song of its own (LyricsLookSettings.m). The Apple Music preset is 34 pt
                  lines 25 pt apart; a look stored with its old 30 and 24 (no `version` in it) still reads as it. The
                  sung line rests at most 90 pt under the top of the lines (SGKaraokeAnchorIn), the same place with the
                  controls there or gone, and an earlier line that no longer fits over it fades out whole. Rows are as few
                  and as even as can be, with no word alone on one where another break avoids it, in the words, the
                  translation and the Latin letters (breakRows in KaraokeLines.m; checked on the Mac by harness/lyrics-rows/). The screen stays on (the idle
                  timer off) while the lyrics, the landscape ones too, are open and a song plays: PlayerLyrics.x
                  takes it on each change of open, playing, paused or the app active, with the Lyrics page's Keep screen on
                  switch on (the default), and gives it back when any stops holding, never setting it off unless it set
                  it on (the idle timer is one switch for the app, so anything else that held it loses it then); no timer, no per-frame work. Laid out on the Mac against
                  harness/lyrics/; the page against harness/lyrics-page/
    Home/         Home decluttered to music on black (an allow list of its sections: shortcuts, the DJ without its heading and its
                  Beta badge, what it says kept, the shelves of cards, each with a switch on the Home page of Mod Settings; the previews and the
                  song suggestions only when switched on; the previews are taken out of the feed as it arrives, since 20 or more
                  cells of no height built in one pass crashed Spotify), a large title where the filter pills were, the title rising and
                  fading with the feed as it scrolls, as the Music app's does (or, with Title stays on scroll, staying put
                  over the feed's hard top edge, shaped to the row, and no scroll observer), the shelves' headings at the
                  Music app's size,
                  continuous corners on the covers, and, under the Home look switch (the Home page's first row; off, none of
                  its hooks install and Home is as before it): at the trailing edge a glass pill of the filter (a menu that
                  drives Spotify's own chips, with the device picker and the top shelf's Show all) and the avatar, on a Friday
                  a thin ring of pinks and purples round that pill (one turn of 3 s as Home first shows in a launch or after half an
                  hour out of the app, then at rest; without end with Keep the Friday ring turning on; no turn under Reduce Motion or in Low Power Mode;
                  going and coming back with the pill as the title row scrolls), Top picks
                  (the first shelf, or the one Cards from names, found in Spotify's feed model before its cells are
                  built, moved above the shortcuts and drawn as large cards in their covers' colors with no heading
                  unless Show Top picks heading is on, the page tinted by the first card) and each shortcut tile as
                  a glass pill in its cover's color with its name in bold on up to two lines (Glass shortcut tiles, off until
                  switched on, read at launch, needs the Home look, makes them clear Liquid Glass with no cover color); in FLEX builds a meter
                  of each scroll's frames and the hooks' time (Home.h lists its files). Playing song's color (off until
                  switched on, read at launch, needs the Home look) puts the playing cover's tint (Kit/SGRPlayingColour.h,
                  read once per artwork) in that page color in place of the first card's, fading in as the cover changes.
                  Animated covers on Home and Search (Kit/SGRRestingCovers.h, off until switched on, its row on the Albums
                  page) moves the albums' covers, one at a time and once through, when Home has been still for a second:
                  at most two a rest, the largest first, none it has shown again before the app has been in the
                  background, looked up over Wi-Fi only; an album with no answer goes behind the others
                  (harness/resting-covers/). What album a card shows is read from Spotify's model of it
                  (HomeCardAlbum.swift)
    Search/       the Browse page decluttered to its category cards (an allow list of the list's cells: the watch feed
                  carousels and promos collapse, and the cards move up by the spacing they leave), the header the way Home
                  has it without the camera, and each card as Liquid Glass tinted by its own color, read off the Box's
                  shape layer (Search.h lists its files). Below iOS 26 the results page's header (SearchHeader.x) loses
                  Spotify's #1F1F1F backing and nothing put in its place (a plate sized on layout passes
                  cut the header's animations off), the field and Cancel are glass capsules with a faint white film floating over
                  the page (dressed from the field's own layout as well as the header's, since Spotify rebuilds the field's fill
                  on passes the header never sees) and the filter
                  chips are glass as the Library's are (LibraryHeader.x takes both rows). The search in the Library, the podcast
                  "Find in this show" page and "Find on this page" have their field and Cancel on glass the same way.
                  From iOS 26 the filter chips get the glass in place of Spotify's flat blur (SearchFilterGlass.x).
                  There Cancel's glass also ends at the page's margin and in the middle of the field (SearchHeader.x). With the
                  search field in the tab bar, a dock takes Spotify's field and Cancel in and draws the only glass: it clears
                  the field's own (on 9.2.10 the field is a glass view, on 9.1.90 it holds a pane) and hides Cancel through
                  alpha, since glass under a layer brought back from opacity 0 is not drawn again. The Library's and the
                  playlist's dock (Kit/SGRSearchDock.m) hides the field's glass the same way. The results'
                  section headings have the 22 pt of the other pages, and "More releases" the page's margin (SearchResults.x).
                  The covers of the recents, the page typed into and the results page have the Kit's continuous corners, a
                  row's at the thumbnail radius and a carousel card's at the release cover's, and an artist's stays a
                  circle (SearchCovers.x). An album's row is sized only after its cell's one layout pass, so it gets its
                  corner on a repeated pass, a couple of frames after its placeholder shows. A cell without a cover (a heading, an
                  episode) is looked through once a second at most, not on each layout pass.
                  The results page takes the color of its top result (SearchResultColor.x): a wash 480pt tall, the color the
                  first row's cover gives on Home's palette call, fading to clear at the top of the results list, crossfading
                  as the query or a filter changes item 0 and kept while that row is scrolled off. The first result is
                  large there and on the page typed into (SearchTopCard.x), which takes the cover's color too: the cover at
                  120 pt (an artist's round) read at 640 px (while typing once the first result has stayed 0.4 s, since Spotify
                  answers nearly every key, and not in Low Data Mode), the title and the line under it beside it, under them a white Play
                  button (Pause while it is what plays) with the row's ⋯ and add buttons on glass, their bottoms level with
                  the cover's, and a line across the page under it all. An artist's Follow, which only the results page's
                  rows have, is the circle of the artist's page, a check or a plus. A tap on the cover or the text is a tap on Spotify's row: a song starts, as
                  in Spotify itself, and anything else opens its page. A press held on a result with a ⋯ opens that
                  menu, which lights no card behind the ⋯ here. Spotify's swipe to the queue is off on the card, whose
                  moved parts it cannot slide. Spotify's own row stays and does the rest, its buttons and VoiceOver
                  actions: its cell grown, its cover scaled and its buttons moved by transforms.
                  That row is one element to VoiceOver and hides its buttons, so the cell lists the result, Play, Follow, add
                  and ⋯ itself while the card is on it. Play starts a song
                  the way a tap on its row does, anything else from its own address; a result that cannot play has no
                  Play button. An Encore stack passes no touches to a
                  view that is not its own, so the mod's views go in the plain view under it. With Animated covers on Home
                  and Search on, the cover moves once when nobody has typed or scrolled for a second, if it shows an album or
                  a song of one
                  (SearchResultAlbum.swift). No other row does or is looked up: a list is scanned in seconds, and one that
                  moves draws the eye from the best match. A playlist's row on the results page has a name
                  of its own (PlaylistRowSearchComplex) and is large too. A taller row (an episode) and the pages of one
                  filter keep Spotify's rows. While typing, Spotify's first suggestion that goes on from the text completes it in gray
                  after the caret, with an arrow that takes it, and the other suggestions are one row of glass pills in
                  place of a row each (SearchCompletion.x); a pill's tap is its row's. Left-to-right fields only for the
                  gray text. On an iPad the large result keeps to the column of the rows under it. The switches "Top result's color", "Top result card" and "Search completion" (on until
                  switched off, read at launch) sit on the Search page of Mod Settings
    Profile/      below iOS 26, the lists a profile opens (Followers, Following, playlists): UIKit's bar with the back
                  button on a glass circle, the title on a glass capsule and Spotify's dark blur behind the bar hidden
                  while such a page is on top; the page that adds playlists to the profile has that bar without a capsule
                  (it has no title) and the queue's glass behind its Remove from profile button (Profile.h lists its files)
    Library/      Your Library the way Home and Search have their headers: a large title at the leading edge, the avatar
                  at the trailing edge with the search and create buttons before it, the header's scrim gone, each row's
                  artwork at the Kit's radius with a circular one left round, a hairline between the rows, and the search
                  inside the library on glass capsules (Library.h lists its files). The filter chips under the row stay
                  Spotify's: they were taken out when this was first built and put back in 0.21 (issue #20), since
                  sorting a library is not something the page can do without, and Spotify already draws them on the
                  system's own glass. Playing song's color (the Library page of Mod Settings, off until switched on, read at
                  launch) lays the playing cover's tint behind the header, fading to clear at the header's foot since the
                  rows paint their own black, with no view while nothing is in the player (LibraryPlayingColour.x). Pinned items in a row (the same page,
                  `spotifyglass.redesign.library.pinnedRow`, off until switched on, read at launch) forces Spotify's own
                  unreleased Pins group and lays its section out sideways with large covers (LibraryPinnedRow.x); from Spotify
                  9.1.90, whose Pins section it is made of. Spotify's own Pins section (its Library layout sheet), which
                  9.2.10 starts with off, counts as on until the listener switches it off there
    Playlist/     the playlist page (Liked Songs and one's own too, all three being the same page) the way the Music
                  app lays one out: the cover full bleed across the top dissolving into the page's field with no seam,
                  the title, the creator and the length centered under it, one centered row (shuffle, a
                  Play capsule taking its glyph and its word from Spotify's own button, Add and Download), the find bar
                  and the curation pills collapsed on iOS 26 and later (Glass playlist chips keeps them), and the track
                  rows on the field with a hairline between them (Playlist.h lists its files). Below iOS 26 the curation row retains Spotify's layout
                  and uses Legacy Glass. Sort and Mix, the two of those pills the ⋯ menu does not already offer,
                  are put on that menu's own sheet instead, above Spotify's rows, and fire Spotify's own buttons. So is
                  Spotify 9.2.10's Select where the pills are collapsed; it is checked while Select mode is on, and ends it.
                  Glass playlist chips (the Library page of Mod Settings from iOS 26, `spotifyglass.redesign.playlist.glassChips`,
                  off until switched on, read at launch) puts Liked Songs' genres on Liquid Glass, padded as the
                  library's filter chips are, and keeps a playlist's row of Add, Mix, Video and Edit, on glass too
                  (PlaylistChipsGlass.x). A picked genre stays Spotify's solid green; the ✕
                  that clears it and "Make this a playlist" are glass. Picking or clearing, the picked genre slides to
                  its place on one spring with the button riding after it, and a cleared one fades from green to glass.
                  Right to left, the genres' widths, places and motion stay Spotify's.
                  In a playlist's Select mode (PlaylistSelect.x, Spotify 9.2.10) a picked row has its tick and no grey, the
                  Select chip is in the accent color, and the tiles over the tab bar go down with the now playing bar. From
                  iOS 26 those tiles, a mix transition's button and the Edit page's buttons are glass only with Glass playlist
                  chips on; below it they always are. The Sort chip is left out where the header has a Sort (PlaylistSortChip.x), not right to left. A row of
                  a mixed playlist keeps Spotify's own height and has no hairline (PlaylistRows.x).
                  Glass add buttons (the same page, from iOS 26, `spotifyglass.redesign.playlist.glassAddButtons`, off until
                  switched on, read at launch) puts the square of a playlist's Add songs row (PlaylistAddSongs.x) and of
                  Local Files' Import row (Album/AlbumLocalRows.m) on Liquid Glass, with a cover's corners.
                  Local Files is treated the same way, with a cover drawn here (its Library tile, a folder on navy).
                  Spotify 9.2.10 gives some accounts a Local Files on the album page's template instead (imports, a find row and
                  no cover): Album/AlbumHeader.x gives that one the same drawn cover (Kit/SGRDrawnCover.h),
                  and Album/AlbumLocalRows.m places its rows as a playlist's, the badges first on the second line.
                  Your Episodes has no cover in Spotify's header either and gets a drawn one too, a bookmark.
                  Liked Songs has no cover in Spotify's header: its header is given the height a cover takes
                  (`-headerHeight` of its own header controller class) and Spotify's Liked Songs picture, downloaded once from
                  misc.scdn.co and cached, is drawn as a playlist's cover is. Liked Songs colors (the Library page,
                  `spotifyglass.redesign.liked.colors`, applies at once) picks a gradient instead from picture cards, drawn here with the white
                  heart and no download: five of the mod's or one from the accent color (`SGRLikedSongsPicture`). 0, the
                  default, is Spotify's picture. LikedCovers.x puts the same colors on every cover Spotify shows of Liked Songs
                  (Home, Your Library, Search, the Saved in sheet): `SPTImageLoaderImplementation` hands each loaded image to its
                  view in one method, where the one from `/liked-songs/` is exchanged, after Spotify's caches. Covers already
                  loaded when a color is picked are found by comparing a 10 px thumbnail with the cover before, since
                  Home redraws its images with round corners. Spotify's Home Screen widget keeps Spotify's picture.
                  The page of the songs the user liked by one artist (CollectionArtist) is Liked Songs' header kit
                  with no cover and goes through the same files: the artist's photo for a cover, found through
                  Spotify's public oEmbed by the id in the page's link and kept a week in Caches, with the header's height
                  constraints raised for it (`SGRPlaylistArtistFit`), under the name how many songs and releases
                  the list holds, worded as the artist page's "You liked" row, the first song as far under Play as an album's, the wash and the bar's scrim
                  gone, the one row of shuffle, Play and download, and its rows as the playlist's are. Its pinned ⋯
                  opens the system menu, as every other redesigned page's does. Its download button is the plain one, not the Granular one, so its state is read from its
                  owner's `currentStatus`, whose cases are its own (none, waiting, downloading, downloaded); it keeps no
                  progress while it downloads, so the ring turns (Kit/SGRDownload.m). On a playlist, mix or album the row is shuffle, Play,
                  Add and Download, one group in the middle of the page, 12pt apart and mirrored right to left. Play is 160pt
                  wide, less on a page narrower than 380pt. A playlist of one's own has no Add, and a Download that Spotify
                  has switched off shows only where there is no Add. The circles beside Play are flat gray, not glass, 48pt
                  across, and lighter while shuffle is on or the item is added (`SGRKeepFlatCircle`). With Album and
                  playlist covers on Square the cover is 68pt in from each side, 304pt at most, with corners of 10
                  (`SGRSquareCoverSide`), and starts under the pinned buttons on a phone (`SGRSquareCoverTop`), for which
                  Spotify's header is made taller. A square cover the mod draws (Liked Songs, Local Files, Your Episodes) has the
                  same shadow as the others, and the title stands 16pt under it. Where a large text size would put a playlist's Play behind the now playing
                  bar, the text and the buttons stand that much higher on the picture (liftOverBar). A square cover scrolls away with the page on every one of these pages, album, playlist, Liked Songs, Local Files and podcast show alike, without shrinking or fading. This
                  multi-control row is derived from [Vitrine-Pixie](https://github.com/Glongq/Vitrine-Pixie);
                  each control fires Spotify's own action. Both pages use `SGRHeaderDownloadControl` in
                  `Kit/SGRHeaderInfo.m` to recognize the granular and plain button identifiers.
                  Laid out on the Mac against harness/playlist/
    Album/        the album page laid out the same way, on the page the Creative Work Platform builds rather than the
                  playlist's, so it shares nothing with Playlist/ but the Kit: the cover full bleed dissolving into the
                  field (Apple Music's animated cover over it where the album has one, fading in once its first frame
                  is decoded and moving only in front of the app with Reduce Motion and Low Power Mode off and Auto-Play
                  Video Previews on), the title, the artist and the kind and release year (the year of the date label Spotify draws) centered under it, and the same row of glass
                  controls -- play and shuffle float over the album page outside its header, so they are concealed
                  there and the row carries the Kit's stand-ins, which draw their glyph and fire them. Each track's number
                  stands at its leading edge in a column as wide as "88" (the row's place in its section, the cell's index
                  path, as Spotify's element model is Swift, counted from the last "Disc N" heading above it; a switch on the Albums page), its row's text and hairline
                  after it. A row with a title alone is 52 high, about 61 with an artist under it, and a playlist's 56 with its
                  48 cover: SGRSetRowPadding sets the room Encore's ListRow keeps above and below. The playing row's title and play indicator take the cover's colour in place of the
                  accent (SGRTintPlayingRow, the playlist page's rows too). With CD cover or Vinyl picked under Album and
                  playlist covers on Appearance the cover is the square one on albums, playlists, Liked Songs and Local Files, and a disc
                  drawn by the mod (Kit/SGRDiscView.h) slides out once from behind it, the two centered together (editorial mix playlists follow the picker too: with Full width off they show the mix's picture
                  cut square, like any playlist): a bare silver CD, or a
                  record with the cover on its label. The reflections and the label turn with the scroll, the light with the phone's tilt
                  too; with Reduce Motion the disc is there at once and still. Both scroll away with the title. On its side and in two
                  columns there is no disc. An animated cover covers square and disc alike; a record has an own picture on its label. A long press of the
                  cover offers Choose picture (the system photo picker, Kit/SGRPhotoPick.h, shared with the player's Photo
                  background), Choose video and, with one set, Remove picture or Remove video (VoiceOver offers the same as
                  actions of the cover; a picture of more than 100 megapixels is refused before it is decoded, with an
                  alert). The picture is kept as
                  Application Support/Vitrine/Covers/<album id>.jpg, its longest side at most 1280 px, the id read from the
                  page controller's spotify:album: URI (AlbumCover.m), and it replaces Spotify's cover in the hero and so
                  gives the page field its color. A video (one of a minute or less, any container AVFoundation reads; a
                  longer one, or one that cannot be converted, gets an alert) is exported as an MP4 of at most 1920x1080,
                  its audio kept, beside it as <album id>.mp4, and the .jpg is its first frame. Scaling and exporting run
                  outside the lock that orders the picks, which covers only the file swap.
                  Picking one kind deletes the other kind's file. A page without an own cover costs one file check. The
                  video plays muted and looping where an animated cover would, under the same conditions and only with
                  the Albums page's Animated covers switch on; otherwise its first frame shows. Apple Music's animated cover is not fetched or played
                  for an album with a picture or a video of its own; the player,
                  Home, Search and the Library keep Spotify's cover. Without an own cover, and with animated covers
                  on, the cover's menu has Animated cover: a sheet of the album's editions in Apple Music's catalog that
                  each have an animated cover (SGMotionAlbumEditions, one search when the sheet is asked for), and the
                  one picked is kept per album (spotifyglass.motion.editions) and shows wherever the album's animated
                  cover does. A long press of the album's name offers Choose logo, which puts a picture the user picks in
                  the name's place, handled as an artist's (Kit/SGRLogo.h, described under Artist/). Apple Music has no
                  such logos for albums. A track's artist line
                  goes where it only repeats the album's artist (with the guests the title names after "feat." and the
                  like), its explicit badge drawn after the title instead, or left on the second line where the title is too long for it (AlbumCredits.m decides, checked on the Mac
                  by harness/album-credits/; a switch on the Albums page; from Spotify 9.1.90 the row's views are others, the
                  artists the label RetrievalRowElementUI.Subtitle.Label and the badge an ExplicitBadge, and
                  AlbumRows.x reads those once a row has them). The title and the line under it are as close as in
                  a playlist (RowLines.x, artist pages too). At the accessibility text sizes the row's ⋯ is at the end of the row
                  (SGRRowPlaceMore, artist and playlist pages too). With the Albums page's Play counts switch on (off until
                  switched on), that second line has how often the track was played on Spotify, before the artists where
                  they still show (AlbumCounts.m; the counts are from Shared/SpotifyMetadata/, asked for once per album
                  and launch, and matched to a row by the track's id, which ends the identifier of the row's ⋯). Under the tracks
                  everything the server sends is dropped -- more by the artist, videos, concerts, merch, you might also
                  like, and whatever it adds next -- but the album's own line and its copyright. Under the
                  header's buttons, where a playlist has its description, is
                  what Apple Music's editors wrote about the album, a line or two with the whole text in a sheet at a tap;
                  Spotify's header grows by its height through a margin on its column (applyNoteRoom in AlbumHeader.x).
                  The album's genre comes before the kind in the header (AlbumNote.m; the switch Album notes, on until
                  switched off). Both come from the catalog search the animated cover makes, one search for the two, in
                  the US catalog, so in English. Each dropped section is back
                  once its switch on the Albums page is off (told apart by its English heading; in another
                  language Everything else covers them all; Album.h lists its files). A podcast's episode page is the same template, so it is given the same field, and what it
                  paints over it is taken off. A podcast show's page uses the album page's template too, but Spotify
                  gives it no Play, Shuffle or Add to library button. The row of buttons under its title is, in
                  order, a gear that opens Spotify's settings page for the show, a Follow capsule that reads Follow
                  or Following (Spotify's own text), and a bell for new-episode notifications, drawn filled while
                  they are on. Its cover, and an audiobook's, is always a square, whatever Appearance's cover
                  picker says, because the artwork carries the name up to its edges. The square is 80pt in from each side and 287pt at
                  most (SGRSpotifyCoverSide), 68pt down with the title 24pt under it, so the title and Follow stay on the first
                  screen of an iPad, and it has an album's shadow. A pull makes it smaller to clear the find field. There is no disc
                  beside it, nor on an episode's page or Your Episodes, which follow the picker otherwise. The page rests with
                  Spotify's find row hidden over it, and on an iPhone Duo open flat or closed with it in view (aboveHeader). A Duo turned
                  ends on the new rest if the page was at the old one (AlbumHeader.x, on Spotify's PCFFTabLayoutViewController). The line under
                  the title is put together from Spotify's labels, which it breaks over lines at the accessibility text
                  sizes (metadataText). Spotify loads the cover small, so the large one is asked for by the
                  show's URI (SGSpotifyShowCover). ShowPage.x draws the page's tabs as a segmented control, tints the
                  trailer's card, and lays out an episode's row: the plays and the date over the title, the length on
                  a play button at the leading edge, the other buttons at the trailing edge, and the row shorter by
                  the line that left. To shorten a row, change the constraint that pins its foot to its cell's, never
                  its frame: a held frame makes UIKit lay the cell out without end during a sheet's animation, and the
                  app hangs. The header's buttons were laid out on the Mac against
                  harness/album/, the rest on the simulator
    Artist/       the artist page on the same field and header (Artist.h lists its files), whose one row is an "i"
                  that opens About (Spotify's own spotify:artist:<id>:about link), a round white Play drawn play or
                  pause by the player's context (the artist's own, or its popular tracks' list, which ends in artist_<id>; not its radio), and Follow, no shuffle; its Music / Video / Merch
                  strip gone so the Music list is the page, and off that list its videos (on until switched off) and,
                  off until switched on, the Artist pick, the Release Countdown and About
                  (spotifyglass.redesign.artist.hide.pick, .countdown, .about). Each is told apart by the identifier
                  its content carries in any language (Components.UI.PinnedItemUI, Components.UI.UpcomingReleaseRow,
                  Components.UI.CreatorBiographyCard; strings of the 9.1.78 and 9.1.90 binaries) and dropped with its
                  heading and spacer (ArtistSections.x). Laid out on the simulator against harness/artist/, whose
                  recorded artist has no countdown. With the Artist logos switch on, the header draws the artist's logo in place of the name, as Apple Music
                  shows it (fetched by SGMotionArtistLogo; ArtistHeader.x). With that switch on, a long press of the name
                  or the logo offers Choose logo (from Photos or from Files) and, once the user has chosen one, Edit logo and
                  Remove logo. A pick is read in the background into the temporary folder (SGRLogoImport, Kit/SGRLogoPicture.m)
                  with the editor already up (Kit/SGRLogoEditor.m), and goes in place of the logo there was only at the
                  editor's checkmark. The files are Application Support/Vitrine/Logos/<id>.png, up to 2048 px and with nothing
                  cut off; <id>.whole beside it, the picture before Vision took its background off (iOS 17 and later, and only
                  for one with no see-through parts); and for a moving one <id>.moving, a folder of its frames as PNGs with their
                  times. What the editor sets is only a look, applied each time the logo is drawn: the trim (on its own the
                  visible part: what is not see-through, or what differs from a border of one color, over all the frames of a
                  moving one), a color for the shape (only with see-through parts), the size, the place in the room beside it,
                  and the background had back. The looks are in spotifyglass.redesign.logo.looks, by id; an id in
                  spotifyglass.redesign.artist.logo.white, which an earlier version wrote, is a white one. The editor stores
                  nothing: it draws in the page's own header (SGRShowLogo), in a sheet that leaves the header in sight, or in a
                  popover on an iPad and on a phone on its side. Over a square album cover and beside a cover a logo cannot be
                  made larger than it comes. GIF, APNG, WebP and HEICS move (Kit/SGRLogoMotion.m): the frames are made at most
                  720 px and 30 a second as they are read, at most 300 of them and 40 MB; one is on screen and one is drawn ahead
                  off the main thread, nothing else is held. They stand still off the screen, under the player, with Spotify not
                  in front, in Low Power Mode and, on the frame with the most in it, under Reduce Motion. A video is not taken:
                  it has no see-through parts and would be a box. Checked by harness/logo/check.sh. The id is the base-62 part of
                  the page's spotify:artist: URI (SGRArtistID). A logo the user chose is shown instead of Apple Music's. Each
                  artist page checks once whether that file exists, and not at all with the switch off
    NowPlaying/   glass for the queue sheet and its controls (QueueGlass.x) and for the Connect device picker
                  (ConnectGlass.x), below iOS 26 the pane for Spotify's other bottom sheets that need nothing more
                  (MoreSheetsGlass.x), and the Next DJ Set button drawn for this look (DJQueueButton.m)
    CoverArt/     glass for the controls of three small screens that are Spotify's flat ones: Eat this playlist, the
                  Spotify code in the ⋯ sheet, and Create cover art (CoverArt.x)
    SongDNA/      the contributor's pop-up on the SongDNA map on glass (SongDNAPopup.x), and below iOS 26 the Report
                  sheet's Data Sources card on the sheet's glass (SongDNAReport.x)

App:

    ModSettings.x  the root page and the rows that open it from Spotify's settings and the side drawer
    Pages.m        Redesigned UI's switch, the Appearance, Vibrations, Player and Lyrics pages, which Tab bar page opens
    About/         the update check against the repo's GitHub Releases, the Updates page it fills (the state, and
                   the changelog of every release newer than the build, a line per commit), betas counted only
                   while Mod > Include betas is on (unset, on for a beta build), and the sheet a newer
                   release brings up on its own a few seconds after Spotify opens, once per release; backup, the
                   signing warning, the date the provisioning profile runs out (on the About page, and at the top of
                   Mod Settings for a free Apple ID's week) and the About page with the reset
    Onboarding/    the welcome page over Home on the first launch, opening on the logo in glass, with Redesigned UI,
                   a No ads switch that sets Hide ads, Hide Premium offers and Spoof Premium together (off leaves each as it is;
                   on, like a changed look, ends the tour in a restart, as all are read at launch), a SponsorBlock switch
                   for podcast episodes, and under "Easy to miss"
                   a card of pointers, each what it is and where in Mod Settings: Split Tabs (with the redesign picked),
                   Lyrics (sources, lyrics for every track, the redesign's live preview with it picked) and AirPods
                   gestures with the Live Activity (iOS 17 on);
                   on the first launch of a new version instead, What's new (WhatsNew.m), this version's section of
                   CHANGELOG.md, which scripts/whats-new.sh writes into a gitignored header at each make (a section
                   that came over from upstream is left out, so a build without its own has no sheet). The Mod
                   page offers both again. Environment.m says once per install state, a few seconds in, when
                   EeveeSpotify is injected too (a dyld image named so, or its settings page's Swift class), or the
                   installed Spotify version is outside both lists in Onboarding.h. SGSpotifySupportedVersions lists
                   9.2.10 (the target version) and 9.1.90. SGSpotifyLikelyWorksVersions lists 9.2.0, 9.2.2, 9.2.4 and 9.2.6.
                   Environment.m also reports when a redesign below iOS 26 did not start or when the install lacks the app
                   changes the IPA build makes, as with a .deb injected by hand: Spotify's own glass opt-out set (9.1.88's
                   UIDesignRequiresCompatibility, under the redesign), or NSSupportsLiveActivities or MusicHapticsSupported
                   missing, each named in the warning and the last two under Live Activity and Vibrations too; all but
                   the third stay as red rows at the top of Mod Settings. What Chroma left in Spotify's storage when Vitrine
                   replaced it (its Karaoke model and saved lock screen videos, never its listening history or audio
                   effects) is offered for deleting once, and stays a row there until it goes. Laid out on the simulator by harness/onboarding/

Every key a feature stores starts with `spotifyglass.`, whatever it holds: Reset all settings on
the About page removes by that prefix and has no list to keep up to date. It leaves `SGKeyStock` behind,
which makes every unset switch read off, so a reset is stock Spotify whatever switches exist. The API keys
(each translator's, the OpenAI-compatible server, Spicy Lyrics') and SponsorBlock's private ids live in the
Keychain (Core/SGKeychain.h; Spicy Lyrics keeps its own), which a reset leaves alone; Delete saved keys beside it
deletes each by its own service and keeps the settings.

They are set on one page, see [API keys](#api-keys).

A settings export (App/About/Backup.m) carries every key under the prefix as well, so a new switch needs
nothing there, except the keys that belong to the install rather than to its user's choices: tokens and
sessions a service handed this install, counters, timestamps, caches and the record of what it has already
shown. `SGPrefsKeyIsInstallState` (Core/SGPrefs.h) is the one list of them, by prefix. They stay out of an
export, are kept as they are through an import, and are left out of the diagnostics (Diagnostics.x). A new
key of that kind goes in that list. An import checks each value (App/About/ImportShape.m): one of the wrong type is
skipped, since a hook that finds a list where its switch belongs crashes Spotify at launch. A new key that holds a
list or a dictionary needs its shape in that file, or an import leaves it out: `scripts/check-settings.py` fails without it. A stored file name is
checked with `SGIsFileName` (Core/SGFileName.h) before it is joined to its folder, so no import reaches outside it.

A hook reads its switch when it runs (`SGEnabled`, `SGHidden`, `SGFlag` from Core/SGPrefs.h), so a
change shows after Spotify restarts; the tab editor on the Navbar page is the exception and applies as soon as the bar lays
out again, as are the Home gradient's color, strength and height, but not the switch that turns it on, and Vibrations
and Live Activity. The root page in `App/ModSettings.x` links the Appearance page and the page of each part of Spotify, and only the stored look's.

## API keys

The keys that users bring for lyrics and AI services are set on one page, Vitrine settings › API keys (`SGAPIKeysPage` in
`App/Pages.m`), and kept in the Keychain. The page has a section for each AI provider (its key, its model, and Gemini's
thinking level), the machine translators' keys, the Spicy Lyrics key, and how long an AI or a translator may take to
answer. The machine translators show only in the redesign, which has the lyrics translation.

A provider has one key and one model, shared by all that ask it: the translator picked on the Lyrics page and Vitrine
DJ's song requests. A feature that wants a list from an AI calls `SGAIAskForList` (`LyricsTranslation.h`) with a
provider's id.

## Lossless

Off until Lossless files on the Player page is switched on (`spotifyglass.lossless`). A FLAC or ALAC file in Spotify's
Documents/Lossless folder (Files app › Spotify › Lossless) plays in place of Spotify's sound for the same recording.

- **Which file:** the folder's index (`.index.plist`, track URI to file name), else a file whose title tag (or
  name) is the track's title and whose length is within 2 s. Artists are not compared. A file goes in the index
  once its sound matched (`SGLosslessStore.m`).
- **Where in the file:** at each track start, seek and resume, 4 s of Spotify's output are matched against the
  file near Spotify's position: first on a mono copy at 1/16 of the rate, then exactly on a full-rate window. A
  normalized correlation under 0.8 is another recording or master, and Spotify's sound stays. The file plays
  from that frame at the gain that matches Spotify's loudness (`SGLosslessEngine.m`).
- **Playback:** a static 2^19-frame ring that a worker thread fills ahead of where Spotify plays. A block the
  ring does not hold yet keeps Spotify's sound. The swap is in Shared/Player's source selector, before Sing.
- **Data:** Spotify still downloads and decodes its own copy, and it downloads a song as it starts. So while the
  next song in its queue has a file, at 1x with Karaoke and Stage off, Spotify's quality is set to low, and the
  user's value comes back afterwards, also at the next launch (`LosslessQuality.x`).
  A file that did not match its song counts again only once it does, or at the next launch.
- **Stage:** on and changing nothing, a file plays (`SGSingChangesSound`). The first part moved, or the Stage page
  opened, brings Spotify's sound back in mid-song, so Spotify's quality is not lowered while Stage is on.
- **Not yet:** Karaoke and speeds other than 1 keep Spotify's sound; the first 4 s after each start, seek or
  resume are Spotify's; a silent block drops the anchor until the next try. Sources that download files are a
  design only: [Lossless sources](lossless-sources.md), [addons](lossless-addons.md),
  [playback investigation](lossless-playback.md), [prototype history](lossless-prototype.md).

## Vitrine DJ

Spotify has a DJ that picks songs and talks between them, but its server refuses it to Free accounts (status 404, checked on
2026-12-21). Vitrine DJ takes its place. It picks songs on the phone, a short set at a time, from the account's own mixes and from
Spotify's lists, and takes requests such as "music for work". It works in both looks. While it is on, a Premium account does not
get Spotify's DJ either.

To use it, switch it on in Vitrine settings › DJ, restart Spotify, and tap Vitrine DJ, a row the mod adds to Your Library. On a Free account it was tried only with Spoof Premium on, the
mod's setting that makes the app act as if the account had Premium. The player then looks as it
does for Spotify's DJ, with a DJ button that opens a sheet. There the listener types a request or asks for other songs. The DJ goes on until something
else is played.

| Setting | Key | What it does |
|---|---|---|
| Vitrine DJ | `spotifyglass.vitrineDJ` | off until switched on; read at launch |
| Song requests | `spotifyglass.vitrineDJ.requests` | who picks the songs for a request: Automatic (the default; the row says that it uses Apple Intelligence where the iPhone has it), or an AI service whose key is on Vitrine settings › API keys |
| DJ voice | `spotifyglass.vitrineDJ.voice` | a spoken sentence at the start of a set, which says what the set is and names its first song; off until switched on |
| DJ talks | `spotifyglass.vitrineDJ.talks` | how much it says with DJ voice on: 0 every set (the default), 1 now and then, 2 only on requests |
| DJ's words | `spotifyglass.vitrineDJ.words` | who words the introductions: Ready-made (the default), Apple Intelligence where the iPhone has it, or an AI service with a key. See [Words by an AI](#words-by-an-ai) |
| Your name | `spotifyglass.vitrineDJ.name` | empty until typed: about half of the greetings then say it. It is sent to nobody, also not to an AI, and is left out of exported settings |
| Continue when your music ends | `spotifyglass.vitrineDJ.after` | off until switched on: the DJ goes on after an album or playlist, in place of Spotify's Autoplay. See [After the listener's own music](#after-the-listeners-own-music) |
| Start near the singing | `spotifyglass.vitrineDJ.singing` | off until switched on: a song with a long intro, in a set that nobody asked for by name, starts 6 s before its singing |
| Holiday music | `spotifyglass.vitrineDJ.holiday` | whether some sets are of Christmas or Halloween music close to the day: 0 automatic (the default), 1 on, 2 off |
| Not me tonight | in `spotifyglass.vitrineDJ.memory` | off; once on, it ends at 6:00. See [More, less, back, and not me](#more-less-back-and-not-me) |
| Learn from what I play | `spotifyglass.vitrineDJ.learns` | on the page What the DJ learned; on until switched off. See [What the DJ learns](#what-the-dj-learns) |
| Song match | `spotifyglass.vitrineDJ.match` | picks songs that go together better, with a file to download; off until switched on, and it works without a restart. See [Song match](#song-match) |
| Match file | `spotifyglass.vitrineDJ.match.file` | which of the two files: 0 for 500,000 songs (the default), 1 for 1 million |

A **source** is a list the DJ picks from, such as a playlist. A **set** is the songs it picks at
once. A **session** is everything from the DJ's start until something else plays, and holds many sets. To Spotify it is
something that songs play from, like an album.

The code is in `Shared/VitrineDJ/`:

| File | What it does |
|---|---|
| `VitrineDJ.x` | finds the sources, makes sets, plays them, answers Spotify's messages, and builds the settings section |
| `SGDJSets.m` | picks the next source and its songs, and orders the queue |
| `SGDJKeeper.m` | keeps the listener's own queue through a session. It uses no class of Spotify's or of iOS, so the harness can run it on a Mac |
| `PlayerQueue.x` | gives `SGDJKeeper.m` Spotify's queue, and checks at launch that this Spotify has the methods the DJ calls; if not, the DJ stays off, and a banner says so when it is started |
| `SGDJRefusal.m` | brings back a song that was refused with the X |
| `SGDJRequest.m` | works out what a request means and what fits it |
| `SGDJReading.swift` | has Apple's on-device model read a request |
| `SGDJSinging.m` | finds where a song with a long intro starts to sing. Foundation only |
| `SGDJSeason.m` | knows when holiday music fits, and who wants it |
| `SGDJLines.m`, `SGDJVoice.m` | pick the spoken lines, and make their sound |
| `SGDJWriting.swift` | has Apple's on-device model word an introduction |
| `SGDJShow.m` | decides when a set is made, when it plays, and when its introduction is said |
| `SGDJMemory.m` | keeps the lines that were said, the last sets, what the listener wants more or less of, and the nights that were not theirs. Property lists and Foundation only |
| `SGDJNotebook.m` | the file of what was played, skipped, liked, hidden and added to a playlist. Foundation only |
| `SGDJTaste.m` | makes scores of that file. Foundation only |
| `SGDJLearning.m`, `SGDJLearnedPage.m` | keep both at hand, and show them to the listener |
| `SGDJTalk.m` | tells whether an introduction fits over the start of a song, and when it ends |
| `SGDJMessages.m` | reads and writes Spotify's messages for starting its DJ and listing Your Library, and reads those for likes, hidden songs and playlists |
| `SGDJMatch.m` | reads a match file and puts songs in order, the ones that go together best first. Foundation and zlib only, so the harness can run it on a Mac |
| `SGDJMatches.m` | the two match files, their download and the settings |
| `DJLabels.x` | writes the player's heading with its menu, and the greeting on the DJ button's sheet |
| `RegionDialog.x` | closes Spotify's "DJ is not available in your country" |

`harness/vitrine-dj/` checks picking, the queue's order, requests, sentences, what is remembered, when the voice starts and stops, match files and messages on the Mac.

### Words by an AI

The AI gets the ready-made introduction, names filled in, and is asked to say it in other words. So it is told only what is true. `SGDJWritten` then checks the answer: the names must
all be there, and it may hold no other name, title or number, be no longer than a short text, and not say "mix". If the check fails, nothing comes within 10 s, or the set has to play first, the
DJ says the ready-made line. The first set after a start always has ready-made words, so no start waits for an AI. An introduction that names no song keeps its ready-made words too, because
Apple's model made up songs for those.

### Save as playlist

The menu under DJ at the top of the player has Save as playlist. A dialog asks for the name, and only Save in it makes the playlist, with the songs of the set that plays, at the top of Your Library.
It is the request that Spotify's own New playlist sends: service `RootlistModificationService`, method `Modify`, operation `create` (read from the 9.1.90 and 9.2.10 binaries). It was tested up to
the request, which was never sent; Spotify's answer to it was not seen.

### What the DJ learns

The DJ writes one line for each song of its own when it ends or is left, in `Application Support/Vitrine/DJ-<account>.tsv`: the song and its artist, the playlist and the kind of set it came from, how far it played, how it ended, how many songs had played by themselves
since the listener last touched anything, and the kind of output, such as `CarAudio`. It also writes a line for a like or unlike, a song hidden or shown again, a song added to a playlist or removed from one, a song queued during a session, and a play of a song that the DJ once played and
the listener now started. From the order of a song's lines one can read whether it came back, and whether the listener then played it. The file keeps the last 10,000 lines, is not in the iPhone's backup, and never has the words of a request. Nothing is written
while Learn from what I play is off, or on a night that was not the listener's.

- **Each account has its own.** `<account>` is a part of the hash of its name, never the name. What the listener said on the page, "More like this" and "Less like this" are stored by account too, in `spotifyglass.vitrineDJ.memory`, which no backup carries. While Spotify has not said who is signed in, nothing is
  learned. "Forget everything" erases only the account that is signed in. Scores and taps of older versions go to the first account seen after the update. Shared by all accounts are the last 300 songs, the nights that were not the listener's, and Listening stats, from which the DJ takes the most played songs.
- **Likes, hidden songs and playlists** are read in Spotify's calls to its own core, `SPTEsperantoCosmosTransport callSingle:`: `CollectionService` (Add, Remove, Ban, Unban, BanGlobal, UnbanGlobal, BanInPlayContext, UnbanInPlayContext) and `PlaylistService` (Modify). The call goes on unchanged.
  The clients of both services in the 9.1.90 and 9.2.10 binaries use that door. The button itself was not tapped in a test. The log says `vitrine dj: 1 songs with the letter l` for a like. When Spotify does not say within 20 s what the song is, as without a connection, the like counts for the song and, when it plays, its artist. More than 10 songs at once are not learned from.
- **The scores** (`SGDJTaste.m`) guess the chance that a song plays to its end. There is one for the listener, and one for each kind, playlist and artist. A few songs move a score little, and it goes back to nothing with time: by half in 45 days for a playlist, 90 for a kind and 180 for an artist. They are
  worked out from the file at launch and never stored. The numbers come from a simulation, not from real listeners.
- **A refused song** (the X, see [Not this song](#not-this-song)) is written down as a hidden song. The DJ does not pick it again for that account. It says about twice as much against its artist as a skip, and a little more against its traits: in the harness an artist's radio came half as often after one refused song,
  and three quarters as often after one skip. One refused song leaves no artist out, and refusing the same song twice counts once. A request for the song by its name, or for its album, still plays it. When the file drops its oldest lines, it keeps those that say which songs are hidden, up to 1,000.
- **Spotify's own X** ("Don't play this", beside the add button while Spotify plays songs it recommends) teaches the same, by the same rules, for somebody who has used the DJ. Spotify's action runs first and unchanged. The X either bans the song in the collection service, which the DJ reads as above, or tells
  Smart Shuffle (`handleNegativeSignalForRecommendationWithID:uri:inContext:andCompletion:`), which `VitrineDJ.x` listens to. Both ways were read from the 9.1.90 binary, and the class and the selector are in 9.2.10 too. The X itself was never tapped in a test, as it changes the account's recommendations.
- **What a song sounds like** (`traits` in `SGDJOrder.m`) has scores too, so that the DJ finds calm songs by artists the listener never played. A song has four traits at most: a genre, calm or energetic, one feeling (happy, sad, dark or romantic) and a pace (slow, medium or fast). They come from Spotify's words
  for the song (metadata kind 6) and its tempo (222), and only from words of a short list. Words that Spotify says of many a hit, such as "children's music", are not in it. 80 beats a minute can be 160, so "slow" or "fast" decides the pace, and the tempo alone only says "medium". The key is not learned.
  The traits of a song share what it says: together they count as much as the kind of set does, and a like is split among them. They go back by half in 90 days. The history file has them in its last column, and lines from before it had one count for the artist. They come with the request for the set. For songs that were not looked up then, the DJ asks when one of them plays. A like of a song that is not known asks for that song.
- **A skip** counts by its time: 0.3 in the first 15 s, which mostly means "not now", 1 until half of the song, and 0.1 after it. Back, other music and the DJ button say nothing. Neither does a song that ends after three others without a touch: nobody may be listening. In a set that was asked for, a skip counts for
  nothing, and a song heard to its end for half, for its artist and its traits alone.
- **What comes of the traits:** once one is learned, the DJ looks at 14 songs of the source and draws the set from them. A song is up to 3 times as likely as the middle of those 14, or a third as likely, so every sound still comes. A source is as much likelier as its songs were on average when they were last looked at.
  Kinds and their turns do not change by it, and neither does what the listener asks for. In a simulation, with made-up listeners who prefer calm songs, 45 % of their songs were calm instead of 36 %, and 50 % instead of 38 % of those by artists they had not known. Listeners without such a taste kept their share.
- **What comes of it:** a kind that is skipped keeps 3 of 10 turns at least, new music 5 of 10. Liked artists get more radios. Songs of an artist whose songs are nearly all skipped stay out of 3 sets in 4, and hidden songs of all. To know the artists, a set needs the metadata request that the voice needs too; without the
  voice it is only made when there is an artist to leave out or a trait to go by, and for a trait alone the set waits half a second at most.
- **The page What the DJ learned** lists what the scores say, with the songs each rests on. The listener can have more or less of each, say that they have no preference, have it forgotten, or add an artist themselves. That goes before the scores and does not fade. It also lists the songs that the DJ no longer picks, and a tap on one lets the DJ pick it again. An artist that is left out plays only in a request for that artist, also when Spotify is slow to say whose songs they are: the set then waits. A set that is ready is picked anew, but one that is in the queue already plays. Likes and unlikes alone never leave an artist out. "Forget everything" erases the file and all that was said.
- **A search:** three songs skipped within 15 s of their start in 20 s, or five in 30 s, mean that the listener looks for something else. The DJ then says nothing and plays up to 8 songs from as many sources. A song that is heard for 30 s ends the search, and the next set, that song's radio, takes the place of the others.
  These skips change no score.
- **Good finds** (`findsDueAt:` in `SGDJTaste.m`, `findToBring` in `VitrineDJ.x`): a song that the DJ brought from New, Mix, Popular, Radio or the best of the year, that was not heard of before in the history file, and that played to its end, comes back as the first song of a Familiar set, and the introduction says that the DJ played it before.
  The first time is 5 days later at the earliest, the second and last 14 days after that. One that was not heard for 60 days is given up. One skip ends it, a quick one or one in a search too, and so does whatever is written down that shows that the listener knows the song: a like, a playlist, the queue, a play or a request of their own,
  a play in Listening stats, or a place in a Familiar list. The Familiar lists are read after the first set for this, and until all of them are, none comes back. Those that came back once go first, then the newest. The first song of a song's own radio is no find, and neither is a song that ended after three others without a touch. A set has one at most, and a set that was asked for has none. None comes back while Learn from what I play is off or after "Not me tonight"; a set that waited is then picked anew, but one that is in the queue plays. How it ended says nothing about the Familiar list of that set. All of it is read from the history file; nothing else is stored.

### Which songs play

- **Kinds:** each source has a kind. Sets go through the kinds in a fixed order: Now, Familiar, Radio, New, Mix, Familiar, Radio, New, Mix,
  Popular.
  - Now: daylist, a playlist Spotify makes anew several times a day.
  - Familiar: Liked Songs, On Repeat, Repeat Rewind, Your Top Songs of each year Spotify lists, Your All-Time Top Songs, and the 50 most
    played songs of Listening stats, the mod's play count. Songs that the DJ chose do not count there (see below).
    Another source is the songs that the listener used to play: up to 50 that they played five times or more, but that did not play in the last 180 days under the same address or name, not even by the DJ. Listening stats knows them from the first day with Vitrine, or from the extended streaming history that the
    listener imported (the short form has no addresses). With fewer than three such songs, or while plays are not recorded, there is no such source.
    Liked Songs (`spotify:collection:tracks`) is twice as likely as each of the others, as the listener chose every song of it. A like or unlike changes the list at once. For its artists, which radios and the check of mixes go by, 300 songs are looked up at most, spread over the whole list. With fewer than three likes
    there is no such source, until the lists are read again.
  - Radio: the endless list Spotify makes from one song or one artist. It has songs the listener knows and new ones.
  - New: Discover Weekly and Release Radar.
  - Mix: the Daily Mixes, and the mood, genre, artist, decade and activity mixes ("Cooking Mix") of Made For You, Spotify's page of
    playlists made for the account. Each of these six groups starts as likely as another, however many mixes it has, and gets less likely with each mix that is left out (see below).
  - Popular: Today's Top Hits, Mega Hit Mix, and the Top Tracks and Top Artists playlists of 2026. That year's section id is
    in `findSources` (`VitrineDJ.x`) and has to be changed by hand.
  - Holiday: Christmas music from 1 to 26 December and Halloween music from 24 to 31 October, about one set of five and never two in a row (`SGDJSeason.m`). The songs come from up to three playlists of Spotify's own editors, which Spotify's
    search finds for "Christmas" or "Halloween" in Vitrine's language. With Holiday music on Automatic they play once the listener played three songs of those playlists in 30 days (Listening stats, which all accounts share), or asked the DJ for such music.
    On plays them in any case, and Off, or "No holiday music" in the menu under DJ while such a set plays, only on request. The menu row also drops the radio of a song that was liked in that set. No set waits for these playlists.
  - The best of the year: from 25 November to the end of January about one set of eight, never two in a row, plays from a list that Spotify's editors made of the best songs of the year in a genre ("RapCaviar Presents: Best Hip-Hop Songs of 2026"). The genres are the one or two that a fifth or more of
    the listener's familiar songs are of, by the words that Spotify's metadata has for a song. The list is found by its name through Spotify's search, so nothing has to be changed for the next year (`findYear` in `VitrineDJ.x`, `SGDJSeason.m`). A genre without such a list has no such sets, and no set waits for the search.
- **Within a kind**, chance picks the source, but not evenly, and never the one of the set before if there is another. What the DJ learned makes a source
  more or less likely, and lets a kind pass some of its turns. See [What the DJ learns](#what-the-dj-learns).
- **The moment** (`SGDJMoment.m`) changes the DJ's own picks and nothing that the listener asked for.
  - From ten in the evening to five in the morning a calm song is a little likelier than usual and a lively one a little less, by the traits of [What the DJ learns](#what-the-dj-learns). This is a score that starts at 0.3 and learns from late plays alone, so somebody who lets lively songs play at night
    keeps them. What was learned for all day is added to it and can be several times as much. "Forget this" and "No preference" for such a trait count for its late score too. "More like this" is not changed by the hour or by the names below.
  - A mood or activity mix whose name goes with another hour or day stays out of the set ("Wake Up Mix" in the evening, "Saturday Mix" on a Monday). Those that go with the present hour or day get half of the turns of Mix between them, and so do driving mixes while the sound goes to CarPlay. A car on Bluetooth looks like any speaker.
    A set of the ones that fit can be introduced as such. The words are English, as Spotify's own names for these mixes were on the accounts that were looked at; a name in another language says nothing.
  - Only a list itself says its name. The DJ reads four unknown ones after each set, at most, and keeps the names in its memory, so the first sets know few of them. Spotify also lists other mixes from one launch to the next. A mix that fits still has to have enough artists that the listener knows, like every other. The log says `vitrine dj: 3 mood lists fit now and 9 do not`.
  - A workout is not known, as that would take a permission.
- **Start near the singing** (`SGDJSinging.m`, `startOf:` in `SGDJShow.m`): Spotify has a value for the voice in a song, 70 times a second (metadata kind 218). The song starts 6 s before the first singing when that comes between 15 s and
  60 s and in the first 40 % of the song, and nothing is heard of a voice, even faintly, for 0.1 s in what would be left out. Anything less clear starts at its beginning, and so does a song that the listener queued.
  The first song of a set that follows by itself can start earlier, so that its introduction fits before the singing. The song is silent for 0.3 s and then sought, so a phone that is not the one that sounds moves nothing.
  With Crossfade on, the end of the song before would be cut, so only a song whose introduction is said before it is moved.
  Spotify's own keys for it, `media.start_position` and `audio.fade_in_start_time`, are dropped from the tracks of a session and of the queue on 9.1.90 (tried on 2026-12-24). What is passed over does not count as heard.
- **The order in a set** (`SGDJOrder.m`): small steps in tempo first, with 80 and 160 as one tempo, then from calm to lively or the other way, and the key where nothing else decides. The tempo and key (kind 222) and the words (kind 6), such as "energetic" and "calm", come with the metadata request that a set makes in any case.
  A song without them keeps its place. An album, and songs that are to be unlike each other, are not ordered. A request starts with the song that fits it best, and a song's radio with that song. When the answer comes too late the set plays in the order it was picked in. Without the voice there is often no such request, and so no order.
- **Which mixes fit:** Made For You has a mix for every decade, and for many genres, moods, artists and activities, whether or not the listener likes them. So a mix plays only when
  40 of 100 of its songs are by an artist of the listener's Familiar sources. The Daily Mixes are made from what the listener plays and need no check. Requests are not checked either.
  - Only the main artist of a song counts, by its address and not by its name.
  - The limit is `SGDJKnownPercent` (`SGDJSets.h`). At 40, two songs of a set are by a known artist on average, and 8 sets in 100 have none. It was reasoned and not measured.
    The device log has a line for each mix looked at: `vitrine dj: mix <address> has 12 of 50 songs by known artists, left out`.
  - A mix is looked at when chance picks it. One with too few songs is left out until the next launch, and chance picks again. After three left out for one set, the
    mixes not looked at yet stay out of that set. It then comes from a Daily Mix or a mix that passed before, and without one from the next kind.
  - When no artist is known, as for a new account or when Spotify does not answer, only the Daily Mixes and the mixes that passed before play. The others are looked at again for a later set. The same goes when a mix has too few
    known songs but some Familiar sources could not be read.
  - The first look in a launch asks for the songs and artists of all Familiar sources that did not play yet, two requests for each source, at once. Then each mix takes two: its songs, as before, and their artists.
- **The DJ's own plays** say nothing about the listener's taste. Listening stats counts and shows them like all others. The DJ writes down which ones it chose, with the address, the start and the end of each, in `Vitrine/Chosen.tsv`
  next to the log of Listening stats, and leaves them out of the most played songs and of "I see you've been listening to". An artist, an album or a song that the listener asked for by name counts, and so does a song from the listener's queue. Plays from before
  2026-12-23 cannot be told apart and count. The file is written only while plays are recorded, and is erased with them.
- **After a like or a queued song:** when the listener likes the song that plays, or a song they queued during the session plays to its end, the next set is that song's radio, once. A set that is ready gives way, but not one
  that is in the queue already. A request that plays goes on.
- **Repeats:** the last 300 songs are not picked again. They are in `spotifyglass.vitrineDJ.memory`,
  which the mod's settings export leaves out.
- **How long a set is:** chance draws a length from 14 to 20 minutes for each set, and the set gets the number of songs, 4 to 7, that comes nearest. A set of a request is 30 to 40 minutes with 8 to 12 songs, and has fewer when fewer are left.
  The lengths come from Spotify's metadata, asked once for each set together with the names the voice says. Without the voice they are not asked, and every song counts as 3.5 minutes. So does a song whose length did not come, and a set waits 2 s at most for them.
  The device log says how long each set is.
- **The radio** is made anew from each Familiar set and plays in the set after it. Chance decides whether it is an artist's or a song's.
  - An artist's radio is of someone who has two or more songs in the Familiar sources that played since launch. More songs make an artist more likely. No artist gets it twice in a row.
    An artist the listener asked to leave out gets none. The artists come from Spotify's metadata of those songs, asked once for each source.
  - A song's radio is of the last song that played to its end since launch, or of a familiar
    one that was not played lately; when there are both, chance picks. When it is a familiar one, it is also the first song of the radio's first set. A skipped song
    never makes a radio.
- **Where the lists come from:** a source's songs are at `context-resolve/v1/<uri>` on Spotify's server. On Repeat, Repeat Rewind,
  Discover Weekly, Release Radar, all of Mix and the 2026 playlists are found through section ids
  (`playlist/v2/section/<id>`). The lists are read again before the first set after 24 hours, and daylist when its part of the day is over: every three hours by the clock, as Spotify does not say when it changes. The section ids were read on one account. On an account where these ids do not work, daylist,
  Today's Top Hits, Mega Hit Mix, Your Top Songs, the most played songs and the radios remain. Your Top Songs is found by searching
  for that name, and so is Your All-Time Top Songs. Other people share copies of theirs, so only ids that start with `37i9dQZEVX` count.
- **When a source fails:** the set comes from another one. A source that the server says does not exist, or that has under
  three songs, is left out until the next launch. When no source loads, as when offline, a banner says that no songs were found, and
  what plays goes on.

### Requests

A request is typed on the sheet of the DJ button. A banner says "Finding songs" at once, with the first 28 characters of the request and moving bars, and stays until the songs start. Then it says what was understood ("Playing songs like Radiohead") with a check mark. When the listener plays something else meanwhile, the request is dropped and the banner goes away. Spotify's autoplay, which starts by itself when an album has ended, does not drop it. For a set without a request the banner shows, without words, when no set was made ahead and it takes longer than half a second. When nothing is found, a banner says so and the current song goes
on. Later sets use the songs left over from the request, and then what is close to it (see "A request lasts" below). An album plays in its order, 12 songs at a time, and the DJ says nothing between them. It is split because a queue with
more of the DJ's songs in front of the listener's was not tried in Spotify. When the listener skips two songs
of a request in a row, something else that fits the same words plays, such as another playlist; after two more skips a banner asks for other words. The songs of a
request change no source's score. The words are never logged.

- **Automatic** removes filler such as "can you play", works out what kind of request the rest is, and asks Spotify's
  search twice: for the words, and for the words with "mix" after them, which finds playlists made for this listener ("Work Mix").
  It picks from the answers (`SGDJRead` and `SGDJBest` in `SGDJRequest.m`).
  - An artist's name plays the artist's top songs, and "songs like" an artist the artist's radio. A song's name plays that song and
    then its artist's radio. An album plays in its order.
  - A mood, genre, activity, decade or language plays up to three playlists that have the words in their name or in the tags Spotify gives them, at most one of them
    made for the listener. Their songs alternate, each playlist from its top, where Spotify puts what fits best.
  - A song, album or artist called exactly what was typed, or what comes after "play", comes first, so "Let's Dance", "play Not Like Us", "A Thousand Miles" and "songs by No Doubt" play those. Words that are only a mood or genre, such as "a love song", are not looked up so.
  - "Something new", "songs I love" and "what's popular" play the kinds New, Familiar and Popular.
  - "My liked songs", "shuffle my liked songs" and "my likes" play Liked Songs in any order, also when an AI service picks the songs for other requests.
  - Of several songs called exactly what was typed, one by an artist that the listener plays goes before Spotify's first result. The DJ knows those artists from Listening stats of the last 7 days and from the Familiar sources that it has read since launch.
  - "More upbeat" is added to the request before it, or used alone when nothing fits both. "More like this" plays the radio of
    the current song.
  - "No Drake" leaves an artist out until the next request. Only artists can be left out. "No Doubt" plays the band, as it is called exactly that.
  - "Queue Hello", "add Hello to the queue" and "play Hello next" put the song at the end of the listener's own queue, as Spotify's Add to queue does, and what plays goes on.
    An album is queued whole, and of an artist, a mood or anything else five songs are. The DJ keeps to what it was asked for before. With nothing playing the words start the DJ as others do.
    These always use Spotify's search, also when an AI service picks the songs for other requests.
  - On iOS 26 and an iPhone with Apple Intelligence, Apple's on-device model reads the request while the search runs. It gives the artists and songs
    asked for, those to leave out, and up to three searches. This is used when the words alone fit nothing well ("I got promoted
    today"). The model makes up names, so a name counts only when the listener wrote it.
  - The filler, and words such as "without", "something new" and "calmer", are also known in Spanish, Portuguese, French, German, Italian and Japanese (`SGDJReadIn`, the tables in `SGDJPhrases.m`).
    The DJ reads a request in the app's language and those in the iPhone's language list, in their order, English in its own place, or last when it is not among them. It does not guess a language that is not in the list. In any other language all the words go to the search.
    What the music is stays as it was written: "reggaetón sin Bad Bunny" searches for "reggaetón", and "más tranquilo" for "tranquilo". A name that begins like such a request ("Sin Bandera", "pon Sin Bandera") plays when Spotify finds a song, album or artist called exactly that, also with its artist after it ("spiel Ohne dich von Rammstein", "米津玄師のLemon"). Words that are only a mood, a kind or "anything" ("Todo") are not looked up as a name. Only the first 500 characters are read.
    Japanese has no spaces, so a playlist fits when its name has each kanji, katakana or Latin part of the words; hiragana counts only right after a single kanji. No native speaker has checked the tables yet. `harness/vitrine-dj/phrases.m` has the sample requests.
- **An AI service** gets the words of the request and nothing about the listener. It names 15 songs, and Spotify's search finds
  them; a song that does not exist is left out. When the service does not answer, a banner says why and nothing changes.

**A request lasts** until the listener asks for something else, taps the DJ button for other songs, or plays other music (`SGDJFollowing` in `SGDJRequest.m`, `follow` in `VitrineDJ.x`). When its songs have played, the
DJ goes on in this order: for a mood or genre, other playlists that the same search found for the words; for an artist or an album, its radio; then the radios of the request's first three songs. Each has some 50 songs. Only after all of them do the kinds take turns again.
The line and the reason then say that the songs are close to the request ("Close to {request}"), and not that they were asked for. One of the DJ's own kinds, such as "something new", still ends when its lists have no songs left.
The request is in the DJ's memory with up to 100 of its songs, the name shown for it, the addresses it goes on with and an artist left out. So a session that Spotify brings back after it was closed goes on with it, for 6 hours after the request's last set began and for the same account.
It is replaced or erased when the next set begins, and "Forget everything" on the page of what the DJ learned erases it. While that request still plays, it is written again with its next set. "More upbeat" needs the words, which are not kept, so after a relaunch it is a request of its own.
Two skips in a row while such a radio plays, or when nothing else fits the words, bring the next of the list at once, and at its end the DJ's own sets. One that does not load is tried again after the others; when none loads, the DJ's own sets come.

In a test of 101 requests (2026-12-22), a language model judged that on average 4.0 of the five songs Automatic picked fit the request.

### Playing, and the listener's queue

A session runs from the start of the DJ until something else is started, such as an album. A pause does not end it, and
neither does a song from the listener's queue. The DJ's songs come in sets, mostly of 4 to 7 songs, and of 8 to 12 for a request.

- **The next set is made ahead** (`SGDJShow.m`): 10 s after a set begins, the DJ picks the songs of the next one and records its introduction, or at once when under three songs are left. Never more than one set is
  ahead, and none is made while the music is paused or something else plays. So a set can have been made in vain; its songs can then play later.
- **It is used** by what comes first. When under three songs are left it goes in the queue. When the listener asks for another set with the DJ button it plays at once. When
  the session has run out it starts by itself.
- **It is thrown away** after a request, with another account or other Song match settings, when one of its songs was played meanwhile, and when something else plays. With another language only the introduction is recorded again.
- **When a session runs out,** as after many quick skips, Spotify goes back to the first song of the session and pauses it. The other songs then count as still to come, so the queue does not look empty.
  Just before that Spotify reports the session without a song. The mod sees this, waits 0.3 s, and starts the next set. After three such starts with no song heard for 5 s, as with songs that play for a moment only, or when no set is
  found, a banner says so and the DJ stops. A finished session that Spotify brings back after a launch stays stopped.
- **When a song does not play** (`reports:` in `SGDJShow.m`): Spotify can refuse a song, or load it slowly. Its player then says "playing" and "buffering" (`isBuffering`), stays where it is and never goes on by itself. After 5 s of that the DJ picks no set and starts none by itself, also when the session runs out.
  After 25 s a banner says so once, or when the listener is back in Spotify. When the session runs out so, Spotify has paused, and the banner says to press play. A song that has had sound for 1.5 s ends all of it, and the DJ goes on. A song that was left before it had moved by 0.5 s is no skip: not for a search, not for a request, and not for what the DJ learns.

Songs the listener queued before the DJ started wait until the session is over. Songs queued during the session play next. For
example, A and B are queued, the DJ starts with songs 1 to 5, and then the listener queues C:

| When | Spotify's queue |
|---|---|
| during the session | C, 1, 2, 3, 4, 5, A, B |
| C has played, then an album is started | A, B, the rest of the album |

The mod writes the queue in this order when the session starts, for each new set, and after Spotify was closed. Songs that Spotify
adds by itself when a queue runs out (autoplay) come last. When the listener drags one of their songs above the DJ's, it counts as queued during the session.

The mod also stores the listener's songs, because Spotify can drop them. Once the mod has written the queue, Spotify treats A and B as part of the session and not as songs queued by hand.
When Spotify is closed, it drops them. When the session ends, 9.1.90 drops them too, and 9.2.10 keeps them as songs of the album that was started. So the mod stores
the songs queued before the start and those queued since, and puts them back as songs queued by hand. This stored list is called the **saved queue** below. `SGDJKeeper.m` decides
what to store and what to change, and keeps the list in the app's preferences (`spotifyglass.vitrineDJ.queues`, which no settings page shows). `PlayerQueue.x` sends the changes to Spotify's player, the class `SPTEsperantoPlayer`.

- **A session starts** with `playContext:options:` on Spotify's player. This takes the address (URI) of what to play, such as an
  album's. The mod makes one up, `spotify:internal:vitrine-dj:<id>`. No server knows it, so Spotify plays the songs the mod gives it and
  cannot load more for that address.
- **More sets:** when under three of the DJ's songs are left, the mod adds the next set to the queue with the player's `setQueue:`.
- **Whose song it is:** each song in Spotify's queue has an id, the uid, by which the mod tells the DJ's songs from the listener's. The mod makes the uids of the DJ's songs, and each begins with the
  session's address. Songs that it puts back during a session get a uid that begins with `vitrine-`, by which it knows them later. All other uids come from Spotify.
- **After the session** the mod adds the songs of the saved queue that were not played, in their order, with the player's `addToQueue:`. Before that it takes
  the DJ's songs out, because Spotify can keep those when something else starts. The listener's songs that Spotify kept are taken out in the same write, so that
  each is there once. Only `addToQueue:` makes a song count as queued by hand. With `setQueue:`, Spotify 9.2.10 ignores a change of `provider`,
  the field that says who queued a song.
- **The mod waits until the queue is complete.** When something else starts, Spotify first reports three songs of the queue at most, and the rest up to about 1 s
  later (9.2.10, 2026-12-23). So the mod reads the queue 1 s after its last change, and if there are exactly three songs then, the list may be cut short, and it waits until 4 s after the other thing started. A change made from the short list would leave the DJ's songs behind those three in the queue, and add the listener's songs behind them a second time.
- **A tap on a song in the queue** plays it and drops the songs before it. The listener's songs from before the start wait behind the DJ's, so a tap on one of them drops the
  rest of the set, and the mod adds the next set at once.
- **When Spotify is closed and opened during a session,** Spotify brings the session back,
  paused, but the songs queued before it are gone. The mod then puts them back behind the DJ's songs, and they stay in the
  saved queue. Spotify keeps the songs queued during the session (seen in 9.1.90). If they are gone, the mod puts them back too.

Special cases:

- **A song leaves the saved queue** when it was seen playing, when the listener took it out of Spotify's queue, or once it is back in
  Spotify's queue after the session. A song can also be missing from Spotify's queue because the mod has not put it back yet. So when the
  listener edits the queue during a session, a missing song counts as taken out only if it was there just before the edit. It then leaves
  the saved queue at once, since Spotify can be closed the next moment.
- **Accounts:** each account has its own saved queue, so songs of one are never put in the queue of another. In the preferences, each
  saved queue is stored under a part of a hash of the user name, not under the name. After a log-out the mod leaves the queue alone until Spotify says who is signed in.
  The list of the last 300 songs (see "Which songs play") is shared by all accounts on the phone. What the DJ learned is each account's own.
- **When the DJ does not start:** the saved queue has to be stored before the DJ plays, so the mod first needs the account and Spotify's complete queue. While the
  queue keeps changing, it waits up to 10 s and then takes what it has. If it
  does not get both within 15 s, the DJ does not start, and a banner says "Spotify did not answer". The device log (`make log`) says which of the two was missing.
- **Retries:** Spotify puts a new session's songs in its queue in parts, within about a second, the later parts behind the listener's songs. The mod puts the queue in order when all of
  them are there. Spotify also refuses a write when the queue changed after the mod read it (its error is "Conflict"). When the songs are not all there or the write was refused, the mod reads the queue
  and tries again every second, five times at most. At the next song or pause it starts over with five more. Until
  it succeeds the listener's songs can play before the DJ's, and they stay in the saved queue. A command that Spotify does not
  answer counts as failed after 15 s.
- **When Vitrine DJ is switched off** during a session, the songs of the saved queue are put back at the next launch, and the DJ's songs are taken out once
  something else plays. When Vitrine DJ is off and no session was left open, no code of the DJ's queue runs.
- **Other devices:** the phone picks the sets, so its Spotify has to keep running; the background is enough while iOS lets it run. The DJ can be started while another Spotify Connect device
  plays: the songs play there, and new sets are written into that device's queue. The listener can then move playback to the phone.
  Moving a session from the phone to another device may not work, see "What was tested, and what was not".
- **Two phones with Vitrine DJ on one account:** each phone has a saved queue. Both see what the account plays, and recognise a DJ session by
  its address. The second phone fills its saved queue with the listener's songs that it sees in Spotify's queue during that session. The phone that started the session puts the songs back when it is over. Spotify may be
  closed on that phone by then. So the second phone waits 20 s after the end of the session, and then puts back the songs that are neither in Spotify's queue nor were played in the meantime. If
  that fails, it tries again 5 s after each change of what plays. The waits make it unlikely that both phones add the same song at once.
- **Repeat:** with repeat on, Spotify puts songs that the session has already played in the queue again, with the same uids. The mod removes them.
- **Known limits.** "Suspended" means that Spotify is in the background and iOS does not let it run:
  - A song that was played or taken out on another device, while Spotify was closed or suspended on this phone, comes back.
  - A song that was taken out just after Spotify's queue had changed for another reason, before the mod had read it, comes back too. So does one that
    was taken out while the mod was still putting songs back.
  - A song that was queued while Spotify was suspended on this phone is lost if Spotify drops it when it is closed.
  - When the same song was queued more than once, some of its copies can be lost, and rarely all of them.
  - When Spotify is closed on both phones and the session ends on a third device, the songs come back when Spotify is opened on one of the phones.
  - When Spotify takes more than 15 s to add a song that the mod puts back, the mod tries again and the song can come twice.
  - Two phones that put the same songs back at the same time put them in twice.

### After the listener's own music

With **Continue when your music ends** on, the DJ goes on where Spotify's Autoplay would: after the last song of an album, a playlist, Liked Songs or an artist's songs, and after what the listener queued. The set is the radio of the album,
or of the last song when it was a list, without the songs that were just played. "That was {seed}. Here's more like it." It is a session like any other, so "Stop after this set" ends it.

- **When it knows** (`comesAfter` in `VitrineDJ.x`): the next song that the player lists is one of Autoplay's. So the DJ comes only where Spotify would have gone on by itself. With Autoplay off in Spotify's settings no such song is listed, and the music stops.
- **It never cuts off anything.** The set is picked, and its introduction recorded, during the last song. It starts in Autoplay's first moment, with the sound silent while the start takes its second or two, or not at all: when it takes 2 s, the listener chose another of its songs, or the last song was skipped before the set was ready, Autoplay goes on. When the start is given up after it began, the first two or three seconds of Autoplay's song were silent. With Automix on it also stays out when the last song was not played to its end, as Spotify can have blended the two. No banner tells of a set that was not found.
- **It stays out** while a sleep timer runs (the mod's or Spotify's), in a Jam, while another device plays, with Crossfade on (the end of the last song is still heard then), with Karaoke, Stage or Lossless on (Autoplay's song cannot be kept silent then), when the music is paused, after an episode, after a single song from a search, and while the DJ still looks for something that was asked for. After "Stop after this set" the session has no Autoplay song after it, so it stays over.
- An ad between the last song and Autoplay's makes it miss its moment.
- **Shuffle:** the DJ's session plays without it. An album's page keeps its own shuffle, and the listener's next album plays as its page says (Spotify 9.2.10 in the simulator, 2026-12-24).

### More, less, back, and not me

The heading "DJ" at the top of the player is a button: a small chevron after the name says so, and a tap opens a menu. The heading is one line, as the ordinary one is.

- **The reason** follows from the source of the set (`SGDJReason` in `SGDJLines.m`), such as "More like Queen", "New picks for you, from Discover Weekly" or
  "You asked for rainy day jazz". It never says "Mix". It stands at the top of the menu, on as many lines as it needs, and VoiceOver reads it with the heading. Until 2026-12-24 it was also a second line under the heading, cut off there when it was long. It is there with DJ voice off
  too, but not while a song from the listener's own queue plays.
- **More like this:** the next 3 sets that begin within 2 hours lean towards the set. They come from the same source while it has songs, then from the radio made from it, then from another source of its kind. A banner says so, and what plays goes on.
  Of a request for songs like another one, the sets lean towards the radio of that song or artist. Of any other request the menu does not offer it, since no source is like it.
- **Less like this:** another set starts at once. For 2 hours the kind of that set is held back, and so is the radio made from it. It plays only when no other source has songs. Of a request, the DJ goes back to its own sets, and no kind is held back. A song liked in the refused set does not bring its radio next.
- The newest tap on a kind counts. A tap changes no score of a source, a song or an artist. The last 100 are kept under `taps` in the DJ's memory: `at` (Unix seconds), `more`, `source`, and when known `kind` (`SGDJKind`), `seed`, and `guest` for one made during "Not me tonight".
- **Previous set** plays the set before from its start, without an introduction. Each further tap goes back one more, up to the last 10 sets, also after a relaunch, but not to a set of another account.
  It is a new session, as after a press of the DJ button, so the listener's queue is kept in the same way. The set that was ready plays after it.
- **Back to Rumours:** for 5 minutes after the DJ cut something off, the menu goes back to that album, playlist or podcast, at the same song and second, which it shows below the name (`keepPlace` in `VitrineDJ.x`; `SGPlace` of "Go back" does it). "Previous set" stays below it when there is one.
  A shuffled playlist goes on with the same song, and what follows is shuffled anew. There is no such row for a song that the listener queued, autoplay, a radio or a search, as Spotify cannot start those again, nor when the DJ started during an ad or in a Jam. What was paused counts as cut off too. It goes when other music plays or another account signs in. More sets within the 5 minutes change nothing.
- **Stop after this set:** the set plays to its end, then the songs the listener has queued, those of before the DJ started too, and then the music stops. A set that was ready is thrown away, and one that was in the queue already is taken out, unless it began meanwhile, or is what a search has found: then that one is the last. When Spotify refuses, it is tried again at the next song (`end:` in `SGDJShow.m`, `leave:in:done:` in `SGDJKeeper.m`).
  The menu has a check mark while it holds, and a second tap ends it. So do "More like this", the DJ button, a request, "Previous set", other music and closing Spotify. Two skips in a request's last set bring nothing else. When the listener plays the session again after its end, the DJ goes on.
- <a id="not-this-song"></a>**Not this song** is the X between the title and the add button, in the redesigned player, upright and on its side. A tap skips the song and the set goes on: however many are refused, it is no search, and a request does not go on to its next match. Spotify is told nothing but the skip. What it teaches is under [What the DJ learns](#what-the-dj-learns), and that takes the place of the skip's own score.
  It is there while a song plays that the DJ chose, not one that the listener queued or asked for by its name or its album, also after a relaunch or "Previous set". For 6 seconds a message says "Not picked again". During "Not me tonight", with Learn from what I play off, or while no account is known, the X teaches nothing, and the message says "Skipped" with the song's name.
  A tap on the message takes back what was learned and plays the song again, from where it was left, or from its start when it was left in its first 5 s or cannot be silent for a moment (as with Crossfade on). The song that had begun comes next, and the rest of the queue stays as it was. Neither change counts as a skip, and the X works on the song again. When the listener has gone on to another song, other music or another account, the tap only takes back what was learned. So it does when the X was on the very last song and a new session began.
  The way back is a write of the queue, the song and then a new copy of the one that plays, and a skip (`bringBack:` in `SGDJKeeper.m`, `SGDJRefusal.m`). Spotify's own step back does not do it. In a phone's log of 2026-12-23, back from the fourth song of a set that was written into the queue went to a song of the session's first set, and the song it left did not come again. Back within the first set, with another set waiting, went on with that set and not with the song it had left. The write waits until the song has played for a second, as every write of the DJ's does.
  Spotify's own X is never beside it: that one belongs to the ordinary title row (`InformationElementsUnit`), and the DJ's row (`DJMInformationUnitViewController`) has no place for one on 9.1.90 and 9.2.10. The native look has no X (`placeRefuse` in `PlayerHeader.x`, `SGVitrineDJRefuse` in `VitrineDJ.x`).
- **Not me tonight** is for when someone else picks the music. Until 6:00 the songs that play do not count for the DJ: not for the most played songs, "I see you've been listening to", the radios or the scores of the sources. It is in the menu, with a check mark while it is on, and on the
  settings page, which says until when it is on. A second tap ends it. The time is that of the phone's clock: in another time zone it ends when it is 6:00 there, and after 24 hours at the latest. It also ends when the clock is set back to before it was turned on.
  It covers only Vitrine DJ. Listening stats and Spotify itself count the songs as always, so Spotify's own playlists can still change by them.

### Song match

Song match is a switch on the DJ's settings page, off by default. With it, the DJ picks songs that go together. It looks them up in a file on the phone, which the
listener downloads there in one of two sizes. The lookup sends nothing. With the switch off, the DJ plays the first songs of the playlists found for a request, and any songs of a radio.

- **The file** holds 64 numbers for each song. Songs that people put in the same playlists have similar numbers. They come from
  [Embeat's Track2Vec](https://huggingface.co/GD-Studio/embeat-track2vec) (MIT). `harness/vitrine-dj/song_match.py` makes two files of it: the
  500,000 songs that are in the most playlists (14.1 MB), and all 1,093,603 (30.8 MB). Songs released later are not in them.
- **Picking:** the DJ takes the average of the 64 numbers of the songs it could play, leaves out the quarter farthest from it, and takes the average again. A request then plays
  the songs nearest to that first. A radio plays songs at random from its nearest third. A song that is not in the file goes in the middle
  of the order, so a radio plays it only when the nearer ones are used up. When the file has fewer than 8 of the songs, the DJ picks as it does without it.
- **Where it is used:** requests that are answered with playlists, requests for songs like another one, and radios. It is not used for an artist's songs, an album or one named
  song, because the request already says what to play.
- **Cost:** nothing stays in memory. A match reads the file once: 7 ms with the small file and 14 ms with the large one on a Mac, with about 3 MB of memory while it
  runs. In the simulator two matches took 31 and 46 ms with the large one. It was not measured on an iPhone.
- **What it improves:** in a blind test on 2026-12-23, two language models counted how many of five songs fit. 145 sets were compared:

  | Fitting songs of five, on average | Without Song match | 500,000 songs | 1 million songs |
  |---|---|---|---|
  | 123 requests | 4.19 | 4.56 | 4.56 |
  | 22 radios of artists | 3.09 | 3.59 | 3.34 |

  The large file is no better than the small one: for radios the difference between them is within chance. It only knows more songs. The settings recommend the small one.
- **The download** comes from the Hugging Face repository [My-Name-Is-Jeff/vitrine-dj](https://huggingface.co/My-Name-Is-Jeff/vitrine-dj), as
  `song-match-500k/songs.vsm` or `song-match-1m/songs.vsm`. The app keeps a file only when its SHA-256 is the one in
  `SGDJMatches.m`. A new run of the script can give other bytes, so a new file needs a new SHA-256 there. On a debug build (one with FLEX), a file put at
  `Library/Application Support/Vitrine/DJ/dev/song-match-500k/songs.vsm` (or `song-match-1m`) is used without a download and without the SHA-256 check.

### The voice

With DJ voice on, the DJ introduces each set: it says what the set is, then which song starts it, such as "Here are a few you already know.
First up, {song} by {artist}." The other songs are not introduced. DJ voice is a switch on the DJ's settings page, off by default.

- **When it is said:** at the change of songs, never in the middle of one. A set that the listener asked for starts with the voice, and the song comes after it. A set that follows by itself has its
  introduction over the first bars of its song or before the song, as the next point says. It is not said over the end of the song before.
- **Over the song or before it:** when the sentence ends before the singing starts, by the times in Spotify's lyrics, it is said over the first bars, with
  the music 13 dB lower. Else it is said before the song: Spotify plays the song without sound, and when the sentence is over the mod moves the song back to
  its start, or near its singing (below), and gives it its sound. Many songs need this: of 39 with timed lyrics, 17 sang within 5 s. Without timed lyrics, only a sentence under 5 s is
  said over the song. Meanwhile the player shows the DJ in place of the song.
- **The DJ in the song's place** (`PlayerVoice.h`): Spotify's DJ has an item of its own in the queue for each sentence, marked `is_narration`, and its player draws the circle for it. The mod cannot make such an item: Spotify 9.2.10's core drops that mark
  from songs that a play command names, and stops at the item on Next. So only what the player is told changes. While a sentence is said before a song, or a few words are said first with what plays silent, `PlayerState.x` gives Spotify's player the song with that mark, the
  title "DJ", the DJ's cover and no length. The player then shows the circle, no time and no Add button, and the mini player, the lock screen and the Live Activity show "DJ". The song and its cover come back when it has its sound. The core, the queue, the statistics and what the DJ learns still have the song as it is.
  - The song keeps its address, since Spotify's screens ask the server about each address that they do not know. The player looks up the title and artist by that address, and the now playing bar and the Lock Screen their cover, so `PlayerVoiceViews.x` writes over the two labels and shows the circle as those covers. It does so on the player's cover too: 9.1.90 kept the song's there.
  - The circle moves with the voice (`PlayerVoiceCircle.x`). Spotify's core measures what plays and sends its screen a loudness for each 0.04 s, and a timer of the screen's draws the value for the place in the narration. That timer starts when `DJMNarrationEventSource` hears of a
    narration, and `DJVisualizationMediator` keeps the values and the place. Both listen to the player itself and knew only of the silent song, so the circle stood still. They are told of the DJ too, and at the first word the mediator gets the loudness of the whole clip (`VoiceLevels.m`) and how much of it is said.
    Spotify's own timer and drawing do the rest. The screen also ends a narration at any player state that says music plays, which `DJMPlayerEventSource` tells it. A new song brings a few of those in its first moments, which is when the DJ mostly comes on, so they wait while the DJ speaks and the last one is told when it is done. The log has a line for each clip (`voice N: the circle gets …`). Where Spotify shows an ordinary cover, outside a session of the DJ's, the mod's picture of the circle grows with the same values, except with Reduce Motion. The circles in the now playing bar, on the Lock Screen and in the Live Activity stand still.
  - Lyrics that are open close, upright and on its side, and open again when the song is heard. They stay closed when the listener touched the player meanwhile, closed it or opened something over it (`bringBack` in `PlayerLyrics.x`).
    Lyrics on the lock screen, in the Live Activity and in Picture in Picture pause. The ⋯ menu is still the song's.
  - It stays until the first word of a song that begins with silence, and goes at once on a pause, also in the words that are said first.
  - What only the screens are told is no news of the song: the mod's own clock for speed (`SpeedPitch.x`) and its note of which songs have lyrics (`LyricsHook.x`) leave it out.
  - It does not come for a sentence over the music, for the short silence before a song starts near its singing, or when another device plays the song.
- **Waiting for the sentence:** mostly it was recorded with the set, ahead of time. Only the first set of a session, a request, and a second press of the DJ button within 10 s have to wait for it: what plays goes on for 2 s
  at most after the songs were picked. Then the set starts without a sentence, and none is said later. A set that follows by itself can still get its sentence in the first 3 s of its song.
- **What is said first:** a few words recorded before, so that the voice comes at once and not after the songs are found. While they are said, the songs are picked and the first one loads without sound. The introduction follows them. If it is
  not ready 1.5 s after them, the song starts without it.
  - A greeting, one of 6: when the DJ starts and has not played for 15 minutes, or for the first time in a launch.
  - That something else comes, one of 6 ("Okay, switching it up."): when the listener presses the DJ button while the DJ plays, or when a set follows by itself and more than half of the songs of the set before were skipped, before they counted as a
    play. In the second case it is joined to the introduction. It is left out when it would not be true, that is when the next set is from the same playlist or is the radio made from the one that was skipped. It is also left out for two sets in a row, for songs of
    a request, after something else was played, and after a launch, when the skips are not known.
  - That the DJ looks, one of 6 ("Let me see what I can find."): for a request, over what plays, which goes on.
  - The mod keeps one recording of each in memory, about 1 MB together, and makes a new one after it was used. The greeting is recorded when Your Library is opened, the others after the first introduction. If one is not ready, the set starts without it.
  - When nothing plays on the phone, there is no sound to mix the voice into. The words are then said when the first song plays.
- **What the log says:** "a lead of 1.8 s is said" for the first words. For each sentence, how long it took to get the song's name and its lyrics, and for each part of it the language, the quality of the voice (1 basic, 2 enhanced, 3 premium), and the seconds until the voice was
  found, until its first sound and until its end. A title in another script is a part of its own.
- **Starting the speech engine:** a sentence takes 0.2 s when Apple's speech engine runs, and 0.6 to 1.9 s when it has to start first, once over 3 s (2026-12-23). So the mod starts the engine once a launch, by recording the greeting, when Your Library is opened (the DJ's row is there) or when the DJ is started, whichever comes first.
- **What ends it:** a pause stops the voice, and the song starts from 0 when it is played again. A skip, another start or a jump in the song stops the voice and gives the
  music its sound. In the first 0.5 s of a sentence a change of song does not stop it, because Spotify sometimes reports another song for a moment at a start (about once in 40). If none of these ends the sentence, the code that mixes the voice into the music (`SpeedPitch.x`) brings the music back 2 s after the last word.
- **When it is silent:** with VoiceOver, in the sleep timer's fade, and while the mod's Karaoke or Stage is on or its Lossless is switched on, since the voice was
  not tested with those three. Also when the sentence could not be made, or the song plays on another device. The log then has the line
  "a set is not announced" with the reason, or "the sentence ends" when the voice was stopped.
- **How much it says:** "Now and then" introduces requests, and of the other sets one after two without a word. "Only on requests" leaves out the greeting and the introduction of all others. More sets of the same request are not requests in this sense.
- **When a request goes on:** later sets of the same request, or of a kind that was asked for, get a short line of their own, one of 13, such as "A few more like that." or "Still going with {request}." About half of them name the first song too. An album that goes on gets none.
- **The lines:** there are 84 that say what a set is, 13 for a request that goes on, and 12 that bring in its first song, such as "Kicking off with {song} by {artist}." The DJ says one that fits the set and one for the song, put together by chance. A line of
  the last 10 sets that were introduced is not said again, also after a relaunch, and that goes for the words said first too. When all lines that fit a set were said, one that is true of any set takes their place, and after those only the first song is named. When all greetings were said, there is none. They are translated into each language of the mod. A line is used only when it is true (`SGDJFactsOf` in `SGDJLines.m`):
  - "some of your most played songs" only for a set from Listening stats, and "Here's more like {seed}" only for the radio of that artist or song, for an artist's mix, or for a request for songs like it.
  - "I see you've been listening to {seed}" only when Listening stats has three plays of it, not chosen by the DJ, in the last 7 days before the DJ was first used in this launch. An artist is looked up there by name, since no address is stored.
  - "Got a fresh set for you" and seven more are for a set of which nothing is known, or whose own lines were all said lately.
  - The DJ never says the word "Mix". Of "60s Mix" it says "the 60s", of "Rock Mix" "some Rock", and an artist's mix is announced like the artist's radio. "Let's go back to" is not said of the present decade. A mix whose name does
    not end in " Mix", as in some languages, and a Daily Mix are "close to what you usually play".
  - `scripts/check-languages.py` fails when a translation lacks a name or its full stop. The harness checks that the words said first and the line after them do not begin alike.
- **The sound:** Apple's speech synthesis speaks with the best installed voice of the language: premium, then enhanced, then the
  language's default. Of two equally good ones the male voice is used. A title or an artist in
  another script gets a voice of that language. `SGPlayerSpeak` (`SpeedPitch.x`) mixes the voice into Spotify's output, so the mod's mute
  covers it and nothing of it reaches Spotify.

### Spotify's screens and messages

- **The DJ screen** shows when `-[SPTPlayerState isEndless]` answers yes. Its DJ button works when two more classes of Spotify's agree:
  `AIDJPredicatesImpl` has to say that the DJ plays, and `CompositeJumpable` that there is another set to go to. The mod makes these
  answer yes while Vitrine DJ plays.
- **The labels:** the player's heading reads "DJ", as with Spotify's DJ. For the mod's songs Spotify leaves it empty or writes "Queue",
  so the mod hides it and draws a heading in the same place, with the menu (above). A tap counts 160 pt wide in the whole row of 48 pt. In the redesign `PlayerHeader.x` puts the name level with the ordinary one, under the grabber, and a tap counts 44 pt high, 14 of them below the row. The text grows up to the size XXXL.
  `harness/player` checks both looks (`dj`). The sheet's greeting is replaced too, because Spotify's names a voice of its
  own ("DJ X").
- **Starting:** the row in Your Library and the sheet both make Spotify send a message to play the DJ's playlist
  (`PlaylistPlayService` `Play`, through `SPTEsperantoCosmosTransport`). The mod answers that message itself and starts a set. Spotify
  then shows "DJ is not available in your country", because its server has no such playlist for the account, and the mod closes that.
- **The library row** is added to the items Spotify loads for the library (`YourLibraryService` `StreamAll`). Nothing is written to the
  account. When the library already holds Spotify's DJ, that row gets the name Vitrine DJ. A tap on it while the DJ plays opens the
  player and leaves the session as it is; otherwise it starts one. Its second line is Spotify's and always reads "Tap to start".

### What was tested, and what was not

Vitrine DJ was run in the iOS Simulator on 2026-12-22 and 2026-12-23, on a Free account with the mod's Spoof Premium switch on. "Works" means that it was seen in the app, its log or Spotify's queue. The simulator was muted.

On an iPhone (15 Pro, Spotify 9.2.10, 2026-12-22) the listener's queue worked, also after Spotify was closed, with the code of commit 7c89cb56. A build
of 2026-12-23 introduced its sets there, but too late. The voice's timing was changed after that, and the new timing was not run on an iPhone.

| In the simulator | Spotify 9.1.90 | Spotify 9.2.10, the version Vitrine is made for |
|---|---|---|
| The DJ screen, its labels, the row in Your Library, Your Top Songs | works | works |
| The DJ adds its next songs when few are left | works | works |
| Requests, with Song requests on Automatic | works | "songs like Radiohead" and "more like this" work; no others were tried |
| Radios of artists and songs come after Familiar sets, with a sentence that names the artist or song | not run | works |
| Song match: both files download from Hugging Face, are checked, and can be removed | not run | works |
| Song match: pause and resume of a download, and a request and a radio picked with the file of 1 million songs | not run | works, with the files on a test server on the Mac |
| The voice introduces a set, over the first bars or before the song | works before the song | works |
| 14 quick skips, to the end of the session: the next set starts by itself | works | works |
| Songs of a blocked artist stay out of the sets, also when a request names the artist | not run | works |
| A tap on the row in Your Library while the DJ plays opens the player | not run | works |
| A pause, a skip, a new start or a jump in the song ends the voice, and the music is back | not run | works |
| The listener's queue comes back, in order and with no song twice, when an album is played after the DJ | works | works |
| The listener's queue comes back when Spotify was closed and opened while the DJ played | works | works |
| After a tap on a queued song and then another song from Search, none of the DJ's songs is left in the queue, also when Spotify is closed right after | not run | works |
| A song removed from the queue stays out | works | works, during the DJ and after it |
| A song moved up or dragged in the queue stays where it was put | works | not run |
| The DJ is started on one device while another device is the player | works | not run |

Not run, or only in part:

- **Keeping the listener's queue** (`SGDJKeeper.m`) with two phones, and when Spotify refuses a change of the queue: only in
  [`harness/vitrine-dj`](../harness/vitrine-dj/README.md#queuem), against a stand-in for Spotify's player.
- **Clearing the whole queue** in Spotify's queue page during a session: not tried.
- **Moving the DJ to another device while it plays** (Spotify 9.1.90, two simulators, once each way): a move to the device on which the DJ was started
  worked. A move away from it failed: Spotify's device list showed the other device as "Unavailable". The cause is not known.
- **Not this song:** the X, its place and its tap were checked in `harness/player` (`refuse`), and what it teaches in `harness/vitrine-dj`. The user ran the X on a phone on 2026-12-24: it skips. That undo plays the song again was checked in `harness/vitrine-dj` only, against a stand-in for Spotify's player, and not in Spotify.
- **Accounts:** a Premium one, and a Free one without Spoof Premium, were not tried. Neither was signing in to another account.
- **Your All-Time Top Songs,** a playlist beside the yearly ones: the account did not have it.
- **An AI service:** tried with a stand-in server, never with a real key.
- **Apple's on-device model,** which reads requests that Spotify's search does not understand, never ran inside the app, because the simulators have it
  switched off. `harness/vitrine-dj` replays answers that it gave on a Mac.
- **Words by an AI** (2026-12-24): Apple's model worded introductions on a Mac, and in the simulator it gave an error, after which the ready-made line was said. A service with a key was not tried.
- **The shortcuts and the control** (2026-12-24): what they send Spotify started a set after 1.6 to 1.8 s, and one for a request after 2.5 s, in the simulator. Siri, Control Center and a start while Spotify is
  closed were not tried.
- **Playing a playlist from its top for a mood or genre request:** in `harness/vitrine-dj` only.
- **The DJ in the song's place** (2026-12-24): in the simulator with a silent local file and the display switched on by hand, in both looks on Spotify 9.2.10 and 9.1.90, also with lyrics open, in landscape, and in the Record player style (9.1.90). When it comes and goes is checked in `harness/vitrine-dj` only, and when lyrics come back also in `harness/player`. Not tried: a real set with the voice, the Live Activity, and a locked phone.
- **The circle moves with the voice** (2026-12-25): in the simulator on Spotify 9.2.10 and 9.1.90, in the redesign, with a silent local file, the display held on by hand and a made-up clip that ran through the real mixing at a volume of 0. Spotify's circle moved with the clip and rested in its silence, and its timer ended with the display. The mod's picture was seen to move on 9.2.10 only. With the display switched on as one silent song gave way to the next (9.2.10), the circle stood still, as on the phone, until the states of the new song were held back while the DJ spoke.
  That the values are the voice's at the moment it is heard is checked in `harness/vitrine-dj`. Not tried: a real set, Reduce Motion, and an output that stops in the middle of a sentence, where the circle would go on without the voice.
- **The voice** is meant to stay silent with VoiceOver and in the sleep timer's fade, and to stop at a phone call. None of these was tried. Nor was a set that
  plays on another device, where the voice stays silent; only the harness has that case.
- **The length of sets, and queues with 8 to 12 songs of the DJ** (2026-12-23): in `harness/vitrine-dj` only.
- **Sets made ahead, a session that starts again when it has run out, and what is said first** (2026-12-23): in `harness/vitrine-dj` only.
- **AutoMix,** Spotify's blending of one song into the next: whether it works between the DJ's songs is not known, because it blends nothing in the simulator.

## DJ queue

The queue implementation is organized as internal model/order (`DJQueueState.inc`),
core commands (`DJQueuePlayback.inc`), transition handling (`DJQueueTransitions.inc`),
history/lens (`DJQueueHistory.inc`) and the Spotify Logos page hooks (`DJQueue.x`).
The `.inc` files are compiled into the DJQueue translation unit: this preserves the
existing session-scoped statics and cross-hook ordering rather than introducing a
second mutable copy of DJ queue state. Native and Redesigned implement their own
`DJQueueButton.m` files; Shared only supplies action/state callbacks.

On until switched off (`spotifyglass.djqueue`, Player › DJ, read at launch; `Shared/Player/DJQueue.x`). In the AI DJ's
session (its playlist, `spotify:playlist:37i9dQZF1EYkqdzj48dyYq`) Spotify's queue page shows the DJ's tracks to come,
each "Up next" card as a row of its own before the track it introduces. In any other context every hook passes
Spotify's own through.

- **How many:** the DJ's segment, about five tracks. The player's state subscription asks for two tracks to come and
  two behind; both caps are raised to 16 for the one launch-time subscription, before a context is known.
  A global subscription cannot be changed per context without safely resubscribing Spotify's player observers, so
  no state-based conditional is used
  (doing so loses the next DJ tracks on a later DJ launch). The simulator A/B
  comparison found +14 future and +10 previous track references in ordinary
  playback. See `docs/pr227-getstate-cap-measurement.md`; this is **not** a CPU,
  memory-byte or network-traffic measurement. (With two previous tracks,
  stepping back across segments previously found only spent ones.) With a
  cap of 80 the core still gave one segment (9.1.90): the next is made when the core comes to the last track of this
  one. The core asks for it itself, with no context page from the app (no `play`, `updateContext` or
  `updateContextPage`), so it cannot be asked for earlier. With nothing of a segment left but removed or played
  tracks, the output is muted 0.7 s before the end while the player skips to the segment's last item, then to the
  next segment's first once it has come (up to 6 s). These internal skips do not issue Pause/Play commands, so the
  transport stays playing; audio may still be briefly silent while the next DJ page loads. Next pressed then does the same at
  once, and a tap on the segment's last row with removed or played tracks after it in the core's order plays that
  track from the core's queue once the next segment has come (gone to directly, the core made no next segment). The future is read only up to
  `spotify:delimiter`: past it the core repeats the session with other uids.
- **Removing:** a swipe or Edit hides the row, and the player passes the track when the core comes to it. In Edit a
  tap on a row ticks it and plays nothing. Edit is told by its close button: the table is always editing, as that is
  how it shows the reorder handles. Spotify keeps the ticks itself (the table has one row selected at a time),
  so they are followed tap by tap. Remove and Move up act on the ticked rows when the button is pressed: Spotify's
  Remove sends the core only its own queue, and nothing when that is empty. Move up puts the ticked rows first in the
  user's order, below the "Up next" card on top. Spotify 9.1.90 does not show an Undo toast for
  Vitrine's synthetic DJ rows removed in Edit; the tweak deliberately does not intercept other snackbar buttons
  (their Undo continues to belong to Spotify). The X button clears the ticks.
- **Back:** follows the session's logical track history, including the rows passed by tapping a later song.
  For example, tapping through 1, 3 and 5 preserves 5–4–3–2–1 on Previous. A track played from a queue copy
  has its original DJ identity in that history, and the core's retained instance is used when available.
  An internal muted landing used to load the next segment is not a listened-to track. A step back is not overridden
  by reorder enforcement; after it, Next walks forwards through the same history. Past the first three seconds,
  Spotify's restart-current-track behavior is retained. Checked by `harness/dj-queue/check.py`.
- **Segment transitions:** a spent context track is skipped before its audio starts, including when the next
  segment's card is already available in the user's order. When the core must land on the segment's last item
  to load more, the local music output is gated independently of the sleep timer's gain. No explicit pause is sent
  for these reordered-track handovers: the final destination is acknowledged before the gate opens; Spotify's skip
  itself can resume playback. The anchor
  is not put in the logical history. A song and its outro can share a UID: confirmation checks the physical URI,
  so a song cannot open the output gate as if it were its voice. The player's song and clock retain the last
  real snapshot while the core visits an internal anchor. `harness/dj-queue/check.py` exercises delayed command acknowledgements,
  Spotify's automatic resume on skip, and zeroing/releasing the independent output gate.
- **Logical last song:** before entering a reordered final song whose physical context still has spent items
  after it, the context visits its anchor and obtains the next segment. An existing owned queued copy is
  reused, and the same preparation runs for Next and automatic playback. The session's clock watcher remains
  active when future/order updates arrive after the track callback, so an empty transient snapshot does not
  disable automatic advancement. The player retains its pre-handover state through the muted skips,
  then the queue and player are refreshed with the confirmed destination.
- **Next DJ Set:** the DJ queue and its `Next DJ Set` button beside Edit are both **on by default**
  (Player › DJ: `DJ queue` and `Next DJ Set button`). The `Next DJ Set action`
  choice waits on the button, which waits on the queue: it is grayed out while either is off. Its exclusive choices are
  **Skip to next DJ segment** (default) and **Let DJ pick (request)**. The queue switch
  needs a Spotify restart; button visibility and action selection take effect immediately.
  Skip mode physically advances the current DJ set without making a request: it quietly
  visits the last item to trigger the core's next DJ page, waits for new `page_instance_id`
  / UIDs, and moves to its first item. If the next page is not yet published, a bounded
  physical Next advances past old anchors but not manual queue tracks. A 22-second
  timeout restores playback and keeps the old order if no new page arrives.
  Request mode now sends exactly **one** native-format suggested `prompt` signal immediately,
  using Spotify's English text “Surprise me with a new mix based on my taste.” (protobuf
  field 1; field 2 = 3, base64). There is **no preliminary native `jump`** and no
  independent fallback toggle. The code **does not hook the native Let DJ pick button**:
  Spotify's own behavior is unchanged. `DJPick.x` waits for an actual new page/intro
  instead of treating the signal call as success; after 20 seconds without a landing it
  reports an error and preserves the old custom order. Pausing or leaving the DJ session
  cancels tracking. The custom queue's owned prefetch is removed before the request and
  the old user order is discarded only on confirmed landing. A song that the user queued by hand and moved among the DJ's
  rows goes back in Spotify's queue then, and also when the DJ's session ends. Checks:
  `harness/dj-pick/` and `harness/dj-next-segment/` (live playback must be verified).
- **Artwork:** Home and Recents use the DJ's public cover (the DJ card's recorded `image_url`), cached locally.
  Each look owns its drawing hooks. Reused Library cells are never a source of another item's artwork.
  Spotify 9.1.90 can expose its official DJ as an ordinary `DJ, Playlist, Spotify` card without a model URI in the
  accessible hierarchy. A title alone is **not** enough to override an image: a playlist owned by the user can have the
  same name. The last field of the card's label is its publisher, so Spotify's gets the DJ's cover at once and any
  other keeps its own image, also while that is missing. A card that names no publisher needs another sign, such as
  "Made for you" (checked by `harness/dj-artwork/`).
- **Reordering:** the core takes no other order for the DJ's tracks (a `setQueue` with them rearranged leaves its
  future as it was), so the order is kept here and the player is held to it. A track the core would come to first is
  skipped to. Any other is queued (the core's own copy) and played from the queue, so the core keeps its place before
  the tracks it has not come to, and a card moved down still has its voice when its turn comes. The core is never
  stepped back to a DJ track: the now playing screens draw a step back backwards, and it lands after the voice.
  The core does not take a voice (`spotify:media:`) into its queue (asked to, it answers and leaves it out), so a
  track whose card has not played is never queued, and loses its card if it is ever played from the queue.
- **The copies:** a track played from the core's queue is a copy (a `q…` uid, `is_queued` and `queued_by` in its
  metadata), which Spotify draws as queued by hand: the queue badge, "Playing Queue". The now playing screens are shown
  it as the DJ's track it stands for (its uid, provider and metadata provider, the queue keys taken out), and so is the
  queue page, which draws its now playing row from the queue's own `track`. A skip of ours that the core takes to a copy
  of the track in its queue (put in before a launch) is taken as that track too. Back from a
  copy goes to the track before it and puts the copy's track first in the order again. A copy that is no longer
  wanted is taken out with a `setQueue` of the core's whole `nextTracks` without it (one of only the queued tracks is
  ignored). That list is the one the readers were told last, which can be from before the player moved on, and the core
  then keeps the copy: a second later the core's future is looked at, and the copy is taken out again (up to 3 times).
  After a launch the core can go back to a track before ones that played from its queue: a DJ track that played before
  the launch is no row, as the next put in ahead passes it.
- **Ahead of its turn:** the user's next (or, with no order, the core's next that was not removed or played) is put
  in the core's queue as the track before it starts, so a track that ends by itself goes on to it, not to the core's
  own for a moment. A track whose card has not played is left to the core, so the voice plays. The card is looked for
  anywhere in the core's future: its next item may be the DJ's words after the track playing. The track put in ahead
  is kept over a launch: still wanted, it is taken up; not wanted, it is taken out of the core's queue, instead of
  showing as a track queued by hand above its own card. A queued copy is looked for anywhere in the core's future, not
  only at its front: after a step back, the core has the track it left before its queue.
- **A tap** on a row passes the rows before it, as Spotify's queue does: the core goes to it in one skip when nothing
  the user put after it is before it in the core's order, and a copy put in ahead of anything else is taken out first.
  Nothing is put in ahead until the tap has been carried out.
- **The DJ's voice** sometimes plays with its cell's circle missing (only the blue backing): 0.8 and 1.6 s after
  the player comes to a voice, the cover list is reloaded if the centered `DJMContentLayerCell` has no
  `VisualizationView` showing.
- **The now playing screens** are told the state with its future in the user's order (`SGSetPlayerStateLens`,
  `Shared/Player/PlayerState.h`), so the cover list moves forward to the track the player goes to.
- **Over a launch:** the order, the hidden tracks, what has played, the voices heard and which copy stands for which
  DJ track are kept
  (`spotifyglass.djqueue.session`) and taken back when the launch goes on in the DJ's session. The first state of a
  launch is not taken for the player coming to its track. Songs queued by hand and moved among the DJ's rows are
  kept too, as Spotify's saved queue lacks them: they are queued by hand again after the launch, whatever plays then.

## Make targets

    make build      # out/vitrine-<version>.ipa with FLEX in it
    make release    # the same without FLEX
    make install    # build without FLEX, sign with your certificate, install over USB or Wi-Fi
    make install FLEX=1   # the same with FLEX, which is what make trees reads through
    make release PIXIE=1  # with Pixie (docs/pixie.md); build and install take PIXIE=1 too
    make release CLOVER=1 # with Clover (docs/clover.md), the same way
    make quick      # rebuild only the tweak into the app the last make install made, sign, install (seconds)
    make trees      # record view trees screen by screen (FLEX build open on the phone, USB)
    make session    # clean trees, as many snapshots per screen as you like: Enter saves, n goes to the next screen
                    # (SCREENS="playlist artist" for some); every snapshot says whether the mod was at stock
    make log        # stream [spotifyglass] log lines from the phone
    make flags      # regenerate the flag table from the IPA

build, release, install and flags take the one IPA in `ipa/`. With several there, name one: `make release
IPA="ipa/Spotify 9.2.10.ipa"`.

tweak/Makefile runs the source checks (`scripts/check.sh sources`: check-layers.sh, see Layers, check-traps.sh,
check-settings.py, check-languages.py and check-mistakes.py) before every build. `make check` runs them, check-change.py and the tests.
check-mistakes.py fails on six mistakes that were made here again and again, for cases that are not in scripts/known-mistakes.txt:
an ivar read through nil, text that skips `SGL`, a layout that ignores right to left, a repeating timer that does not say why, an account's data kept without
the account, and an SF Symbol newer than iOS 16.1 (on a Mac, from the list macOS keeps of them; Linux has none). check-change.py compares with main: it fails when that list has something new, and warns when a function changed in one of two copies only.
tweak/Makefile's `SG_WARNINGS` are on for every build and stop none, since Xcodes differ in what they warn of. They are errors in check-sdk.sh and
with `SG_STRICT=1`, which GitHub's Checks build with. check-nullable.py counts one more warning, `-Wnullable-to-nonnull-conversion`, for each file and fails when a file has
more places than scripts/known-nullable.txt says.
check-traps.sh fails on the known traps of AGENTS.md that a script can see in the source, Diagnostics/ left
out: an observer on the main queue for a notification other than a UIApplication…Notification, a repeating
NSTimer with no tolerance set within 15 lines or a repeating dispatch timer with no leeway, alloc/init sent
through objc_msgSend without a `void *(*)` cast and `CFBridgingRelease`, a display link capped at 60 Hz, a
controller presented without `SGPresentDark` earlier in the same function (the system's pickers and share sheet are left
alone, and a controller that came in as an argument is its caller's to set), and an `SGLog` line that prints an `NSError`, or a file's
name in Lossless, LocalFiles, Fonts or AudioEffects.
A line that is right as it is says why in a comment on the line before, in the form the message gives:
`// posted on main: <who posts it>`, `// timer: exact (<why>)`, `// alloc: <why>`, `// display link: 60 Hz (<why>)`,
`// appearance: <why not dark>` or `// logged: <why it is safe>`.

On every pull request and push to main, .github/workflows/checks.yml runs `make check` on Linux.
Of the C tests in scripts/tests/, accent-presets.c checks the accent color constants in SGPrefs.h, dsp-filters.c holds the Graphic EQ,
DDC and equalizer math of SGDSPFilters.m to what SGDSPFilters.h promises, with scripts/tests/shim standing in for
Accelerate, and translation-language-codes.c checks SGTranslationCodes.h. A pull request is also built on a Mac
as release.yml builds main, with an empty flag table in place of the one read from Spotify, with the
lock screen add-on, and runs the Foundation test of SGLRU. A job beside it runs `scripts/check-harnesses.sh --build-only`:
a harness that no longer compiles or links fails the pull request, and one that builds and then fails is only named, since
most are arm64 programs and the runner is an Intel Mac. `make check-harnesses` on a Mac fails for both, and leaves the log of each failure in out/harness-failed/. release.yml, checks.yml and build-ipa.yml check out Theos at one pinned commit, bumped in all three on purpose.

## Diagnostics

### DJ state subscription caps (PR #227 review)

Spotify 9.1.90 subscribes to `ESPGetStateRequest` **before** it chooses the
playback context, and the subscription persists when it switches to DJ. That
request has no context URI, so checking `SGPlayerState()` at subscription time
would cap DJ to two upcoming tracks forever. No request names its context
(9.1.90's holds only the two caps), so every one is raised, in every context: the
long-lived subscription must still ask for 16 future and 16 previous tracks if DJ Queue is
on. Lowering it without a supported subscription refresh causes missing DJ
queue rows. This is a known outside-DJ exception, **not** a claim of zero cost.

The simulator A/B run on 20 November 2026 found 16 versus 2 future
references and 10 additional previous references in an ordinary playback
state (**+24 track references**) over a stable one-minute sample. These were
one distinct sampled state per run; network bytes, CPU and heap were **not**
measured. The compatibility trade-off and details for review are in
`docs/pr227-getstate-cap-measurement.md`.

A build with FLEX in it (`make build`, `make install FLEX=1`) runs `Diagnostics/`: the tree server, the hang
sampler, and the phone driver, which lets an agent on the Mac work the app without anyone touching the phone.
The server listens on the phone's loopback, 127.0.0.1:8085, which the Mac reaches through iproxy over USB. A
build with the driver also listens on port 8085 of the phone's Tailscale address, never on Wi-Fi or cellular,
and answers there only to requests that also carry the `X-Phone-Token` header. The app logs the address and
token at launch (`driver: tailnet listener on …, token …`). `PHONE_HOST=<that address> scripts/phone.py state`
takes the token from `PHONE_TOKEN`, or else from the device log saved at `PHONE_LOG` (by default `out/spotifyglass.log`, where `scripts/dump-log.sh` suggests saving it). `GET /tree` answers with the visible screen's view tree, as `make trees`
records it. The driver adds `GET /<command>?<params>`, each answering JSON with `ok` and either what happened
or an `error`. A command needs an `X-Phone-Driver` header, which a web page on the phone cannot send to the
loopback without a CORS preflight the server never grants (`curl -H 'X-Phone-Driver: 1'`). It is compiled only with `SG_DRIVER=1`, which `scripts/pipeline.sh` sets for the builds that
carry FLEX; `make release` and the release workflow's build leave it out, and it starts only when FLEX is
there.

Such a build also logs, each time the app leaves the front and comes back, the gesture recognizers that are not at
rest (`gestures as the app leaves: ...`): class, state, the phase of UIKit's node under it and what it waits for, and
whether a system menu is open. For a screen that takes no taps: iOS 27's own report of a recognizer that holds the
others back names it only as `<private>`. A menu that is open when the phone locks is still open afterwards, in any
app, and `_UIHomeAffordanceGateGestureRecognizer` at phase 1 on the way back is iOS's and does no harm by itself.

It logs what iOS says of the first 40 changes of the volume in a launch (`volume: change ...`), to learn whether a press of
a hardware button can be told from a change of the route. Each line has iOS's reason (iOS 27 knows `ExplicitVolumeChange`,
`RouteChange`, `CategoryChange` and `VolumeLimitChange`), the category, the volume, the type of the port that plays, never a
device's name, and the reason and age of the last route change. iOS sends this only to an app that asks for it, and never in
the simulator, where the log says `observer_unavailable`.

`scripts/phone.py` is the client. For the phone it uses the iproxy that is running on 127.0.0.1:8085, or starts one and
leaves it running. A simulator is driven by its own port, `PHONE_PORT=8086` (`scripts/sim-build.sh`): for any port but 8085
no tunnel to the phone is opened, and a command stops when no simulator answers there.

    scripts/phone.py tree | state | log [--since N]
    scripts/phone.py find --class UILabel
    scripts/phone.py tap --id X | --label X | --text X | --class C [--index N] | --at X,Y
    scripts/phone.py longpress --id X [--duration 1]
    scripts/phone.py swipe --from X,Y --to X,Y [--duration 0.2] [--drag 1]
    scripts/phone.py scroll [--id X] --by 0,400
    scripts/phone.py type "text"
    scripts/phone.py player.open | player.close | player.more | play | pause | next | seek 42
    scripts/phone.py menu.pick "Sleep timer"
    scripts/phone.py tab 0 | tab Search
    scripts/phone.py settings.open | settings.page "Appearance"
    scripts/phone.py wait --id X [--gone 1] | --menu 1 | --log "system menu: the player's menu is up" [--timeout 3]
    scripts/phone.py screenshot out.png
    scripts/phone.py layers --id sheet-view [--depth 6] [--up 1]
    scripts/phone.py get | set --id sheet-view --path layer.sublayers.0.enabled [--value false]

Views are addressed as the tree prints them: `id=` is the accessibility identifier, `a11y=` the accessibility
label, the quoted text a label's, and a class with an index counts that class's views in the tree's order.
Points are screen points, the frames `find` prints. Touches are made as a finger's (`harness/tabbar/touch.m`'s
way: a UITouch and the IOHIDEvent gesture recognizers read, through `-[UIApplication sendEvent:]`), so
controls get their control events, recognizers recognize, and a button whose menu is its primary action opens
it on the touch down. `menu.pick` taps a row of the system's menu, not of Spotify's own sheet (tap that by
`--text`). `log` reads the app's last 2000 `SGLog` lines from memory, so no device log capture is needed;
a log wait looks from the start of the last command that did something. `get` and `set` read and write a
property by key path from the view named (or the key window), a number indexing an array, so a guess about what
draws something is tried live; `layers` prints the layer tree with what changes how it draws (opacity, masks,
filters, a backdrop's own keys). Everything runs on the main thread
through `dispatch_async` and a semaphore with a timeout, waited on from the server's thread only. Checked in
the simulator by harness/driver/.

## Mod Settings

Mod Settings, opened by holding Home on the tab bar or from the first row of the side drawer and the
row above Account in Spotify's Settings (both called Vitrine settings; the drawer's is a pill in line with the profile card,
with a softer, still ring of Redesigned UI's rainbow, and a New version badge while GitHub has a newer release), looks like the system Settings app in its dark appearance under either look:
cards of #1C1C1E on black, 17pt rows that follow Dynamic Type up to xxxLarge and the app font, each part of
Spotify behind a symbol on a tile of its own color, gray chevrons and footnote headers. It has no account
page. It sorts every
setting by the part of Spotify it changes, so a part's glass, its hide switches and its flags sit on
one page, the mod's own rows first and Spotify's flags below them or on a sub page named after what
they change.

The main page (`modSettingsPage` in App/ModSettings.x) groups its rows under headings:

| Heading | Rows |
|---|---|
| Look | Redesigned UI, Appearance, Tab bar, Settings language |
| Screens | Home, Library, Albums, Artists, Player, Lyrics, DJ and Podcasts, with Search in the redesign and Playlists in the native look |
| Sound & vibrations | Karaoke, Stage, Audio effects, AutoMix, Vibrations |
| Outside Spotify | Lock screen, Live Activity (iOS 17 and later), AirPods gestures, Safari links (only while its extension is in the app) |
| No heading | Premium, ads & privacy |
| Advanced | API keys, Labs, All flags |
| More | Listening stats, About |

A modal is only for what needs an answer. A pick of one of a few is a menu at the row or control (`SGRowMenu`,
Shared/SGRowMenu.h, for a whole row). Words that only inform are a popover (`SGShowInfo`; `SGExplainRow` for a row whose tap
only explains). What a tap came to is a note that goes by itself (`SGShowToast`). The translator's API key is a sheet with a
page of its own. The launch notices stay alerts.

Above them, with no heading, come warnings when there are any: a signature under which the lock screen cannot open
Spotify (`SGSigningWarningRow`), another Spotify mod injected too (EeveeSpotify), an unsupported Spotify version, an install without the IPA
build's app changes, or files left behind by Chroma, another mod (`SGEnvironmentWarningRows`).

A search field in glass (`App/ModSearchPage.m`) floats over the foot of the page in both looks, above the player and tab
bars and the restart bar, and rises with the keyboard. It lies in the navigation controller's view and not in the list, because
a table scrolls a focused field in it above the keyboard and takes its rows along. In the redesign it is as wide as the
now playing bar, and moves down with it, on its spring, as Minimize on scroll takes the bar into the minimized tab bar's
row (`SGPlayerBarMoved` in `Settings/SGPageStyle.h`, which the restart bar follows too). The list's bottom inset stays as
it is with the bar expanded, or the end of the list would move under the scroll that minimized it. Under each result it shows the page and
section of the setting. Close puts the page back where it was.

On an iPad and an open iPhone Duo (regular width and height, which no phone has) every settings page is one column in the
middle of the safe area, 672 pt wide at most (`SGFitPageColumn` in `Settings/SGPageStyle.m`; the page's added safe area
holds the sides). There the search field and the restart bar stand in the middle of the column, or between the Duo's fold
and the column's right edge, flat or bent, so neither lies across the fold (`SGPageBarSpan`). On a
closed Duo, whose controls are down one side, they are as wide as the cards. `harness/settings-column`
checks both at each size. A row that lays itself out uses the left and the right margin: the Duo's safe area has only a right side.

A row whose page is mostly one setting shows it beside the chevron: the player's background and the lyrics' look (the
redesign only), the lock screen's artwork (iOS 26 and later), On or Off for a feature, the language and the version.
The row's `value` block gives the text (the Player row in App/ModSettings.x is an example). The page runs it every
second, so keep it to reading what is stored.

Six pages have a live preview over their rows: the redesign's Player and Lyrics, Live Activity, Vibrations, Karaoke and
Stage. Such a page calls `[self leadWithPreview:preview below:@[control, note]]` (`Settings/SGModPage.h`) in
`viewDidLoad`. The preview is pinned under the navigation bar, and the rows fade out as they pass under it. The views given
as `below` sit between the preview and the first row and scroll away with the rows; pass nil for none. The preview is not
pinned, and scrolls away too, when it is taller than 56% of the room between the bars or while VoiceOver or Switch Control
is on. When the page scrolls to a row by itself (a search result, or the switch a gray row waits on), the row stops clear of
the preview. A pinned preview keeps running for as long as the page is open, so keep what it does each second cheap.

A row that changes one part of the preview can point at it: `[page ringInPreview:^UIView *{ return part; }]` draws a ring
around that view for a moment, once the change is drawn (Live Activity's rows do).

A slider row with a value that changes nothing, such as 100% or 0 dB, sets `row.neutral`. A dot under the track marks the
value, and the thumb catches there with a tick.

A glass bar at the bottom of the settings pages (`Settings/SGRestartBar.m`) counts the settings that differ from what
Spotify was launched with. Its Restart button asks, then closes Spotify. The bar is hidden while the main page is being
searched, and pages presented in a sheet have none. To make a setting count:

- A switch or choice row: give its page as intro, or its section as note, `SGRestartNote`, which counts every row in it. It is
  a mark and is not shown: do not write in a note that a setting needs a restart, since the bar says it. If the page or section
  has a note of its own, wrap each row that waits in `SGNeedsRestart(row)`.
- A row under `SGRestartNote` that applies at once: wrap it in `SGAppliesAtOnce(row)`, and it is not counted.
- A menu row, or a page that stores its setting itself (Font, Settings language, the accent color): call `SGRestartWillChange`
  (`Core/SGPrefs.h`) just before the write. It keeps the value from launch, so a setting put back stops counting.
- A switch or choice row that applies at once but for a part read at launch (the lock screen's artwork, whose lyrics need the
  lyrics caught from launch): set `row.willChange` to a block that calls `SGRestartWillChange` with that part as the value.
- A Spotify flag set through `SGSetFlagOverride`: nothing to do.

After an update the rows named in `App/Pages.m`'s `SGSettingsNewPages` (edited at each
release, for the version in `SGSettingsNewVersion`: the release the list ships in, which is the version after the one in
version.txt at the time of editing) wear a "New" capsule right after the title until the page is opened, kept in `spotifyglass.settingsNewSeen`;
a fresh install, search results, and a row whose title and value leave no room for the capsule show none. It is checked in the simulator
against harness/mod-settings/. The Appearance page has, in the native look, AMOLED (the redesign is always black), then the Accent color
preset, a pull-down of Spotify, Apple Music, Apple Music (Classic) and Custom read off the color stored (a color set before the presets
existed reads as Custom, Apple Music's blue as Apple Music, its classic red as Apple Music (Classic)), and Accent color, the hex and a swatch of the color in
effect, which opens the system picker in a sheet that stores only from its checkmark, as Custom. The custom color is
kept aside while a preset is in place, so Custom brings it back. The redesign has one row in place of those two
(`Redesigned/Kit/SGRAccentSwatches.m`): circles for Spotify, Apple Music, Apple Music (Classic), Vitrine
(#37F200, the default), Orange, Purple and a rainbow circle that opens the picker, on the custom color kept aside when there is one.
The chosen circle wears a white ring, and its name, or a custom color's hex, reads across from the title. Under it Save button
(`spotifyglass.redesign.plainCheck`, read at launch) picks what adds a song, an album or a playlist: Circle (Spotify's), No circle (a plus, then a
checkmark) or Star (outlined, then filled), the saved one in the accent. The key was the Plain checkmark switch: a stored on is No circle.
`Redesigned/Kit/SGRPlainCheck.x` draws it in rows, cards, the player and the mini player, `SGRActionRow.m` on the album and playlist pages and
`PlayerLandscape.x` in the landscape player. Follow on an artist and Create keep their plus, and the player styles their heart. On a phone the redesign's page also has a Landscape app row, under Cover. From iOS 26 the redesign's page then has a Liquid Glass section (`SGRGlassSection`):
Glass, Regular or Clear (`spotifyglass.redesign.glassStyle`, 0 Regular, 1 Clear), Tint glass (`spotifyglass.redesign.glassTint`, a 20% tint of the
accent color) and Glass reacts to touch (`spotifyglass.redesign.glassTouch`, sets `UIGlassEffect.interactive`, which reacts only where the glass view itself takes touches: the SponsorBlock toast, the capsule that confirms an album added to the queue (`SGAlbumQueueNotice`) and the three tiles at the top of Spotify's settings (`SettingsTiles.x`); every other pane has `userInteractionEnabled` off); all default off or Regular.
`Redesigned/Kit/SGRGlassLook.x` reads them once at launch, so a change shows after a restart, and passes them to
`SGGlassSetLook` (`Core/SGGlass.h`), which `SGGlassEffect()` applies. Glass made outside `SGGlassEffect()` ignores them (the Search category cards, one pane of the welcome tour), and so does the tab bar, whose glass UIKit draws and whose color is set on the Tab bar page. Then comes the Font, under either look and on any
iOS, below 26 too, a card of its own (`SGAppFontSection`): the chosen font's name at the end of the title line, under it a drawing of Spotify in that font (`App/SGFontPreview.m`: a heading, two song rows and the now playing bar as the stored look draws them, with the current or last song, the one heard before it from Listening stats, and their covers; the earlier cover is asked of `open.spotify.com/oembed`), which a tap redraws at once, and under that a strip of "Aa" tiles like the app icon's, each in its own font: Default (Spotify's, and in the redesign San Francisco, the font of its own text), then San Francisco (in the redesign Spotify Mix instead, `SGAppFontSpotifyMix`: Spotify's text stays as it is and the system font, which the redesign's text is made of, becomes Spotify Mix), SF
Rounded, New York and SF Mono; then the families iOS carries of a fixed few (Avenir Next to American
Typewriter), each weight taken as the family's nearest face; then the files of one family of your own (.ttf, .otf, .ttc or .otc, picked
together) added from Files with the last tile, refused when their faces name more than one family, copied to Application Support/Vitrine/Font,
each weight taken as the nearest face in those files, the default coming back when the files are gone. In the redesign the text of a row, 16 in Spotify's font, comes at Apple's 17 under any choice, and a one-line label that Spotify squeezes to the height of the badge beside it draws past its box (`Kit/SGRLabelRoom.x`). The faces are made
from the files and never by name, since a file can carry a name of Spotify's (its old Circular), a name iOS has, or none.
A file with a name of Spotify's is not registered with iOS: Spotify registers its own later and ends the app when the name is taken.
`harness/fonts/check.sh` runs the hooks on such files. `harness/fonts/styles.sh` lays out every player style with each kind of font: a font of the listener's own has none of the system's designs, so `fontDescriptorWithDesign:` answers nil for it. A long press on the family's tile offers Delete (`SGModRow.canDelete`). The note under the card says what a file must be. An import from before families (one file under
spotifyglass.font.file) moves to spotifyglass.font.files and the family name on first use. Then come the App icon, a strip of the icons the IPA carries that scrolls sideways, each over its name (`SGModRow.iconPictures`), which applies at once, and AI badges. Everything else above the last section applies after a restart.

The last section, Motion, is for those who want back what speed changes made calmer. Its switches are off until switched on and apply at once (`SGMotionRow`, Settings/SGMotion.h): Keep long titles scrolling (`spotifyglass.motion.titles`: without end and
while the song is paused, each line in its own time, in place of two turns and a rest), Keep the rainbow turning (`spotifyglass.motion.rainbow`: round Redesigned UI's switch, in place of one turn) and Keep moving in Low Power Mode (`spotifyglass.motion.lowPower`:
long titles, the rainbow and the ring of a waiting download). The redesign has two more of the kind on their own pages: Smoother color motion under Background on Player, shown while the background is Colors (`spotifyglass.redesign.player.smoothColors`: 30 frames a second in
place of 20) and Keep the Friday ring turning on Home (`spotifyglass.redesign.home.fridayRing`). Reduce Motion stops them all, and what lies under the open player stands still whatever they say. A speed change that can be seen gets such a switch.

Redesigned UI, the main page's
first row, is the one switch between the two looks (see Layers): it glows while on and is a plain grey rim while off (Settings/SGGlowSwitch), its ⓘ says what
it changes, and flipping it counts in the restart bar. The pages show only what the stored look has: a page opened
after flipping the switch already shows what the restart will bring, and the main page swaps one look's
Home, Library, Albums and Artists, and Playlists or Search, for the other's as it is flipped. Tab bar: the tab editor of the stored look, each with
its own list of tabs. Lyrics, on the main page of its own: in the redesign a live preview of the lyrics first, with the presets of their look
under it and their sliders in a sheet (Text size, Line spacing, Blur, Glow, Wave), applying at once; then Karaoke, then the ordered list of lyrics sources,
lyrics for every track, naming the source in the redesign, the lock screen, and glass lyrics in the native look; in
the redesign also which of the lyrics, their pronunciation and their translation is set largest, Romanized lyrics,
Furigana and Highlight rhymes (all applied at once), and the translation's language. Karaoke, under either look, on the main page and as the first row of Lyrics, the row reading out On,
Off or how far the voice model's download has come, kept up to date while the page shows: Karaoke's switch, which turns
the mic on and off at once, a card at its top (SGSingCard.m: the song, what Karaoke is doing, a tap saying more, the vocals
and the rest traced live from the engine's loudness, Karaoke running on the playing song while they show even at As sung, still under Reduce Motion, play and pause, and a tall Vocals slider
from gone through as sung to the vocals alone, with Sing along, Original and Vocals only under it), Stage
(a page of its own, reading out On or Off, on the main page too under Karaoke's row: the stage from above at its top, in the
venue chosen, each part drawn and named in its own light and dragged to where it is heard, its own picture faint at its home while it is held,
double-tapped back, moved by VoiceOver in steps, the listener (You) turning with AirPods; no name may cover a drawing or another name; under it one line, Put every part back once a part was moved; then its
switch, a Status row only where something is wrong, Venue as pictures, Echo, Stereo width, Head tracking and
Recenter where the iPhone reads headphone motion, the same Voice model card, and a link to Karaoke), a Voice model section with Saved Karaoke under it (what is kept of the songs sung before, its size, deleted by a tap; the models are in Shared/Sing/SGSingModelPicker.m on Shared/ModelDownload's card: Best quality,
Light, Instruments and Combined on a segmented control over one card for the chosen one, with what it is for, how clean it takes the
voice out in three steps (no speed, which is not measured on an iPhone), its size, a button that reads Download, Pause,
Use cellular, Resume, Update or Downloaded, its removal, and Remove the other models, with their size, while one not
chosen, or the old model with the full one, is on the iPhone), With the lyrics (Your part: All vocals, First singer or Second singer;
Keep backing vocals; Rest in long breaks), with Instruments or Combined chosen a slider each for the drums, the bass and Other, Toggle from lyrics (the redesign's mic, on until switched off, issue #12),
Ignore heat warnings, and under Advanced Runs on (Automatic: the Neural Engine
beside the CPU; CPU only) and Prepare after updates, all applying straight away. Lock screen, on the main
page under either look, opens the lock screen widget's page, titled Lock screen: Widget (the line in place of the artist, Artist in the title, which makes the title "Song · Artist" while a line is in the artist's row,
its translation in the line's place,
Spotify's like and dislike buttons' flag, locked off while the star is on, and Video available, Spotify's label for a song or episode with a video, whose two flags are forced off once it is switched off (Player/LockScreenVideoLabel.m)) then Artwork (Off, Moving artwork, Lyrics,
Every song or Moving artwork with lyrics, the lyrics' style (Still, Animated, Poster, Record or Chat), Translation under the line, Switch with the star, the sources and Low Data Mode; below iOS 26
one row saying why not, or with a jailbreak Canvas for the large cover and Lyrics on the large cover, grayed out
while the first is off). Spotify's podcast, audiobook and artwork flags stay in All flags. Player: Double tap the player, Double tap and hold (on the Tab bar page too) and Blocked artists & songs (with the count on the row), which work with either look;
in the native look also Mini player (its device and like buttons and its flags), Queue & devices, and
Spotify's own player screen (artwork background, glass header buttons, Canvas and the sheet,
header, slider and sticky header flags, and a switch for each card under the player, the lyrics preview and
each player button, on while it shows); in the redesign the page instead leads with a card of the player (Redesigned/Player/
PlayerSettings.m): the background chosen edge to edge, and over its foot the cover, title, artist and progress;
for Animated while the player has no clip, the card looks the playing track's up itself while it is on screen
(SGMotionClipFor, the player's sources, size and Low Data Mode, into the store the player reads), Fluid until it
is in, then the clip over it, poster first (harness/player/ `preview`);
under it the Background row (Redesigned/Player/BackgroundPictures.m): a drawn swatch for each of the seven, which scroll sideways so that a name is whole in every language, a note under them on what the one picked does, and, while a player style other than Standard is picked, a row saying where the background still shows; the Standard card of the Player style row is drawn over the background picked, and with Standard two rows for the cover, its shape (Rounded or Square) and its size (70 to 100 % of the room the player gives it) (spotifyglass.redesign.player.coverShape, .coverSize, at once). The backgrounds (Still, Colors, Fluid, Animated, Visualizer, Black, Photo, changing the card at once; Black is plain #000000 with no color read from the cover, no backdrop and no display link, in the player and in the landscape one, SGRArtworkField's solidBlack; Photo is a picture picked from the photo library through the system picker with the Choose photo row, scaled down to what aspect-fills the screen in pixels (at most twice the screen's longer side, so a panorama stays small), stored as Application Support/Vitrine/Player/Photo.jpg (a new pick replaces the file, and of two quick picks the newer wins) and drawn with nothing moving, aspect-fill over the screen's part of the field under a 50 % black veil over black, read from its file off the main thread when the player first opens, the `photo` property of SGRArtworkField in Redesigned/Kit/SGRField.h; the player and the card are plain black while no picture is stored or the file cannot be read; like Still, Colors and Black, choosing Photo changes the player at the next launch of Spotify)
with Artwork sources and Download in Low Data Mode while Animated is chosen,
while Fluid, Animated or Visualizer is chosen (the last two show Fluid, with the same values) its five sliders, without Speed for Visualizer, which holds Fluid still, and a red Reset (Redesigned/Kit/SGRFluid.h, spotifyglass.redesign.fluid.*):
Speed (25-300 %, how fast the four blurred copies turn, picked up from the angle each is at), Warp (0-100 %, how
far from the middle they turn and how much the upper three show; at none one copy turns alone), Blur (2-24, the
radius at 1.25 px a step on the 128 px cover), Saturation (0-250 %) and Brightness (40-150 %, a gain on linear
light that the luminance ceiling for the player's text, 0.07 or 0.04 with Increase Contrast, still caps); the
card and the player follow each step at once through SGRFluidSettingsDidChangeNotification, the last three by
blurring the cover again off the main thread, and Animated and Visualizer's Fluid with them,
Lyrics line (on by default, next launch, PlayerLyricLine.x and SGRLyricLine.m: the line being sung between the artist and
the progress bar, upright and sideways, from the lyrics page's lines and clock. A song with timed lyrics gets the room for
its whole length, so nothing moves as lines come and go, and where the rows have the Music app's places the room stays, empty, for a song without; Spotify's own preview under the cover is gone and the cover has
its size back. The lyrics page's three dots stand there through a break of 7 s or more before a line, nothing after the
last one. A mask over a line drawn once is moved by Core Animation on a clock laid against the song's, so nothing of
the mod's runs between two lines; LyricLineTiming.m has when and how far, checked by harness/lyric-line/. One line fades out before
the next fades in. The line obeys Spotify's own switch for lyrics in the player, one for all songs, kept by Spotify in its defaults under
`lyricsButtonNPVEnabled` and followed there by KVO: off, a song is as one without lyrics, and the lyrics button still opens the page.
Spotify draws the switch as a chip over the title ("Hide lyrics") and as a row of the ⋯ sheet ("Lyrics • On", item 29, or 28 while off). The
redesign forces the chip's flag off and the row's and the stored state's on, and the ⋯ menu has the row as Lyrics Line, over Lyrics Source, a
pick passed on to Spotify's row; with the Lyrics line setting off the row stays under More; harness/player's `switch`, harness/system-menu's `lyrics`),
Streaming quality (off by default, PlayerQuality.x: Low, Normal, High, Very High or Lossless between the two times, from `-[SPTPlaybackQuality bitrateLevelToString:]` of the player state; nothing for other values, on the AI DJ's player, or while Lossless files is on. A tap opens a menu, PlayerQualityMenu.x: Spotify's levels for the connection in use, Wi-Fi or cellular, the stored one
ticked, and Quality Settings, which opens Spotify's page (`spotify:settings:quality`). A pick is stored as that page stores it, through SGSpotifyPreferences on its queue
(`audioPlayBitrateNonMetered` on Wi-Fi, `audioPlayBitrate` on cellular: 0 automatic, 1 low, 2 normal, 3 high, 4 very high; 5 is taken for lossless), and counts for each song loaded from then on. From the pick until one is, the chip
names the level to come ("Next: High"), or keeps the one playing where that, or the button to the next chorus beside it, does not fit; then it shows what Spotify reports. A level above the one playing starts at once:
no call that loads the song playing again was found that the app can reach in Spotify's core, so the song goes in front of the listener's queue, the player skips to that entry and seeks to where it was
(PlayerReplay.m over Shared/Player/SGReplay.m; harness/replay). Album or playlist, shuffled order, repeat and queue stay as they are (9.1.90 and 9.2.10, seen with a silent local file). The seek waits for the state that has the entry playing: sent right behind the skip it came first on 9.1.90, and the song began at 0. Spotify answers a queue write before its queue is the new one; a skip at that
point used up the listener's own first queued song, so the skip waits for the queue report that has the entry in front. A refused step takes the entry out and leaves the level for the next song. It is not done with under 15 s left, for episodes, videos, downloaded and local files, with the DJs, in a Jam,
on another device, offline, with a sleep timer for a song's end, or where the state's restrictions forbid the skip, the queue or the seek; in a pause it waits until the song goes on. It is another play to Spotify, which can list the song twice in its recent plays;
Listening stats keep one. Previous goes to the song's first entry before the song before it. A lower level waits for the next song. A song that is downloaded, or cached at
a bitrate no lower than the one picked, keeps its file (9.2.10: 0x109f891e0, 0x1099b50e8; the level is asked for through a getter as the file is chosen, 0x109f2cd1c, not kept with the queue). While `playback-settings.use_playback_settings_audio_quality` is on, the core takes the Wi-Fi level
from the account's Playback Settings and ignores the preference; Spoof Premium keeps it and the page's own flag off, as for crossfade and gapless (AdBlock/Premium.m). Without Spoof Premium such an account's picks on Wi-Fi are not heard.
Very High is there when the account's `audio-quality` is 1 or more, which is what the page locks it by (2 adds Lossless there); Spoof Premium leaves that attribute alone. Lossless is
left to the page, which asks about it first. With Data Saver on, Spotify lowers the cellular level itself and the page greys it out, so the menu has only the page then, and also
while Spotify plays on another device. The chip is touched 44 points high, but the bar above keeps its own touches, and the play button below all but the 10 points under the chip; the log says who got each touch on the chip or within 16 points of it, and when the menu opens; harness/player-quality/),
Show choruses (on by default, PlayerChorus.h lists its files: each chorus still ahead as a soft lighter stretch in the progress bar, and "Chorus" with two chevrons between the times, which goes to the next one and is gone once the last has begun; portrait, landscape, the AI DJ's player and the player styles; only for a song whose loaded lyrics name their parts, as Apple Music's TTML does (SGLyricsChoruses in Shared/Lyrics/LyricsChorus.m, kept with the lines as `c`), so nothing is asked for or guessed, and lyrics saved before this have none until they are fetched again; a light tap as the scrubber passes a chorus's start; the native look has none of it),
and Mini player: Minimize on scroll (the tab bar's), Device button when minimized (the now playing bar keeps
Spotify's device button in that minimized row, off by default), Compact mini player, Next button and Artwork shape, and
Device button and Like button for the full bar (the Like button is hidden by BarConnect.x; Spotify's own flag
ios-feature-nowplayingbar.add_button, which the native look's row forces off, takes it away in both looks until the redesign's own row turns the button on),
checked in the simulator against harness/player/ (`settings`). Vibrations, a page of its own under either
look opened from the main page (the row reads out which of the two are on), leads with a preview (Shared/Haptics/SGVibrationsPreview.m): rings of dots that a tap sends a crest across, out
from the middle in the accent color, higher and further the stronger the Strength, while the first of Controls and
Music Haptics that is on plays its own tap through its own path (Controls' add tap, or one kick of Music Haptics'
with its rumble unless it follows Beat), the line under it naming which, or saying why there is none. While the page
shows, each tap Music Haptics plays sends a low crest too. Nothing runs between crests, and with Reduce Motion the
rings light up together and fade instead of moving. Under it a card for
Controls (on until switched off) and one for Music Haptics, which holds two switches, both off until switched on,
each with an ⓘ: Music Haptics, the mod's own from the sound while Spotify is in front, and In the background
(left out below iOS 18), the song named to iOS's own Music Haptics. The one choice of before moves to them once
(Generated to Music Haptics, Native iOS to In the background, None to neither). Controls
has its Strength under it, grayed out while the switch is off (10 to 100%, a tap at the new strength with each step), and
Switching tabs, on until switched off, grayed out the same way (`spotifyglass.haptics.controls.tabs`);
Music Haptics its Strength (20 to 200%, 100% being how it first shipped, a kick at the new strength with each step) and
Follows, grayed out the same way, Everything (a tap on each kick and snare and a rumble under the bass), Beat (the
taps without the rumble) or Bass (the kicks' taps and the rumble); In the background a Status row (Paused, Waiting,
Checking, "Sent, iOS not playing yet", Playing or Unavailable) while it is on, or, while Music Haptics is off in Settings > Accessibility, a
row saying so whose tap opens its ⓘ, all applying straight away. Live Activity, on iOS 17 and up under either look: its switch and which view it
shows, Lyrics, Queue or Control menu, and for Lyrics its Without lyrics (Note or Track), Alignment (Center, or Left),
Translations (off until switched on) and Text size (Small, Medium or Large); then for every view a Card section of
Artwork and Progress bar (both on until switched off) and Colors (Spotify, Artwork or Plain), with a note that the
card shows on a paired Apple Watch and in CarPlay too, all applying straight away, the row reading out the view or
Off. At its top a preview, a slice of the lock screen with a mock of the card with a made-up song, follows the
options as they change and steps every 3 s through the picked view, the lines being sung or the menu's tabs, with
a crossfade; under Reduce Motion it rests and a tap moves it on, and it stops while the page is off screen. Audio effects, in either look (Shared/AudioEffects/AudioEffectsPage.m):
the effects' switch with what the engine is doing under it, Presets (built-in ones and your own, saved, loaded
and deleted there) and Headphones (AutoEq's corrections, searched and applied to the Graphic EQ, with Use for <the
output playing now> keeping the pick for that output and the remembered outputs listed, a swipe removing one), either of which
turns the effects on, then a card per effect, each opening out into its sliders, choices, curve or file library
while its switch is on (Reverb has its Room and its Amount, the amount the player's ⋯ menu also sets; Ambient sound its Sound and its Level), everything
applying as it changes; Output control's Balance slider (L 100 to R 100, catching on Center) is for the output playing now, named under it; the row reads out Off, On or how many effects are on. The native look's own pages: Home, with
the gradient (the wash behind the top of Home, its color, at three strengths and four heights), a switch for each part of
Home, on while it shows, and the Home flags; Playlists, the same for the playlist header, buttons and pills; Albums and Artists, the same for
their parts; and Library, its flags. The DJ button and its badge are on the DJ page. Podcasts, under either look, has SponsorBlock and its SponsorBlock settings page, and Trim
silence and the time it saved, and Rewind after a pause. Then Premium, ads & privacy
(EeveeSpotify's Hide ads and its Hide upsells, here Hide Premium offers, in the native look hiding the video carousel in Search, and
an Ad and offer flags page under them, every switch there but Reduce interventions forcing a flag Spotify ships on to off;
Spoof Premium; Block telemetry; Clean shared links; Keep Jam auto-invite off; then Blocked so far, a page of what the ad
blocking and the telemetry blocking have stopped) and Labs (features Spotify built and did not ship,
AI Chat (Martini) first). Last, All flags, Spotify's remote-config flags with a search field and an
Auto / Off / On control per flag (a text field for the number and text ones), and About: Updates
(the row reads out where the build stands and opens the changelog of everything newer than it, read
from the releases Release Please cuts, with Check now, the release to get, all the releases and Tell
me when one is out, the sheet a newer release brings up a few seconds after Spotify opens), the
build and Spotify's version (the build's with its commit, plus a time when it had uncommitted changes, from
`scripts/build-stamp.sh`; empty without a git checkout), the site and the repo, What's New and the welcome tour again, Delete saved keys and Reset all
settings. A flag switch on a page forces that one flag and off leaves Spotify's own value, so the All
flags page is where a flag goes back to Auto. Spotify ships its newer design behind several flags at
once, and the redesign is built on it (the glass navigation bar, the new player slider, the sheet style
player, the queue and Connect sheets, the redesigned player header, the sleep timer's options sheet):
while Redesigned UI is on each is forced, over an override too, and their rows elsewhere show what is
forced and take no touch. `Redesigned/Kit/SGRGlassDesign.x` holds the list; what else forces a flag
registers in `Core/SGFlagForce.h`. A change shows after Spotify restarts. Spotify reads most flags
only when their feature first needs them, so 15 s after launch the log says how many stored overrides
it has asked for and which not yet (`flags: N overrides stored, …`), and an override asked for later
gets its own line as it is asked (`flags: Spotify asked for <flag> only now, …`).

The tab editor on the Tab bar page is the exception and applies as soon as the bar lays out again. It lists the tabs in the order
the bar shows them: drag to reorder, tap to hide or show, and Add a tab puts a page of Spotify's or
any `spotify:` link on the bar. It is a sheet: a name, a link picked from Spotify's pages or pasted (one
Spotify's router cannot open is refused there), and an icon picked from Encore's glyphs or the SF Symbols,
searchable. Split tabs sets chosen tabs apart at the right end of the bar: after a gap in the native look,
on a glass bar of their own in the redesign, like Search in the Music app. Spotify's own tabs are kept by the
name under their icon, so they can be hidden but never removed, and switching Spotify's language
starts the order over. A tab of the mod's own opens its link through Spotify's link dispatcher. In the native
look it never lights up as the tab you are on; on the redesign's glass bar it does while the page it opened is
up, and a second tap goes back to that page. In the redesign (Redesigned/Navbar/NavbarSettings.m) the page leads
with a preview of the glass bar, drawn by the same system UITabBar as the bar itself from the list as it
stands, the split tabs on a bar of their own, and changing with every change on the page; then Custom tab
bar (off, the bar is Spotify's own tabs in Spotify's order, the list kept); two picture cards for the labels,
Icons and names or Icons only (the glass bar's names hidden, applying straight away); the tabs, each with a
check circle that shows or hides it, its glyph (TabBar.x draws Spotify's own off their items on the bar) and
the drag handle, a tap on a tab opening the Add a Tab sheet as Edit Tab, with Save and Remove
Tab; Add a tab and Use Spotify's tabs; and Split tabs. On the glass bar a tap on one of Spotify's own tabs opens the same sheet with
only a name and an icon and a Reset row: the new name shows under the tab on the bar, in the list, on the Split tabs page and in the preview (VoiceOver included), and the new icon
replaces Spotify's glyph in both states (an SF Symbol shows its `.fill` variant when selected) and wins over Apple-style icons for that tab;
the name and the icon apply without a restart. They are stored on the tab's entry in the list under `customTitle`, `icon` and `iconSet`, next to `id`, which
says which of Spotify's tabs it is in any language (`tab:home`, StockTabs.h); a list from when that was the tab's label is moved over at the first layout of the bar; an empty name brings back Spotify's name, the Use Spotify's icon row (shown once the tab has another icon) brings back its icon, Reset brings back both, and Use Spotify's tabs clears them.
The capsule bar below iOS 26 keeps Spotify's names and glyphs, and there a tap on one of Spotify's tabs still shows or hides it.
Apple-style icons is a switch on the Tab bar page (`spotifyglass.redesign.tabbar.appleIcons`, default off). On, Spotify's own tabs show
Apple's SF Symbols in place of Spotify's tab icons: Home shows house, Search magnifyingglass, Your Library square.stack, Create plus and
Premium crown. The selected tab shows the symbol's `.fill` variant; magnifyingglass and plus have none, so Search and Create look the same
selected. Any other tab of Spotify's keeps Spotify's icon, and a tab you added keeps the icon you picked. It applies as soon as it is switched, with no restart. The
row is there only when the bar is the redesign's glass bar, which needs iOS 26; below that the row is hidden and the setting is ignored.
Glass color, under it, is a row of the accent's circles for the bar alone: None (the default, the system's own glass, darkened as the now playing bar's is), the
accent color whatever it is, Blue, Red, Orange, Purple and a custom one (`spotifyglass.redesign.tabbar.color`, -1, -2 or 0xRRGGBB). `TabBarColor.m`
puts the color in the glass of UIKit's platter as its tint, so it moves and minimizes with it, and draws every tab in black or white, whichever
has the higher contrast with the color and the darker bubble on it (3.7:1 or more, TabBarInk.h), by giving the bar the light or the dark appearance; the open tab keeps UIKit's bubble and its filled glyph. It applies at once, and is not
there with an app look on or below iOS 26. Checked against harness/tabbar (`color`, `ink-check.c`).
On an iPhone Duo, Spotify 9.2.10 uses a `UITabBarController` with UIKit's own bar, which stands at the side of the screen, or at its
foot with the phone open and upright. There `Navbar/TabBarSystem.x` puts the same choices into the controller's tabs, and TabBar.x draws
nothing. The tab apart is UIKit's prominent tab, so there is room for one, Create unless Split tabs has another. The page leaves out
Minimize and Fade under the bar, and app looks do not draw this bar. With Apple's tab bar on, another iPhone has the same bar at its foot
(harness/tabbar's `caller-text-check.c` tests how the one question is told from the others). Three things UIKit does there (iOS 27.1): it shows a tab marked
hidden all the same, so a hidden one is left out of the list; it takes up a new order at the side only at the change after, so one tab
goes out first; and it draws the names white or black from the style of the view that holds the buttons, whatever their color is.
`appleTable` in TabBar.x holds the list, keyed by the name of the Encore glyph Spotify gave the tab (not by the tab's title, so it works in every language); to cover another tab, add its glyph's name there. Glyph names are the class methods of Spotify's `SPTEncoreIcon` (`home`, `search`, `collection`, `plus`, `spotifyLogo`), which the Add a tab sheet lists as its Encore icons. Checked
in the simulator against harness/addtab/ (`navbar`, `icons`, `off`, `hide`, `edit`, `remove`, `links`).


### Settings language

Settings language, under Look on the main page of Mod Settings, picks the language the settings pages are shown in.
The choice is stored under `spotifyglass.language` (`SGKeyLanguage`) as a language code (`en` for English). With nothing
stored the page shows Automatic (picking Automatic removes the key), which follows the language Spotify itself is shown in: the first of `NSBundle.mainBundle.preferredLocalizations`,
and English when there is no translation for that language. A regional form uses its language's translation
(`fr-CA` uses `fr`), except Chinese, where only `zh-Hans` matches and every other form gets English, as there is no table in the
traditional script. The language is read once, at the first text
drawn, so a change needs a restart of Spotify and counts in the restart bar.

The text in the code is English. There are twelve translations: `zh-Hans`, `nl`, `fr`, `de`, `it`, `ja`, `ko`,
`pl`, `pt-BR`, `es`, `ru` and `vi`. Each is a table compiled into the tweak, `Core/Languages/<code>.m` (with `_` for `-`
in the file name), because the tweak ships no resource bundle. A language model wrote them and no speaker has checked
them. The page says so.
The page lists them by their own names in alphabetical order, the Latin alphabet first; that is the order of
`kLanguages` in Core/SGLanguage.m, so a new one goes in its place there.
Under each is its name in the language in use, which iOS gives (`SGLanguageTranslatedName`), so the tables have no line for it.

`SGL(text)` (Core/SGLanguage.h) returns the text in the chosen language, or the English text when the table has
no line for it. The lookup is by the exact English text. These places call it:

- SGModPage (Settings/SGModPage.m), for everything a row built from Settings/SGModPage.h shows: its title,
  subtitle, ⓘ text, value, choices and menu, and the page's title and section footers.
- `SGNote` (the gray note above or below a page) and `SGSectionHeader`, both in Settings/SGPageStyle.m.
- `SGOfferRestart`, the alert behind the restart bar's button, and `Settings/SGRestartBar.m`, the restart bar.
- The sources page (Settings/SGSourcesPage.m), for a source's name and its description.
- Settings search (App/ModSearchPage.m), which finds a row by its English text and by the text shown.

So a page built from those rows is translated with no code of its own. Code that draws its own text must call
`SGL` itself. For text filled in at run time, call `SGL` on the format string before `stringWithFormat:`, and
never pass a translated text to `SGL` again: a translation can be spelled like another English line,
and would then be shown as that line's translation. So a row whose subtitle is filled in that way sets
`subtitleTranslated`, and a section header put together from translated parts is drawn with `SGSectionHeaderAsIs`.

Not translated, because their code does not call `SGL`: the names of Spotify's pages in the tab editor (a
name becomes the tab's stored title), icon names, the Karaoke state line ("Needs its voice model"), the mock lock
screen in the Live Activity preview, the dates on the Updates page, error text that iOS or a server wrote,
context menus, most of the tour, and most text outside Mod Settings, including the Karaoke level in the player
(the speed and pitch panel and the DJ's menu are translated).
This list is not complete: the test language described below shows
what a page leaves in English.

A table is one C array, `const char *const SGLanguage_<code>[] = { … 0, };`, with one pair to a line:
`"English", "translation",`. For new or changed English text, add or change the
line in every table. A machine translation will do until a speaker reads it. For a new language, add the file `Core/Languages/<code>.m` (no Makefile change is needed), then add an entry to `kLanguages` in Core/SGLanguage.m: the code, the language's own
name, its English name and the array the file defines (`{"de", "Deutsch", "German", SGLanguage_de}`). The Settings language page lists the entries of `kLanguages`. `scripts/check-languages.py` runs before every
build. It fails when the tables do not hold the same English lines, when a translation is empty, or when its
format specifiers differ from the English or come in another order (the arguments are read by position). It also fails when text written in a call that shows it through `SGL` (`SGL` itself, a row, a section, a
page's title or note) has no line in the tables. It does not see text that reaches such a call through a variable or a function, nor text that
never reaches `SGL`; the test language below shows both. It warns about a line whose English is no longer a string in the
sources.

To find text that is not translated, use a build with the phone driver (the environment variable `SG_DRIVER=1` for
scripts/sim-build.sh; scripts/pipeline.sh sets it for a build with FLEX) and store the test language: `scripts/phone.py pref --key spotifyglass.language
--text x-test`, then restart Spotify. Every text that reaches `SGL` is then shown in brackets (`[Lyrics]`), so text without
brackets never reached it. Each text with no line in the tables is written once per launch to `tmp/sg-language-missed.txt` in Spotify's data
container (the German table is the one read; they all hold the same lines). `x-test` works only in a driver
build. On the simulator that is under
`xcrun simctl get_app_container <device> com.spotify.client data`.

## Adding a feature

1. `make trees`, record the screen, read `trees/<screen>.txt` for the classes and frames.
2. Decide the layer (see Layers), then make `tweak/Sources/<Layer>/<Feature>/` with `<Feature>.h` declaring the switch key
   (`#define SGKey<Feature> @"spotifyglass.<feature>"`) and `UIViewController *SG<Feature>SettingsPage(void)`.
3. Add the hooks in `<Screen>.x`: `#import "Core/SGCore.h"` and the feature header, guard on the
   switch, use `SGGlassFor`/`SGGlassAt` + `SGShapeGlass` for glass and `SGStripBackgrounds` to clear
   Spotify's paint, and end with `%ctor { %init; SGRequireClasses(@[...]); }`, gated first on the layer's look
   (`SGNativeUI()` or `SGRedesignedUI()`) in Native/ and Redesigned/.
4. Add `<Feature>Settings.m` returning an `SGModPage` of `SGSection`s of `SGSwitchRow`/`SGHideRow`/
   `SGFlagRow`/`SGChoiceRow`/`SGSliderRow` (Settings/SGModPage.h; an option that is easier to see than to read
   is an `SGPictureRow` of drawn cards, or carries a small drawing in the row's `thumbnail`), and put it on the page of the part of
   Spotify it changes in `App/Pages.m` or `App/ModSettings.x`. Write its text in English and add each line to
   every table in `Core/Languages/`. Rows from SGModPage.h are translated when drawn; text the feature draws itself
   goes through `SGL()` (see Settings language). A setting read once at launch counts in the restart bar (see Mod Settings):
   give its page or section `SGRestartNote`, or its row `SGNeedsRestart`.
5. `make install`. Log lines are prefixed `[spotifyglass]`. A FLEX build serves the visible screen's
   tree on the phone's port 8085, which `make trees` reaches over USB through iproxy.

A class Spotify has renamed shows up in the log as `class X not found, its hooks are inactive`;
declare the classes a feature needs in `Headers/` only when a hook calls into them by type.
