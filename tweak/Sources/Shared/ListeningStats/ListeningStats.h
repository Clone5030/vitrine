// Listening stats (Mod Settings > Listening stats), under either look: plays counted on the phone as they
// happen, Spotify's own data export merged in, and for a day, a week, a month, a year, all time or two dates
// picked the time and plays, when they were, and the top tracks, artists and albums.
//
//     SGPlayLog.m            the log and the export's parsers; the Mac harness runs it
//     SGStats.m              the plays of a period added up, and the places on the days before; run there too
//     SGTimes.m              the periods, the hours, weekdays and months, and one song, artist or album; run there too
//     ListeningStats.x       the player watched, a play written down once it counts
//     SGOtherPlays.m         what other devices played, worked out from Spotify's list of recent plays; run there too
//     OtherDevices.m         that list asked for
//     SGPlacesChart.m        the chart of those places, SGBarsChart.m the bars, SGChart.m what both share
//     ListeningStatsPage.m   the page, and the export picked and imported
//     SGPeriodPage.m         a period's page, SGOnePage.m a song's, artist's or album's, SGRecentPage.m every play, StatsPages.m what they share
//     StatsMenu.x            that last page from Spotify's own ⋯ menus
//
// Nothing leaves the phone: the log is a file in Application Support, out of the settings backup, and so is what is kept
// of Spotify's list.
// Threading: main thread only.
#import <UIKit/UIKit.h>

@class SGPlayLog;

// Plays are written down unless this is switched off; it applies at once.
#define SGKeyListeningStats @"spotifyglass.stats.record"

// Your plays in the ⋯ menu of songs, albums and artists (StatsMenu.x), off until switched on. Read as a menu opens.
#define SGKeyStatsMenu @"spotifyglass.stats.menu"
// Puts it into a menu that has Spotify's rows, for the redesign, which reads the sheet's rows before the sheet lays out.
void SGStatsMenuInstall(UIViewController *menu);

// Plays from other devices, off until switched on. Off, those read before are kept and do not count.
#define SGKeyOtherPlays @"spotifyglass.stats.others"
BOOL SGListeningCountsOthers(void);
// Asks Spotify for the list when the switch is on and the last time was an hour ago or more. `changed` runs each time the
// plays are others for it.
void SGListeningAskOthers(dispatch_block_t changed);

SGPlayLog *SGListeningLog(void);
// The song playing counts from here on, as if it began now.
void SGListeningForgetPlay(void);
// The mod started the song playing once more at that time, in seconds since 1970 (Redesigned/Player/PlayerReplay.m). It stays one play here, and the entry Spotify's
// list gets for the first part is not taken for another device's. Main thread.
void SGListeningReplayed(int64_t at);
// Which plays of that log Vitrine DJ chose, for the DJ alone: the address, when the song was left, and the time since its start (SGDJOwnPlays).
// Erased with it.
SGPlayLog *SGListeningChosenLog(void);
UIViewController *SGListeningStatsPage(void);
