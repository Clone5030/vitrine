// Library redesign: the pinned items as a row of large covers over the list (SGRKeyLibraryPinnedRow, off by default).
//
// Spotify 9.1.90 ships a "Pins" group switched off (its flag takes control, always or greater_than_4): pinned items
// leave the list for a section of their own, two compact tiles wide up to four pins, with a button for a grid of cards
// or a list past that. The flag is forced, and the section's layout (section 0 of YourLibraryCompositionalLayout while
// anything is pinned; the list's own sections take the safe area as their inset reference and it does not) is replaced
// by one that scrolls sideways. With nothing pinned Spotify makes no such section, so there is no gap.
//
// The cells stay Spotify's, so a tap, a hold, a drag (Shared/PinOrder) and the sort order are the list's.
// A compact tile (id=Shortcut.Card.Home) is a small cover beside its name: it is kept unseen under a card of ours that shows its cover large over its name,
// and sized so that its own cover comes out the card's size, which is the size Spotify loads the picture at.
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Settings/SGModPage.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRedesign.h"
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

@interface SGRPinnedCard : UIView
- (void)readTile;
@end

@implementation SGRPinnedCard {
    UIView *_holder;
    UIImageView *_cover;
    UILabel *_title;
    __weak UIView *_tile;
    BOOL _round;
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
    _title = [UILabel new];
    _title.numberOfLines = 2;
    [self addSubview:_holder];
    [self addSubview:_title];
    return self;
}

- (NSString *)accessibilityLabel { return _tile.accessibilityLabel ?: _title.text; }
- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions { return _tile.accessibilityCustomActions; }

- (void)show:(UIImage *)image {
    if (image == _cover.image) return;
    _cover.image = image;
    BOOL round = SGRPictureIsRound(image);
    if (round == _round) return;
    _round = round;
    _holder.layer.cornerRadius = 0;
    [self setNeedsLayout];
    [self.superview setNeedsLayout];   // the cell, whose pass an app look finishes the cover in
}

- (void)follow:(UIView *)tile {
    static char kImageKey, kHolderKey;
    _tile = tile;
    UIView *source = nil;
    for (UIView *view in SGRFindByIdentifier(tile, @"Encore.ImageView", &kHolderKey).subviews) if ([view isKindOfClass:UIImageView.class]) source = view;
    [self show:((UIImageView *)source).image];
    __weak SGRPinnedCard *weakSelf = self;
    if (source) SGRObserveImage((UIImageView *)source, &kImageKey, ^(UIImageView *view) {
        SGRPinnedCard *card = weakSelf;
        if (!card || ![view isDescendantOfView:card->_tile]) return;
        [card show:view.image];
        [card readTile];
    });
    [self readTile];
}

- (void)readTile {
    static char kNameKey, kPlayingKey;
    UIView *name = SGRFindByIdentifier(_tile, @"Shortcut.Card.Home.Content.title-internal", &kNameKey);
    UIView *playing = SGRFindByIdentifier(_tile, @"Shortcut.Card.Home.Content.playback", &kPlayingKey);
    _title.text = [name isKindOfClass:UILabel.class] ? ((UILabel *)name).text : _tile.accessibilityLabel;
    _title.font = titleFont();
    _title.textColor = playing && !playing.hidden ? SGColorRGB(SGRAccentRGB()) : SGRPrimary();
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat side = self.bounds.size.width;
    _holder.frame = CGRectMake(0, 0, side, side);
    // An app look may have made a circle of any cover (Theme/LookPages.x).
    if (_round || _holder.layer.cornerRadius < side / 2 - 0.5) _holder.layer.cornerRadius = _round ? side / 2 : SGRRadiusCover;
    CGSize text = [_title sizeThatFits:CGSizeMake(side, CGFLOAT_MAX)];
    _title.frame = CGRectMake(0, side + kTextGap, side, MIN(text.height, MAX(0, self.bounds.size.height - side - kTextGap)));
}
@end

static void dressPin(UICollectionViewCell *cell) {
    static char kTileKey;
    UIView *tile = SGRFindByIdentifier(cell.contentView, @"Shortcut.Card.Home", &kTileKey);
    SGRPinnedCard *card = objc_getAssociatedObject(cell, &kCardKey);
    if (!tile) {
        [card removeFromSuperview];
        return;
    }
    if (!card) {
        card = [SGRPinnedCard new];
        objc_setAssociatedObject(cell, &kCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (card.superview != cell) [cell addSubview:card];
    SGRSuppress(tile);
    CGFloat side = cell.bounds.size.width;
    CGRect source = CGRectMake(0, 0, side + kTilePadding, side);
    if (!CGRectEqualToRect(cell.contentView.frame, source)) cell.contentView.frame = source;
    card.frame = cell.bounds;
    [card follow:tile];
    // One group to VoiceOver.
    UIView *row = cell.superview;
    if (row.accessibilityContainerType != UIAccessibilityContainerTypeSemanticGroup) row.accessibilityContainerType = UIAccessibilityContainerTypeSemanticGroup;
}

%hook _TtC21YourLibrary_CommonKit47YourLibrarySwipeableCollectionViewCellContainer
- (void)layoutSubviews {
    %orig;
    dressPin((UICollectionViewCell *)self);
}
%end

// A tile taken for another item, or whose playing mark comes and goes, is laid out again (Home/HomeCards.x).
%hook _TtC19LegacyUI_ECMCoreKit31InteractableLayoutBackingButton
- (void)layoutSubviews {
    %orig;
    UIView *view = (UIView *)self;
    if (![view.accessibilityIdentifier isEqualToString:@"Shortcut.Card.Home"]) return;
    while (view && ![view isKindOfClass:UICollectionViewCell.class]) view = view.superview;
    if (view) [(SGRPinnedCard *)objc_getAssociatedObject(view, &kCardKey) readTile];
}
%end

// Spotify's button for its other layouts, shown past four pins: a grid and a list that this row has no room for.
%hook _TtC21YourLibrary_CommonKit62YourLibraryCollectionReusableViewSupplementaryElementContainer
- (void)layoutSubviews {
    %orig;
    static char kToggleKey;
    UIView *toggle = SGRFindByIdentifier((UIView *)self, @"YourLibraryPinnedGrid.layoutToggle", &kToggleKey);
    if (toggle) SGRSuppress(toggle);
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
        [defaults setObject:[defaults objectForKey:key] forKey:[key substringToIndex:key.length - kAsideSuffix.length]];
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
