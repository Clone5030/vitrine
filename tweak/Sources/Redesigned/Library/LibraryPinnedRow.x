// Library redesign: the pinned items as a row of large covers over the list (SGRKeyLibraryPinnedRow, off by default).
//
// Spotify 9.1.90 ships a "Pins" group switched off (its flag takes control, always or greater_than_4): pinned items
// leave the list for a section of their own, two compact tiles wide up to four pins, with a button for a grid of cards
// or a list past that. The flag is forced, and the section's layout (section 0 of YourLibraryCompositionalLayout while
// anything is pinned; the list's own sections take the safe area as their inset reference and it does not) is replaced
// by one that scrolls sideways. With nothing pinned Spotify makes no such section, so there is no gap,
// and none either while the listener has Pins section off in Spotify's sheet Library layout.
//
// The cells stay Spotify's, so a tap, a hold, a drag (Shared/PinOrder) and the sort order are the list's.
// What a cell holds differs: on 9.1.90 a compact tile (id=Shortcut.Card.Home), a small cover beside its name, on 9.2.10
// the card of the list's grid (id=Components.UI.CardLibrary), whichever layout is stored. Either is kept unseen under a
// card of ours that shows its cover large over its name. A tile is sized so that its own cover comes out the card's
// size, which is the size Spotify loads the picture at. A cell can go from the row to the list's grid and back.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRedesign.h"
#import "Redesigned/Theme/AppLook.h"
#import "Library.h"

static const CGFloat kEdge = 16, kGap = 12, kTextGap = 8;
static const CGFloat kTilePadding = 16;   // what a tile keeps beside its cover, however wide it is

static UIFont *titleFont(void) { return SGRFont(UIFontTextStyleFootnote, UIFontWeightSemibold, UIContentSizeCategoryAccessibilityMedium); }

static NSCollectionLayoutSection *rowOf(NSCollectionLayoutSection *pins, id<NSCollectionLayoutEnvironment> environment) {
    // Three covers and a quarter of the next on a phone, and more of the same size on an iPad.
    CGFloat width = environment.container.contentSize.width;
    CGFloat side = floor((MIN(width, 440) - kEdge - 3 * kGap) / 3.25);
    CGFloat height = side + kTextGap + ceil(titleFont().lineHeight * 2);
    NSCollectionLayoutSize *size = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension absoluteDimension:side]
                                                                 heightDimension:[NSCollectionLayoutDimension absoluteDimension:height]];
    NSCollectionLayoutItem *item = [NSCollectionLayoutItem itemWithLayoutSize:size];
    NSCollectionLayoutSection *row = [NSCollectionLayoutSection sectionWithGroup:[NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size subitems:@[item]]];
    row.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous;
    row.interGroupSpacing = kGap;
    row.contentInsets = NSDirectionalEdgeInsetsMake(0, kEdge, 8, kEdge);
    row.supplementaryContentInsetsReference = UIContentInsetsReferenceNone;
    row.boundarySupplementaryItems = pins.boundarySupplementaryItems;
    return row;
}

// Spotify's pins, told from any other first section by what only theirs has (9.1.90 and 9.2.10): rows eight points apart
// with eight under the last, a heading, and insets that leave the safe area alone.
static BOOL isPins(NSCollectionLayoutSection *made) {
    return made.contentInsetsReference != UIContentInsetsReferenceSafeArea && made.interGroupSpacing > 0
        && made.contentInsets.bottom > 0 && made.boundarySupplementaryItems.count > 0;
}

#pragma mark - the card

static char kCardKey;   // on a cell
static char kReadKey;   // on an item's name and artwork, which are read again as they change

// Not SGRSuppress, which is for good: the item can be the list's next.
static void hide(UIView *item, BOOL hidden) {
    SGRSetTemporaryAlphaGuard(item, hidden ? ^{ return YES; } : nil);
    item.alpha = hidden ? 0 : 1;
    item.userInteractionEnabled = !hidden;
    item.accessibilityElementsHidden = hidden;
}

static BOOL isTile(UIView *view) { return [view.accessibilityIdentifier isEqualToString:@"Shortcut.Card.Home"]; }
static BOOL isItem(UIView *view) { return isTile(view) || [view.accessibilityIdentifier isEqualToString:@"Components.UI.CardLibrary"]; }

// An artist's picture comes already cut to a circle: it is clear just inside its corner, where a cover with the corners
// of a row's (4 of 64) is not. The tile says nothing else of its kind.
BOOL SGRPictureIsRound(UIImage *image) {
    if (!image.CGImage) return NO;
    uint8_t alpha = 0;
    CGContextRef pixel = CGBitmapContextCreate(&alpha, 1, 1, 8, 1, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!pixel) return NO;
    CGFloat width = CGImageGetWidth(image.CGImage), height = CGImageGetHeight(image.CGImage);
    CGContextDrawImage(pixel, CGRectMake(-width * 0.07, -height * 0.07, width, height), image.CGImage);
    CGContextRelease(pixel);
    return alpha < 64;
}

static void markRead(UIView *view) {
    if (!objc_getAssociatedObject(view, &kReadKey)) objc_setAssociatedObject(view, &kReadKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// A card has no mark for the item that plays: Spotify colors its name. A light app look has inks of its own for the rest.
static BOOL isPlayingColor(UIColor *color) {
    CGFloat saturation = 0;
    [color getHue:NULL saturation:&saturation brightness:NULL alpha:NULL];
    return saturation > 0.1 && ![color isEqual:SGRLookNow().ink] && ![color isEqual:SGRLookNow().dimInk];
}

@interface SGRPinnedCard : UIView
- (void)follow:(UIView *)tile;   // nil gives the last one back as Spotify had it
- (void)readTile;
@end

@implementation SGRPinnedCard {
    UIView *_holder;
    UIImageView *_cover;
    UIImageView *_icon;   // Spotify's own for an item without a picture, a folder for one
    UILabel *_title;
    __weak UIView *_tile;
    __weak UIImageView *_source;   // the item's own cover
    BOOL _cut, _round;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    _holder = [UIView new];
    _holder.accessibilityIdentifier = @"Artwork.Row.Library";   // what LibraryRows.x and an app look know a cover by
    _holder.backgroundColor = SGRElevated(UIColor.blackColor);
    _holder.layer.cornerCurve = kCACornerCurveContinuous;
    _holder.clipsToBounds = YES;
    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_holder addSubview:_cover];
    _icon = [UIImageView new];
    [_holder addSubview:_icon];
    _title = [UILabel new];
    _title.numberOfLines = 2;
    [self addSubview:_holder];
    [self addSubview:_title];
    return self;
}

- (NSString *)accessibilityLabel { return _tile.accessibilityLabel ?: _title.text; }
- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions { return _tile.accessibilityCustomActions; }

- (void)follow:(UIView *)tile {
    static char kImageKey, kArtworkKey;
    if (_tile && _tile != tile) hide(_tile, NO);
    _tile = tile;
    if (!tile) return;
    hide(tile, YES);
    UIImageView *source = nil;
    UIView *artwork = SGFindRemembered(tile, &kArtworkKey, ^BOOL(UIView *view) { return SGClassEndsWith(view.class, @"Encore9ImageView"); });
    for (UIView *view in artwork.subviews) if ([view isKindOfClass:UIImageView.class]) source = (UIImageView *)view;
    _source = source;
    if (artwork) markRead(artwork);
    __weak SGRPinnedCard *weakSelf = self;
    if (source) SGRObserveImage(source, &kImageKey, ^(UIImageView *view) {
        SGRPinnedCard *card = weakSelf;
        if (card && view == card->_source) [card readTile];
    });
    [self readTile];
}

- (void)readTile {
    static char kNameKey, kPlayingKey;
    UIImageView *source = _source;
    if (source.image != _cover.image) {
        _cover.image = source.image;
        _cut = SGRPictureIsRound(source.image);
    }
    // A tile's picture of an artist is cut to a circle, a card's artwork has the corners of one.
    CGFloat side = source.superview.bounds.size.width;
    BOOL round = _cut || (side > 1 && source.superview.layer.cornerRadius >= side / 2 - 0.5);
    if (round != _round) {
        _round = round;
        _holder.layer.cornerRadius = 0;
        [self.superview setNeedsLayout];   // the cell, whose pass an app look finishes the cover in
    }
    UIView *name = SGFindRemembered(_tile, &kNameKey, ^BOOL(UIView *view) { return [view isKindOfClass:UILabel.class] && [view.accessibilityIdentifier hasSuffix:@"-internal"]; });
    if (name) markRead(name);
    UIView *playing = SGRFindByIdentifier(_tile, @"Shortcut.Card.Home.Content.playback", &kPlayingKey);
    _title.text = ((UILabel *)name).text ?: _tile.accessibilityLabel;
    _title.font = titleFont();
    _title.textColor = (isTile(_tile) ? playing && !playing.hidden : isPlayingColor(((UILabel *)name).textColor)) ? SGColorRGB(SGRAccentRGB()) : SGRPrimary();
    [self setNeedsLayout];
}

// Drawn in this pass and not in readTile, which can run before Spotify has given the item its icon.
- (void)showIcon {
    static char kIconKey;
    UIView *artwork = _source.superview;
    UIView *icon = _source.image || !artwork ? nil : SGFindRemembered(artwork, &kIconKey, ^BOOL(UIView *view) { return SGClassEndsWith(view.class, @"SPTEncoreIconView"); });
    CGSize size = icon.bounds.size;
    _icon.hidden = size.width < 1 || size.height < 1;
    if (_icon.hidden) return;
    _icon.image = [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) { [icon.layer renderInContext:context.CGContext]; }];
    _icon.bounds = (CGRect){CGPointZero, size};
    _icon.center = CGPointMake(CGRectGetMidX(_holder.bounds), CGRectGetMidY(_holder.bounds));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat side = self.bounds.size.width;
    _holder.frame = CGRectMake(0, 0, side, side);
    // An app look may have made a circle of any cover (Theme/LookPages.x).
    if (_round || _holder.layer.cornerRadius < side / 2 - 0.5) _holder.layer.cornerRadius = _round ? side / 2 : SGRRadiusCover;
    [self showIcon];
    CGSize text = [_title sizeThatFits:CGSizeMake(side, CGFLOAT_MAX)];
    _title.frame = CGRectMake(0, side + kTextGap, side, MIN(text.height, MAX(0, self.bounds.size.height - side - kTextGap)));
}
@end

static void dressPin(UICollectionViewCell *cell) {
    static char kTileKey;
    UIView *content = cell.contentView, *row = cell.superview;
    SGRPinnedCard *card = objc_getAssociatedObject(cell, &kCardKey);
    // UIKit scrolls the row in a view of its own. The list's cells lie in the list.
    UIView *tile = !row || [row isKindOfClass:UICollectionView.class] ? nil : SGFindRemembered(content, &kTileKey, ^BOOL(UIView *view) { return isItem(view); });
    if (!tile) {
        if (!card) return;
        [card follow:nil];
        [card removeFromSuperview];
        objc_setAssociatedObject(cell, &kCardKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        content.frame = cell.bounds;
        return;
    }
    if (!card) {
        card = [SGRPinnedCard new];
        objc_setAssociatedObject(cell, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (card.superview != cell) [cell addSubview:card];
    CGFloat side = cell.bounds.size.width;
    CGRect source = isTile(tile) ? CGRectMake(0, 0, side + kTilePadding, side) : cell.bounds;
    if (!CGRectEqualToRect(content.frame, source)) content.frame = source;
    card.frame = cell.bounds;
    [card follow:tile];
    // One group to VoiceOver.
    if (row.accessibilityContainerType != UIAccessibilityContainerTypeSemanticGroup) row.accessibilityContainerType = UIAccessibilityContainerTypeSemanticGroup;
}

%hook _TtC21YourLibrary_CommonKit47YourLibrarySwipeableCollectionViewCellContainer
- (void)layoutSubviews {
    %orig;
    dressPin((UICollectionViewCell *)self);
}
%end

static void readAgain(UIView *view) {
    while (view && ![view isKindOfClass:UICollectionViewCell.class]) view = view.superview;
    if (view) [(SGRPinnedCard *)objc_getAssociatedObject(view, &kCardKey) readTile];
}

// A tile taken for another item, or whose playing mark comes and goes, is laid out again (Home/HomeCards.x).
%hook _TtC19LegacyUI_ECMCoreKit31InteractableLayoutBackingButton
- (void)layoutSubviews {
    %orig;
    if (isItem((UIView *)self)) readAgain((UIView *)self);
}
%end

// A card is not: its name only takes other words or another color, and its artwork gets its corners as it is laid out.
%hook UILabel
- (void)setAttributedText:(NSAttributedString *)text {
    %orig;
    if (objc_getAssociatedObject(self, &kReadKey)) readAgain(self);
}
%end

%hook _TtCE15Encore_MediaKitO16EncoreFoundation6Encore9ImageView
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &kReadKey)) readAgain((UIView *)self);
}
%end

// The button in the pins' heading. On 9.1.90, past four pins, it changes to a grid or a list that this row has no room
// for, and goes; the list has its own beside its sort order. On 9.2.10 it opens the sheet Library layout, and the list's
// is hidden as long as there are pins: it stays, being the only way there.
static void dressHeadings(UIView *list) {
    static char kToggleKey, kListToggleKey;
    UIView *toggle = nil, *listToggle = nil;
    for (UIView *view in list.subviews) {
        // A hidden one is kept for reuse.
        if (view.hidden || !SGClassEndsWith(view.class, @"YourLibraryCollectionReusableViewSupplementaryElementContainer")) continue;
        toggle = toggle ?: SGRFindByIdentifier(view, @"YourLibraryPinnedGrid.layoutToggle", &kToggleKey);
        listToggle = listToggle ?: SGRFindByIdentifier(view, @"YourLibraryContent.gridToggle", &kListToggleKey);
    }
    if (toggle && listToggle) hide(toggle, !listToggle.hidden);
}

%hook _TtC21YourLibrary_CommonKit62YourLibraryCollectionReusableViewSupplementaryElementContainer
- (void)layoutSubviews {
    %orig;
    dressHeadings(((UIView *)self).superview);
}
%end

%hook _TtC28YourLibrary_YourLibraryXImpl30YourLibraryCompositionalLayout
- (id)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)provider configuration:(id)configuration {
    return %orig(^NSCollectionLayoutSection *(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
        NSCollectionLayoutSection *made = provider(section, environment);
        if (section > 0 || !isPins(made)) return made;
        return rowOf(made, environment);
    }, configuration);
}
%end

// Spotify's own switch for the section, Pins section in the sheet Library layout, is kept for each login. With nothing
// stored 9.1.90 reads it as on and 9.2.10 as off. Here it is on for both, and nothing is written: the listener's own
// choice comes first, the sheet shows what is in effect, and with the row off Spotify's answer is back.
%hook NSUserDefaults
- (id)objectForKey:(NSString *)key {
    id stored = %orig;
    return !stored && [key hasSuffix:@"-yourlibrary.pinsSectionEnabled"] ? @YES : stored;
}
%end

// The layout last picked with that button, kept for each account and read as Library opens: the tiles while the row is
// on. What it was waits beside it, under a name of ours, until the row is off again.
static NSString *const kAsideSuffix = @".vitrine.aside";
// Not one of the mod's own names: Reset all settings takes those away, and it is then that the layout has to come back.
static NSString *const kKeptKey = @"vitrine.library.pinLayoutAside";

static void eachPinLayout(NSString *suffix, void (^take)(NSUserDefaults *defaults, NSString *key)) {
    NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
    for (NSString *key in keys) if ([key hasPrefix:@"ios-feature-yourlibraryx-"] && [key hasSuffix:suffix]) take(NSUserDefaults.standardUserDefaults, key);
}

static void pickTiles(void) {
    eachPinLayout(@"-pinsViewMode", ^(NSUserDefaults *defaults, NSString *key) {
        id layout = [defaults objectForKey:key];
        if (!layout || [layout isEqual:@"compactGrid"]) return;
        [defaults setObject:layout forKey:[key stringByAppendingString:kAsideSuffix]];
        [defaults setObject:@"compactGrid" forKey:key];
        SGSetEnabled(kKeptKey, YES);
    });
}

static void giveLayoutBack(void) {
    if (!SGFlag(kKeptKey, NO)) return;
    eachPinLayout([@"-pinsViewMode" stringByAppendingString:kAsideSuffix], ^(NSUserDefaults *defaults, NSString *key) {
        // Another layout than the tiles was picked since.
        NSString *layout = [key substringToIndex:key.length - kAsideSuffix.length];
        if ([[defaults objectForKey:layout] isEqual:@"compactGrid"]) [defaults setObject:[defaults objectForKey:key] forKey:layout];
        [defaults removeObjectForKey:key];
    });
    SGSetEnabled(kKeptKey, NO);
}

BOOL SGRLibraryPinnedRowAvailable(void) {
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    return version && [version compare:@"9.1.90" options:NSNumericSearch] != NSOrderedAscending
        && NSClassFromString(@"_TtC28YourLibrary_YourLibraryXImpl30YourLibraryCompositionalLayout");
}

%ctor {
    if (SGHidden(SGRKeyLibraryPinnedRow) && SGRLibraryPinnedRowAvailable()) SGRedesignForceFlags(@"library pinned row", @{@"ios-feature-yourlibaryx.pinned_grid_style": @"always"});
    if (!SGRedesignedUI() || !SGHidden(SGRKeyLibraryPinnedRow)) giveLayoutBack();
    if (!SGRedesignedUI() || !SGHidden(SGRKeyLibraryPinnedRow) || !SGRLibraryPinnedRowAvailable()) return;
    pickTiles();
    %init;
    SGRequireClasses(@[@"_TtC28YourLibrary_YourLibraryXImpl30YourLibraryCompositionalLayout"]);
}
