// Playlist redesign, iOS 26 and later: the two rows of chips over a playlist's first track on Liquid Glass, as the
// library's filter chips are. PlaylistChips.x is the same for the systems before it. Off until switched on
// (SGRKeyPlaylistGlassChips, the Library page of Mod Settings) and read at launch: Encore's chips and outlined
// buttons are on many screens, and with the switch off none of them is hooked.
//
// Liked Songs' genres are Encore ChipViews in a NestedChipsView: a flat fill, and 10pt each side of the name
// against the library chips' 16 (device tree, 2026-12-13). The row sizes each chip from its name whatever the
// chip's own constraints say (device, 2026-12-13), so after its layout the row is set out again with the wider ones,
// and with them "Make this a playlist", which Spotify puts after the picked genre at the width it gave it.
// The picked genre keeps Spotify's solid green and has no glass; the others, the ✕ that clears the filter and
// "Make this a playlist" (an outlined Encore button) are glass. A ChipView cannot be watched for its layout from
// outside (SGRObserveLayout, device log), so its own layout is hooked and the glass follows its size.
//
// Picking and clearing, Spotify fades the chips and the button with setAlpha: in its own animations. Glass is not
// drawn under a fading alpha (SGRShowGlass), so it would go at once and come back late: the faded view stays opaque,
// what it draws fades, and its glass comes and goes by its effect in the same animation.
//
// Spotify also animates the picked genre to its own place and width, and the row's layout then puts it at the wider
// ones: both showed at once, as a stretched pill with its name off center and a jump (screen recording, 2026-12-14).
// So the move is made here. A chip has one width picked or not, so it only slides: from where it stood when the
// first fade began, on one spring, with Spotify's position and size animations taken off. What leaves fades fast and
// what arrives waits for it. "Make this a playlist" rides one gap behind the picked genre, in and out, and a genre
// let go fades its green, its name's color and its glass together.
//
// The genres' row also fades out at its right edge (HorizontalEdgeFadingView's gradient mask). Chips cut at the edge
// say as well that there is more, so the mask goes.
//
// Right to left, the genres keep Spotify's widths, places and motion, and only the material changes.
//
// A playlist's Add, Video, Edit... are ToolbarChipControls over a thin dark blur, and Mix is a capsule over Spotify's
// frosted view; both keep their own 12 and 16pt padding, and only the material changes. PlaylistRows.x
// closes that row up while this switch is off, and leaves it while it is on.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Playlist.h"

// Around the name: the chip's stack stands 4pt in, the label 6pt in from that.
static const CGFloat kChipStackInset = 4, kWideStackInset = 10;
// Each side of the name, as on the library's chips, and between the row's controls, as Spotify has it.
static const CGFloat kNamePadding = 16, kGap = 8;

// The fades, and the spring a chip slides on (critically damped: stiffness, damping 2 * sqrt).
// The button rides with the picked genre, so it shows early and leaves slowly enough to be seen going.
static const NSTimeInterval kFadeOut = 0.1, kFadeIn = 0.2, kFadeInDelay = 0.14, kButtonDelay = 0.04, kButtonOut = 0.2;
static const NSTimeInterval kUnpick = 0.35;
static const CGFloat kStiffness = 420, kDamping = 41;
static NSString *const kSlide = @"sgrSlide";

static char kPaneKey, kAlphaKey, kFromKey, kGreenKey, kRiderKey;
static Class sChipClass, sPillClass, sItemClass, sButtonClass, sRowClass;

static UILabel *nameIn(UIView *chip) {
    return (UILabel *)SGFirstView(chip, ^BOOL(UIView *v) { return [v isKindOfClass:UILabel.class]; });
}

// `view`, a chip or the button that holds its glass, drawn at `alpha`.
static void showAt(UIView *view, CGFloat alpha) {
    UIView *pane = objc_getAssociatedObject(view, &kPaneKey);
    for (UIView *sub in view.subviews) {
        if (sub != pane && sub.alpha != alpha) sub.alpha = alpha;
    }
    if (pane && !pane.hidden) SGRShowGlass(pane, alpha > 0.01);
}

// Where `item` is seen across its row, its slide counted in while it has one.
static CGFloat seenX(UIView *item) {
    CALayer *layer = [item.layer animationForKey:kSlide] ? item.layer.presentationLayer : nil;
    return (layer ?: item.layer).position.x - ((UIScrollView *)item.superview).contentOffset.x;
}

// showAt on this file's own timing, in place of the animation Spotify has open: it still ends with Spotify's, which
// is when Spotify takes the faded chips out.
static void showTimed(UIView *view, CGFloat alpha) {
    if (UIView.inheritedAnimationDuration <= 0) {
        showAt(view, alpha);
        return;
    }
    BOOL in = alpha > 0.01;
    UIViewAnimationOptions options = UIViewAnimationOptionOverrideInheritedDuration | UIViewAnimationOptionOverrideInheritedCurve
        | UIViewAnimationOptionOverrideInheritedOptions | UIViewAnimationOptionBeginFromCurrentState
        | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut;
    BOOL button = [view isMemberOfClass:sButtonClass];
    NSTimeInterval delay = !in ? 0 : button ? kButtonDelay : kFadeInDelay;
    [UIView animateWithDuration:in ? kFadeIn : button ? kButtonOut : kFadeOut delay:delay options:options animations:^{
        showAt(view, alpha);
    } completion:nil];
}

// Before Spotify's first change of a pick or a clear is drawn: where each chip on screen stands.
static void remember(UIView *scroll) {
    for (UIView *item in scroll.subviews) {
        if (![item isMemberOfClass:sItemClass] || objc_getAssociatedObject(item, &kFromKey) || item.alpha <= 0.01) continue;
        objc_setAssociatedObject(item, &kFromKey, @(seenX(item)), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// What Spotify and UIKit animate of `item`'s shape goes, and it slides: a chip from where it was remembered, the
// button by `ride`, as far as the genre it follows does. Returns how far.
static CGFloat slide(UIView *item, CGFloat ride) {
    [UIView performWithoutAnimation:^{ [item layoutIfNeeded]; }];
    SGForEachView(item, ^(UIView *v) {
        for (NSString *key in v.layer.animationKeys) {
            CAAnimation *animation = [v.layer animationForKey:key];
            if ([key isEqualToString:kSlide] || ![animation isKindOfClass:CAPropertyAnimation.class]) continue;
            NSString *path = ((CAPropertyAnimation *)animation).keyPath;
            if ([path hasPrefix:@"position"] || [path hasPrefix:@"bounds"]) [v.layer removeAnimationForKey:key];
        }
    });
    NSNumber *from = objc_getAssociatedObject(item, &kFromKey);
    objc_setAssociatedObject(item, &kFromKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat off = from ? from.doubleValue - (item.center.x - ((UIScrollView *)item.superview).contentOffset.x) : ride;
    if (fabs(off) < 0.5 || SGRReduceMotion()) return 0;   // the fade alone
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"position.x"];
    spring.additive = YES;
    spring.fromValue = @(off);
    spring.toValue = @0;
    spring.stiffness = kStiffness;
    spring.damping = kDamping;
    spring.duration = spring.settlingDuration;
    [item.layer addAnimation:spring forKey:kSlide];
    return off;
}

// Takes Spotify's alpha for `item`, one of the row's scroll view's: NO when it is not in a playlist's row, and then
// it draws as UIKit has it.
static BOOL fade(UIView *item, CGFloat alpha) {
    BOOL ours = [item.superview.superview isKindOfClass:sRowClass] && SGRPlaylistPageOf(item);
    NSNumber *given = objc_getAssociatedObject(item, &kAlphaKey);
    if (!ours && !given) return NO;
    BOOL chip = [item isMemberOfClass:sItemClass];
    UIView *drawn = item;
    if (chip) {
        for (UIView *sub in item.subviews) {
            if ([sub isMemberOfClass:sChipClass]) drawn = sub;
        }
    }
    if (!ours) {
        objc_setAssociatedObject(item, &kAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        showAt(drawn, 1);
        item.userInteractionEnabled = YES;
        return NO;
    }
    // Faded out before it was ever taken here: what it draws starts from there.
    if (!given && item.alpha < 0.01) {
        [UIView performWithoutAnimation:^{ showAt(drawn, 0); }];
    }
    if (UIView.inheritedAnimationDuration > 0 && alpha != item.alpha) remember(item.superview);
    objc_setAssociatedObject(item, &kAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    showTimed(drawn, alpha);
    // Opaque to UIKit, so it would take touches while it is not to be seen.
    item.userInteractionEnabled = alpha > 0.01;
    return YES;
}

static BOOL rightToLeft(UIView *view) {
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

// Spotify makes these constraints again as a chip is picked, so they are looked over on every pass. The ✕ has no
// name and keeps its own.
static void widen(UIView *chip) {
    if (rightToLeft(chip) || !nameIn(chip)) return;
    for (NSLayoutConstraint *c in chip.constraints) {
        NSLayoutAttribute side = c.firstAttribute;
        if (side != NSLayoutAttributeLeading && side != NSLayoutAttributeTrailing) continue;
        if (fabs(fabs(c.constant) - kChipStackInset) > 0.5) continue;
        c.constant = c.constant < 0 ? -kWideStackInset : kWideStackInset;
    }
}

// `chip` has just been let go: from `green` to its glass, the name's color with it, in place of Spotify's own steps.
static void unpick(UIView *chip, UIView *pill, UIColor *green) {
    CABasicAnimation *paint = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
    paint.fromValue = (id)green.CGColor;
    paint.toValue = (id)UIColor.clearColor.CGColor;
    paint.duration = kUnpick;
    paint.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [pill.layer removeAnimationForKey:@"backgroundColor"];
    [pill.layer addAnimation:paint forKey:@"backgroundColor"];
    CATransition *name = [CATransition animation];
    name.duration = kUnpick;
    name.timingFunction = paint.timingFunction;
    [nameIn(chip).layer addAnimation:name forKey:kCATransition];
    UIView *pane = objc_getAssociatedObject(chip, &kPaneKey);
    [UIView performWithoutAnimation:^{ SGRShowGlass(pane, NO); }];
    [UIView animateWithDuration:kUnpick delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ SGRShowGlass(pane, YES); } completion:nil];
}

// One of the genres' row's chips: glass, unless it is the picked one, which stays as Spotify paints it.
static void dressGenre(UIView *chip) {
    if (chip.bounds.size.width <= 1) return;
    UIView *pill = nil;
    for (UIView *sub in chip.subviews) {
        if ([sub isMemberOfClass:sPillClass]) pill = sub;
    }
    CGFloat alpha = chip.superview.alpha;
    if (pill && SGRPillIsSelected(pill)) {
        ((UIView *)objc_getAssociatedObject(chip, &kPaneKey)).hidden = YES;
        CGColorRef paint = pill.layer.backgroundColor;
        if (paint) objc_setAssociatedObject(chip, &kGreenKey, [UIColor colorWithCGColor:paint], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIColor *green = objc_getAssociatedObject(chip, &kGreenKey);
    objc_setAssociatedObject(chip, &kGreenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Not in an animation of Spotify's, or the glass is shaped from a corner.
    [UIView performWithoutAnimation:^{
        if (pill.layer.backgroundColor) pill.layer.backgroundColor = NULL;
        SGRGlassCapsuleInside(chip, &kPaneKey, chip.bounds.size, NO);
        if (alpha < 0.01) showAt(chip, 0);
    }];
    if (green && alpha >= 0.01) unpick(chip, pill, green);
}

// The picked genre's item in the row's scroll view, nil with none picked.
static UIView *pickedItem(UIView *scroll) {
    for (UIView *item in scroll.subviews) {
        if (![item isMemberOfClass:sItemClass] || item.hidden) continue;
        for (UIView *chip in item.subviews) {
            if (![chip isMemberOfClass:sChipClass]) continue;
            for (UIView *pill in chip.subviews) {
                if ([pill isMemberOfClass:sPillClass] && SGRPillIsSelected(pill)) return item;
            }
        }
    }
    return nil;
}

// The genre the button follows: the picked one, or the one just let go.
static UIView *riderIn(UIView *scroll) {
    UIView *picked = pickedItem(scroll);
    if (picked) {
        objc_setAssociatedObject(scroll, &kRiderKey, picked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return picked;
    }
    UIView *last = objc_getAssociatedObject(scroll, &kRiderKey);
    return last.superview == scroll ? last : nil;
}

// "Make this a playlist" on glass in place of its outline.
static void dressButton(UIView *button) {
    if (button.bounds.size.width <= 1) return;
    SGForEachView(button, ^(UIView *v) {
        for (CALayer *layer in v.layer.sublayers) {
            if (SGClassEndsWith(layer.class, @"BackgroundLayer") && !layer.hidden) layer.hidden = YES;
        }
    });
    SGRGlassCapsuleInside(button, &kPaneKey, button.bounds.size, NO);
    if (button.alpha < 0.01) showAt(button, 0);
}

UIView *SGRPlaylistChipGlass(UIView *chip) {
    return objc_getAssociatedObject(chip, &kPaneKey);
}

// `chip` on a glass capsule, and whatever Spotify draws as its material gone.
static void glassCapsule(UIView *chip) {
    if (!chip.window || chip.bounds.size.width <= 1 || !SGRPlaylistPageOf(chip)) return;
    // Select mode's tiles have their glass from PlaylistSelect.x, whatever this switch says.
    if (SGRPlaylistSelectHost(chip)) return;
    UIView *pane = SGRGlassCapsuleInside(chip, &kPaneKey, chip.bounds.size, NO);
    for (UIView *part in chip.subviews) {
        if (part == pane) continue;
        if (SGClassNamed(part.class, @"FrostedChipView")) {
            SGRConceal(part);
            continue;
        }
        for (UIView *sub in part.subviews) {
            if ([sub isKindOfClass:UIVisualEffectView.class]) SGRConceal(sub);
        }
    }
}

// Spotify hides and takes out the button the moment the genre is let go, so what goes back with the genre is a
// stand-in: a pane of the Kit's glass and a picture of what the button showed, on the button's own slide.
static void leave(UIView *button) {
    CAAnimation *spring = [button.layer animationForKey:kSlide];
    UIView *content = button.subviews.lastObject;
    if (!spring || !content || content == objc_getAssociatedObject(button, &kPaneKey)) return;
    UIView *picture = [content snapshotViewAfterScreenUpdates:NO];
    UIView *standIn = [[UIView alloc] initWithFrame:button.frame];
    standIn.userInteractionEnabled = NO;
    __block UIView *pane;
    [UIView performWithoutAnimation:^{
        pane = SGRGlassCapsuleInside(standIn, &kPaneKey, standIn.bounds.size, NO);
        picture.frame = content.frame;
        [standIn addSubview:picture];
        [button.superview addSubview:standIn];
    }];
    [standIn.layer addAnimation:spring forKey:kSlide];
    // On the next turn: a stand-in not yet drawn has nothing to fade from, and would be gone at once.
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:kButtonOut delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            picture.alpha = 0;
            SGRShowGlass(pane, NO);
        } completion:^(BOOL done) {
            [standIn removeFromSuperview];
        }];
    });
}

// The row's chips and its button, each chip as wide as its name and the padding, one gap apart. Every width comes
// from the name, so a row already set out is left as it is.
static void space(UIView *row) {
    UIScrollView *scroll = (UIScrollView *)SGFirstView(row, ^BOOL(UIView *v) { return [v isKindOfClass:UIScrollView.class]; });
    if (!scroll || rightToLeft(scroll)) return;
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    UIView *rider = riderIn(scroll);
    BOOL picked = pickedItem(scroll) != nil;
    for (UIView *v in scroll.subviews) {
        BOOL chip = [v isMemberOfClass:sItemClass], button = [v isMemberOfClass:sButtonClass];
        if (button) [UIView performWithoutAnimation:^{ dressButton(v); }];
        // The button is placed while still faded out, so it counts from the pick on. With nothing picked it is on
        // its way out and takes no room.
        if ((chip ? v.alpha > 0.01 : button && picked) && !v.hidden && v.bounds.size.width > 1) [items addObject:v];
    }
    if (!items.count) return;
    [items sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        // The button is last wherever it stands for the moment.
        BOOL first = [a isMemberOfClass:sButtonClass], second = [b isMemberOfClass:sButtonClass];
        if (first != second) return first ? NSOrderedDescending : NSOrderedAscending;
        return [@(CGRectGetMinX(a.frame)) compare:@(CGRectGetMinX(b.frame))];
    }];
    CGFloat x = 0;
    for (UIView *item in items) {
        CGRect frame = item.frame;
        UILabel *name = [item isMemberOfClass:sItemClass] ? nameIn(item) : nil;
        CGFloat width = name ? ceil(name.intrinsicContentSize.width) + 2 * kNamePadding : frame.size.width;
        // On the first pick Spotify has not placed the button yet (above the row, simulator log): the genre's height.
        CGFloat y = !name && rider && [item isMemberOfClass:sButtonClass] ? CGRectGetMidY(rider.frame) - frame.size.height / 2 : frame.origin.y;
        CGRect spaced = CGRectMake(x, y, width, frame.size.height);
        if (!CGRectEqualToRect(frame, spaced)) item.frame = spaced;
        x = CGRectGetMaxX(spaced) + kGap;
    }
    CGFloat end = x - kGap;
    if (fabs(scroll.contentSize.width - end) > 0.5) scroll.contentSize = CGSizeMake(end, scroll.contentSize.height);
    // Every chip, the fading ones too: none of them is to change shape on the way. The button last, by its rider's way.
    CGFloat ride = 0;
    for (UIView *item in scroll.subviews) {
        if (![item isMemberOfClass:sItemClass]) continue;
        CGFloat off = slide(item, 0);
        if (item == rider) ride = off;
    }
    for (UIView *item in scroll.subviews) {
        if (![item isMemberOfClass:sButtonClass]) continue;
        // On its way out it is set behind the genre's new place (buttonX), and slides there with it.
        if (!picked && rider) item.frame = CGRectOffset(item.frame, CGRectGetMaxX(rider.frame) + kGap - CGRectGetMinX(item.frame), 0);
        // A button Spotify has only just made, it fades in after its own wait, which would hide the ride.
        if (picked) [item.layer removeAnimationForKey:@"opacity"];
        slide(item, ride);
    }
}

%hook _TtCE15Encore_ChipsKitO16EncoreFoundation6Encore15NestedChipsView
- (void)layoutSubviews {
    UIView *row = (UIView *)self;
    BOOL playlist = SGRPlaylistPageOf(row) != nil;
    if (playlist) {
        SGForEachView(row, ^(UIView *v) {
            if ([v isMemberOfClass:sChipClass]) widen(v);
        });
    }
    %orig;
    if (!playlist) return;
    space(row);
    SGForEachView(row, ^(UIView *v) {
        if ([v isMemberOfClass:sChipClass]) dressGenre(v);
    });
}
%end

// Where the button goes instead of `x`: after the picked genre at its wider width, or after the one just let go.
// An outlined button is on many screens: any other keeps `x`.
static CGFloat buttonX(UIView *button, CGFloat x) {
    UIView *scroll = button.superview;
    if (![scroll.superview isKindOfClass:sRowClass] || rightToLeft(scroll) || !SGRPlaylistPageOf(scroll)) return x;
    UIView *rider = riderIn(scroll);
    return rider ? CGRectGetMaxX(rider.frame) + kGap : x;
}

// Spotify puts the button after the picked genre at the width it gave it, and does so after the row's layout.
%hook _TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button9Secondary
- (void)setFrame:(CGRect)frame {
    frame.origin.x = buttonX((UIView *)self, frame.origin.x);
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    CGFloat half = ((UIView *)self).bounds.size.width / 2;
    center.x = buttonX((UIView *)self, center.x - half) + half;
    %orig(center);
}
- (void)setAlpha:(CGFloat)alpha {
    %orig(fade((UIView *)self, alpha) ? 1 : alpha);
}
// Spotify reads it back: it is told what it set (without this, the button did not come back after a clear).
- (CGFloat)alpha {
    NSNumber *given = objc_getAssociatedObject(self, &kAlphaKey);
    return given ? given.doubleValue : %orig;
}
// Only a button on its way out in such a row has a slide and was told to fade to nothing.
- (void)setHidden:(BOOL)hidden {
    NSNumber *given = objc_getAssociatedObject(self, &kAlphaKey);
    if (hidden && given && given.doubleValue < 0.01) leave((UIView *)self);
    %orig;
}
%end

%hook _TtCE15Encore_ChipsKitO16EncoreFoundation6Encore14NestedChipView
- (void)setAlpha:(CGFloat)alpha {
    %orig(fade((UIView *)self, alpha) ? 1 : alpha);
}
// Spotify reads it back: it is told what it set (without this, the button did not come back after a clear).
- (CGFloat)alpha {
    NSNumber *given = objc_getAssociatedObject(self, &kAlphaKey);
    return given ? given.doubleValue : %orig;
}
%end

%hook _TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView
- (void)layoutSubviews {
    %orig;
    UIView *chip = (UIView *)self;
    // Encore's chips are on many screens: only the ones in such a row go further.
    if (![chip.superview isMemberOfClass:sItemClass] || !SGRPlaylistPageOf(chip)) return;
    widen(chip);
    dressGenre(chip);
}
%end

%hook _TtC28CollectionSongs_PlaylistImpl24HorizontalEdgeFadingView
- (void)layoutSubviews {
    %orig;
    UIView *fade = (UIView *)self;
    if (fade.layer.mask && SGRPlaylistPageOf(fade)) fade.layer.mask = nil;
}
%end

%ctor {
    if (!SGRedesignedUI() || SGBelowiOS26()) return;
    if (!SGHidden(SGRKeyPlaylistGlassChips)) return;
    sChipClass = NSClassFromString(@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView");
    sPillClass = NSClassFromString(@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8PillView");
    sItemClass = NSClassFromString(@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore14NestedChipView");
    sButtonClass = NSClassFromString(@"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button9Secondary");
    sRowClass = NSClassFromString(@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore15NestedChipsView");
    %init;
    SGRPassView(NSClassFromString(@"Toolbar_ChipKit.ToolbarChipControl"), ^(UIView *chip) { glassCapsule(chip); });
    SGRPassView(NSClassFromString(@"PlaylistMixing_ElementKit.MixingDecoratedCapsuleButtonView"), ^(UIView *chip) { glassCapsule(chip); });
    SGRequireClasses(@[@"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore15NestedChipsView",
                       @"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore14NestedChipView",
                       @"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8ChipView",
                       @"_TtCE15Encore_ChipsKitO16EncoreFoundation6Encore8PillView",
                       @"_TtCCE16Encore_ButtonKitO16EncoreFoundation6Encore6Button9Secondary",
                       @"_TtC28CollectionSongs_PlaylistImpl24HorizontalEdgeFadingView",
                       @"Toolbar_ChipKit.ToolbarChipControl",
                       @"PlaylistMixing_ElementKit.MixingDecoratedCapsuleButtonView"]);
}
