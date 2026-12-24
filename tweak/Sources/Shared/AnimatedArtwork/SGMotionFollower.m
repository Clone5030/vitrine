// SGMotionFollower (AnimatedArtwork.h): one track's walk of the sources at a time, for the lock screen
// (LockScreenMotion.x) and the redesign's player (Redesigned/Player/PlayerMotion.x) alike.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "AnimatedArtwork.h"
#import "SGMotionClip.h"

@interface SGMotionFollower () <SGPlayerStateObserver>
@end

@implementation SGMotionFollower {
    BOOL (^_begin)(NSString *, SPTPlayerState *);
    void (^_found)(NSString *, NSURL *);
    NSString *_track;    // the URI walked last
    BOOL _walked;        // whether `begin` let it be walked
    NSURL *_canvas;      // the Canvas its metadata named as the walk began, nil for none
    NSString *_source;   // where the clip found came from, nil for none or not found yet
    NSUInteger _walk;    // counts the walks, so an overtaken one is told from the newest
    NSString *_ahead;    // the next track whose clip was fetched ahead
}

- (instancetype)initWithBegin:(BOOL (^)(NSString *, SPTPlayerState *))begin found:(void (^)(NSString *, NSURL *))found {
    if (!(self = [super init])) return nil;
    _begin = [begin copy];
    _found = [found copy];
    SGAddPlayerStateObserver(self);
    __weak SGMotionFollower *weakSelf = self;
    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) { [weakSelf askService]; });
    return self;
}

// The headers are there now: the Canvas a walk begun before them could not ask the service for.
- (void)askService {
    if (!_walked || _canvas || !SGMotionCanvasOutranks(SGMotionSourceOrder(), _source)) return;
    NSString *uri = _track;
    __weak SGMotionFollower *weakSelf = self;
    SGMotionServiceCanvas(uri, ^(NSURL *canvas) {
        SGMotionFollower *follower = weakSelf;
        SPTPlayerState *state = SGPlayerState();
        if (!canvas || !follower || follower->_canvas || ![uri isEqualToString:follower->_track]
            || ![uri isEqualToString:SGURIString(state.track.URI)] || [follower->_source isEqualToString:@"canvas"]) return;
        SGLog(@"motion: the Canvas of %@ asked for once Spotify's first request was seen", uri);
        [follower walk:state uri:uri canvas:canvas];
    });
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSString *uri = SGURIString(state.track.URI);
    if (!uri) return;
    NSURL *canvas = SGMotionCanvasIn(state.track.metadata);
    if ([uri isEqualToString:_track]) {
        if (!_walked || _canvas || !canvas || !SGMotionCanvasOutranks(SGMotionSourceOrder(), _source)) return;
        SGLog(@"motion: the Canvas of %@ came after the track, asked again", uri);
    }
    [self walk:state uri:uri canvas:canvas];
}

- (void)walk:(SPTPlayerState *)state uri:(NSString *)uri canvas:(NSURL *)canvas {
    _track = uri;
    _canvas = canvas;
    _source = nil;
    NSUInteger walk = ++_walk;
    _walked = _begin(uri, state);
    if (!_walked) return;
    NSDictionary *metadata = [state.track.metadata isKindOfClass:NSDictionary.class] ? state.track.metadata : nil;
    __weak SGMotionFollower *weakSelf = self;
    __block BOOL ended = NO;
    SGMotionClipFor(uri, canvas, state.track.artistName, metadata[@"album_title"], SGMotionTall, SGMotionPixels(), NO, ^(NSURL *file, NSString *source) {
        ended = YES;
        SGMotionFollower *follower = weakSelf;
        if (!follower || walk != follower->_walk) return;
        follower->_source = source;
        SGMotionHold(follower, file);
        follower->_found(uri, file);
        [follower fetchAhead];
    });
    if (!ended && _waiting) _waiting(uri);
}

// The next track's clip, fetched into the store once, so a skip finds it there. Not in Low Power Mode, nor over cellular
// or a personal hotspot, which the store sees to: the skip then downloads it, and the plain cover shows until it lands. Every found clip asks again, so no
// observer is needed for the mode ending.
- (void)fetchAhead {
    if (NSProcessInfo.processInfo.lowPowerModeEnabled) return;
    SPTPlayerState *state = SGPlayerState();
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    id next = [future isKindOfClass:NSArray.class] ? [(NSArray *)future firstObject] : nil;
    if (![next isKindOfClass:objc_getClass("SPTPlayerTrack")]) return;
    SPTPlayerTrack *track = next;
    NSString *uri = SGURIString(track.URI);
    if (!uri || [uri isEqualToString:_track] || [uri isEqualToString:_ahead]) return;
    _ahead = uri;
    __weak SGMotionFollower *weakSelf = self;
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    SGMotionClipFor(uri, SGMotionCanvasIn(metadata), track.artistName, metadata[@"album_title"], SGMotionTall, SGMotionPixels(), YES,
                    ^(NSURL *file, NSString *source) {
        SGLog(@"motion: the next track's clip fetched ahead: %@", file ? source : @"nothing kept");
        SGMotionFollower *follower = weakSelf;
        if (follower.fetchedAhead && [uri isEqualToString:follower->_ahead]) follower.fetchedAhead(uri, file);
    });
}

- (void)restart {
    _track = nil;
    _walk++;
    SPTPlayerState *state = SGPlayerState();
    if (state) [self playerStateDidChange:state];
}

@end
