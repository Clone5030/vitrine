// What the harness does not compile: Mod Settings' opener, which SGPage.h declares, and for the Tab bar page
// the glass bar's refresh, the Kit's accent, the titles' shrink as TabBar.x has it, and the glyphs TabBar.x
// reads off Spotify's bar, which are drawn here the way the stand-in Encore views draw them (main.m).
#import <UIKit/UIKit.h>
#import "Redesigned/Navbar/Navbar.h"
#import "Shared/Gestures/TapActions.h"
#import "Shared/Navigation/TabIcons.h"
#import "Shared/VitrineDJ/VitrineDJ.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"

void SGOpenModSettings(UIView *source) {}
BOOL SGRSystemTabBarOn(void) { return NO; }   // only an iPhone Duo has that bar
// TabBarUIKit.x, Apple's tab bar as an option: off here.
BOOL SGRSystemTabBarAvailable(void) { return NO; }
void SGRUIKitTabBarMinimizeChanged(void) {}
BOOL SGRUIKitTabBarOn(void) { return NO; }
void SGRRefreshTabBar(void) {}
void SGRShrinkTabTitles(UIView *bar) {
    for (UIView *sub in bar.subviews) {
        SGRShrinkTabTitles(sub);
        if (![sub isKindOfClass:UILabel.class]) continue;
        ((UILabel *)sub).adjustsFontSizeToFitWidth = YES;
        ((UILabel *)sub).minimumScaleFactor = 0.8;
    }
}
UIColor *SGRAccent(void) { return [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1]; }

// Spotify's own tabs by the English label under them; a tab of the mod's own by its icon, as on the bar.
UIImage *SGRNavbarGlyph(NSDictionary *entry, BOOL active) {
    if (!entry[SGRNavbarURI]) {
        NSDictionary *stock = @{@"Home": @"house", @"Search": @"magnifyingglass", @"Your Library": @"books.vertical", @"Create": @"plus"};
        NSString *name = stock[entry[SGRNavbarID]];
        if (!name) return nil;
        return [UIImage systemImageNamed:active && ![name isEqualToString:@"plus"] ? [name stringByAppendingString:@".fill"] : name];
    }
    UIView *icon = SGTabIconView(entry[SGRNavbarIcon], [entry[SGRNavbarIconSet] isEqual:SGTabIconSetSymbols], UIColor.whiteColor);
    return [icon isKindOfClass:UIImageView.class] ? ((UIImageView *)icon).image : nil;
}

// The editor's preview and its relayout: no motion, no dim (the Kit's on iOS 26 too), no now playing bar here.
void SGRAnimate(SGRMotion motion, void (^animations)(void), void (^completion)(BOOL finished)) {
    if (animations) animations();
    if (completion) completion(YES);
}
UIView *SGRDarkenGlass(UIView *pane, const void *key, CGFloat radius, CGFloat alpha) { return nil; }
BOOL SGRLegacyGroupsShortTabs(NSUInteger count) { return NO; }
void SGRNowPlayingBarFollowTabBar(void) {}

// TabBarLegacy.x, the bar below iOS 26 with Legacy Liquid Glass: the editor the harness shows is the one main has.
BOOL SGRLegacyTabBarOn(void) { return NO; }

#pragma mark - what the Double tap and hold page asks of the tweak

BOOL SGVitrineDJOn(void) { return YES; }
void SGTapActionsChanged(void) {}
void SGTapPerform(NSString *place, SGTapKind kind) {}

// The glass color row (Kit/SGRAccentSwatches.m, Navbar/TabBarColor.m): the accent's value, and the Standard app look.
NSInteger SGRAccentRGB(void) { return 0x1ED760; }
const CGFloat SGRBarDim = 0.45;   // Kit/SGRGlass.m
@class SGRLook;
SGRLook *SGRLookNow(void) { return nil; }

// NowPlayingBar.x and TabBarMinimize.x: what the mini player's rows say until they are set, as on an iPhone.
BOOL SGRBarSlim(UIWindow *window) { return YES; }
BOOL SGRBarCompactByDefault(UIWindow *window) { return YES; }
void SGRRefreshNowPlayingBar(void) {}
void SGRSetTabBarMinimized(BOOL minimized, BOOL animated) {}
void SGRSetTabBarScrollSquish(CGFloat progress, BOOL animated) {}
