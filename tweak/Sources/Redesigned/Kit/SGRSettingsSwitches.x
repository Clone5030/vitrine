// The redesign draws Spotify's settings switches as the mod's own pages draw theirs, below iOS 26 with the legacy glass
// (Settings/SGGlassSwitch.x): a row's (id=PreferenceRowSwitch.Switch, in Settings_PlatformImpl's StandardSwitchElement,
// trees/continuous/5.txt) and the Equalizer's (in SPTEqualizerSwitchTableViewCell, 4.txt).
//
// Spotify makes a row's switch with userInteractionEnabled off: the row around it (ListRowInteractionListenerView, a
// UIControl) takes the tap and sets the switch, which so never sees a finger, and its thumb never lifts into glass. Here
// the switch takes its own touches, and as it turns the row's action runs, the one a tap on the row sends. That action
// turns Spotify's setting over, but it flips the switch as well (setOn:!isOn), here back to the old value, and Spotify's
// next render sets the new one with no animation: the thumb jumped across in one frame and was gone for 0.3 s. So the
// flip is dropped while the action runs, and so is every set to the value the switch already shows.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Settings/SGGlassSwitch.h"

static Class sg_equalizerCell;

static BOOL takesSpotify(UISwitch *toggle) {
    if ([toggle.accessibilityIdentifier isEqualToString:@"PreferenceRowSwitch.Switch"]) return YES;
    for (UIView *view = toggle.superview; view && sg_equalizerCell; view = view.superview) {
        if ([view isKindOfClass:sg_equalizerCell]) return YES;
        if ([view isKindOfClass:UITableView.class]) break;
    }
    return NO;
}

static BOOL isRowSwitch(UISwitch *toggle) {
    return [toggle.accessibilityIdentifier isEqualToString:@"PreferenceRowSwitch.Switch"];
}

// The row's control around `toggle`, and whether nothing between the two is disabled (a setting that cannot be changed
// now, which Spotify dims).
static UIControl *rowOf(UISwitch *toggle, BOOL *enabled) {
    *enabled = YES;
    for (UIView *view = toggle.superview; view; view = view.superview) {
        if (![view isKindOfClass:UIControl.class]) continue;
        UIControl *control = (UIControl *)view;
        if (!control.enabled) *enabled = NO;
        if ([control.accessibilityIdentifier isEqualToString:@"PreferenceRowSwitch.ListRowButton"]) return control;
    }
    return nil;
}

// The switch whose row's action is running, how often Spotify set it meanwhile and to what last.
static __unsafe_unretained UISwitch *sTurning;
static NSUInteger sSets;
static BOOL sLastSet;

@interface SGRSettingsSwitchTarget : NSObject
@end

@implementation SGRSettingsSwitchTarget
- (void)turned:(UISwitch *)toggle {
    BOOL enabled;
    UIControl *row = rowOf(toggle, &enabled);
    if (!row || !enabled) {
        [toggle setOn:!toggle.isOn animated:YES];
        return;
    }
    sTurning = toggle;
    sSets = 0;
    [row sendActionsForControlEvents:UIControlEventTouchUpInside];
    sTurning = nil;
    // The first set is the flip. One after it is the setting's own value, which wins when the setting did not take.
    if (sSets > 1 && sLastSet != toggle.isOn) [toggle setOn:sLastSet animated:YES];
}
@end

static void takeTouches(UISwitch *toggle) {
    if (toggle.userInteractionEnabled || !toggle.window || !isRowSwitch(toggle)) return;
    BOOL enabled;
    if (!rowOf(toggle, &enabled)) return;
    static SGRSettingsSwitchTarget *target;
    if (!target) target = [SGRSettingsSwitchTarget new];
    // Adding the same target and action again changes nothing.
    [toggle addTarget:target action:@selector(turned:) forControlEvents:UIControlEventValueChanged];
    toggle.userInteractionEnabled = YES;
}

// The row names its switch after it is in the window, and may lay it out no more after that (Settings/SGGlassSwitch.x).
%hook UISwitch
- (void)didMoveToWindow {
    %orig;
    takeTouches((UISwitch *)self);
}

- (void)setAccessibilityIdentifier:(NSString *)identifier {
    %orig;
    takeTouches((UISwitch *)self);
}

- (void)layoutSubviews {
    %orig;
    takeTouches((UISwitch *)self);
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    UISwitch *toggle = (UISwitch *)self;
    if (toggle == sTurning) {
        sSets++;
        sLastSet = on;
        return;
    }
    if (on == toggle.isOn && toggle.window && isRowSwitch(toggle)) return;
    %orig;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    if (!SGUseLegacyGlass()) return;
    sg_equalizerCell = NSClassFromString(@"SPTEqualizerSwitchTableViewCell");
    SGGlassSwitchTakesSpotify = takesSpotify;
}
