// A page of sections of rows, the shape of every feature's settings page.
#import "SGPage.h"

// A row is a switch when it has a key, a link to another page when it has a page, a slider when it has
// a number and a strip of picture cards when it has a picture. A flag row
// switches one of Spotify's remote-config flags: on forces it (off for a forceOff row, which is how
// a flag Spotify ships on is turned off), the switch off leaves Spotify's own value. A row
// with a value reads one out on the right and is asked again while the page is open; a page row
// with a value reads it out too, next to the chevron, and is asked when the page appears. A row
// with an action runs it when tapped.
// What a tap on a row with an `action` does, which is how the row looks: its title in the accent color for something that
// happens now, white with a chevron for an editor (a sheet or a text field), the accent with an arrow for a link that
// leaves Spotify, red for what erases, and white alone for a row that is no such thing (a search result).
typedef NS_ENUM(NSInteger, SGActionStyle) {
    SGActionStyleDo,
    SGActionStyleEdit,
    SGActionStyleLeave,
    SGActionStyleErase,
    SGActionStylePlain,
};

@interface SGModRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
// The subtitle is in the app language already (SGL on a format, then filled in), so it is shown as it is.
@property (nonatomic) BOOL subtitleTranslated;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) BOOL defaultOn;
@property (nonatomic) BOOL flag;
@property (nonatomic) BOOL forceOff;
@property (nonatomic, copy) UIViewController *(^page)(void);
// Search walks only explicitly indexed settings pages, never arbitrary page factories (updates,
// file lists, reports, etc.). Aliases describe controls on custom pages without opening them.
@property (nonatomic) BOOL searchChildren;
@property (nonatomic, copy) NSArray<NSString *> *searchAliases;
@property (nonatomic, copy) NSArray<NSString *> *searchTerms;
@property (nonatomic, copy) NSString *(^value)(void);
@property (nonatomic, copy) void (^action)(void);
@property (nonatomic) SGActionStyle actionStyle;
@property (nonatomic, copy) NSString *warning;
@property (nonatomic, copy) void (^changed)(BOOL on);   // after the switch is stored; the page reloads
@property (nonatomic, strong) UIColor *color;   // title, subtitle and symbol, for a warning row
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic) BOOL showsSymbol; // The symbol alone, white before the title: it stands for the part the row is about.
@property (nonatomic, strong) UIColor *tint;   // the square under the symbol, gray when nil (SGWithTile)
// A switch row that changes the whole app draws SGGlowSwitch instead of a UISwitch.
@property (nonatomic) BOOL glows;
// The switch shows the opposite of what is stored under its key (SGShownRow, SGHiddenAtFirstRow).
@property (nonatomic) BOOL inverted;
// An ⓘ button beside the row's switch, menu, value or chevron, whose tap reads this out under the row's title.
@property (nonatomic, copy) NSString *info;
// What the ⓘ does in place of reading `info` out: a sheet of its own.
@property (nonatomic, copy) void (^help)(void);
// What a switch row changes, drawn: its ⓘ shows the two pictures, Off and On, in place of `info`, and a tap on one
// sets the switch.
@property (nonatomic, copy) UIImage *(^looks)(BOOL on, CGSize size);
// The row shows only while this answers YES, asked again whenever a switch on the page is flipped, the
// page comes back from a choice's list or it is told to (-refreshVisibility): the row fades in or out where
// it sits. Nil shows it always. A row that only waits on a switch takes `waitsOn` instead.
@property (nonatomic, copy) BOOL (^visible)(void);
// The key of a switch row on the same page this row works under: while that switch is off the row stays
// where it is, grayed out, and a tap on it nudges the switch.
@property (nonatomic, copy) NSString *waitsOn;
// The row is grayed out, and does nothing, while this answers YES: something set on another page is missing. The section's
// note says what.
@property (nonatomic, copy) BOOL (^lacks)(void);
// The key of a switch row on the same page: the row is grayed out while that switch is off, but can be set all the same.
@property (nonatomic, copy) NSString *dimsWithout;
// Spotify runs with what the switch or the choice held at launch, so a change counts in the restart bar (SGRestartBar.h).
// Set for every row of a page or a section whose note is SGRestartNote but those that apply at once; a flag row always
// counts. Whatever else writes such a setting (a menu row's block, a page of its own) calls SGRestartWillChange itself.
@property (nonatomic) BOOL needsRestart;
@property (nonatomic) BOOL appliesAtOnce;
// Runs just before a switch row or a menu row stores a pick, for a setting that applies at once but for a part of it
// read at launch: it calls SGRestartWillChange with that part, so only a change to that part counts.
@property (nonatomic, copy) void (^willChange)(void);
// A menu row's: a line under each name in its menu, in the same order, and what runs once one is stored.
// A picture row shows the picked one's under its cards, in the room of the longest, so a pick moves no row.
@property (nonatomic, copy) NSArray<NSString *> *choiceNotes;
@property (nonatomic, copy) void (^chosen)(NSInteger index);
// A slider row's (SGSliderRow): its range and step, and the blocks that read its number, store one and
// write one out.
@property (nonatomic) double minimum, maximum, step;
@property (nonatomic, copy) double (^number)(void);
@property (nonatomic, copy) void (^setNumber)(double value);
@property (nonatomic, copy) NSString *(^format)(double value);
// The number that changes nothing, when it is not at an end: a dot under the track marks it, and the thumb catches there.
@property (nonatomic, copy) NSNumber *neutral;
// A menu row's (SGMenuRow): the names its pull-down menu offers, the current one being whichever `value` reads. Its
// `choiceNotes` are the small line under each. With a `menuKey` (SGPickRow) a pick stores its index there.
@property (nonatomic, copy) NSArray<NSString *> *menu;
@property (nonatomic, copy) NSString *menuKey;
@property (nonatomic) NSInteger menuFallback;
// A picture row's (SGPictureRow), with `segments`, `segmentIndex` and `setSegmentIndex`: the drawing on each card.
@property (nonatomic, copy) UIImage *(^picture)(NSInteger index, CGSize size);
// A picture row with a `value` shows it at the end of its title's line. `preview` stands between that line and the
// cards, as tall as its sizeThatFits: says. A card that `canDelete` names offers Delete on a long press.
@property (nonatomic, strong) UIView *preview;
@property (nonatomic, copy) BOOL (^canDelete)(NSInteger index);
@property (nonatomic, copy) void (^deleteChoice)(NSInteger index);
// A picture row whose pictures are app icons: small squares with a home screen icon's corners, their names in small type.
@property (nonatomic) BOOL iconPictures;
// `picture` is slow to draw and safe off the main thread: the page opens at once and each card fills in as it is drawn.
@property (nonatomic) BOOL slowPicture;
// The size of a picture row's pictures, in place of the one its width gives: small swatches.
@property (nonatomic) BOOL picturesLead;   // the pictures start under the title instead of standing centered
@property (nonatomic) CGSize pictureSize;
// What a picture row's drawings follow besides their index: each is drawn again when this answers something new.
@property (nonatomic, copy) NSString *(^pictureState)(void);
// What `picture` has drawn for this row, so each is drawn once.
@property (nonatomic, readonly) NSMutableDictionary<NSString *, UIImage *> *drawn;
// The row's own cell, asked for each time the row is drawn, in place of everything else the page would draw. The cell
// sizes itself with constraints.
@property (nonatomic, copy) UITableViewCell *(^cell)(UITableView *table);
// A small rounded square of this color before the row's value.
@property (nonatomic, copy) UIColor *(^swatch)(void);
// A segmented row's (SGSegmentRow): its segment names, index getter and setter, and optional color picker action.
@property (nonatomic, copy) NSArray<NSString *> *segments;
@property (nonatomic, copy) NSInteger (^segmentIndex)(void);
@property (nonatomic, copy) void (^setSegmentIndex)(NSInteger index);
@property (nonatomic, copy) void (^colorAction)(void);
// One of a few rows picked from on the page itself (an action row each): a checkmark against it while this answers
// YES, read as the row is drawn, so its action reloads the table.
@property (nonatomic, copy) BOOL (^checked)(void);
// A row that has only something to say when tapped (SGExplainRow): the words, in the app language already, shown in a
// popover (SGShowInfo) under `explanationTitle`, or under the row's title when that is nil.
@property (nonatomic, copy) NSString *explanationTitle;
@property (nonatomic, copy) NSString *(^explanation)(void);
// A page row's "New" capsule right after its title, shown while this answers YES (asked as the row is drawn; a row
// whose value and chevron leave it no room beside the title shows none). `opened` runs when a tap opens the row's page,
// not when search builds the page to index it.
@property (nonatomic, copy) BOOL (^isNew)(void);
@property (nonatomic, copy) void (^opened)(void);
@end

@interface SGModSection : NSObject
@property (nonatomic, copy) NSString *title;
// What the settings search calls the section in place of its heading, for rows whose names say too little alone.
@property (nonatomic, copy) NSString *searchTitle;
@property (nonatomic, copy) NSArray<SGModRow *> *rows;
@property (nonatomic, copy) NSString *footer;
@end

@interface SGModPage : SGPage
- (instancetype)initWithTitle:(NSString *)title intro:(NSString *)intro sections:(NSArray<SGModSection *> *)sections footer:(NSString *)footer;
// Asks every row's `visible` again, after something other than a switch on the page changed what it reads.
- (void)refreshVisibility;
// Reads the rows' values in view again now, not at the page's next second.
- (void)readValues;
// Rows draw their symbol on a colored tile; off, the default, they show none. Mod Settings' main page has them.
@property (nonatomic) BOOL tiles;
// The root settings search reads the same descriptors the page draws, without loading its view.
@property (nonatomic, readonly) NSArray<SGModSection *> *settingsSections;
- (void)replaceSettingsSections:(NSArray<SGModSection *> *)sections;
// The same, but the first `kept` sections stay as they are drawn, with a control that is in use in one of them.
- (void)replaceSettingsSections:(NSArray<SGModSection *> *)sections keeping:(NSUInteger)kept;
- (void)revealSettingRow:(SGModRow *)row;
- (void)updateSettingsInsets;

// The page opens with `preview`, and `below` under it in the same header; called from -viewDidLoad. The preview then
// stays under the navigation bar while the rows go under it and fade, and only `below` scrolls away. It scrolls away
// too where it is much more than half the room between the bars (landscape, a small screen, a large text size), and while
// VoiceOver or Switch Control moves through the rows, which would stop behind it.
- (void)leadWithPreview:(UIView *)preview below:(NSArray<UIView *> *)below;
// Whether the preview has the room to stay, asked on every layout pass. A page whose preview always scrolls away answers NO.
- (BOOL)previewStays;
// Rings what a row just changed in the preview, for a moment: `part` is asked for its view once the change is drawn, and
// may answer nil. Another call before then takes its place.
- (void)ringInPreview:(UIView *(^)(void))part;
// Lays the header out at `width` and answers its height, asked on every layout pass. As it is, the preview alone, from
// edge to edge with the table's side margins as its own, at the height of its -sizeThatFits:.
- (CGFloat)layOutHeaderForWidth:(CGFloat)width;
@end

// Given as the intro of a page, or the footer of a section, whose switches the hooks read at launch: every row in it
// counts in the restart bar. It is a mark and is not shown.
extern NSString *const SGRestartNote;

SGModRow *SGSwitchRow(NSString *title, NSString *subtitle, NSString *key);   // on until switched off
SGModRow *SGHideRow(NSString *title, NSString *subtitle, NSString *key);     // off until switched on
// A part of Spotify the mod can take away, named for the part and shown on: turning it off stores YES under
// `hideKey`, the way SGHideRow does, so a reset (stock) shows the part again.
SGModRow *SGShownRow(NSString *title, NSString *subtitle, NSString *hideKey);
// The same for a part the mod hides until asked: off on a fresh install. After a reset (stock) the part is there and
// the switch is on.
SGModRow *SGHiddenAtFirstRow(NSString *title, NSString *subtitle, NSString *hideKey);
// The settings search still finds the row by the name it had before.
SGModRow *SGFormerly(SGModRow *row, NSString *name);
// A switch for something the mod adds rather than takes away: off until it is asked for.
SGModRow *SGOptionRow(NSString *title, NSString *subtitle, NSString *key);
SGModRow *SGFlagRow(NSString *title, NSString *key);   // forces one of Spotify's flags on
SGModRow *SGKillRow(NSString *title, NSString *key);   // forces a flag Spotify ships on off
SGModRow *SGShownFlagRow(NSString *title, NSString *key);   // the same, for a part that shows: off forces the flag off
SGModRow *SGStatRow(NSString *title, NSString *(^value)(void));
SGModRow *SGActionRow(NSString *title, NSString *subtitle, void (^action)(void));   // something that happens now
SGModRow *SGEraseRow(NSString *title, NSString *subtitle, void (^action)(void));    // red; the action asks first (SGAskToErase)
SGModRow *SGWithStyle(SGModRow *row, SGActionStyle style);
// Red, with a warning symbol: something is wrong and tapping the row says what to do about it.
SGModRow *SGWarningRow(NSString *title, NSString *subtitle, void (^action)(void));
// A tap on `row` reads `text` out in a popover, in place of an action of its own.
SGModRow *SGExplainRow(SGModRow *row, NSString *title, NSString *(^text)(void));
SGModRow *SGPageRow(NSString *title, UIViewController *(^page)(void));
// A side-effect-free SGModPage factory that may also be used to read its setting descriptors.
SGModRow *SGIndexedPageRow(NSString *title, UIViewController *(^page)(void));
// A number on a slider under the row's title, written out by `format` on the right: the thumb snaps to
// `step` and each step is stored through `set` as the thumb reaches it, so a setting applying as it
// changes applies while it is dragged. `subtitle` may be nil.
SGModRow *SGSliderRow(NSString *title, NSString *subtitle, double minimum, double maximum, double step,
                      double (^get)(void), void (^set)(double value), NSString *(^format)(double value));
// A setting picked from a segmented control under the row's title, with an optional color swatch button.
SGModRow *SGSegmentRow(NSString *title, NSString *subtitle, NSArray<NSString *> *segments,
                       NSInteger (^get)(void), void (^set)(NSInteger index));
// A setting with a few looks, picked by its picture: the title over one card for each choice, `picture` drawn on
// it and its name under it, a ring round the one `get` answers. Two to four fit across the smallest iPhone; more
// scroll sideways. A tap stores through `set`; a row that needs a restart is counted without `set` doing it.
SGModRow *SGPictureRow(NSString *title, NSArray<NSString *> *choices, NSInteger (^get)(void), void (^set)(NSInteger index),
                       UIImage *(^picture)(NSInteger index, CGSize size));
// A setting picked from a short list without leaving the page: the value is a button whose pull-down menu
// lists `choices`, a checkmark against the one `value` reads, and picking one runs `chosen` with its index,
// after which the page reads every row again.
SGModRow *SGMenuRow(NSString *title, NSArray<NSString *> *choices, NSString *(^value)(void), void (^chosen)(NSInteger index));
// A setting picked from a list of names, stored under `key` as the index into it: `choices` in a pull-down menu, each over its `choiceNotes`
// line, the index stored under `key`. It takes `chosen`, `willChange` and SGNeedsRestart as a choice row does.
SGModRow *SGPickRow(NSString *title, NSString *subtitle, NSString *key, NSArray<NSString *> *choices, NSInteger fallback);
// The system color picker in a page sheet, opaque colors only: the checkmark hands 0xRRGGBB to `picked`,
// closing or swiping the sheet away keeps what was there.
void SGPickColor(NSString *title, NSInteger initial, void (^picked)(NSInteger rgb));
UIColor *SGColorRGB(NSInteger rgb);   // 0xRRGGBB, opaque
SGModRow *SGLinkRow(NSString *title, NSString *subtitle, NSString *url);
SGModRow *SGStatActionRow(NSString *title, NSString *subtitle, NSString *(^value)(void), void (^action)(void));
SGModSection *SGSection(NSString *title, NSArray<SGModRow *> *rows);
SGModSection *SGNotedSection(NSString *title, NSArray<SGModRow *> *rows, NSString *footer);
// Gives a row its leading symbol, drawn on a gray tile unless the row has a color of its own.
SGModRow *SGWithSymbol(SGModRow *row, NSString *symbol);
// The symbol alone, drawn before the title: the row is about the part it stands for.
SGModRow *SGWithPartSymbol(SGModRow *row, NSString *symbol);
// The same on a tile of `color`, the way Settings colors the icon of each of its rows.
SGModRow *SGWithTile(SGModRow *row, NSString *symbol, UIColor *color);
SGModRow *SGNeedsRestart(SGModRow *row);
SGModRow *SGAppliesAtOnce(SGModRow *row);
SGModRow *SGMotionRow(SGModRow *row);   // a switch of SGMotion.h's kind, which applies at once

BOOL SGModRowIsWaiting(SGModRow *row, NSArray<SGModSection *> *sections);
