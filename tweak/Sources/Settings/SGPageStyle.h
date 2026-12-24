// The look of every page of the mod's, in the dark appearance: cards of #1C1C1E on black, 13pt titles over 11pt
// gray subtitles in Spotify's typeface, 11pt uppercase section headers and notes, a white symbol on a colored
// rounded square leading a row, white chevrons, switches in the look's accent color. The text follows Dynamic
// Type through the accessibility sizes, and the app font of Shared/Fonts.
#import <UIKit/UIKit.h>

UIColor *SGGrey(void);   // the secondary label's gray
UIColor *SGGreen(void);
UIColor *SGOnAccent(void); // black or white text on the accent
CGFloat SGLuminance(UIColor *color);   // relative, in sRGB
UIColor *SGAccentMark(void); // a visible accent mark on a dark card
UIColor *SGRed(void);
UIColor *SGPageBackground(void);
UIColor *SGCardBackground(void);
UIFont *SGTitleFont(void);      // a row's title and value, 13pt
UIFont *SGSubtitleFont(void);   // subtitles, section headers, footers and notes, 11pt
UIFont *SGHintFont(void);       // a line of help under a drawing, 15pt
// Both grow through the accessibility sizes with no cap. A control beside a row's title, or text inside a
// drawing of fixed size, caps its copy so the title keeps its room.
UIFont *SGCappedFont(UIFont *font, CGFloat largest);
BOOL SGAccessibilityTextSize(void);   // an accessibility size, where a row's value goes under its title
// A slider row's text, laid out by hand: the title with its value at the trailing edge, or at the accessibility
// sizes the title wrapped across the row with the value under it, then the subtitle when it has one. The
// layout returns the y under the text; the height is the same text measured at the same width.
CGFloat SGTextHeight(NSString *text, UIFont *font, CGFloat width);   // wrapped at `width`, 0 for no text
CGFloat SGSliderTextHeight(NSString *title, NSString *subtitle, CGFloat width);
CGFloat SGLayOutSliderText(UILabel *title, UILabel *value, UILabel *subtitle, CGFloat x, CGFloat y, CGFloat width);
// Takes the rows' title font off Spotify's own settings list or side drawer, once for each text size, for the Mod Settings row
// the mod adds to it (App/ModSettings.x), which reads as one of Spotify's rows; SGSpotifyListFont hands it out. YES
// on the call that found it.
BOOL SGAdoptFonts(UIView *list, UIView *exclude, BOOL drawer);
UIFont *SGSpotifyListFont(BOOL drawer);

UIImageView *SGSymbolView(NSString *name, CGFloat size, UIImageSymbolWeight weight, CGFloat box);
// A white symbol on a rounded square of `color`, the leading icon of a row; SGTileImage's square is gray.
UIImage *SGTileImageTinted(NSString *symbol, UIColor *color);
UIImage *SGTileImage(NSString *symbol);
// The chevron of a row that opens a page, in the tertiary label's gray.
UIImageView *SGChevronView(void);
// The separator inset of a row led by a tile, so the hairline starts under the title as in Settings.
extern const CGFloat SGTileRowInset;
// A gray note in a wrapper view, for a table header or footer; SGFitNote sizes it to its text.
UIView *SGNote(NSString *text);
void SGFitNote(UITableView *table, UIView *wrapper, CGFloat top, CGFloat bottom);
// The now playing bar and the tab bar float over the content, and so does the restart bar (SGRestartBar.h) above them,
// so a page insets itself under them.
// `floating` (or NULL) is the same for a control that floats over the page, which follows the player down into the
// minimized tab bar's row. The page's own inset does not: the end of its list would move under the scroll that minimized
// the bar. Both come from one walk of the window.
CGFloat SGBarBottomInsetForView(UIView *view, CGFloat *floating);
// How far the now playing bar stands below where Spotify puts it. Set by the redesign; nil in the native look.
extern CGFloat (^SGPlayerBarDrop)(void);
// The redesign calls it as the player goes into that row or back, inside its animation: the restart bar moves along, and
// so does whatever observes the notification, posted at once on the main thread.
void SGPlayerBarMoved(void);
extern NSNotificationName const SGPlayerBarMovedNotification;
void SGInsetForBars(UITableView *table);
// Where a page has room to spare both ways (an iPad, an open iPhone Duo) its rows are one column in the middle of the
// safe area, 672 pt wide at most. Never on a phone. SGPage calls it before each layout; the page's added safe area
// holds the sides, so its margins, cells and separators follow.
void SGFitPageColumn(UITableViewController *page);
// The safe area's sides on such a page and on a closed iPhone Duo, and none on a phone, for what a page lays out itself across the table's width:
// `view` is the table or a header as wide as it.
UIEdgeInsets SGPageColumnSides(UIView *view);
// Where a bar over the foot of such a page stands in `host`, the view it is in: in the middle of the column, `widest` at
// most, or between an iPhone Duo's fold and the column's right edge, flat or bent. A closed Duo has its controls down one side:
// there it is as wide as the cards. NO on a phone, where it is not set.
BOOL SGPageBarSpan(UIView *host, UITableView *table, CGFloat widest, CGFloat *x, CGFloat *width);

CGFloat SGSectionHeaderHeight(void);   // grows with the header's text
extern const CGFloat SGSectionGap;   // above a section with no header, so its card does not touch the one before
void SGFillCell(UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbolName);
UIView *SGSectionHeader(UITableView *table, NSString *title);
// SGSectionHeader for a title in the app language already (put together from SGL'd parts): not looked up again.
UIView *SGSectionHeaderAsIs(UITableView *table, NSString *title);
UIView *SGSectionFooter(UITableView *table, NSString *text);
CGFloat SGSectionFooterHeight(UITableView *table, NSString *text);
UITableViewCell *SGDequeueCell(UITableView *table, NSString *identifier);
// A row of a choice list: a checkmark in `color` as its accessory when `checked`, none otherwise, and VoiceOver
// reads it as a button that is Selected when checked. Set on every row, so a reused cell loses what it was given.
void SGCheckCell(UITableViewCell *cell, BOOL checked, UIColor *color);

void SGOpenURL(NSString *url);
extern NSString *const SGRepoURL;
// The controller on top of the key window, through whatever is presented over it.
UIViewController *SGTopController(void);
// The share sheet for `file`, presented by the top controller, its popover anchored on that controller's view.
// `done`, when given, is the sheet's completionWithItemsHandler.
void SGShareFile(NSURL *file, UIActivityViewControllerCompletionWithItemsHandler done);
// "Restart Spotify" with `message`, Later and Restart now: what the restart bar's button asks (SGRestartBar.m). A setting
// that waits for a restart does not show it, since the bar counts the change.
void SGOfferRestart(NSString *message);
// An alert with `title`, `message` and OK, presented by `owner`, or by the top controller when `owner` is nil.
// Both strings are shown as given, so localize them first.
void SGShowNotice(UIViewController *owner, NSString *title, NSString *message);

// A controller of the mod that stands in for a UIAlertController (Redesigned/Kit/SGRAlertScreen.h) adopts this,
// so the places that wait for an alert to go (the tour, What's new, the update notice) and the ones that leave an
// alert alone (the ⋯ menu's takeover) see it as one.
@protocol SGAlertScreen <NSObject>
@end
// Whether `controller` is a system alert or action sheet, or the mod's stand-in for one.
BOOL SGIsAlertController(UIViewController *controller);

// Presents `controller` from the top controller. Picked from a system menu, which is a presentation still going away,
// it waits for the menu; asked for as a file or photo picker hands over its pick, for the picker. Dark (SGPresentDark).
void SGPresentAfterMenu(UIViewController *controller);
// `panel` as a dark popover from `from` (beside it on a phone on its side), at its preferredContentSize, a popover on iPhone too, after the menu it was
// picked from.
void SGPresentPopover(UIViewController *panel, UIView *from);
