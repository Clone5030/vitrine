// What Spotify's player is doing, read through one hook so no feature of the mod hooks the player a
// second time, and under either look: the state is data, not a screen.
//
// -[_TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation player:stateDidChange:]
// (objc-methods.txt:60654) is the now playing platform's own player observer, and until that has
// reported, an observer of the mod's added to the first SPTEsperantoPlayer the app adds one to
// (-[SPTEsperantoPlayer addPlayerObserver:], :35729).
//
// Threading: the player reports from several threads and everything here is moved onto the main one,
// so observers are called there.
#import <UIKit/UIKit.h>
#import "Core/SGLog.h"
#import "Headers/SPTPlayer.h"

// A URI Spotify types as id (NSURL or NSString) as a string; nil for anything else.
NSString *SGURIString(id uri);
// A track as the log may name it: its title, or its URI while it has none.
static inline NSString *SGTrackLogName(SPTPlayerTrack *track) {
    NSString *uri = SGURIString(track.URI);
    return SGLogName(uri, track.trackTitle ?: uri);
}

@protocol SGPlayerStateObserver <NSObject>
// Called when the track, the context, paused, playing, loading or shuffle changed, or the DJ began or ended speaking before a song
// (PlayerVoice.h), not for position.
- (void)playerStateDidChange:(SPTPlayerState *)state;
@optional
// Every accepted report, including position-only updates. Called before the change callback.
- (void)playerStateDidReport:(SPTPlayerState *)state;
@end
// Observers are held weakly and need no removal.
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer);
// The last state reported, nil before the player has reported one.
SPTPlayerState *SGPlayerState(void);
// Reports the last state to the observers again: its position moved with no word from Spotify (TrimSilence.x). Main thread.
void SGReportPlayerStateAgain(void);
// The SPTEsperantoPlayer the mod observes, nil until the app has added its first observer.
id SGPlayer(void);
// Spotify's now playing platform (StatefulPlayerImplementation, an SPTStatefulPlayer): what its bar and player page ask
// for the position. Nil until it has been told a state. Main thread.
@protocol SGNowPlayingPlayer <NSObject>
@property (nonatomic, readonly) SPTPlayerState *playerState;
@property (nonatomic, readonly) double position, duration;
@end
id<SGNowPlayingPlayer> SGNowPlayingPlayer(void);
// What Spotify's now playing platform is told of each state, in place of the state itself: one lens (the DJ queue's
// order, Shared/Player/DJQueue.x), after which the DJ can take the song's place (PlayerVoice.h). It runs on the thread the state comes on and returns the state when it has nothing
// to change. The mod's own observers still hear the state as the core reported it.
void SGSetPlayerStateLens(SPTPlayerState *(*lens)(SPTPlayerState *state));
// Tells the now playing platform the last state again, through the lens, when what the lens shows has changed with no
// new state from the core (the DJ's rows dragged). Main thread.
void SGRetellPlayerState(void);
