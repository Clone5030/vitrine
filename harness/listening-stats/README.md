# Listening stats harness

Listening stats keeps a log of plays on the phone and shows the top songs, artists and albums from it. The tweak
appends each play as it ends. The Listening stats page (Mod Settings → Listening stats) can also merge in the
history files from Spotify's data export, and write the log out as a file the import reads back.
The log, the import, the export and the top lists are all `tweak/Sources/Shared/ListeningStats/SGPlayLog.m`, which
needs only Foundation, so this harness (`main.m`) builds that file on a Mac and runs it without a phone. It does
not build on Linux. Run it from the repository's root after a change to `SGPlayLog.m`:

    cd harness/listening-stats && ./build.sh && build/listening-stats

`build.sh` needs Xcode's command line tools. The test plays and the results expected from them are written out in
`main.m`, so no export from Spotify is needed, and a
new check goes there as one more `CHECK(condition, "what it shows")` line. The harness writes its test files and
the log into `listening-stats-harness` under the system's temporary directory, and empties that folder at the
start of each run. It prints `ok` or `FAIL` for each check, then one line of timings, then `all passed` or the
number that failed, and exits non-zero if any failed.

Spotify's privacy page offers two downloads, and their history files differ in shape: "Account data" holds
`StreamingHistory_music_*.json`, and "Extended streaming history" holds `Streaming_History_Audio_*.json`. Either
can arrive as loose files or inside a zip. The log is written out in the extended shape. `SGPlayLog.m` reads the
zip format itself, so the harness gives it zips made by `/usr/bin/zip`, which macOS ships.

What the harness checks:

- A zip is read whether `/usr/bin/zip` stored its files or deflated them, and a file that is not a zip, or a zip
  that is cut off, reads as holding no files.
- Podcast episodes, rows without a timestamp, and plays shorter than 30 s do not reach the log. The one exception
  is a row the mod's export marks `vitrine_counted`: the recorder counts a play under 30 s when it is at least
  half of the track, which a track under a minute allows, and such a play is read back.
- Two plays are the same play when the title and artist match, whatever the letter case, and the end times are
  at most 90 s apart. So a play the log already holds is not added again, a play present in both export shapes is
  added once, and importing the same files a second time adds nothing.
- A log written to disk loads as the same plays.
- A line cut inside a letter costs that line alone, and the play recorded next is kept.
- The time between two reports of the player counts as at most the track once through at its speed.
- A play recorded while the log is read, or while an import is merged, is in the log once, both as it is kept in
  memory and in the file. A log erased during a read keeps only the plays recorded after.
- The log written out as an extended history file (`SGExtendedHistoryJSON`) parses to the same plays, and
  importing that file adds nothing.
- The top songs, artists and albums for the week, month and year before a fixed test date (`now` in `main.m`),
  and for all time, match what the test files hold, and a top list is cut to the number of entries asked for.

The timings line gives, in milliseconds, how long 100,000 rows of extended history take in each stage: parsing
the JSON, merging the plays into the log (and merging them again, when all are duplicates), loading the log from
disk, and adding up the top lists. In the tweak none of it runs on the main thread, and a last line gives the
longest the thread that asks was held. Nothing fails on these times. To see what a change costs, run the harness
before and after it and compare them.

## The page and the recorder in the simulator (`sim/`)

`ListeningStatsPage.m` on the real Settings/ framework, `ListeningStats.x` through Logos with `sim/stubs.m` standing in
for PlayerState.x and Spotify's player classes, and the page's picker kept rather than presented (the simulator's
picker is a remote service), so `pick` hands its delegate a JSON file and a zip as the system would.

    THEOS=$HOME/theos ./build-sim.sh
    xcrun simctl install <udid> build/sim/ListeningStatsHarness.app
    xcrun simctl launch <udid> com.vitrine.listeningstatsharness erase seed select=1.0 dump
    xcrun simctl spawn <udid> log show --last 2m --predicate 'eventMessage CONTAINS "[harness]"' --style compact

2026-10-05, iPhone 17 Pro on iOS 27.0: the page with seeded plays (week 1 h 36 min, month 2 h 12 min, as the seed
adds up), the Past week and All time pages (a long title wraps), an import of an extended file and a zip holding
`Spotify Account Data/StreamingHistory_music_0.json` (2 added, 1 skipped; the same again adds 0; the import row reads
Importing… until the merge, a second tap on it ignored meanwhile), and `record`: a
31 s play and one of 35 s around a 10 s pause written down (32.5 s and 36.8 s, `dispatch_after` running late), a
5 s skip left out.

What it does not cover: Spotify's real player reporting, and a real export from Spotify.
