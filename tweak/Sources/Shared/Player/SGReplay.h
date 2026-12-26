// Plays the song playing once more from where it is, so that Spotify loads it again, at the streaming quality stored by then
// (Redesigned/Player/PlayerReplay.m). The song goes in front of the listener's queue, the player skips to it and seeks: the
// album or playlist, its shuffled order and the queue stay as they are (seen on 9.1.90 and 9.2.10). The queue is read right before it is
// written, and the list written is that one with the song in front; whatever goes wrong before the skip, the song is taken out again.
// Spotify answers a write before its queue is the new one, and a skip then used up the listener's own first song (9.2.10): the
// skip waits for the report that has the song in front, and names it. A song paused by then is left alone: a skip would start it.
// Foundation only: harness/replay runs it. Main queue.
#import "SGQueueEdit.h"

@protocol SGReplayPlayer <SGQueuePlayer>
@property (nonatomic, readonly) NSString *playback;    // another one for each time a song is loaded
@property (nonatomic, readonly) NSString *playingUID;  // of the place in the queue it was loaded from
@property (nonatomic, readonly) double position, left; // seconds, `left` as they are heard
@property (nonatomic, readonly) BOOL repeatsSong, paused;
- (SPTPlayerTrack *)entry;                             // the song playing, as one queued by hand
// Each queue Spotify reports from now on; nil ends it.
- (void)watchQueue:(void (^)(NSArray<SPTPlayerTrack *> *next))changed;
- (void)skipTo:(SPTPlayerTrack *)song at:(double)position done:(void (^)(BOOL taken))done;
- (void)entryStayed;                                   // the queue could not be put back, for the log
- (void)repeatSong;                                    // a skip turns it off
@end

// Less of the song than this is left as it is.
extern const double SGReplayLeast;
// `done` gets nil once the song plays again, else why it does not. One at a time.
void SGReplay(id<SGReplayPlayer> player, void (^done)(NSString *why));
