// Spotify's "rate the app" prompt, never shown. The prompt is Spotify's own (AppRating_RateMeImpl), not a StoreKit
// review request: its service's -load builds the SPTRateMeController that decides when to ask, and does nothing else,
// so without it there is nobody to ask. Read from 9.2.10's binary.
#import "Core/SGCore.h"

%hook _TtC20AppRating_RateMeImpl30SPTRateMeServiceImplementation
- (void)load {
    SGLog(@"rating prompt: Spotify's controller not started");
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC20AppRating_RateMeImpl30SPTRateMeServiceImplementation"]);
}
