# Pixie integration and version updates

Pixie is an optional companion library for Vitrine. It is built into the IPA when you run the
pipeline with `--pixie` (see Build). It drives Spotify's offline services, so a track, album,
artist or playlist that Pixie downloads is a normal Spotify download that plays offline in the app.
Pixie can also export a downloaded track as an audio file to share or save outside Spotify. It also
manages the devices allowed to keep downloads, and has diagnostics.

Every path below that starts with `src/`, `tools/`, `tests/` or `targets/` is under
`vendor/vitrine-pixie/NativeDownloads/`. Paths that start with `tweak/` or `scripts/` are from the
repository root. Mod Settings and the native and redesigned looks are described in
[the main guide](tweaks.md).

## Where people find it

- **Mod Settings.** The row Pixie Download Manager, under More beside About and Clover, opens Pixie's page (Pixie 1.5). Its sections are
  Download and Offline Backup (the Downloads row: Spotify's Offline access switch, with the backup's track
  count; the section is hidden when the build has no Offline Backup), Export (the export format and Downloaded tracks; hidden while Offline access is off), Lyrics (when
  the build has offline lyrics), Troubleshooting and About. Troubleshooting holds quotas and licenses, offline devices and
  diagnostics; offline devices are only there, not on the main page. Until Spotify reports Offline access, a
  few seconds into a launch, the page shows the state of the last launch (`src/Spotify/OfflineBackup.m`). Deleting songs in Downloaded tracks removes only their
  downloads and leaves Your Library as it is. Spotify keeps an album offline only while it is saved,
  so Pixie saves each album it downloads, and that album stays saved after a delete.
- **The player's ⋯ menu.** It has a Download item for the song that is playing, in the native look
  (`tweak/Sources/Native/Player/PlayerDownload.x`) and in the redesigned look
  (`tweak/Sources/Redesigned/Player/PlayerMenu.m`). In the native look the item is sometimes left out,
  when Vitrine's Speed and pitch controls already fill the menu's one free row. Both looks call `tweak/Sources/Shared/Pixie/PixieDownloads.m`. It finds
  Pixie's track download function, `SAPDownloadTrackReporting`, with `dlsym`, and shows one banner
  when the download starts and one with the result. A song that is already downloaded or
  downloading reads Downloaded or Downloading… and is dimmed (`SAPReadTrackOfflineState`).
- **Spotify's Download Center** (9.2.10, the arrow in Your Library's header). It lists only what Spotify is downloading or
  just downloaded. While it has nothing to list, Pixie's Downloaded tracks stands in the place of Spotify's message, with
  its Select and Refresh in the page's bar; not while Offline access is off. A gear in the bar opens Pixie Download Manager
  (`tweak/Sources/Shared/Pixie/DownloadCenter.x`, which gets the list from `SAPCreateOfflineLibrary`).
- **Banners.** The result of every Pixie action shows in a glass banner at the top of the screen,
  with a vibration (`src/UI/PixieFeedback.m`, `SAPShowBanner`). The vibration follows Vitrine's
  Vibrations > Controls switch. Questions and confirmations use alerts.
- **Look.** Pixie's settings pages and Downloaded tracks look like Mod Settings' own pages, in the native and the
  redesigned look. Vitrine's functions draw them (`tweak/Sources/Settings/SGPageStyle.h`, `SGPage.h`): the colors, fonts,
  cards, squares, switches, headings, notes and the question before something is erased. `src/UI/VitrineLook.{h,m}` finds
  them with `dlsym`, so a change to Mod Settings shows in Pixie too. If one of them is missing, or Pixie runs without
  Vitrine, the pages keep a plain system look. `harness/pixie-settings` shows every page without Spotify.
- **Languages.** Pixie's text goes through `SAPT()` (`src/UI/Localization.m`). It looks up Vitrine's
  translation function `SGL` with `dlsym`, so Pixie follows the app language chosen in Mod Settings.
  Pixie's translations are lines in Vitrine's language tables (`tweak/Sources/Core/Languages/`), and
  `scripts/check-languages.py` also scans Pixie's sources.

## Build

The build needs macOS with Xcode, because it compiles Pixie with Xcode's tools. You do not need a
Mac of your own: GitHub Actions runs it on one of GitHub's macOS machines.

**With GitHub Actions.** In your fork, open Actions, choose **Build IPA from your own Spotify IPA**
and press **Run workflow**. Paste the direct link to your decrypted IPA, tick **Build in Pixie**, and
run it. The IPA is in the run's artifacts. A Spotify version with no target profile still gets Pixie, built by
code shape (see "Builds without a target profile" below); the run's log then says so, and `::warning::` annotations name any patch whose shape was not found.

**On a Mac.** Set up the build as the README says, put the IPA in `ipa/`, then run from the
repository root:

```sh
make release PIXIE=1
```

This runs `scripts/pipeline.sh <ipa> --no-flex --pixie`. The output is unsigned; sign and install it
with `scripts/install.sh` or your usual signer.

Pixie patches Spotify's executable and calls into it at fixed addresses, so it needs a target
profile: the addresses and data layouts for one Spotify build, which is identified by its version,
its `CFBundleVersion` and the UUID of its executable. The `tools/`, `targets/` and `tests/` paths
below are relative to `vendor/vitrine-pixie/NativeDownloads/`. Before compiling, the pipeline runs
`tools/select_target.py`. That script takes a checked-in profile from `targets/` when one matches the
IPA. Otherwise it runs `tools/discover_target.py`, which finds the addresses in the input executable
by instruction patterns and by how functions and data layouts relate. One of those addresses is the
callback Spotify runs when an offline key request succeeds, where Pixie reads the key. Spotify's
compiler lays that callback out differently from build to build, so discovery follows the values
through its registers instead of matching fixed bytes: it accepts any scratch registers and load
order, and a callback that hands part of its work to one short helper function, but an instruction
it does not know fails discovery. The rest of the callback is matched by instruction patterns. A
discovered profile records the bytes of the callback's entry, of the part that was followed and of
the helper, and Pixie compares them at runtime before it reads a key. The checked-in 9.1.90
profile records only the followed part, so Pixie compares only that on 9.1.90. Discovery also picks unused bytes within
branch range for Pixie's added code, and records the build number. If any match is
missing or ambiguous, `select_target.py` exits with code 3 and the build goes on by code shape (see "Builds
without a target profile" below). Any other failure of the script stops the build too. The binary patch scripts
(`tools/patch_*.py`) check the expected instructions and UUID before they write, and the builder,
`tools/build_vitrine_9190.py`, checks the version and build number again. The headers generated from the profile are written to a
temporary directory; do not edit their offsets by hand.

`targets/patterns-9.2.{2,4,6}.json` are pattern catalogs for Spotify 9.2.2, 9.2.4 and 9.2.6: the
instructions around each patch site in that build. They are for diagnosis only. When discovery
fails, `select_target.py` prints where each catalog's patterns match the new executable, and the
nearest partial matches. That helps to locate changed code; it does not select a patch site or
make a working profile. Regenerate them from the unmodified executable with
`python3 tools/generate_patterns_92.py /path/to/Spotify`; it checks the UUID, discovery and pattern
uniqueness before writing the catalog.

To compare a new executable with one catalog yourself (run from `NativeDownloads/`):

```sh
python3 tools/compare_patterns.py targets/patterns-9.2.6.json /path/to/new/Spotify --output /tmp/pixie-pattern-diff.json
```

The JSON report lists exact matches and up to five partial matches per pattern, with the
instructions that differ. Branch and address operands are masked out, so code that only moved
still matches. An inserted instruction shifts everything after it, and a partial match is found
only when a run of at least three unchanged instructions remains. Scores and
addresses are leads for disassembly, not proof of function identity or an approval to patch.

Once a person has checked the new build's profile in a disassembler, a catalog can be made from it:

```sh
python3 tools/generate_patterns_92.py /path/to/new/Spotify --profile /path/to/reviewed-profile.json --output /tmp/patterns-new.json
```

The generator checks the executable UUID, the profile's original patch instructions and uniqueness of
each emitted pattern. These checks do not establish that the supplied profile is correct. Review the
result before adding it to `targets/`.

### Builds without a target profile (Pixie 1.5)

Two patches no longer use profile addresses on any build: the restriction guard
(`tools/patch_restriction_guard.py`, a trampoline in front of the one function whose prologue has the restriction
setter's shape, clamping the music limits to 10,000) and the offline key request argument
(`tools/patch_key_request_shape.py`, `mov w2, #1` to `mov w2, #0` at the call site of a code window listed in
`tools/key_request_shapes.json`). When `select_target.py` finds no profile and discovery fails (exit code 3, as on Spotify 9.2.8 and 9.2.10),
`scripts/pipeline.sh` runs `tools/build_vitrine_9190.py --generic`, on any Spotify version. When the script fails in
another way, the build stops. That build applies only the
patches found by code shape: the two above, the Offline access and Offline Backup defaults and offline lyrics. A
shape that is not found skips only its own patch, with a `::warning::` line. Audio export, native trace and the
profile's diagnostics need a profile and stay off; Pixie's export row says so at once. The code-shape build was run
on a phone with 9.2.8. On 9.2.10 (executable UUID `822de92a98b6334d9b6b32553faa105b`) it builds and finds every
patch it applies, Offline Backup's included; that build has not been launched.

The builder writes the executable's UUID, version, build number and the key request call site into the generated
header `GenericBuild.h`. At launch `SAPRuntimeProfileAdmitted` admits such a build only when the running executable
has that UUID and the patched key request argument is in place; no profile address is used on it.

If a new Spotify build moves the key request window, add a window to `tools/key_request_shapes.json`
(`window_original`, `call_site_delta`, `first_seen`) after checking it in a disassembler.

Each profile lists the Pixie source files to compile in `companion_sources`. Discovered profiles copy
that list from `targets/spotify-9.1.90.json`. A new source file goes in the list of every profile in
`targets/`, or the builder rejects it.

Pixie builds with `-fvisibility=hidden`, so a Pixie function that Vitrine finds with `dlsym` must be
declared with `__attribute__((visibility("default")))`.

The other way round, Pixie finds Vitrine's functions by name. `scripts/check-pixie.py` reads those names from Pixie's
source and stops a `--pixie` build when the tweak no longer has one. A new function for the look goes in the list in
`src/UI/VitrineLook.h`.

With a discovered profile, three diagnostic features stay off until someone checks their layouts on
that build: the queue flag readout, the audio source graph, and a provider lookup used only by tests.

At launch Pixie turns itself on only if the running app matches the profile it was built for: the
main executable's UUID, the version, the build number and the bytes of its key request patch
(`SAPRuntimeProfileAdmitted`, `src/Spotify/NativeOfflineAdapter.m`). It does not check the UUID of
SpotifyShared, the framework that holds much of Spotify's code, so a SpotifyShared from another build
would not be caught. A build that works says nothing about other builds with the same version string.

## Runtime paths

`src/Runtime/PixieBootstrap.m` starts Pixie's native adapter, offline flags, configuration hooks,
transport, download manager and UI in the app's main process.

Spotify's servers tell the app whether the account may download, and Pixie rewrites those answers.
`src/Spotify/OfflineConfig.m` rewrites two of them, the bootstrap and customize responses, which
carry the account's settings at startup. Spotify 9.2 also sends the account's attributes in a request
of their own. For that one, Vitrine's `tweak/Sources/Shared/AdBlock/AdNetwork.x` finds Pixie's
`SAPRewriteOfflineAccountAttributes` with `dlsym` and passes it the response. Then, only when Spoof
Premium is on, Vitrine applies its own Premium rewrite. Pixie's rewrite runs only if the launch check
above passed, and it decodes the response with `src/Spotify/AccountAttributes.m` before it changes
the offline attributes.

A 304 Not Modified answer would let Spotify reuse attributes it saved before Pixie rewrote them. So
Vitrine removes the `If-None-Match` and `If-Modified-Since` headers from the attributes request, and
the server sends a full answer. If the server still answers 304 Not Modified, Vitrine replays the
last answer it rewrote since the app started. That copy lives in memory only and holds one answer. If there is no copy,
Vitrine passes the empty 304 to Spotify as it came. Vitrine drops the copy when the account signs out;
this was not tried in the app.

When Pixie is in the IPA, `tweak/Sources/Shared/Pixie/PixieDownloads.m` also forces three of Spotify's
flags on: `ios-feature-remotedownloads-ui.enable_remote_downloads`,
`ios-feature-remotedownloads-offline2.enable_manager` and
`ios-feature-remotedownloads-offline2.enable_all_devices`. They turn on Spotify's own Manage downloads
screen and its list of devices. A value set by hand on the All flags page in Mod Settings still wins.
They were tested only on Spotify 9.2.6, in another Pixie build.

Pixie sets the account's download limit to 10,000 tracks, the most Spotify's own app allows.

To download a track, `src/Downloads/ManualTrackDownload.m` sends Spotify's own offline download
command, then watches that track's state. Spotify accepting the command does not mean the download
finished. Pixie reports the track as downloaded only after Spotify reports it as downloaded twice in
a row. Offline playback and export need their own checks. Spotify's own download controls can cancel
or remove a download while it runs, so a cancelled download is not a test of completion.

### Offline Backup

Offline Backup is a Spotify feature that keeps recently played songs playable offline without a
download. Its switch is called Offline access, under Settings. Pixie supports it only in builds where
`tools/build_vitrine_9190.py` patched Spotify's executable for it. The builder applies two patches as a
pair, and if either one finds no match it applies neither:

- `tools/patch_offline_access_default.py` keeps Spotify's player core, the native library under the
  app, from turning Offline access on by itself. Without this patch, once the account is allowed Offline
  Backup, the core fills in the switch as on and asks the server for an offline key for the device. The server refuses (error 7028), and the core then removes
  every download.
- `tools/patch_offline_backup_default.py` makes the core property `core-offline.offline_playable_cache`
  default to on, so a fresh install has it at its first launch. The core reads the server's value only
  at the next launch.

Both patches match Spotify 9.1.90, 9.2.2, 9.2.4, 9.2.6 and 9.2.10 (`tests/offline_backup_patches.py` checks them on
executables you supply). Only the 9.2.4 build was made and checked address by address (executable UUID
`d7a6a3ae1b3a3f7c9f9029d39340d28e`). On 9.2.10 the flag's default is shared with another flag and has no on twin,
so the second patch writes a 16-byte copy of the default into padding for this flag alone. Offline Backup on
9.1.90 has not been run, and Pixie adds the Your Library row only from 9.2.4 (below). The builder writes the result into the generated header `OfflineBackupPatch.h`, and
Pixie exports it as `SAPOfflineBackupPatched`. Only when it is true:

- Pixie sets the `offline-backup` account attribute to `ENABLED`, or `UNRESTRICTED` from Spotify 9.2.6,
  which shows the backup list only for that value.
- `AdNetwork.x` sets `core-offline.offline_playable_cache` to true in the remote configuration, with or
  without Spoof Premium.
- `PixieDownloads.m` forces `ios-feature-settings.enable_offline_listening_toggle`, which shows the
  Offline access switch. The switch stays the user's.
- `src/Spotify/OfflineBackup.m` watches the switch. While it is on, Pixie lets the backup page open
  (Spotify keeps it closed on these accounts otherwise). On 9.2.4 and later it also adds the Offline
  Backup row to Your Library, once per Spotify version, with Spotify's `SetAddedToYourLibrary` command.
  That command saves the row to the account, so it shows on the user's other devices too. A row the user
  removes stays removed until Spotify's version changes.

Do not force `offline_playable_cache_allow_default` or `key-caching-auto-offline`. Either one makes the
core ask for that offline key by itself, which ends with the downloads removed as above.

### Offline lyrics

Spotify keeps lyrics for offline use in `lyrics_offline.sqlite3` in the app's Application Support folder, one row a
track in the table `lyrics_entities` (columns `track_uri` and `entity_data`). A build with this feature fills that
table with the lines of Vitrine's lyrics sources, so a downloaded song shows them on Spotify's lyrics page without a
connection. Vitrine's row takes the place of any row Spotify had for that track. Online, Spotify fetches lyrics from
its server; whether that fetch replaces Vitrine's row has not been checked. It runs in every `--pixie` build whose
executable took the patch below, while at least one lyrics source is on. Pixie's Lyrics page turns saving off and
on (`spotifyglass.pixieOfflineLyrics`), downloads lyrics for every downloaded song that has none, shows how many
songs have saved lyrics and their size, and deletes them all. It talks to Vitrine through `SGPixieLyricsBridge` in
`OfflineLyrics.x`.

- `tools/patch_lyrics_offline_cache.py` changes two instructions in Spotify's lyrics loader, on the path it takes
  when offline. The loader then skips its in-memory cache and reads the SQLite row, so the lyrics page shows a row
  written while the app runs. It also treats Spotify's offline-lyrics flag as on at that one place; the flag itself
  stays as the server sends it. The patch finds the code by instruction shape and knows the shapes of Spotify 9.1.90
  to 9.2.6, and the layout of 9.2.8, where the compiler moved the cache check ahead of the offline branch: there the
  cache branch becomes a `nop` and the flag load a `mov w8, #1`. If it finds no match or more than one, it changes nothing. Builds before 9.1.90 (9.1.78, 9.1.88) get no
  patch, so the feature stays off there. `tests/discovered_targets.py` checks that the patch applies once on 9.2.2
  and 9.2.4. On 9.1.90 it was run by hand and changes the same two instructions. The builder,
  `tools/build_vitrine_9190.py` (it serves every version), writes whether the patch applied, 1 or 0, into the
  generated header `OfflineLyricsPatch.h`, and Pixie exports it as `SAPOfflineLyricsPatched`. The checked-in default
  is 0: Pixie then posts none of the notifications below and Vitrine writes nothing.
- `src/Spotify/OfflineLyrics.m` lists the tracks of each download Spotify is asked to add or remove. It covers
  Spotify's own download controls (`src/Spotify/NativeOfflineAdapter.m`), the offline service calls from Spotify and
  from Pixie (`src/Spotify/SpotifyTransportHooks.m`), and Pixie's Delete in Downloaded tracks. It posts the
  `SAPOfflineLyricsRequested` and `SAPOfflineLyricsRemoved` notifications. It reads an album's or playlist's tracks
  from Spotify, and a track's title and artist from Spotify's metadata (`SAPFetchOfflineLyricsMetadata`).
- `tweak/Sources/Shared/Pixie/OfflineLyrics.x` listens for those notifications. It asks Vitrine's lyrics sources for
  one track at a time, in the order set under Lyrics sources in Mod Settings. A track no source has is logged and
  skipped; it is asked again only when the song is downloaded again or from the Lyrics page. A track whose request
  failed is not skipped: it is asked again at the next launch, or once the network is back after it was gone. With no
  network nothing is asked. Cancel on the Lyrics page takes the song being asked for off the list too, and lyrics that
  still arrive for it are saved (`harness/pixie-lyrics/`). When the sources
  change (another order, another source, word timing, Spicy Lyrics' key), every song with saved lyrics is asked
  again with the new ones; the old lines stay until new ones are saved, and stay for good where the new sources
  have none. The songs still to ask are kept for the next launch
  (`spotifyglass.pixieOfflineLyricsRefresh`).
- Offline, Spotify reads a downloaded song's lyrics from the table and sends no request, so the player's lines (and
  the redesigned player's lyrics button) would never come. In a build with offline lyrics (`SGPixieOfflineLyricsOn`),
  `KaraokeSource.x` asks for the playing track's lines on each track change, and when no source answers it reads back the lines saved for that song
  (`SGPixieSavedLines`).
- `tweak/Sources/Shared/Pixie/OfflineLyricsStore.swift` writes the row. It encodes the row with the Swift types
  Spotify itself uses for these rows, looked up in the app at run time, so the bytes match what Spotify reads, and
  checks that the row decodes back to the same lines. If those types are missing, the row does not decode back the
  same, or `lyrics_entities` has columns other than the two above, it writes nothing and logs why. A second table in
  `lyrics_offline.sqlite3`, `vitrine_lyrics_projection_v1`, records each row Vitrine wrote and the row it replaced.
  When the download is removed, the replaced row goes back, unless Spotify has changed the row since; then Spotify's
  row stays. The store switches the file to SQLite's WAL journal mode, so Spotify's reads never wait for a write.

To check that a build has it, check that `offline_lyrics.applied` is `true` in the JSON report the build prints.
To check it on the phone, download a song and watch `make log` for `[spotifyglass] offline lyrics: <track> saved, <n> lines from
<source>`. Only songs downloaded after a build with this feature was installed get lyrics; to give an older download
lyrics, remove it and download it again. The rows carry a fixed gray background, not colors taken from the song, so
the lyrics page should show gray.

## Updating for a new Spotify build

1. Run the `--pixie` build on the decrypted IPA of the new build. Keep the IPA and its
   executable unchanged, to compare in step 2. Record the version, build number and UUID from that IPA; do
   not copy a profile from another build.
2. If discovery fails, read its error output for the pattern that found no candidate or more than
   one. `tools/compare_patterns.py` (see Build) gives candidate addresses. Compare the new executable
   with one that has a profile in a disassembler such as IDA or Ghidra.
   Confirm the function boundaries, instruction meaning, structure fields, calling conventions, and
   that the bytes picked for added code are unused. Then update the checks in
   `tools/target_patterns.py` and `tools/discover_target.py`. Keep every byte, layout, uniqueness and
   branch range check; do not loosen a match just to get an IPA.
3. Run the tests that run on the Mac, for example:

   ```sh
   python3 vendor/vitrine-pixie/NativeDownloads/tools/test.py --fixture offline_config --fixture track_download --fixture download_compatibility --fixture native_setup_status
   python3 vendor/vitrine-pixie/NativeDownloads/tests/offline_success_layout.py
   python3 vendor/vitrine-pixie/NativeDownloads/tests/compare_patterns.py
   python3 vendor/vitrine-pixie/NativeDownloads/tests/discovered_targets.py /path/to/9.2.2/Spotify /path/to/9.2.4/Spotify /path/to/9.2.6/Spotify
   ```

   The first runs some of the test programs in `tests/`; leave out `--fixture` to run all of them.
   Many write to the system temporary folder, so a sandbox that blocks it makes them fail. The
   second and third commands test the callback discovery and the catalog comparison on made-up code, without a
   Spotify executable. The last takes the unmodified `Spotify` executables of 9.2.2, 9.2.4 and
   9.2.6, in that order, from decrypted IPAs; the 9.2.6 one can be left out. It checks discovery, the
   patches and the generated headers, but does not run the app. Add a test in `tests/` for any new
   pattern or layout, and add the new build to the versions `tests/discovered_targets.py` takes.
4. Build, sign and install the IPA. On the phone, check that Pixie reports the right version and
   build, that the account attributes are rewritten (the `[spotifyglass]` lines of `make log`), and
   that a track download is reported as downloaded. Then try Spotify's own download controls, Pixie's
   track, album and playlist downloads, offline playback, export and offline devices, in both looks.
   Pixie's Send log is under Troubleshooting > Diagnostics. Do not share logs that hold account data
   or tokens. A `NOT_ALLOWED` answer, a timeout, an accepted command or a progress bar alone does not
   show that a download finished.
5. To keep the profile, save it with `tools/select_target.py <ipa> --profile-out <file>` and add it
   to `targets/`. Without a saved profile, each build runs discovery again. Record the build's
   identity, what you tested and what you did not. Do not mark a build supported because a
   neighboring build works.

## Device observations

On 2026-12-06, Spotify 9.2.2 build `920202587` and 9.2.4 build `920402656` were built with
discovered profiles and installed on an iPhone 15 Pro. On each, Pixie reported a test track as
downloaded after two Spotify state reports. On 9.2.4, Vitrine's log also showed the account
attributes being rewritten. This does not show that offline playback, export, other download types,
long-term licenses or other builds work.

Known issue: on Spotify 9.2.8, opening the Offline Backup page hangs the app. In the crash reports the main thread
waits for Spotify's `SPTCosmosResolver` queue while that queue waits for the main thread. The cause is not found yet;
the hang is only on 9.2.8.

The vendor [integration map](../vendor/vitrine-pixie/NativeDownloads/docs/INTEGRATION-MAP.md) lists
which files own what, and the [contracts](../vendor/vitrine-pixie/NativeDownloads/docs/CONTRACTS.md)
describe threading, cancellation and what counts as proof of a download.
