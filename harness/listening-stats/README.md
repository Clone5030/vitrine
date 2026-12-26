# Listening stats harness

Listening stats keeps a log of plays on the phone and shows the top songs, artists and albums from it. The tweak
appends each play as it ends. The Listening stats page (Mod Settings → Listening stats) can also merge in the
history files from Spotify's data export, and write the log out as a file the import reads back.
The log, the import and the export are `tweak/Sources/Shared/ListeningStats/SGPlayLog.m`, and beside it are the top lists
(`SGStats.m`) and the periods, hours, weekdays and months (`SGTimes.m`). They need only Foundation, so this harness
(`main.m`) builds them on a Mac and runs them without a phone. It does not build on Linux. Run it from the repository's
root after a change to any of them:

    harness/listening-stats/build.sh

`build.sh` needs Xcode's command line tools. The test plays and the results expected from them are written out in
`main.m`, so no export from Spotify is needed, and a
new check goes there as one more `CHECK(condition, "what it shows")` line. The harness writes its test files and
the log into `build/files`, and empties that folder at the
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
- Two plays are the same play when the song matches (its title whatever the letter case, or its URI) and so does the
  time: the same end and time listened to in two files of one shape, and otherwise ends at most 90 s apart. Each play stands for
  one play only. So a 40 s song heard four times in a row is four plays, whichever of the files say so, and the same
  files again, two exports that overlap, both shapes at once and the mod's own export add nothing twice. Two equal rows
  of the basic export in two files count as one play: nothing in them tells a short repeat from an overlap.
- A log written to disk loads as the same plays.
- A line cut inside a letter costs that line alone, and the play recorded next is kept.
- The time between two reports of the player counts as at most the track once through at its speed.
- A play recorded while the log is read, or while an import is merged, is in the log once, both as it is kept in
  memory and in the file. A log erased during a read keeps only the plays recorded after.
- The log written out as an extended history file (`SGExtendedHistoryJSON`) parses to the same plays, and
  importing that file adds nothing.
- The top songs, artists and albums for the week, month and year before a fixed test date (`now` in `main.m`),
  and for all time, match what the test files hold, and a top list is cut to the number of entries asked for.
- The place of each line of a top list on each day of the page's chart, and its plays, are the ones the list had when it
  is asked for that day with only the plays there were by then, over two years of random plays and all four periods.
  A song has no place before its first play, today's place is the one in the list, and a play dated after now counts today.
- With too little history there are no days, and the day named as the first with a chart is the first with one. After a
  year without plays the days begin again with the first new play.
- Sorted by listening time, the list, its places on the days before and the values with them go by time.
- Today and the past week, month and year begin at midnight in the phone's time zone, also over the days on which the
  clock changes, and two dates picked are both whole days. A play in the first second of a day is on that day.
- A period is compared with as many days before it, up to the same time of day when it is not over, and only when the
  plays on record go back to the start of those days.
- A play is at the hour the clock on the wall showed, in a zone with a quarter-hour offset too, and on that weekday. The
  weekdays are averages, and days before the first play are not among them.
- Bars are days up to 45 of them, then months up to 24, then years, and they add up to the period's time.
- The list of every play has each under the day it ended, the newest first, an imported one between those recorded. A play
  with no address has that of the same title and artist, and 20,000 plays are sorted in a few ms.
- One song, artist or album has the plays its line in the top list of all time has, whatever the letter case. It is found
  too when all its artists are named, as Spotify's menus do, or by its address when the title is not the one in the log.

- The plays from other devices (`others.m`, `SGOtherPlays.m`): Spotify's reply is read and an odd one is no list; a song this
  phone played is not counted again, whether it counted here or not, was paused, or is listed under another address; what an
  export covers is left to the export; a skipped song is no play, and one left early or
  paused has no listening time; nothing counts from while Record plays was off, or comes back after an erase.
- What the estimated times are worth: 90 days on two devices, made up, with skips, pauses and repeats. The lines without
  `ok` say how many plays were counted and how many of the times are within 5 s. At least 95 of 100 have to be.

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
    xcrun simctl launch <udid> com.vitrine.listeningstatsharness erase seed select=0.1 dump
    xcrun simctl launch <udid> com.vitrine.listeningstatsharness erase history select=0.2
    xcrun simctl spawn <udid> log show --last 2m --predicate 'eventMessage CONTAINS "[harness]"' --style compact

2026-10-05, iPhone 17 Pro on iOS 27.0: the page with seeded plays (week 1 h 36 min, month 2 h 12 min, as the seed
adds up), the Past week and All time pages (a long title wraps), an import of an extended file and a zip holding
`Spotify Account Data/StreamingHistory_music_0.json` (2 added, 1 skipped; the same again adds 0; the import row reads
Importing… until the merge, a second tap on it ignored meanwhile), and `record`: a
31 s play and one of 35 s around a 10 s pause written down (32.5 s and 36.8 s, `dispatch_after` running late), a
5 s skip left out.

`stuck` (23 s) feeds the recorder a song that only buffers, which is not written down, and one that buffers before and
after its 7 s of sound, which counts as 7 s.

`history` and `young` seed plays for the ranking chart; its page was checked in Spotify itself (9.1.90, 2026-12-23) with a
log of three years of plays: a tap, a drag either way, the page scrolled from the chart, the swipe back from the edge, and the
largest text size.

`recent` and `long` (20,000 plays) seed Recently played with songs that have an address, one that has none and one without
a cover; `open` opens it and says how long until its rows are there, and `sim/stubs.m` answers for Spotify's covers and says
what the player is told. 2026-12-25, iOS 27: 20,000 plays were there in under 0.2 s with 15 cells made, only the rows on screen
were asked for, a tap told the player that one song, and a play recorded meanwhile came in by itself:

    xcrun simctl launch <udid> com.vitrine.listeningstatsharness erase on recent open select=0.1 tell voice

What it does not cover: Spotify's real player reporting, and a real export from Spotify.
