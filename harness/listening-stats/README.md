# Listening stats harness

Listening stats keeps a log of plays on the phone: the tweak appends each play as it ends, and the Listening stats
page can merge in the history files from Spotify's data export and write the log out as such a file. All of that is
`tweak/Sources/Shared/ListeningStats/SGPlayLog.m`, which needs only Foundation, so this harness builds it on a Mac
and runs it without a phone. Run it after a change to that file:

    cd harness/listening-stats && ./build.sh && build/listening-stats

`build.sh` needs Xcode's command line tools. The harness writes its own test files and log into a folder under the
temporary directory, emptied at the start of each run. It prints `ok` or `FAIL` for each check, then `all passed` or
the number that failed, and exits non-zero if any did.

Spotify's export comes in two shapes, the account data's `StreamingHistory_music_*.json` and the extended history's
`Streaming_History_Audio_*.json`, as loose files or in a zip. The import unpacks the zip with its own reader, so the
test zips are made by `/usr/bin/zip` both ways it packs a file, stored and deflated. The checks:

- Podcast episodes, rows without a time, and plays shorter than 30 s do not reach the log.
- Nothing is added for a play the log already holds, for one play present in both shapes, or when the same files
  are imported a second time.
- A log written to disk loads as the same plays.
- The log written out as an extended history file (`SGExtendedHistoryJSON`) parses to the same plays, and importing
  that file adds nothing.
- The top songs, artists and albums for the past week, month, year and all time match what the test files hold,
  and a top list stops at its limit.

The last line times 100k extended rows through each stage: parsing the JSON, merging the plays into the log (and
again, when all are duplicates), loading the log from disk, and adding up the tops. It is there to compare before
and after a change; nothing fails on it.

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
