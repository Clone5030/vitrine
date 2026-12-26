// The look of every page of the mod's, in the dark appearance: cards of #1C1C1E on black, 13pt titles over 11pt
// gray subtitles in Spotify's typeface, 11pt section headers and notes as they are written, a white symbol on a colored
// rounded square leading a row, gray chevrons, switches in the look's accent color. The text follows Dynamic
// Type through the accessibility sizes, and the app font of Shared/Fonts.
#import <UIKit/UIKit.h>

UIColor *SGGrey(void);   // the secondary label's gray
UIColor *SGGreen(void);
UIColor *SGOnAccent(void); // black or white text on the accent
CGFloat SGLuminance(UIColor *color);   // relative, in sRGB
UIColor *SGAccentMark(void); // an accent mark or text on a dark card: white when the accent is too dark to see there
UIColor *SGAccentFill(void); // a switch's or slider's track: the accent, lightened when it is too dark, as a white one would hide the white knob
UIColor *SGRed(void);
UIColor *SGPageBackground(void);
UIColor *SGCardBackground(void);
extern const CGFloat SGCardRadius;   // of a card a page draws itself, that of the table's own
void SGDressTable(UITableView *table);   // inset grouped cards on black, the way Settings draws them, a hairline between the rows of a card
UIFont *SGTitleFont(void);      // a row's title and value, 13pt
UIFont *SGBoldTitleFont(void);  // the same size in bold, for buttons and for names inside a drawing
UIFont *SGSubtitleFont(void);   // subtitles, section headers, footers and notes, 11pt
UIFont *SGSearchFont(void);     // a search field's text, 15pt
UIFont *SGPageFont(CGFloat size, BOOL bold);   // another size of the same typeface, for a preview
// Both grow through the accessibility sizes with no cap. A control beside a row's title, or text inside a
// drawing of fixed size, caps its copy so the title keeps its room.
UIFont *SGCappedFont(UIFont *font, CGFloat largest);
BOOL SGAccessibilityTextSize(void);   // an accessibility size, where a row's value goes under its title
// Wider than the end of a row holds, which is less beside an ⓘ: a page's or a menu's value then goes under its title too.
BOOL SGValueTooWide(NSString *value, BOOL besideInfo);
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
// The arrow of a row that leaves Spotify, in the same gray.
UIImageView *SGOutsideArrow(void);
// The gray value at the end of a row, sized to its text.
UILabel *SGValueLabel(NSString *value);
// The gray value of a row that opens something, before that chevron.
UIView *SGValueAndChevron(NSString *value);
UIView *SGLabelAndChevron(UILabel *label);   // the same for a label written already
// The same at the end of a cell SGFillCell filled; at the accessibility text sizes the value goes under the title.
void SGEndWithValue(UITableViewCell *cell, NSString *value);
// A value picked in place: the value in gray before the up and down arrows, the menu opening on the first touch and anchored
// to the button. `title` is the row's, for VoiceOver. At the accessibility sizes the button is the arrows alone, and
// SGEndWithMenu puts the value under the title; `end` is that button, or a view that holds it.
UIButton *SGMenuButton(NSString *title, NSString *value, BOOL besideInfo, NSArray<UIMenuElement *> *items);
void SGEndWithMenu(UITableViewCell *cell, UIView *end, NSString *value);
// `end` with an ⓘ to its left, in a subtitle's gray, its touch target reaching up to `end`; and that end again.
UIView *SGWithInfo(UIView *end, void (^tapped)(void));
UIView *SGEndWithoutInfo(UIView *end);
// A sheet of the mod's on the system's Liquid Glass, called before it is presented: its pages (SGPage) are clear with
// translucent cards. The system draws a sheet at full height solid. Below iOS 26 the pages keep their black.
void SGGlassSheet(UINavigationController *sheet);
BOOL SGOnGlassSheet(UIViewController *page);
// What a row waiting on a switch fades to, about the strength of the system's tertiary label.
static const CGFloat SGWaitingAlpha = 0.4;
void SGSetEndAlpha(UITableViewCell *cell, CGFloat alpha);   // of its accessory view, which the cell sets back to 1 by itself
// The line under a row, from `start` (its title) to where the system ends it. SGFillCell sets it for its own rows.
void SGSeparatorFrom(UITableViewCell *cell, CGFloat start);
// A segmented control as every page draws it: the system's gray, equal widths and the page's font, as large as the longest
// title has room for at `width`, its height returned. SGSegmentsHeight says it without a control.
CGFloat SGFitSegments(UISegmentedControl *control, CGFloat width);
CGFloat SGSegmentsHeight(NSArray<NSString *> *titles, CGFloat width);
// A search field as every page draws it, and how tall it is at the text size.
void SGDressSearchBar(UISearchBar *bar);
CGFloat SGSearchBarHeight(void);
// The separator inset of a row led by a tile, so the hairline starts under the title as in Settings.
extern const CGFloat SGTileRowInset;
// A gray note in a wrapper view, for a table header or footer, in line with the rows' text; SGFitNote sizes it. At the top of a
// page 24pt stand over it, at the end 8 as over a section's footer.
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

CGFloat SGSectionHeaderHeight(void);   // the table measures the header, which wraps
extern const CGFloat SGSectionGap;   // above a section with no header, so its card does not touch the one before
void SGFillCell(UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbolName);
// A row that does something at a tap: its title in the accent color, or in red when it erases something.
void SGFillActionCell(UITableViewCell *cell, NSString *title, NSString *subtitle, BOOL erases);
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
// Asks before `then` erases something: `button` in red beside Cancel. The texts are in the app language already.
void SGAskToErase(NSString *title, NSString *message, NSString *button, void (^then)(void));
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
// `panel` as a dark popover from `from` (beside it on a phone on its side, where `from` leaves room there), at its
// preferredContentSize, a popover on iPhone too, after the menu it was picked from.
void SGPresentPopover(UIViewController *panel, UIView *from);
// Words that only inform, so no alert (the HIG's rule): `title` over `message` in a popover from `from`, gone at a tap
// outside it, scrolling where the text is taller than the room. Both strings are shown as given, so localize them first.
void SGShowInfo(NSString *title, NSString *message, UIView *from);
// SGWithInfo whose ⓘ opens SGShowInfo.
UIView *SGWithInfoText(UIView *end, NSString *title, NSString *message);
// What a tap came to when there is nothing to answer (nothing to do, or done): a note at the top of the screen that
// blocks nothing, read out by VoiceOver, gone by itself after long enough to read it or at a tap on it. Asked for as a
// file picker hands over its pick, it waits for the picker. Both strings are shown as given; `message` may be nil.
void SGShowToast(NSString *title, NSString *message);
