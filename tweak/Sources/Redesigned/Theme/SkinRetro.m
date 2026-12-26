#import "SkinRetro.h"
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Player/Player.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

static NSString *const kShuffleControl = @"Components.UI.ShuffleButton";
static NSString *const kRepeatControl = @"Nowplaying-RepeatButton";
// The volume row is drawn at this share of its size, so its knob and track suit a skin's.
static const CGFloat kVolumeShare = 0.6;

@implementation SGRSkinRetro {
    UIImageView *_page;
    NSArray<NSNumber *> *_kinds;
    NSString *_kindKey;
    CGSize _knobSize;
    void (^_knobArt)(CGContextRef);
    CGFloat _knobUnit;
    BOOL _rolling;
}

- (void)build {
    self.backgroundColor = UIColor.blackColor;
    _page = [UIImageView new];
    _art = [UIImageView new];
    _art.contentMode = UIViewContentModeScaleAspectFill;
    _art.clipsToBounds = YES;
    _vis = [SGRSkinVis new];
    [self insertSubview:_page atIndex:0];
    [self insertSubview:_vis atIndex:1];
    [self insertSubview:_art atIndex:2];
    _shuffle = [self spot:SGL(@"Shuffle") tap:^(SGRSkinRetro *skin) { [skin fire:kShuffleControl]; }];
    _repeat = [self spot:SGL(@"Repeat") tap:^(SGRSkinRetro *skin) { [skin fire:kRepeatControl]; }];
}

+ (Class)labelClass { return SGRSlidingLabel.class; }
- (void)fitLines {}   // a long line scrolls (SGRSlidingLabel) at its own size
- (BOOL)isLight { return NO; }
- (void (^)(CGContextRef))page { return ^(CGContextRef context) {}; }
- (void)showFaces {}

- (void)place {
    [self readModes];
    CGFloat unit = self.unit;
    CGSize size = CGSizeMake(SGRSkinPage, self.bounds.size.height / unit);
    _page.frame = self.bounds;
    static char kPage;
    NSString *key = [NSString stringWithFormat:@"retro %@ %@ %.1f %d %d %ld %d", self.class, NSStringFromCGSize(self.bounds.size), self.top, _maximized, _volume != nil, (long)_pick, self.lyrics.enabled];
    void (^draw)(CGContextRef) = [self page];
    __weak SGRSkinRetro *weakSelf = self;
    SGRSkinDraw(self, &kPage, key, ^UIImage *{ return SGRArtImage(size, unit, draw); }, ^(UIImage *image) {
        SGRSkinRetro *skin = weakSelf;
        if (skin) skin->_page.image = image;
    });
    if (_knobArt && _knobUnit != unit) {
        _knobUnit = unit;
        CALayer *knob = self.progress.knob;
        knob.bounds = CGRectMake(0, 0, _knobSize.width * unit, _knobSize.height * unit);
        knob.contentsScale = self.traitCollection.displayScale;
        knob.contents = (id)[self face:_knobSize draw:_knobArt].CGImage;
    }
    for (UILabel *line in self.lines) ((SGRSlidingLabel *)line).hurried = YES;
    [self holdText];
    [self showFaces];
    _fullScreen.accessibilityTraits = UIAccessibilityTraitButton | (_maximized ? UIAccessibilityTraitSelected : 0);
}

- (void)unspoken:(NSArray<UIView *> *)twins {
    for (UIView *twin in twins) twin.isAccessibilityElement = NO;
}

- (CGFloat)lyricsAlpha { return self.lyrics.enabled ? 1 : 0.4; }

- (void)showCover:(BOOL)animated {
    [self put:_art image:self.cover animated:animated];
}

- (void)setMoving:(BOOL)moving {
    _vis.moving = moving && !_vis.hidden;
    _rolling = moving;
    [self holdText];
}

// A long title rests after two turns, and the player opened again shows it once more.
- (void)setShowing:(BOOL)showing {
    BOOL opened = showing && !self.showing;
    [super setShowing:showing];
    if (!opened) return;
    for (UIView *view in self.subviews) if ([view isKindOfClass:SGRSlidingLabel.class]) [(SGRSlidingLabel *)view scrollAgain];
}

// Long text stands still while nothing else moves, the song paused among the reasons.
- (void)holdText {
    for (UIView *view in self.subviews) {
        if ([view isKindOfClass:SGRSlidingLabel.class]) ((SGRSlidingLabel *)view).held = !_rolling;
    }
}

#pragma mark - state

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [super playerStateDidChange:state];
    if (self.window) [self readModes];
}

// A change of repeat is not among what -playerStateDidChange: is told of, so the reports are read too.
- (void)playerStateDidReport:(SPTPlayerState *)state {
    [super playerStateDidReport:state];
    if (!self.window) return;
    SPTPlayerOptions *options = SGPlayerState().options;
    BOOL one = options.repeatingTrack;
    if (options.shufflingContext != _shuffling || (one || options.repeatingContext) != _repeating || one != _repeatingOne) [self readModes];
    else [self dimRefused];
}

// Where Spotify takes no shuffle or repeat (a radio, some searches) it dims its own buttons, and so does the style.
- (void)dimRefused {
    if (!self.spotify) return;
    NSArray<SGRSkinButton *> *buttons = @[_shuffle, _repeat];
    NSArray<NSString *> *controls = @[kShuffleControl, kRepeatControl];
    for (NSUInteger i = 0; i < 2; i++) {
        UIView *control = self.spotify(controls[i]);
        BOOL refused = control && control.alpha < 0.9;
        if (!control || buttons[i].enabled == !refused) continue;
        // A style that keeps these off screen has them at no alpha.
        BOOL off = buttons[i].alpha == 0;
        buttons[i].enabled = !refused;
        if (off) buttons[i].alpha = 0;
    }
}

// Shuffle and repeat are there where Spotify's own are, and under the switches that hide those.
- (void)readModes {
    SPTPlayerOptions *options = SGPlayerState().options;
    BOOL shuffling = options.shufflingContext, one = options.repeatingTrack, repeating = one || options.repeatingContext;
    UIView *shuffle = self.spotify ? self.spotify(kShuffleControl) : nil, *repeat = self.spotify ? self.spotify(kRepeatControl) : nil;
    _shuffle.hidden = !shuffle || SGHidden(SGRKeyPlayerHideShuffle);
    _repeat.hidden = !repeat || SGHidden(SGRKeyPlayerHideRepeat);
    _shuffle.accessibilityValue = shuffle.accessibilityValue;
    _repeat.accessibilityValue = repeat.accessibilityValue;
    [self dimRefused];
    if (shuffling == _shuffling && repeating == _repeating && one == _repeatingOne) return;
    _shuffling = shuffling;
    _repeating = repeating;
    _repeatingOne = one;
    [self showFaces];
}

- (void)showPlaying:(BOOL)playing {
    [super showPlaying:playing];
    [self showFaces];
}

- (void)likeChanged {
    [super likeChanged];
    [self showFaces];
}

- (void)toggleMaximized {
    _maximized = !_maximized;
    SGPlayFeedback(SGFeedbackDetent);
    [self setNeedsLayout];
    [self layoutIfNeeded];
    [self refresh];
}

#pragma mark - parts

- (UIImage *)face:(CGSize)size draw:(void (^)(CGContextRef))draw {
    return self.unit > 0 ? SGRArtImage(size, self.unit, draw) : nil;
}

- (void)bare:(SGRSkinButton *)button {
    button.bare = YES;
    button.pressColor = [UIColor colorWithWhite:1 alpha:0.25];
}

- (SGRSkinButton *)spot:(NSString *)label tap:(void (^)(SGRSkinRetro *))tapped {
    __weak SGRSkinRetro *weakSelf = self;
    SGRSkinButton *spot = [SGRSkinButton buttonWithSymbol:nil label:label onTap:^{
        SGRSkinRetro *skin = weakSelf;
        if (skin) tapped(skin);
    }];
    [self bare:spot];
    [self addSubview:spot];
    return spot;
}

- (UIButton *)menu:(NSString *)label items:(NSArray<UIMenuElement *> *(^)(SGRSkinRetro *))items {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.accessibilityLabel = label;
    __weak SGRSkinRetro *weakSelf = self;
    UIDeferredMenuElement *later = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
        SGRSkinRetro *skin = weakSelf;
        completion(skin ? items(skin) : @[]);
    }];
    button.menu = [UIMenu menuWithChildren:@[later]];
    button.showsMenuAsPrimaryAction = YES;
    button.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self addSubview:button];
    return button;
}

- (UIAction *)item:(NSString *)title on:(BOOL)on tap:(void (^)(SGRSkinRetro *))tapped {
    __weak SGRSkinRetro *weakSelf = self;
    UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *picked) {
        SGRSkinRetro *skin = weakSelf;
        if (skin) tapped(skin);
    }];
    action.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
    return action;
}

- (NSArray<UIMenuElement *> *)visItems:(NSArray<NSString *> *)names {
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        [items addObject:[self item:names[(NSUInteger)i] on:i == _pick tap:^(SGRSkinRetro *skin) { [skin pickVisualization:i]; }]];
    }
    return items;
}

- (NSArray<UIMenuElement *> *)styleItems {
    NSArray<NSString *> *names = @[SGL(@"Standard"), SGL(@"Print"), SGL(@"Record"), SGL(@"Handheld"), SGL(@"Deep water"),
                                   SGL(@"Classic Amp"), SGL(@"Media 9"), SGL(@"Media 11")];
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    NSInteger current = SGRPlayerStylePicked();
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        [items addObject:[self item:names[(NSUInteger)i] on:i == current tap:^(SGRSkinRetro *skin) {
            if (i == SGRPlayerStylePicked()) return;
            SGSetInt(SGRKeyPlayerStyle, i);
            // After the menu has let go of the view this one replaces.
            dispatch_async(dispatch_get_main_queue(), ^{ SGRPlayerSkinFollowStyle(); });
        }]];
    }
    return items;
}

- (void)seekBy:(double)seconds {
    SPTPlayerState *state = SGPlayerState();
    double duration = state.duration;
    if (duration <= 0) return;
    SGKaraokeSeek((NSInteger)(MIN(duration, MAX(0, state.position + seconds)) * 1000));
}

- (void)addVolume:(UIColor *)ink empty:(UIColor *)empty {
    if (!SGRPlayerVolumeOn()) return;
    _volume = SGRPlayerVolumeRowInked(ink, empty);
    [self addSubview:_volume];
}

- (void)placeVolume:(CGRect)rect {
    CGRect frame = [self x:rect.origin.x y:rect.origin.y w:rect.size.width h:rect.size.height];
    _volume.transform = CGAffineTransformMakeScale(kVolumeShare, kVolumeShare);
    _volume.bounds = CGRectMake(0, 0, frame.size.width / kVolumeShare, frame.size.height / kVolumeShare);
    _volume.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
}

- (void)volumeKnob:(CGSize)size draw:(void (^)(CGContextRef))draw {
    if (!_volume || self.unit <= 0) return;
    // At the row's own scale, so it comes out `size` once the row is drawn small.
    SGRPlayerVolumeRowKnob(_volume, SGRArtImage(size, self.unit / kVolumeShare, draw));
}

- (void)volumeBar:(CGSize)size full:(void (^)(CGContextRef))full empty:(void (^)(CGContextRef))empty {
    if (!_volume || self.unit <= 0) return;
    CGFloat unit = self.unit / kVolumeShare;
    SGRPlayerVolumeRowBar(_volume, size.height * unit, SGRArtImage(size, unit, full), SGRArtImage(size, unit, empty));
}

- (void)progressX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w knob:(CGSize)size draw:(void (^)(CGContextRef))draw {
    SGRSkinProgress *progress = self.progress;
    _knobSize = size;
    _knobArt = [draw copy];
    CGFloat share = size.width / 2 / (w + size.width);
    progress.point = ^CGPoint(CGFloat at, CGRect bounds) {
        CGFloat inset = bounds.size.width * share;
        return CGPointMake(inset + at * (bounds.size.width - 2 * inset), CGRectGetMidY(bounds));
    };
    // The groove is `w` wide; the knob overhangs its ends by half of itself.
    [self put:progress x:x + w / 2 y:y w:w + size.width h:MAX(30, size.height)];
}

#pragma mark - the visualization

- (void)visualizations:(NSArray<NSNumber *> *)kinds key:(NSString *)key {
    _kinds = kinds;
    _kindKey = key;
    NSInteger pick = SGInt(key, 0);
    _pick = pick >= 0 && pick < (NSInteger)kinds.count ? pick : 0;
    [self showPick];
}

// A kind under zero is the cover in the visualization's place.
- (void)showPick {
    NSInteger kind = _kinds[(NSUInteger)_pick].integerValue;
    _vis.hidden = kind < 0;
    if (kind >= 0) _vis.kind = (SGRVisKind)kind;
}

- (void)pickVisualization:(NSInteger)index {
    NSInteger count = (NSInteger)_kinds.count;
    NSInteger pick = (index % count + count) % count;
    if (pick == _pick) return;
    _pick = pick;
    SGSetInt(_kindKey, pick);
    [self showPick];
    SGPlayFeedback(SGFeedbackDetent);
    [self setNeedsLayout];
    [self layoutIfNeeded];
    _vis.moving = self.moves && !_vis.hidden;   // one that has just come back from the cover
}
@end
