// One launch per run: which of the player and the main screen comes first, and what the bar's mode is after.
#import <UIKit/UIKit.h>
#import "Shared/Player/PlayerState.h"

@interface SPTPlayerTrack ()
@property (nonatomic, readwrite) id URI;
@property (nonatomic, readwrite) NSDictionary *metadata;
@end
@implementation SPTPlayerTrack
@end
@interface SPTPlayerState ()
@property (nonatomic, readwrite) SPTPlayerTrack *track;
@property (nonatomic, readwrite) BOOL isPlaying;
@property (nonatomic, readwrite) BOOL isPaused;
@end
@implementation SPTPlayerState
@end
@interface SPTEsperantoPlayer : NSObject
@end
@implementation SPTEsperantoPlayer
- (void)addPlayerObserver:(id)observer {}
@end
@interface _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation : NSObject
- (void)player:(id)player stateDidChange:(id)state;
@end
@implementation _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation
- (void)player:(id)player stateDidChange:(id)state {}
@end
void SGLogRemember(NSString *line) {}
void SGRequireClasses(NSArray<NSString *> *names) {}

@interface _TtC19MainUI_TabBarUIImpl15MainUIContainer : UIViewController
@property (nonatomic) NSInteger nowPlayingUIMode;
@end
static int sSets;
@implementation _TtC19MainUI_TabBarUIImpl15MainUIContainer
- (instancetype)init {
    if ((self = [super initWithNibName:nil bundle:nil])) _nowPlayingUIMode = 1;
    return self;
}
- (void)viewDidAppear:(BOOL)animated {}
- (void)setNowPlayingUIMode:(NSInteger)mode {
    _nowPlayingUIMode = mode;
    sSets++;
}
@end

// The core's report, restored songs being paused ones.
static void report(BOOL loaded, NSDictionary *metadata) {
    SPTPlayerState *state = [SPTPlayerState new];
    state.isPlaying = state.isPaused = loaded;
    if (metadata) {
        state.track = [SPTPlayerTrack new];
        state.track.URI = @"spotify:track:1";
        state.track.metadata = metadata;
    }
    static _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation *platform;
    if (!platform) platform = [_TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation new];
    [platform player:nil stateDidChange:state];
}

static int sFailed;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) sFailed = 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *launch = @(argv[1]);
        NSDictionary *song = @{@"title": @"t"};
        _TtC19MainUI_TabBarUIImpl15MainUIContainer *screen = [_TtC19MainUI_TabBarUIImpl15MainUIContainer new];
        if ([launch isEqual:@"song-first"]) {
            report(NO, nil);
            report(YES, song);
            check(screen.nowPlayingUIMode == 1, @"song first: nothing is asked before the main screen is up");
            [screen viewDidAppear:NO];
            check(screen.nowPlayingUIMode == 0 && sSets == 1, @"song first: the bar comes with the main screen");
        } else if ([launch isEqual:@"screen-first"]) {
            [screen viewDidAppear:NO];
            check(screen.nowPlayingUIMode == 1, @"screen first: no empty bar");
            report(YES, song);
            check(screen.nowPlayingUIMode == 0, @"screen first: the bar comes with the song");
        } else if ([launch isEqual:@"details-late"]) {
            [screen viewDidAppear:NO];
            report(YES, @{});
            check(screen.nowPlayingUIMode == 1, @"a track with nothing known of it: no bar yet");
            report(YES, song);
            check(screen.nowPlayingUIMode == 0, @"its details came: the bar");
        } else if ([launch isEqual:@"nothing-played"]) {
            [screen viewDidAppear:NO];
            report(NO, nil);
            report(NO, song);
            check(screen.nowPlayingUIMode == 1 && !sSets, @"nothing loaded in the player: no bar");
        } else if ([launch isEqual:@"spotify-first"]) {
            [screen viewDidAppear:NO];
            screen.nowPlayingUIMode = 1;
            report(YES, song);
            check(screen.nowPlayingUIMode == 1 && sSets == 1, @"Spotify set the mode itself: it is left to Spotify");
        } else if ([launch isEqual:@"already-shown"]) {
            [screen setValue:@0 forKey:@"_nowPlayingUIMode"];
            sSets = 0;
            report(YES, song);
            [screen viewDidAppear:NO];
            check(!sSets, @"a bar that is there is not asked for again");
        } else {
            report(YES, song);
            [screen viewDidAppear:NO];
            screen.nowPlayingUIMode = 1;   // signed out, or Spotify puts it away
            report(YES, @{@"title": @"u"});
            [screen viewDidAppear:NO];
            _TtC19MainUI_TabBarUIImpl15MainUIContainer *next = [_TtC19MainUI_TabBarUIImpl15MainUIContainer new];
            [next viewDidAppear:NO];
            check(screen.nowPlayingUIMode == 1 && next.nowPlayingUIMode == 1, @"later in the launch, and after another sign-in: Spotify's own");
        }
    }
    return sFailed;
}
