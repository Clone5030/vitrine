#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "SGBackdropLuma.h"

// -[_UILumaTrackingBackdropView] (UIKitCore, iOS 27.2). It starts paused, and calls its delegate with 1 for a light
// background and 2 for a dark one as the mean luminance leaves the two boundaries.
typedef struct { double minimum, maximum; } SGLumaBounds;
@interface NSObject (SGLumaTracker)
- (instancetype)initWithTransitionBoundaries:(SGLumaBounds)bounds delegate:(id)delegate frame:(CGRect)frame;
- (void)setPaused:(BOOL)paused;
- (void)unpauseAfterSeedingWithLumaLevel:(NSUInteger)level;
@end

static const NSUInteger kLight = 1, kDark = 2;
// Of the mean over one tracker's area. The white text of a list on black stays under both; a white cover that reaches the
// text does not.
static const SGLumaBounds kBounds = {0.08, 0.12};
// Text takes light from this far around it, as glass blurs what is behind. A tracker tells a mean, in which one cover under
// a long line would be lost, so a part of a pane has a row of trackers, each about half a small cover wide. On an iPad's
// long line they are wider, up to 90 pt, and no more than eight.
static const CGFloat kReach = 14, kTrackerWidth = 50;
static const NSUInteger kMostTrackers = 8;

@interface SGLumaWatch : UIView
@property (nonatomic, weak) UIView *target;
@property (nonatomic) CGRect part;   // in the target's coordinates, null for all of it
@property (nonatomic, copy) void (^changed)(UIView *view);
@property (nonatomic) BOOL bright;
@end

@implementation SGLumaWatch {
    NSMutableArray<UIView *> *_trackers;
    NSHashTable<UIView *> *_lit;   // the trackers that have something bright behind them
    NSArray<NSLayoutConstraint *> *_edges;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _part = CGRectNull;
    _trackers = [NSMutableArray array];
    _lit = [NSHashTable weakObjectsHashTable];
    return self;
}

- (void)start:(UIView *)tracker {
    [(id)tracker setPaused:NO];
    [(id)tracker unpauseAfterSeedingWithLumaLevel:[_lit containsObject:tracker] ? kLight : kDark];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) for (UIView *tracker in _trackers) [self start:tracker];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    NSUInteger count = CGRectIsNull(_part) ? 1 : MIN(kMostTrackers, MAX(1, (NSUInteger)ceil(size.width / kTrackerWidth)));
    BOOL lost = NO;
    while (_trackers.count > count) {
        lost = lost || [_lit containsObject:_trackers.lastObject];
        [_lit removeObject:_trackers.lastObject];
        [_trackers.lastObject removeFromSuperview];
        [_trackers removeLastObject];
    }
    while (_trackers.count < count) {
        UIView *tracker = (UIView *)[[NSClassFromString(@"_UILumaTrackingBackdropView") alloc] initWithTransitionBoundaries:kBounds delegate:self frame:CGRectZero];
        tracker.userInteractionEnabled = NO;
        [_trackers addObject:tracker];
        [self addSubview:tracker];
        if (self.window) [self start:tracker];
    }
    for (NSUInteger i = 0; i < count; i++) {
        CGRect frame = CGRectMake(size.width * i / count, 0, size.width / count, size.height);
        if (!CGRectEqualToRect(_trackers[i].frame, frame)) _trackers[i].frame = frame;
    }
    // What it saw is another tracker's to see now: that one starts from bright, or the glass would blink until it has looked.
    if (lost && ![_lit containsObject:_trackers.lastObject]) {
        [_lit addObject:_trackers.lastObject];
        [(id)_trackers.lastObject setPaused:YES];
        if (self.window) [self start:_trackers.lastObject];
    }
    [self report];
}

- (void)backgroundLumaView:(id)view didTransitionToLevel:(NSUInteger)level {
    if (level == kLight) [_lit addObject:view];
    else [_lit removeObject:view];
    [self report];
}

- (void)report {
    BOOL bright = _lit.anyObject != nil;
    UIView *target = _target;
    if (bright == _bright || !target) return;
    _bright = bright;
    SGLog(@"bar glass: %@ behind %@", bright ? @"bright" : @"dark", target.superview.class);
    if (_changed) _changed(target);
}

// By constraints, so it moves with the target inside an animation of the target's.
- (void)place {
    UIView *target = _target;
    CGRect part = CGRectIsNull(_part) ? target.bounds : CGRectInset(_part, -kReach, -kReach);
    // A tab bar's platter by its frame: UIKit and the minimized bar (TabBar.x) both place it in each pass of the bar, a
    // constraint on it asks the bar for another pass each time, and the app hangs. Those passes come back here.
    if (SGClassNamed(target.class, @"PlatterView")) {
        self.translatesAutoresizingMaskIntoConstraints = YES;
        CGRect frame = [target convertRect:part toView:self.superview];
        if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
        return;
    }
    CGSize size = target.bounds.size;
    CGFloat edges[] = {CGRectGetMinX(part), CGRectGetMaxX(part) - size.width, CGRectGetMinY(part), CGRectGetMaxY(part) - size.height};
    if (CGRectIsNull(_part)) edges[0] = edges[1] = edges[2] = edges[3] = 0;
    if (!_edges.firstObject.active) {
        _edges = @[[self.leftAnchor constraintEqualToAnchor:target.leftAnchor], [self.rightAnchor constraintEqualToAnchor:target.rightAnchor],
                   [self.topAnchor constraintEqualToAnchor:target.topAnchor], [self.bottomAnchor constraintEqualToAnchor:target.bottomAnchor]];
        [NSLayoutConstraint activateConstraints:_edges];
    }
    for (NSUInteger i = 0; i < 4; i++) if (_edges[i].constant != edges[i]) _edges[i].constant = edges[i];
}
@end

static BOOL trackerAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class tracker = NSClassFromString(@"_UILumaTrackingBackdropView");
        available = [tracker instancesRespondToSelector:@selector(initWithTransitionBoundaries:delegate:frame:)]
            && [tracker instancesRespondToSelector:@selector(setPaused:)]
            && [tracker instancesRespondToSelector:@selector(unpauseAfterSeedingWithLumaLevel:)];
        if (!available) SGLog(@"bar glass: no luminance tracker, the bars stay dimmed");
    });
    return available;
}

static char kWatchKey;

static SGLumaWatch *watchOf(UIView *view) {
    SGLumaWatch *watch = objc_getAssociatedObject(view, &kWatchKey);
    if (!watch) {
        watch = [SGLumaWatch new];
        watch.target = view;
        objc_setAssociatedObject(view, &kWatchKey, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return watch;
}

BOOL SGBrightBehind(UIView *view, void (^changed)(UIView *view)) {
    if (!trackerAvailable()) return YES;
    SGLumaWatch *watch = watchOf(view);
    watch.changed = changed;
    // Outside any effect view around the pane: a visual effect view takes no subviews of its own, and its glass would be
    // what is measured.
    UIView *under = view;
    while ([under.superview isKindOfClass:UIVisualEffectView.class] || [under.superview.superview isKindOfClass:UIVisualEffectView.class]) under = under.superview;
    UIView *host = under.superview;
    if (!host) return watch.bright;
    if (watch.superview != host) {
        // The watch of a pane that UIKit has replaced here would go on measuring for nobody.
        for (UIView *old in host.subviews) {
            if ([old isKindOfClass:SGLumaWatch.class] && ![((SGLumaWatch *)old).target isDescendantOfView:host]) [old removeFromSuperview];
        }
        [host insertSubview:watch belowSubview:under];
    }
    // Under the pane by depth too, as a pane has a depth of its own (SGGlass.m) and goes in anew at index 0. Over it, the
    // watch measures the glass, whose own dark turns the answer around five times a second over a gray (iOS 27.0).
    CGFloat depth = under.layer.zPosition - 1;
    if (watch.layer.zPosition != depth) watch.layer.zPosition = depth;
    [watch place];
    return watch.bright;
}

void SGMeasureBehind(UIView *view, CGRect part) {
    if (!trackerAvailable()) return;
    SGLumaWatch *watch = watchOf(view);
    if (CGRectEqualToRect(watch.part, part)) return;
    watch.part = part;
    if (watch.superview) [watch place];
    [watch setNeedsLayout];
}

void SGStopBehind(UIView *view) {
    SGLumaWatch *watch = objc_getAssociatedObject(view, &kWatchKey);
    // A report on its way would ask for the brightness again, and put the watch back.
    watch.changed = nil;
    [watch removeFromSuperview];
}

UIColor *SGGlassDimmedTint(void) {
    UIVisualEffect *effect = SGGlassEffect();
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![effect isKindOfClass:UIBlurEffect.class]) [(UIColor *)[effect valueForKey:@"tintColor"] getRed:&r green:&g blue:&b alpha:&a];
    CGFloat under = a * (1 - SGGlassBrightDim), alpha = SGGlassBrightDim + under;
    return [UIColor colorWithRed:r * under / alpha green:g * under / alpha blue:b * under / alpha alpha:alpha];
}

void SGKeepGlassReadable(UIView *surface, UIVisualEffectView *glass) {
    SGKeepGlassReadableThen(surface, glass, nil);
}

void SGKeepGlassReadableThen(UIView *surface, UIVisualEffectView *glass, void (^turned)(UIView *surface, BOOL dimmed)) {
    static char kDimmedKey;
    if (SGBelowiOS26() || !surface || !glass.effect) return;
    __weak UIVisualEffectView *weakGlass = glass;
    BOOL bright = SGBrightBehind(surface, ^(UIView *view) { SGKeepGlassReadableThen(view, weakGlass, turned); });
    NSNumber *was = objc_getAssociatedObject(glass, &kDimmedKey);
    if (was ? was.boolValue == bright : !bright) return;
    objc_setAssociatedObject(glass, &kDimmedKey, @(bright), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIVisualEffect *effect = SGGlassEffect();
    if (bright) [effect setValue:SGGlassDimmedTint() forKey:@"tintColor"];
    [UIView animateWithDuration:glass.window ? 0.25 : 0 animations:^{ glass.effect = effect; }];
    if (turned) turned(surface, bright);
}
