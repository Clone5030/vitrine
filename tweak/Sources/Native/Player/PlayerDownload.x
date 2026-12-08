// Download, in the native player's ⋯ menu while Pixie is loaded: one row that starts Pixie's download of the song
// playing (Shared/Pixie) and shows the result in Pixie's banner. A song already downloaded, or downloading,
// reads Downloaded or Downloading… instead, once Pixie has looked up its state.
//
// The menu is Spotify's context menu sheet, ContextMenu_InternalImpl.ContextMenuViewController, whose rows come
// from Swift item factories with no way in (Shared/Player/SpeedPitchMenu.x). Speed and pitch is its header and
// Edit info (Shared/LocalFiles/EditInfoMenu.x) its footer while a local file plays. So this row is the footer, and
// only once Speed and pitch stands in the header: with a header of Spotify's, Speed and pitch takes the footer, and
// the row stays out. A local file is never a spotify:track: URI, so the row and Edit info never meet.
//
// The menu says nothing of the track it is for, so the row is offered on the player's own menu only
// (SGPlayerMenuIsPlayers), which is for the track playing.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Pixie/PixieDownloads.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"

// The sheet's own measures, as Speed and pitch and Edit info have them.
static const CGFloat kRowHeight = 56, kSideMargin = 16, kIconSide = 24;

static char kRowKey, kDecidedKey;

static UIFont *rowFont(void) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (UIContentSizeCategoryCompareToCategory(current, UIContentSizeCategoryExtraLarge) == NSOrderedDescending) current = UIContentSizeCategoryExtraLarge;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    return [UIFont systemFontOfSize:[UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:traits].pointSize];
}

@interface SGPlayerDownloadRow : UIControl
@property (nonatomic, copy) NSString *uri, *title;
@property (nonatomic, weak) UIViewController *menu;
@end

@implementation SGPlayerDownloadRow {
    UIImageView *_icon;
    UILabel *_label;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    UIColor *secondary = [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
    UIImage *glyph = [UIImage systemImageNamed:@"arrow.down.circle" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]];
    // Colors drawn in, so nothing passes through the sheet's tint.
    _icon = [[UIImageView alloc] initWithImage:[glyph imageWithTintColor:secondary renderingMode:UIImageRenderingModeAlwaysOriginal]];
    _icon.contentMode = UIViewContentModeCenter;
    _label = [UILabel new];
    _label.font = rowFont();
    _label.textColor = UIColor.whiteColor;
    _label.text = SGL(@"Download");
    for (UIView *view in @[_icon, _label]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = _label.text;
    [self addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    [self addTarget:self action:@selector(highlight) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [self addTarget:self action:@selector(unhighlight) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    return self;
}

// A song already downloaded or on its way says so and does nothing when tapped; Unknown keeps Download.
- (void)showState:(SGPixieTrackState)state {
    BOOL done = state == SGPixieTrackDownloaded, busy = state == SGPixieTrackDownloading;
    if (!done && !busy) return;
    UIColor *tint = done ? UIColor.systemGreenColor : [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
    UIImage *glyph = [UIImage systemImageNamed:done ? @"arrow.down.circle.fill" : @"arrow.down.circle.dotted"
                             withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]];
    _icon.image = [glyph imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysOriginal];
    _label.text = done ? SGL(@"Downloaded") : SGL(@"Downloading…");
    _label.textColor = [UIColor colorWithWhite:1 alpha:0.65];
    self.enabled = NO;
    self.accessibilityLabel = _label.text;
    self.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitNotEnabled;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    _icon.frame = CGRectMake(kSideMargin, (kRowHeight - kIconSide) / 2, kIconSide, kIconSide);
    CGFloat labelX = kSideMargin + kIconSide + kSideMargin;
    _label.frame = CGRectMake(labelX, 0, MAX(0, width - labelX - kSideMargin), kRowHeight);
}

- (void)highlight {
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
}

- (void)unhighlight {
    [UIView animateWithDuration:0.2 animations:^{ self.backgroundColor = UIColor.clearColor; }];
}

// The menu goes first, so Pixie's banner comes up over the player rather than under the sheet.
- (void)open {
    NSString *uri = self.uri, *title = self.title;
    UIViewController *menu = self.menu;
    if (!menu.presentingViewController) {
        SGPixieDownloadTrack(uri, title);
        return;
    }
    [menu dismissViewControllerAnimated:YES completion:^{ SGPixieDownloadTrack(uri, title); }];
}

@end

static UITableView *findTable(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = findTable(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static BOOL freeSlot(UIView *view) {
    return !view || view.bounds.size.height < 1;
}

static void decide(UIViewController *menu, BOOL offered) {
    objc_setAssociatedObject(menu, &kDecidedKey, @(offered), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void install(UIViewController *menu) {
    UIView *root = menu.viewIfLoaded;
    if (!root || [objc_getAssociatedObject(menu, &kDecidedKey) isEqual:@NO]) return;
    UITableView *table = findTable(root, 0);
    CGFloat width = table.bounds.size.width;
    if (width <= 0) return;
    SGPlayerDownloadRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (!row) {
        SPTPlayerTrack *track = SGPlayerState().track;
        NSString *uri = SGURIString(track.URI);
        if (!SGPixieCanDownloadTrack(uri) || !SGPlayerMenuIsPlayers(menu)) {
            decide(menu, NO);
            return;
        }
        // Speed and pitch decides first on the same pass or an earlier one; until it stands in the header, wait.
        UIView *header = table.tableHeaderView;
        if (freeSlot(header)) return;
        if (![NSStringFromClass(header.class) hasPrefix:@"SG"] || !freeSlot(table.tableFooterView)) {
            SGLog(@"pixie: the menu's table has %@ and %@, Download left out", NSStringFromClass(header.class),
                  table.tableFooterView ? NSStringFromClass(table.tableFooterView.class) : @"no footer");
            decide(menu, NO);
            return;
        }
        decide(menu, YES);
        row = [[SGPlayerDownloadRow alloc] initWithFrame:CGRectMake(0, 0, width, kRowHeight)];
        row.uri = uri;
        row.title = track.trackTitle;
        row.menu = menu;
        __weak SGPlayerDownloadRow *weakRow = row;
        SGPixieReadTrackState(uri, 1, ^(SGPixieTrackState state) { [weakRow showState:state]; });
        objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
        return;
    }
    // Spotify replaced the footer, or the table changed width: put it back at the table's width.
    if (table.tableFooterView != row || fabs(row.frame.size.width - width) > 0.5) {
        row.frame = CGRectMake(0, row.frame.origin.y, width, kRowHeight);
        table.tableFooterView = row;
        [table invalidateIntrinsicContentSize];
    }
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    install((UIViewController *)self);
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
