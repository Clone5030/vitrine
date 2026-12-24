// The sizes are those of Spotify 9.2.10's Liked Songs rows and now playing bar, in points, and fixed: it is a picture
// of the app, not text of the page.
#import "SGFontPreview.h"
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Headers/SPTPlayer.h"
#import "Core/SGViewTree.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/ListeningStats/SGPlayLog.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGLastTrack.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"

static const CGFloat kTop = 12, kHeading = 30, kEnd = 8, kSide = 12, kCover = 48, kCoverGap = 12;

// Spotify's device button: a screen with a speaker in front of it. SF Symbols has no such glyph.
static UIImage *devicesGlyph(void) {
    return [[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(23, 21)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.whiteColor set];
        UIBezierPath *screen = [UIBezierPath bezierPath];
        [screen moveToPoint:CGPointMake(10, 2)];
        [screen addLineToPoint:CGPointMake(2, 2)];
        [screen addLineToPoint:CGPointMake(2, 14)];
        [screen addLineToPoint:CGPointMake(8, 14)];
        screen.lineWidth = 2;
        [screen stroke];
        UIRectFill(CGRectMake(5, 17, 3, 3));
        UIBezierPath *speaker = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(12, 2, 10, 18) cornerRadius:1.5];
        speaker.lineWidth = 2;
        [speaker stroke];
        UIBezierPath *cone = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(14.5, 11.5, 5, 5)];
        cone.lineWidth = 1.6;
        [cone stroke];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(15.8, 5.3, 2.4, 2.4)] fill];
    }] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// The cover's mean color, darkened as far as Spotify darkens it behind the bar.
static UIColor *barColor(UIImage *cover) {
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (context && cover.CGImage) CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), cover.CGImage);
    if (context) CGContextRelease(context);
    UIColor *mean = [UIColor colorWithRed:pixel[0] / 255.0 green:pixel[1] / 255.0 blue:pixel[2] / 255.0 alpha:1];
    CGFloat hue = 0, saturation = 0, brightness = 0, alpha = 0;
    [mean getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha];
    return [UIColor colorWithHue:hue saturation:MIN(saturation, 0.6) brightness:0.23 alpha:1];
}

// The color the native bar on screen has now, which is Spotify's own pick for the current song.
static UIColor *liveBarColor(UIView *view) {
    if ([view.accessibilityIdentifier isEqualToString:@"SPTNowPlayingBar"]) return view.backgroundColor;
    for (UIView *sub in view.subviews) {
        UIColor *color = liveBarColor(sub);
        if (color) return color;
    }
    return nil;
}

@interface SGFontPreviewSong : NSObject
@property (nonatomic, copy) NSString *uri, *title, *artist;
@property (nonatomic, strong) UIImage *cover;
@end
@implementation SGFontPreviewSong
+ (instancetype)song:(NSString *)uri title:(NSString *)title artist:(NSString *)artist {
    SGFontPreviewSong *song = [self new];
    song.uri = uri;
    song.title = title;
    song.artist = artist;
    return song;
}
@end

// The covers of earlier songs, by URI. The play log has no picture, so Spotify's public embed answers it.
static void coverOf(NSString *uri, void (^done)(UIImage *cover)) {
    static NSCache<NSString *, UIImage *> *kept;
    if (!kept) kept = [NSCache new];
    UIImage *known = [kept objectForKey:uri];
    if (known || ![uri hasPrefix:@"spotify:track:"]) {
        done(known);
        return;
    }
    NSURL *ask = [NSURL URLWithString:[@"https://open.spotify.com/oembed?url=" stringByAppendingString:uri]];
    [[NSURLSession.sharedSession dataTaskWithURL:ask completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *picture = [json isKindOfClass:NSDictionary.class] ? json[@"thumbnail_url"] : nil;
        NSData *bytes = [picture isKindOfClass:NSString.class] ? [NSData dataWithContentsOfURL:[NSURL URLWithString:picture]] : nil;
        UIImage *cover = bytes ? [[UIImage imageWithData:bytes] imageByPreparingForDisplay] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cover) [kept setObject:cover forKey:uri];
            done(cover);
        });
    }] resume];
}

// Every artist, as Spotify's rows and bar name them: the metadata has one field for each past the first.
static NSString *artistsOf(SPTPlayerTrack *track, NSString *first) {
    NSDictionary *metadata = [track respondsToSelector:@selector(metadata)] && [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:first ?: @""];
    for (NSUInteger i = 1;; i++) {
        NSString *name = metadata[[NSString stringWithFormat:@"artist_name:%lu", (unsigned long)i]];
        if (![name isKindOfClass:NSString.class] || !name.length) break;
        [names addObject:name];
    }
    return [names componentsJoinedByString:@", "];
}

@interface SGFontPreview () <SGPlayerStateObserver>
@end

@implementation SGFontPreview {
    BOOL _redesigned;
    UILabel *_heading, *_first, *_firstArtist, *_second, *_secondArtist, *_playing, *_playingArtist;
    UIImageView *_firstCover, *_secondCover, *_playingCover, *_firstMore, *_secondMore, *_devices, *_play, *_next;
    UIView *_bar, *_track, *_fill;
    NSString *_shownURI;   // of the current song drawn, so a late cover is dropped
    UIFont *(^_make)(CGFloat size, BOOL bold);
    CGFloat _progress;
}

- (UILabel *)line:(UIColor *)color in:(UIView *)view {
    UILabel *label = [UILabel new];
    label.textColor = color;
    [view addSubview:label];
    return label;
}

- (UIImageView *)picture:(UIView *)view image:(UIImage *)image color:(UIColor *)color {
    UIImageView *picture = [[UIImageView alloc] initWithImage:image];
    picture.tintColor = color;
    picture.contentMode = color ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
    picture.clipsToBounds = !color;
    [view addSubview:picture];
    return picture;
}

- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _redesigned = SGRedesignedUIStored();
    self.backgroundColor = _redesigned ? UIColor.blackColor : SGColorRGB(0x121212);
    self.layer.cornerRadius = 18;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;   // the card under the finger names the font
    UIColor *white = UIColor.whiteColor, *grey = [UIColor colorWithWhite:1 alpha:0.7];
    _heading = [self line:white in:self];
    _heading.text = SGL(@"Recently played");
    _firstCover = [self picture:self image:nil color:nil];
    _first = [self line:white in:self];
    _firstArtist = [self line:grey in:self];
    _firstMore = [self picture:self image:[UIImage systemImageNamed:@"ellipsis"] color:grey];
    _secondCover = [self picture:self image:nil color:nil];
    _second = [self line:white in:self];
    _secondArtist = [self line:grey in:self];
    _secondMore = [self picture:self image:[UIImage systemImageNamed:@"ellipsis"] color:grey];

    UIView *content;
    if (_redesigned) {
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:SGGlassEffect()];
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _bar = glass;
        content = glass.contentView;
    } else {
        _bar = content = [UIView new];
    }
    _bar.clipsToBounds = YES;
    [self addSubview:_bar];
    _playingCover = [self picture:content image:nil color:nil];
    _playing = [self line:white in:content];
    _playingArtist = [self line:grey in:content];
    _devices = [self picture:content image:devicesGlyph() color:white];
    _play = [self picture:content image:[UIImage systemImageNamed:@"play.fill"] color:white];
    _next = [self picture:content image:[UIImage systemImageNamed:@"forward.fill"] color:white];
    _track = [UIView new];
    _track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    _fill = [UIView new];
    _fill.backgroundColor = white;
    [_track addSubview:_fill];
    [content addSubview:_track];

    // Nothing is read until the card is on screen: the settings search builds this page too, to index it.
    SGAddPlayerStateObserver(self);
    return self;
}

#pragma mark - the songs

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (self.window) [self reload:NO];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self reload:YES];
}

// The song heard before the current one comes from the whole listening log, so only when the song is another one or the
// card has just come on screen; a pause or a resume leaves it, and its cover, as they are.
- (void)reload:(BOOL)appeared {
    SGShownTrack *now = SGShownTrackNow();
    SPTPlayerState *state = SGPlayerState();
    BOOL playing = now.current && !state.isPaused;
    _progress = now.current && state.duration > 0 ? MIN(1, MAX(0, state.position / state.duration)) : 0;
    _play.image = [UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"];
    _first.textColor = !now || now.current ? SGAccentMark() : UIColor.whiteColor;

    UIImage *none = SGPlaceholderArtwork(SGGreen());
    SGFontPreviewSong *current = now ? [SGFontPreviewSong song:now.uri title:now.title artist:now.current ? artistsOf(state.track, now.artist) : now.artist]
                                     : [SGFontPreviewSong song:@"" title:@"Midnight Drive" artist:@"Nova Harbor"];
    BOOL same = [current.uri isEqualToString:_shownURI];
    _shownURI = current.uri;
    _first.text = _playing.text = current.title;
    _firstArtist.text = _playingArtist.text = current.artist;
    if (!same) {
        _firstCover.image = _playingCover.image = none;
        [self colorBar:none];
    }
    __weak SGFontPreview *weakSelf = self;
    NSString *uri = current.uri;
    if (now) SGShownTrackArtwork(now, ^(UIImage *image) { [weakSelf showCurrent:image of:uri]; });
    if (!same) [self showSecond:[SGFontPreviewSong song:@"" title:@"Paper Planes at Dawn" artist:@"The Quiet Rooms"]];
    if (!same || appeared) [self readSecond:current];
    [self setNeedsLayout];
}

- (void)readSecond:(SGFontPreviewSong *)current {
    __weak SGFontPreview *weakSelf = self;
    // After this pass: the recorder observes the player too, and may put the song that just ended in the log later in it.
    dispatch_async(dispatch_get_main_queue(), ^{
        [SGListeningLog() read:^(NSArray<SGPlay *> *plays) {
            SGPlay *latest = nil;
            for (SGPlay *play in plays) {
                if (play.title.length && play.end > latest.end && ![play.uri isEqualToString:current.uri] && ![play.title isEqualToString:current.title]) latest = play;
            }
            SGFontPreview *preview = weakSelf;   // nil once the page has closed, as below
            if (preview && latest && [preview->_shownURI isEqualToString:current.uri]) [preview showSecond:[SGFontPreviewSong song:latest.uri title:latest.title artist:latest.artist]];
        }];
    });
}

- (void)showCurrent:(UIImage *)cover of:(NSString *)uri {
    if (!cover || ![uri isEqualToString:_shownURI]) return;
    _firstCover.image = _playingCover.image = cover;
    [self colorBar:cover];
}

- (void)showSecond:(SGFontPreviewSong *)song {
    BOOL same = [song.title isEqualToString:_second.text];
    _second.text = song.title;
    _secondArtist.text = song.artist;
    if (!same) _secondCover.image = SGPlaceholderArtwork(SGGreen());
    if (!song.uri.length) return;
    __weak SGFontPreview *weakSelf = self;
    coverOf(song.uri, ^(UIImage *cover) {
        SGFontPreview *preview = weakSelf;
        if (preview && cover && [preview->_second.text isEqualToString:song.title]) preview->_secondCover.image = cover;
    });
}

- (void)colorBar:(UIImage *)cover {
    if (_redesigned) return;
    UIColor *live = !SGRedesignedUI() && self.window ? liveBarColor(self.window) : nil;
    _bar.backgroundColor = live ?: barColor(cover);
}

#pragma mark - the font and the layout

- (void)showFont:(UIFont *(^)(CGFloat size, BOOL bold))make {
    _heading.font = make(_redesigned ? 22 : 20, YES);
    _first.font = _second.font = make(_redesigned ? 17 : 16, NO);
    _firstArtist.font = _secondArtist.font = make(13, NO);
    _playing.font = _redesigned ? make(15, YES) : make(13, NO);
    _playingArtist.font = make(13, NO);
}

- (BOOL)compact {
    return _redesigned && SGRIsBarCompact(self.window);
}

- (CGFloat)rowHeight { return _redesigned ? 56 : 64; }
- (CGFloat)barHeight { return self.compact ? 48 : 56; }

- (CGSize)sizeThatFits:(CGSize)size {
    return CGSizeMake(size.width, kTop + kHeading + 2 * self.rowHeight + kEnd + self.barHeight + kEnd);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, row = self.rowHeight, height = self.barHeight;
    _heading.frame = CGRectMake(kSide, kTop - 2, width - 2 * kSide, kHeading);
    CGFloat y = kTop + kHeading, text = kSide + kCover + kCoverGap, room = width - text - 44;
    NSArray<NSArray<UIView *> *> *rows = @[@[_firstCover, _first, _firstArtist, _firstMore], @[_secondCover, _second, _secondArtist, _secondMore]];
    for (NSArray<UIView *> *views in rows) {
        views[0].frame = CGRectMake(kSide, y + (row - kCover) / 2, kCover, kCover);
        views[0].layer.cornerRadius = _redesigned ? 6 : 4;
        views[1].frame = CGRectMake(text, y + row / 2 - 20, room, 21);
        views[2].frame = CGRectMake(text, y + row / 2 + 2, room, 18);
        views[3].frame = CGRectMake(width - kSide - 18, y + row / 2 - 9, 18, 18);
        y += row;
    }

    // The bar's own insets: 8 pt from the screen's edges natively, the glass capsule's in the redesign.
    _bar.frame = CGRectMake(8, y + kEnd, width - 16, height);
    CGFloat across = _bar.bounds.size.width, cover, x;
    BOOL slim = SGRBarSlim(self.window), next = _redesigned && SGFlag(SGRKeyBarNextButton, slim);
    if (_redesigned) {
        BOOL circle = SGInt(SGRKeyBarArtworkShape, slim ? SGRBarArtworkShapeRoundedSquare : SGRBarArtworkShapeCircle) == SGRBarArtworkShapeCircle;
        cover = self.compact ? 32 : circle ? 40 : 34;
        x = circle && !self.compact ? 8 : 14;
        _playingCover.layer.cornerRadius = circle ? cover / 2 : 6.5;
        _bar.layer.cornerRadius = height / 2;
    } else {
        cover = 40;
        x = 8;
        _playingCover.layer.cornerRadius = 4;
        _bar.layer.cornerRadius = 8;
    }
    _playingCover.frame = CGRectMake(x, (height - cover) / 2, cover, cover);
    CGFloat end = across - (_redesigned ? 22 : 16);
    _next.hidden = !next;
    if (next) {
        _next.frame = CGRectMake(end - 22, height / 2 - 9, 22, 18);
        end -= 44;
    }
    _play.frame = CGRectMake(end - 18, height / 2 - 9, 18, 18);
    _devices.frame = CGRectMake(end - 67, height / 2 - 10.5, 23, 21);
    CGFloat from = x + cover + 8, wide = CGRectGetMinX(_devices.frame) - 12 - from;
    _playing.frame = CGRectMake(from, height / 2 - 18, wide, 18);
    _playingArtist.frame = CGRectMake(from, height / 2, wide, 18);
    _track.hidden = _redesigned && !SGEnabled(SGRKeyBarProgress);
    CGFloat inset = _redesigned ? 24 : 8;
    _track.frame = CGRectMake(inset, height - (_redesigned ? 4 : 2), across - 2 * inset, 2);
    _fill.frame = CGRectMake(0, 0, _track.bounds.size.width * _progress, 2);

    if (self.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft) return;
    for (UIView *parent in @[self, _playingCover.superview]) {
        for (UIView *view in parent.subviews) {
            CGRect frame = view.frame;
            frame.origin.x = parent.bounds.size.width - CGRectGetMaxX(frame);
            view.frame = frame;
        }
    }
}

@end
