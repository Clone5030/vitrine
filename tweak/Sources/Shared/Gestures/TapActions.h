// What a double tap and a hold on the bar at the bottom do: on each tab, and on the now playing bar. None by default,
// and then a tap goes through as it always did. The actions are those of the player's gestures (Gestures.h) and a few
// that open something. Main thread only.
#import <UIKit/UIKit.h>

// A place is a tab's identity (Shared/Navigation/BarTabs.h) or this.
extern NSString *const SGTapNowPlayingBar;

typedef NS_ENUM(NSInteger, SGTapKind) {
    SGTapDouble,
    SGTapHold,
};

// Stored by number, with SGGestureAction's numbers below these.
typedef NS_ENUM(NSInteger, SGTapAction) {
    SGTapSearch = 100,   // Search with the keyboard up
    SGTapQueue,
    SGTapDJ,
    SGTapLyrics,         // the redesign's player only
};

// The action set for a place, 0 for none. A hold on Home is none: it opens Vitrine settings. So is one that does not
// apply now: lyrics in the native look, Vitrine DJ while it is off.
NSInteger SGTapActionOf(NSString *place, SGTapKind kind);
// The action picked for it, whether or not it applies now.
NSInteger SGTapPickedOf(NSString *place, SGTapKind kind);
void SGSetTapAction(NSString *place, SGTapKind kind, NSInteger action);
BOOL SGTapTakesHold(NSString *place);
// Whether any place has one.
BOOL SGTapAnySet(void);
// The actions a page offers, in order, and the name of one. Vitrine DJ only while it is on, lyrics only in the redesign.
NSArray<NSNumber *> *SGTapActionChoices(BOOL dj, BOOL lyrics);
NSString *SGTapActionName(NSInteger action);

// A tap on `place`. NO when no double tap is set there: the caller goes on at once. Else YES, and `single` runs once no
// second tap has come (0.3 s), or the action does as the second one comes, and `twice` after it. A tap on another place
// drops the first, but
// a tab and the now playing bar both get theirs: the first runs at once.
BOOL SGTapWaits(NSString *place, void (^single)(void), void (^twice)(void));
// Drops the tap that waits on `place`.
void SGTapForget(NSString *place);
// The same on `view`, where Spotify's own recognizers hold the tap back as well (SGTapAttach).
void SGTapForgetIn(UIView *view);
// Does what is set for a place.
void SGTapPerform(NSString *place, SGTapKind kind);
// A hold a bar recognized itself: a light tap of the Taptic Engine, and the action.
void SGTapHeld(NSString *place);

// The hold on `view`, and the double tap too when it is not a control: a control's taps go through SGTapWaits. Again on
// every pass of the bar, as `place` can change and Spotify adds its recognizers later.
void SGTapAttach(UIView *view, NSString *place);
// Offers what is set for `place` as VoiceOver actions of the element `view`, and takes back what is not set any more.
void SGTapSpeak(UIView *view, NSString *place);
// The same on the first element in `view` that is no button, else on `view`.
void SGTapSpeakIn(UIView *view, NSString *place);

// How the redesign opens its lyrics, said once by it.
void SGTapSetLyricsOpener(void (^open)(void));

// The page that sets them for the now playing bar and `tabs` (BarTabs.h). `changed` lays the look's bar out again.
UIViewController *SGTapActionsSettingsPage(NSArray<NSDictionary *> *tabs, void (^changed)(void));
// After a change: the now playing bar takes it up.
void SGTapActionsChanged(void);
