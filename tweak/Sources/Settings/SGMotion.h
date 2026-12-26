// The switches that bring back motion a speed change took away (Motion on Appearance, App/Pages.m). All are off by
// default, and each is read live. Reduce Motion stops what they bring back like the rest.
//
// Threading: main thread only.
#import <UIKit/UIKit.h>
#import "Core/SGPrefs.h"

// Long titles go round without end, also while the song is paused (SGMarquee.m).
#define SGKeyMotionTitles @"spotifyglass.motion.titles"
// The rainbow of Redesigned UI's switch turns without end (SGGlowSwitch.m).
#define SGKeyMotionRainbow @"spotifyglass.motion.rainbow"
// Long titles, the rainbow and a waiting download's ring move in Low Power Mode as they do without it.
#define SGKeyMotionLowPower @"spotifyglass.motion.lowPower"

// Posted on main when one of these switches, or one of the redesign's own of this kind, was flipped (SGMotionRow, SGModPage.h).
#define SGMotionChangedNotification @"SGMotionChangedNotification"

// Whether Low Power Mode stops what SGKeyMotionLowPower is about. Under Reduce Motion the switch brings nothing back.
static inline BOOL SGLowPowerStills(void) {
    return NSProcessInfo.processInfo.lowPowerModeEnabled && (UIAccessibilityIsReduceMotionEnabled() || !SGFlag(SGKeyMotionLowPower, NO));
}
