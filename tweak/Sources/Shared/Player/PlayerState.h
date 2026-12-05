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
// Every accepted report, including position-only updates. Called before the change callback.
- (void)playerStateDidReport:(SPTPlayerState *)state;
@end
// Observers are held weakly and need no removal.
void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer);
// The same reports as the screens are to see them: the state of what is heard. It is the real state except while Sing
// holds the last seconds of the old track, when it is the old track's state (title, cover, lyrics, time). Screens and
// anything that shows the track use these two; anything that decides (Sing, AutoMix, the DJ queue, lossless, speed, the
// sleep timer, SponsorBlock, stats) uses SGPlayerState and SGAddPlayerStateObserver, the real state.
void SGAddShownPlayerStateObserver(id<SGPlayerStateObserver> observer);
SPTPlayerState *SGShownPlayerState(void);
// The last state reported, nil before the player has reported one.
SPTPlayerState *SGPlayerState(void);
// The SPTEsperantoPlayer the mod observes, nil until the app has added its first observer.
id SGPlayer(void);
// What Spotify's now playing platform is told of each state, in place of the state itself: one lens (the DJ queue's
// order, Shared/Player/DJQueue.x). It runs on the thread the state comes on and returns the state when it has nothing
// to change. The mod's own observers still hear the state as the core reported it.
void SGSetPlayerStateLens(SPTPlayerState *(*lens)(SPTPlayerState *state));
// A second lens, run before the first: it returns the state the screens are to be told instead (Sing's hold of the old
// track's state while its last sound plays out), or nil to leave the state to the first lens. Same thread rules.
void SGSetPlayerStateHoldLens(SPTPlayerState *(*lens)(SPTPlayerState *state));
// Tells the now playing platform the last state again, through the lens, when what the lens shows has changed with no
// new state from the core (the DJ's rows dragged). Main thread.
void SGRetellPlayerState(void);
