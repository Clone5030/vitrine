// A song of the DJ's that was refused with the X, and the way back to it: it is written to the front of the queue, before the song that plays
// since, and then skipped to. Spotify's own step back does not get there: it goes past every song that was written into the queue, to the last one of
// the set that the session began with, and the song it leaves is gone (a phone's log of 2026-12-23).
//
// Foundation only: harness/vitrine-dj runs it. Main queue.
#import <Foundation/Foundation.h>
#import "SGDJKeeper.h"

@interface SGDJRefusal : NSObject
- (instancetype)initWithSong:(NSString *)song position:(double)position;
@property (nonatomic, readonly) double position;   // where it was left, in seconds
@property (nonatomic, readonly) BOOL undone;
// At each change of the song: the player left `song` for the one with `uid`.
- (void)left:(NSString *)song for:(NSString *)uid in:(NSString *)context;
// The listener wants it back. `skip` runs once it comes next, with the uid of the song that is to be left, and not when the listener went on to
// something else than the song that followed.
- (void)undo:(SGDJKeeper *)keeper skip:(void (^)(NSString *uid))skip;
- (BOOL)isBack:(NSString *)uid;                    // whether this is the song, played again
@end
