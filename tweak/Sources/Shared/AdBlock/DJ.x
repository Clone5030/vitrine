// The DJ under Spoof Premium: Spotify offers it only where its playlist (spotify:playlist:37i9dQZF1EYkqdzj48dyYq)
// loads, which the checker below tries first. Answering yes gives the full DJ, requests included. Spotify's server
// can still refuse the playlist (404 for a Free account, simulator 2026-12-21, 9.2.10). Nothing plays then, and
// Spotify's own "DJ is not available in your country" is the only sign of it, so that dialog is left alone.
#import "Core/SGCore.h"
#import "AdBlock.h"

%hook _TtC16Endless_AIDJImpl26AIDJEligibilityCheckerImpl
- (void)isEligibleForDJWithCompletion:(void (^)(BOOL))completion {
    if (completion) completion(YES);
}
%end

%ctor {
    if (!SGHidden(SGKeyFakePremium)) return;
    %init;
    SGRequireClasses(@[@"_TtC16Endless_AIDJImpl26AIDJEligibilityCheckerImpl"]);
}
