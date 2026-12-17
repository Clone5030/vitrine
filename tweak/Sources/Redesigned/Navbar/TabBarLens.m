#import "TabBarLens.h"
#import "TabBarKeyframeReduction.h"
#import "TabBarGeometry.h"
#import "TabBarLensStyle.h"
#import "Core/SGCore.h"
#import "Core/SGLegacyGlass.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRTokens.h"
#import <objc/runtime.h>

static char kLensPaneKey, kLensFilmKey;

// The raised lens differs from the capsule: almost no blur or colour lift in
// the middle, slightly reduced backdrop scale, and most of the refraction in
// the specular rim. The icons stay legible in the centre like on iOS 26.
// Apple keeps the content subtly smaller behind the lifted lens. The custom
// mesh permits 0.92 for a measurable, local backdrop reduction.
static const CGFloat kLensMagnification = SGRLegacyHeldMagnification;
static const CGFloat kLensHeldBlur = SGRLegacyHeldBlur, kLensRestBlur = 2;
static const CGFloat kLensHeldBend = SGRLegacyHeldBend;

// The held bubble is this much wider than the pill (and taller by 2 * heldOutset, so it stands out of the capsule's
// rim, as the system's does), and may be dragged this far past the first and the last tab.
static const CGFloat kLensGrow = SGRLegacyLensLiftWidth, kLensOverscroll = 8;
// Keep the same 8pt optical limit on both outer ends.
static const CGFloat kLensLeftOverscroll = 8;
// Optical glass, black base, selected-colour mask and inverse white cutout
// must share precisely one outline even when two adjacent icons fit inside it.
// The held lens keeps one width across the full tab row: no gap-dependent growth.
// The softer magnification and the closer item centers keep glyphs visible through it.
// Signed deformation: rightward motion spreads the bubble and lowers its height;
// leftward motion narrows it and raises its height. When the finger stops, a slow
// spring briefly reverses that shape before relaxing. A signed velocity (rather
// than its absolute value) is essential for the two directions to feel distinct.
static const CGFloat kLensStretchSpeed = 800, kLensDirectionalStretch = 0.115;
static const CGFloat kLensMaxDeform = 0.17, kLensVolume = 0.90, kLensMaxLag = 0.09;
// The surface tension: once the edges are near their targets, they pull each other back to the bubble's width, with
// a damper of their own, so a stretched bubble draws in and gives a small bounce rather than ringing. It is off
// while the bubble is chasing a finger (the stretch is what shows the chase), and fades in over the last
// kLensTensionReach points of the middle's distance.
static const CGFloat kLensTension = 150, kLensTensionRatio = 0.53, kLensTensionReach = 30;
// Slower body response than the moving edges: deceleration in either direction
// kicks the squash *opposite* to its moving shape, with a small damped rebound.
// Acceleration gives a much gentler kick so the lens does not jitter while dragged.
static const CGFloat kLensSquashOmega = 7.1, kLensSquashRatio = 0.54, kLensSquashKick = 0.0055;
static const CGFloat kLensPoke = 0.8;

typedef struct { CGFloat k, c; } SGRSpring;   // unit mass

static SGRSpring spring(CGFloat stiffness, CGFloat ratio) {
    return (SGRSpring){stiffness, 2 * ratio * sqrt(stiffness)};
}

static void stepEdge(CGFloat *x, CGFloat *v, CGFloat target, SGRSpring s, CGFloat dt) {
    CGFloat a = -s.k * (*x - target) - s.c * (*v);
    *v += a * dt;
    *x += *v * dt;
}

static CGFloat rubber(CGFloat x, CGFloat lo, CGFloat hi) {
    if (hi < lo) return x;
    if (x < lo) return lo - MIN(kLensLeftOverscroll, (lo - x) * 0.40);
    if (x > hi) return hi + MIN(kLensOverscroll, (x - hi) * 0.3);
    return x;
}

// CADisplayLink keeps its target, so the lens is held weakly by this and can go away.
@class SGRLegacyLens;
@interface SGRLensLink : NSObject
@property (nonatomic, weak) SGRLegacyLens *lens;
@end

@interface SGRLegacyLens ()
- (void)tick:(CADisplayLink *)link;
@end


@implementation SGRLensLink
- (void)tick:(CADisplayLink *)link {
    SGRLegacyLens *lens = self.lens;
    if (lens) [lens tick:link]; else [link invalidate];
}
@end

typedef struct { CGFloat L, R, vL, vR, lift, vLift, sq, vSq; } SGLensSample;
// One immutable pose for a frame, projected once from the lens host into
// every optical sibling. The refraction shader, tint and inverse white mask
// must never independently convert the host center while the host is scaled.
typedef struct {
    CGPoint hostCenter;
    CGPoint tintCenter;
    CGPoint normalCenter;
    CGFloat sx, sy;
} SGLensGeometry;

@interface SGRLegacyLens (Geometry)
- (SGLensGeometry)geometryForSample:(SGLensSample)sample;
- (void)updateNormalCutoutWithGeometry:(SGLensGeometry)geometry;
- (void)updateOuterEdgeGuardWithGeometry:(SGLensGeometry)geometry;
@end

static const CGFloat kPlayStep = 1.0 / 120;

// The mesh track is discrete. Preserve the existing 60Hz sampling when
// moving, but hold a sample longer when every skipped pose is almost the
// same. Do not decimate the spring, mask or material tracks.
static NSUInteger artworkNextKeyframe(const SGLensGeometry *poses,
                                      const SGLensSample *samples,
                                      NSUInteger i, NSUInteger end, CGSize baseSize) {
    NSUInteger next=MIN(end,i+2);
    CGFloat amount=MIN(1,MAX(0,samples[i].lift/0.55));
    const CGFloat cutoff=0.012;
    for (NSUInteger stride=4;stride<=6;stride+=2) {
        NSUInteger candidate=MIN(end,i+stride);
        if (candidate<=next) break;
        BOOL close=YES;
        for (NSUInteger j=i+1;j<=candidate;j++) {
            CGFloat a=MIN(1,MAX(0,samples[j].lift/0.55));
            if ((a<=cutoff)!=(amount<=cutoff)) { close=NO; break; }
            if (a<=cutoff && amount<=cutoff) continue;
            SGLensGeometry g=poses[j], first=poses[i];
            if (fabs(a-amount)>0.025 ||
                fabs(g.tintCenter.x-first.tintCenter.x)>0.45 ||
                fabs(g.tintCenter.y-first.tintCenter.y)>0.35 ||
                fabs(g.hostCenter.x-first.hostCenter.x)>0.45 ||
                fabs(g.sx-first.sx)*baseSize.width>0.45 ||
                fabs(g.sy-first.sy)*baseSize.height>0.35) { close=NO; break; }
        }
        if (!close) break;
        next=candidate;
    }
    return next;
}

static CAKeyframeAnimation *lensLinearScalarTrack(NSString *path,
                                                  NSArray<NSNumber *> *values,
                                                  CFTimeInterval duration,
                                                  double tolerance) {
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:path];
    NSUInteger count = values.count;
    NSMutableData *sampleData = [NSMutableData dataWithLength:count * sizeof(double)];
    NSMutableData *keepData = [NSMutableData dataWithLength:count * sizeof(bool)];
    double *samples = sampleData.mutableBytes;
    bool *keep = keepData.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) samples[i] = values[i].doubleValue;
    SGRReduceLinearKeyframes(samples, count, 1, &tolerance, keep);
    NSMutableArray<NSNumber *> *compact = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *times = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        if (!keep[i]) continue;
        [compact addObject:values[i]];
        [times addObject:@(count > 1 ? (CGFloat)i / (count - 1) : 0)];
    }
    if (compact.count < count) {
        animation.values = compact;
        animation.keyTimes = times;
    } else {
        animation.values = values;
    }
    animation.duration = duration;
    animation.calculationMode = kCAAnimationLinear;
    return animation;
}


@implementation SGRLegacyLens {
    UIView *_rest;
    UIView *_pane;
    UIView *_film;
    // The same diagonal, masked glass glare as SGGlassThumbView.
    // The capsule-shaped mask follows this view's exact bounds and transform;
    // it never draws an independent oversize white stroke.
    CAGradientLayer *_glare;
    CAShapeLayer *_glareMask;
    CAShapeLayer *_perimeter;
    // A sibling ABOVE the selected artwork. The glass itself stays behind
    // the glyphs for correct refraction, but the hairline reflection must not
    // be occluded by the tab bar's selected-content view.
    CALayer *_rimOverlay;
    CAGradientLayer *_longSpecular;
    CAShapeLayer *_specularMask;
    CAGradientLayer *_fingerHighlight;
    CGFloat _touchStartX, _touchAnchorX, _touchLastX;
    CFTimeInterval _touchDownTime;
    BOOL _needsQuickTapLift;
    NSUInteger _highlightGeneration;
    __weak UIView *_restAbove;
    CADisplayLink *_link;
    // The two edges: where they are, how fast they go and where they are going.
    CGFloat _L, _R, _vL, _vR, _tL, _tR;
    CGFloat _lift, _vLift, _liftTarget;
    // The squash spring and the speed it last saw (see kLensSquashKick).
    CGFloat _sq, _vSq, _prevSpeed;
    CGFloat _minCenter, _maxCenter;
    CALayer *_tintMask;
    CAShapeLayer *_normalCutout;
    BOOL _normalCutoutPathValid;
    CGRect _normalCutoutBounds, _normalCutoutHole;
    // Only the outward crescent is attenuated at Home/Create: otherwise the
    // lens samples and bends the *capsule's* outside border. No change to the
    // center of the lens or to the inward refracting edge.
    CAGradientLayer *_outerEdgeGuard;
    BOOL _outerGuardColorsValid;
    CGFloat _outerGuardLeft, _outerGuardRight;
    // The selected glyphs are now warped directly, not sampled over a
    // second translucent copy. The parent still owns the capsule mask.
    __weak CALayer *_artworkMeshLayer;
    BOOL _artworkMeshUnavailable;
    // Per-lens, bounded cache. Meshes are immutable after construction.
    NSCache<NSData *, id> *_artworkMeshCache;
    id _lastAppliedArtworkMesh;
    // Independent refraction of the 0.92x platter; never samples glyphs.
    SGLegacyGlassView *_platterEdgePane;
    CAGradientLayer *_platterEdgeMask;
    BOOL _platterMaskColorsValid;
    CGFloat _platterMaskLeft, _platterMaskRight;
    BOOL _glassOn;
    NSUInteger _pulseGeneration;
    // A bubble nobody holds is not run frame by frame on the main thread, which a tab loading under it would stall
    // (the glass froze for as long as the page took). Its whole run is worked out at once and handed to Core
    // Animation as keyframes: the same springs, played where the main thread cannot hold them up.
    NSData *_playback;            // SGLensSample[]
    CFTimeInterval _playStart;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.opaque = NO;
    // A single rounded clip is shared by all optical sublayers; no glow or
    // backdrop may leak past the visible lifted bubble.
    self.clipsToBounds = YES;
    self.layer.cornerCurve = kCACornerCurveCircular;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _heldOutset = SGRLegacyLensLiftOutset;
    _rest = [UIView new];
    // Apple's resting selection is lighter than its surrounding dark platter.
    // In fallback chrome mode (Legacy Liquid Glass off) invert that balance
    // so the platter is the lighter surface and the selection reads darker.
    _rest.backgroundColor = SGUseLegacyGlass()
        ? [UIColor colorWithWhite:1 alpha:0.17]
        : [UIColor colorWithWhite:0 alpha:0.38];
    _rest.layer.cornerCurve = kCACornerCurveCircular;
    [self addSubview:_rest];
    _pane = SGGlassFor(self, &kLensPaneKey);
    _pane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [UIView performWithoutAnimation:^{ SGRShowGlass(self->_pane, NO); }];
    _film = SGRGlassFilm(self, &kLensFilmKey, _pane, 0);
    _film.alpha = 0;
    // No large white overlay: glass highlights are limited to thin curves.
    _film.backgroundColor = UIColor.clearColor;
    _film.userInteractionEnabled = NO;
    _glare = [CAGradientLayer layer];
    _glare.name = @"Vitrine.LegacyLensDynamicGlare";
    _glareMask = [CAShapeLayer layer];
    _perimeter = [CAShapeLayer layer];
    _perimeter.name = @"Vitrine.LegacyLensFullPerimeter";
    _longSpecular = [CAGradientLayer layer];
    _longSpecular.name = @"Vitrine.LegacyLensLongSpecular";
    _specularMask = [CAShapeLayer layer];
    // The compact circle and full lens now draw the same diagonal specular
    // along the exact silhouette rather than maintaining separate strokes.
    SGRLegacyConfigureDirectionalRim(_glare, _glareMask, _perimeter,
                                      _longSpecular, _specularMask);
    _glare.opacity = 0;
    _perimeter.opacity = 0;
    _longSpecular.opacity = 0;
    _rimOverlay = [CALayer layer];
    _rimOverlay.name = @"Vitrine.LegacyLensAboveTabsRim";
    _rimOverlay.zPosition = 100;
    _rimOverlay.masksToBounds = YES;
    _rimOverlay.cornerCurve = kCACornerCurveCircular;
    [_rimOverlay addSublayer:_perimeter];
    [_rimOverlay addSublayer:_glare];
    [_rimOverlay addSublayer:_longSpecular];
    // The press feedback follows the touch's highlighted state, as in
    // the glass bar button reference. Unlike its non-glass button scale,
    // this is a local luminance cue: the tab bar already animates its scale.
    _fingerHighlight = [CAGradientLayer layer];
    _fingerHighlight.name = @"Vitrine.LegacyLensFingerHighlight";
    _fingerHighlight.type = kCAGradientLayerRadial;
    _fingerHighlight.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.27].CGColor,
                                 (id)[UIColor colorWithWhite:1 alpha:0.10].CGColor,
                                 (id)UIColor.clearColor.CGColor];
    _fingerHighlight.locations = @[@0, @0.42, @1];
    _fingerHighlight.opacity = 0;
    _fingerHighlight.zPosition = 1;
    [self.layer addSublayer:_fingerHighlight];
    return self;
}

// Keep touch feedback independent of the lift spring. A quick tap can
// finish before the glass reaches full height; the light must still appear
// immediately and fade from its *current* value when the finger lifts.
- (void)setFingerHighlightPressed:(BOOL)pressed {
    ++_highlightGeneration;
    CGFloat from = _fingerHighlight.presentationLayer
        ? _fingerHighlight.presentationLayer.opacity : _fingerHighlight.opacity;
    CGFloat to = pressed ? 1.0 : 0.0;
    [_fingerHighlight removeAnimationForKey:@"vitrine.legacyFingerHighlight"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fingerHighlight.opacity = to;
    [CATransaction commit];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(from);
    fade.toValue = @(to);
    fade.duration = pressed ? 0.065 : 0.14;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [_fingerHighlight addAnimation:fade forKey:@"vitrine.legacyFingerHighlight"];
}

- (BOOL)refracting { return _glassOn; }

- (void)dealloc {
    [_link invalidate];
}

static BOOL bubbles(void);

// The expanded tab-bar host animates its *sublayerTransform* (1.057x), not
// the individual views. UIKit convertPoint: from that host into one of its
// immediate children inverses the host scale, even though both the lens and
// the selected-content copy are siblings under the very same transform.
// As a result, nested glyph refraction and the tint/cutout masks drift towards
// the middle by (hostMidX - lensMidX) * (1 - 1/1.057) while pressed.
// For untransformed direct children, map their frame origins instead: this
// preserves the shared host coordinates and the same animation on every pane.
static CGPoint SGRLensPointInHostChild(UIView *host, UIView *child, CGPoint point) {
    if (!host || !child) return point;
    if (child.superview == host && CGAffineTransformIsIdentity(child.transform)) {
        return CGPointMake(point.x - CGRectGetMinX(child.frame) + CGRectGetMinX(child.bounds),
                           point.y - CGRectGetMinY(child.frame) + CGRectGetMinY(child.bounds));
    }
    return [host convertPoint:point toView:child];
}

// The UITabBar's bounds are not the rendered platter boundary. The visible
// capsule may be narrower or shifted while Spotify lays out the buttons.
// Sample its actual rectangle so refracting panes cannot see its outer rail.
static UIView *SGRLensPlatterInHost(UIView *host, UIView *fallback) {
    for (UIView *child in host.subviews)
        if ([child.accessibilityIdentifier isEqualToString:@"Vitrine.LegacyTabBarCapsule"])
            return child;
    return fallback;
}

- (void)ensurePlatterEdgePane {
    UIView *host = self.superview;
    if (!host || !bubbles()) return;
    if (!_platterEdgePane) {
        // This pane is BELOW both glyph groups, but ABOVE the primary
        // magnified glass. It bends the reduced tab-bar surface itself.
        _platterEdgePane = [SGLegacyGlassView new];
        _platterEdgePane.userInteractionEnabled = NO;
        _platterEdgePane.accessibilityElementsHidden = YES;
        _platterEdgePane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        _platterEdgePane.capsule = YES;
        _platterEdgePane.clear = YES;
        _platterEdgePane.blurRadius = 0.48;
        _platterEdgePane.magnification = 1.0;
        _platterEdgePane.lensScale = 1.06;
        _platterEdgePane.lateralRefraction = YES;
        // Reach the top and bottom edges of the already reduced platter
        // without distorting the icons or the full-length straight rails.
        _platterEdgePane.lateralVerticalReach = 0.28;
        _platterEdgePane.sharp = YES;
        _platterEdgePane.rimless = YES;
        _platterEdgePane.alpha = 0;
        _platterEdgePane.layer.zPosition = 0;
        _platterEdgeMask = [CAGradientLayer layer];
        _platterMaskColorsValid = NO;
        _platterEdgeMask.masksToBounds = YES;
        _platterEdgeMask.cornerCurve = kCACornerCurveCircular;
        _platterEdgeMask.startPoint = CGPointMake(0, 0.5);
        _platterEdgeMask.endPoint = CGPointMake(1, 0.5);
        // The reduced platter has a broader edge than individual glyphs.
        // Its refraction stays wide even when glyph reflection is narrowed.
        _platterEdgeMask.locations = @[@0, @0.10, @0.25, @0.39, @0.61, @0.75, @0.90, @1];
        _platterEdgePane.layer.mask = _platterEdgeMask;
        // Host-level sibling: inside the lifted lens the backdrop sampled
        // its own composite, not the 0.92x capsule in the actual tab host.
        // A sibling just above the main lens sees the reduced platter below
        // it, while remaining below the ordinary and accent glyph groups.
    }
    [self syncPlatterEdgeStack];
}

// Keep the platter optics below the separate transparent artwork.
- (void)syncPlatterEdgeStack {
    UIView *host = self.superview;
    if (!host) return;
    if (_platterEdgePane) {
        // UIKit may reorder siblings on late tab layout: restore the optical
        // sibling between the main scaled glass and both glyph groups.
        [host insertSubview:_platterEdgePane aboveSubview:self];
    }
}

- (UIView *)selectedArtwork {
    for (UIView *child in _tintOverlay.subviews)
        if ([child.accessibilityIdentifier isEqualToString:@"Vitrine.LegacySelectedArtwork"]) return child;
    return nil;
}

// A mesh on a container flattens its children into an intermediate
// texture, even when the source glyphs are vectors. Explicitly allocate
// that texture at the current display scale instead of CALayer's default
// 1x rasterizationScale. Scope the cache to the artwork, never the glass.
// Called inside the same disabled-actions transaction as the mesh update.
- (void)prepareArtworkRasterization:(CALayer *)layer {
    UIView *artwork = [self selectedArtwork];
    CGFloat scale = artwork.window.screen.scale;
    if (scale <= 0) scale = self.window.screen.scale;
    if (scale <= 0) scale = UIScreen.mainScreen.scale;
    scale = MAX(1, scale);
    if (layer.contentsScale != scale) layer.contentsScale = scale;
    if (layer.rasterizationScale != scale) layer.rasterizationScale = scale;
    if (![layer.magnificationFilter isEqualToString:kCAFilterLinear])
        layer.magnificationFilter = kCAFilterLinear;
    if (![layer.minificationFilter isEqualToString:kCAFilterLinear])
        layer.minificationFilter = kCAFilterLinear;
    if (!layer.shouldRasterize) layer.shouldRasterize = YES;
}

- (void)clearArtworkMesh {
    _lastAppliedArtworkMesh = nil;
    CALayer *layer = _artworkMeshLayer;
    if (!layer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer removeAnimationForKey:@"lens.artworkMesh"];
    @try { [layer setValue:nil forKey:@"meshTransform"]; }
    @catch (__unused NSException *exception) {}
    layer.shouldRasterize = NO;
    [CATransaction commit];
    _artworkMeshLayer = nil;
}

- (id)artworkMeshForGeometry:(SGLensGeometry)geometry amount:(CGFloat)amount {
    UIView *artwork = [self selectedArtwork];
    if (!artwork || _artworkMeshUnavailable) return nil;
    // Artwork is an untransformed child covering the selected host bounds.
    // Use the already projected tint centre, not another host conversion.
    CGPoint center = CGPointMake(geometry.tintCenter.x-CGRectGetMinX(artwork.frame),
                                 geometry.tintCenter.y-CGRectGetMinY(artwork.frame));
    CGFloat width=self.bounds.size.width*geometry.sx, height=self.bounds.size.height*geometry.sy;
    CGRect rect=CGRectMake(center.x-width/2,center.y-height/2,width,height);
    UIView *bar=SGRLensPlatterInHost(self.superview,_normalContent);
    CGFloat left=1,right=1;
    if (bar && self.superview) {
        CGRect platter=[bar convertRect:bar.bounds toView:self.superview];
        left=MAX(0,MIN(1,(geometry.hostCenter.x-width/2-CGRectGetMinX(platter)-20)/18));
        right=MAX(0,MIN(1,(CGRectGetMaxX(platter)-geometry.hostCenter.x-width/2-20)/18));
    }
    // Keep actual optical inputs untouched. The key permits reuse only
    // within 1/8pt of a previous rect and 1/128 of its optical gains.
    // Base sizes are exact, so resizing/rotation cannot reuse an old grid.
    CGSize size=artwork.bounds.size, opticalSize=self.bounds.size;
    CGFloat keyValues[] = { size.width,size.height,opticalSize.width,opticalSize.height,
        round(rect.origin.x*8),round(rect.origin.y*8),
        round(rect.size.width*8),round(rect.size.height*8),
        round(left*128),round(right*128),round(amount*128),amount==0 ? 1 : 0 };
    NSData *key=[NSData dataWithBytes:keyValues length:sizeof(keyValues)];
    if (!_artworkMeshCache) {
        _artworkMeshCache=[NSCache new];
        _artworkMeshCache.countLimit=48;
        // Approximate storage (vertex/face arrays plus object overhead).
        _artworkMeshCache.totalCostLimit=6*1024*1024;
    }
    id mesh=[_artworkMeshCache objectForKey:key];
    if (mesh) {
        return mesh;
    }
    mesh=SGLegacyTabArtworkMesh(size,rect,opticalSize,left,right,amount);
    if (mesh) [_artworkMeshCache setObject:mesh forKey:key cost:128*1024];
    return mesh;
}

- (void)applyArtworkMeshForGeometry:(SGLensGeometry)geometry amount:(CGFloat)amount {
    CALayer *layer = [self selectedArtwork].layer;
    if (!layer || _artworkMeshUnavailable) return;
    if (_artworkMeshLayer && _artworkMeshLayer != layer) [self clearArtworkMesh];
    if (![layer respondsToSelector:NSSelectorFromString(@"setMeshTransform:")]) {
        _artworkMeshUnavailable=YES;
        return;
    }
    if (!_glassOn || amount <= 0.001) {
        // Do not remove a release keyframe when UIKit lays out the final
        // model pose while the render server is still playing the spring.
        if (_artworkMeshLayer && (_lastAppliedArtworkMesh ||
            (layer.shouldRasterize && ![layer animationForKey:@"lens.artworkMesh"]))) {
            _lastAppliedArtworkMesh=nil;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            @try { [layer setValue:nil forKey:@"meshTransform"]; }
            @catch (__unused NSException *exception) {}
            // A release keyframe still needs the Retina texture even if
            // UIKit has already laid out its final, unwarped model pose.
            if (![layer animationForKey:@"lens.artworkMesh"])
                layer.shouldRasterize = NO;
            [CATransaction commit];
        }
        return;
    }
    id mesh = [self artworkMeshForGeometry:geometry amount:amount];
    if (!mesh) return;
    // Do not reassign the same private mesh or invalidate the texture on
    // repeated layouts/settled finger events. Never skip a new owner or
    // an interrupted render-server playback.
    if (_artworkMeshLayer==layer && _lastAppliedArtworkMesh==mesh &&
        layer.shouldRasterize && ![layer animationForKey:@"lens.artworkMesh"]) {
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [self prepareArtworkRasterization:layer];
        [layer setValue:mesh forKey:@"meshTransform"];
        if ([layer valueForKey:@"meshTransform"]) {
            _artworkMeshLayer=layer;
            _lastAppliedArtworkMesh=mesh;
        } else {
            _lastAppliedArtworkMesh=nil;
            _artworkMeshUnavailable=YES;
            layer.shouldRasterize=NO;
        }
    } @catch (__unused NSException *exception) {
        _lastAppliedArtworkMesh=nil;
        _artworkMeshUnavailable=YES;
        @try { [layer setValue:nil forKey:@"meshTransform"]; }
        @catch (__unused NSException *ignored) {}
        layer.shouldRasterize=NO;
    }
    [CATransaction commit];
}

- (void)updatePlatterEdgeMaskLeft:(CGFloat)left right:(CGFloat)right {
    if (!_platterEdgeMask) return;
    CGRect bounds = _platterEdgePane.bounds;
    CGFloat radius = CGRectGetHeight(bounds) / 2;
    BOOL frameChanged = !CGRectEqualToRect(_platterEdgeMask.frame, bounds);
    BOOL radiusChanged = _platterEdgeMask.cornerRadius != radius;
    // The mask is owned exclusively by this lens. Skip exact repeats only;
    // in the transition band every distinct clearance still updates colors.
    BOOL colorsChanged = !_platterMaskColorsValid ||
        _platterMaskLeft != left || _platterMaskRight != right;
    if (!frameChanged && !radiusChanged && !colorsChanged) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (frameChanged) _platterEdgeMask.frame = bounds;
    if (radiusChanged) _platterEdgeMask.cornerRadius = radius;
    if (colorsChanged) {
        id leftColor = (id)[UIColor colorWithWhite:1 alpha:left].CGColor;
        id rightColor = (id)[UIColor colorWithWhite:1 alpha:right].CGColor;
        _platterEdgeMask.colors = @[
            leftColor, leftColor,
            (id)[UIColor colorWithWhite:1 alpha:left * 0.55].CGColor,
            (id)UIColor.clearColor.CGColor,
            (id)UIColor.clearColor.CGColor,
            (id)[UIColor colorWithWhite:1 alpha:right * 0.55].CGColor,
            rightColor, rightColor];
        _platterMaskLeft = left;
        _platterMaskRight = right;
        _platterMaskColorsValid = YES;
    }
    [CATransaction commit];
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    // Keep the *reflection* above the UIKit icon groups. Its geometry is
    // synced separately, but its mask uses the exact same local lens path.
    [_rimOverlay removeFromSuperlayer];
    if (self.superview) [self.superview.layer addSublayer:_rimOverlay];
    [self applyPose];
    // The overlay is a sibling of this lens. It must not survive a bar being
    // removed or moved to another host during a Spotify navigation rebuild.
    if (!self.superview) {
        [self clearArtworkMesh];
        [_platterEdgePane removeFromSuperview];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGFloat radius = bounds.size.height / 2;
    self.layer.cornerRadius = radius;
    _rest.frame = bounds;
    _rest.layer.cornerRadius = radius;
    if (!CGRectEqualToRect(_pane.frame, bounds)) _pane.frame = bounds;
    SGShapeGlass(_pane, radius, YES);
    SGRGlassFilm(self, &kLensFilmKey, _pane, radius);
    // Preserve the capsule's real size. Only the optical content shrinks;
    // no relayout of the UITabBarButtons happens when the finger presses.
    _film.alpha = 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    SGRLegacyLayoutDirectionalRim(bounds, _glare, _glareMask, _perimeter,
                                   _longSpecular, _specularMask);
    _rimOverlay.bounds = bounds;
    _rimOverlay.cornerRadius = radius;
    _fingerHighlight.frame = bounds;
    if (_platterEdgePane) {
        if (!CGRectEqualToRect(_platterEdgePane.bounds, bounds)) _platterEdgePane.bounds = bounds;
        _platterEdgePane.layer.cornerRadius = radius;
        _platterEdgeMask.frame = bounds;
        _platterEdgeMask.cornerRadius = radius;
    }
    [CATransaction commit];
}

- (void)setHidden:(BOOL)hidden {
    if (hidden && !self.hidden) [self resetToRest];
    [super setHidden:hidden];
    _rimOverlay.hidden = hidden;
}

- (void)setAlpha:(CGFloat)alpha {
    [super setAlpha:alpha];
    // This rim is a host sibling, so UIView alpha does not propagate to it.
    // Mirror invisibility during navbar compacting and page transitions.
    _rimOverlay.opacity = alpha;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self applyPose];
    if (!self.window) {
        [self stop];
        [self dropPlayback];
        _touching = NO;
        [_fingerHighlight removeAnimationForKey:@"vitrine.legacyFingerHighlight"];
        _fingerHighlight.opacity = 0;
        _lift = _vLift = _liftTarget = 0;
        [self showGlass:NO animated:NO];
        [self snapToRest];
        [self clearArtworkMesh];
        [_platterEdgePane removeFromSuperview];
    }
}

#pragma mark - what the bar tells it

// The landing is a *pose* event, not the end of the spring's residual
// velocity. In particular, the squash spring can keep ringing imperceptibly
// after the glass is back over the resting tab. Hold until the post-peak pose
// is in the slot, then schedule the material swap for that sample time.
- (void)dropGlassAfterPlayback {
    if (!_glassOn || _touching || _liftTarget > 0.001) return;
    NSUInteger generation = _pulseGeneration;
    NSUInteger count = _playback.length / sizeof(SGLensSample);
    const SGLensSample *samples = _playback.bytes;
    NSTimeInterval duration = count > 1 ? (count - 1) * kPlayStep : 0.10;
    if (count > 1) {
        // Quick taps can still be ascending after touch-up. Never drop the
        // lens until *after* its maximum height in the precomputed playback.
        NSUInteger peak = 0;
        for (NSUInteger i = 1; i < count; i++) {
            if (samples[i].lift > samples[peak].lift) peak = i;
        }
        CGPoint finalCenter;
        CGFloat finalSX, finalSY;
        [self getPose:samples[count - 1] center:&finalCenter sx:&finalSX sy:&finalSY];
        CGFloat baseWidth = MAX(1, CGRectGetWidth(self.bounds));
        CGFloat baseHeight = MAX(1, CGRectGetHeight(self.bounds));
        for (NSUInteger i = peak + 1; i < count; i++) {
            CGPoint center;
            CGFloat sx, sy;
            [self getPose:samples[i] center:&center sx:&sx sy:&sy];
            // The substrate must already have reached its full opacity by
            // the time we retire the glass. Do not cut away the material while
            // it is still visibly raised, even if the X spring has arrived.
            if (samples[i].lift > 0.08) continue;
            // Screen-visible position, width and height, not raw spring
            // velocities. Ignore tiny oscillations after the visual landing.
            if (fabs(center.x - finalCenter.x) > 1.5 ||
                fabs(sx - finalSX) * baseWidth > 1.7 ||
                fabs(sy - finalSY) * baseHeight > 1.5) continue;
            // Confirm two subsequent frames also stay in the slot to avoid
            // a premature swap during a transient overshoot.
            BOOL staysDocked = YES;
            for (NSUInteger j = i + 1; j < MIN(count, i + 3); j++) {
                CGPoint nextCenter;
                CGFloat nextSX, nextSY;
                [self getPose:samples[j] center:&nextCenter sx:&nextSX sy:&nextSY];
                if (fabs(nextCenter.x - finalCenter.x) > 1.5 ||
                    fabs(nextSX - finalSX) * baseWidth > 1.7 ||
                    fabs(nextSY - finalSY) * baseHeight > 1.5) {
                    staysDocked = NO;
                    break;
                }
            }
            if (!staysDocked) continue;
            duration = i * kPlayStep;
            break;
        }
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_pulseGeneration != generation || strongSelf->_touching ||
            strongSelf->_liftTarget > 0.001) return;
        // Retire only the glass material. Do NOT cancel the render-server
        // spring: its remaining directional shape belongs to the pale
        // underlay as well. Cancelling the lens transforms here was the visible snap
        // from moving bubble to static selection; the model is already at rest
        // and the playback finishes on its own.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongSelf showGlass:NO animated:NO];
        [CATransaction commit];
    });
    // Let the substrate finish the *same* keyframed spring before removing
    // animations. A new finger/selection increments generation and owns it.
    NSTimeInterval finishAt = MAX(duration, (count > 1 ? (count - 1) * kPlayStep : duration));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((finishAt + kPlayStep) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_pulseGeneration != generation || strongSelf->_touching) return;
        [strongSelf dropPlayback];
        [strongSelf applyPose];
    });
}

- (void)setRestFrame:(CGRect)frame animated:(BOOL)animated {
    BOOL first = CGRectIsEmpty(_restFrame);
    BOOL resized = !CGSizeEqualToSize(_restFrame.size, frame.size);
    if (resized && (_touching || _glassOn || _playback)) [self resetToRest];
    _restFrame = frame;
    if (resized) {
        [UIView performWithoutAnimation:^{
            self.bounds = (CGRect){CGPointZero, frame.size};
            [self setNeedsLayout];
        }];
    }
    // A finger has the bubble; where it goes on release is read from the rest frame then.
    if (_touching && !resized) return;
    CGFloat left = CGRectGetMinX(frame), right = CGRectGetMaxX(frame);
    if (first || resized || !animated || SGRReduceMotion() || !self.window) {
        [self snapToRest];
        return;
    }
    [self takeOverPlayback];
    ++_pulseGeneration; // invalidate any previous material-drop timer
    _tL = left;
    _tR = right;
    // A programmatic / non-held tab change gets the SAME full up-and-down
    // pulse as a short touch. Previously forcing lift=1 jumped instantly to
    // the raised height and skipped the visible rising half of the gesture.
    if (bubbles() && fabs((left + right - _L - _R) / 2) > 8 && !_touching) {
        _needsQuickTapLift = YES;
        _liftTarget = 0;
        [self showGlass:YES animated:NO];
    }
    [self playToTargets];
    [self dropGlassAfterPlayback];
}

// Whether a finger lifts the pill into the glass bubble. With the legacy glass off the bubble's pane is a plain dark blur,
// opaque, and held over the tabs it hid the icon under it: then the dark pill stays a pill, under the icons, and slides
// with the finger from tab to tab on the same springs, as it did before the bubble.
static BOOL bubbles(void) {
    return SGUseLegacyGlass();
}

// An inverted copy of the coloured lens mask clips *only* the white UITabBar
// while it is being refracted. Without it, the clear backdrop samples white
// glyphs underneath green glyphs and produces a white halo at the side rims.
// The tab's original contents return unmasked as soon as the lens drops.
- (void)setNormalContent:(UIView *)normalContent {
    if (_normalContent == normalContent) return;
    if (_normalContent.layer.mask == _normalCutout) _normalContent.layer.mask = nil;
    _normalContent = normalContent;
    _normalCutoutPathValid = NO;
    if (!normalContent) { _normalCutout = nil; [self updateOuterEdgeGuard]; return; }
    if (!_normalCutout) {
        _normalCutout = [CAShapeLayer layer];
        _normalCutout.fillColor = UIColor.whiteColor.CGColor;
        _normalCutout.fillRule = kCAFillRuleEvenOdd;
    }
    [self updateNormalCutout];
    [self updateOuterEdgeGuard];
}

- (CGRect)normalCutoutHoleForGeometry:(SGLensGeometry)geometry {
    CGFloat width = self.bounds.size.width * geometry.sx;
    CGFloat height = self.bounds.size.height * geometry.sy;
    return CGRectMake(geometry.normalCenter.x - width / 2,
                      geometry.normalCenter.y - height / 2, width, height);
}

static CGPathRef newNormalCutoutPath(CGRect bounds, CGRect hole) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, NULL, bounds);
    // The mask is built both for a live touch and for every release keyframe.
    // CGPathAddRoundedRect aborts on iOS 17 if the horizontal diameter
    // exceeds the width (for example 79.744pt in a 77.019pt hole).
    // Keep the taller-than-wide pose and round its short axis instead.
    if (isfinite(hole.origin.x) && isfinite(hole.origin.y) &&
        isfinite(hole.size.width) && isfinite(hole.size.height) &&
        hole.size.width > 0 && hole.size.height > 0) {
        CGFloat radius = SGRTabRoundedRadius(hole.size.width, hole.size.height, hole.size.height / 2);
        CGPathAddRoundedRect(path, NULL, hole, radius, radius);
    }
    // Never restore a rectangular white Create region inside the lens.
    // Its exact live glyph is instead mirrored by the selected-color view.
    return path;
}

// Keep the outer edge of the floating capsule undistorted. At the first
// and last tabs the 116pt lifted lens slightly crosses the platter's edge;
// its outermost refraction would otherwise bend the capsule boundary.
// Suppress the outward sampling band before the shader reaches the platter
// rail. The center and internal tab boundaries retain their refraction.
- (void)updateOuterEdgeGuard {
    SGLensGeometry geometry = {0};
    if (self.superview && !CGRectIsEmpty(_restFrame))
        geometry = [self geometryForSample:[self state]];
    [self updateOuterEdgeGuardWithGeometry:geometry];
}

- (void)updateOuterEdgeGuardWithGeometry:(SGLensGeometry)geometry {
    UIView *bar = SGRLensPlatterInHost(self.superview, _normalContent);
    if (!_glassOn || !bar || !self.superview || CGRectIsEmpty(_restFrame)) {
        if (_pane.layer.mask == _outerEdgeGuard) _pane.layer.mask = nil;
        [self updatePlatterEdgeMaskLeft:1 right:1];
        return;
    }
    CGRect barInHost = [bar convertRect:bar.bounds toView:self.superview];
    CGFloat halfWidth = self.bounds.size.width * geometry.sx / 2;
    // Clearances are measured from the rendered capsule, not UITabBar bounds;
    // the two can differ during layout and at the edge tabs.
    CGFloat leftClearance = geometry.hostCenter.x - halfWidth - CGRectGetMinX(barInHost);
    CGFloat rightClearance = CGRectGetMaxX(barInHost) - geometry.hostCenter.x - halfWidth;
    // Protect only whichever outward end approaches the capsule rail.
    // Interior tab boundaries still use the normal refraction strength.
    // The shader samples beyond the visible edge. Leave a protected band
    // before the outer rail, then fade into the undistorted center. This also
    // gates the icon-sampling pane: no displaced icon can protrude past the rim.
    CGFloat leftAlpha = MAX(0, MIN(1, (leftClearance - 20) / 18));
    CGFloat rightAlpha = MAX(0, MIN(1, (rightClearance - 20) / 18));
    // Keep the platter guard unchanged at Home / Create.
    [self updatePlatterEdgeMaskLeft:leftAlpha right:rightAlpha];
    if (leftAlpha >= 0.999 && rightAlpha >= 0.999) {
        if (_pane.layer.mask == _outerEdgeGuard) _pane.layer.mask = nil;
        return;
    }
    if (!_outerEdgeGuard) {
        _outerEdgeGuard = [CAGradientLayer layer];
        _outerGuardColorsValid = NO;
        _outerEdgeGuard.startPoint = CGPointMake(0, 0.5);
        _outerEdgeGuard.endPoint = CGPointMake(1, 0.5);
        _outerEdgeGuard.masksToBounds = YES;
        _outerEdgeGuard.cornerCurve = kCACornerCurveCircular;
        // Hold the outward edge clear before the refraction blend begins.
        _outerEdgeGuard.locations = @[@0, @0.13, @0.35, @0.65, @0.87, @1];
    }
    CGRect bounds = _pane.bounds;
    CGFloat radius = CGRectGetHeight(bounds) / 2;
    BOOL frameChanged = !CGRectEqualToRect(_outerEdgeGuard.frame, bounds);
    BOOL radiusChanged = _outerEdgeGuard.cornerRadius != radius;
    BOOL attach = _pane.layer.mask != _outerEdgeGuard;
    BOOL colorsChanged = !_outerGuardColorsValid ||
        _outerGuardLeft != leftAlpha || _outerGuardRight != rightAlpha;
    // Detachment in the center does not discard the owned mask's colors.
    // Always reattach on the next edge visit, even if the colors match.
    if (!frameChanged && !radiusChanged && !attach && !colorsChanged) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (frameChanged) _outerEdgeGuard.frame = bounds;
    if (radiusChanged) _outerEdgeGuard.cornerRadius = radius;
    if (colorsChanged) {
        id leftColor = (id)[UIColor colorWithWhite:1 alpha:leftAlpha].CGColor;
        id rightColor = (id)[UIColor colorWithWhite:1 alpha:rightAlpha].CGColor;
        _outerEdgeGuard.colors = @[leftColor, leftColor,
                                   (id)UIColor.whiteColor.CGColor,
                                   (id)UIColor.whiteColor.CGColor,
                                   rightColor, rightColor];
        _outerGuardLeft = leftAlpha;
        _outerGuardRight = rightAlpha;
        _outerGuardColorsValid = YES;
    }
    if (attach) _pane.layer.mask = _outerEdgeGuard;
    [CATransaction commit];
}

- (void)updateNormalCutout {
    SGLensGeometry geometry = {0};
    if (self.superview && !CGRectIsEmpty(_restFrame))
        geometry = [self geometryForSample:[self state]];
    [self updateNormalCutoutWithGeometry:geometry];
}

- (void)updateNormalCutoutWithGeometry:(SGLensGeometry)geometry {
    UIView *bar = _normalContent;
    if (!bar) return;
    if (!_glassOn || !self.superview || !self.tintOverlay || self.hidden || CGRectIsEmpty(_restFrame)) {
        if (bar.layer.mask == _normalCutout) bar.layer.mask = nil;
        return;
    }
    // Do not disturb UIKit-owned transition masks (such as compacting).
    if (bar.layer.mask && bar.layer.mask != _normalCutout) return;
    if (!_normalCutout) return;
    CGRect bounds = bar.bounds;
    CGRect hole = [self normalCutoutHoleForGeometry:geometry];
    BOOL changed = !_normalCutoutPathValid || !_normalCutout.path ||
        !CGRectEqualToRect(_normalCutoutBounds, bounds) ||
        !CGRectEqualToRect(_normalCutoutHole, hole);
    BOOL attach = bar.layer.mask != _normalCutout;
    BOOL frameChanged = !CGRectEqualToRect(_normalCutout.frame, bounds);
    if (!changed && !attach && !frameChanged) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (frameChanged) _normalCutout.frame = bounds;
    if (changed) {
        CGPathRef path = newNormalCutoutPath(bounds, hole);
        _normalCutout.path = path;
        CGPathRelease(path);
        _normalCutoutBounds = bounds;
        _normalCutoutHole = hole;
        _normalCutoutPathValid = YES;
    }
    if (attach) bar.layer.mask = _normalCutout;
    [CATransaction commit];
}

// The mask is in the same host coordinates as the lens. Its *shape* follows both
// the moving spring and the layer keyframe playback after the finger is released.
- (void)setTintOverlay:(UIView *)tintOverlay {
    if (_tintOverlay == tintOverlay) {
        [self updateNormalCutout];
        if (tintOverlay) {
            [self syncPlatterEdgeStack];
            [self applyPose];
        }
        return;
    }
    [self clearArtworkMesh];
    _artworkMeshUnavailable = NO;
    [_artworkMeshCache removeAllObjects];
    _tintOverlay.layer.mask = nil;
    _tintOverlay = tintOverlay;
    if (!tintOverlay) { _tintMask = nil; [self syncPlatterEdgeStack]; [self updateNormalCutout]; return; }
    _tintMask = [CALayer layer];
    _tintMask.backgroundColor = UIColor.whiteColor.CGColor;
    _tintMask.cornerCurve = kCACornerCurveCircular;
    _tintMask.masksToBounds = YES;
    tintOverlay.layer.mask = _tintMask;
    [self syncPlatterEdgeStack];
    [self applyPose];
}

- (void)beginTouchAtX:(CGFloat)x minCenter:(CGFloat)minCenter maxCenter:(CGFloat)maxCenter {
    // Reduce Motion: the pill stays a pill and moves with the selection, as it did.
    if (CGRectIsEmpty(_restFrame) || self.hidden || SGRReduceMotion()) return;
    ++_pulseGeneration;
    [self takeOverPlayback];
    _touching = YES;
    _minCenter = minCenter;
    _maxCenter = maxCenter;
    // The first lifted frame is over the ICON CENTER, not the off-center
    // landing position. Only the subsequent horizontal finger delta moves it.
    _touchStartX = x;
    _touchLastX = x;
    _touchDownTime = CACurrentMediaTime();
    _touchAnchorX = CGRectGetMidX(_restFrame);
    if (bubbles()) {
        _liftTarget = 1;
        _vSq -= kLensPoke;
        // A tap may last less than the material fade. Show glass immediately;
        // the physical height is still animated by the lens spring.
        [self showGlass:YES animated:NO];
    }
    [self moveTouchToX:x];
    // Touch-down drives the local highlight directly, rather than waiting
    // for the lifted-lens spring to reach a visible fraction of its height.
    [self applyPose];
    [self setFingerHighlightPressed:bubbles()];
}

// The recognizer and the glass MUST choose a hovered tab using the same
// anchored position. With off-centre touches, raw finger X can cross an item
// boundary while the bubble is still over the previous item's glyph.
- (CGFloat)trackingCenterForFingerX:(CGFloat)x {
    if (!_touching) return x;
    CGFloat target = _touchAnchorX + (x - _touchStartX);
    // In Chrome the pill must not rubber-band beyond its end slots.
    // Legacy Glass retains its original overscroll and refraction.
    if (!bubbles()) return MAX(_minCenter, MIN(_maxCenter, target));
    return rubber(target, _minCenter, _maxCenter);
}

- (void)moveTouchToX:(CGFloat)x {
    if (!_touching) return;
    CGFloat previousX=_touchLastX;
    _touchLastX = x;
    CGFloat center = [self trackingCenterForFingerX:x];
    CGFloat width = _restFrame.size.width + (bubbles() ? kLensGrow : 0);
    CGFloat targetL=center-width/2, targetR=center+width/2;
    BOOL sameTarget=targetL==_tL && targetR==_tR;
    _tL=targetL; _tR=targetR;
    // A held, settled lens need not wake its display link for duplicate
    // recognizer events. Still update the local light if a finger moves
    // beyond the rubber-band cap, and never stop a live spring early.
    if (sameTarget && !_link && [self settled]) {
        if (previousX!=x) [self applyPose];
        return;
    }
    [self start];
}

- (void)endTouch {
    if (!_touching) return;
    // A quick tap can end before the 120Hz link has drawn even one lifted
    // frame. Continue the press spring up to its full height in render-server
    // keyframes, THEN release it, instead of cancelling the rise at touch-up.
    BOOL quickTap = bubbles() && !SGRReduceMotion() &&
        CACurrentMediaTime() - _touchDownTime < 0.18 && _lift < 0.96;
    _touching = NO;
    if (quickTap) {
        NSUInteger generation = _highlightGeneration;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.13 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_touching ||
                strongSelf->_highlightGeneration != generation) return;
            [strongSelf setFingerHighlightPressed:NO];
        });
    } else {
        [self setFingerHighlightPressed:NO];
    }
    ++_pulseGeneration;
    _needsQuickTapLift = quickTap;
    _liftTarget = 0;
    _tL = CGRectGetMinX(_restFrame);
    _tR = CGRectGetMaxX(_restFrame);
    if (bubbles()) _vSq += kLensPoke * 0.6;
    // Keep the clear material above the glyphs until the return spring has
    // reached its target. Early cross-fade exposed the white resting pill
    // through the raised lens and caused the release flash.
    [self playToTargets];
    [self dropGlassAfterPlayback];
}

- (void)cancelTouch {
    if (!_touching) return;
    // endTouch retains the current presentation pose, without the quick-tap rise.
    _touchDownTime = -1;
    [self endTouch];
}

- (void)resetToRest {
    ++_pulseGeneration;
    _touching = NO;
    _needsQuickTapLift = NO;
    _lift = _vLift = _liftTarget = 0;
    [self setFingerHighlightPressed:NO];
    [self stop];
    [self dropPlayback];
    [self showGlass:NO animated:NO];
    [self snapToRest];
}

- (void)flush {
    if (_playback) [CATransaction flush];
}

#pragma mark - look

// The bubble's glass and the pill trade places by effect and by alpha, never by an alpha over the glass
// (SGRShowGlass).
- (void)showGlass:(BOOL)on animated:(BOOL)animated {
    if (_glassOn == on) return;
    _glassOn = on;
    if (on) [self ensurePlatterEdgePane];
    // While raised, the pane must actually sit above the tab artwork: a
    // CABackdropLayer only refracts layers *behind* it. At rest it goes back
    // under the white icons and titles.
    [self standOverTabs:on];
    // The outer (glyph) pane must have the right geometry on the first held
    // frame, not only after the first CADisplayLink tick.
    if (on) [self applyPose];
    [self updateNormalCutout];
    [self updateOuterEdgeGuard];
    if ([_pane isKindOfClass:SGLegacyGlassView.class]) {
        SGLegacyGlassView *glass = (SGLegacyGlassView *)_pane;
        // The capsule has a coloured/darkened glass surface. The lens does not:
        // it samples an almost sharp backdrop with refraction confined to the rim.
        glass.clear = on;
        glass.magnification = on ? kLensMagnification : 1;
        glass.blurRadius = on ? kLensHeldBlur : kLensRestBlur;
        glass.lensScale = on ? kLensHeldBend : 1;
        glass.sharp = on;
        // The raised lens draws its own directional rim. The resting pill
        // uses _rest, not the default SGLegacyGlass specular. Re-enabling
        // that extra rim while the pane is disappearing can expose a bright
        // ring exactly during the glass-to-platter handoff.
        glass.rimless = YES;
        glass.lateralRefraction = on;
        glass.lateralVerticalReach = on ? SGRLegacyHeldVerticalReach : 0;
    }
    void (^change)(void) = ^{
        SGRShowGlass(self->_pane, on);
        self->_film.alpha = 0;
        // Dark, nearly clear center against the darker tab platter; unlike
        // a white film, the side shading never washes out the green glyphs.
        self->_rest.alpha = on ? 0.12 : 1;
        self->_glare.opacity = on ? 1 : 0;
        self->_perimeter.opacity = on ? 1 : 0;
        self->_longSpecular.opacity = on ? 1 : 0;
        self->_platterEdgePane.alpha = on ? 1 : 0;
    };
    if (!on) [self clearArtworkMesh];
    if (animated) SGRAnimate(on ? SGRMotionRespond : SGRMotionFade, change, nil);
    else [UIView performWithoutAnimation:change];
}

// The raised backdrop must include the tab icons and titles in its sample.
// Keep their true coordinates in the underlying bar, then return the resting
// pill to its original stacking order on release.
- (void)standOverTabs:(BOOL)over {
    UIView *host = self.superview;
    if (!host) return;
    if (over) {
        NSUInteger at = [host.subviews indexOfObject:self];
        if (at == NSNotFound) return;
        _restAbove = at + 1 < host.subviews.count ? host.subviews[at + 1] : nil;
        // The pane must sample the *platter*, not the tab glyphs. The
        // original bar and its selected-colour mirror stay ABOVE the optical
        // glass, so magnification and tint can only alter the capsule behind
        // the symbols. The inverse mask already hides white artwork inside
        // the selected region while the tinted group supplies sharp glyphs.
        [host bringSubviewToFront:self];
        if (_normalContent.superview == host) [host bringSubviewToFront:_normalContent];
        if (_tintOverlay.superview == host) [host bringSubviewToFront:_tintOverlay];
        // The transparent artwork mesh stays above the unchanged platter.
        [self syncPlatterEdgeStack];
    } else {
        UIView *above = _restAbove;
        _restAbove = nil;
        if (above.superview == host) [host insertSubview:self belowSubview:above];
        // The resting glass is a dark underlay; selected artwork remains sharp.
        if (_tintOverlay.superview == host) [host bringSubviewToFront:_tintOverlay];
    }
}

// Where the bubble is for the state it is in: the middle, and how wide and how tall it looks. Its size is fixed (the
// pill's); the look is a transform, so no frame of glass is laid out again while it moves.
- (void)getPose:(SGLensSample)st center:(CGPoint *)center sx:(CGFloat *)sx sy:(CGFloat *)sy {
    CGFloat baseWidth = MAX(1, self.bounds.size.width), baseHeight = MAX(1, self.bounds.size.height);
    CGFloat nominal = MAX(1, _restFrame.size.width + kLensGrow * st.lift);
    CGFloat width = MIN(MAX(baseHeight * 0.8, st.R - st.L), nominal * (1 + kLensMaxLag));
    CGFloat signedSpeed = (st.vL + st.vR) / 2;
    CGFloat stretch = kLensDirectionalStretch * tanh(signedSpeed / kLensStretchSpeed);
    // During ordinary taps the selection travels even after the finger lifts.
    // Carry the signed squash into that travel, rather than requiring a held
    // finger for the deformation to appear.
    CGFloat glide = MIN(0.7, fabs(signedSpeed) / 850 * 0.7);
    CGFloat motionWeight = MAX(MAX(0, st.lift), glide);
    CGFloat d = MAX(-kLensMaxDeform, MIN(kLensMaxDeform, (st.sq + stretch) * motionWeight));
    CGFloat held = 1 + 2 * _heldOutset / baseHeight * st.lift;
    *sx = width * (1 + d) / baseWidth;
    *sy = held * (1 - kLensVolume * d);
    CGPoint pose = CGPointMake((st.L + st.R) / 2, CGRectGetMidY(_restFrame));
    if (!bubbles() && _normalContent && self.superview) {
        // Chrome's opaque selection stays fully INSIDE the actual capsule,
        // even if its spring briefly stretches it during a transition.
        // Keep 4pt clearance at the outer rails to match its original slots.
        UIView *surface = SGRLensPlatterInHost(self.superview, _normalContent);
        CGRect platter = [surface convertRect:surface.bounds toView:self.superview];
        const CGFloat edgeGap = 4;
        CGFloat safeWidth = MAX(1, CGRectGetWidth(platter) - 2 * edgeGap);
        *sx = MIN(*sx, safeWidth / baseWidth);
        CGFloat half = baseWidth * *sx / 2;
        CGFloat minX = CGRectGetMinX(platter) + edgeGap + half;
        CGFloat maxX = CGRectGetMaxX(platter) - edgeGap - half;
        if (maxX >= minX) pose.x = MAX(minX, MIN(maxX, pose.x));
    } else if (st.lift > 0.001 && _normalContent && self.superview) {
        UIView *surface = SGRLensPlatterInHost(self.superview, _normalContent);
        CGRect platter = [surface convertRect:surface.bounds toView:self.superview];
        CGFloat half = baseWidth * *sx / 2;
        CGFloat minX = CGRectGetMinX(platter) - kLensLeftOverscroll + half;
        CGFloat maxX = CGRectGetMaxX(platter) + kLensOverscroll - half;
        if (maxX >= minX) pose.x = MAX(minX, MIN(maxX, pose.x));
    }
    *center = pose;
}

- (SGLensSample)state {
    return (SGLensSample){_L, _R, _vL, _vR, _lift, _vLift, _sq, _vSq};
}

// Only this function projects a spring pose into the host's optical children.
// Both the interactive CADisplayLink and render-server release keyframes
// consume these exact values. The geometry is a value, never a live layer.
- (SGLensGeometry)geometryForSample:(SGLensSample)sample {
    SGLensGeometry geometry = {0};
    [self getPose:sample center:&geometry.hostCenter sx:&geometry.sx sy:&geometry.sy];
    UIView *host = self.superview;
    geometry.tintCenter = SGRLensPointInHostChild(host, _tintOverlay, geometry.hostCenter);
    geometry.normalCenter = SGRLensPointInHostChild(host, _normalContent, geometry.hostCenter);
    return geometry;
}

- (void)applyPose {
    if (CGRectIsEmpty(_restFrame)) return;
    SGLensGeometry geometry = [self geometryForSample:[self state]];
    CGPoint center = geometry.hostCenter;
    CGFloat sx = geometry.sx, sy = geometry.sy;
    [UIView performWithoutAnimation:^{
        self.center = center;
        self.transform = CGAffineTransformMakeScale(sx, sy);
    }];
    // Same pose as the glass, but over UIKit's selected-content masks.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _rimOverlay.position = center;
    _rimOverlay.transform = CATransform3DMakeScale(sx, sy, 1);
    _rimOverlay.hidden = self.hidden;
    [CATransaction commit];
    // The glare follows the signed motion of the glass, just like the thumb's
    // moving light, rather than staying a fixed white outline on the screen.
    CGFloat motion = tanh((_vL + _vR) / 1800);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glare.startPoint = CGPointMake(MAX(0, MIN(1, 0.10 + motion * 0.18)), 0);
    _glare.endPoint = CGPointMake(MAX(0, MIN(1, 0.90 + motion * 0.18)), 1);
    [CATransaction commit];
    // The patch follows the actual finger rather than the lens's lagged
    // spring center. Its brightness is local and never persists at rest.
    if (_touching) {
        CGFloat localX = self.bounds.size.width / 2 + (_touchLastX - center.x) / MAX(0.1, sx);
        CGFloat unitX = MAX(0.15, MIN(0.85, localX / MAX(1, self.bounds.size.width)));
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _fingerHighlight.startPoint = CGPointMake(unitX, 0.5);
        // Narrow enough to be a local fingertip reflection, not a washed-out
        // white film across the lifted glass.
        _fingerHighlight.endPoint = CGPointMake(unitX + 0.23, 0.5);
        [CATransaction commit];
    }
    // Opacity is owned solely by setFingerHighlightPressed: display-link
    // frames must not override the touch-down / touch-up animation.
    if (_tintMask) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _tintMask.bounds = (CGRect){CGPointZero, self.bounds.size};
        _tintMask.cornerRadius = self.bounds.size.height / 2;
        _tintMask.position = geometry.tintCenter;
        _tintMask.transform = CATransform3DMakeScale(sx, sy, 1);
        [CATransaction commit];
    }
    if (_platterEdgePane && _platterEdgePane.superview) {
        [UIView performWithoutAnimation:^{
            if (!CGRectEqualToRect(self->_platterEdgePane.bounds, self.bounds)) self->_platterEdgePane.bounds = self.bounds;
            self->_platterEdgePane.center = center;
            self->_platterEdgePane.transform = CGAffineTransformMakeScale(sx, sy);
        }];
    }
    [self applyArtworkMeshForGeometry:geometry amount:MIN(1,MAX(0,_lift/0.55))];
    [self updateNormalCutoutWithGeometry:geometry];
    [self updateOuterEdgeGuardWithGeometry:geometry];
}

- (void)snapToRest {
    [self stop];
    [self dropPlayback];
    if (CGRectIsEmpty(_restFrame)) return;
    _L = _tL = CGRectGetMinX(_restFrame);
    _R = _tR = CGRectGetMaxX(_restFrame);
    _vL = _vR = 0;
    _sq = _vSq = _prevSpeed = 0;
    if (!_touching) _lift = _vLift = _liftTarget = 0;
    [self applyPose];
}

#pragma mark - springs

- (void)start {
    if (_link || !self.window) {
        if (!self.window) [self snapToRest];
        return;
    }
    SGRLensLink *proxy = [SGRLensLink new];
    proxy.lens = self;
    _link = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
    // A link capped at 60 Hz would pull the player's 120 Hz transitions down with it (AGENTS.md).
    _link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)stop {
    [_link invalidate];
    _link = nil;
}

// One step of the springs towards the targets. The edge in front of the move is the stiff one, the one behind it the
// loose one; standing still they are alike. How far the bubble stretches on the run is the difference of how far
// each edge trails a target going at speed v, (c / k) * v, so the stretch is the front being stiffer and better
// damped than the back: a stiffer, tighter front and a looser back draw a drop, while loosening or softening both
// only makes it wobble.
- (void)advance:(CGFloat)h {
    CGFloat dir = (_tL + _tR) / 2 - (_L + _R) / 2;
    BOOL moving = fabs(dir) > 0.75;
    // Make a released selection move a touch more leisurely than the live
    // finger-following spring. The held drag stays 1:1 and responsive.
    BOOL freeFlight = !_touching && fabs(dir) > 2;
    SGRSpring front = spring(freeFlight ? 570 : 625, 0.83);
    SGRSpring back = spring(freeFlight ? 190 : 205, 0.72);
    SGRSpring even = spring(freeFlight ? 275 : 295, 0.78);
    SGRSpring forL = !moving ? even : (dir < 0 ? front : back);
    SGRSpring forR = !moving ? even : (dir > 0 ? front : back);
    SGSpring lift = _liftTarget > 0.5 ? SGGlassLiftOn : SGGlassLiftOff;   // the press's own
    // The edges' pull on each other, as a spring and a damper on the width (each edge takes half of the force, so
    // the damper is set for a pair of unit masses).
    CGFloat reach = MIN(1, MAX(0, 1 - fabs(dir) / kLensTensionReach));
    if (reach > 0) {
        CGFloat damper = kLensTensionRatio * sqrt(2 * kLensTension);
        CGFloat pull = reach * (kLensTension * ((_R - _L) - (_tR - _tL)) + damper * (_vR - _vL));
        _vL += pull * h;
        _vR -= pull * h;
    }
    stepEdge(&_L, &_vL, _tL, forL, h);
    stepEdge(&_R, &_vR, _tR, forR, h);
    // Keep the velocity signed: slowing to a stop from a rightward swipe produces
    // a taller rebound, and stopping a leftward swipe produces a flatter one.
    CGFloat signedSpeed = (_vL + _vR) / 2;
    CGFloat delta = signedSpeed - _prevSpeed;
    BOOL slowing = fabs(signedSpeed) < fabs(_prevSpeed);
    _vSq += kLensSquashKick * (slowing ? delta : delta * 0.28);
    _prevSpeed = signedSpeed;
    CGFloat sqa = -kLensSquashOmega * kLensSquashOmega * _sq - 2 * kLensSquashRatio * kLensSquashOmega * _vSq;
    _vSq += sqa * h;
    _sq = MAX(-kLensMaxDeform, MIN(kLensMaxDeform, _sq + _vSq * h));
    CGFloat a = (-lift.stiffness * (_lift - _liftTarget) - lift.damping * _vLift) / lift.mass;
    _vLift += a * h;
    _lift += _vLift * h;
}

- (BOOL)settled {
    return fabs(_L - _tL) < 0.1 && fabs(_R - _tR) < 0.1 && fabs(_vL) < 5 && fabs(_vR) < 5
        && fabs(_lift - _liftTarget) < 0.003 && fabs(_vLift) < 0.05 && fabs(_sq) < 0.002 && fabs(_vSq) < 0.05;
}

- (void)tick:(CADisplayLink *)link {
    CFTimeInterval dt = MIN(MAX(link.targetTimestamp - link.timestamp, 1.0 / 240), 1.0 / 30);
    int steps = dt > 1.0 / 90 ? 2 : 1;
    for (int i = 0; i < steps; i++) [self advance:dt / steps];
    [self applyPose];
    if ([self settled]) {
        _L = _tL;
        _R = _tR;
        _vL = _vR = _vLift = 0;
        _sq = _vSq = _prevSpeed = 0;
        _lift = _liftTarget;
        [self applyPose];
        [self stop];
    }
}

#pragma mark - playback

- (void)dropPlayback {
    if (!_playback) return;
    _playback = nil;
    [self.layer removeAnimationForKey:@"lens.x"];
    [self.layer removeAnimationForKey:@"lens.sx"];
    [self.layer removeAnimationForKey:@"lens.sy"];
    [_rimOverlay removeAnimationForKey:@"lens.x"];
    [_rimOverlay removeAnimationForKey:@"lens.sx"];
    [_rimOverlay removeAnimationForKey:@"lens.sy"];
    [_platterEdgePane.layer removeAnimationForKey:@"lens.x"];
    [_platterEdgePane.layer removeAnimationForKey:@"lens.sx"];
    [_platterEdgePane.layer removeAnimationForKey:@"lens.sy"];
    [_artworkMeshLayer removeAnimationForKey:@"lens.artworkMesh"];
    _lastAppliedArtworkMesh=nil;
    [_tintMask removeAnimationForKey:@"lens.x"];
    [_tintMask removeAnimationForKey:@"lens.sx"];
    [_tintMask removeAnimationForKey:@"lens.sy"];
    [_normalCutout removeAnimationForKey:@"lens.cutout"];
    // Geometry and material are sampled from the same spring clock.
    // Remove them together when a new finger takes over or the run ends.
    [_rest.layer removeAnimationForKey:@"lens.material"];
    [_pane.layer removeAnimationForKey:@"lens.material"];
    [_glare removeAnimationForKey:@"lens.material"];
    [_perimeter removeAnimationForKey:@"lens.material"];
    [_longSpecular removeAnimationForKey:@"lens.material"];
    [_platterEdgePane.layer removeAnimationForKey:@"lens.material"];
}

// A finger down, or a new place to go, while a run is playing: the springs carry on from where the run is now.
- (void)takeOverPlayback {
    if (!_playback) return;
    NSUInteger count = _playback.length / sizeof(SGLensSample);
    NSUInteger index = MIN(count - 1, (NSUInteger)MAX(0, (CACurrentMediaTime() - _playStart) / kPlayStep));
    SGLensSample st = ((const SGLensSample *)_playback.bytes)[index];
    [self dropPlayback];
    _L = st.L; _R = st.R; _vL = st.vL; _vR = st.vR; _lift = st.lift; _vLift = st.vLift;
    _sq = st.sq; _vSq = st.vSq;
    _prevSpeed = (st.vL + st.vR) / 2;
    // CA playback's model material is its end state. If another finger takes
    // over mid-fade, return to live raised glass before drawing that finger's
    // geometry, rather than briefly flashing the model's resting substrate.
    if (_glassOn) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _rest.layer.opacity = 0.12;
        _pane.layer.opacity = 1;
        _glare.opacity = 1;
        _perimeter.opacity = 1;
        _longSpecular.opacity = 1;
        _platterEdgePane.layer.opacity = 1;
        [CATransaction commit];
    }
    [self applyPose];
}

// Runs the springs from where they are to their targets without a display link, and plays the run on the layer.
- (void)playToTargets {
    [self stop];
    if (CGRectIsEmpty(_restFrame)) return;
    if (!self.window) {
        [self snapToRest];
        return;
    }
    NSMutableData *samples = [NSMutableData data];
    SGLensSample first = [self state];
    [samples appendBytes:&first length:sizeof(first)];
    if (_needsQuickTapLift) {
        _needsQuickTapLift = NO;
        // On a short tap keep the upward spring going until the eye has seen
        // the full 70pt-ish held bubble. The recorded movement stays smooth:
        // no jump to lift=1, and the tab's horizontal spring keeps running.
        _liftTarget = 1;
        for (int i = 0; i < 26; i++) {
            [self advance:kPlayStep];
            SGLensSample raised = [self state];
            [samples appendBytes:&raised length:sizeof(raised)];
            if (i >= 17 && _lift >= 0.98) break;
        }
        _liftTarget = 0;
    }
    // Settles inside a second and a half; the bound is for a spring that never would.
    for (int i = 0; i < 300 && ![self settled]; i++) {
        [self advance:kPlayStep];
        SGLensSample st = [self state];
        [samples appendBytes:&st length:sizeof(st)];
    }
    _L = _tL;
    _R = _tR;
    _vL = _vR = _vLift = 0;
    _sq = _vSq = _prevSpeed = 0;
    _lift = _liftTarget;
    SGLensSample last = [self state];
    [samples appendBytes:&last length:sizeof(last)];

    NSUInteger count = samples.length / sizeof(SGLensSample);
    const SGLensSample *all = samples.bytes;
    NSMutableArray<NSNumber *> *xs = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *sxs = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *sys = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSNumber *> *maskXs = [NSMutableArray arrayWithCapacity:count];
    // Record one pose per keyframe, then share it with every optical track.
    // The artwork and mask must not convert the host scale again.
    NSMutableData *geometries = [NSMutableData dataWithCapacity:count * sizeof(SGLensGeometry)];
    for (NSUInteger i = 0; i < count; i++) {
        SGLensGeometry geometry = [self geometryForSample:all[i]];
        [geometries appendBytes:&geometry length:sizeof(geometry)];
        [xs addObject:@(geometry.hostCenter.x)];
        [maskXs addObject:@(geometry.tintCenter.x)];
        [sxs addObject:@(geometry.sx)];
        [sys addObject:@(geometry.sy)];
    }
    [self dropPlayback];
    // The model goes to where the run ends, so nothing jumps when the animations are done.
    [self applyPose];
    CFTimeInterval duration = (count - 1) * kPlayStep;
    CAKeyframeAnimation *xTrack = lensLinearScalarTrack(@"position.x", xs, duration, 0.08);
    CAKeyframeAnimation *sxTrack = lensLinearScalarTrack(@"transform.scale.x", sxs, duration, 0.08 / MAX(1, self.bounds.size.width));
    CAKeyframeAnimation *syTrack = lensLinearScalarTrack(@"transform.scale.y", sys, duration, 0.08 / MAX(1, self.bounds.size.height));
    // CALayer copies an animation on addAnimation:. Reuse the prepared
    // templates across siblings while retaining each existing animation key.
    void (^submitScalar)(CALayer *, NSString *, CAKeyframeAnimation *) =
        ^(CALayer *layer, NSString *key, CAKeyframeAnimation *track) {
        if (!layer) return;
        [layer addAnimation:track forKey:key];
    };
    void (^submitGeometry)(CALayer *, CAKeyframeAnimation *) =
        ^(CALayer *layer, CAKeyframeAnimation *positionTrack) {
        submitScalar(layer, @"lens.x", positionTrack);
        submitScalar(layer, @"lens.sx", sxTrack);
        submitScalar(layer, @"lens.sy", syTrack);
    };
    submitGeometry(self.layer, xTrack);
    // The rim and the platter edge use the same clock and scalar samples.
    if (_rimOverlay.superlayer) submitGeometry(_rimOverlay, xTrack);
    if (_platterEdgePane && _platterEdgePane.superview == self.superview)
        submitGeometry(_platterEdgePane.layer, xTrack);
    // Play the same pose on the single artwork mesh, at up to 60Hz.
    // Slow poses use longer holds; discrete mesh keyframes avoid relying
    // on private mesh-object interpolation.
    // A rejected private animation leaves the sharp artwork visible, not
    // a duplicate backdrop, while the normal spring still runs.
    if (_glassOn && !_artworkMeshUnavailable && [self selectedArtwork] && count>1 &&
        [[self selectedArtwork].layer respondsToSelector:NSSelectorFromString(@"setMeshTransform:")]) {
        CALayer *layer=[self selectedArtwork].layer;
        const SGLensGeometry *poses=geometries.bytes;
        NSMutableArray *meshes=[NSMutableArray array];
        NSMutableArray *times=[NSMutableArray array];
        // Once the lift is effectively zero, the mesh is identity. Do not
        // encode dozens of identical grids during the residual X spring.
        // Keep the entire geometry/material playback unchanged at 120 Hz.
        const CGFloat cutoff=0.012;
        NSUInteger lastActive=0;
        BOOL hasActive=NO;
        for (NSUInteger i=0;i<count;i++) {
            if (MAX(0,all[i].lift/0.55)>cutoff) {
                lastActive=i;
                hasActive=YES;
            }
        }
        NSUInteger opticalEnd=MIN(count-1,lastActive+1);
        CFTimeInterval opticalDuration=opticalEnd*kPlayStep;
        id identity=nil;
        if (hasActive && opticalEnd>0) for (NSUInteger i=0; ;
            i=artworkNextKeyframe(poses,all,i,opticalEnd,self.bounds.size)) {
            CGFloat amount=MIN(1,MAX(0,all[i].lift/0.55));
            // End with an actual identity, so the model's nil mesh agrees
            // when the shorter optical track finishes. Reuse an identity
            // object for leading/trailing zero frames (e.g. quick taps).
            BOOL atRest=amount<=cutoff || i==opticalEnd;
            id mesh=atRest && identity ? identity :
                [self artworkMeshForGeometry:poses[i] amount:atRest ? 0 : amount];
            if (!mesh) break;
            if (atRest) identity=mesh;
            [meshes addObject:mesh];
            [times addObject:@((CGFloat)i/opticalEnd)];
            if (i==opticalEnd) break;
        }
        if (times.count>1 && [times.lastObject doubleValue]==1) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            @try {
                [self prepareArtworkRasterization:layer];
                [layer setValue:nil forKey:@"meshTransform"];
                _lastAppliedArtworkMesh=nil;
                CAKeyframeAnimation *meshRun=[CAKeyframeAnimation animationWithKeyPath:@"meshTransform"];
                meshRun.values=meshes; meshRun.keyTimes=times;
                meshRun.duration=opticalDuration; meshRun.calculationMode=kCAAnimationDiscrete;
                [layer addAnimation:meshRun forKey:@"lens.artworkMesh"];
                _artworkMeshLayer=layer;
            } @catch (__unused NSException *exception) {
                [layer removeAnimationForKey:@"lens.artworkMesh"];
                @try { [layer setValue:nil forKey:@"meshTransform"]; } @catch (__unused NSException *ignored) {}
                layer.shouldRasterize=NO;
            }
            [CATransaction commit];
        }
    }
    // Core Animation runs the released lens on the render server; match that
    // playback on the accent mask, instead of leaving the color behind at release.
    if (_tintMask) {
        CAKeyframeAnimation *maskXTrack = lensLinearScalarTrack(@"position.x", maskXs, duration, 0.08);
        submitGeometry(_tintMask, maskXTrack);
    }
    // Give the resting substrate the SAME position/squash keyframes as the
    // raised bubble (it is a child of this lens), but cross-fade its material
    // during the final portion of the lift. The old single-frame showGlass:NO
    // jumped straight from a refracting lens to a flat, fully opaque pill.
    // Short taps must first complete their upward spring before fading.
    if (_glassOn && !SGRReduceMotion()) {
        NSUInteger peak = 0;
        for (NSUInteger i = 1; i < count; i++)
            if (all[i].lift > all[peak].lift) peak = i;
        NSMutableArray<NSNumber *> *substrate = [NSMutableArray arrayWithCapacity:count];
        NSMutableArray<NSNumber *> *optical = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 0; i < count; i++) {
            CGFloat blend = 0;
            if (i > peak) {
                CGFloat descent = MIN(1, MAX(0, (0.60 - MAX(0, all[i].lift)) / 0.52));
                blend = descent * descent * (3 - 2 * descent);
            }
            [substrate addObject:@(0.12 + 0.88 * blend)];
            [optical addObject:@(1 - blend)];
        }
        CAKeyframeAnimation *substrateTrack = lensLinearScalarTrack(@"opacity", substrate, duration, 0.0015);
        CAKeyframeAnimation *opticalTrack = lensLinearScalarTrack(@"opacity", optical, duration, 0.0015);
        submitScalar(_rest.layer, @"lens.material", substrateTrack);
        submitScalar(_pane.layer, @"lens.material", opticalTrack);
        submitScalar(_platterEdgePane.layer, @"lens.material", opticalTrack);
        submitScalar(_glare, @"lens.material", opticalTrack);
        submitScalar(_perimeter, @"lens.material", opticalTrack);
        submitScalar(_longSpecular, @"lens.material", opticalTrack);
        // Model state MUST equal the last keyframe. If page loading stalls
        // the main queue at touchdown/release, Core Animation still finishes
        // on the settled substrate instead of snapping back to a glass rim.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _rest.layer.opacity = 1;
        _pane.layer.opacity = 0;
        _platterEdgePane.layer.opacity = 0;
        _glare.opacity = 0;
        _perimeter.opacity = 0;
        _longSpecular.opacity = 0;
        [CATransaction commit];
    }
    // Keep the white cutout on the same render-server path as the green
    // selected group; otherwise a loading tab freezes the hole in the backdrop.
    if (_glassOn && _normalContent && _normalCutout && self.superview &&
        _normalContent.layer.mask == _normalCutout && count > 1) {
        NSMutableArray *paths = [NSMutableArray arrayWithCapacity:count];
        NSMutableArray<NSNumber *> *times = [NSMutableArray arrayWithCapacity:count];
        const SGLensGeometry *poses = geometries.bytes;
        CGRect bounds = _normalContent.bounds;
        // A rounded capsule path is determined by these four components.
        // Bound each component to 0.06pt, so even the far edge stays within
        // 0.12pt. Do not simplify a path crossing the circle/width clamp.
        NSMutableData *holeData = [NSMutableData dataWithLength:count * 4 * sizeof(double)];
        NSMutableData *keepData = [NSMutableData dataWithLength:count * sizeof(bool)];
        double *holes = holeData.mutableBytes;
        bool *keep = keepData.mutableBytes;
        BOOL capsuleOnly = YES;
        for (NSUInteger i = 0; i < count; i++) {
            CGRect hole = [self normalCutoutHoleForGeometry:poses[i]];
            holes[i*4] = hole.origin.x; holes[i*4+1] = hole.origin.y;
            holes[i*4+2] = hole.size.width; holes[i*4+3] = hole.size.height;
            if (hole.size.width < hole.size.height || hole.size.height <= 0) capsuleOnly = NO;
        }
        const double tolerance[] = {0.06, 0.06, 0.06, 0.06};
        if (capsuleOnly) SGRReduceLinearKeyframes(holes, count, 4, tolerance, keep);
        else for (NSUInteger i = 0; i < count; i++) keep[i] = true;
        CGRect previous = CGRectNull;
        id previousPath = nil;
        for (NSUInteger i = 0; i < count; i++) {
            if (!keep[i]) continue;
            CGRect hole = CGRectMake(holes[i*4], holes[i*4+1], holes[i*4+2], holes[i*4+3]);
            if (!previousPath || !CGRectEqualToRect(previous, hole)) {
                previousPath = CFBridgingRelease(newNormalCutoutPath(bounds, hole));
                previous = hole;
            }
            [paths addObject:previousPath];
            [times addObject:@((CGFloat)i / (count - 1))];
        }
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"path"];
        animation.values = paths;
        if (paths.count < count) animation.keyTimes = times;
        animation.duration = duration;
        animation.calculationMode = kCAAnimationLinear;
        [_normalCutout addAnimation:animation forKey:@"lens.cutout"];
    }
    _playback = samples;
    _playStart = CACurrentMediaTime();
}

@end
