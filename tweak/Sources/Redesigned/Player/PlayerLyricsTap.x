// Lyrics as a tap action (Shared/Gestures/TapActions.h): the player opens, and its lyrics once it is up.
// A podcast episode opens its transcript, as the player's own button does.
#import "Core/SGCore.h"
#import "Player.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Player/PlayerEvents.h"

// A player that opens later than this was opened by something else.
static const CFTimeInterval kOpens = 3;
static CFTimeInterval sg_askedAt;

static void showLyrics(void) {
    if (!SGRPlayerLyricsOpen() && !SGRPlayerOpenTranscript()) SGRPlayerToggleLyrics();
}

%ctor {
    if (!SGRedesignedUI()) return;
    SGTapSetLyricsOpener(^{
        if (SGPlayerIsOpen()) return showLyrics();
        if (SGRPlayerOpenTranscript()) return;
        sg_askedAt = CACurrentMediaTime();
        SGOpenSpotifyURI([NSURL URLWithString:@"spotify:now-playing"]);
    });
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!sg_askedAt || !SGPlayerIsOpen()) return;
        BOOL asked = CACurrentMediaTime() - sg_askedAt < kOpens;
        sg_askedAt = 0;
        if (asked) showLyrics();
    }];
}
