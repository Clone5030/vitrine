// Spotify's queue as the DJ uses it, and the one keeper of the listener's own songs in it (SGDJKeeper.h).
#import "Headers/SPTPlayer.h"
#import "SGDJKeeper.h"

// How the address of each session starts, and the uid of each of its songs.
extern NSString *const SGDJMark;

@interface SPTPlayerTrack (SGVitrineDJ) <SGDJQueued>
+ (instancetype)trackWithURI:(NSURL *)uri andUID:(NSString *)uid;
@property (nonatomic, copy) NSString *provider;
@end

// Whether this Spotify has every class and method the DJ calls. The log names those it lacks. Without one of them the DJ
// stays off.
BOOL SGDJSpotifyFits(void);
// Nil while Vitrine DJ is off, or this Spotify does not fit. Main queue.
SGDJKeeper *SGDJQueueKeeper(void);
// A part of the hash of the account that is signed in, nil until Spotify has said which one. No session starts before that. Main queue.
NSString *SGDJAccount(void);
void SGDJAccountTurned(void);   // it changed (VitrineDJ.x)
// Puts songs that the listener asked for at the end of their own queue, one after the other. `done` has how many Spotify took, from the front. Main queue.
void SGDJQueueSongs(NSArray<NSString *> *songs, void (^done)(NSUInteger added));
// The uids of the song that plays and those before it.
NSSet<NSString *> *SGDJPlayed(void);
