// Block This Song, in the ⋯ menu of any song under either look, or Unblock This Song for one that is blocked.
//
// The menu is Spotify's context menu sheet, whose rows come from Swift item factories with no way in
// (Shared/Player/SpeedPitchMenu.x), so the row stands in the table's footer (Core/SGMenuFooter.h). The redesign reads
// it there with the sheet's own rows and shows it in its system menu. Which song the menu is for comes from the
// rows themselves (SheetSong.swift), and for the player's own menu, failing that, from what plays.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Core/SGMenuFooter.h"
#import "Shared/AlbumQueue/AlbumQueue.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "ArtistBlock.h"

@interface SGSheetSong : NSObject
+ (NSString *)uri:(NSObject *)binder;
@end

// The sheet's own measures, as Speed and pitch has them.
static const CGFloat kSideMargin = 16, kIconSide = 24, kTitleGap = 12;

static char kRowKey, kDecidedKey;

@interface SGSongBlockRow : UIControl
@property (nonatomic, copy) NSDictionary *song;
@property (nonatomic, weak) UIViewController *menu;
@end

@implementation SGSongBlockRow {
    UILabel *_title;
    UIImageView *_icon;
    BOOL _blocked;
}

- (instancetype)initWithSong:(NSDictionary *)song {
    CGFloat height = MAX(56, [UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight + 24);
    if (!(self = [super initWithFrame:CGRectMake(0, 0, 0, height)])) return nil;
    _song = [song copy];
    _title = [UILabel new];
    _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _title.textColor = UIColor.whiteColor;
    _icon = [UIImageView new];
    _icon.contentMode = UIViewContentModeCenter;
    for (UIView *view in @[_title, _icon]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityIdentifier = @"spotifyglass.songBlock";
    [self addTarget:self action:@selector(picked) forControlEvents:UIControlEventTouchUpInside];
    [self show:SGSongBlocked(song[SGArtistURI])];
    __weak SGSongBlockRow *weakSelf = self;
    SGAskSongBlocked(song[SGArtistURI], ^(BOOL blocked) {
        // The redesign's menu has read the row's title by then and would do the opposite of what it says: there the
        // answer is kept for the next time.
        if (blocked && !SGRedesignedUI()) [weakSelf show:YES];
    });
    return self;
}

- (void)show:(BOOL)blocked {
    _blocked = blocked;
    self.accessibilityLabel = _title.text = blocked ? SGL(@"Unblock This Song") : SGL(@"Block This Song");
    UIColor *secondary = [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
    UIImage *glyph = [UIImage systemImageNamed:blocked ? @"checkmark.circle" : @"nosign"
                             withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightRegular]];
    _icon.image = [glyph imageWithTintColor:secondary renderingMode:UIImageRenderingModeAlwaysOriginal];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = self.bounds.size.height, titleX = kSideMargin + kIconSide + kTitleGap;
    _icon.frame = CGRectMake(kSideMargin, (height - kIconSide) / 2, kIconSide, kIconSide);
    _title.frame = CGRectMake(titleX, 0, MAX(0, self.bounds.size.width - titleX - kSideMargin), height);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.backgroundColor = [UIColor colorWithWhite:1 alpha:highlighted ? 0.08 : 0];
}

- (void)picked {
    NSString *uri = self.song[SGArtistURI], *title = self.song[SGArtistName];
    BOOL blocked = _blocked;   // what the row says
    if (blocked) SGUnblockSong(uri);
    else SGBlockSong(uri, title, self.song[SGSongArtist]);
    SGLog(@"song block: a song %@", blocked ? @"unblocked" : @"blocked");
    [self.menu dismissViewControllerAnimated:YES completion:nil];
    [SGAlbumQueueNotice showIn:nil title:blocked ? SGL(@"Song unblocked") : SGL(@"Song blocked") detail:title
                        symbol:blocked ? @"checkmark.circle" : @"nosign"];
}

@end

static UITableView *tableIn(UIView *root) {
    return (UITableView *)SGFirstView(root, ^BOOL(UIView *view) { return [view isKindOfClass:UITableView.class]; });
}

// The title and the artist in the sheet's heading, in that order.
static NSArray<NSString *> *headingOf(UIView *sheet) {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    SGForEachView(SGFirstView(sheet, ^BOOL(UIView *view) {
        return [view.accessibilityIdentifier isEqualToString:@"context-menu-header-view"];
    }), ^(UIView *view) {
        NSString *text = [view isKindOfClass:UILabel.class] ? ((UILabel *)view).text : nil;
        if (text.length) [texts addObject:text];
    });
    return texts;
}

static NSDictionary *songOf(UIViewController *menu, UITableView *table) {
    NSString *uri = [(id)table.dataSource isKindOfClass:NSObject.class] ? [NSClassFromString(@"SGSheetSong") uri:(NSObject *)table.dataSource] : nil;
    NSDictionary *playing = SGPlayingSong();
    if (!uri) return SGPlayerMenuIsPlayers(menu) ? playing : nil;
    if ([uri isEqualToString:playing[SGArtistURI]]) return playing;
    NSArray<NSString *> *heading = headingOf(menu.view);
    // The second line can name the album after the artist.
    NSString *artist = heading.count > 1 ? [heading[1] componentsSeparatedByString:@" • "].firstObject : @"";
    return @{SGArtistURI: uri, SGArtistName: heading.firstObject ?: uri, SGSongArtist: artist};
}

void SGSongBlockInstall(UIViewController *menu) {
    if ([objc_getAssociatedObject(menu, &kDecidedKey) isEqual:@NO]) return;
    UITableView *table = tableIn(menu.viewIfLoaded);
    if (table.bounds.size.width <= 0) return;
    SGSongBlockRow *row = objc_getAssociatedObject(menu, &kRowKey);
    if (row) {
        SGMenuFooterPlace(table, row);
        return;
    }
    // The rows name the song, and come in one go once Spotify's factories have answered.
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    if (!rows) return;
    // Speed and pitch takes the player's header, or the footer when Spotify has a header there: it goes first.
    if (SGPlayerMenuIsPlayers(menu) && !SGPlayerMenuReplaced(menu) && !SGClassStartsWith(table.tableHeaderView.class, @"SG")) return;
    NSDictionary *song = songOf(menu, table);
    row = song ? [[SGSongBlockRow alloc] initWithSong:song] : nil;
    row.menu = menu;
    // Kept first: placing it lays the menu out, which comes back here.
    objc_setAssociatedObject(menu, &kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL offered = row && SGMenuFooterPlace(table, row);
    objc_setAssociatedObject(menu, &kDecidedKey, @(offered), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SGLog(@"song block: %@", offered ? [@"offered for " stringByAppendingString:song[SGArtistURI]] : song ? @"the menu's footer is taken" : @"not a song's menu");
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    SGSongBlockInstall((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
