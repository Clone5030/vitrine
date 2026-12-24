// Listening stats (Mod Settings > Listening stats), under either look: plays counted on the phone as they
// happen, Spotify's own data export merged in, and the top tracks, artists and albums of a week, a month,
// a year and all time.
//
//     SGPlayLog.m            the log and the export's parsers; the Mac harness runs it
//     SGStats.m              the plays of a period added up, and the places on the days before; run there too
//     ListeningStats.x       the player watched, a play written down once it counts
//     SGPlacesChart.m        the chart of those places
//     ListeningStatsPage.m   the page, and the export picked and imported
//
// Nothing leaves the phone: the log is a file in Application Support, out of the settings backup.
// Threading: main thread only.
#import <UIKit/UIKit.h>

@class SGPlayLog;

// Plays are written down unless this is switched off; it applies at once.
#define SGKeyListeningStats @"spotifyglass.stats.record"

SGPlayLog *SGListeningLog(void);
// The song playing counts from here on, as if it began now.
void SGListeningForgetPlay(void);
// Which plays of that log Vitrine DJ chose, for the DJ alone: the address, when the song was left, and the time since its start (SGDJOwnPlays).
// Erased with it.
SGPlayLog *SGListeningChosenLog(void);
UIViewController *SGListeningStatsPage(void);
