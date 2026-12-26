// The choruses on Spotify's own progress bar and between its two times (PlayerChorus.h), in the ordinary player's
// duration unit and the AI DJ's.
//
// Tree (trees/clean/player/01.txt): DurationElementUnit's view holds the slider and the two time labels PlayerControls.x
// names. The row of controls below it starts 10 points before it ends, over the lower half of the times and the button.
// The marks lie in the slider, over the track UIKit draws, 7 points high at rest and 12 while held.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Player.h"
#import "PlayerChorus.h"
#import "PlayerChip.h"

static const CGFloat kLeastHeight = 5;
static const CGFloat kRowInset = 24, kFree = 12;
static char kMarksKey, kButtonKey, kMiddleKey, kPinKey, kBesideKey, kTakenKey, kRemainingKey;

#pragma mark - between the times

static char kChipsKey;
static char kHandsKey;   // on a stack that hands the chips in its units their touches

UIControl *SGRChipAt(UIView *unit, CGPoint point) {
    for (UIControl *chip in (NSHashTable<UIControl *> *)objc_getAssociatedObject(unit, &kChipsKey)) {
        if (!chip.hidden && [chip pointInside:[unit convertPoint:point toView:chip] withEvent:nil]) return chip;
    }
    return nil;
}

static BOOL inControl(UIView *view, UIView *stack) {
    for (; view && view != stack; view = view.superview) if ([view isKindOfClass:UIControl.class]) return YES;
    return NO;
}

// The empty top of the unit that lies over this one leaves the chips their touches; a control there keeps its own, but for
// SGRChipOverControls under the quality chip. Asked of the units in the stack at each touch: Spotify keeps a set of units for
// each kind of playback (music, a video, a podcast) and swaps them in one stack, ModeRendererDefault's bottomStackView, so
// the unit that came last is not always the one in it.
void SGRChipTakesTouches(UIView *unit, UIControl *chip) {
    NSHashTable<UIControl *> *chips = objc_getAssociatedObject(unit, &kChipsKey);
    if (!chips) {
        chips = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(unit, &kChipsKey, chips, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [chips addObject:chip];
    UIView *stack = unit.superview;
    if (!stack || objc_getAssociatedObject(stack, &kHandsKey)) return;
    objc_setAssociatedObject(stack, &kHandsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakStack = stack;
    BOOL hands = SGRFilterHitTest(stack, ^UIView *(UIView *hit, CGPoint point) {
        UIView *over = weakStack;
        if (!hit) return hit;
        for (UIView *under in over.subviews) {
            UIControl *chip = under.hidden || under.alpha < 0.01 ? nil : SGRChipAt(under, [over convertPoint:point toView:under]);
            if (!chip) continue;
            CGPoint at = [over convertPoint:point toView:chip];
            if (inControl(hit, over)) {
                CGRect face = UIEdgeInsetsInsetRect(chip.bounds, SGRChipReach);
                if ([chip isKindOfClass:SGRChorusButton.class] || at.y < CGRectGetMinY(face) || at.y > CGRectGetMaxY(face) + SGRChipOverControls) return hit;
            }
            // The chip's own answer: below iOS 26 a view over it opens its menu (SGRDropdownButtons.x).
            return [chip hitTest:at withEvent:nil] ?: hit;
        }
        return hit;
    });
    if (!hands) SGLog(@"redesign player: %@ cannot hand the chips their touches", NSStringFromClass(object_getClass(stack)));
}

static BOOL hasRoom(UIView *unit, UILabel *taken, UILabel *remaining, CGFloat width) {
    CGFloat time = MAX(taken.intrinsicContentSize.width, remaining.intrinsicContentSize.width);
    return width <= unit.bounds.size.width - 2 * (kRowInset + time + kFree);
}

BOOL SGRChorusFitsBeside(UIView *unit, UILabel *taken, UILabel *remaining, CGFloat beside) {
    if (!SGRChorusAhead()) return YES;
    SGRChorusButton *button = objc_getAssociatedObject(unit, &kButtonKey);
    if (!button) return SGRChorusPlaceBetween(unit, taken, remaining, beside) != 0;
    return hasRoom(unit, taken, remaining, beside + SGRChipApart + button.intrinsicContentSize.width);
}

CGFloat SGRChorusPlaceBetween(UIView *unit, UILabel *taken, UILabel *remaining, CGFloat beside) {
    objc_setAssociatedObject(unit, &kBesideKey, @(beside), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGRChorusButton *button = objc_getAssociatedObject(unit, &kButtonKey);
    if (!button && !SGRChorusAhead()) return 0;
    NSLayoutConstraint *middle = objc_getAssociatedObject(unit, &kMiddleKey), *pin = objc_getAssociatedObject(unit, &kPinKey);
    if (!button) {
        button = [SGRChorusButton new];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [unit addSubview:button];
        middle = [button.centerXAnchor constraintEqualToAnchor:unit.centerXAnchor];
        middle.active = YES;
        objc_setAssociatedObject(unit, &kButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(unit, &kMiddleKey, middle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRChipTakesTouches(unit, button);
    // Pinned to the times, not placed: Spotify's stack puts them there after the unit has laid out.
    if (!pin.active || pin.secondItem != taken.superview) {
        pin.active = NO;
        pin = [button.centerYAnchor constraintEqualToAnchor:taken.superview.centerYAnchor];
        pin.constant = SGRChipRowDrop;
        pin.active = YES;
        objc_setAssociatedObject(unit, &kPinKey, pin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [button takeLook:taken];
    CGFloat own = button.intrinsicContentSize.width, both = beside > 0 ? beside + SGRChipApart + own : own;
    button.fits = hasRoom(unit, taken, remaining, both);
    BOOL shares = beside > 0 && button.fits && SGRChorusAhead();
    // Up to the middle between the two while they stand together: it is always the one on the right.
    button.reach = UIEdgeInsetsMake(6, beside > 0 ? SGRChipApart / 2 : 12, 8, 12);
    // Left where it was as it fades: only the text beside it goes back to the middle.
    if (shares || beside <= 0) middle.constant = shares ? (both - own) / 2 : 0;
    return shares ? (beside - both) / 2 : 0;
}

static NSHashTable<UIView *> *sg_units;

static void placeIn(UIView *unit) {
    UILabel *taken = (UILabel *)SGRFindByIdentifier(unit, @"now-playing-time-take-label-internal", &kTakenKey);
    UILabel *remaining = (UILabel *)SGRFindByIdentifier(unit, @"now-playing-time-remaning-label-internal", &kRemainingKey);
    if (![taken isKindOfClass:UILabel.class] || ![remaining isKindOfClass:UILabel.class]) return;
    SGRChorusPlaceBetween(unit, taken, remaining, [objc_getAssociatedObject(unit, &kBesideKey) doubleValue]);
}

static void laidOut(UIViewController *unit) {
    UIView *view = unit.viewIfLoaded;
    if (!view) return;
    [sg_units addObject:view];
    placeIn(view);
}

%hook _TtC20NowPlaying_ModesImpl19DurationElementUnit
- (void)viewDidLayoutSubviews {
    %orig;
    laidOut((UIViewController *)self);
}
%end

%group SGRChorusDJHooks
%hook SGRChorusDJUnit
- (void)viewDidLayoutSubviews {
    %orig;
    laidOut((UIViewController *)self);
}
%end
%end

#pragma mark - in the bar

// The track as UIKit draws it, in two clipped halves: Spotify's trackRectForBounds: is a point or two off it, above all
// while it is held. Null for the thin line of the now playing bar, too low to mark.
static CGRect drawnTrack(UISlider *slider, CGRect track) {
    for (UIView *drawn in slider.subviews) {
        if (!SGClassIs(drawn.class, @"_UISlideriOSVisualElement")) continue;
        for (UIView *half in drawn.subviews) {
            if (!half.clipsToBounds || half.bounds.size.height < kLeastHeight) continue;
            CGRect frame = [slider convertRect:half.frame fromView:drawn];
            return CGRectMake(CGRectGetMinX(track), CGRectGetMinY(frame), track.size.width, frame.size.height);
        }
    }
    return CGRectNull;
}

static NSHashTable<UISlider *> *sg_bars;

// Only for a song with choruses: the marks take themselves off as the last ones go.
static void placeMarks(UISlider *slider) {
    if (!SGRChorusShares()) return;
    CGRect bounds = slider.bounds, track = [slider trackRectForBounds:bounds], drawn = drawnTrack(slider, track);
    if (CGRectIsNull(drawn)) return;
    SGRChorusMarks *marks = objc_getAssociatedObject(slider, &kMarksKey);
    if (!marks) {
        marks = [SGRChorusMarks new];
        objc_setAssociatedObject(slider, &kMarksKey, marks, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [slider addSubview:marks];
    }
    // UIKit runs a slider from the right where text does; the thumb says which way this one goes.
    CGFloat first = CGRectGetMinX([slider thumbRectForBounds:bounds trackRect:track value:slider.minimumValue]);
    CGFloat last = CGRectGetMinX([slider thumbRectForBounds:bounds trackRect:track value:slider.maximumValue]);
    marks.transform = last < first ? CGAffineTransformMakeScale(-1, 1) : CGAffineTransformIdentity;
    [marks placeOn:drawn];
}

%hook _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (void)layoutSubviews {
    %orig;
    placeMarks((UISlider *)self);
}

// A held bar is thicker. UIKit lays its track out after the bar's own pass, and the next pass is a pixel of the song away
// (Shared/Player/ProgressBarSteps.x).
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{ placeMarks((UISlider *)self); });
}

- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) return;
    [sg_bars addObject:(UISlider *)self];
    placeMarks((UISlider *)self);   // it may have laid out before it was on screen, and lays out no more while paused
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    Class dj = SGRDJClass(@"DJMDurationElementsUnit");
    if (dj) { %init(SGRChorusDJHooks, SGRChorusDJUnit = dj); }
    sg_units = [NSHashTable weakObjectsHashTable];
    sg_bars = [NSHashTable weakObjectsHashTable];
    [NSNotificationCenter.defaultCenter addObserverForName:SGRChorusDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        for (UIView *unit in sg_units.allObjects) placeIn(unit);
        // A paused song's bar lays nothing out by itself.
        for (UISlider *bar in sg_bars.allObjects) placeMarks(bar);
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIAccessibilityDarkerSystemColorsStatusDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        for (UIView *unit in sg_units.allObjects) placeIn(unit);
    }];
    SGRChorusStart();
}
