// Keys the mod adds to Spotify's now playing info, under one hook of the setter: the lock screen's moving
// artwork, the song's ISRC for iOS's Music Haptics. Each feature sets its own keys for one title, and
// they ride on every dictionary Spotify sends for that title until the feature sets others.
//
// Lock screen lyrics hooks the same setter and keeps Spotify's own dictionary behind the getter, so
// nothing here stores Spotify's: when extras change, or are cleared while the info still carries them,
// the info the getter gives back is sent again without the old ones and with its clock moved on.
#import <UIKit/UIKit.h>

// `extras` nil or empty clears the owner's. Set for the next song while the info is still the last one's, they wait for
// Spotify's next info, and the last song's keeps what it has until then, however often Spotify writes it. So it does when
// the next song has none: nil with its `title`. nil with no title takes them off at once. Main thread.
void SGNowPlayingSetExtras(NSString *owner, NSDictionary *extras, NSString *title);
// Sends the info again with this elapsed time, when the position moved with no word from Spotify. Main thread.
void SGNowPlayingSetElapsed(double seconds);
// Sends the info again with this rate, when the speed changed with no word from Spotify, unless it has that one or says
// the song stands still. Main thread.
void SGNowPlayingSetRate(double rate);
// The cover Spotify has in the now playing info while its title is `title`, nil while it has none. Spotify can hand over a
// placeholder first and the cover after it: `mark` names the picture by its look, so what is drawn from one is not taken
// for the other's. Main thread.
UIImage *SGNowPlayingCover(NSString *title, NSString **mark);
// Posted on the main thread once the info carries another artwork object or title. The picture can still be the same.
extern NSNotificationName const SGNowPlayingCoverDidChangeNotification;
