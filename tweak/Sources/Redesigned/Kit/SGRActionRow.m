// Both are drawn from what Spotify's own button shows, and neither keeps state of its own. The glyph is
// looked for past what is hidden behind it -- a play button's glow ring is a hidden view holding an image
// of its own, and taken for the glyph it put a soft green ring in the capsule (device, 2026-09-17) -- and
// it is watched afterward, because Spotify swaps play for pause without laying the header out again.
#import "Core/SGCore.h"
#import "Settings/SGPage.h"
#import "SGRActionRow.h"
#import "SGRSideways.h"
#import "SGRGlass.h"
#import "SGRPass.h"
#import "SGRRestyle.h"
#import "SGRTokens.h"
#import "SGRAccent.h"
#import "SGRDownload.h"
#import "Shared/AlbumQueue/AlbumQueue.h"

// The capsule: the glyph is Spotify's own 48pt canvas with the triangle small in the middle of it, so the
// lead is short and the gap to the word comes out of the canvas itself.
static const CGFloat kGlyphSide = 44, kCapsuleLead = 4, kCapsuleTrail = 20;
// The mirrored glyph, the size Spotify draws one inside a 48pt round button.
static const CGFloat kMirrorGlyph = 24;

static char kCapsuleGlassKey, kMirrorGlassKey, kMirrorDimKey;

// The glyph Spotify's button draws: an image view of the button's own size that nothing hidden is in the
// way of. `side` is the size to match, 0 for any image view that is showing.
static UIImageView *glyphIn(UIView *button, CGFloat side) {
    __block UIImageView *glyph = nil;
    SGFirstView(button, ^BOOL(UIView *v) {
        if (![v isKindOfClass:UIImageView.class] || !((UIImageView *)v).image) return NO;
        if (side > 0 && (fabs(v.bounds.size.width - side) > 2 || fabs(v.bounds.size.height - side) > 2)) return NO;
        for (UIView *up = v; up && up != button; up = up.superview) {
            if (up.hidden || up.alpha <= 0.01) return NO;
        }
        glyph = (UIImageView *)v;
        return glyph != nil;
    });
    return glyph;
}

static NSString *wordIn(UIView *button) {
    __block NSString *word = nil;
    SGFirstView(button, ^BOOL(UIView *v) {
        if (v.accessibilityLabel.length) word = v.accessibilityLabel;
        return word != nil;
    });
    return word;
}

// The capsule's word, made again only when the text size changes: the header feeds the capsule on every step of its collapse.
static UIFont *capsuleFont(void) {
    static UIFont *font;
    static UIContentSizeCategory madeFor;
    UIContentSizeCategory category = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (!font || ![category isEqualToString:madeFor]) {
        font = SGRFont(UIFontTextStyleSubheadline, UIFontWeightSemibold, UIContentSizeCategoryExtraExtraExtraLarge);
        madeFor = category;
    }
    return font;
}

#pragma mark - the Play capsule

@implementation SGRPlayCapsule {
    UIImageView *_glyph;
    UILabel *_title;
    __weak UIImageView *_watchedGlyph;
    // Spotify's own image, as it was taken: a template copy of it is another object.
    UIImage *_takenGlyph;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeScaleAspectFit;
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];

    _title = [UILabel new];
    _title.userInteractionEnabled = NO;
    // A long word ("Shuffle Play" in some languages) in a row of four buttons.
    _title.adjustsFontSizeToFitWidth = YES;
    _title.minimumScaleFactor = 0.75;
    [self addSubview:_title];

    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(sgr_down) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(sgr_up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addTarget:self action:@selector(sgr_tap) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

// Where the word starts: after the glyph, or, with no glyph (a show's Follow), as far in as it ends.
- (CGFloat)sgr_wordStart {
    return _glyph.image ? kCapsuleLead + kGlyphSide : kCapsuleTrail;
}

- (CGFloat)sgr_width {
    [_title sizeToFit];
    return [self sgr_wordStart] + ceil(_title.bounds.size.width) + kCapsuleTrail;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (self.fillColor) {
        if (![self.backgroundColor isEqual:self.fillColor]) self.backgroundColor = self.fillColor;
        self.layer.cornerRadius = bounds.size.height / 2;
        self.layer.cornerCurve = kCACornerCurveContinuous;
    } else {
        SGRGlassCapsuleInside(self, &kCapsuleGlassKey, bounds.size, YES);
    }
    // Given more room than the word asks for, the glyph and the word stay together in the middle.
    CGFloat spare = MAX(0, round((bounds.size.width - [self sgr_width]) / 2));
    _glyph.frame = CGRectMake(kCapsuleLead + spare, round((bounds.size.height - kGlyphSide) / 2), kGlyphSide, kGlyphSide);
    // Spotify's glyph comes on a 48pt canvas and is scaled down into the frame; one drawn tight is shown at
    // its own size instead of blown up to fill it.
    CGSize image = _glyph.image.size;
    UIViewContentMode mode = image.width <= kGlyphSide && image.height <= kGlyphSide ? UIViewContentModeCenter : UIViewContentModeScaleAspectFit;
    if (_glyph.contentMode != mode) _glyph.contentMode = mode;
    [_title sizeToFit];
    CGSize text = _title.bounds.size;
    CGFloat start = spare + [self sgr_wordStart];
    _title.frame = CGRectMake(start, round((bounds.size.height - text.height) / 2), MAX(0, bounds.size.width - kCapsuleTrail - start), text.height);
    // A word too long even for its smallest size is left to VoiceOver, and the glyph stands alone.
    BOOL fits = !_glyph.image || _title.frame.size.width >= floor(text.width * _title.minimumScaleFactor);
    _title.hidden = !fits;
    if (!fits) _glyph.center = CGPointMake(CGRectGetMidX(bounds), _glyph.center.y);
    if (self.effectiveUserInterfaceLayoutDirection != UIUserInterfaceLayoutDirectionRightToLeft) return;
    for (UIView *part in @[_glyph, _title]) {
        CGRect frame = part.frame;
        frame.origin.x = bounds.size.width - CGRectGetMaxX(frame);
        part.frame = frame;
    }
}

- (void)feedFrom:(UIView *)source {
    if (!source) return;
    _source = source;

    NSString *word = wordIn(source);
    // The disc is as tall as the button, not always as wide: Liked Songs' is 80x48 with the 48pt disc at
    // x=16 (trees/continuous/1.txt, 2026-09-18), and matched by width the capsule drew no glyph at all.
    CGSize size = source.bounds.size;
    UIImageView *glyph = glyphIn(source, MIN(size.width, size.height));

    UIFont *font = capsuleFont();
    if (![_title.font isEqual:font]) _title.font = font;
    UIColor *content = self.contentColor ?: SGRAccent();
    if (![_title.textColor isEqual:content]) _title.textColor = content;
    if (word && ![_title.text isEqualToString:word]) {
        _title.text = word;
        self.accessibilityLabel = word;
        [self setNeedsLayout];
        // The header sizes the capsule to its word ("Play", "Shuffle Play" with shuffle on).
        [self.superview setNeedsLayout];
    }
    if (![_glyph.tintColor isEqual:content]) _glyph.tintColor = content;

    if (glyph.image && _takenGlyph != glyph.image) {
        _takenGlyph = glyph.image;
        // The first glyph moves the word over and widens the capsule.
        if (!_glyph.image) {
            [self setNeedsLayout];
            [self.superview setNeedsLayout];
        }
        _glyph.image = [glyph.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SGLog(@"redesign kit: play glyph %@ from %@, word \"%@\"", NSStringFromCGSize(glyph.image.size),
                  NSStringFromClass(glyph.class), word);
        });
    }
    // Play becomes pause without the header laying out again. Watched per glyph view rather than once for
    // good, so a glyph Spotify hands to another button reports to the button it is in now.
    if (glyph && glyph != _watchedGlyph) {
        _watchedGlyph = glyph;
        __weak SGRPlayCapsule *weakSelf = self;
        __weak UIView *weakSource = source;
        SGRObserveImage(glyph, NULL, ^(UIImageView *view) {
            if (weakSelf && weakSource) [weakSelf feedFrom:weakSource];
        });
    }
}

- (void)sgr_down {
    if (SGUseLegacyGlass() && objc_getAssociatedObject(self, &kCapsuleGlassKey)) return;    // the glass answers the press itself
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformMakeScale(0.94, 0.94); }, nil);
}

- (void)sgr_up {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformIdentity; }, nil);
}

- (void)sgr_tap {
    SGRActivate(self.source);
    // As the mirror does: a word that changes with the tap (Follow becoming Following) has no glyph to watch.
    SGRRepeatViewPass(self, @[@0.3, @1.0], ^(UIView *view) {
        SGRPlayCapsule *capsule = (SGRPlayCapsule *)view;
        if (capsule.source) [capsule feedFrom:capsule.source];
    });
}

@end

#pragma mark - a button standing in for Spotify's

void SGRKeepFlatCircle(UIView *button, BOOL on) {
    static char kCircleKey, kOnKey;
    CGFloat side = SGRActionHeight;
    UIView *circle = objc_getAssociatedObject(button, &kCircleKey);
    if (!circle) {
        circle = [[UIView alloc] initWithFrame:CGRectMake(0, 0, side, side)];
        circle.userInteractionEnabled = NO;
        circle.layer.cornerRadius = side / 2;
        objc_setAssociatedObject(button, &kCircleKey, circle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button insertSubview:circle atIndex:0];
    }
    NSNumber *shown = objc_getAssociatedObject(circle, &kOnKey);
    if (!shown || shown.boolValue != on) {
        objc_setAssociatedObject(circle, &kOnKey, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // Dynamic, so Increase Contrast redraws it. The field under it is dark whatever the cover (SGRPalette.h),
        // so the white glyph stays past 3:1 even on the lighter circle.
        circle.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            BOOL high = traits.accessibilityContrast == UIAccessibilityContrastHigh;
            return [UIColor colorWithWhite:1 alpha:on ? (high ? 0.4 : 0.3) : (high ? 0.24 : 0.16)];
        }];
    }
    circle.center = CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds));
}

// Whether a button that marks "on" with a small dot under its glyph (Encore's shuffle, a 4pt round view it
// hides while off) is on. `found` says whether the button has such a dot at all.
static BOOL indicatorOn(UIView *button, BOOL *found) {
    __block UIView *dot = nil;
    SGFirstView(button, ^BOOL(UIView *v) {
        if (v == button || [v isKindOfClass:UIImageView.class] || [v isKindOfClass:UILabel.class]) return NO;
        CGSize size = v.bounds.size;
        if (size.width < 2 || size.width > 8 || size.height < 2 || size.height > 8) return NO;
        CGColorRef paint = v.layer.backgroundColor;
        if (paint && CGColorGetAlpha(paint) > 0.5) dot = v;
        return dot != nil;
    });
    if (found) *found = dot != nil;
    for (UIView *up = dot; up && up != button; up = up.superview) {
        if (up.hidden || up.alpha <= 0.01) return NO;
    }
    return dot != nil;
}

@implementation SGRMirrorButton {
    UIImageView *_glyph;
    __weak UIImageView *_watchedGlyph;
    // Spotify's own image, as it was taken: what the copy is compared against, since a copy re-rendered as
    // a template is no longer the same object.
    UIImage *_takenGlyph;
    // Standing in for Spotify's download button: its state drawn, and read again while on screen.
    SGRDownloadGlyph *_download;
    NSTimer *_downloadTimer;
    // A two-state glyph drawn for Spotify (add-to, readState): 1 on, 0 off, -1 none drawn.
    NSInteger _stateShown;
    BOOL _on;   // Spotify's button is on, as a flat circle shows it
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _glyph = [UIImageView new];
    _glyph.contentMode = UIViewContentModeScaleAspectFit;
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];
    _stateShown = -1;

    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addTarget:self action:@selector(sgr_down) forControlEvents:UIControlEventTouchDown];
    [self addTarget:self action:@selector(sgr_up) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addTarget:self action:@selector(sgr_tap) forControlEvents:UIControlEventTouchUpInside];
    // Spotify in the background plays on with the page in its window, so the state is not read there: the
    // poll goes with the app and the way back in reads again, as the way into the window does.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(sgr_stopFollowing) name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(sgr_readAgain) name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    // Until its state is known the button draws nothing: a guess would flash the wrong glyph first.
    if (self.readState && _stateShown < 0) {
        ((UIView *)objc_getAssociatedObject(self, &kMirrorGlassKey)).hidden = YES;
        return;
    }
    // A page's Back and ⋯ (and the circles pinned beside them) dimmed as the tab bar's glass is, below iOS 26.
    if (self.flat) {
        SGRKeepFlatCircle(self, _on);
    } else if (self.sharedGlass) {
        ((UIView *)objc_getAssociatedObject(self, &kMirrorGlassKey)).hidden = YES;
    } else {
        UIView *glass = SGRGlassInside(self, &kMirrorGlassKey, SGRGlassCircleSize);
        SGRDarkenGlass(glass, &kMirrorDimKey, SGRGlassCircleSize / 2, SGRBarDim);
    }
    _glyph.frame = CGRectMake(round((bounds.size.width - kMirrorGlyph) / 2), round((bounds.size.height - kMirrorGlyph) / 2),
                              kMirrorGlyph, kMirrorGlyph);
    _download.frame = _glyph.frame;
}

- (void)sgr_setOn:(BOOL)on {
    if (!self.flat || on == _on) return;
    _on = on;
    self.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    [self setNeedsLayout];
}

- (void)setSharedGlass:(BOOL)sharedGlass {
    if (_sharedGlass == sharedGlass) return;
    _sharedGlass = sharedGlass;
    ((UIView *)objc_getAssociatedObject(self, &kMirrorGlassKey)).hidden = sharedGlass;
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self sgr_readAgain];
}

// Read again on the way in -- the state may have moved on while the page was away -- and not at all
// while out of the window.
- (void)sgr_readAgain {
    if (!_download && _stateShown < 0 && !self.readState) return;
    if (self.window && self.source) [self feedFrom:self.source];
    else [self sgr_followDownload:0];
}

- (void)sgr_stopFollowing {
    [self sgr_followDownload:0];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_downloadTimer invalidate];
}

// Shows Spotify's download state; YES when `source` is a download button.
- (BOOL)sgr_feedDownloadFrom:(UIView *)source {
    SGRDownloadState state;
    CGFloat progress;
    if (!SGRReadDownload(source, &state, &progress)) {
        if (_download && !_download.hidden) {
            _download.hidden = YES;
            _glyph.hidden = NO;
            [self sgr_followDownload:0];
        }
        return NO;
    }
    if (!_download) {
        _download = [[SGRDownloadGlyph alloc] initWithFrame:_glyph.frame];
        [self addSubview:_download];
    }
    _download.hidden = NO;
    _glyph.hidden = YES;
    [self sgr_setOn:NO];
    [_download showState:state progress:progress animated:YES];

    NSString *word = source.accessibilityLabel ?: wordIn(source);
    if (word && ![self.accessibilityLabel isEqualToString:word]) self.accessibilityLabel = word;
    NSString *value = state == SGRDownloadDownloading && progress >= 0
        ? [NSNumberFormatter localizedStringFromNumber:@(progress) numberStyle:NSNumberFormatterPercentStyle] : nil;
    if (![self.accessibilityValue ?: @"" isEqualToString:value ?: @""]) self.accessibilityValue = value;

    // Spotify lays nothing out that the page hears as a download moves on, so the state is read again:
    // twice a second while one runs, for the ring, and now and then otherwise, for one started or removed
    // from elsewhere (the ⋯ sheet). Only while the button is on screen and the app is active.
    BOOL running = state == SGRDownloadWaiting || state == SGRDownloadDownloading;
    [self sgr_followDownload:self.window ? (running ? 0.5 : 2) : 0];
    return YES;
}

// Draws `offSymbol`, or `onSymbol` in the accent color, switching between them in place.
- (void)sgr_showOn:(BOOL)on off:(NSString *)offSymbol on:(NSString *)onSymbol source:(UIView *)source {
    if (_stateShown != on) {
        // The Save button's without circles are as heavy as in the rows, and bounce on a save.
        BOOL plain = SGRPlainCheckOn() && [onSymbol isEqualToString:SGRSaveSymbol(YES)];
        UIImageSymbolWeight weight = [onSymbol hasPrefix:@"star"] ? UIImageSymbolWeightSemibold : UIImageSymbolWeightBold;
        UIImage *image = plain ? [UIImage systemImageNamed:on ? onSymbol : offSymbol withConfiguration:[UIImageSymbolConfiguration configurationWithWeight:weight]]
                               : [UIImage systemImageNamed:on ? onSymbol : offSymbol];
        BOOL animated = _stateShown >= 0 && self.window && !SGRReduceMotion();
        BOOL first = _stateShown < 0;
        _stateShown = on;
        _takenGlyph = nil;
        _glyph.hidden = NO;
        if (plain) {
            _glyph.image = image;
            if (animated && on) SGRBounceCheck(_glyph);
        } else if (@available(iOS 17.0, *)) {
            if (animated) [_glyph setSymbolImage:image withContentTransition:[NSSymbolReplaceContentTransition replaceDownUpTransition]];
            else _glyph.image = image;
        } else {
            _glyph.image = image;
        }
        // On is saved or followed, in the accent color, as downloaded is; a flat circle says it by itself.
        _glyph.tintColor = on && !self.flat ? SGRAccent() : SGRPrimary();
        if (first) [self setNeedsLayout];
    }
    [self sgr_setOn:on];
    NSString *word = source.accessibilityLabel ?: wordIn(source);
    if (word && ![self.accessibilityLabel isEqualToString:word]) self.accessibilityLabel = word;
    // Nothing is laid out when it changes from elsewhere (the ⋯ sheet), so it is read again as download is.
    [self sgr_followDownload:self.window ? 2 : 0];
}

// Shows whether Spotify's add-to button has its album or playlist saved; YES when `source` is one.
- (BOOL)sgr_feedAddToFrom:(UIView *)source {
    BOOL added;
    if (!SGRReadAddTo(source, &added)) {
        _stateShown = -1;
        return NO;
    }
    [self sgr_showOn:added off:SGRSaveSymbol(NO) on:SGRSaveSymbol(YES) source:source];
    return YES;
}

// Reads the state again every `interval` seconds; 0 stops.
- (void)sgr_followDownload:(NSTimeInterval)interval {
    // A layout while Spotify plays in the background feeds the button too; becoming active reads it again.
    if (interval <= 0 || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [_downloadTimer invalidate];
        _downloadTimer = nil;
        return;
    }
    if (_downloadTimer.valid && fabs(_downloadTimer.timeInterval - interval) < 0.01) return;
    [_downloadTimer invalidate];
    __weak SGRMirrorButton *weakSelf = self;
    _downloadTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        SGRMirrorButton *button = weakSelf;
        if (!button || !button.window || !button.source) {
            [timer invalidate];
            return;
        }
        [button feedFrom:button.source];
    }];
    _downloadTimer.tolerance = interval * 0.2;
}

// The glyph is taken as Spotify drew it, color and all: the shuffle button turns its own glyph the accent
// color while shuffle is on, and a copy rendered as a template would lose that.
- (void)feedFrom:(UIView *)source {
    if (!source) return;
    _source = source;

    if (self.readState) {
        BOOL on = NO;
        if (self.readState(&on)) {
            [self sgr_showOn:on off:self.stateOffSymbol on:self.stateOnSymbol source:source];
            // A show's bell says on or off in its value.
            NSString *value = source.accessibilityValue;
            if (value != self.accessibilityValue && ![value isEqualToString:self.accessibilityValue]) self.accessibilityValue = value;
        }
        else [self sgr_followDownload:self.window ? 2 : 0];
        BOOL known = _stateShown >= 0;
        if (_glyph.hidden == known) _glyph.hidden = !known;
        if (self.userInteractionEnabled != known) {
            self.userInteractionEnabled = known;
            self.isAccessibilityElement = known;
        }
        return;
    }

    if ([self sgr_feedDownloadFrom:source]) return;
    if ([self sgr_feedAddToFrom:source]) return;

    NSString *word = source.accessibilityLabel ?: wordIn(source);
    if (word && ![self.accessibilityLabel isEqualToString:word]) self.accessibilityLabel = word;
    if (self.ownGlyph && self.fallbackGlyph) {
        UIViewContentMode mode = UIViewContentModeCenter;
        if (_glyph.contentMode != mode) _glyph.contentMode = mode;
        if (_glyph.image != self.fallbackGlyph) {
            _takenGlyph = nil;
            _glyph.image = self.fallbackGlyph;
        }
        UIColor *own = self.glyphColor ?: SGRPrimary();
        if (![_glyph.tintColor isEqual:own]) _glyph.tintColor = own;
        return;
    }

    UIImageView *glyph = glyphIn(source, 0);
    // A button that says "on" with its dot is drawn in our colors, on and off. One expected to have a dot
    // and found without keeps Spotify's colors, which are then all that tells on from off.
    BOOL hasDot = NO;
    BOOL on = self.onGlyphColor && indicatorOn(source, &hasDot);
    [self sgr_setOn:on];
    UIColor *ownColor = !self.onGlyphColor ? self.glyphColor
                      : hasDot ? (on ? self.onGlyphColor : self.glyphColor ?: SGRPrimary()) : nil;
    if (glyph.image && (_takenGlyph != glyph.image || (ownColor != nil) != (_glyph.image.renderingMode == UIImageRenderingModeAlwaysTemplate))) {
        _takenGlyph = glyph.image;
        _glyph.image = ownColor ? [glyph.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] : glyph.image;
    }
    if (!glyph && self.fallbackGlyph && _glyph.image != self.fallbackGlyph) {
        _takenGlyph = nil;
        _glyph.image = self.fallbackGlyph;
    }
    UIColor *tint = ownColor ?: (glyph ? glyph.tintColor : SGRPrimary());
    if (tint && ![_glyph.tintColor isEqual:tint]) {
        // Turning on or off is a moment of its own: the color fades across rather than jumping.
        BOOL fade = self.window && _glyph.tintColor && hasDot;
        if (fade) {
            [UIView transitionWithView:_glyph duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{ self->_glyph.tintColor = tint; } completion:nil];
        } else {
            _glyph.tintColor = tint;
        }
    }

    // As the capsule does: watched per glyph view, so a reused one reports where it is now.
    if (glyph && glyph != _watchedGlyph) {
        _watchedGlyph = glyph;
        __weak SGRMirrorButton *weakSelf = self;
        __weak UIView *weakSource = source;
        SGRObserveImage(glyph, NULL, ^(UIImageView *view) {
            if (weakSelf && weakSource) [weakSelf feedFrom:weakSource];
        });
    }
}

- (void)sgr_down {
    if (SGUseLegacyGlass() && (self.sharedGlass || objc_getAssociatedObject(self, &kMirrorGlassKey))) return;    // the glass answers the press itself
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformMakeScale(0.92, 0.92); }, nil);
}

- (void)sgr_up {
    SGRAnimate(SGRMotionPress, ^{ self.transform = CGAffineTransformIdentity; }, nil);
}

- (void)sgr_tap {
    if (self.activateInstead && self.activateInstead(self)) return;
    if (self.willActivate) self.willActivate(self);
    UIView *source = self.source;
    // Spotify's own button is off, so a tap on it would do nothing either.
    if ([source isKindOfClass:UIControl.class] && !((UIControl *)source).enabled) return;
    if ([source.accessibilityIdentifier hasPrefix:@"Components.UI.ContextMenuButton"]) SGAlbumQueueMarkSource(source);
    SGRActivate(source);
    // The word is watched where Spotify writes it, but a button that rebuilds its content on the state it
    // just took writes the new word into a label the watch has never seen. So a tap, and only a tap, asks
    // the button again a moment later, which also moves the watch onto whatever label it ended up with. The
    // same goes for shuffle's dot and a download's state, which change with no image or word to watch.
    __weak SGRMirrorButton *weakSelf = self;
    for (NSNumber *delay in @[@0.3, @1.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRMirrorButton *button = weakSelf;
            if (button.source) [button feedFrom:button.source];
        });
    }
}

@end

#pragma mark - the page's pinned ⋯

// A mirror of the back button, which UIKit draws as a 44pt glass circle at the top of the safe area, 16pt
// in from the leading edge (trees/continuous/1.txt:2554: the navigation bar's own glass at {16, 0} 44x44,
// the bar itself at the safe area's top). ⋯ takes the same size and the same insets on the other side, so
// the two read as one row on every page (issue #57).
static const CGFloat kCornerSide = 16;

// The page whose pinned ⋯ was last tapped, and when: what tells the sheet that opens a moment later which
// page's menu it is. The same trick Shared/Player/SpeedPitchMenu.x plays on the player's more button, but
// from this side of it, since this button is the redesign's own and knows its own page.
//
// Recorded on touch down rather than on touch up: the button's own -sgr_tap is registered first and fires
// Spotify's ⋯ from the same event, so a sheet Spotify puts up in that same turn would ask which page it
// belonged to before a target added after -sgr_tap had answered.
static __weak UIView *sg_morePage;
static __weak SGRMirrorButton *sg_moreButton;
static NSTimeInterval sg_moreTappedAt;
static char kRecorderKey;

UIView *SGRPinnedMoreRecentPage(void) {
    if (!sg_morePage || CACurrentMediaTime() - sg_moreTappedAt > SGRPinnedMoreWindow) return nil;
    return sg_morePage;
}

SGRMirrorButton *SGRPinnedMoreRecentButton(void) {
    if (!sg_moreButton || CACurrentMediaTime() - sg_moreTappedAt > SGRPinnedMoreWindow) return nil;
    return sg_moreButton;
}

void SGRPinnedMoreSpend(void) {
    sg_moreButton = nil;
}

@interface SGRPinnedMoreRecorder : NSObject
@end
@implementation SGRPinnedMoreRecorder
- (void)sgr_moreTapped:(SGRMirrorButton *)button {
    SGRPinnedMoreNoteTap(button);
}
@end

void SGRPinnedMoreNoteTap(UIView *button) {
    if (![button isKindOfClass:SGRMirrorButton.class]) {
        // A song's ⋯: the page last noted would put its own rows (Sort, Mix, Translate) in the song's menu.
        sg_morePage = nil;
        sg_moreButton = nil;
        return;
    }
    sg_morePage = button.superview;
    sg_moreButton = (SGRMirrorButton *)button;
    sg_moreTappedAt = CACurrentMediaTime();
    SGAlbumQueueMarkSource(button.superview);
}

// Over the page's list and its header both, and put back on top whenever Spotify adds to the page.
static void keepOnTop(UIView *page, UIView *button) {
    if (button.superview != page) [page addSubview:button];
    else if (page.subviews.lastObject != button) [page bringSubviewToFront:button];
}

static const CGFloat kSheetBarHeight = 56;   // the Find page's SPNavigationBar

// Whether the page is presented in one of Navigation's sheets (NavigationUI_SheetImpl).
static BOOL inSheet(UIView *page) {
    for (UIResponder *r = page; r; r = r.nextResponder) {
        if (SGClassNamed(r.class, @"NavigationUI_SheetImpl")) return YES;
    }
    return NO;
}

// Level with the window's safe area at the top, kCornerSide in from the leading or trailing edge of the
// page. The height is measured in the window and converted back, never from the page's own safe area: a
// page under a navigation bar counts the bar into its inset, so the playlist's read 116 where the window's
// reads 62 and the button sat a bar's height below the back button. The inset from the side is taken from
// the page's own bounds and not converted from the window: the swipe back slides the page across the
// window, and a frame converted from the window's x would hold the button still while the page left under
// it, over the screen below, until the page was gone and took it along.
static const CGFloat kCornerGap = 8;

static BOOL openDuo(UIWindow *window) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && SGRWideBothWays(window.bounds.size);
}

// An iPhone Duo open and upright has its navigation bar 14pt under the safe area's top, with 48pt circles at the bar's
// top (9.2.10, 27.1 simulator, 2026-12-24). In the window; 0 without a bar.
static CGFloat besideBack(UIView *page) {
    UIResponder *r = page;
    while (r && !([r isKindOfClass:UIViewController.class] && ((UIViewController *)r).navigationController)) r = r.nextResponder;
    UINavigationBar *bar = ((UIViewController *)r).navigationController.navigationBar;
    return bar.window ? [bar convertPoint:CGPointMake(0, (48 - SGRGlassCircleSize) / 2) toView:nil].y : 0;
}

static void placeInCorner(UIView *page, UIView *button, BOOL leading, NSUInteger slot) {
    UIWindow *window = page.window;
    UIView *space = window ?: page;
    CGFloat side = SGRGlassCircleSize;
    CGFloat step = (side + kCornerGap) * slot;
    BOOL sideways = SGRSideways(page);
    CGFloat edge = sideways ? SGRSidewaysCornerSide(page) : kCornerSide;
    // Clear of an iPhone Duo's side with the clock, the back button and the tabs. Nothing is kept free at the top there.
    UIEdgeInsets sides = sideways ? UIEdgeInsetsZero : inSheet(page) ? page.safeAreaInsets : SGRSideInsets(page);
    BOOL oneSided = fabs(sides.left - sides.right) >= 1;
    // Right to left the back button is at the right, so ⋯ is at the left.
    BOOL back = leading;
    if (page.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) leading = !leading;
    CGFloat x = leading ? sides.left + edge + step : page.bounds.size.width - sides.right - edge - side - step;
    CGFloat y = sideways ? SGRSidewaysCornerTop : MAX(space.safeAreaInsets.top, oneSided ? kCornerSide : 0);
    if (!oneSided && openDuo(window)) y = MAX(y, besideBack(page));
    if (window) {
        // A page a sheet is being presented over, or has just been dismissed from, is moved down and scaled by UIKit
        // for the length of the transition (the presenting view at {16, 47}, then back at {0, 0} with the pinned
        // buttons left at y=0). A pass inside it converted the window's inset into the displaced page and got 0, and no pass
        // came after the page was home, so Back and ⋯ stuck to the top of the screen. While the page is moved down
        // and scaled the inset is the window's own, which is where the page is about to be.
        CGRect inWindow = [page convertRect:page.bounds toView:nil];
        BOOL displaced = SGBelowiOS26() && CGRectGetMinY(inWindow) > 1 && fabs(inWindow.size.width - page.bounds.size.width) > 0.5;
        if (!displaced) y = [page convertPoint:CGPointMake(0, y) fromView:nil].y;
        // An iPad's page column starts below the status bar: centred in the navigation bar, as Spotify's back button is.
        BOOL settingsBack = back && SGBelowiOS26() && [page.nextResponder isKindOfClass:SGPage.class];
        if (y < 0 && !settingsBack) y = MAX(0, (page.safeAreaInsets.top - side) / 2);
    }
    // A page in a sheet (the Add songs sheet's Find) has no status bar over it: its bar is the sheet's own row,
    // kSheetBarHeight high, with the circle centred in it.
    if (inSheet(page)) y = (kSheetBarHeight - side) / 2;
    CGRect frame = CGRectMake(x, y, side, side);
    if (!CGRectIsEmpty(frame) && !CGRectEqualToRect(button.frame, frame)) button.frame = frame;
}

void (*SGRPinnedMoreHook)(SGRMirrorButton *button);

SGRMirrorButton *SGRPinnedMore(UIView *page, const void *key, UIView *source) {
    if (!page) return nil;
    SGRMirrorButton *button = objc_getAssociatedObject(page, key);
    if (!button) {
        button = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
        button.fallbackGlyph = [UIImage systemImageNamed:@"ellipsis"];
        // ⋯ sits in an Encore Tertiary button in Spotify's own row, which draws it gray; in the corner of
        // the page it is the one control there and reads white, like the back button opposite it.
        button.glyphColor = SGRPrimary();
        // Held by the button, which is held by the page, so the recorder lives exactly as long as both.
        SGRPinnedMoreRecorder *recorder = [SGRPinnedMoreRecorder new];
        objc_setAssociatedObject(button, &kRecorderKey, recorder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:recorder action:@selector(sgr_moreTapped:) forControlEvents:UIControlEventTouchDown];
        objc_setAssociatedObject(page, key, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    keepOnTop(page, button);
    if (source) [button feedFrom:source];
    if (button.hidden != (source == nil)) button.hidden = source == nil;
    placeInCorner(page, button, NO, 0);
    if (SGRPinnedMoreHook && source) SGRPinnedMoreHook(button);
    return button;
}

SGRMirrorButton *SGRPinnedTrailing(UIView *page, const void *key, UIView *source, NSUInteger slot, UIImage *glyph) {
    if (!page) return nil;
    SGRMirrorButton *button = objc_getAssociatedObject(page, key);
    if (!button) {
        button = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
        button.glyphColor = SGRPrimary();
        objc_setAssociatedObject(page, key, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (button.fallbackGlyph != glyph) button.fallbackGlyph = glyph;
    keepOnTop(page, button);
    if (source) [button feedFrom:source];
    if (button.hidden != (source == nil)) button.hidden = source == nil;
    placeInCorner(page, button, NO, slot);
    return button;
}

#pragma mark - the page's pinned back button

static char kBackButtonKey;

static SGRMirrorButton *pinBack(UIView *page, UIView *source) {
    SGRMirrorButton *button = objc_getAssociatedObject(page, &kBackButtonKey);
    if (!button) {
        button = [[SGRMirrorButton alloc] initWithFrame:CGRectZero];
        button.fallbackGlyph = [UIImage systemImageNamed:@"chevron.left"];
        button.glyphColor = SGRPrimary();
        button.accessibilityLabel = source.accessibilityLabel ?: @"Back";
        objc_setAssociatedObject(page, &kBackButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    keepOnTop(page, button);
    // Spotify's own back button, once mirrored: only the mirror is seen or fired.
    SGRConceal(source);
    if (source) [button feedFrom:source];
    if (button.hidden != (source == nil)) button.hidden = source == nil;
    placeInCorner(page, button, YES, 0);
    return button;
}

SGRMirrorButton *SGRPinnedBack(UIView *page, UIView *searchRoot) {
    static char kSourceKey;
    if (@available(iOS 26.0, *)) return nil;
    if (!page) return nil;
    return pinBack(page, SGRFindByIdentifier(searchRoot, @"Components.Header.UI.BackButton", &kSourceKey));
}

void SGRPlacePinnedBack(UIView *page) {
    if (@available(iOS 26.0, *)) return;
    UIView *button = page ? objc_getAssociatedObject(page, &kBackButtonKey) : nil;
    if (!button) return;
    keepOnTop(page, button);
    placeInCorner(page, button, YES, 0);
}

SGRMirrorButton *SGRPinnedBackIn(UIView *page) {
    return page ? objc_getAssociatedObject(page, &kBackButtonKey) : nil;
}

SGRMirrorButton *SGRPinnedBackOf(UIView *page, UIView *source) {
    if (@available(iOS 26.0, *)) return nil;
    return page ? pinBack(page, source) : nil;
}
