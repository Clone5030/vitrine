// What ListeningStats.x takes from Shared/Player/PlayerState.x and Spotify: the observer is kept so main.m can
// report states to it, and the player's classes are plain objects main.m fills through KVC.
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/SpotifyMetadata/SpotifyMetadata.h"

@implementation SPTPlayerTrack
@end

@implementation SPTPlayerState
@end

@implementation SPTPlayerOptions
@end

id<SGPlayerStateObserver> SGHarnessObserver;

void SGAddPlayerStateObserver(id<SGPlayerStateObserver> observer) {
    SGHarnessObserver = observer;
}

SPTPlayerState *SGPlayerState(void) { return nil; }

NSString *SGURIString(id uri) {
    return [uri isKindOfClass:NSString.class] ? uri : nil;
}

NSString *SGLanguageInUse(void) { return @"en"; }
NSLocale *SGLanguageLocale(void) { return [NSLocale localeWithLocaleIdentifier:@"en_US"]; }

// Spotify's server never answers here: what a reply comes to is for the Mac harness, and the asking for Spotify itself.
void SGSpotifyList(NSString *list, void (^done)(NSData *reply, NSInteger status)) { NSLog(@"[harness] asked for the list %@", list); done(nil, 0); }
void SGSpotifyMetadata(NSData *body, void (^done)(NSData *data, NSInteger status, NSError *error)) { done(nil, 0, nil); }

BOOL SGPlaysElsewhere(void) { return NO; }
