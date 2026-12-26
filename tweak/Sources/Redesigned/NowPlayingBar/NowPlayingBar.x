// The redesign's now playing bar: the album-colored card becomes a glass card with its own artwork shape and the
// progress line under the text. Spotify's own labels, buttons and gestures stay in place.
//
// The full screen player morphs the bar's own card and artwork into the cover art. The bar was
// written to hand itself back to Spotify for that animation, from NowPlaying_ViewPageImpl's
// Show/CloseFullscreenAnimatedTransitioning, but Spotify 9.1.78 never runs the player through those,
// so the handback never happened and is gone; if the morph ever reads as a cut, the place to start is
// Shared/Player/PlayerEvents.h, which does fire. What does move with the player is a stand-in of the
// bar, which BarTransition.x keeps glass behind.
//
// Tree (trees/home.txt): NowPlayingBarContainerViewController.view 402x56 > NowPlayingBarViewController.view
//   at {8,0} 386x56 > UIView 386x56 (the painted card) > artwork 40x40 r=4, title stack,
//   progress line 370x2 at the bottom. The glass pane goes on the container's view.
//
// In a Jam Spotify puts a "Jam by ..." strip on the bar, a SwiftUI _UIHostingView of
// Jam_AttachmentsImpl.JamHatElement as wide as the card and 44pt high, and grows the bar by its height
// (386x100, the track card at y = 44). It paints the strip, or a view around the strip and the track, as
// well, so the card is the painted view that holds the track and has no strip in it. The strip stays out
// of the card's glass and gets a pane of its own above it, since its own paint goes clear with the rest.
// The strip's class is modelled, not recorded: no tree has a Jam in it yet. The 9.1.90 binary has the Jam's
// hat under Jam_AttachmentsImpl.HatRootViewController, so the strip is also known by its controller.
// In the minimized tab bar's row the card docks as it does outside a Jam, and the strip rides above it at
// its width, on its own pane.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRBackdropLuma.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRRestyle.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/Kit/SGRGlyph.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Kit/SGRPass.h"
#import "Redesigned/Kit/SGRSideways.h"
#import "Shared/Navigation/Links.h"
#import "Shared/Player/PlayerEvents.h"
#import "Settings/SGMarquee.h"
#import "Settings/SGPageStyle.h"
#import "Shared/Player/PlayerState.h"
#import "NowPlayingBar.h"
#import "Redesigned/Kit/SGRGlassLook.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Navbar/TabBarColor.h"
#import "Redesigned/Navbar/TabBarGeometry.h"
#import "Redesigned/Pages/Pages.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Theme/AppLook.h"
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>

// A window with both sides at least this long is an iPad's or an open iPhone Duo's.
static const CGFloat kWideSide = 500;

static __weak UIViewController *sg_container;

BOOL SGRBarSlim(UIWindow *window) {
    static BOOL slim = YES;
    if (window) {
        CGSize size = window.bounds.size;
        slim = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && MIN(size.width, size.height) < kWideSide;
    }
    return slim && !SGHidden(SGKeyStock);
}

static BOOL slim(void) {
    return SGRBarSlim(sg_container.viewIfLoaded.window);
}

BOOL SGRBarCompactByDefault(UIWindow *window) {
    return SGRBarSlim(window) && !UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory);
}

BOOL SGRIsBarCompact(UIWindow *window) {
    return SGRUIKitTabBarOn() || SGFlag(SGRKeyBarCompact, SGRBarCompactByDefault(window));   // UIKit's place is 48 pt high
}

// Compact 48pt card styling applies whenever Compact mini player is on, or when minimized into a compact sandwich.
static BOOL SGRIsEffectiveCompact(void) {
    return SGRIsBarCompact(sg_container.viewIfLoaded.window) || (SGRTabBarMinimized() && SGHidden(SGRKeyNavbarCompact));
}

static BOOL circleCover(void) {
    return SGInt(SGRKeyBarArtworkShape, slim() ? SGRBarArtworkShapeRoundedSquare : SGRBarArtworkShapeCircle) == SGRBarArtworkShapeCircle;
}

// In a wide window (SGRWideCardWidth) the card is wider and also has previous, next and the queue.
static BOOL sg_wide;

static BOOL showsNext(void) {
    return sg_wide || SGFlag(SGRKeyBarNextButton, slim());
}

BOOL SGRIsBarProgressEnabled(void) {
    return SGEnabled(SGRKeyBarProgress);
}

static const CGFloat kCardRadius = 24;
static const CGFloat kCompactArtSize = 32.0;           // of 40 pt, or 60 pt on an iPad, inside the 48 pt compact card
static const CGFloat kCompactArtLeading = 14.0;
static const CGFloat kCompactArtShiftX = 2.0;          // 14 pt leading inset inside the 48 pt capsule
static const CGFloat kNonCompactSquareArtScale = 0.85; // 40 pt -> 34 pt inside the 56 pt non-compact capsule
static const CGFloat kNonCompactSquareArtShiftX = 3.0; // 14 pt leading inset inside the 56 pt capsule
static const CGFloat kSquareArtCornerRadius = 6.5;     // visual continuous corner radius for rounded-square artwork
// How far the progress line of the 48 pt card stands in from each end, past the curve of the capsule.
static const CGFloat kProgressInset = 24;
static const CGFloat kProgressLift = 2;   // and over its lower edge, so the glass keeps its rim
// The strip's pane is this much smaller than the strip at each end, so a gap parts it from the card's glass.
static const CGFloat kStripInset = 4;
static NSString *const kUnitId = @"Components.UI.PageInformationUnitNowPlayingBar";
static NSString *const kPageId = @"now-playing-bar-page";
static NSString *const kDeviceLineId = @"now-plaging-bar-connect-content";   // Spotify's spelling
static NSString *const kBullet = @" • ";
static char kGlassKey, kStripGlassKey, kStripFilmKey, kNextButtonKey, kPlayGlyphKey, kPlayTapHookedKey, kTextKey, kArtLockKey, kProgressHiddenByModKey, kWideButtonsKey;
static __weak UIView *sg_card;
static CGRect sg_stripFrame;
static __weak UIView *sg_cardGlass;
static char kTintKey, kCardDimKey, kStripDimKey;
// The track's glass frame in the container's view as the bar was last styled, the strip cut off: the row
// takes the card's height and middle from it, never the bar's, which in a Jam has the strip on top.
static CGRect sg_trackFrame = {{INFINITY, INFINITY}, {0, 0}};
static CGFloat sg_scrollSquish;
static CGFloat sg_searchShiftY;
static __weak UIView *sg_cardArtwork;
static __weak UIView *sg_progress;
// The container's view while it stands in the minimized tab bar's row, below the page that holds it.
static __weak UIView *sg_inline;
static __weak UIView *sg_searchShift;
static BOOL sg_stylingBar;
// The tab bar's moves under way (one can start before the last one ends), and the relayout owed to their end.
static NSInteger sg_barMoves;
static BOOL sg_owedLayout, sg_owedRefresh;

UIView *SGRNowPlayingBarGlassPane(void) {
    return sg_cardGlass.window ? sg_cardGlass : nil;
}

BOOL SGRPlayerMeetsMinimizedBar(void) {
    return SGRTabBarKeepsMinimized() && SGRTabBarMinimized() && SGRNowPlayingBarGlassPane() != nil;
}

CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius) {
    UIView *glass = sg_cardGlass;
    if (!glass.superview || !glass.window || !host) return CGRectNull;
    if (radius) *radius = MIN(kCardRadius, glass.bounds.size.height / 2);
    return [host convertRect:glass.bounds fromView:glass];
}

CGRect SGRNowPlayingRowIn(UIView *host) {
    if (host.traitCollection.horizontalSizeClass != UIUserInterfaceSizeClassCompact) return CGRectNull;
    CGRect row = SGRTabBarGlassRow(host);
    return !CGRectIsNull(row) || sg_inline ? row : SGRNowPlayingCardFrameIn(host, NULL);
}

CGFloat SGRNowPlayingStripHeight(void) {
    return sg_stripFrame.size.height;
}

CGRect SGRNowPlayingArtworkFrameIn(UIView *host) {
    UIView *artwork = sg_cardArtwork;
    if (!artwork.window || !host) return CGRectNull;
    return [host convertRect:artwork.bounds fromView:artwork];
}

UIView *SGRNowPlayingArtworkView(void) {
    static char kPictureKey;
    UIView *picture = SGFindRemembered(sg_card, &kPictureKey, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"Encore.ImageView"];
    });
    if ([picture isDescendantOfView:sg_cardArtwork]) return sg_cardArtwork;
    // An iPad's 60 pt cover keeps Spotify's own shape, so styleCardArtwork passes it over.
    for (UIView *v = picture; v && CGSizeEqualToSize(v.bounds.size, picture.bounds.size); v = v.superview) {
        if (v.clipsToBounds && v.layer.cornerRadius > 0) return v;
    }
    return nil;
}

CGFloat SGRNowPlayingArtworkCornerRadius(CGFloat width) {
    return circleCover()
        ? width / 2.0
        : kSquareArtCornerRadius;
}

// The Jam strip, by its class or by its controller's (Jam_AttachmentsImpl.HatRootViewController, whose view
// can be any hosting view). Only the Jam's: the bar's other hats (ads, sponsors) keep the card out of the row.
// The height keeps out a view of the same module that can hold the track card too.
static BOOL isStrip(UIView *view) {
    if (view.bounds.size.height > 60) return NO;
    if (SGClassNamed(view.class, @"AttachmentsImpl") && SGClassNamed(view.class, @"Hat")) return YES;
    UIResponder *next = view.nextResponder;
    if (![next isKindOfClass:UIViewController.class]) return NO;
    return SGClassNamed(next.class, @"Jam") && SGClassNamed(next.class, @"Hat");
}

static BOOL inStrip(UIView *view, UIView *root) {
    for (UIView *v = view; v && v != root; v = v.superview) if (isStrip(v)) return YES;
    return NO;
}

// SGForEachView over `view`, leaving out each strip under `root` and what is in it, the views inStrip(v, root) says
// yes to, without asking that of every view on the way up. A YES from `fn` ends the walk.
static BOOL eachOutsideStrip(UIView *view, UIView *root, BOOL (^fn)(UIView *view)) {
    if (view != root && isStrip(view)) return NO;
    if (fn(view)) return YES;
    for (UIView *sub in view.subviews) {
        if (eachOutsideStrip(sub, root, fn)) return YES;
    }
    return NO;
}

static UIView *stripIn(UIView *root) {
    return SGFirstView(root, ^BOOL(UIView *v) { return isStrip(v); });
}

static BOOL SGRIsRTL(UIView *view) {
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

static BOOL insideInformationContainer(UIView *view, UIView *root) {
    for (UIView *v = view; v && v != root; v = v.superview) {
        if (SGClassNamed(v.class, @"InformationContainer")
            || [v.accessibilityIdentifier isEqualToString:kPageId]
            || [v.accessibilityIdentifier isEqualToString:kUnitId]) {
            return YES;
        }
    }
    return NO;
}

// The listener's avatar at the strip's right end: a small round SwiftUI view (24pt, r=12) whose fill is the
// colour behind the initial. Stripping it like the rest of the bar's paint left the letter alone on the glass.
// SGRRepaint.x asks as well, so the fill Spotify paints later stays.
BOOL SGRIsStripAvatar(UIView *view) {
    CGSize size = view.bounds.size;
    if (size.height < 16 || size.height > 44 || fabs(size.width - size.height) > 1) return NO;
    if (view.layer.cornerRadius < size.height / 2 - 1) return NO;
    for (UIView *v = view.superview; v; v = v.superview) if (isStrip(v)) return YES;
    return NO;
}

// SGStripBackgrounds (Core/SGViewTree.m) for the bar, except that it leaves the strip's avatar and what is in it.
static void stripBar(UIView *view) {
    if (SGRIsStripAvatar(view)) return;
    if ([view isKindOfClass:UIVisualEffectView.class]) return;
    if (!SGKeepsColor(view)) view.layer.backgroundColor = NULL;
    if ([view.layer isKindOfClass:CAGradientLayer.class] || SGClassNamed(view.class, @"GradientView")) view.hidden = YES;
    for (CALayer *layer in view.layer.sublayers) {
        if ([layer isKindOfClass:CAGradientLayer.class]) layer.hidden = YES;
    }
    for (UIView *sub in view.subviews) stripBar(sub);
}
// What holds the track on the bar: the title and artist block, else the artwork (a 36 to 48pt square that
// is not a button), never anything in the strip. Nil when neither is there.
static UIView *trackMarker(UIView *bar) {
    __block UIView *info = nil, *artwork = nil;
    eachOutsideStrip(bar, bar, ^BOOL(UIView *v) {
        if (SGClassNamed(v.class, @"InformationContainer")) info = v;
        CGSize size = v.bounds.size;
        BOOL square = size.width >= 36 && size.width <= 48 && fabs(size.width - size.height) < 1;
        if (!artwork && square && ![v isKindOfClass:UIControl.class]) artwork = v;
        return info != nil;
    });
    return info ?: artwork;
}

// A card holds the track and has no strip in it; one with the strip in it only when there is no other.
// Among equals the largest, which outside a Jam is the card it always was.
static BOOL isGoodCard(UIView *card, UIView *bar, UIView *marker) {
    return SGIsInside(card, bar) && !inStrip(card, bar) && (!marker || [marker isDescendantOfView:card]);
}

static UIView *chooseCard(UIView *bar, UIView *marker) {
    UIView *best = nil;
    BOOL bestHasStrip = NO;
    CGFloat bestArea = 0;
    for (UIView *v in sgr_nowPlayingPainted) {
        // Card sized: the paint itself has gone clear by now.
        if (!SGLooksLikeCard(v, UIColor.whiteColor.CGColor) || !isGoodCard(v, bar, marker)) continue;
        BOOL hasStrip = stripIn(v) != nil;
        CGFloat area = v.bounds.size.width * v.bounds.size.height;
        BOOL better = !best || (hasStrip != bestHasStrip ? !hasStrip : area > bestArea);
        if (!better) continue;
        best = v;
        bestHasStrip = hasStrip;
        bestArea = area;
    }
    return best;
}

// Fallback when nothing is painted: the box around artwork, text and the small buttons.
static CGRect contentBounds(UIView *bar, UIView *target) {
    __block CGRect box = CGRectNull;
    eachOutsideStrip(bar, bar, ^BOOL(UIView *v) {
        if (v.hidden || v.alpha == 0) return NO;
        CGFloat width = v.bounds.size.width;
        BOOL content = ([v isKindOfClass:UIImageView.class] && width >= 20 && width <= 120)
            || [v isKindOfClass:UILabel.class]
            || ([v isKindOfClass:UIControl.class] && width <= 100);
        if (content) box = CGRectUnion(box, SGFrameIn(v, target));
        return NO;
    });
    return CGRectIsNull(box) ? box : CGRectInset(box, -10, -8);
}

static void roundView(UIView *view, CGFloat radius) {
    if (view.layer.cornerRadius != radius) view.layer.cornerRadius = radius;
    if (view.layer.cornerCurve != kCACornerCurveContinuous) view.layer.cornerCurve = kCACornerCurveContinuous;
}

static BOOL insideControlOrStack(UIView *view, UIView *root) {
    for (UIView *v = view; v && v != root; v = v.superview) {
        if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UIStackView.class]) return YES;
    }
    return NO;
}

static void resetArtworkTransform(UIView *card) {
    UIView *art = sg_cardArtwork;
    if (art && (!card || [art isDescendantOfView:card]) && !CGAffineTransformIsIdentity(art.transform)) {
        art.transform = CGAffineTransformIdentity;
    }
}

// A video episode's picture fills Spotify's card from its leading edge (99.3 x 56 pt on 9.2.10, 16:9), wider than any cover.
static BOOL isWidePicture(UIView *view) {
    CGSize size = view.bounds.size;
    return size.height >= 40 && size.height <= 60 && size.width > size.height * 1.2 && size.width < size.height * 2.5;
}

// The Compact card's height and leading inset for it, as a cover's, in its own shape. Its place is Spotify's own in the
// card, so nothing here counts on the 8 pt a cover keeps from the edge.
static void styleWidePicture(UIView *art, UIView *card) {
    CGFloat scale = kCompactArtSize / art.bounds.size.height;
    CGFloat width = art.bounds.size.width * scale;
    CGFloat center = [card convertPoint:art.center fromView:art.superview].x;
    CGFloat wanted = SGRIsRTL(card) ? card.bounds.size.width - kCompactArtLeading - width / 2 : kCompactArtLeading + width / 2;
    // Spotify's own corners, which styleCardArtwork gives back without Compact.
    if (!objc_getAssociatedObject(art, &kArtLockKey)) objc_setAssociatedObject(art, &kArtLockKey, @(art.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    roundView(art, kSquareArtCornerRadius / scale);
    art.clipsToBounds = YES;
    art.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale), CGAffineTransformMakeTranslation(wanted - center, 0));
}

static void styleCardArtwork(UIView *card, BOOL compact, BOOL isCircle) {
    resetArtworkTransform(card);

    // Compact alone styles an iPad's 60 pt cover, which has Spotify's own corners back without it.
    UIView *art = sg_cardArtwork;
    NSNumber *corner = art.bounds.size.width > 48 && !compact ? objc_getAssociatedObject(art, &kArtLockKey) : nil;
    if (corner) {
        SGForEachView(art, ^(UIView *v) { if (CGSizeEqualToSize(v.bounds.size, art.bounds.size)) roundView(v, corner.doubleValue); });
        objc_setAssociatedObject(art, &kArtLockKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sg_cardArtwork = nil;
    }

    // Non-compact default (Circle): match upstream's lightweight walk unless restoring from RoundedSquare/Compact.
    if (!compact && isCircle) {
        eachOutsideStrip(card, card, ^BOOL(UIView *v) {
            CGSize size = v.bounds.size;
            BOOL square = size.width >= 36 && size.width <= 48 && fabs(size.width - size.height) < 1;
            BOOL wasStyled = objc_getAssociatedObject(v, &kArtLockKey) != nil;
            if (!square || (v.layer.cornerRadius <= 0 && !wasStyled)) return NO;
            if (v.layer.cornerRadius >= size.width / 2 && !wasStyled) {
                if (!sg_cardArtwork) sg_cardArtwork = v;
                return NO;
            }
            UIView *outer = v;
            for (UIView *u = v; u && u != card && CGSizeEqualToSize(u.bounds.size, size); u = u.superview) {
                roundView(u, size.width / 2);
                u.clipsToBounds = YES;
                outer = u;
            }
            if (wasStyled || objc_getAssociatedObject(outer, &kArtLockKey)) {
                SGForEachView(outer, ^(UIView *sub) {
                    if (fabs(sub.bounds.size.width - size.width) < 2 && fabs(sub.bounds.size.height - size.height) < 2) {
                        roundView(sub, size.width / 2);
                        sub.clipsToBounds = YES;
                    }
                });
                objc_setAssociatedObject(outer, &kArtLockKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            sg_cardArtwork = outer;
            return NO;
        });
        return;
    }

    CGFloat largest = compact ? 60 : 48;
    BOOL rtl = SGRIsRTL(card);
    __block UIView *foundView = nil;
    if (sg_cardArtwork && [sg_cardArtwork isDescendantOfView:card]) {
        CGSize sz = sg_cardArtwork.bounds.size;
        if (sz.width >= 32 && sz.width <= largest && fabs(sz.width - sz.height) < 2) {
            foundView = sg_cardArtwork;
        }
    }
    if (!foundView && compact) {
        UIView *wide = sg_cardArtwork && [sg_cardArtwork isDescendantOfView:card] && isWidePicture(sg_cardArtwork) ? sg_cardArtwork
            : SGFirstView(card, ^BOOL(UIView *v) {
                if (inStrip(v, card) || insideInformationContainer(v, card) || insideControlOrStack(v, card) || !isWidePicture(v)) return NO;
                CGRect inCard = SGFrameIn(v, card);
                return (rtl ? card.bounds.size.width - CGRectGetMaxX(inCard) : inCard.origin.x) <= 36;
            });
        if (wide) {
            styleWidePicture(wide, card);
            sg_cardArtwork = wide;
            return;
        }
    }
    if (!foundView) {
        foundView = SGFirstView(card, ^BOOL(UIView *v) {
            if (inStrip(v, card) || insideInformationContainer(v, card) || insideControlOrStack(v, card)) return NO;
            CGSize size = v.bounds.size;
            BOOL square = size.width >= 32 && size.width <= largest && fabs(size.width - size.height) < 2;
            CGRect inCard = SGFrameIn(v, card);
            if (!square || (rtl ? card.bounds.size.width - CGRectGetMaxX(inCard) : inCard.origin.x) > 36) return NO;
            if (!compact && isCircle && v.layer.cornerRadius <= 0 && !objc_getAssociatedObject(v, &kArtLockKey)) return NO;
            return YES;
        });
    }

    if (foundView) {
        CGSize size = foundView.bounds.size;
        UIView *outer = foundView;
        for (UIView *u = foundView; u && u != card && CGSizeEqualToSize(u.bounds.size, size); u = u.superview) {
            outer = u;
        }
        if (!objc_getAssociatedObject(outer, &kArtLockKey)) {
            objc_setAssociatedObject(outer, &kArtLockKey, @(foundView.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [outer setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [outer setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        }
        CGFloat baseWidth = size.width > 0 ? size.width : 40.0;
        CGFloat artScale = compact ? kCompactArtSize / baseWidth : (isCircle ? 1.0 : kNonCompactSquareArtScale);
        CGFloat artShiftX = compact ? kCompactArtShiftX - (baseWidth - 40.0) / 2.0 : (isCircle ? 0.0 : kNonCompactSquareArtShiftX);
        CGFloat radius = isCircle ? (baseWidth / 2.0) : (kSquareArtCornerRadius / artScale);
        // Round both the outer wrapper and all matching square image views inside it so neither background nor cover bleeds.
        for (UIView *u = foundView; u && u != card && CGSizeEqualToSize(u.bounds.size, size); u = u.superview) {
            roundView(u, radius);
            u.clipsToBounds = YES;
        }
        SGForEachView(outer, ^(UIView *sub) {
            if (fabs(sub.bounds.size.width - size.width) < 2 && fabs(sub.bounds.size.height - size.height) < 2) {
                roundView(sub, radius);
                sub.clipsToBounds = YES;
            }
        });
        if (fabs(artScale - 1.0) > 0.001 || fabs(artShiftX) > 0.001) {
            outer.transform = CGAffineTransformConcat(
                CGAffineTransformMakeScale(artScale, artScale),
                CGAffineTransformMakeTranslation(rtl ? -artShiftX : artShiftX, 0.0)
            );
        } else {
            outer.transform = CGAffineTransformIdentity;
        }
        sg_cardArtwork = outer;
    }
}

static void syncProgressVisibility(UIView *progress, BOOL showProgress) {
    if (!progress) return;
    if (!showProgress) {
        if (progress.alpha > 0) {
            progress.alpha = 0;
            objc_setAssociatedObject(progress, &kProgressHiddenByModKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (objc_getAssociatedObject(progress, &kProgressHiddenByModKey)) {
        objc_setAssociatedObject(progress, &kProgressHiddenByModKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        progress.alpha = 1;
    }
}

// Under the text, 226pt on a full width card, shorter on the one in the minimized tab bar: past the cover at the
// leading end, short of the buttons at the other.
static CGRect progressLineIn(UIView *card) {
    CGFloat width = MAX(0, card.bounds.size.width - 160);
    return CGRectMake(SGRIsRTL(card) ? card.bounds.size.width - 52 - width : 52, card.bounds.size.height - 6, width, 2);
}

static void restyleSystemCardContent(UIView *card, CGRect pillRect) {
    if (!card) return;
    BOOL compact = SGRIsEffectiveCompact();
    BOOL isCircle = circleCover();
    styleCardArtwork(card, compact, isCircle && !SGRLookNow().square);

    __block UIView *progress = sg_progress;
    if (![progress isDescendantOfView:card]) {
        progress = nil;
        CGFloat minWidth = compact ? MAX(80.0, card.bounds.size.width * 0.5) : 200.0;
        eachOutsideStrip(card, card, ^BOOL(UIView *v) {
            if (compact && (insideInformationContainer(v, card) || insideControlOrStack(v, card))) return NO;
            CGSize sz = v.bounds.size;
            if (sz.height > 0.5 && sz.height <= 3.0 && sz.width >= minWidth && v.superview.bounds.size.height >= 40.0) {
                if (!compact || CGRectGetMinY(SGFrameIn(v, card)) >= card.bounds.size.height * 0.65) {
                    progress = v;
                    return YES;
                }
            }
            return NO;
        });
        sg_progress = progress;
    }
    if (!progress) return;

    BOOL showProgress = SGRIsBarProgressEnabled();
    syncProgressVisibility(progress, showProgress);
    if (!showProgress || !compact) {
        if (!CGAffineTransformIsIdentity(progress.transform)) {
            progress.transform = CGAffineTransformIdentity;
        }
        if (showProgress) {
            CGRect inCard = progressLineIn(card);
            CGRect target = progress.superview ? [progress.superview convertRect:inCard fromView:card] : inCard;
            if (!CGRectEqualToRect(progress.frame, target)) {
                progress.frame = target;
                [progress setNeedsLayout];
                [progress layoutIfNeeded];
            }
        }
        return;
    }

    if (progress.superview && !CGRectIsNull(pillRect) && pillRect.size.width > 3 * kProgressInset) {
        CGSize pBounds = progress.bounds.size;
        CGRect rawInSuper = CGRectMake(progress.center.x - pBounds.width / 2.0,
                                       progress.center.y - pBounds.height / 2.0,
                                       pBounds.width,
                                       pBounds.height);
        CGRect pFrame = [card convertRect:rawInSuper fromView:progress.superview];
        if (pBounds.width > 1.0 && pBounds.height > 0.1 && pFrame.size.width > 1.0 && pFrame.size.height > 0.1) {
            CGFloat targetBottom = CGRectGetMaxY(pillRect) - kProgressLift;
            CGFloat tx = CGRectGetMidX(pillRect) - CGRectGetMidX(pFrame);
            CGFloat ty = targetBottom - CGRectGetMaxY(pFrame);
            CGFloat rawScaleX = (pillRect.size.width - 2 * kProgressInset) / pFrame.size.width;
            CGFloat sx = fabs(rawScaleX - 1.0) > 0.001 ? rawScaleX : 1.0;
            CGAffineTransform target = CGAffineTransformMakeTranslation(tx, ty);
            if (sx != 1.0) {
                target = CGAffineTransformConcat(CGAffineTransformMakeScale(sx, 1.0), target);
            }
            if (!CGAffineTransformEqualToTransform(progress.transform, target)) {
                progress.transform = target;
            }
        }
    }
}

static void restyleCardContent(UIView *card, BOOL nativeDuration) {
    if (!card) return;
    BOOL compact = SGRIsEffectiveCompact();
    BOOL isCircle = circleCover();
    styleCardArtwork(card, compact, isCircle);
    // A named native duration slot is positioned separately by SGRDurationFollower,
    // never also selected by the generic short-view heuristic.
    if (nativeDuration) { sg_progress = nil; return; }
    __block UIView *progress = sg_progress;
    if (![progress isDescendantOfView:card]) {
        progress = nil;
        eachOutsideStrip(card, card, ^BOOL(UIView *v) {
            CGRect f = v.frame;
            if (f.size.height <= 3 && f.size.width >= 200 && v.superview.bounds.size.height >= 40) progress = v;
            return progress != nil;
        });
        sg_progress = progress;
    }
    if (!progress) return;
    BOOL showProgress = SGRIsBarProgressEnabled();
    syncProgressVisibility(progress, showProgress);
    if (!showProgress) return;
    CGRect inCard = progressLineIn(card);
    CGRect target = progress.superview ? [progress.superview convertRect:inCard fromView:card] : CGRectZero;
    if (!CGRectEqualToRect(progress.frame, target)) {
        progress.frame = target;
        [progress setNeedsLayout];
        [progress layoutIfNeeded];
    }
}

// A single owner for the named duration slot. Keep Spotify's slider and
// its playback updates intact. Place only the inner drawing wrapper, in its
// own parent's coordinate system, on the actual glass capsule's lower edge.
// During the short geometry transition sample both presentation layers;
// there is no second progress-only spring that can finish before the glass.
@interface SGRDurationFollower : NSObject
@property(nonatomic, weak) UIView *duration;
@property(nonatomic, weak) UIView *glass;
@property(nonatomic, weak) UIView *track;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic) CGRect lastPane, lastTrackBounds;
@property(nonatomic) CGPoint lastTrackCenter;
@property(nonatomic) CFTimeInterval until;
- (void)follow:(UIView *)duration glass:(UIView *)glass;
@end

@implementation SGRDurationFollower
- (void)stop {
    [self.link invalidate];
    self.link = nil;
}
- (BOOL)placePresentation:(BOOL)presentation {
    UIView *duration = self.duration, *glass = self.glass, *track = self.track;
    if (!duration.window || duration.window != glass.window || track.superview != duration) return NO;
    CALayer *d = duration.layer, *g = glass.layer, *t = track.layer;
    if (presentation && d.presentationLayer && g.presentationLayer && t.presentationLayer) {
        d = d.presentationLayer;
        g = g.presentationLayer;
        t = t.presentationLayer;
    }
    CGRect pane = [d convertRect:g.bounds fromLayer:g];
    CGFloat nativeWidth = CGRectGetWidth(t.bounds), stroke = CGRectGetHeight(t.bounds);
    CGFloat height = CGRectGetHeight(pane), width = CGRectGetWidth(pane);
    if (!isfinite(CGRectGetMidX(pane)) || !isfinite(CGRectGetMidY(pane)) ||
        !isfinite(nativeWidth) || !isfinite(stroke) || !isfinite(height) || !isfinite(width) ||
        nativeWidth <= 0 || stroke <= 0 || height < 20 || width < 40) return NO;
    const CGFloat clearance = SGRIsEffectiveCompact() ? kProgressLift : 1.0;
    CGFloat radius = MIN(kCardRadius, height / 2);
    CGFloat inset = SGRIsEffectiveCompact() ? kProgressInset : MAX(8, SGRTabProgressInset(radius, clearance));
    CGFloat visibleWidth = MIN(nativeWidth, MAX(1, width - 2 * inset));
    CGPoint center = CGPointMake(CGRectGetMidX(pane), CGRectGetMaxY(pane) - clearance - stroke / 2);
    CGAffineTransform placement = CGAffineTransformMake(visibleWidth / nativeWidth, 0, 0, 1,
        center.x - t.position.x, center.y - t.position.y);
    if (!CGAffineTransformEqualToTransform(track.transform, placement)) {
        // Presentation geometry is already interpolated. Avoid animating the
        // correction again, including on an intervening native layout pass.
        [UIView performWithoutAnimation:^{ track.transform = placement; }];
    }
    return YES;
}
- (void)tick:(CADisplayLink *)link {
    BOOL done = CACurrentMediaTime() >= self.until;
    if (![self placePresentation:!done] || done) [self stop];
}
- (void)follow:(UIView *)duration glass:(UIView *)glass {
    UIView *track = duration.subviews.firstObject;
    if (!duration.window || duration.window != glass.window || !track) { [self stop]; return; }
    CGRect pane = [duration convertRect:glass.bounds fromView:glass];
    BOOL changed = self.duration != duration || self.glass != glass || self.track != track ||
        !CGRectEqualToRect(pane, self.lastPane) || !CGRectEqualToRect(track.bounds, self.lastTrackBounds) ||
        !CGPointEqualToPoint(track.center, self.lastTrackCenter);
    BOOL first = self.duration != duration || self.track != track || self.glass != glass;
    self.duration = duration; self.glass = glass; self.track = track;
    self.lastPane = pane; self.lastTrackBounds = track.bounds; self.lastTrackCenter = track.center;
    if (first || SGRReduceMotion()) {
        [self stop];
        [self placePresentation:NO];
        return;
    }
    if (changed) {
        self.until = CACurrentMediaTime() + MAX(0.85, UIView.inheritedAnimationDuration + 0.2);
        if (!self.link) {
            self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
            self.link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
            [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
    }
    [self placePresentation:self.link != nil];
}
@end

static void alignDurationProgress(UIView *duration, UIView *glass) {
    static SGRDurationFollower *follower;
    if (!duration || !glass) {
        [follower stop];
        return;
    }
    if (!follower) follower = [SGRDurationFollower new];
    [follower follow:duration glass:glass];
}

// The strip's own pane, a strip high less the gaps, on the card's side the strip is on. It is the card's glass,
// one material with it; the strip's white text reads over a bright page by the fade under the bars (TabBar.x). It is measured from
// the card's settled frame and the strip's height, not from the strip's frame: Spotify animates the strip
// in, and a pane taken from it mid-way sat about 12pt off and cut its ⋯ button. The glass comes in and goes
// by its effect, never by alpha (SGRGlass.h).
// Whether a pane is showing: a UIVisualEffectView by its effect, an SGLegacyGlassView (below iOS 26) by its alpha,
// the two ways SGRShowGlass hides one.
static BOOL paneShown(UIView *pane) {
    if ([pane isKindOfClass:UIVisualEffectView.class]) return ((UIVisualEffectView *)pane).effect != nil;
    return pane.alpha > 0;
}

static void placeStripGlass(UIView *host, UIView *strip, CGRect card, BOOL above) {
    UIView *pane = objc_getAssociatedObject(host, &kStripGlassKey);
    UIView *oldFilm = objc_getAssociatedObject(host, &kStripFilmKey);
    if (!strip) {
        if (pane && paneShown(pane)) {
            SGRStopBehind(pane);
            SGRAnimate(SGRMotionExit, ^{ SGRShowGlass(pane, NO); oldFilm.alpha = 0; }, nil);
        }
        return;
    }
    BOOL made = pane != nil;
    pane = SGGlassFor(host, &kStripGlassKey);
    if (!made) {
        SGRTintBarGlass(pane);
        SGRShowGlass(pane, NO);
        pane.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }
    CGFloat height = strip.bounds.size.height;
    CGRect frame = CGRectMake(card.origin.x, above ? CGRectGetMinY(card) - height : CGRectGetMaxY(card), card.size.width, height);
    pane.frame = CGRectInset(frame, 0, kStripInset);
    CGFloat radius = MIN(kCardRadius, pane.bounds.size.height / 2);
    SGShapeGlass(pane, radius, NO);
    SGRDarkenGlass(pane, &kStripDimKey, radius, SGRBarDim);
    // The same white film as the card and the tab bar (16%), which comes and goes with the pane.
    UIView *film = SGRGlassFilm(host, &kStripFilmKey, pane, radius);
    if (!made) film.alpha = 0;
    if (!paneShown(pane)) SGRAnimate(SGRMotionRespond, ^{ SGRShowGlass(pane, YES); film.alpha = 1; }, nil);
    SGRTintBarGlass(pane);
}

// The bar's left and right edges in its superview, set through the constants of the constraints that hold
// them there (their constants as Spotify set them kept to go back to), or through its frame when it is laid
// out by frame. A frame alone does not move a view laid out by constraints, nor what is constrained inside
// it (harness/tabbar). NO, with nothing changed, when its edges are held some other way, or right to left on a phone.
static NSMapTable<NSLayoutConstraint *, NSNumber *> *sg_constants;
static CGRect sg_fullFrame, sg_narrowFrame;

static void restoreEdges(UIView *bar) {
    for (NSLayoutConstraint *constraint in sg_constants) constraint.constant = [[sg_constants objectForKey:constraint] doubleValue];
    [sg_constants removeAllObjects];
    if (bar.translatesAutoresizingMaskIntoConstraints && CGRectEqualToRect(bar.frame, sg_narrowFrame)) bar.frame = sg_fullFrame;
    sg_narrowFrame = CGRectNull;
}

static BOOL setEdges(UIView *bar, CGFloat left, CGFloat right) {
    // Edges already where they are asked for walk nothing: placeInline asks on every layout pass of the bar.
    if (!SGRIsEffectiveCompact() && fabs(CGRectGetMinX(bar.frame) - left) < 0.25 && fabs(CGRectGetMaxX(bar.frame) - right) < 0.25) return YES;
    UIView *superview = bar.superview;
    if (!superview) return NO;
    if (bar.translatesAutoresizingMaskIntoConstraints) {
        CGRect frame = CGRectMake(left, bar.frame.origin.y, right - left, bar.frame.size.height);
        if (!CGRectEqualToRect(bar.frame, sg_narrowFrame)) sg_fullFrame = bar.frame;
        sg_narrowFrame = frame;
        if (!CGRectEqualToRect(bar.frame, frame)) bar.frame = frame;
        return YES;
    }
    BOOL rtl = SGRIsRTL(superview);
    if (rtl && !sg_wide && !SGRUIKitTabBarOn()) return NO;
    if (!sg_constants) sg_constants = [NSMapTable weakToStrongObjectsMapTable];
    NSUInteger held = 0;
    BOOL changed = NO;
    for (NSLayoutConstraint *constraint in superview.constraints) {
        NSLayoutAttribute attribute = constraint.firstAttribute;
        BOOL barFirst = constraint.firstItem == bar && constraint.secondItem == superview;
        if (!constraint.active || constraint.relation != NSLayoutRelationEqual || constraint.multiplier != 1 || attribute != constraint.secondAttribute
            || (!barFirst && !(constraint.secondItem == bar && constraint.firstItem == superview))) continue;
        BOOL mirrored = rtl && (attribute == NSLayoutAttributeLeading || attribute == NSLayoutAttributeTrailing);
        BOOL isLeft = attribute == NSLayoutAttributeLeft || attribute == (rtl ? NSLayoutAttributeTrailing : NSLayoutAttributeLeading);
        if (!isLeft && !mirrored && attribute != NSLayoutAttributeTrailing && attribute != NSLayoutAttributeRight) continue;
        if (![sg_constants objectForKey:constraint]) [sg_constants setObject:@(constraint.constant) forKey:constraint];
        CGFloat edge = isLeft ? 0 : superview.bounds.size.width, value = isLeft ? left : right;
        CGFloat constant = barFirst != mirrored ? value - edge : edge - value;
        if (fabs(constraint.constant - constant) > 0.05) {
            constraint.constant = constant;
            changed = YES;
        }
        held |= isLeft ? 1 : 2;
    }
    if (held == 3) {
        if (changed) [superview setNeedsLayout];
        return YES;
    }
    restoreEdges(bar);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"now playing bar: its edges are not held by its superview's constraints, so it keeps Spotify's"); });
    return NO;
}

static BOOL hasPlayableNextTrack(SPTPlayerState *state) {
    if (!state) return YES;
    SEL restSel = NSSelectorFromString(@"restrictions");
    id restrictions = [state respondsToSelector:restSel] ? ((id (*)(id, SEL))objc_msgSend)(state, restSel) : nil;
    if (restrictions) {
        SEL disallowReasonsSel = NSSelectorFromString(@"disallowSkippingToNextTrackReasons");
        if ([restrictions respondsToSelector:disallowReasonsSel]) {
            id reasons = ((id (*)(id, SEL))objc_msgSend)(restrictions, disallowReasonsSel);
            if ([reasons respondsToSelector:@selector(count)] && [reasons count] > 0) return NO;
        }
        SEL disallowSel = NSSelectorFromString(@"disallowSkippingToNextTrack");
        if ([restrictions respondsToSelector:disallowSel]) {
            if (((BOOL (*)(id, SEL))objc_msgSend)(restrictions, disallowSel)) return NO;
        }
    }
    SPTPlayerOptions *opts = [state respondsToSelector:@selector(options)] ? state.options : nil;
    if (opts.repeatingContext || opts.repeatingTrack) return YES;
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    if ([future isKindOfClass:NSArray.class]) {
        Class trackClass = objc_getClass("SPTPlayerTrack");
        for (id item in (NSArray *)future) {
            if (trackClass && ![item isKindOfClass:trackClass]) continue;
            SPTPlayerTrack *t = (SPTPlayerTrack *)item;
            NSString *uri = SGURIString([t respondsToSelector:@selector(URI)] ? t.URI : nil);
            NSString *title = [t respondsToSelector:@selector(trackTitle)] ? t.trackTitle : nil;
            if (title.length > 0 && uri.length > 0 && ![uri containsString:@"delimiter"]) return YES;
        }
    }
    return NO;
}

static __weak SGRGlyphView *sg_barPlayGlyph;
static __weak UIView *sg_barPlayView;
static CFTimeInterval sg_barPlayTappedUntil;
static BOOL sg_barPlayTappedPaused;

@interface SGRBarNextButton : UIButton
@property (nonatomic, weak) UIView *fallbackPlayView;
- (void)updateAvailability:(BOOL)animated;
@end

static __weak SGRBarNextButton *sg_barNextButton;

static void refreshBarPlayGlyph(BOOL animated) {
    SGRGlyphView *glyph = sg_barPlayGlyph;
    SPTPlayerState *state = SGPlayerState();
    if (!glyph || !state) return;
    if (CACurrentMediaTime() < sg_barPlayTappedUntil) {
        if (state.isPaused != sg_barPlayTappedPaused) return;
        sg_barPlayTappedUntil = 0;
    }
    [glyph setSymbol:(state.isPaused ? @"play.fill" : @"pause.fill") animated:animated];
}

static void barTextsFollowPlayer(void);
static void barTextsScrollAgain(void);

@interface SGRBarPlayWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRBarPlayWatcher {
    NSString *_uri;
}
- (void)playerStateDidChange:(SPTPlayerState *)state {
    refreshBarPlayGlyph(YES);
    barTextsFollowPlayer();
    // The next song's page may have been laid out long before, beside the bar's window, and had its turns there.
    NSString *uri = SGURIString(state.track.URI);
    if (uri && ![uri isEqualToString:_uri]) barTextsScrollAgain();
    _uri = uri ?: _uri;
    [sg_barNextButton updateAvailability:YES];
}
- (void)barPlayTapped {
    SGRGlyphView *glyph = sg_barPlayGlyph;
    if (!glyph) return;
    sg_barPlayTappedPaused = ![glyph.symbol isEqualToString:@"play.fill"];
    sg_barPlayTappedUntil = CACurrentMediaTime() + 1.0;
    [glyph setSymbol:(sg_barPlayTappedPaused ? @"play.fill" : @"pause.fill") animated:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        refreshBarPlayGlyph(YES);
    });
}
@end

static SGRBarPlayWatcher *sg_barPlayWatcher;

static void styleBarPlayButton(UIView *play) {
    if (!play) return;
    BOOL useCustomGlyph = SGRIsEffectiveCompact() || showsNext();
    SGRGlyphView *glyph = objc_getAssociatedObject(play, &kPlayGlyphKey);
    if (!useCustomGlyph && !glyph) return;
    CGFloat size = sg_wide ? 25 : 19;
    if (glyph && glyph.tag != size) {
        [glyph removeFromSuperview];
        if (useCustomGlyph) glyph = nil;
    }
    __block UIControl *control = [play isKindOfClass:UIControl.class] ? (UIControl *)play : nil;
    if (!control) {
        SGForEachView(play, ^(UIView *v) {
            if (!control && [v isKindOfClass:UIControl.class]) control = (UIControl *)v;
        });
    }
    UIView *host = control ?: play;
    if (!useCustomGlyph) {
        [glyph removeFromSuperview];
        objc_setAssociatedObject(play, &kPlayGlyphKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SGForEachView(host, ^(UIView *v) {
            if (v == host) return;
            if ([v isKindOfClass:UIImageView.class] || SGClassNamed(v.class, @"IconView")) {
                v.alpha = 1;
            }
        });
        if (sg_barPlayView == play) sg_barPlayView = nil;
        if (sg_barPlayGlyph == glyph) sg_barPlayGlyph = nil;
        return;
    }
    SPTPlayerState *state = SGPlayerState();
    if (host.bounds.size.width < 1) {
        [UIView performWithoutAnimation:^{
            [play setNeedsLayout];
            [play layoutIfNeeded];
        }];
    }
    if (!glyph) {
        BOOL paused = state ? state.isPaused : YES;
        glyph = [[SGRGlyphView alloc] initWithSymbol:(paused ? @"play.fill" : @"pause.fill")
                                           pointSize:size
                                              weight:UIImageSymbolWeightRegular];
        glyph.tag = size;
        objc_setAssociatedObject(play, &kPlayGlyphKey, glyph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGForEachView(host, ^(UIView *v) {
        if (v == host || v == glyph || [v isDescendantOfView:glyph]) return;
        if ([v isKindOfClass:UIImageView.class] || SGClassNamed(v.class, @"IconView")) {
            v.alpha = 0;
        }
    });
    if (glyph.superview != host) {
        glyph.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                               | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [host addSubview:glyph];
    } else if (host.subviews.lastObject != glyph) {
        [host bringSubviewToFront:glyph];
    }
    // In the Music app's mini player play stands 2 pt left of where Spotify's button centers it (its recording, 3x:
    // 888.5 px against 894.5), a little further from Next.
    CGFloat inward = (SGRIsEffectiveCompact() && showsNext() && !sg_inline) ? -2.0 : 0;
    CGSize hostSize = host.bounds.size;
    if (hostSize.width >= 1 && hostSize.height >= 1) {
        glyph.center = CGPointMake(hostSize.width / 2.0 + inward, hostSize.height / 2.0);
    }
    if (control && !objc_getAssociatedObject(control, &kPlayTapHookedKey)) {
        [control addTarget:sg_barPlayWatcher action:@selector(barPlayTapped) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(control, &kPlayTapHookedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    sg_barPlayView = play;
    sg_barPlayGlyph = glyph;
    refreshBarPlayGlyph(NO);
}

// Apple Music's mini player shows Play/Pause + Next (`forward.fill`) when expanded above the tab bar,
// and Play/Pause alone when minimized into the tab bar's inline row.
@implementation SGRBarNextButton {
    UIView *_glyphHost;
    UIImageView *_incomingArrow;
    UIImageView *_leftArrow;
    UIImageView *_rightArrow;
    NSUInteger _animToken;
}

// The Music app's Next is two 16 pt arrows 12 pt apart, 24 x 13 pt in all (its recording, 3x: 72 x 40 px).
static const CGFloat kSkipArrowOffset = 6.0;

static UIImageView *makeSkipArrow(void) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightRegular];
    UIImage *img = [[UIImage systemImageNamed:@"play.fill" withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImageView *iv = [[UIImageView alloc] initWithImage:img];
    iv.tintColor = SGRLookNow().barInk ?: SGRPrimary();
    iv.contentMode = UIViewContentModeCenter;
    iv.isAccessibilityElement = NO;
    iv.accessibilityElementsHidden = YES;
    [iv sizeToFit];
    return iv;
}

+ (instancetype)button {
    SGRBarNextButton *btn = [self buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(0, 0, 42, 44);
    btn->_glyphHost = [[UIView alloc] initWithFrame:btn.bounds];
    btn->_glyphHost.userInteractionEnabled = NO;
    btn->_glyphHost.accessibilityElementsHidden = YES;
    btn->_glyphHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [btn addSubview:btn->_glyphHost];
    btn->_incomingArrow = makeSkipArrow();
    btn->_leftArrow = makeSkipArrow();
    btn->_rightArrow = makeSkipArrow();
    btn->_incomingArrow.alpha = 0;
    [btn->_glyphHost addSubview:btn->_incomingArrow];
    [btn->_glyphHost addSubview:btn->_leftArrow];
    [btn->_glyphHost addSubview:btn->_rightArrow];
    [btn resetArrows];
    btn.isAccessibilityElement = YES;
    btn.accessibilityIdentifier = @"SPTNowPlayingNextTrackButton";
    btn.accessibilityLabel = SGL(@"Next");
    btn.accessibilityHint = SGL(@"Skips to the next track");
    btn.accessibilityTraits = UIAccessibilityTraitButton;
    btn.showsLargeContentViewer = YES;
    btn.largeContentTitle = SGL(@"Next");
    btn.largeContentImage = [UIImage systemImageNamed:@"forward.fill"] ?: btn->_leftArrow.image;
    [btn addInteraction:[UILargeContentViewerInteraction new]];
    [btn addTarget:btn action:@selector(sgr_skipNext) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_incomingArrow.alpha < 0.01) [self resetArrows];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect bounds = self.bounds;
    CGFloat dx = MAX(0, (44.0 - bounds.size.width) / 2.0), dy = MAX(0, (44.0 - bounds.size.height) / 2.0);
    return CGRectContainsPoint(CGRectInset(bounds, -dx, -dy), point);
}

- (void)resetArrows {
    CGPoint mid = CGPointMake(CGRectGetMidX(_glyphHost.bounds), CGRectGetMidY(_glyphHost.bounds));
    CGPoint leftPos = CGPointMake(mid.x - kSkipArrowOffset, mid.y);
    CGPoint rightPos = CGPointMake(mid.x + kSkipArrowOffset, mid.y);
    _incomingArrow.transform = CGAffineTransformMakeScale(0.2, 0.2);
    _incomingArrow.center = leftPos;
    _incomingArrow.alpha = 0.0;
    _leftArrow.transform = CGAffineTransformIdentity;
    _leftArrow.center = leftPos;
    _leftArrow.alpha = 1.0;
    _rightArrow.transform = CGAffineTransformIdentity;
    _rightArrow.center = rightPos;
    _rightArrow.alpha = 1.0;
}

- (void)animateSkip {
    if (SGRReduceMotion()) return;
    NSUInteger token = ++_animToken;
    CGPoint mid = CGPointMake(CGRectGetMidX(_glyphHost.bounds), CGRectGetMidY(_glyphHost.bounds));
    CGPoint leftPos = CGPointMake(mid.x - kSkipArrowOffset, mid.y);
    CGPoint rightPos = CGPointMake(mid.x + kSkipArrowOffset, mid.y);
    [UIView performWithoutAnimation:^{
        [self resetArrows];
    }];
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        SGRBarNextButton *s = weakSelf;
        if (!s) return;
        s->_incomingArrow.transform = CGAffineTransformIdentity;
        s->_incomingArrow.center = leftPos;
        s->_incomingArrow.alpha = 1.0;
        s->_leftArrow.center = rightPos;
        s->_rightArrow.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.35, 0.35), CGAffineTransformMakeTranslation(4.0, 0));
        s->_rightArrow.alpha = 0.0;
    } completion:^(BOOL finished) {
        SGRBarNextButton *s = weakSelf;
        if (!s || s->_animToken != token) return;
        [UIView performWithoutAnimation:^{
            [s resetArrows];
        }];
    }];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.accessibilityTraits = enabled ? UIAccessibilityTraitButton : UIAccessibilityTraitButton | UIAccessibilityTraitNotEnabled;
}

- (void)updateAvailability:(BOOL)animated {
    if (self.hidden) return;
    BOOL canSkip = hasPlayableNextTrack(SGPlayerState());
    self.enabled = canSkip;
    void (^apply)(void) = ^{
        self.alpha = canSkip ? 1.0 : 0.35;
    };
    if (animated && self.window) {
        SGRAnimate(SGRMotionFade, apply, nil);
    } else {
        apply();
    }
}

- (void)sgr_skipNext {
    if (!hasPlayableNextTrack(SGPlayerState())) {
        [self updateAvailability:YES];
        return;
    }
    [self animateSkip];
    id player = SGPlayer();
    SEL skipSel = NSSelectorFromString(@"skipToNextTrack");
    if ([player respondsToSelector:@selector(skipToNextTrackWithOptions:)]) {
        [(id<SPTPlayer>)player skipToNextTrackWithOptions:nil];
    } else if ([player respondsToSelector:skipSel]) {
        ((void (*)(id, SEL))objc_msgSend)(player, skipSel);
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    UIView *iv = _glyphHost;
    SGRAnimate(SGRMotionPress, ^{
        iv.alpha = highlighted ? 0.5 : 1.0;
        iv.transform = highlighted ? CGAffineTransformMakeScale(0.9, 0.9) : CGAffineTransformIdentity;
    }, nil);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return gestureRecognizer.view == self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(42, 44);
}
@end

static SGRBarNextButton *ensureNextButton(UIView *bar) {
    if (!bar) return nil;
    SGRBarNextButton *next = objc_getAssociatedObject(bar, &kNextButtonKey);
    BOOL showNext = showsNext();
    BOOL customPlay = SGRIsEffectiveCompact() || showNext;
    if (!showNext && next) {
        if (next.fallbackPlayView) next.fallbackPlayView.transform = CGAffineTransformIdentity;
        [next removeFromSuperview];
        objc_setAssociatedObject(bar, &kNextButtonKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (sg_barNextButton == next) sg_barNextButton = nil;
        next = nil;
    }
    if (!showNext && !customPlay && !sg_barPlayGlyph) return nil;
    __block UIView *play = nil;
    SGForEachView(bar, ^(UIView *v) {
        if (!play && [v.accessibilityIdentifier isEqualToString:@"SPTNowPlayingPlayButton"]) play = v;
    });
    if (!play) {
        UIView *card = sg_card ?: bar;
        SGForEachView(card, ^(UIView *v) {
            if (!play && [v isKindOfClass:UIButton.class] && ![v isKindOfClass:SGRBarNextButton.class]
                && !inStrip(v, card) && !insideInformationContainer(v, card)) {
                play = v;
            }
        });
    }
    if (!play) return next;
    styleBarPlayButton(play);
    if (!showNext) return nil;

    if (!next) {
        next = [SGRBarNextButton button];
        objc_setAssociatedObject(bar, &kNextButtonKey, next, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    sg_barNextButton = next;
    if (!next.hidden && ![next.layer animationForKey:@"opacity"]) {
        [next updateAvailability:NO];
    }

    UIView *playItem = play;
    while (playItem.superview && playItem.superview != bar && ![playItem.superview isKindOfClass:UIStackView.class]) {
        playItem = playItem.superview;
    }
    if ([playItem.superview isKindOfClass:UIStackView.class] && ((UIStackView *)playItem.superview).axis == UILayoutConstraintAxisHorizontal) {
        UIStackView *stack = (UIStackView *)playItem.superview;
        next.fallbackPlayView = nil;
        if (next.superview != stack) {
            [UIView performWithoutAnimation:^{
                next.translatesAutoresizingMaskIntoConstraints = NO;
                NSLayoutConstraint *w = [next.widthAnchor constraintEqualToConstant:42];
                NSLayoutConstraint *h = [next.heightAnchor constraintEqualToConstant:44];
                // Priority 999 avoids unsatisfiable constraint conflicts when UIStackView hides `next` (width == 0 @ 1000).
                w.priority = 999;
                h.priority = 999;
                [NSLayoutConstraint activateConstraints:@[w, h]];
                [next setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [next setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
                [stack addArrangedSubview:next];
            }];
        }
    } else {
        UIView *host = play.superview ?: bar;
        next.fallbackPlayView = play;
        if (next.superview != host) {
            next.translatesAutoresizingMaskIntoConstraints = YES;
            next.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
            [host addSubview:next];
        }
        next.frame = CGRectMake(host.bounds.size.width - 50, round((host.bounds.size.height - 44) / 2.0), 42, 44);
    }
    return next;
}

// A tap on it is not also one on the card, which would open the player (SGRBarNextButton does the same).
@interface SGRBarGlyphButton : SGRGlyphButton
@end
@implementation SGRBarGlyphButton
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return gestureRecognizer.view == self;
}
@end

static SGRGlyphButton *wideButton(NSString *symbol, CGFloat size, NSString *title, void (^tap)(void)) {
    SGRGlyphButton *button = [SGRBarGlyphButton buttonWithSymbol:symbol pointSize:size title:SGL(title)];
    button.onTap = tap;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    // As Next's (ensureNextButton).
    for (NSLayoutConstraint *side in @[[button.widthAnchor constraintEqualToConstant:42], [button.heightAnchor constraintEqualToConstant:44]]) {
        side.priority = 999;
        side.active = YES;
    }
    return button;
}

// The buttons in order: Spotify's others, previous, play, Next and the queue. Previous and the queue are the wide card's.
// Spotify counts Next among its own, and one of its buttons that comes later can land after it. The three of the
// playback do not mirror right to left there.
static void orderButtons(UIView *bar) {
    NSArray<SGRGlyphButton *> *wide = objc_getAssociatedObject(bar, &kWideButtonsKey);
    if (!sg_wide && wide) {
        UIStackView *old = (UIStackView *)wide[0].superview;
        for (UIView *view in old.arrangedSubviews) [old setCustomSpacing:UIStackViewSpacingUseDefault afterView:view];
        for (UIView *button in wide) [button removeFromSuperview];
        objc_setAssociatedObject(bar, &kWideButtonsKey, wide = nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRBarNextButton *next = objc_getAssociatedObject(bar, &kNextButtonKey);
    UIStackView *stack = [next.superview isKindOfClass:UIStackView.class] ? (UIStackView *)next.superview : nil;
    UIView *play = sg_barPlayView;
    while (play && play.superview != stack) play = play.superview;
    if (!stack || !play) return;
    SGRBarWatchButtons(stack, bar);
    if (sg_wide && !wide) {
        wide = @[
            wideButton(@"backward.fill", 17, @"Previous track", ^{ [(id<SPTPlayer>)SGPlayer() skipToPreviousTrackWithOptions:nil]; }),
            wideButton(@"list.bullet", 20, @"Queue", ^{ SGOpenSpotifyURI([NSURL URLWithString:@"spotify:now-playing:queue"]); }),
        ];
        objc_setAssociatedObject(bar, &kWideButtonsKey, wide, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSArray<UIView *> *last = @[play, next];
    if (wide) {
        last = SGRIsRTL(bar) ? @[next, play, wide[0], wide[1]] : @[wide[0], play, next, wide[1]];
    }
    NSMutableArray<UIView *> *row = [stack.arrangedSubviews mutableCopy];
    [row removeObjectsInArray:last];
    // The three of the playback stand together, a little apart from the others.
    UIView *before = row.lastObject;
    if (wide) for (UIView *view in stack.arrangedSubviews) {
        CGFloat gap = view == before ? 10 : view == last[2] ? 6 : UIStackViewSpacingUseDefault;
        if ([stack customSpacingAfterView:view] != gap) [stack setCustomSpacing:gap afterView:view];
    }
    [row addObjectsFromArray:last];
    if ([row isEqualToArray:stack.arrangedSubviews]) return;
    [UIView performWithoutAnimation:^{
        for (UIView *view in last) {
            [stack removeArrangedSubview:view];
            [stack addArrangedSubview:view];
        }
    }];
}

void SGRBarWatchButtons(UIStackView *row, UIView *bar) {
    __weak UIView *weakBar = bar;
    SGRWatchLayout(row, ^(UIView *view) {
        SGRBarHideButtons(weakBar);
        orderButtons(weakBar);
    });
}

// In the row the card keeps the cover, the title and play, as the Music app's does: the device and add
// buttons stand aside while it is there and come back with the full card, the device button staying when the
// Tab bar & mini player page's Device button when minimized asks for it (SGRKeyBarInlineConnect). Only what this hid is shown again.
static NSHashTable<UIView *> *sg_tucked;

static UIView *barExtraStackItem(UIView *v, UIView *bar, BOOL *isConnectOut) {
    if (insideInformationContainer(v, bar)) return nil;
    NSString *name = v.accessibilityIdentifier;
    Class cls = v.class;
    BOOL connect = [name isEqualToString:@"Components.ConnectButtonOutputSwitcher"] ||
                   SGClassNamed(cls, @"ConnectButtonView") || SGClassNamed(cls, @"ConnectStateView");
    if (!connect && ![name isEqualToString:@"Components.UI.AddToButton"]) return nil;
    UIView *item = v;
    while (item.superview && item.superview != bar && ![item.superview isKindOfClass:UIStackView.class]) item = item.superview;
    if (![item.superview isKindOfClass:UIStackView.class] || insideInformationContainer(item, bar)) return nil;
    if (item.bounds.size.width > 64) return nil;
    if (isConnectOut) *isConnectOut = connect;
    return item;
}

static void syncExpandedNextButton(UIView *bar) {
    BOOL showNext = showsNext();
    SGRBarNextButton *next = ensureNextButton(bar);
    orderButtons(bar);
    if (!next) return;
    if (next.hidden && showNext) {
        next.hidden = NO;
        SGRAnimate(SGRMotionRespond, ^{ [next updateAvailability:NO]; }, nil);
    } else if (showNext && ![next.layer animationForKey:@"opacity"]) {
        [next updateAvailability:NO];
    }
    if (next.fallbackPlayView) {
        next.fallbackPlayView.transform = showNext ? CGAffineTransformMakeTranslation(-42.0, 0) : CGAffineTransformIdentity;
    }
}

static void tuckExtras(UIView *bar, BOOL tuck) {
    if (!bar) return;
    if (!sg_tucked) sg_tucked = [NSHashTable weakObjectsHashTable];
    BOOL keepInlineConnect = SGHidden(SGRKeyBarInlineConnect);
    BOOL showNext = showsNext();
    SGRBarNextButton *next = ensureNextButton(bar);

    // A stack hides an item only once the animation it was hidden in ends, so the buttons also fade on
    // their own, out as the card heads for the row and back in after it leaves.
    if (!tuck) {
        NSArray<UIView *> *items = sg_tucked.allObjects;
        [sg_tucked removeAllObjects];
        NSMutableArray<UIView *> *restored = [NSMutableArray array];
        for (UIView *item in items) {
            if (item == next && !showNext) continue;
            if (SGRBarHidesButton(item)) continue;
            item.hidden = NO;
            [restored addObject:item];
        }
        if (restored.count) {
            SGRAnimate(SGRMotionRespond, ^{
                for (UIView *item in restored) {
                    if (item == next) [next updateAvailability:NO];
                    else item.alpha = 1;
                }
            }, nil);
        }
        return;
    }

    if (next) {
        if (!next.hidden) {
            next.hidden = YES;
            SGRAnimate(SGRMotionExit, ^{ next.alpha = 0; }, nil);
            [sg_tucked addObject:next];
        }
        if (next.fallbackPlayView) {
            next.fallbackPlayView.transform = CGAffineTransformIdentity;
        }
    }

    // Never touch ConnectStateView inside InformationContainer (the "playing on..." subtitle row):
    // walking up from it reaches InformationContainer itself and collapses the entire text column.
    SGForEachView(bar, ^(UIView *v) {
        BOOL connect = NO;
        UIView *item = barExtraStackItem(v, bar, &connect);
        if (!item) return;
        if (connect && keepInlineConnect) return;
        if (item.hidden) return;
        item.hidden = YES;
        SGRAnimate(SGRMotionExit, ^{ item.alpha = 0; }, nil);
        [sg_tucked addObject:item];
    });
}

// Brighter than SGRSecondary: what is behind the bar's glass can be a white cover (SGRBarTint), and Clear glass shows more
// of it.
static UIColor *artistsInk(void) {
    static UIColor *normal, *bright;
    static BOOL clear;   // as the glass has it, from launch on
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        normal = [UIColor colorWithWhite:1 alpha:0.82];
        bright = [UIColor colorWithWhite:1 alpha:0.90];
        clear = SGRGlassStyle() == 1;
    });
    return SGRLookNow().barDim ?: SGRIncreaseContrast() || clear ? bright : normal;
}

// The Music app's two lines, the title over the artists, in place of Spotify's "title • artists" and the
// device line under it; the title over the artists in the minimized row too. Each swipe page holds its own track's labels,
// so the text is read from them and drawn over them page by page. The page reads its own VoiceOver label.
@interface SGRBarText : UIView
@property (nonatomic, readonly) SGMarqueeLabel *title, *artists;
@property (nonatomic) BOOL inRow;
- (void)followPlayer;
- (void)scrollAgain;
@end

@implementation SGRBarText
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    _title = [SGMarqueeLabel new];
    _title.textColor = SGRPrimary();
    _title.font = SGRLookFont(SGRFont(UIFontTextStyleSubheadline, UIFontWeightSemibold, UIContentSizeCategoryLarge));
    _artists = [SGMarqueeLabel new];
    _artists.textColor = artistsInk();
    _artists.font = SGRLookFont(SGRFont(UIFontTextStyleFootnote, UIFontWeightRegular, UIContentSizeCategoryLarge));
    _title.partner = _artists;
    _artists.partner = _title;
    [self followPlayer];
    [self addSubview:_title];
    [self addSubview:_artists];
    return self;
}

// A line that scrolls keeps the screen drawing, so long ones stand still while the song does, and under the open player.
- (void)followPlayer {
    SPTPlayerState *state = SGPlayerState();
    _title.paused = _artists.paused = !state || state.isPaused;
    _title.held = _artists.held = SGPlayerCovers(self.window);
}

- (void)scrollAgain {
    [_title scrollAgain];   // and the artists with it
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!SGRIsEffectiveCompact()) {
        CGSize size = self.bounds.size;
        UIColor *primary = SGRLookNow().barInk ?: SGRPrimary(), *secondary = artistsInk();
        if (![_title.textColor isEqual:primary]) _title.textColor = primary;
        if (![_artists.textColor isEqual:secondary]) _artists.textColor = secondary;
        UIFont *titleFont = SGRLookFont(SGRFont(UIFontTextStyleSubheadline, UIFontWeightSemibold, UIContentSizeCategoryLarge));
        UIFont *artistsFont = SGRLookFont(SGRFont(UIFontTextStyleFootnote, UIFontWeightRegular, UIContentSizeCategoryLarge));
        if (_title.font != titleFont && ![_title.font isEqual:titleFont]) _title.font = titleFont;
        if (_artists.font != artistsFont && ![_artists.font isEqual:artistsFont]) _artists.font = artistsFont;
        CGFloat titleHeight = ceil(_title.font.lineHeight), artistsHeight = ceil(_artists.font.lineHeight);
        BOOL two = !_inRow && _artists.text.length;
        // The lines share 2pt of their leading, set as close as the Music app sets its card's.
        CGFloat shared = 2;
        CGFloat top = round((size.height - titleHeight - (two ? artistsHeight - shared : 0)) / 2);
        CGRect titleFrame = CGRectMake(0, top, size.width, titleHeight);
        CGRect artistsFrame = CGRectMake(0, top + titleHeight - shared, size.width, artistsHeight);
        if (!CGRectEqualToRect(_title.frame, titleFrame)) _title.frame = titleFrame;
        if (!CGRectEqualToRect(_artists.frame, artistsFrame)) _artists.frame = artistsFrame;
        CGFloat artistsAlpha = two ? 1 : 0;
        if (_artists.alpha != artistsAlpha) {
            _artists.alpha = artistsAlpha;
            // It had its turns unseen in the tab bar's row.
            if (two) [self scrollAgain];
        }
        return;
    }
    static UIFont *compactTitleFont, *compactArtistsFont;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        compactTitleFont = SGRLookFont([UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold]);
        compactArtistsFont = SGRLookFont([UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular]);
    });
    [UIView performWithoutAnimation:^{
        CGSize size = self.bounds.size;
        UIColor *primary = SGRLookNow().barInk ?: SGRPrimary();
        if (![_title.textColor isEqual:primary]) _title.textColor = primary;
        UIColor *artistColor = artistsInk();
        if (![_artists.textColor isEqual:artistColor]) _artists.textColor = artistColor;
        if (_title.font != compactTitleFont && ![_title.font isEqual:compactTitleFont]) _title.font = compactTitleFont;
        if (_artists.font != compactArtistsFont && ![_artists.font isEqual:compactArtistsFont]) _artists.font = compactArtistsFont;
        CGFloat titleHeight = ceil(_title.font.lineHeight), artistsHeight = ceil(_artists.font.lineHeight);
        // Compact mode keeps two lines in the minimized row too.
        BOOL two = _artists.text.length > 0;
        // The lines share 1.5pt of their leading in compact (~14.5pt baseline-to-baseline).
        CGFloat shared = 1.5;
        CGFloat totalH = titleHeight + (two ? artistsHeight - shared : 0);
        CGFloat top = round((size.height - totalH) / 2.0);
        CGRect titleFrame = CGRectMake(0, top, size.width, titleHeight);
        CGRect artistsFrame = CGRectMake(0, top + titleHeight - shared, size.width, artistsHeight);
        BOOL titleMoved = !CGRectEqualToRect(_title.frame, titleFrame);
        BOOL artistsMoved = !CGRectEqualToRect(_artists.frame, artistsFrame);
        if (titleMoved) _title.frame = titleFrame;
        if (artistsMoved) _artists.frame = artistsFrame;
        CGFloat artistsAlpha = two ? 1.0 : 0.0;
        if (_artists.alpha != artistsAlpha) _artists.alpha = artistsAlpha;
        if (titleMoved) [_title layoutIfNeeded];
        if (artistsMoved) [_artists layoutIfNeeded];
    }];
}
@end

static NSString *marqueeText(UIView *marquee) {
    for (UIView *sub in marquee.subviews) if ([sub isKindOfClass:UILabel.class]) return ((UILabel *)sub).text;
    return nil;
}

// Not hidden or faded by Spotify between the view and the unit; the unit's own children are faded by this file.
static BOOL inSight(UIView *view, UIView *unit) {
    for (UIView *v = view; v && v != unit; v = v.superview) {
        if (v.hidden || (v.alpha < 0.01 && v.superview != unit)) return NO;
    }
    return YES;
}

static BOOL sg_placingText;

// The pages' texts, one of them in the middle of the bar at rest.
static NSHashTable<SGRBarText *> *sg_texts;

static void barTextsFollowPlayer(void) {
    for (SGRBarText *text in sg_texts) [text followPlayer];
}

static void barTextsScrollAgain(void) {
    for (SGRBarText *text in sg_texts) [text scrollAgain];
}

// The glass is dimmed for what is behind the lines in sight: as high as they are, and as wide as the pages' window, so a
// swipe to the next page changes nothing. The list keeps other pages beside that window, or hidden in it.
static void measureText(void) {
    UIView *glass = sg_cardGlass;
    if (!glass.window || !SGRBarTint()) return;
    CGRect part = CGRectNull;
    for (SGRBarText *text in sg_texts) {
        if (text.window != glass.window) continue;
        UIView *pages = text;
        while (pages && !pages.hidden && ![pages isKindOfClass:UIScrollView.class]) pages = pages.superview;
        if (!pages || pages.hidden) continue;
        BOOL two = text.artists.text.length && text.artists.alpha > 0;
        CGRect lines = [glass convertRect:two ? CGRectUnion(text.title.frame, text.artists.frame) : text.title.frame fromView:text];
        CGRect window = [glass convertRect:pages.bounds fromView:pages];
        if (CGRectGetMidX(lines) < CGRectGetMinX(window) || CGRectGetMidX(lines) > CGRectGetMaxX(window)) continue;
        part = CGRectUnion(part, CGRectMake(window.origin.x, lines.origin.y, window.size.width, lines.size.height));
    }
    part = CGRectIntersection(part, glass.bounds);
    if (!CGRectIsEmpty(part)) SGRMeasureBehind(glass, part);
}

static void placeText(UIView *page) {
    if (!page || sg_placingText) return;
    sg_placingText = YES;
    BOOL compact = SGRIsEffectiveCompact();
    // The cell lays itself out before its content view places Spotify's text, so the text is placed first.
    if (compact && !sg_barMoves) {
        [UIView performWithoutAnimation:^{
            [page layoutIfNeeded];
            for (UIView *sub in page.subviews) [sub layoutIfNeeded];
        }];
    } else {
        [page layoutIfNeeded];
    }
    UIView *unit = SGFirstView(page, ^BOOL(UIView *v) {
        return [v.accessibilityIdentifier isEqualToString:kUnitId];
    });
    if (compact && unit && !sg_barMoves) {
        [UIView performWithoutAnimation:^{
            [unit.superview layoutIfNeeded];
            [unit layoutIfNeeded];
        }];
    }
    // Spotify lays a page out two ways. With a device line under it, the unit's first marquee is "title • artists"
    // and a later one, hidden, holds the artists alone. Without one, the first is the title and the next one in
    // sight is the artists. A promotional line, held at no alpha, is never the artists.
    __block NSString *line = nil, *artists = nil, *shown = nil;
    if (unit) SGForEachView(unit, ^(UIView *v) {
        if (![v.accessibilityIdentifier isEqualToString:@"Encore.MarqueeLabel"]) return;
        NSString *text = marqueeText(v);
        if (!line) {
            line = text;
            return;
        }
        if (!text.length) return;
        if (!artists && [line hasSuffix:[kBullet stringByAppendingString:text]]) artists = text;
        if (!shown && inSight(v, unit)) shown = text;
    });
    if (!line.length || !unit) {
        sg_placingText = NO;
        return;
    }
    NSString *title = line;
    if (artists) {
        title = [line substringToIndex:line.length - artists.length - kBullet.length];
    } else if (shown) {
        artists = shown;   // the second way: a bullet in the first line is the title's own
    } else {
        NSRange bullet = [line rangeOfString:kBullet];
        if (bullet.location != NSNotFound) {
            title = [line substringToIndex:bullet.location];
            artists = [line substringFromIndex:NSMaxRange(bullet)];
        }
    }

    SGRBarText *text = objc_getAssociatedObject(page, &kTextKey);
    BOOL made = !text;
    if (made) {
        text = [SGRBarText new];
        objc_setAssociatedObject(page, &kTextKey, text, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sg_texts) sg_texts = [NSHashTable weakObjectsHashTable];
        [sg_texts addObject:text];
    }
    // Inside Spotify's unit, so the text moves and fades with it as Spotify slides a page's in and out: the page's
    // height, which the card shows whole, and a line of text wide.
    CGFloat width = compact && unit.bounds.size.width <= 8.0 ? page.bounds.size.width : unit.bounds.size.width;
    CGFloat height = compact && page.bounds.size.height <= 8.0 ? 48.0 : page.bounds.size.height;
    CGRect frame = CGRectMake(0, -SGFrameIn(unit, page).origin.y, width, height);
    BOOL inRow = sg_inline != nil;
    void (^place)(void) = ^{
        if (text.superview != unit) [unit addSubview:text];
        else if (unit.subviews.lastObject != text) [unit bringSubviewToFront:text];
        if (!CGRectEqualToRect(text.frame, frame)) text.frame = frame;
        text.title.text = title;
        text.artists.text = artists ?: @"";
        // Every pass: the artists can come in after the title.
        text.inRow = inRow;
        [text setNeedsLayout];
        [text layoutIfNeeded];
    };
    // A new page's text is placed where it belongs, never grown from nothing inside the bar's animation.
    // In compact mode always avoid animating UILabel bounds/position so kCAGravityCenter never shifts mid-spring.
    if (made || compact) [UIView performWithoutAnimation:place];
    else place();
    for (UIView *sub in unit.subviews) if (sub != text && sub.alpha > 0) sub.alpha = 0;
    sg_placingText = NO;
    if (!sg_stylingBar) measureText();
}

static void placeTexts(UIView *bar) {
    BOOL compact = SGRIsEffectiveCompact();
    // The Compact cover leaves some of an iPad's 60 pt, and the text moves up to it.
    CGFloat width = sg_cardArtwork.bounds.size.width;
    // Spotify's text starts at a video episode's picture's edge and not 8 pt past it as a cover's, and ends up 2 pt past it.
    CGFloat left = !compact ? 0 : isWidePicture(sg_cardArtwork)
        ? width - kCompactArtLeading - width * kCompactArtSize / sg_cardArtwork.bounds.size.height - 2 : MAX(0, width - 40);
    CGAffineTransform move = CGAffineTransformMakeTranslation(SGRIsRTL(bar) ? left : -left, 0);
    SGForEachView(bar, ^(UIView *v) {
        if (SGClassNamed(v.class, @"InformationContainer") && !CGAffineTransformEqualToTransform(v.transform, move)) v.transform = move;
        if (compact && SGClassNamed(v.class, @"InformationContainer")) {
            v.clipsToBounds = YES;
            if (v.hidden) v.hidden = NO;
            if (v.alpha < 1.0) v.alpha = 1.0;
        }
        NSString *name = v.accessibilityIdentifier;
        if ([name isEqualToString:kPageId]) placeText(v);
        else if ([name isEqualToString:kDeviceLineId] && v.alpha > 0) v.alpha = 0;
    });
}

// In the minimized tab bar's row (TabBar.x): the bar narrowed to the slot by its edges, so Spotify's content
// lays itself out to the width, and moved down by a transform on the container's view, which Spotify's
// layout leaves alone. The slot is the track card's height and the card is centred in it; in a Jam the strip,
// on the bar above the card, rides above the row. A bar taller than its card for any other reason (a hat this
// file does not know) stays above the tab bar.
static const CGFloat kHatMin = 20;

// The Jam strip the bar was last styled with, shown or not: the tab bar's move lays the bar out again without
// styling it, and a second walk of the bar on each pass for it was a cost of its own.
static __weak UIView *sg_strip;

// Class names and frames only: a hat's labels can hold the track and the names of the people in a Jam.
static void appendShape(UIView *view, NSUInteger depth, NSMutableString *out) {
    [out appendFormat:@"%*s%@ %@\n", (int)depth * 2, "", NSStringFromClass(view.class), NSStringFromCGRect(view.frame)];
    if (depth < 8) for (UIView *sub in view.subviews) appendShape(sub, depth + 1, out);
}

// The bar's edges set to `r`'s sides, `r` in the slot's coordinates and the view standing at `origin` in them.
static BOOL edgesTo(UIView *bar, CGRect r, CGPoint origin) {
    return !CGRectIsNull(r) && setEdges(bar, CGRectGetMinX(r) - origin.x, CGRectGetMaxX(r) - origin.x);
}

// Centers the 48 pt compact pill vertically inside Spotify's taller track when not docked inline
// (plus any bottom-search row clearance), and applies pre-minimize downward scroll squish when
// SGRKeyNavbarScrollSquish is enabled.
static CGAffineTransform uninlineTransform(UIView *bar) {
    BOOL compact = SGRIsEffectiveCompact();
    CGFloat trackH = bar ? MAX(0, bar.bounds.size.height - SGRNowPlayingStripHeight()) : 0;
    CGFloat compactDy = (compact && trackH > 48.0 && trackH <= 80.0) ? round((trackH - 48.0) / 2.0) : 0;
    CGFloat dy = compactDy + sg_searchShiftY;
    UIView *view = bar.superview;
    CGRect tabs = SGRTabBarGlassBeside(view.superview);
    CGRect place = SGRUIKitTabBarOn() && !SGRUIKitTabBarMinimized() ? SGRUIKitAccessoryFrame(view.superview) : CGRectNull;
    if (!CGRectIsNull(place)) {
        CGRect track = CGRectIsNull(sg_trackFrame) ? bar.frame : sg_trackFrame;
        dy = CGRectGetMidY(place) - (view.center.y - view.bounds.size.height / 2 + CGRectGetMidY(track));
    } else if (!CGRectIsNull(tabs)) {
        // Beside the tab bar the card is level with it. A larger way is a card above the bar, or one of them on its way.
        CGRect track = CGRectIsNull(sg_trackFrame) ? bar.frame : sg_trackFrame;
        CGFloat level = CGRectGetMidY(tabs) - (view.center.y - view.bounds.size.height / 2 + CGRectGetMidY(track));
        if (fabs(level) < 20) dy = round(level);
    }
    BOOL squishActive = !sg_inline && !SGRLegacyTabBarOn() && SGHidden(SGRKeyNavbarScrollSquish) && !SGRReduceMotion() && sg_scrollSquish > 0;
    return SGRTabBarSquishTransform(squishActive ? sg_scrollSquish : 0, dy);
}

void SGRNowPlayingBarSetScrollSquish(CGFloat progress) {
    if (SGRLegacyTabBarOn()) return;
    if (!SGHidden(SGRKeyNavbarScrollSquish) || SGRReduceMotion()) progress = 0;
    progress = MIN(1.0, MAX(0.0, progress));
    if (fabs(progress - sg_scrollSquish) < 0.001) return;
    sg_scrollSquish = progress;
    UIViewController *container = sg_container;
    if (!container.isViewLoaded || sg_inline) return;
    UIView *bar = container.childViewControllers.firstObject.viewIfLoaded;
    CGAffineTransform rest = uninlineTransform(bar);
    if (!CGAffineTransformEqualToTransform(container.view.transform, rest)) container.view.transform = rest;
}

// The card in a wide window, in the slot's coordinates: on an iPad grown to the tab bar beside it, its outer edge where
// Spotify has it. An open iPhone Duo on its side has its tabs at the side and the card alone in the middle, where it
// grows both ways, and stands a little to the end so that no button is on the fold.
static CGRect wideCard(UIView *bar, UIView *view, CGPoint origin) {
    CGSize window = view.window.bounds.size;
    if (bar.superview != view || MIN(window.width, window.height) < kWideSide) return CGRectNull;
    CGRect tabs = SGRTabBarGlassBeside(view.superview);
    if (CGRectIsNull(tabs)) {
        if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return CGRectNull;
        UIEdgeInsets safe = view.window.safeAreaInsets;
        // From the middle of Spotify's own card: half open, that is the middle of the half away from the hinge, with no
        // room for a wide one beside the side tabs' last button.
        CGFloat middle = [view.superview convertPoint:CGPointMake(origin.x + view.bounds.size.width / 2, 0) toView:nil].x;
        CGFloat side = MAX(safe.left, safe.right), room = 2 * (MIN(middle, window.width - middle) - side);
        CGFloat width = SGRWideCardWidth(view.bounds.size.width, room, window.width, window.height);
        return width > 0 ? CGRectMake(origin.x + (view.bounds.size.width - width) / 2 + (SGRIsRTL(view) ? -24 : 24), 0, width, 1) : CGRectNull;
    }
    BOOL rtl = SGRIsRTL(view);
    CGFloat all = view.bounds.size.width;
    CGFloat margin = rtl ? CGRectGetMinX(bar.frame) : all - CGRectGetMaxX(bar.frame);
    CGFloat edge = origin.x + (rtl ? margin : all - margin);
    CGFloat room = (rtl ? CGRectGetMinX(tabs) - edge : edge - CGRectGetMaxX(tabs)) - 2 * SGRGrid;
    CGFloat width = SGRWideCardWidth(all - 2 * margin, room, window.width, window.height);
    return width > 0 ? CGRectMake(rtl ? edge : edge - width, 0, width, 1) : CGRectNull;
}

static void placeInline(UIViewController *container) {
    UIView *view = container.view;
    UIView *bar = container.childViewControllers.firstObject.viewIfLoaded;
    CGRect track = CGRectIsNull(sg_trackFrame) ? bar.frame : sg_trackFrame;
    // A hat is a row of its own (the Jam's is 44pt); a few points between card and bar are not one.
    BOOL hat = bar && bar.bounds.size.height - track.size.height >= kHatMin;
    UIView *strip = hat && [sg_strip isDescendantOfView:bar] ? sg_strip : nil;
    BOOL known = !hat || strip;
    if (!known) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            NSMutableString *shape = [NSMutableString string];
            appendShape(bar, 0, shape);
            SGLogLong(@"now playing bar", [NSString stringWithFormat:@"a hat on the bar that is not the Jam's keeps the card out of the "
                                          @"tab bar's row: card %@, bar %@\n%@", NSStringFromCGRect(track), NSStringFromCGRect(bar.frame), shape]);
        });
    }
    CGRect slot = !bar || bar.superview != view || !known ? CGRectNull : SGRTabBarInlineSlot(view.superview, track.size.height);
    // Where the view stands untransformed, in the slot's coordinates.
    CGPoint origin = CGPointMake(view.center.x - view.bounds.size.width / 2, view.center.y - view.bounds.size.height / 2);
    if (!edgesTo(bar, slot, origin)) {
        BOOL wasInline = sg_inline != nil;
        sg_inline = nil;
        if (wasInline) tuckExtras(bar, NO);
        CGRect row = bar && bar.superview == view ? SGRTabBarGlassRow(view.superview) : CGRectNull;
        BOOL search = SGRTabBarSearchMode() && !CGRectIsNull(row) && !CGRectIsNull(track);
        // Only the lower search row is compact. Keep the player at its
        // regular height and width above it, including its 8pt clearance.
        sg_searchShiftY = search ? SGRTabSearchPlayerShift(CGRectGetMinY(row), SGRLegacySearchGap, track.size.height, origin.y, CGRectGetMidY(track)) : 0;
        CGAffineTransform move = uninlineTransform(bar);
        if (!CGAffineTransformEqualToTransform(view.transform, move)) view.transform = move;
        sg_searchShift = search ? view : nil;
        CGRect playerRow = search && SGRLegacyTabBarOn() ? SGRLegacyTabBarExpandedGlassRow(view.superview) : row;
        CGRect wide = search ? CGRectNull : wideCard(bar, view, origin);
        sg_wide = !CGRectIsNull(wide);
        if (!edgesTo(bar, sg_wide ? wide : playerRow, origin)) {
            restoreEdges(bar);
            sg_wide = NO;
        }
        if (bar) {
            if (!wasInline && (showsNext() || SGRIsEffectiveCompact() || sg_barNextButton || sg_barPlayGlyph)) {
                syncExpandedNextButton(bar);
            }
            placeTexts(bar);
        }
        return;
    }
    CGAffineTransform move = CGAffineTransformMakeTranslation(0, CGRectGetMidY(slot) - origin.y - CGRectGetMidY(track));
    if (!CGAffineTransformEqualToTransform(view.transform, move)) view.transform = move;
    sg_inline = view;
    sg_wide = NO;
    sg_scrollSquish = 0;
    tuckExtras(bar, YES);
    sg_searchShift = nil;
    sg_searchShiftY = 0;
    placeTexts(bar);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableString *clips = [NSMutableString string];
        for (UIView *v = view.superview; v; v = v.superview) if (v.clipsToBounds) [clips appendFormat:@" %@", v.class];
        SGLog(@"now playing bar in the tab bar's row at %@, clipped by:%@", NSStringFromCGRect(slot), clips.length ? clips : @" nothing");
    });
    // Whether the strip followed the bar's narrowed edges, which no recorded tree shows.
    static dispatch_once_t jamOnce;
    if (strip) dispatch_once(&jamOnce, ^{
        SGLog(@"now playing bar in the tab bar's row in a Jam: strip %@, bar %@, card %@ (in the container's view)",
              NSStringFromCGRect(SGFrameIn(strip, view)), NSStringFromCGRect(bar.frame), NSStringFromCGRect(track));
    });
}

static void styleNowPlayingBar(UIViewController *container);

void SGRNowPlayingBarFollowTabBar(void) {
    SGRBarMotionBarStyled();
    UIViewController *container = sg_container;
    if (!container.isViewLoaded) return;
    if (SGRIsEffectiveCompact()) {
        resetArtworkTransform(sg_card);
        styleNowPlayingBar(container);
    } else {
        placeInline(container);
        [container.view setNeedsLayout];
    }
    [container.view layoutIfNeeded];
    SGRSnackbarFollowNowPlayingBar();
    SGRTooltipFollowNowPlayingBar();
    SGRChatComposerFollowTabBar();
    SGPlayerBarMoved();
}

void SGRRefreshNowPlayingBar(void) {
    UIViewController *container = sg_container;
    if (!container.isViewLoaded) return;
    // The bar's own pass first: BarConnect.x hides or shows the device button in it, and the minimized row then tucks
    // away one it showed.
    UIView *bar = container.childViewControllers.firstObject.viewIfLoaded;
    [bar setNeedsLayout];
    [bar layoutIfNeeded];
    resetArtworkTransform(sg_card);
    styleNowPlayingBar(container);
    [container.view layoutIfNeeded];
    SGRSnackbarFollowNowPlayingBar();
    SGRTooltipFollowNowPlayingBar();
    SGRChatComposerFollowTabBar();
    SGPlayerBarMoved();
}

CGFloat SGRNowPlayingBarInlineShift(void) {
    UIView *view = sg_inline ?: sg_searchShift;
    return view ? view.transform.ty : 0;
}

CGFloat SGRNowPlayingBarShiftOver(CGRect frame, UIWindow *window) {
    CGFloat shift = SGRNowPlayingBarInlineShift();
    if (shift == 0 || !window) return 0;
    CGRect bar = SGRNowPlayingCardFrameIn(window, NULL);
    if (CGRectIsNull(bar)) return shift;
    return CGRectGetMaxY(frame) <= CGRectGetMinY(bar) - shift + 24 ? shift : 0;
}

CGRect SGRNowPlayingStripFrameIn(UIView *host) {
    UIView *strip = sg_strip;
    if (SGRNowPlayingStripHeight() <= 0 || !host || ![strip isDescendantOfView:host]) return CGRectNull;
    return [host convertRect:strip.bounds fromView:strip];
}

static void relayoutBar(UIView *host, BOOL taller) {
    if (sg_barMoves > 0) {
        sg_owedLayout = YES;
        sg_owedRefresh |= taller;
        return;
    }
    [host setNeedsLayout];
    if (taller) SGRRefreshTabBar();
}

void SGRNowPlayingBarMoving(BOOL moving) {
    UIView *strip = sg_strip;
    if (moving) {
        // Spotify's own strip-in animation would race the tab bar's spring: the strip goes to where it is set.
        if (sg_barMoves++ == 0 && SGRNowPlayingStripHeight() > 0 && strip.window && strip.layer.animationKeys.count) [strip.layer removeAllAnimations];
        return;
    }
    if (sg_barMoves == 0 || --sg_barMoves > 0) return;
    UIView *host = sg_container.viewIfLoaded;
    if (sg_owedLayout && host) relayoutBar(host, sg_owedRefresh);
    sg_owedLayout = sg_owedRefresh = NO;
    static dispatch_once_t once;
    if (host && SGRNowPlayingStripHeight() > 0 && [strip isDescendantOfView:host]) dispatch_once(&once, ^{
        SGLog(@"now playing bar: tab bar move ended in a Jam, strip %@, card glass %@ (in the container's view)",
              NSStringFromCGRect(SGFrameIn(strip, host)), NSStringFromCGRect(SGFrameIn(sg_cardGlass, host)));
    });
}

// The same bar class also stands at the top of Spotify's sheets (the DJ request one: Up next, device, play).
// It is not the tab bar's card there: the sheet has its own blue ground and corners, and a dark 24pt pane of
// the bar's full width on it reads as a frame round the track. It is left as Spotify draws it, and it must not
// become the bar this file tracks (sg_container, sg_cardGlass, sgr_nowPlayingRoot): the player takes its card
// frame from those.
static BOOL inSheet(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:@"sheet-view"] || SGClassNamed(v.class, @"SheetImpl")) return YES;
    }
    return NO;
}

// Whether the controller stands in something presented over the app (a sheet), by its controllers rather than its views:
// the DJ request sheet's bar lays out again as the sheet comes back, before its view is in the sheet, and taken then for
// the tab bar's own it became the bar the tab bar's minimizing and the player's transitions follow, which broke both
// until Spotify restarted.
static BOOL inPresented(UIViewController *controller) {
    UIViewController *root = controller;
    while (root.parentViewController) root = root.parentViewController;
    return root.presentingViewController != nil;
}

// The card's glass frame in `host`: the card, else the box round the track's content, with the strip cut
// out from its side, all of it when the card is a view around both, else as much as overlaps. CGRectNull
// when there is no card to speak of.
static CGRect trackFrame(UIView *bar, UIView *card, UIView *strip, CGRect stripFrame, UIView *host, BOOL *stripAbove) {
    CGRect frame = card ? SGFrameIn(card, host) : contentBounds(bar, host);
    if (CGRectIsNull(frame)) return frame;
    *stripAbove = NO;
    if (strip) {
        *stripAbove = CGRectGetMidY(stripFrame) < CGRectGetMidY(frame);
        CGFloat cut = card && [strip isDescendantOfView:card] ? strip.bounds.size.height : CGRectIntersection(frame, stripFrame).size.height;
        frame.size.height -= cut;
        if (*stripAbove) frame.origin.y += cut;
    }
    frame.size.height = MIN(frame.size.height, 80);
    return frame.size.height < 30 || frame.size.width < 100 ? CGRectNull : frame;
}

static void styleNowPlayingBar(UIViewController *container) {
    if (!container || sg_stylingBar) return;
    if (inPresented(container) || (container.isViewLoaded && inSheet(container.view))) {
        UIVisualEffectView *pane = objc_getAssociatedObject(container.view, &kGlassKey);
        if (pane) SGRStopBehind(pane);
        [pane removeFromSuperview];
        return;
    }
    sg_stylingBar = YES;
    UIViewController *barVC = container.childViewControllers.firstObject;
    UIView *bar = barVC.viewIfLoaded ?: container.view;
    sg_container = container;
    if (!sgr_nowPlayingPainted) sgr_nowPlayingPainted = [NSHashTable weakObjectsHashTable];
    sgr_nowPlayingRoot = bar;

    BOOL compact = SGRIsEffectiveCompact();
    if (compact) {
        // Reset artwork transform before any layout pass so Auto Layout never measures a scaled frame.
        resetArtworkTransform(sg_card);
        if (!sg_barMoves) {
            [UIView performWithoutAnimation:^{
                for (UIView *sub in bar.subviews) [sub layoutIfNeeded];
            }];
        }
    }

    // What is painted now, before it goes clear; SGRRepaint.x adds what Spotify paints later. Its size is
    // judged when the card is chosen: in a Jam the card can still be unsized here (harness/tabbar).
    SGForEachView(bar, ^(UIView *v) {
        if (![v isKindOfClass:UIVisualEffectView.class] && !SGKeepsColor(v) && !SGRIsStripAvatar(v) && SGIsVisibleColor(v.layer.backgroundColor)) [sgr_nowPlayingPainted addObject:v];
    });
    // The card stays while it still holds the track with no strip in it, whatever Spotify paints after.
    UIView *marker = trackMarker(bar);
    UIView *card = sg_card;
    if (!card || !isGoodCard(card, bar, marker) || stripIn(card)) card = sg_card = chooseCard(bar, marker);

    // The strip before the bar's paint goes, so the log says what it was made of.
    UIView *strip = sg_strip = stripIn(bar);
    if (strip && (strip.hidden || strip.alpha < 0.01 || !strip.window)) strip = nil;
    static dispatch_once_t stripOnce;
    if (strip) dispatch_once(&stripOnce, ^{
        NSMutableString *tree = [NSMutableString string];
        SGForEachView(strip, ^(UIView *v) {
            CGColorRef paint = v.layer.backgroundColor;
            [tree appendFormat:@"%@ %@ a=%.2f%@\n", v.class, NSStringFromCGRect(SGFrameIn(v, strip)), v.alpha,
                                paint ? [NSString stringWithFormat:@" paint=%@", [UIColor colorWithCGColor:paint]] : @""];
        });
        SGLogLong(@"now playing bar", [NSString stringWithFormat:@"Jam strip %@, controller %@, in the bar: %@ (Spotify's paint inside the "
                                       @"bar is cleared as it is set, SGRRepaint.x)\n%@", strip.class, strip.nextResponder.class,
                                       [strip isDescendantOfView:bar] ? @"yes" : @"no", tree]);
    });

    container.view.layer.backgroundColor = NULL;
    stripBar(bar);

    // Spotify lays the strip out after the bar and moves it in, so the bar is styled again a moment after
    // the strip has moved, until it stays put. A strip that comes, goes or changes height moves the fade too.
    CGRect stripFrame = strip ? SGFrameIn(strip, container.view) : CGRectZero;
    if (!CGRectEqualToRect(stripFrame, sg_stripFrame)) {
        BOOL taller = stripFrame.size.height != sg_stripFrame.size.height;
        sg_stripFrame = stripFrame;
        UIView *host = container.view;
        // During the tab bar's move it waits for the move's end (SGRNowPlayingBarMoving).
        dispatch_async(dispatch_get_main_queue(), ^{ relayoutBar(host, taller); });
    }
    if (strip.bounds.size.height < 1) strip = nil;
    // The track's frame for the row, then again for the glass: the row narrows the bar, which the card follows.
    BOOL stripAbove = NO;
    // A card's, or in a Jam the box round the track's content; outside a Jam without a card the bar's own
    // frame stands for it, as before, since that box is padded.
    sg_trackFrame = card || strip ? trackFrame(bar, card, strip, stripFrame, container.view, &stripAbove) : CGRectNull;
    placeInline(container);

    if (compact) {
        // Flush any constraint changes from setEdges / tuckExtras so card, artwork, text and buttons have settled frames.
        [container.view layoutIfNeeded];
        [bar layoutIfNeeded];
        if (card) {
            [card layoutIfNeeded];
            for (UIView *sub in card.subviews) [sub layoutIfNeeded];
        }
        placeTexts(bar);
    }
    CGRect frame = trackFrame(bar, card, strip, stripFrame, container.view, &stripAbove);
    if (CGRectIsNull(frame)) {
        sg_stylingBar = NO;
        return;
    }

    BOOL compactGlass = SGRLegacyTabBarOn() && sg_inline != nil;
    // Preserve artwork and glyph size; the visible pane, film and dim use
    // the same height/radius as the two neighboring controls. Apply the 48 pt height once.
    if ((compact || compactGlass) && frame.size.height > 48) {
        CGFloat midY = CGRectGetMidY(frame);
        frame.size.height = 48;
        frame.origin.y = (compactGlass && !compact)
            ? (midY - frame.size.height / 2)
            : round(midY - frame.size.height / 2);
    }
    CGFloat radius = SGRLookNow().square ? 2 : compactGlass ? frame.size.height / 2 : MIN(kCardRadius, frame.size.height / 2);
    UIView *duration = nil;
    if (SGRLegacyTabBarOn()) {
        static char kDurationKey;
        duration = SGFindRemembered(bar, &kDurationKey, ^BOOL(UIView *view) {
            return [view.accessibilityIdentifier isEqualToString:@"now-playing-bar-duration"];
        });
    }
    if (card) {
        roundView(card, radius);
        if (compactGlass) card.layer.cornerCurve = kCACornerCurveCircular;
        UIView *art = sg_cardArtwork;
        if (SGRLegacyTabBarOn()) restyleCardContent(card, duration != nil);
        else restyleSystemCardContent(card, compact ? [card convertRect:frame fromView:container.view] : CGRectNull);
        // The text above stands by the picture the card had: a video episode's and a cover differ in width.
        if (compact && sg_cardArtwork != art) placeTexts(bar);
    }
    if (sg_barPlayView && (compact || showsNext() || sg_barPlayGlyph)) {
        styleBarPlayButton(sg_barPlayView);
    }

    UIView *glass = SGGlassFor(container.view, &kGlassKey);
    // Dark whatever the system is set to: the bar is outside the navigation stacks Spotify makes dark, and
    // took the system's light glass on a phone in light mode (TabBar.x).
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    sg_cardGlass = glass;
    glass.frame = frame;
    measureText();
    SGRTintBarGlass(glass);
    SGShapeGlass(glass, radius, compactGlass);
    if (duration) {
        BOOL showProgress = SGRIsBarProgressEnabled();
        syncProgressVisibility(duration, showProgress);
        if (showProgress) alignDurationProgress(duration, glass);
        else alignDurationProgress(nil, nil);
    }
    if (SGRLegacyTabBarOn()) glass.layer.cornerCurve = compactGlass || SGUseLegacyGlass() ? kCACornerCurveCircular : kCACornerCurveContinuous;
    // Dimmed as the tab bar's glass is, so the card's text and buttons stand out over a bright page (below iOS 26).
    BOOL legacyCapsule = SGRLegacyTabBarOn() && SGUseLegacyGlass();
    // The iOS 18 fallback's mini player and tab platter should read as the
    // same glass family; leave native iOS 26 and plain-blur behavior alone.
    SGRDarkenGlass(glass, &kCardDimKey, radius, legacyCapsule ? 0.63 : SGRBarDim);
    placeStripGlass(container.view, strip, frame, stripAbove);

    UIView *film = SGRGlassFilm(container.view, &kTintKey, glass, radius);
    if (SGRLegacyTabBarOn()) film.layer.cornerCurve = compactGlass ? kCACornerCurveCircular : kCACornerCurveContinuous;
    if (legacyCapsule && film) film.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];

    SGRLookDressCard(glass, bar, radius);

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"now playing card %@ at %@ (bar %@, container %@)", card.class, NSStringFromCGRect(frame),
              NSStringFromCGRect(bar.frame), NSStringFromCGRect(container.view.bounds));
    });
    static dispatch_once_t jamOnce;
    if (strip) dispatch_once(&jamOnce, ^{
        SGLog(@"now playing card in a Jam: %@ at %@, strip %@ at %@ (bar %@)", card.class, NSStringFromCGRect(frame), strip.class,
              NSStringFromCGRect(SGFrameIn(strip, container.view)), NSStringFromCGRect(bar.frame));
    });
    sg_stylingBar = NO;
}

// The interactive opening may hold Spotify's transition snapshot over the
// real inline NPV for several frames. Once the cancel lands, explicitly
// restore the real Legacy Glass pane even if Spotify doesn't schedule another
// layout pass (which otherwise leaves the artwork on an empty background).
void SGRNowPlayingBarRestoreLegacyCard(void) {
    UIViewController *container = sg_container;
    if (!SGUseLegacyGlass() || !container.isViewLoaded || !container.view.window) return;
    [UIView performWithoutAnimation:^{
        styleNowPlayingBar(container);
        UIView *glass = sg_cardGlass;
        if (!glass || glass.superview != container.view) return;
        glass.hidden = NO;
        glass.alpha = 1;
        glass.layer.opacity = 1;
        SGRShowGlass(glass, YES);
    }];
}

%hook _TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    styleNowPlayingBar((UIViewController *)self);
}
%end

// The page the bar stands in passes touches outside the bar through, and the bar in the tab bar's row is
// below the page's bounds: a touch there reaches the bar only through this. Only the narrowed card takes
// one: the container's view keeps the screen's width, and took the touches meant for the tab bar's circles.
// The wide card stands out at the side of the views it is in, which take no touch there.
static UIView *wideHit(UIView *view, CGPoint point, UIEvent *event) {
    UIView *bar = sg_container.childViewControllers.firstObject.viewIfLoaded;
    if (![bar isDescendantOfView:view]) return nil;
    // UIKit does not ask a hidden view, as Spotify's is while Create's menu is up.
    for (UIView *v = bar.superview; v; v = v == view ? nil : v.superview) if (v.hidden || v.alpha < 0.01 || !v.userInteractionEnabled) return nil;
    return [bar hitTest:[view convertPoint:point toView:bar] withEvent:event];
}

// Around the bar's page on an iPhone, and not on an iPad.
%group SGRWideTouch
%hook SGRChromePassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    return !hit && sg_wide ? wideHit((UIView *)self, point, event) : hit;
}
%end
%end

%hook _TtC22NowPlaying_BarPageImplP33_CCC0D2EEA6D4725EECD8965E8C38C86D20TouchPassthroughView
// Spotify hides the bar while Create's menu is up, because the menu covers the bar's place above the tab bar. The
// card in the minimized row is below the menu, so it stays: the minimized bar does not go away with the menu.
- (void)setHidden:(BOOL)hidden {
    if (hidden && SGBelowiOS26() && sg_inline && [sg_inline isDescendantOfView:(UIView *)self] && SGRTabBarMinimized() && SGRCreateMenuUp((UIView *)self)) {
        %orig(NO);
        return;
    }
    %orig;
}

// Only the container's view moves to the row, by a transform; Spotify's layout view above it stays at the
// bar's old place and took every touch there (#70), so a touch on nothing of the moved bar's goes through.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    if (!hit && sg_wide) return wideHit((UIView *)self, point, event);
    UIView *moved = sg_inline ?: sg_searchShift;
    if (![moved isDescendantOfView:(UIView *)self] || (hit && [hit isDescendantOfView:moved])) return hit;
    UIView *inside = [moved hitTest:[(UIView *)self convertPoint:point toView:moved] withEvent:event];
    return inside && inside != moved ? inside : nil;
}
%end

// A page lays out again when Spotify moves its text, which it does after the first pass at launch.
%hook _TtC18NowPlaying_BarImpl17InformationCellV2
- (void)layoutSubviews {
    %orig;
    if (sgr_nowPlayingRoot && [(UIView *)self isDescendantOfView:sgr_nowPlayingRoot]) placeText((UIView *)self);
}
%end

%hook _TtC18NowPlaying_BarImpl15InformationCell
- (void)layoutSubviews {
    %orig;
    if (sgr_nowPlayingRoot && [(UIView *)self isDescendantOfView:sgr_nowPlayingRoot]) placeText((UIView *)self);
}
%end

%group SGRLegacyDuration
%hook _TtC18NowPlaying_BarImpl22DurationViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *duration = ((UIViewController *)self).viewIfLoaded;
    UIView *host = sg_container.viewIfLoaded;
    if (SGRLegacyTabBarOn() && host && [duration isDescendantOfView:host]) {
        BOOL showProgress = SGRIsBarProgressEnabled();
        syncProgressVisibility(duration, showProgress);
        if (showProgress && sg_cardGlass.window) alignDurationProgress(duration, sg_cardGlass);
    }
}
%end
%end

// A page's marquee lays out again when Spotify gives it a new track, which nothing else of the bar's does.
%hook _TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel
- (void)layoutSubviews {
    %orig;
    UIView *root = sgr_nowPlayingRoot;
    if (!root || ![(UIView *)self isDescendantOfView:root]) return;
    for (UIView *v = (UIView *)self; v && v != root; v = v.superview) {
        if ([v.accessibilityIdentifier isEqualToString:kPageId]) {
            placeText(v);
            return;
        }
    }
}
%end

%hook _TtC18NowPlaying_BarImpl27NowPlayingBarViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *parent = ((UIViewController *)self).parentViewController;
    if (SGClassNamed(parent.class, @"NowPlayingBarContainer")) styleNowPlayingBar(parent);
}
%end

// The bar is Spotify's to hide and show while the player opens and closes, and Spotify paints it again then (its
// album colour, its gradient) with no layout of the container to bring the glass card back: after a close the bar
// now and then stood in Spotify's own colour above the tab bar until something laid it out. So it is styled again
// once the player has settled, and a little after, as Spotify finishes.
static void restyleAfterPlayer(void) {
    UIViewController *container = sg_container;
    if (!container.isViewLoaded) return;
    styleNowPlayingBar(container);
    SGRRepeatPass(container, SGRSettleDelays, ^(UIViewController *c) { if (c.viewIfLoaded.window) styleNowPlayingBar(c); });
}

// Spotify moves the bar from the middle of an open iPhone Duo to one half as the phone is half closed, and back, at the same
// size, so nothing of the bar's own is laid out. The controller around it is.
static void chromeLaidOut(void) {
    UIView *view = sg_container.viewIfLoaded;
    if (sg_stylingBar || !view.window || !SGRWideBothWays(view.window.bounds.size)) return;
    static CGFloat last;
    CGFloat middle = [view.superview convertPoint:view.center toView:nil].x;
    if (fabs(middle - last) < 1) return;
    last = middle;
    styleNowPlayingBar(sg_container);
}

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    Class chrome = NSClassFromString(@"_TtC31ClientChrome_ChromeContainerKitP33_BB570FA113CAEAA6C85B3EBF0D5834A715PassthroughView");
    if (chrome) %init(SGRWideTouch, SGRChromePassthroughView = chrome);
    // Only in the versions of Spotify that know the iPhone Duo (9.2.10, not 9.1.90).
    SGRPassController(SGRSwiftClass(@"ClientChrome_ChromeContainerKit", @"DuoClientChromeViewController"), ^(UIViewController *c) { chromeLaidOut(); });
    SGPlayerBarDrop = ^CGFloat { return SGRNowPlayingBarInlineShift(); };
    sg_barPlayWatcher = [SGRBarPlayWatcher new];
    SGAddPlayerStateObserver(sg_barPlayWatcher);
    SGRObservePlayerTransition(sg_barPlayWatcher, nil, ^(id watcher) { barTextsFollowPlayer(); });
    SGRBarMotionStart();
    // Below iOS 26 only: the redesign's iOS 26 bar stays as it is on main.
    if (SGBelowiOS26()) {
        Class duration = NSClassFromString(@"NowPlaying_BarImpl.DurationViewController");
        if (duration) %init(SGRLegacyDuration, _TtC18NowPlaying_BarImpl22DurationViewController = duration);
        [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTransitionEndedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if (NSThread.isMainThread) restyleAfterPlayer();
            else dispatch_async(dispatch_get_main_queue(), ^{ restyleAfterPlayer(); });
        }];
    }
    SGRequireClasses(@[
        @"_TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController",
        @"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController",
        @"_TtC22NowPlaying_BarPageImplP33_CCC0D2EEA6D4725EECD8965E8C38C86D20TouchPassthroughView",
        @"_TtCE14Encore_TextKitO16EncoreFoundation6Encore12MarqueeLabel",
        @"_TtC18NowPlaying_BarImpl17InformationCellV2",
    ]);
}
