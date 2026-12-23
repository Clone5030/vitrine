// Share Lyrics: a sheet to choose lines of the song in, and a picture of them with the song's cover, title and artist
// for the system share sheet. Spotify's own line picker is Swift code that nothing outside it can open, and it knows
// only Spotify's lines, so this one works from the lines on the page, wherever they came from.
//
// Main thread only.
#import <UIKit/UIKit.h>
#import "Shared/Lyrics/Lyrics.h"

// How many lines one picture takes.
enum { SGRLyricsShareMost = 5 };

// Opens the picker over the top controller, after the menu it was picked from. `lines` are the ones with words,
// `chosen` the one it starts on, nil for none.
void SGRShareLyrics(NSArray<SGKaraokeLine *> *lines, SGKaraokeLine *chosen, NSString *trackID);

// A line as text, its translation under it when that is shown.
NSString *SGRLyricsCopyText(SGKaraokeLine *line, BOOL translated);
// Takes `row` into the choice or out of it. NO, and no change, for one more than a picture takes.
BOOL SGRLyricsShareToggle(NSMutableIndexSet *chosen, NSUInteger row);
// The picture. `cover` may be nil; `ground` is dark enough for white text.
UIImage *SGRLyricsCard(NSArray<NSString *> *lines, NSString *title, NSString *artist, UIImage *cover, UIColor *ground);
