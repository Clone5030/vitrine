// The mini player's cover moves once as another album starts to play, where Apple Music has an animated cover for it (Mod
// Settings > Albums, "Animated mini player cover"). An album gets one pass, whatever becomes of it: the next song of the
// same album has the same cover, so nothing plays. In the minimized tab bar's row, and with the player open, the cover
// holds still, and an album that starts then has had its pass. One that starts paused, as at launch, has it on Play.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRMovingCover.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Player/PlayerState.h"
#import "NowPlayingBar.h"

// The new cover stands this long before anything is asked for, so songs skipped through ask for nothing.
static const NSTimeInterval kStands = 1;
static const NSTimeInterval kNewSong = 0.2, kMinimizing = 0.15;

@interface SGRBarMotion : NSObject <SGPlayerStateObserver>
@end

@implementation SGRBarMotion {
    NSString *_uri, *_artist, *_album;   // the last album played, and who made the song it began with
    BOOL _owed;                   // its pass is still to come
    BOOL _standing;               // kStands runs
    BOOL _nameless;               // the song playing has no album yet
    NSUInteger _items;            // counts what the cover stood for, so an album skipped past is told from this one
    __weak SGRMovingCover *_cover;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self read:state];
}

// A skip can report the track before its metadata, and what comes with that alone is no change.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    if (_nameless) [self read:state];
}

- (void)read:(SPTPlayerState *)state {
    if (!SGEnabled(SGRKeyBarMotion)) return;
    SPTPlayerTrack *track = state.track;
    BOOL song = [SGURIString(track.URI) hasPrefix:@"spotify:track:"];
    NSDictionary *metadata = song && [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    NSString *album = metadata[@"album_title"], *uri = metadata[@"album_uri"];
    BOOL named = album.length && uri.length;
    _nameless = song && !named;
    if (!named) {
        // An ad or an episode between two songs of an album, or a song not named yet: the album had its pass all the same.
        [self stop];
        return;
    }
    // By its address: its songs can name different artists, and another album can have its name.
    if (![uri isEqualToString:_uri]) {
        _uri = uri;
        _artist = track.artistName;
        _album = album;
        _owed = YES;
        [self stop];
    }
    // Paused, it would stay on one frame for as long as the pause lasts.
    if (state.isPaused) [_cover leaveOver:kNewSong];
    else if (_owed && !_standing) [self stand];
}

- (void)stop {
    _standing = NO;
    _items++;
    [_cover leaveOver:kNewSong];
}

- (void)stand {
    _standing = YES;
    NSUInteger items = _items;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStands * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (items != self->_items) return;
        self->_standing = NO;
        if (SGPlayerState().isPaused) return;
        self->_owed = NO;
        if (![self mayPlay]) return;
        SGMotionSmallCover(self->_artist, self->_album, ^(NSURL *file, BOOL answered) {
            if (!file || items != self->_items || SGPlayerState().isPaused || ![self mayPlay]) return;
            self->_cover = [SGRMovingCover play:file over:SGRNowPlayingArtworkView()];
            SGLog(@"now playing bar: the animated cover plays once");
        });
    });
}

- (BOOL)mayPlay {
    return SGEnabled(SGRKeyBarMotion) && SGMotionAppleMusicOn() && !SGRTabBarMinimized()
        && [SGRMovingCover mayPlayIn:SGRNowPlayingArtworkView()];
}

- (void)barStyled {
    if (_cover && SGRTabBarMinimized()) [_cover leaveOver:kMinimizing];
}

@end

static SGRBarMotion *sg_motion;

void SGRBarMotionStart(void) {
    sg_motion = [SGRBarMotion new];
    SGAddPlayerStateObserver(sg_motion);
}

void SGRBarMotionBarStyled(void) {
    [sg_motion barStyled];
}
