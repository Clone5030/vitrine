// Player redesign: the player grows out of the now playing bar's card and the cover flies out of the
// card's artwork, the way the Music app opens its player, instead of Spotify's slide up and fade.
//
// Spotify 9.1.78 runs the open and the close through SPTBarOverlayPresentationTransition: it hides the
// real bar and tab bar, moves stand-ins, and sets -setProgress: (0 the bar, 1 the player, clamped) on
// every frame of its own display link, from a spring when tapped and from the finger when dragged
// (setProgress: at 0x109815464). There it sets the player's frame to the container's bounds moved down by
// the bar's bottom edge times (1 - progress), and the player's alpha, and moves and fades the bar's stand-in.
//
// The morph rides on that progress, after Spotify's own, so taps, drags and canceled drags follow:
//   the sheet   a rounded rect from the card's frame and radius to the screen's, filled with the
//               field's color, under the player, showing at once (in the player on 9.1.90 and later, followFrom:);
//   the player  masked to the sheet, its content scaled and moved so its top left is the sheet's
//               (sublayerTransform, and the frame's top moved to the sheet's; Spotify's gesture code
//               reads back only the frame's height), its own background color lifted off meanwhile
//               (a sublayerTransform does not move it), and faded in over the first part of the growth;
//   the bar     Spotify's stand-in riding the sheet's top edge, gone by a quarter of the way (or hidden when
//               the host-synced minimized morph renders the mini player's own glass + snapshot directly);
//   the tab bar Spotify's stand-in hidden, since the real one stays in view around the sheet
//               and the stand-in would be a second tab bar;
//   the cover   a copy flown from the card's artwork to the player's cover, moved within the sheet,
//               the player's own cover and shadow hidden meanwhile.
// All of it is taken down in -destroyTransitioningContext, which Spotify calls from -animationEnded:.
//
// Skipped on a regular width (Spotify's iPad branch), or while the bar has no
// card (hidden, not styled yet): Spotify's own transition then runs untouched.
// With Reduce Motion on the player dissolves in and out instead, at any width (dissolveTransition); on 9.1.78 Spotify's own runs.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Player.h"
#import "Redesigned/Theme/PlayerSkin.h"
#import "Core/SGLegacyGlass.h"
#import "Redesigned/Navbar/Navbar.h"

@interface SPTBarOverlayPresentationTransition : NSObject
- (id<UIViewControllerContextTransitioning>)transitioningContext;
- (UIView *)overlayView;
- (UIView *)barSnapshotView;
- (UIView *)tabBarSnapshotView;
- (CGRect)barFrame;
- (double)progress;
@end

static const CGFloat kScreenRadiusFallback = 55;
static const CGFloat kPlayerShownAt = 0.55;   // the player covers the minimized bar's glass sheet from here on
static char kMorphCardDimKey;
static char kMorphCardGlassKey;
static UIImage *captureMiniContent(UIView *container, CGRect cardInContainer, CGRect artworkInContainer) {
    if (CGRectIsNull(cardInContainer) || cardInContainer.size.width < 50 || cardInContainer.size.height < 20) {
        return nil;
    }
    UIView *glass = SGRNowPlayingBarGlassPane();
    UIView *host = glass.superview;
    if (!host) return nil;

    CGRect cardInHost = (host == container) ? cardInContainer : [host convertRect:cardInContainer fromView:container];
    UIView *contentRoot = nil;
    for (UIView *sub in host.subviews) {
        if (sub == glass || [sub isKindOfClass:UIVisualEffectView.class] || [sub isKindOfClass:SGLegacyGlassView.class]) continue;
        if (sub.hidden || sub.alpha < 0.01 || sub.subviews.count == 0 || CGRectIsEmpty(sub.frame)) continue;
        if (CGRectIntersectsRect(cardInHost, sub.frame)) {
            contentRoot = sub;
            break;
        }
    }
    if (!contentRoot) return nil;

    CGRect cardInContent = [contentRoot convertRect:cardInContainer fromView:container];
    CGRect artInCard = CGRectOffset(artworkInContainer, -cardInContainer.origin.x, -cardInContainer.origin.y);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.opaque = NO;
    format.scale = UIScreen.mainScreen.scale;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:cardInContainer.size format:format];

    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGContextSaveGState(cg);
        CGContextTranslateCTM(cg, -cardInContent.origin.x, -cardInContent.origin.y);
        [contentRoot.layer renderInContext:cg];
        CGContextRestoreGState(cg);

        if (!CGRectIsNull(artInCard) && artInCard.size.width > 5) {
            CGContextClearRect(cg, CGRectInset(artInCard, -0.5, -0.5));
        }
    }];
}

static UIImage *captureMiniContentBeforeTransition(id<UIViewControllerContextTransitioning> context) {
    if (!context || !SGRPlayerMeetsMinimizedBar()) return nil;
    UIView *container = context.containerView;
    if (!container || container.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular) return nil;
    CGFloat radius = 0;
    CGRect card = SGRNowPlayingCardFrameIn(container, &radius);
    CGRect art = SGRNowPlayingArtworkFrameIn(container);
    return captureMiniContent(container, card, art);
}

static CGFloat lerp(CGFloat a, CGFloat b, CGFloat t) {
    return a + (b - a) * t;
}

static CGRect lerpRect(CGRect a, CGRect b, CGFloat t) {
    return CGRectMake(lerp(a.origin.x, b.origin.x, t), lerp(a.origin.y, b.origin.y, t),
                      lerp(a.size.width, b.size.width, t), lerp(a.size.height, b.size.height, t));
}

// 0 until `from`, 1 from `to`, eased between.
static CGFloat ramp(CGFloat from, CGFloat to, CGFloat t) {
    CGFloat x = MIN(1, MAX(0, (t - from) / (to - from)));
    return x * x * (3 - 2 * x);
}

static void updateGlassSheet(UIView *sheet, UIView *miniGlass, UIView *fieldFill, CGFloat *lastGlassRadius, CGFloat radius, CGFloat t) {
    if (miniGlass) {
        BOOL glassHidden = (t >= 0.50);
        if (!glassHidden && fabs(radius - *lastGlassRadius) >= 0.5) {
            *lastGlassRadius = radius;
            SGShapeGlass(miniGlass, radius, NO);
        }
        miniGlass.frame = sheet.bounds;
        // Keep UIVisualEffectView at alpha 1 so iOS 26 UIGlassEffect never glitches, and hide once opaque _fieldFill covers it.
        miniGlass.alpha = 1;
        miniGlass.hidden = glassHidden;
    }
    fieldFill.frame = sheet.bounds;
    fieldFill.layer.cornerRadius = radius;
    fieldFill.alpha = ramp(0.08, 0.45, t);
}

static CGFloat screenRadius(void) {
    static CGFloat radius;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        radius = kScreenRadiusFallback;
        @try {
            id value = [UIScreen.mainScreen valueForKey:@"_displayCornerRadius"];
            if ([value respondsToSelector:@selector(doubleValue)] && [value doubleValue] > 0) radius = [value doubleValue];
        } @catch (__unused NSException *e) {}
    });
    return radius;
}

static BOOL valuesEqual(id a, id b) {
    return a == b || (a && b && [a isEqual:b]);
}

static BOOL isGeometryKeyPath(NSString *keyPath) {
    if (!keyPath.length) return NO;
    return [keyPath isEqualToString:@"position"] ||
           [keyPath isEqualToString:@"position.x"] ||
           [keyPath isEqualToString:@"position.y"] ||
           [keyPath isEqualToString:@"bounds"] ||
           [keyPath isEqualToString:@"bounds.origin"] ||
           [keyPath isEqualToString:@"bounds.origin.x"] ||
           [keyPath isEqualToString:@"bounds.origin.y"] ||
           [keyPath isEqualToString:@"bounds.size"] ||
           [keyPath isEqualToString:@"bounds.size.width"] ||
           [keyPath isEqualToString:@"bounds.size.height"] ||
           [keyPath isEqualToString:@"transform"] ||
           [keyPath hasPrefix:@"transform."] ||
           [keyPath isEqualToString:@"anchorPoint"] ||
           [keyPath isEqualToString:@"anchorPoint.x"] ||
           [keyPath isEqualToString:@"anchorPoint.y"];
}

// Copies only geometry animations so overlay opacity animations never wash out the backing sheet or cover.
static CAAnimation *copyGeometryAnimation(CAAnimation *anim) {
    if (!anim) return nil;
    if ([anim isKindOfClass:CAAnimationGroup.class]) {
        CAAnimationGroup *group = (CAAnimationGroup *)anim;
        NSMutableArray<CAAnimation *> *filtered = [NSMutableArray array];
        for (CAAnimation *sub in group.animations) {
            CAAnimation *subCopy = copyGeometryAnimation(sub);
            if (subCopy) [filtered addObject:subCopy];
        }
        if (!filtered.count) return nil;
        CAAnimationGroup *copy = [group copy];
        copy.animations = filtered;
        copy.delegate = nil;
        return copy;
    }
    if ([anim isKindOfClass:CAPropertyAnimation.class]) {
        if (!isGeometryKeyPath(((CAPropertyAnimation *)anim).keyPath)) return nil;
        CAAnimation *copy = [anim copy];
        copy.delegate = nil;
        return copy;
    }
    return nil;
}

static BOOL animationsMatch(CAAnimation *a, CAAnimation *b) {
    if (!a || !b || [a class] != [b class]) return NO;
    if (fabs(a.beginTime - b.beginTime) > 1e-3 ||
        fabs(a.duration - b.duration) > 1e-4 ||
        fabs(a.speed - b.speed) > 1e-4 ||
        fabs(a.timeOffset - b.timeOffset) > 1e-4 ||
        a.autoreverses != b.autoreverses ||
        a.repeatCount != b.repeatCount ||
        !valuesEqual(a.fillMode, b.fillMode)) {
        return NO;
    }
    if ([a isKindOfClass:CAAnimationGroup.class]) {
        NSArray<CAAnimation *> *aa = ((CAAnimationGroup *)a).animations;
        NSArray<CAAnimation *> *bb = ((CAAnimationGroup *)b).animations;
        if (aa.count != bb.count) return NO;
        for (NSUInteger i = 0; i < aa.count; i++) {
            if (!animationsMatch(aa[i], bb[i])) return NO;
        }
        return YES;
    }
    if ([a isKindOfClass:CAPropertyAnimation.class]) {
        CAPropertyAnimation *pa = (CAPropertyAnimation *)a, *pb = (CAPropertyAnimation *)b;
        if (!valuesEqual(pa.keyPath, pb.keyPath) || pa.additive != pb.additive || pa.cumulative != pb.cumulative) return NO;
        if ([a isKindOfClass:CABasicAnimation.class]) {
            CABasicAnimation *ba = (CABasicAnimation *)a, *bb = (CABasicAnimation *)b;
            if (!valuesEqual(ba.fromValue, bb.fromValue) ||
                !valuesEqual(ba.toValue, bb.toValue) ||
                !valuesEqual(ba.byValue, bb.byValue)) return NO;
        }
        if ([a isKindOfClass:CASpringAnimation.class]) {
            CASpringAnimation *sa = (CASpringAnimation *)a, *sb = (CASpringAnimation *)b;
            if (fabs(sa.mass - sb.mass) > 1e-3 ||
                fabs(sa.stiffness - sb.stiffness) > 1e-3 ||
                fabs(sa.damping - sb.damping) > 1e-3 ||
                fabs(sa.initialVelocity - sb.initialVelocity) > 1e-3) return NO;
        }
        if ([a isKindOfClass:CAKeyframeAnimation.class]) {
            CAKeyframeAnimation *ka = (CAKeyframeAnimation *)a, *kb = (CAKeyframeAnimation *)b;
            if (!valuesEqual(ka.values, kb.values) || !valuesEqual(ka.keyTimes, kb.keyTimes)) return NO;
        }
    }
    return YES;
}

static void syncHostLayer(CALayer *dst, CALayer *src) {
    if (!dst || !src) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGPointEqualToPoint(dst.anchorPoint, src.anchorPoint)) dst.anchorPoint = src.anchorPoint;
    if (!CGRectEqualToRect(dst.bounds, src.bounds)) dst.bounds = src.bounds;
    if (!CGPointEqualToPoint(dst.position, src.position)) dst.position = src.position;
    if (!CATransform3DEqualToTransform(dst.transform, src.transform)) dst.transform = src.transform;
    if (dst.speed != src.speed) dst.speed = src.speed;
    if (dst.timeOffset != src.timeOffset) dst.timeOffset = src.timeOffset;
    if (dst.beginTime != src.beginTime) dst.beginTime = src.beginTime;

    NSArray<NSString *> *srcKeys = src.animationKeys;
    NSArray<NSString *> *dstKeys = dst.animationKeys;
    if (!srcKeys.count) {
        if (dstKeys.count) [dst removeAllAnimations];
        [CATransaction commit];
        return;
    }
    NSMutableSet<NSString *> *wanted = dstKeys.count ? [NSMutableSet setWithCapacity:srcKeys.count] : nil;
    for (NSString *key in srcKeys) {
        CAAnimation *srcAnim = [src animationForKey:key];
        if (!srcAnim) continue;
        CAAnimation *existing = [dst animationForKey:key];
        if ([srcAnim isKindOfClass:CAPropertyAnimation.class]) {
            if (!isGeometryKeyPath(((CAPropertyAnimation *)srcAnim).keyPath)) continue;
            if (wanted) [wanted addObject:key];
            if (!animationsMatch(existing, srcAnim)) {
                CAAnimation *copy = [srcAnim copy];
                copy.delegate = nil;
                [dst addAnimation:copy forKey:key];
            }
            continue;
        }
        CAAnimation *filtered = copyGeometryAnimation(srcAnim);
        if (!filtered) continue;
        if (wanted) [wanted addObject:key];
        if (!animationsMatch(existing, filtered)) {
            [dst addAnimation:filtered forKey:key];
        }
    }
    if (dstKeys.count) {
        for (NSString *existingKey in dstKeys) {
            if (![wanted containsObject:existingKey]) {
                [dst removeAnimationForKey:existingKey];
            }
        }
    }
    [CATransaction commit];
}

@interface SGRPlayerMorph : NSObject
@property (nonatomic, readonly) CGFloat restY;
@property (nonatomic, readonly) CGRect card;
@property (nonatomic, readonly) BOOL masksStrip;
@property (nonatomic, readonly) BOOL syncsHost;
@property (nonatomic) BOOL closing;
@end

// Where the cover lands in Spotify's player. A player style (Theme/PlayerSkin.h) prints, sinks or turns it, so none flies there.
static CGRect coverTarget(UIView *overlay) {
    return SGRPlayerSkinShowing() ? CGRectNull : SGRPlayerCoverFrameIn(overlay);
}

@implementation SGRPlayerMorph {
    __weak UIView *_container;
    __weak UIView *_overlay;
    __weak UIView *_bar;
    UIView *_sheetHost, *_coverHost;
    UIView *_sheet;
    // The minimized transition grows a live glass surface that matches
    // the *real* NPV capsule, not a rendered image or a flat painted proxy.
    UIView *_miniGlass;
    UIView *_fieldFill;
    UIView *_miniDim;
    UIView *_playerFill;   // the glass sheet's color inside the player, standing in for the sheet while no glass shows
    CGFloat _lastGlassRadius;
    UIImageView *_miniContent;
    CGFloat _savedBarAlpha;
    BOOL _savedBarHidden;
    BOOL _hidBar;
    BOOL _savedOverlayClips, _savedOverlayClipsDirty;
    BOOL _miniMorph;
    BOOL _syncsHost;
    UIImageView *_cover;
    UIView *_coverClip;
    CALayer *_mask;
    // In a Jam (follow mode only): the mask on the stand-in or its picture, its strip part fading on the way open, and
    // a close's copy of the strip's glass, which fades by alpha.
    CALayer *_stripMask, *_stripPart;
    __weak UIView *_masked;
    __weak UIView *_stripPane;
    CGFloat _stripPaneAlpha;
    CGRect _card, _barArtwork, _barRest, _spotifyFrame;
    CGFloat _cardRadius, _spotifyAlpha, _restY;
    CGColorRef _overlayColor;
    BOOL _coverHidden;
    BOOL _lyricsThumbHidden;
    BOOL _attemptedLyricsThumbLayout;
    BOOL _attemptedCoverLayout;
    BOOL _tornDown;
    BOOL _follows;   // 9.1.90: Spotify animates the player's frame and alpha, which the morph then only reads
    UIColor *_lastFieldColor;
    UIColor *_opaqueFieldColor;
}

- (UIColor *)opaqueFieldColor:(UIColor *)fieldColor {
    if (!fieldColor) return nil;
    if (fieldColor != _lastFieldColor && ![fieldColor isEqual:_lastFieldColor]) {
        _lastFieldColor = fieldColor;
        _opaqueFieldColor = [fieldColor colorWithAlphaComponent:1];
    }
    return _opaqueFieldColor;
}

- (BOOL)syncsHost {
    return _syncsHost;
}

// Where the player's top edge rests when it has become the bar: 9.1.90's CompactOverlayTransition slides it down only
// that far (y 727 of 874), not off the screen.
- (CGFloat)restY {
    if (_syncsHost) {
        if (_restY > 0) return _restY;
        CGFloat rest = CGRectGetMinY(_card);
        if (SGRTabBarMinimized()) {
            CGFloat inlineShift = SGRNowPlayingBarInlineShift();
            if (inlineShift > 0 && inlineShift < rest * 0.25) rest -= inlineShift;
        }
        return rest;
    }
    return CGRectGetMinY(_card);
}

// 9.1.90's CompactOverlayTransition animates the player itself, so the morph follows where it is drawn. Spotify also
// crossfades its bar stand-in with the player at each end, on the render server, so the bar is in its place the moment
// the card lands even when the main thread stalls; the stand-in is left to Spotify unless hosting the minimized glass
// transition directly (_syncsHost).
- (void)followFrom:(UIView *)source npbFrame:(CGRect)npbFrame {
    _follows = YES;
    if (_syncsHost) {
        _restY = (!CGRectIsNull(npbFrame) && npbFrame.origin.y > 100) ? npbFrame.origin.y : 0;
        UIView *container = _container, *overlay = _overlay;
        if (container && overlay) {
            if (!_sheetHost) {
                _sheetHost = [UIView new];
                _sheetHost.userInteractionEnabled = NO;
                _sheetHost.backgroundColor = UIColor.clearColor;
                [container insertSubview:_sheetHost belowSubview:overlay];
            }
            if (_sheet && _sheet.superview != _sheetHost) {
                [_sheetHost addSubview:_sheet];
            }
            _playerFill = [UIView new];
            _playerFill.userInteractionEnabled = NO;
            _playerFill.backgroundColor = _fieldFill.backgroundColor;
            [overlay insertSubview:_playerFill atIndex:0];
        }
    } else if (!_miniMorph) {
        // Placed on screen by the display link, the sheet was a frame behind the player under a fast finger, a dark band over
        // its top. In the player it moves and fades with it.
        [_overlay insertSubview:_sheet atIndex:0];
    }
    UIView *coverCarrier = _coverClip ?: _cover;
    if (coverCarrier && (_syncsHost || !_miniMorph)) {
        _coverHost = [UIView new];
        _coverHost.userInteractionEnabled = NO;
        [_container insertSubview:_coverHost aboveSubview:_overlay];
        [_coverHost addSubview:coverCarrier];
    }
    // Next turn, once every hook on the transition's start has run: a close's glass copies (BarTransition.x) exist by
    // then whichever hook runs first. At either end the strip sits in the stand-in at Spotify's own alpha, so the turn
    // without the mask shows nothing new.
    if (!_syncsHost) {
        __weak SGRPlayerMorph *weak = self;
        __weak UIView *weakSource = source;
        dispatch_async(dispatch_get_main_queue(), ^{ [weak maskStripFrom:weakSource]; });
    }
}

- (void)maskStripFrom:(UIView *)source {
    if (_tornDown || !source) return;
    // In a Jam the stand-in is the whole bar, strip and card, and the sheet grows from the card alone: the strip fades
    // in the first quarter of an open, so it never stands beside the growing player. Its place comes from Spotify's bar
    // the stand-in copies, scaled to the stand-in, not from the card: Spotify has already set the stand-in's end frame.
    UIView *bar = _bar;
    CGRect strip = SGRNowPlayingStripFrameIn(source);
    if (CGRectIsNull(strip) || !bar) return;
    CGSize from = source.bounds.size, to = bar.bounds.size;
    CGFloat sx = from.width > 0 ? to.width / from.width : 1, sy = from.height > 0 ? to.height / from.height : 1;
    strip = CGRectIntersection(CGRectMake(strip.origin.x * sx, strip.origin.y * sy, strip.size.width * sx, strip.size.height * sy), bar.bounds);
    if (CGRectIsEmpty(strip)) return;
    // A close's stand-in is a picture over copies of the bar's glass (BarTransition.x), which a mask above them would
    // break: the mask goes on the picture alone, and the strip's copy of the glass fades by alpha.
    UIView *masked = bar;
    if ([bar isKindOfClass:UIImageView.class] && !((UIImageView *)bar).image && [bar.subviews.lastObject isKindOfClass:UIImageView.class]) {
        masked = bar.subviews.lastObject;
        for (UIView *pane in bar.subviews) {
            if (pane != masked && CGRectContainsPoint(strip, CGPointMake(CGRectGetMidX(pane.frame), CGRectGetMidY(pane.frame)))) _stripPane = pane;
        }
        _stripPaneAlpha = _stripPane.alpha;
    }
    if (masked.layer.mask) {
        _stripPane = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ SGLog(@"player morph: the bar's stand-in has a mask of its own, the Jam strip is not faded"); });
        return;
    }
    strip = [masked convertRect:strip fromView:bar];
    // Opaque but for the strip, above or below the card, which its own part covers at the fade's opacity.
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.frame = masked.bounds;
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:masked.bounds];
    [path appendPath:[UIBezierPath bezierPathWithRect:strip]];
    mask.path = path.CGPath;
    mask.fillRule = kCAFillRuleEvenOdd;
    _stripPart = [CALayer layer];
    _stripPart.backgroundColor = UIColor.blackColor.CGColor;
    _stripPart.frame = strip;
    [mask addSublayer:_stripPart];
    _stripMask = mask;
    _masked = masked;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    masked.layer.mask = mask;
    [CATransaction commit];
}

- (BOOL)masksStrip {
    return _stripMask != nil;
}

- (void)attachMiniContent:(UIImage *)image {
    if (!_syncsHost || !_miniMorph || !_sheet) return;
    if (image) {
        _miniContent = [[UIImageView alloc] initWithImage:image];
        _miniContent.userInteractionEnabled = NO;
        _miniContent.contentMode = UIViewContentModeScaleToFill;
        _miniContent.frame = CGRectMake(0, 0, _card.size.width, _card.size.height);
        _miniContent.clipsToBounds = YES;
        [_sheet addSubview:_miniContent];
    }
    if (_bar) {
        SGRTabBarStandInDropped(_bar);
        if (!_hidBar) {
            _savedBarAlpha = _bar.alpha;
            _savedBarHidden = _bar.hidden;
        }
        _bar.alpha = 0;
        _bar.hidden = YES;
        _hidBar = YES;
    }
}

- (instancetype)initWithContainer:(UIView *)container overlay:(UIView *)overlay bar:(UIView *)bar barRest:(CGRect)barRest {
    return [self initWithContainer:container overlay:overlay bar:bar barRest:barRest follows:NO];
}

- (instancetype)initWithContainer:(UIView *)container overlay:(UIView *)overlay bar:(UIView *)bar barRest:(CGRect)barRest follows:(BOOL)follows {
    CGFloat radius = 0;
    CGRect card = SGRNowPlayingCardFrameIn(container, &radius);
    if (CGRectIsNull(card) || CGRectIsEmpty(card)) return nil;
    if (!(self = [super init])) return nil;
    _container = container;
    _overlay = overlay;
    _bar = bar;
    _barRest = barRest;
    _card = card;
    _cardRadius = radius;
    _barArtwork = SGRNowPlayingArtworkFrameIn(container);
    _spotifyAlpha = overlay.alpha;

    // _miniMorph runs only on Legacy Glass when minimized (main's behavior on iOS < 26) or on 9.1.90 with
    // iOS 26 glass when the bar is minimized and stays so.
    BOOL keepMinimizedMorph = follows && SGRPlayerMeetsMinimizedBar();
    _miniMorph = (SGUseLegacyGlass() && SGRLegacyTabBarMinimized()) || keepMinimizedMorph;
    _syncsHost = keepMinimizedMorph;

    UIColor *fieldColor = SGRPlayerField().fieldColor;
    UIColor *sheetColor = (_syncsHost ? [self opaqueFieldColor:fieldColor] : fieldColor) ?: UIColor.blackColor;
    _sheet = [[UIView alloc] initWithFrame:card];
    _sheet.userInteractionEnabled = NO;
    _sheet.backgroundColor = _miniMorph ? UIColor.clearColor : sheetColor;
    _sheet.layer.cornerCurve = kCACornerCurveContinuous;
    _sheet.layer.cornerRadius = radius;
    _sheet.clipsToBounds = YES;
    if (_miniMorph) {
        if (SGUseLegacyGlass()) {
            // Preserve the SAME live glass material and darkening used by the
            // inline player. Only the presentation view is separate: reparenting
            // Spotify's real bar would break its own interactive transition.
            UIView *sourcePane = SGRNowPlayingBarGlassPane();
            SGLegacyGlassView *source = [sourcePane isKindOfClass:SGLegacyGlassView.class] ? (SGLegacyGlassView *)sourcePane : nil;
            SGLegacyGlassView *legacyGlass = [[SGLegacyGlassView alloc] initWithFrame:_sheet.bounds];
            legacyGlass.userInteractionEnabled = NO;
            legacyGlass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            legacyGlass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            legacyGlass.capsule = NO;
            legacyGlass.cornerRadius = radius;
            legacyGlass.clear = source ? source.clear : NO;
            legacyGlass.blurRadius = source ? source.blurRadius : 2;
            legacyGlass.magnification = source ? source.magnification : 1;
            legacyGlass.lensScale = source ? source.lensScale : 1;
            legacyGlass.sharp = source ? source.sharp : NO;
            legacyGlass.rimless = source ? source.rimless : NO;
            [_sheet addSubview:legacyGlass];
            _miniGlass = legacyGlass;
            _miniDim = SGRDarkenGlass(_miniGlass, &kMorphCardDimKey, radius, 0.63);
        } else {
            _miniGlass = SGGlassFor(_sheet, &kMorphCardGlassKey);
            // As the bar's own pane is now, dimmed or not.
            UIView *barPane = SGRNowPlayingBarGlassPane();
            if ([barPane isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)barPane).effect)
                ((UIVisualEffectView *)_miniGlass).effect = ((UIVisualEffectView *)barPane).effect;
            _miniGlass.userInteractionEnabled = NO;
            _miniGlass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            _miniGlass.frame = _sheet.bounds;
            _miniGlass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            SGShapeGlass(_miniGlass, radius, NO);
            _lastGlassRadius = radius;
        }
        // The player's colour takes over as the capsule becomes the NPV;
        // the live refracting glass is what is visible on the first frames.
        _fieldFill = [[UIView alloc] initWithFrame:_sheet.bounds];
        _fieldFill.backgroundColor = sheetColor;
        _fieldFill.userInteractionEnabled = NO;
        _fieldFill.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _fieldFill.layer.cornerCurve = kCACornerCurveContinuous;
        _fieldFill.layer.cornerRadius = radius;
        _fieldFill.alpha = 0;
        [_sheet addSubview:_fieldFill];
    }
    [container insertSubview:_sheet belowSubview:overlay];

    // The player's own paint is not a sublayer, so the content's transform would leave it where Spotify
    // put the player, a band below the sheet's top edge; the sheet paints instead.
    _overlayColor = CGColorRetain(overlay.layer.backgroundColor);
    overlay.layer.backgroundColor = NULL;

    _mask = [CALayer layer];
    _mask.backgroundColor = UIColor.blackColor.CGColor;
    _mask.cornerCurve = kCACornerCurveContinuous;
    if (_syncsHost) {
        _savedOverlayClips = overlay.clipsToBounds;
        _savedOverlayClipsDirty = YES;
        overlay.clipsToBounds = NO;
    }
    overlay.layer.mask = _mask;

    if (!_syncsHost && bar.superview == container) [container bringSubviewToFront:bar];

    UIImage *artwork = SGRNowPlayingArtwork(NULL, NULL);
    if (artwork && !CGRectIsNull(_barArtwork)) {
        _cover = [[UIImageView alloc] initWithImage:artwork];
        _cover.userInteractionEnabled = NO;
        _cover.contentMode = UIViewContentModeScaleAspectFill;
        _cover.clipsToBounds = YES;
        _cover.layer.cornerCurve = kCACornerCurveContinuous;
        if (_miniMorph) {
            // The moving artwork belongs to the SAME morphing capsule as the
            // material. Without this clip it can appear outside its glass.
            _coverClip = [[UIView alloc] initWithFrame:card];
            _coverClip.clipsToBounds = YES;
            _coverClip.layer.cornerCurve = kCACornerCurveContinuous;
            _coverClip.layer.cornerRadius = radius;
            _coverClip.userInteractionEnabled = NO;
            [container addSubview:_coverClip];
            [_coverClip addSubview:_cover];
        } else {
            [container addSubview:_cover];
        }
    }

    static NSUInteger logged;
    if (logged++ < 3) SGLog(@"player morph: card %@ r=%.0f, artwork %@, cover %@, screen r=%.0f", NSStringFromCGRect(card), radius,
                            NSStringFromCGRect(_barArtwork), _cover ? @"flown" : @"not flown", screenRadius());
    return self;
}

- (void)apply:(CGFloat)t {
    UIView *container = _container, *overlay = _overlay, *bar = _bar;
    if (!container || !overlay) return;
    t = MIN(1, MAX(0, t));
    _spotifyAlpha = overlay.alpha;
    _spotifyFrame = overlay.frame;

    if (_follows) {
        // Where Spotify's animation has the player now: its frame's model value is already the end. Not drawn yet (an
        // open's first frame), it is at the bar.
        CALayer *drawn = overlay.layer.presentationLayer;
        CGFloat defaultY = (_syncsHost && _closing) ? 0 : self.restY;
        _spotifyFrame = drawn ? drawn.frame : (CGRect){{_spotifyFrame.origin.x, defaultY}, _spotifyFrame.size};
    }
    CGRect full = container.bounds;
    CGRect sheet = lerpRect(_card, full, t);
    CGFloat radius = lerp(_cardRadius, screenRadius(), t);
    CGFloat scale = full.size.width > 0 ? sheet.size.width / full.size.width : 1;
    CGPoint origin = _follows ? _spotifyFrame.origin : CGPointMake(_spotifyFrame.origin.x, sheet.origin.y);
    CGSize size = overlay.bounds.size;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        overlay.layer.sublayerTransform = CATransform3DIdentity;
        if (self->_hidBar && bar) {
            if (!bar.hidden) bar.hidden = YES;
            if (bar.alpha > 0.001) bar.alpha = 0;
        }
        if (!self->_follows) overlay.frame = (CGRect){origin, self->_spotifyFrame.size};
        BOOL lyricsOpen = SGHidden(SGRKeyLyricsKeepOnMinimize) && SGRPlayerLyricsOpen();
        CGRect coverInPlayer = lyricsOpen ? SGRPlayerLyricsThumbFrameIn(overlay) : coverTarget(overlay);
        BOOL canAttemptLayout = lyricsOpen ? !self->_attemptedLyricsThumbLayout
                                           : (self->_syncsHost && !self->_attemptedCoverLayout);
        if (CGRectIsNull(coverInPlayer) && self->_cover && canAttemptLayout) {
            if (lyricsOpen) self->_attemptedLyricsThumbLayout = YES;
            else self->_attemptedCoverLayout = YES;
            [overlay setNeedsLayout];
            [overlay layoutIfNeeded];
            lyricsOpen = SGHidden(SGRKeyLyricsKeepOnMinimize) && SGRPlayerLyricsOpen();
            coverInPlayer = lyricsOpen ? SGRPlayerLyricsThumbFrameIn(overlay) : coverTarget(overlay);
        }

        // The sublayerTransform below moves the mask with the content, so the mask is the sheet in the player's own coordinates.
        CGFloat safeScale = MAX(0.01, scale);
        self->_mask.frame = CGRectMake(0, 0, sheet.size.width / safeScale, sheet.size.height / safeScale);
        self->_mask.cornerRadius = radius / safeScale;

        CGFloat coverSX = 1, coverSY = 1, coverAvgScale = 1;
        CGRect coverSheetRect = sheet;

        if (self->_syncsHost) {
            CGPoint ap = overlay.layer.anchorPoint;
            CGPoint anchor = CGPointMake(size.width * ap.x, size.height * ap.y);
            CGFloat sx = (size.width > 0 && self->_spotifyFrame.size.width > 1) ? MAX(0.05, self->_spotifyFrame.size.width / size.width) : 1.0;
            CGFloat sy = (size.height > 0 && self->_spotifyFrame.size.height > 1) ? MAX(0.05, self->_spotifyFrame.size.height / size.height) : 1.0;
            CGFloat avgScale = MAX(0.01, (sx + sy) * 0.5);
            CGFloat scaleX = safeScale / sx;
            CGFloat scaleY = safeScale / sy;
            CGPoint targetLocal = CGPointMake((sheet.origin.x - origin.x) / sx, (sheet.origin.y - origin.y) / sy);
            CGPoint shiftLocal = CGPointMake(targetLocal.x - anchor.x + scaleX * anchor.x,
                                             targetLocal.y - anchor.y + scaleY * anchor.y);
            CGRect sheetInHost = CGRectMake(targetLocal.x, targetLocal.y, sheet.size.width / sx, sheet.size.height / sy);
            CGFloat radiusInHost = radius / avgScale;

            overlay.layer.sublayerTransform = CATransform3DScale(CATransform3DMakeTranslation(shiftLocal.x, shiftLocal.y, 0), scaleX, scaleY, 1);

            self->_mask.opacity = self->_closing ? ramp(0.08, kPlayerShownAt, t) : 1.0;

            if (self->_sheetHost) syncHostLayer(self->_sheetHost.layer, overlay.layer);
            if (self->_coverHost) syncHostLayer(self->_coverHost.layer, overlay.layer);

            UIColor *opaqueColor = [self opaqueFieldColor:SGRPlayerField().fieldColor];
            if (opaqueColor && ![opaqueColor isEqual:self->_fieldFill.backgroundColor]) self->_fieldFill.backgroundColor = self->_playerFill.backgroundColor = opaqueColor;
            // Covers the same lag as in followFrom:.
            self->_playerFill.frame = self->_mask.frame;
            self->_sheet.hidden = t >= kPlayerShownAt;
            if (!self->_sheet.hidden) {
                self->_sheet.frame = sheetInHost;
                self->_sheet.layer.cornerRadius = radiusInHost;
                updateGlassSheet(self->_sheet, self->_miniGlass, self->_fieldFill, &self->_lastGlassRadius, radiusInHost, t);
                self->_sheet.alpha = 1;
                if (self->_miniContent) {
                    CGFloat contentW = self->_card.size.width / sx;
                    CGFloat contentH = self->_card.size.height / sy;
                    self->_miniContent.frame = CGRectMake((sheetInHost.size.width - contentW) * 0.5, 0, contentW, contentH);
                    self->_miniContent.alpha = 1 - ramp(0, 0.18, t);
                }
            }
            self->_coverClip.frame = sheetInHost;
            self->_coverClip.layer.cornerRadius = radiusInHost;

            coverSX = sx;
            coverSY = sy;
            coverAvgScale = avgScale;
            coverSheetRect = sheetInHost;
        } else {
            CGPoint middle = CGPointMake(size.width / 2, size.height / 2);
            CGPoint target = CGPointMake(sheet.origin.x - origin.x, sheet.origin.y - origin.y);
            // A point q of the player lands at middle + scale * (q - middle) + shift; the top left at target.
            CGPoint shift = CGPointMake(target.x - middle.x + scale * middle.x, target.y - middle.y + scale * middle.y);

            overlay.layer.sublayerTransform = CATransform3DScale(CATransform3DMakeTranslation(shift.x, shift.y, 0), scale, scale, 1);
            self->_mask.opacity = 1;
            if (!self->_follows) overlay.alpha = ramp(0.08, 0.55, t);

            BOOL inPlayer = self->_sheet.superview == overlay;
            self->_sheet.frame = inPlayer ? self->_mask.frame : sheet;
            self->_sheet.layer.cornerRadius = inPlayer ? 0 : radius;
            if (self->_coverHost) {
                syncHostLayer(self->_coverHost.layer, overlay.layer);
                coverSheetRect = (CGRect){target, sheet.size};
            }
            // The first open makes the field after the sheet, which was black until then.
            UIColor *fieldColor = SGRPlayerField().fieldColor;
            if (fieldColor && !self->_miniMorph && ![fieldColor isEqual:self->_sheet.backgroundColor]) self->_sheet.backgroundColor = fieldColor;
            if (self->_miniMorph && SGUseLegacyGlass()) {
                // Do NOT fade the entire sheet: it now contains real glass. Keep
                // its corner radius and the overlay's clipping mask identical.
                SGLegacyGlassView *legacyGlass = (SGLegacyGlassView *)self->_miniGlass;
                legacyGlass.frame = self->_sheet.bounds;
                legacyGlass.cornerRadius = radius;
                legacyGlass.alpha = 1 - ramp(0.20, 0.65, t);
                self->_miniDim.frame = legacyGlass.contentView.bounds;
                self->_miniDim.layer.cornerRadius = radius;
                self->_fieldFill.frame = self->_sheet.bounds;
                self->_fieldFill.layer.cornerRadius = radius;
                self->_fieldFill.alpha = ramp(0.12, 0.55, t);
                self->_sheet.alpha = 1;
                self->_coverClip.frame = sheet;
                self->_coverClip.layer.cornerRadius = radius;
            } else {
                self->_sheet.alpha = inPlayer ? 1 : ramp(0, 0.15, t);
            }
        }

        // The card's top edge is the sheet's.
        CGFloat rise = sheet.origin.y - self->_card.origin.y;
        if (bar && !self->_follows) {
            CGRect frame = bar.frame;
            frame.origin.y = self->_barRest.origin.y + rise;
            bar.frame = frame;
            bar.alpha = 1 - ramp(0, 0.25, t);
        } else if (self->_stripPart) {
            // Under Spotify's own crossfade of the stand-in, which stays its own.
            CGFloat strip = 1 - ramp(0, 0.25, t);
            self->_stripPart.opacity = strip;
            self->_stripPane.alpha = self->_stripPaneAlpha * strip;
        }

        if (self->_cover) {
            // Worked out relative to the sheet, so the cover stays on it the whole way rather than
            // heading for where the player's cover is while that is still below the screen.
            CGRect from = CGRectOffset(self->_barArtwork, -self->_card.origin.x, -self->_card.origin.y);
            // Hold whichever cover target is visible hidden while the stand-in flies.
            if (lyricsOpen) {
                if (self->_coverHidden) { SGRPlayerSetCoverHidden(NO); self->_coverHidden = NO; }
                if (!self->_lyricsThumbHidden) { SGRPlayerSetLyricsThumbHidden(YES); self->_lyricsThumbHidden = YES; }
            } else {
                if (self->_lyricsThumbHidden) { SGRPlayerSetLyricsThumbHidden(NO); self->_lyricsThumbHidden = NO; }
                if (!self->_coverHidden) { SGRPlayerSetCoverHidden(YES); self->_coverHidden = YES; }
            }
            if (CGRectIsNull(coverInPlayer)) {
                static dispatch_once_t missingCoverOnce;
                dispatch_once(&missingCoverOnce, ^{ SGLog(@"player morph: target cover frame not found (lyricsOpen=%d), skipping cover morph", lyricsOpen); });
                self->_cover.hidden = YES;
            } else {
                CGRect to = CGRectMake(coverInPlayer.origin.x * scale,
                                       coverInPlayer.origin.y * scale,
                                       coverInPlayer.size.width * scale,
                                       coverInPlayer.size.height * scale);
                self->_cover.hidden = NO;
                CGRect flying = lerpRect(from, to, t);
                self->_cover.frame = self->_coverClip
                    ? CGRectMake(flying.origin.x / coverSX, flying.origin.y / coverSY,
                                 flying.size.width / coverSX, flying.size.height / coverSY)
                    : CGRectMake(coverSheetRect.origin.x + flying.origin.x / coverSX,
                                 coverSheetRect.origin.y + flying.origin.y / coverSY,
                                 flying.size.width / coverSX, flying.size.height / coverSY);
                // Interpolate from the bar artwork's shape to the active player target (8pt lyrics thumbnail vs the scaled cover).
                CGFloat barRadius = SGRNowPlayingArtworkCornerRadius(from.size.width);
                CGFloat targetRadius = (lyricsOpen ? SGRRadiusCover : SGRPlayerCoverRadius() * SGRPlayerCoverScale()) * scale;
                self->_cover.layer.cornerRadius = lerp(barRadius, targetRadius, t) / coverAvgScale;
                // When lyrics are open, the 72pt thumbnail stays visible even over animated artwork unless controls auto-hid it.
                BOOL hidesAtTop = lyricsOpen ? !SGRPlayerLyricsThumbShown() : SGRPlayerMotionShowing();
                self->_cover.alpha = hidesAtTop ? 1 - ramp(0.6, 1, t) : 1;
            }
        }
    }];
    [CATransaction commit];
}

- (void)tearDown {
    _tornDown = YES;
    UIView *overlay = _overlay, *bar = _bar;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    overlay.layer.sublayerTransform = CATransform3DIdentity;
    if (overlay.layer.mask == _mask) overlay.layer.mask = nil;
    if (_savedOverlayClipsDirty) {
        overlay.clipsToBounds = _savedOverlayClips;
        _savedOverlayClipsDirty = NO;
    }
    UIView *masked = _masked, *pane = _stripPane;
    if (_stripMask && masked.layer.mask == _stripMask) masked.layer.mask = nil;
    pane.alpha = _stripPaneAlpha;
    _stripMask = nil;
    _stripPart = nil;
    _stripPane = nil;
    if (!_follows) overlay.alpha = _spotifyAlpha;
    if (overlay && !_follows) overlay.frame = _spotifyFrame;
    if (bar && _hidBar) {
        bar.alpha = _savedBarAlpha;
        bar.hidden = _savedBarHidden;
        _hidBar = NO;
    }
    if (!overlay.layer.backgroundColor) overlay.layer.backgroundColor = _overlayColor;
    CGColorRelease(_overlayColor);
    _overlayColor = NULL;
    if (_miniContent) {
        [_miniContent removeFromSuperview];
        _miniContent = nil;
    }
    [_sheetHost.layer removeAllAnimations];
    [_coverHost.layer removeAllAnimations];
    [_sheet removeFromSuperview];
    [_playerFill removeFromSuperview];
    [_sheetHost removeFromSuperview];
    [_coverClip removeFromSuperview];
    [_cover removeFromSuperview];
    [_coverHost removeFromSuperview];
    [CATransaction commit];
    if (_coverHidden) SGRPlayerSetCoverHidden(NO);
    if (_lyricsThumbHidden) SGRPlayerSetLyricsThumbHidden(NO);
    _coverHidden = NO;
    _lyricsThumbHidden = NO;
    _attemptedLyricsThumbLayout = NO;
    _attemptedCoverLayout = NO;
    _cover = nil;
    _sheet = nil;
    _sheetHost = nil;
    _coverClip = nil;
    _coverHost = nil;
    _miniGlass = nil;
    _fieldFill = nil;
    _playerFill = nil;
    _miniDim = nil;
    _mask = nil;
    _lastFieldColor = nil;
    _opaqueFieldColor = nil;
}

- (void)dealloc {
    CGColorRelease(_overlayColor);
    _overlayColor = NULL;
}

@end

static char kMorphKey;

static SGRPlayerMorph *morphFor(SPTBarOverlayPresentationTransition *transition, BOOL create) {
    SGRPlayerMorph *morph = objc_getAssociatedObject(transition, &kMorphKey);
    if (morph || !create || SGRReduceMotion()) return morph;
    id<UIViewControllerContextTransitioning> context = [transition transitioningContext];
    UIView *container = context.containerView, *overlay = [transition overlayView];
    if (!container || !overlay || overlay.superview != container) return nil;
    if (container.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular) return nil;
    morph = [[SGRPlayerMorph alloc] initWithContainer:container overlay:overlay bar:[transition barSnapshotView] barRest:[transition barFrame]];
    if (morph) objc_setAssociatedObject(transition, &kMorphKey, morph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return morph;
}

%hook SPTBarOverlayPresentationTransition
- (void)setProgress:(double)progress {
    %orig;
    SGRPlayerMorph *morph = morphFor(self, YES);
    [morph apply:[self progress]];
    // The real tab bar stays where it is, as on iOS 26, and Spotify's stand-in, which slides down with the player,
    // is dropped: below iOS 26 with legacy glass too, where BarTransition.x gives the real bar back.
    if (morph) {
        UIView *standIn = [self tabBarSnapshotView];
        standIn.alpha = 0;
        standIn.hidden = YES;   // its alpha is Spotify's to animate as well
        SGRTabBarStandInDropped(standIn);
    }
}

- (void)destroyTransitioningContext {
    SGRPlayerMorph *morph = morphFor(self, NO);
    if (morph) {
        [morph tearDown];
        objc_setAssociatedObject(self, &kMorphKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
}
%end

#pragma mark - 9.1.90

// 9.1.90 presents the player with MainUI_TabBarUIImpl.CompactOverlayTransition, a UIKit animator that moves the
// player up from below the screen (animateTransition:, and startInteractiveTransition: for a drag) with its own
// stand-ins (npbSnapshotView, tabBarSnapshotView; BarTransition.x). A display link reads how far up Spotify's animation
// has the player and morphs to match, so Spotify's frame, alpha and completion stay its own. It is let go once the
// transition is no longer interactive and the player has no animation left and holds still a few frames.
static const CFTimeInterval kGiveUp = 0.9;   // ticking with no move this long; UIKit's whole presentation runs about 0.5 s
// The first open after a launch lays the player out for some 0.4 s on the main thread while the animation runs on the
// render server: the morph was drawn at its start and its end only. An open waits at its start until two frames come this
// close together after the main queue's first turn, and no longer than kHoldMost.
static const CFTimeInterval kSteadyFrame = 0.04, kHoldMost = 1.5;
static const float kCloseSpeed = 1.5;         // how much faster than Spotify's a close it runs on its own plays

@interface SGRMorphFollower : NSObject
@property (nonatomic, strong) SGRPlayerMorph *morph;
@property (nonatomic, weak) UIView *container, *overlay;
@property (nonatomic, weak) id<UIViewControllerContextTransitioning> context;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) NSInteger still;
@property (nonatomic) CGFloat lastY, lastT;
@property (nonatomic) CGRect npbFrame;   // Spotify's bar frame, for the Jam close log
@property (nonatomic) CFTimeInterval settledSince;   // when it last moved or was driven by a finger, or began
@property (nonatomic) CFTimeInterval lastTick;
@property (nonatomic) BOOL sped;                     // the container's layer runs at kCloseSpeed until let go
@property (nonatomic) CFTimeInterval heldSince;      // an open's animation waits at its start since then, 0 when it runs
@property (nonatomic) BOOL closing, wasInteractive;
@property (nonatomic) BOOL departed;                 // the player has been seen away from the bar
@property (nonatomic) BOOL morphActive;
@end

// The container's clock runs at `speed` from now on, continuing from where its animations are.
static void runAtSpeed(CALayer *layer, float speed) {
    CFTimeInterval now = CACurrentMediaTime(), local = [layer convertTime:now fromLayer:nil];
    layer.speed = speed;
    layer.beginTime = layer.superlayer ? [layer.superlayer convertTime:now fromLayer:nil] : now;
    layer.timeOffset = local;
}

@implementation SGRMorphFollower
- (void)tick:(CADisplayLink *)link {
    UIView *container = self.container, *overlay = self.overlay;
    if (!container || !overlay || !overlay.window) {
        [self finish];
        return;
    }
    CALayer *drawn = overlay.layer.presentationLayer;
    CGFloat rest = self.morph.restY > 0 ? self.morph.restY : container.bounds.size.height;
    // Spotify 9.1.90 still parks its CompactOverlayTransition at the *expanded*
    // now-playing bar when a gesture is reversed. The legacy minimized card,
    // however, has been moved down into the tab row by InlineShift. Without
    // removing this shift from the progress denominator the lowest Spotify
    // presentation y (727 on the captured device) is read as progress 0.084,
    // so our sheet/avatar hover 67pt above the real compact card (y=794).
    // Use the real live inline shift, never a fixed 67pt correction.
    if (!self.morph.syncsHost && SGRLegacyTabBarMinimized()) {
        CGFloat inlineShift = SGRNowPlayingBarInlineShift();
        if (inlineShift > 0 && inlineShift < rest * 0.25)
            rest -= inlineShift;
    }
    // An open's first frame has no presentation layer yet and its model already holds the end; Spotify starts it at the bar.
    CGFloat y = drawn ? drawn.frame.origin.y : (self.morph.syncsHost && self.closing ? 0 : rest);
    self.lastT = rest > 0 ? MIN(1, MAX(0, 1 - y / rest)) : 1;
    [self.morph apply:self.lastT];
    CFTimeInterval now = CACurrentMediaTime();
    if (self.heldSince) {
        BOOL steady = self.lastTick && now - self.lastTick < kSteadyFrame;
        self.lastTick = now;
        if (!steady && now - self.heldSince < kHoldMost) return;
        runAtSpeed(container.layer, 1);
        self.heldSince = 0;
    }
    BOOL interactive = self.context.isInteractive;
    // A close dragged by a finger runs faster from the moment it is let go.
    if (self.closing && self.wasInteractive && !interactive && !self.sped) {
        runAtSpeed(container.layer, kCloseSpeed);
        self.sped = YES;
    }
    self.wasInteractive = interactive;
    BOOL moved = fabs(y - self.lastY) > 0.5;
    // A cancelled interactive open can leave a completed UIKit animation key
    // attached even though its presentation has already reached the bar.
    // Never wait for that stale key to disappear before restoring our masks.
    // Only once the player has left the bar: an open's first frames sit at the bar too, still easing out.
    if (self.lastT > 0.05) self.departed = YES;
    BOOL atRest = self.departed && !interactive && self.lastT < 0.003 && fabs(y - rest) < 1.5;
    BOOL moving = moved || interactive || (!atRest && overlay.layer.animationKeys.count > 0);
    self.lastY = y;
    self.still = moving ? 0 : self.still + 1;
    // Let go once still, or kGiveUp after it last moved whatever the layer holds: a mask and a transform left on the player
    // would keep its glass buttons from drawing. Counted from the last move and over ticks only, so a stall of the main
    // thread before the slide (a cold open's first layout) does not use it up. On a host-synced open, wait until the
    // overlay actually leaves the bar before counting stillness so pre-flight ticks never drop the morph early.
    if (interactive || moved || !self.settledSince || now - self.lastTick > kGiveUp / 4) self.settledSince = now;
    self.lastTick = now;
    BOOL settled = self.still >= 3 && (!self.morph.syncsHost || self.closing || self.departed);
    if (settled || now - self.settledSince > kGiveUp) [self finish];
}
- (void)finish {
    if (!self.link) return;
    static NSUInteger logged;
    BOOL wasSettled = self.still >= 3 && (!self.morph.syncsHost || self.closing || self.departed);
    if (logged++ < 3) SGLog(@"player morph: let go after %.2f s still, %@", CACurrentMediaTime() - self.settledSince, wasSettled ? @"settled" : @"given up");
    [self.link invalidate];
    self.link = nil;
    // A close Spotify has not finished goes on from where it is. Otherwise back to the real time, or the player's next
    // animation starts late by the hold.
    if (wasSettled || !self.closing) {
        CALayer *layer = self.container.layer;
        layer.speed = 1;
        layer.beginTime = layer.timeOffset = 0;
    } else if (self.sped) runAtSpeed(self.container.layer, 1);
    SGRPlayerLyricLineUpdate();   // its clock was laid against the held one
    // Whether a close in a Jam ends at t 0: Spotify parks the player at its bar frame's top, the strip's, and restY is the card's.
    if (self.closing && self.morph.masksStrip) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SGLog(@"player morph: Jam close ended, npbFrame %@, card %@, restY %.1f, last t %.3f", NSStringFromCGRect(self.npbFrame),
                  NSStringFromCGRect(self.morph.card), self.morph.restY, self.lastT);
        });
    }
    BOOL cancelledIntoMini = SGUseLegacyGlass() && SGRLegacyTabBarMinimized() &&
        self.lastT < 0.025 && self.morph != nil;
    if (self.morphActive) {
        self.morphActive = NO;
        SGRSetPlayerMorphActive(NO);
    }
    [self.morph tearDown];
    self.morph = nil;
    if (cancelledIntoMini) SGRNowPlayingBarRestoreLegacyCard();
}
- (void)dealloc {
    if (_morphActive) {
        _morphActive = NO;
        SGRSetPlayerMorphActive(NO);
    }
}
@end

static id ivarOf(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    return ivar ? object_getIvar(object, ivar) : nil;
}

static char kFollowerKey;
static __weak SGRMorphFollower *sg_activeFollower;

// A CGRect a Swift object keeps, read at its ivar's offset; CGRectNull without that ivar, or when it cannot be a CGRect
// (an Objective-C type other than one, or too little room in the object), and the class's ivars are then logged once.
static CGRect rectIvarOf(id object, const char *name) {
    Class cls = object_getClass(object);
    Ivar ivar = class_getInstanceVariable(cls, name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    BOOL fits = ivar && ivar_getOffset(ivar) >= 0 && (size_t)ivar_getOffset(ivar) + sizeof(CGRect) <= class_getInstanceSize(cls);
    if (fits && (!type || !*type || strncmp(type, "{CGRect", 7) == 0)) return *(CGRect *)((char *)(__bridge void *)object + ivar_getOffset(ivar));
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        NSMutableString *names = [NSMutableString string];
        for (unsigned int i = 0; i < count; i++) [names appendFormat:@" %s", ivar_getName(ivars[i])];
        free(ivars);
        SGLog(@"player morph: %@ has no CGRect %s, its ivars:%@", cls, name, names);
    });
    return CGRectNull;
}

static void followTransition(id transition, id<UIViewControllerContextTransitioning> context, UIImage *miniContent) {
    if (!context) return;
    UIView *container = context.containerView;
    if (container.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular) return;
    UIViewController *to = [context viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *overlay = to.isBeingPresented ? [context viewForKey:UITransitionContextToViewKey] : [context viewForKey:UITransitionContextFromViewKey];
    if (!overlay || overlay.superview != container) return;
    SGRMorphFollower *old = objc_getAssociatedObject(transition, &kFollowerKey);
    [old finish];
    SGRPlayerMorph *morph = [[SGRPlayerMorph alloc] initWithContainer:container overlay:overlay bar:ivarOf(transition, "npbSnapshotView") barRest:CGRectZero follows:YES];
    if (!morph) return;
    morph.closing = !to.isBeingPresented;
    CGRect npbFrame = morph.syncsHost ? rectIvarOf(transition, "npbFrame") : CGRectNull;
    [morph followFrom:ivarOf(transition, "npbView") npbFrame:npbFrame];
    if (morph.syncsHost) [morph attachMiniContent:miniContent];
    UIView *tabStandIn = ivarOf(transition, "tabBarSnapshotView");
    tabStandIn.alpha = 0;
    tabStandIn.hidden = YES;   // its alpha is Spotify's to animate as well
    SGRTabBarStandInDropped(tabStandIn);
    SGRMorphFollower *follower = [SGRMorphFollower new];
    follower.morph = morph;
    follower.morphActive = YES;
    SGRSetPlayerMorphActive(YES);
    follower.container = container;
    follower.overlay = overlay;
    follower.context = context;
    follower.lastY = CGFLOAT_MAX;
    if (SGRNowPlayingStripHeight() > 0) follower.npbFrame = morph.syncsHost ? npbFrame : rectIvarOf(transition, "npbFrame");
    // A close plays faster: its slide, its stand-ins and so the morph that follows them. One Spotify runs on its own
    // from the start, one dragged by a finger from when it is let go (tick:).
    follower.closing = !to.isBeingPresented;
    follower.wasInteractive = context.isInteractive;
    if (follower.closing && !context.isInteractive) {
        runAtSpeed(container.layer, kCloseSpeed);
        follower.sped = YES;
    } else if (!follower.closing && !context.isInteractive) {
        runAtSpeed(container.layer, 0);
        follower.heldSince = CACurrentMediaTime();
    }
    follower.link = [CADisplayLink displayLinkWithTarget:follower selector:@selector(tick:)];
    follower.link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
    [follower.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    objc_setAssociatedObject(transition, &kFollowerKey, follower, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sg_activeFollower = follower;
    [follower tick:follower.link];
    if (follower.heldSince) {
        // Two ticks can come right after each other before the layout, so they count from the next turn.
        follower.link.paused = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            follower.lastTick = 0;
            follower.link.paused = NO;
        });
    }
    static NSUInteger logged;
    if (logged++ < 3) SGLog(@"player morph: follows CompactOverlayTransition (%@)", to.isBeingPresented ? @"open" : @"close");
}

static void finishActiveFollowerForContext(id<UIViewControllerContextTransitioning> context) {
    SGRMorphFollower *active = sg_activeFollower;
    if (!active || !context) return;
    UIView *toView = [context viewForKey:UITransitionContextToViewKey];
    UIView *fromView = [context viewForKey:UITransitionContextFromViewKey];
    if (active.overlay == toView || active.overlay == fromView) [active finish];
}

#pragma mark - Reduce Motion

// Nothing travels: a picture of the window from before goes over it, Spotify's slide under the picture is over at once,
// and the picture fades. Spotify's animations, its stand-ins and its completion stay its own.
static const CFTimeInterval kDissolve = 0.2;
static const float kAtOnce = 100;   // Spotify's half second in 5 ms

static UIView *pictureOf(UIWindow *window) {
    UIView *picture = [window snapshotViewAfterScreenUpdates:NO];
    picture.userInteractionEnabled = NO;
    return picture;
}

static void dissolve(UIView *container, UIWindow *window, UIView *picture) {
    static NSUInteger latest;
    NSUInteger mine = ++latest;
    runAtSpeed(container.layer, kAtOnce);
    [window addSubview:picture];
    // The first open after a launch lays the player out for some 0.4 s in this turn, which the fade would lose.
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:kDissolve delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            picture.alpha = 0;
        } completion:^(BOOL finished) {
            [picture removeFromSuperview];
            // The container is shared: a close during the open's fade still needs its speed.
            if (mine != latest) return;
            CALayer *layer = container.layer;
            layer.speed = 1;
            layer.beginTime = layer.timeOffset = 0;
            SGRPlayerLyricLineUpdate();   // its clock was laid against the fast one
        }];
    });
}

// A drag moves the player with the finger, and what is left of the way when it is let go dissolves.
@interface SGRDragWatch : NSObject
@property (nonatomic, weak) id<UIViewControllerContextTransitioning> context;
@end

@implementation SGRDragWatch
- (void)tick:(CADisplayLink *)link {
    id<UIViewControllerContextTransitioning> context = self.context;
    if (context.isInteractive) return;
    [link invalidate];
    UIView *container = context.containerView;
    UIWindow *window = container.window;
    if (window) dissolve(container, window, pictureOf(window));
}
@end

static void dissolveTransition(id<UIViewControllerContextTransitioning> context, void (^spotify)(void)) {
    UIView *container = context.containerView;
    UIWindow *window = container.window;
    if (context.isInteractive || !window) {
        spotify();
        SGRDragWatch *watch = [SGRDragWatch new];
        watch.context = context;
        [[CADisplayLink displayLinkWithTarget:watch selector:@selector(tick:)] addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        return;
    }
    UIView *picture = pictureOf(window);
    spotify();
    dissolve(container, window, picture);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"player morph: Reduce Motion, the player dissolves"); });
}

%hook _TtC19MainUI_TabBarUIImpl24CompactOverlayTransition
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
    finishActiveFollowerForContext(context);
    if (SGRReduceMotion()) {
        dissolveTransition(context, ^{ %orig; });
        return;
    }
    UIImage *miniContent = captureMiniContentBeforeTransition(context);
    %orig;
    followTransition(self, context, miniContent);
}

- (void)startInteractiveTransition:(id<UIViewControllerContextTransitioning>)context {
    finishActiveFollowerForContext(context);
    if (SGRReduceMotion()) {
        dissolveTransition(context, ^{ %orig; });
        return;
    }
    UIImage *miniContent = captureMiniContentBeforeTransition(context);
    %orig;
    followTransition(self, context, miniContent);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"SPTBarOverlayPresentationTransition"]);
}
