// What PlayerMorph.x reads beyond main.m's own stand-ins: the harness is the iOS 26 path with "Stay minimized
// in player" and "Keep lyrics on minimize" off, no legacy tab bar, no Jam strip and no lyrics open, so the
// mini glass and everything behind those settings is never reached.
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Core/SGLegacyGlass.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Redesigned/Player/Player.h"

const CGFloat SGRRadiusCover = 8;
BOOL SGHidden(NSString *key) { return NO; }
BOOL SGUseLegacyGlass(void) { return NO; }
UIView *SGGlassFor(UIView *host, const void *key) { return nil; }
void SGShapeGlass(UIView *glass, CGFloat radius, BOOL capsule) {}
UIView *SGRDarkenGlass(UIView *pane, const void *key, CGFloat radius, CGFloat alpha) { return nil; }
@implementation SGLegacyGlassView
@end

BOOL SGRLegacyTabBarOn(void) { return NO; }
BOOL SGRLegacyTabBarMinimized(void) { return NO; }
BOOL SGRTabBarMinimized(void) { return NO; }
void SGRSetPlayerMorphActive(BOOL active) {}

UIView *SGRNowPlayingBarGlassPane(void) { return nil; }
void SGRTintBarGlass(UIView *pane) {}
BOOL SGRPlayerMeetsMinimizedBar(void) { return NO; }
CGFloat SGRNowPlayingArtworkCornerRadius(CGFloat width) { return width / 2; }
CGFloat SGRNowPlayingBarInlineShift(void) { return 0; }
void SGRNowPlayingBarRestoreLegacyCard(void) {}
CGRect SGRNowPlayingStripFrameIn(UIView *host) { return CGRectNull; }
CGFloat SGRNowPlayingStripHeight(void) { return 0; }
void SGRTabBarStandInDropped(UIView *standIn) {}

BOOL SGRPlayerLyricsOpen(void) { return NO; }
CGRect SGRPlayerLyricsThumbFrameIn(UIView *host) { return CGRectNull; }
BOOL SGRPlayerLyricsThumbShown(void) { return NO; }
void SGRPlayerSetLyricsThumbHidden(BOOL hidden) {}

// Theme/PlayerSkin.x: the Standard player style.
BOOL SGRPlayerSkinShowing(void) { return NO; }
// Player/PlayerLyricLine.x: no line.
void SGRPlayerLyricLineUpdate(void) {}
