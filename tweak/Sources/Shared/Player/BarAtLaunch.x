// The now playing bar comes up right after the tab bar when Spotify opens, with the song it had before.
//
// Spotify's core restores the last song, paused, about as the main screen comes up, and the bar is made and filled by
// then. But it stays hidden: Spotify's now playing manager asks the main screen for it only 2 to 3 s later (9.1.90 and
// 9.2.10 in the simulator, NowPlayingManagerImplementation.swift, -setNowPlayingUIMode: with 0). The same is asked here
// as soon as the main screen is up and the player has reported a song, whichever is last. Nothing is stored or drawn:
// the song, its cover and its second are Spotify's, so another account, a song played on another device and a file that
// is gone are what Spotify says they are.
//
// Once in a launch: the first time anyone sets the mode, Spotify or this file, the rest is Spotify's.
//
// Threading: main thread only.
#import "Core/SGCore.h"
#import "PlayerState.h"
#import <QuartzCore/QuartzCore.h>

static const NSInteger kBarShown = 0, kBarHidden = 1;

@interface _TtC19MainUI_TabBarUIImpl15MainUIContainer : UIViewController
@property (nonatomic) NSInteger nowPlayingUIMode;
@end

static __weak _TtC19MainUI_TabBarUIImpl15MainUIContainer *sg_main;
static CFTimeInterval sg_mainUp;
static BOOL sg_modeSet;

// What the manager asks of a song that is loaded, paused (isPlaying is YES then too) or not: its track is known. It has more
// cases for one that is not loaded, and those stay its own.
static void showBar(void) {
    SPTPlayerState *state = SGPlayerState();
    if (sg_modeSet || !sg_main || !state.isPlaying || !state.track.metadata.count) return;
    if (sg_main.nowPlayingUIMode != kBarHidden) return;
    sg_main.nowPlayingUIMode = kBarShown;
    SGLog(@"now playing bar: shown %.0f ms after the main screen", (CACurrentMediaTime() - sg_mainUp) * 1000);
}

@interface SGBarAtLaunch : NSObject <SGPlayerStateObserver>
@end
@implementation SGBarAtLaunch
- (void)playerStateDidChange:(SPTPlayerState *)state {}
// Every report: a track's details can come after the track, and that is not a change.
- (void)playerStateDidReport:(SPTPlayerState *)state { showBar(); }
@end
static SGBarAtLaunch *sg_observer;   // the observers are held weakly

%hook _TtC19MainUI_TabBarUIImpl15MainUIContainer
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (sg_modeSet || sg_main) return;
    sg_main = self;
    sg_mainUp = CACurrentMediaTime();
    showBar();
}
- (void)setNowPlayingUIMode:(NSInteger)mode {
    sg_modeSet = YES;
    sg_observer = nil;
    %orig;
}
%end

%ctor {
    if (![NSClassFromString(@"_TtC19MainUI_TabBarUIImpl15MainUIContainer") instancesRespondToSelector:@selector(setNowPlayingUIMode:)]) {
        SGLog(@"now playing bar: this Spotify has no mode for it, so it comes up when Spotify shows it");
        return;
    }
    %init;
    sg_observer = [SGBarAtLaunch new];
    SGAddPlayerStateObserver(sg_observer);
}
