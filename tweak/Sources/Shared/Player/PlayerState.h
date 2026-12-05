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
#import "Headers/SPTPlayer.h"

// A URI Spotify types as id (NSURL or NSString) as a string; nil for anything else.
NSString *SGURIString(id uri);

@protocol SGPlayerStateObserver <NSObject>
// Called when the track, the context, paused, playing, loading or shuffle changed, not for position.
- (void)playerStateDidChange:(SPTPlayerState *)state;
@optional
// YES to be told the state as Spotify reported it, not as SGPlayerState() shows it (a held back track change, below).
- (BOOL)wantsRealPlayerState;
// Every accepted report, including position-only updates. Called before the change callback.
- (void)playerStateDidReport:(SPTPlayerState *)state;
@end
// Observers are held weakly and need no removal.
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer);
// The last state reported, nil before the player has reported one.
SPTPlayerState *SGPlayerState(void);
// The SPTEsperantoPlayer the mod observes, nil until the app has added its first observer.
id SGPlayer(void);
// What Spotify's now playing platform is told of each state, in place of the state itself: one lens (the DJ queue's
// order, Shared/Player/DJQueue.x). It runs on the thread the state comes on and returns the state when it has nothing
// to change. The mod's own observers still hear the state as the core reported it.
void SGSetPlayerStateLens(SPTPlayerState *(*lens)(SPTPlayerState *state));
// Tells the now playing platform the last state again, through the lens, when what the lens shows has changed with no
// new state from the core (the DJ's rows dragged). Main thread.
void SGRetellPlayerState(void);

// What is shown of the player: a track change Spotify reports as the last track's end is still held in what plays is
// held back (SGSetPlayerStateHold), and everything that reads the player to show it (the now playing platform, the
// observers above, -[SPTEsperantoPlayer state]) is given the last track's state until the end has played.
// `hold` is given each state reported and returns the one to show (the state itself to show it as it is). It runs on any
// thread and is called again for the same state.
void SGSetPlayerStateHold(SPTPlayerState *(*hold)(SPTPlayerState *state));
// The last state as Spotify reported it, which Sing's own timing is on; SGPlayerState() is the one shown.
SPTPlayerState *SGPlayerStateReal(void);
// Shows the last state again, now the hold has let go of it: observers and the now playing platform are told. Main thread.
void SGPlayerStateHoldChanged(void);
