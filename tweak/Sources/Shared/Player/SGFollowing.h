// Whether what plays was being listened to, and what is kept of an album left part way. Foundation only: the Mac harness
// (harness/go-back) builds it as the tweak does. GoBack.x feeds it from the player.
#import <Foundation/Foundation.h>

// What the player played at one moment.
@interface SGMoment : NSObject
@property (nonatomic, copy) NSString *context, *track, *title;       // addresses, and the song's title
@property (nonatomic, copy) NSString *nextTrack, *nextTitle;         // the song after it in the album or playlist, nil at its last
@property (nonatomic) double position, duration;                     // seconds
@property (nonatomic) BOOL playing, shuffled;
@property (nonatomic) BOOL fromContext;                              // not queued by hand, and not what Spotify plays after the end
@end

// So near its end a song counts as heard: a crossfade cuts up to 12 s off it.
extern const double SGSongEnds;

@interface SGFollowing : NSObject
// `before` as it was at the time of the change, nil for the first report. `now` in seconds of any steady clock.
- (void)went:(SGMoment *)before to:(SGMoment *)after at:(double)now;
// The seconds played since the listener last chose something: a start, or a song skipped or jumped to. Songs that follow
// each other by themselves go on counting.
- (double)settledAt:(double)now;
// The album or playlist went on by itself from one of its songs to the next: it is listened to, not one song of it.
@property (nonatomic) BOOL inOrder;
@end

// Whether `now` was being listened to when something else was chosen: it had settled for `settled` seconds, and its song
// was not about to end.
BOOL SGWasSettled(SGMoment *now, double settled);
// Whether what plays after it can come from a stray tap: one song of an album or playlist, and not Play for all of it,
// nor a song from a search, which was looked for (`feature` is Spotify's name of the page), an ad, or what the DJ plays. An
// episode, and a song that plays by itself, have no rows to miss: they are chosen by their own Play button.
BOOL SGIsStrayTap(SGMoment *after, BOOL oneSong, NSString *feature);

// The kept places: "<account> <album>" -> track, title, seconds and when. A place is a dictionary so it can be stored.
extern const NSUInteger SGAlbumPlacesKept;
extern const double SGAlbumPlaceLasts;
// `places` after the album in `at` was left there, or `places` itself when that says nothing: another kind of context,
// shuffled, or a song from elsewhere. The last song forgets the album, as there is nothing left to go on with.
NSDictionary *SGAlbumPlacesLeft(NSDictionary *places, NSString *account, SGMoment *at, double unixNow);
// The place of the album, nil without one, or when it is too old.
NSDictionary *SGAlbumPlaceIn(NSDictionary *places, NSString *account, NSString *album, double unixNow);
// "2:14", or "1:02:14".
NSString *SGPlaceTime(double seconds);
