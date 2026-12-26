// Owned button-dropdown presentation. No _UIContextMenuView or UIKit menu provider
// participates in layout, hit testing, highlighting, or submenu navigation.
#import <UIKit/UIKit.h>

typedef void (^SGRDropdownFinish)(UIMenuElement *selected);

// Returns NO if the anchor is no longer in a scene. Presents exactly one overlay
// in the anchor's scene and closes an earlier one before replacing it.
BOOL SGRDropdownPresent(UIView *anchor, UIMenu *menu, SGRDropdownFinish finished);
// Replaces the data of an open overlay without dismissing it or replaying opening
// motion. Submenus are preserved by identifier when their data still exists.
void SGRDropdownUpdate(UIView *anchor, UIMenu *menu);
BOOL SGRDropdownIsPresentingFrom(UIView *anchor);
void SGRDropdownDismissFrom(UIView *anchor);
void SGRDropdownDismissHosted(UIViewController *content);
// The application event stream follows the opening contact even when
// UIKit cancels tracking on the source control during the window handoff.
void SGRDropdownBeginSourceTouch(UIView *anchor, UITouch *touch);
void SGRDropdownWillDispatchEvent(UIEvent *event);
void SGRDropdownDidDispatchEvent(void);
void SGRDropdownCancelSourceTouch(void);

// Executes the action through a real UIControl so its UIAction handler runs,
// rather than relying on private UIKit menu-action invocation selectors.
BOOL SGRDropdownPerformAction(UIMenuElement *element);
// Hosts a real interactive custom view controller (sliders, dynamic lyrics sources)
// in the same owned glass chrome, without UIPopoverPresentationController.
BOOL SGRDropdownPresentContent(UIView *anchor, UIViewController *content, CGSize preferredSize);
// A hosted provider-backed list follows its preferredContentSize as answers
// arrive; only the safe screen viewport clips it, not the menu stack limit.
BOOL SGRDropdownPresentAdaptiveContent(UIView *anchor, UIViewController *content, CGSize preferredSize);
// Replace the root's rows in place, keeping its glass and gesture recognizers.
// A live builder is refreshed on the given notification until dismissal.
BOOL SGRDropdownPresentLiveRows(UIView *anchor, UIMenu *(^builder)(void), NSNotificationName name, id object);
void SGRDropdownRefreshContentSize(UIViewController *content);

// A row can wait for its native provider while the existing panel remains
// visible, then use the same in-place hosted glass morph as the player.
BOOL SGRDropdownHoldForRows(UIView *anchor);
BOOL SGRDropdownMorphToRows(UIView *anchor, UIMenu *(^builder)(void), NSNotificationName name, id object);
// Return a hosted submenu to its original rows without dismissing the overlay.
BOOL SGRDropdownReturnHostedRows(UIView *anchor);
#define SGRDropdownSortAction @"Vitrine.PlaylistMenu.Sort"
#define SGRDropdownSortOption @"Vitrine.PlaylistSort.Option"
#define SGRDropdownSpeedAction @"com.vitrine.dropdown.speed"
#define SGRDropdownKaraokeAction @"com.vitrine.dropdown.karaoke"
#define SGRDropdownLyricsAction @"com.vitrine.dropdown.lyrics"

#define SGRDropdownDJPickerAction @"Vitrine.Dropdown.DJPicker"
#define SGRDropdownDJBackAction @"Vitrine.Dropdown.DJBack"
#define SGRDropdownDJVoicePrefix @"Vitrine.Dropdown.DJVoice."
#define SGRDropdownDJPreviewPrefix @"Vitrine.Dropdown.DJPreview."
