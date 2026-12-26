// Player redesign: the cover sits on the field with continuous corners and a soft shadow, and shrinks
// back while playback is paused, the way the Music app's does. Spotify's lyric preview under it, and the cover's size
// beside it, are Spotify's, as its own lyrics setting has them, while the lyrics line is off (PlayerLyricLine.x).
//
// Tree (trees/clean/player/01.txt:36-43): CoverArtCellImpl > ... > CoverArtTiltView 354x354 > an
// ElementView the same size > ImageViewProxy > Encore.ImageView (clips) > UIImageView, with
// Lyrics_NPVContainerKit.LyricsContainerView under the tilt view. The ElementView is what gets the
// corners and the scale: the tilt view's own transform is left to the tilt Spotify gives it when the
// cover is inspected. The image clips, so the shadow is a plate of the Kit's behind it.
//
// A paused cover keeps its shrink while the player opens and closes: the morph flies the bar's cover to
// the frame the cover is drawn at, transform included (SGRPlayerCoverFrameIn), so it lands at the size it
// stays at. Holding it at full size through the transition made it land large and spring down after, or
// grow before a close.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"

static const CGFloat kPausedScale = 0.73;
// The Music app's two springs: a pause has no bounce, and play goes a tenth of the way too far and comes back.
typedef struct { CGFloat mass, stiffness, damping; } SGRCoverSpring;
static const SGRCoverSpring kShrink = {1, 132, 23}, kGrow = {2, 300, 28};
// Its shadow, playing and paused, as drawn.
typedef struct { CGFloat opacity, radius, drop; } SGRCoverShadow;
static const SGRCoverShadow kPlayingShadow = {0.45, 24, 12}, kPausedShadow = {0.12, 8, 4};
// The bar's 40pt cover lives in a tilt view of its own; the player's is 354.
static const CGFloat kCoverMinWidth = 200;

static char kPlateKey;
static NSHashTable<UIView *> *sg_tilts;
// The cover of each tilt view once found. A frame Spotify sets on a scaled view becomes its scaled
// size, leaving bounds that no longer match the tilt view's, so the cover is not looked for by size again.
static NSMapTable<UIView *, UIView *> *sg_covers;

// The size picked on the Player page or in Customize Player, and the paused shrink of it.
static CGFloat currentScale(void) {
    CGFloat size = SGRPlayerCoverSize() / 100.0;
    return SGPlayerState().isPaused && !SGRReduceMotion() ? size * kPausedScale : size;
}

static BOOL shrunk(void) {
    return SGPlayerState().isPaused && !SGRReduceMotion();
}

// `scale` is what the plate is drawn at. With a spring the shadow follows it: a layer's shadow takes no part in UIView's
// animations.
static void shade(SGRShadowPlate *plate, CGFloat scale, const SGRCoverSpring *spring) {
    CALayer *layer = plate.layer, *seen = layer.presentationLayer ?: layer;
    SGRCoverShadow to = shrunk() ? kPausedShadow : kPlayingShadow;
    CGFloat radius = to.radius / scale;
    CGSize offset = CGSizeMake(0, to.drop / scale);
    if (fabs(layer.shadowOpacity - to.opacity) < 0.001 && fabs(layer.shadowRadius - radius) < 0.01 && fabs(layer.shadowOffset.height - offset.height) < 0.01) return;
    NSDictionary<NSString *, id> *from = @{@"shadowOpacity": @(seen.shadowOpacity), @"shadowRadius": @(seen.shadowRadius), @"shadowOffset": @(seen.shadowOffset)};
    layer.shadowOpacity = to.opacity;
    layer.shadowRadius = radius;
    layer.shadowOffset = offset;
    for (NSString *key in from) {
        [layer removeAnimationForKey:key];
        if (!spring) continue;
        CASpringAnimation *follow = [CASpringAnimation animationWithKeyPath:key];
        follow.mass = spring->mass;
        follow.stiffness = spring->stiffness;
        follow.damping = spring->damping;
        follow.duration = follow.settlingDuration;
        follow.fromValue = from[key];
        [layer addAnimation:follow forKey:key];
    }
}

void SGRPlayerShadeCover(SGRShadowPlate *plate) {
    shade(plate, 1, NULL);
}

static BOOL isImageProxy(UIView *view) {
    static Class proxyClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ proxyClass = NSClassFromString(@"_TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy"); });
    return [view isKindOfClass:proxyClass];
}

// By its picture as well as its size: with large text there is no room for Spotify's lyric preview under a whole cover, and
// the cover is smaller than its tilt view from the first pass on, even with the preview hidden.
static BOOL isCover(UIView *view, UIView *tilt) {
    if ([view isKindOfClass:SGRShadowPlate.class]) return NO;
    return CGSizeEqualToSize(view.bounds.size, tilt.bounds.size) || isImageProxy(view.subviews.firstObject);
}

static UIView *coverIn(UIView *tilt) {
    UIView *cover = [sg_covers objectForKey:tilt];
    if (cover.superview == tilt) return cover;
    for (UIView *sub in tilt.subviews) {
        if (isCover(sub, tilt)) {
            [sg_covers setObject:sub forKey:tilt];
            return sub;
        }
    }
    return nil;
}

static BOOL inCoverCell(UIView *tilt) {
    static Class cell;
    if (!cell) cell = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl");
    for (UIView *v = tilt.superview; v; v = v.superview) {
        if ([v isKindOfClass:cell]) return YES;
    }
    return NO;
}

// Spotify's picture has corners of about 4 pt in its own pixels, which a square cover crops away.
static const CGFloat kSquareCrop = 1.01;

static void roundCover(UIView *cover, SGRShadowPlate *plate) {
    CGFloat radius = SGRPlayerCoverRadius();
    if (cover.layer.cornerRadius != radius) cover.layer.cornerRadius = radius;
    if (plate.cornerRadius != radius) plate.cornerRadius = radius;
    CATransform3D crop = radius == 0 ? CATransform3DMakeScale(kSquareCrop, kSquareCrop, 1) : CATransform3DIdentity;
    if (!CATransform3DEqualToTransform(cover.layer.sublayerTransform, crop)) cover.layer.sublayerTransform = crop;
}

static void scaleCover(UIView *tilt, CGFloat scale, const SGRCoverSpring *spring) {
    UIView *cover = coverIn(tilt);
    if (!cover) return;
    SGRShadowPlate *plate = SGRShadowPlateIn(tilt, &kPlateKey);
    CGAffineTransform transform = CGAffineTransformMakeScale(scale, scale);
    cover.transform = transform;
    plate.transform = transform;
    shade(plate, scale, spring);
}

#pragma mark - where the cover is

// The tilt view of the cover on screen: the queue is a cover per cell and the cells out of view are
// kept hidden (player/02.txt:521), so the one showing is the one in a window with nothing hidden over it. On the first
// open the cells off to the side are not hidden yet, so it must also sit across the screen, not a page off it.
static BOOL tiltIsShowing(UIView *tilt) {
    UIWindow *window = tilt.window;
    if (!window) return NO;
    if (!SGShownUnder(tilt, nil)) return NO;
    CGFloat middle = CGRectGetMidX([tilt convertRect:tilt.bounds toView:nil]);
    return middle >= 0 && middle <= CGRectGetWidth(window.bounds);
}

static UIView *showingTilt(void) {
    static __weak UIView *sg_lastTilt;
    UIView *last = sg_lastTilt;
    if (last && [sg_tilts containsObject:last] && tiltIsShowing(last)) return last;
    for (UIView *tilt in sg_tilts) {
        if (tilt == last) continue;
        if (tiltIsShowing(tilt)) {
            sg_lastTilt = tilt;
            return tilt;
        }
    }
    return nil;
}

UIView *SGRPlayerCoverList(void) {
    for (UIView *v = showingTilt(); v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class]) return v;
    }
    return nil;
}

CGRect SGRPlayerCoverFrameIn(UIView *host) {
    UIView *tilt = showingTilt();
    UIView *cover = coverIn(tilt);
    // The cover's own transform is the paused shrink, which is what the eye sees it at.
    return cover && host ? [host convertRect:cover.bounds fromView:cover] : CGRectNull;
}

UIImage *SGRPlayerCoverPicture(void) {
    UIView *cover = coverIn(showingTilt());
    if (CGRectIsEmpty(cover.bounds)) return nil;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:cover.bounds.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [cover.layer renderInContext:context.CGContext];
    }];
}

NSInteger SGRPlayerCoverSize(void) {
    return MAX(SGRPlayerCoverSizeLeast, MIN(100, SGInt(SGRKeyPlayerCoverSize, 100)));
}

BOOL SGRPlayerCoverFills(void) {
    return SGInt(SGRKeyPlayerCoverShape, 0) == 2 && UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
}

BOOL SGRPlayerCoverFillsFor(NSString *uri) {
    return SGRPlayerCoverFills() && ([uri hasPrefix:@"spotify:track:"] || [uri hasPrefix:@"spotify:local:"]);
}

CGFloat SGRPlayerCoverRadius(void) {
    return SGInt(SGRKeyPlayerCoverShape, 0) == 1 ? 0 : SGRRadiusArtwork;
}

CGFloat SGRPlayerCoverScale(void) {
    return currentScale();
}

CGRect SGRPlayerArtworkAreaIn(UIView *host) {
    UIView *tilt = showingTilt();
    if (!tilt || !host) return CGRectNull;
    // The band is the first view over the cover as wide as the player: the cover sits inset inside it
    // (01.txt:33-36, CoverArtCellImpl > UIView {0, 110, 402, 466.67} > UIView {24, 8, ...} > the tilt view).
    for (UIView *v = tilt.superview; v; v = v.superview) {
        if (v == host) break;
        if (v.bounds.size.width >= host.bounds.size.width - 1) return [host convertRect:v.bounds fromView:v];
    }
    return CGRectNull;
}

// The cover hidden for a stand-in, so the same one comes back if the list moved on meanwhile.
static __weak UIView *sg_hiddenCover;
static __weak UIView *sg_hiddenPlate;
// Asked for while no cover was laid out yet (the first open): the cover is hidden in the layout pass that makes it,
// so its first frame on screen is already hidden.
static BOOL sg_coverKeptHidden;

void SGRPlayerSetCoverHidden(BOOL hidden) {
    sg_hiddenCover.alpha = SGRReduceMotion() && SGPlayerState().isPaused ? 0.75 : 1;
    sg_hiddenPlate.alpha = 1;
    sg_hiddenCover = sg_hiddenPlate = nil;
    sg_coverKeptHidden = hidden;
    if (!hidden) return;
    UIView *tilt = showingTilt();
    UIView *cover = coverIn(tilt);
    if (!cover) return;
    UIView *plate = SGRShadowPlateIn(tilt, &kPlateKey);
    cover.alpha = 0;
    plate.alpha = 0;
    sg_hiddenCover = cover;
    sg_hiddenPlate = plate;
}

#pragma mark - the paused shrink

static void scaleEveryCover(BOOL animated) {
    CGFloat scale = currentScale();
    const SGRCoverSpring *spring = shrunk() ? &kShrink : &kGrow;
    NSArray<UIView *> *tilts = sg_tilts.allObjects;
    void (^apply)(void) = ^{
        for (UIView *tilt in tilts) {
            scaleCover(tilt, scale, animated && !SGRReduceMotion() ? spring : NULL);
            UIView *cover = coverIn(tilt);
            if (cover != sg_hiddenCover) cover.alpha = SGRReduceMotion() && SGPlayerState().isPaused ? 0.75 : 1;
        }
    };
    if (animated && SGRReduceMotion()) {
        SGRAnimate(SGRMotionRespond, apply, nil);
    } else if (animated) {
        UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:spring->mass stiffness:spring->stiffness damping:spring->damping initialVelocity:CGVectorMake(0, 0)];
        UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:timing];
        [animator addAnimations:apply];
        [animator startAnimation];
    } else {
        apply();
    }
}

void SGRPlayerCoverLookChanged(void) {
    for (UIView *tilt in sg_tilts) {
        UIView *cover = coverIn(tilt);
        if (cover) roundCover(cover, SGRShadowPlateIn(tilt, &kPlateKey));
    }
    scaleEveryCover(YES);
    SGRPlayerMotionFollowCover();
}

#pragma mark - hold to play faster

// Holding either side of the cover plays at kHoldSpeed until the finger lifts, and the speed set before
// comes back. The middle third is left alone, and a hold that starts to move is a swipe to the next track.
// It is a speed like the menu's, so with Pitch follows speed on (until switched off) it also plays an
// octave higher, the way a record does. The native look's copy is in Native/Player/PlayerGestures.x.
static const double kHoldSpeed = 2;
static char kHoldKey, kBadgeGlassKey;

@interface SGRCoverHold : UILongPressGestureRecognizer
@end

@implementation SGRCoverHold {
    UIView *_badge;
    UILabel *_badgeLabel;
    BOOL _badgeShown;
}

- (void)sgr_held {
    UIView *cover = self.view;
    if (self.state == UIGestureRecognizerStateBegan) {
        CGFloat x = [self locationInView:cover].x, third = cover.bounds.size.width / 3;
        if ((x > third && x < 2 * third) || !SGPlayerSpeedAllowed()) {
            self.enabled = NO;
            self.enabled = YES;   // cancels this hold
            return;
        }
        SGPlayerHoldSpeed(kHoldSpeed);
        SGPlayFeedback(SGFeedbackGrab);
        [self showBadge:YES on:cover];
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, SGL(@"Playing at 2 times speed"));
    } else if (self.state == UIGestureRecognizerStateEnded || self.state == UIGestureRecognizerStateCancelled
               || self.state == UIGestureRecognizerStateFailed) {
        SGPlayerHoldSpeed(0);
        [self showBadge:NO on:cover];
    }
}

// "2×" and a forward glyph on the Kit's glass capsule at the top of the cover while it is held. What fades
// is the glass's effect (SGRShowGlass), never an alpha over it; the capsule grows in from 0.9 with the Kit's
// press spring and goes with its exit, quicker than it came: the finger is already off the cover.
- (void)showBadge:(BOOL)shown on:(UIView *)cover {
    if (shown && !_badge) {
        _badgeLabel = [UILabel new];
        UIFont *font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        NSTextAttachment *arrows = [NSTextAttachment textAttachmentWithImage:[[UIImage systemImageNamed:@"forward.fill"
            withConfiguration:[UIImageSymbolConfiguration configurationWithFont:font]] imageWithTintColor:UIColor.whiteColor
            renderingMode:UIImageRenderingModeAlwaysOriginal]];
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:@"2×  "
            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: UIColor.whiteColor}];
        [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:arrows]];
        _badgeLabel.attributedText = text;
        _badgeLabel.textAlignment = NSTextAlignmentCenter;
        _badge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 92, 34)];
        _badge.userInteractionEnabled = NO;
        _badgeLabel.frame = _badge.bounds;
        _badgeLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_badge addSubview:_badgeLabel];
    }
    if (!_badge) return;
    _badgeShown = shown;
    UIView *badge = _badge, *label = _badgeLabel;
    // Made again by the Kit if Reduce Transparency changed: then it is a solid fill, which fades by alpha.
    UIView *shape = SGRGlassCapsuleInside(badge, &kBadgeGlassKey, badge.bounds.size, NO);
    void (^state)(BOOL) = ^(BOOL on) {
        SGRShowGlass(shape, on);
        label.alpha = on ? 1 : 0;
    };
    if (shown) {
        // Over the covers' list where a clip or a full width cover has taken their place: the list is masked then.
        UIView *host = SGRPlayerCoverReplaced() ? SGRPlayerCoverList().superview ?: cover : cover;
        if (badge.superview != host) {
            badge.center = [host convertPoint:CGPointMake(CGRectGetMidX(cover.bounds), 30) fromView:cover];
            state(NO);
            badge.transform = SGRReduceMotion() ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.9, 0.9);
            [host addSubview:badge];
        }
        // A fade alone under Reduce Motion, where the Kit's spring would be no animation at all.
        SGRAnimate(SGRReduceMotion() ? SGRMotionFade : SGRMotionPress, ^{
            state(YES);
            badge.transform = CGAffineTransformIdentity;
        }, nil);
    } else {
        SGRAnimate(SGRMotionExit, ^{ state(NO); }, ^(BOOL finished) {
            if (finished && !self->_badgeShown) [badge removeFromSuperview];
        });
    }
}

@end

static void watchHold(UIView *tilt) {
    if (objc_getAssociatedObject(tilt, &kHoldKey)) return;
    SGRCoverHold *hold = [[SGRCoverHold alloc] initWithTarget:nil action:nil];
    [hold addTarget:hold action:@selector(sgr_held)];
    hold.minimumPressDuration = 0.35;
    [tilt addGestureRecognizer:hold];
    objc_setAssociatedObject(tilt, &kHoldKey, hold, OBJC_ASSOCIATION_ASSIGN);
}

// Everything in it as large as it is.
static void fill(UIView *view) {
    for (UIView *part in view.subviews) if (!CGRectEqualToRect(part.frame, view.bounds)) part.frame = view.bounds;
}

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView
- (void)layoutSubviews {
    UIView *tilt = (UIView *)self;
    %orig;
    // The width first: the bar's and the pages' small tilt views skip the walk up to the cell.
    if (tilt.bounds.size.width < kCoverMinWidth || !inCoverCell(tilt)) return;
    UIView *cover = coverIn(tilt);
    if (!cover) return;
    [sg_tilts addObject:tilt];
    // Kept hidden, it is whichever cover is showing: the first open can lay out a second cell in its place. Not animated,
    // though this pass may run inside Spotify's transition.
    if (sg_coverKeptHidden && cover != sg_hiddenCover && showingTilt() == tilt) {
        [UIView performWithoutAnimation:^{ SGRPlayerSetCoverHidden(YES); }];
    }
    watchHold(tilt);
    SGRPlayerMotionCoverLaidOut();
    // The cover fills the tilt view (01.txt:37); bounds and center, unlike a frame, hold under the scale.
    CGRect bounds = tilt.bounds;
    CGPoint middle = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    if (!CGSizeEqualToSize(cover.bounds.size, bounds.size)) cover.bounds = (CGRect){cover.bounds.origin, bounds.size};
    if (!CGPointEqualToPoint(cover.center, middle)) cover.center = middle;
    // Its image is placed again for the new size (the ImageViewProxy hook below makes it fill the cover).
    for (UIView *image in cover.subviews) {
        if (!CGRectEqualToRect(image.frame, cover.bounds)) image.bounds = image.bounds, image.center = image.center;
        // And what that holds, which can have been laid out before it stood in the cover.
        if (!isImageProxy(image)) continue;
        fill(image);
        for (UIView *held in image.subviews) fill(held);
    }

    cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.clipsToBounds = YES;
    SGRShadowPlate *plate = SGRShadowPlateIn(tilt, &kPlateKey);
    roundCover(cover, plate);
    plate.bounds = cover.bounds;
    plate.center = cover.center;
    // The same value an animation in flight is heading to, so a layout pass never cuts one short.
    scaleCover(tilt, currentScale(), NULL);

    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"redesign player: cover %@ rounded %.0f with a shadow plate, scale %.2f", NSStringFromClass(cover.class), SGRPlayerCoverRadius(), currentScale()); });
}
%end

// The cover's image (ImageViewProxy > Encore.ImageView) keeps the size Spotify gave it for a cell with the preview,
// 317 in a 345 box on a track with lyrics, at the box's top left: the image sat off center with a blank band right
// and under it (issue #21). In the player's cover it fills the box the cover now is, whatever size it is given.
// Auto Layout places it through its bounds and center, a frame set by hand through its frame.
static UIView *coverOfImage(UIView *image) {
    UIView *box = image.superview;
    return box && coverIn(box.superview) == box ? box : nil;
}

%hook _TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy
- (void)setFrame:(CGRect)frame {
    UIView *box = coverOfImage((UIView *)self);
    %orig(box ? box.bounds : frame);
}
- (void)setBounds:(CGRect)bounds {
    UIView *box = coverOfImage((UIView *)self);
    %orig(box ? (CGRect){bounds.origin, box.bounds.size} : bounds);
}
- (void)setCenter:(CGPoint)center {
    UIView *box = coverOfImage((UIView *)self);
    %orig(box ? CGPointMake(CGRectGetMidX(box.bounds), CGRectGetMidY(box.bounds)) : center);
}
// What it holds keeps its own 317 unless it is laid out to this view's size again: the Encore image view here,
// and the image and placeholder in that (below).
- (void)layoutSubviews {
    %orig;
    UIView *proxy = (UIView *)self;
    if (!coverOfImage(proxy)) return;
    fill(proxy);
}
%end

// The proxy that holds this Encore image view, when that fills a cover as the player's does. Asked for every Encore image of
// the app.
static UIView *proxyOfImage(UIView *view) {
    UIView *proxy = view.superview;
    return isImageProxy(proxy) && coverOfImage(proxy) ? proxy : nil;
}

// Auto Layout gives it Spotify's size again after the proxy's pass: beside an iPad's page a cover of 275 showed a picture of 183.
%hook _TtCE15Encore_MediaKitO16EncoreFoundation6Encore9ImageView
- (void)setBounds:(CGRect)bounds {
    UIView *proxy = proxyOfImage((UIView *)self);
    %orig(proxy ? (CGRect){bounds.origin, proxy.bounds.size} : bounds);
}

- (void)setCenter:(CGPoint)center {
    UIView *proxy = proxyOfImage((UIView *)self);
    %orig(proxy ? CGPointMake(CGRectGetMidX(proxy.bounds), CGRectGetMidY(proxy.bounds)) : center);
}

- (void)layoutSubviews {
    %orig;
    UIView *view = (UIView *)self;
    UIView *proxy = proxyOfImage(view);
    if (!proxy) return;
    // The cover can grow around it with no new size from Auto Layout, whose own has not changed.
    if (!CGRectEqualToRect(view.frame, proxy.bounds)) view.frame = proxy.bounds;
    fill(view);
}
%end


@interface SGRPlayerArtworkWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerArtworkWatcher {
    NSInteger _paused;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _paused = -1;
    return self;
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSInteger paused = state.isPaused ? 1 : 0;
    if (paused == _paused) return;
    _paused = paused;
    scaleEveryCover(YES);
    static NSUInteger logged;
    if (logged++ < 3) SGLog(@"redesign player: state paused=%d loading=%d, %lu covers scaled", state.isPaused, state.isLoading, (unsigned long)sg_tilts.count);
}

@end

static SGRPlayerArtworkWatcher *sg_artworkWatcher;

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_tilts = [NSHashTable weakObjectsHashTable];
    sg_covers = [NSMapTable weakToWeakObjectsMapTable];
    sg_artworkWatcher = [SGRPlayerArtworkWatcher new];
    SGAddPlayerStateObserver(sg_artworkWatcher);
    SGRequireClasses(@[
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView",
        @"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl",
        @"_TtC22NowPlaying_ElementsKitP33_1D6A1393FEB35D7207F503DA17E7748E14ImageViewProxy",
        @"_TtCE15Encore_MediaKitO16EncoreFoundation6Encore9ImageView",
    ]);
}
