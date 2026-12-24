// The labels are those Home and Recents gave their cards in Spotify 9.1.90, where a playlist somebody named DJ reads
// almost like Spotify's own. Prints ok or FAIL per check and exits 1 if one failed.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGViewTree.h"
#import "Shared/Player/DJArtworkIdentity.h"

static double sg_now = 1000;
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) { return sg_now; }
CFTimeInterval CACurrentMediaTime(void) { return sg_now; }

static int failures;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    failures += !ok;
}

static char kDJCheckKey;
#include "section.inc"

@interface DJMDCView : UIView @end
@implementation DJMDCView @end
@interface HarnessPlaceholderView : UIView @end
@implementation HarnessPlaceholderView @end

// Spotify's cell for a section of Home, and what HomeSections.x's hook on it calls besides the search for the DJ.
@interface HarnessCell : UICollectionViewCell
@property (nonatomic, copy) void (^whileSizing)(void);
@end
@interface _TtC12Element_List18CollectionViewCell : HarnessCell @end
@implementation HarnessCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    if (self.whileSizing) self.whileSizing();
    return attributes;
}
@end
@implementation _TtC12Element_List18CollectionViewCell @end

typedef NS_ENUM(NSInteger, SGRHomeKind) { SGRHomeKindOther, SGRHomeKindKeep, SGRHomeKindDrop };
enum { SGRHomeProbeSections };
static BOOL sg_kindWasDJ;
static char kCollapsedKey;
static SGRHomeKind kindOf(UIView *content, Class *root, BOOL isDJ) { sg_kindWasDJ = isDJ; return SGRHomeKindOther; }
static BOOL isSection(UIView *content) { return YES; }
static void dropDJHeading(UIView *content, BOOL isDJ) {}
static void logKind(SGRHomeKind kind, Class root) {}
static void collapse(UICollectionViewCell *cell, CGFloat natural) {}
static void expand(UICollectionViewCell *cell) {}
static void markDropped(UICollectionViewCell *cell, NSInteger index, BOOL dropped) {}
static BOOL SGRHomeFollowingFeed(UIView *cell) { return NO; }
static BOOL SGRHomeLook(void) { return NO; }
BOOL SGRContentHeld(UICollectionViewCell *cell) { return NO; }
static CFTimeInterval SGRHomeProbeBegin(void) { return 0; }
static void SGRHomeProbeEnd(int probe, CFTimeInterval began) {}
static const CGFloat SGRHomeTileRadius = 6;
const CGFloat SGRRadiusCover = 8;   // SGRTokens.m
#include "drawing.inc"
#include "cell.inc"

// A card whose window the check sets: a program that is no app can make none.
@interface HarnessCard : UIView
@property (nonatomic, strong) id shownIn;
@end
@implementation HarnessCard
- (UIWindow *)window { return self.shownIn; }
@end

static HarnessCard *card(NSString *kind, NSString *label) {
    HarnessCard *card = [HarnessCard new];
    card.accessibilityIdentifier = kind;
    card.accessibilityLabel = label;
    return card;
}

static UIImage *image(void) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4, 4)] imageWithActions:^(UIGraphicsImageRendererContext *context) { UIRectFill(CGRectMake(0, 0, 4, 4)); }];
}

// Who a card is, by its label.
static void publishers(void) {
    NSString *home = @"Components.UI.HomeCard", *recents = @"Components.UI.RecentsListRow", *shortcut = @"Shortcut.Card.Home";
    NSArray *cases = @[
        @[home, @"DJ, Playlist, Spotify", @YES], @[shortcut, @"DJ, Playlist, Spotify", @YES], @[home, @"DJ, Playlist, Some User", @NO],
        @[recents, @"DJ. 51 songs played, Playlist, Spotify", @YES], @[recents, @"DJ. Playlist, Spotify", @YES],
        @[recents, @"DJ. Playlist, Some User", @NO], @[home, @"DJ, Playlist, Spotify, Playlist, Some User", @NO],
        @[home, @"DJ, Playlist", @NO], @[home, @"DJ, Playlist, ", @NO], @[home, @"My DJ, Playlist, Spotify", @NO],
        @[home, @"DJ, Playlist, Spotify Likes", @NO], @[@"Another.Card", @"DJ, Playlist, Spotify", @NO],
    ];
    for (NSArray *c in cases) {
        UIView *row = card(c[0], c[1]), *holder = [UIView new];
        [row addSubview:holder];
        BOOL retry = NO, early = SGDJArtworkNeedsPlaceholder(row, holder, &retry);
        sg_now += 0.9;
        BOOL late = SGDJArtworkNeedsPlaceholder(row, holder, NULL), theirs = [c[2] boolValue];
        check(!early && retry == theirs && late == theirs && SGDJArtworkIsConfirmedCard(row) == theirs,
              [NSString stringWithFormat:@"\"%@\" on %@ is %@", c[1], c[0], theirs ? @"Spotify's DJ" : @"not taken for it"]);
    }
}

// What else tells Spotify's DJ, where the label names no publisher.
static void otherSigns(void) {
    UIView *plain = card(@"Components.UI.HomeCard", @"DJ");
    check(!SGDJArtworkIsConfirmedCard(plain), @"a card titled DJ and no more is not taken for it");
    UIView *address = card(@"Components.UI.HomeCard", @"DJ"), *inside = [UIView new];
    inside.accessibilityIdentifier = @"spotify:playlist:37i9dQZF1EYkqdzj48dyYq";
    [address addSubview:inside];
    check(SGDJArtworkIsConfirmedCard(address), @"one with the DJ's address inside is");
    UIView *made = card(@"Components.UI.HomeCard", @"DJ"), *hint = [UIView new];
    hint.accessibilityLabel = @"Made for you";
    [made addSubview:hint];
    check(SGDJArtworkIsConfirmedCard(made), @"one made for you is");
    UIView *theirs = card(@"Components.UI.HomeCard", @"DJ, Playlist, Some User"), *phrase = [UIView new];
    phrase.accessibilityLabel = @"Your own personal DJ";
    [theirs addSubview:phrase];
    check(!SGDJArtworkIsConfirmedCard(theirs), @"but another publisher settles it, whatever is inside");
    UIView *component = [DJMDCView new];
    component.accessibilityLabel = @"DJ";
    check(SGDJArtworkIsConfirmedCard(component), @"Spotify's own DJ component is");

    // The answer is kept for one frame at 120 Hz, and not past a new label.
    UIView *kept = card(@"Components.UI.HomeCard", @"DJ"), *later = [UIView new];
    BOOL first = SGDJArtworkIsConfirmedCard(kept);
    later.accessibilityLabel = @"Your AI DJ";
    [kept addSubview:later];
    BOOL same = SGDJArtworkIsConfirmedCard(kept);
    sg_now += 0.01;
    check(!first && !same && SGDJArtworkIsConfirmedCard(kept), @"what mounts later is seen on the next frame");
    HarnessCard *renamed = card(@"Components.UI.HomeCard", @"DJ"), *moved = card(@"Components.UI.HomeCard", @"DJ");
    BOOL early = SGDJArtworkIsConfirmedCard(renamed) || SGDJArtworkIsConfirmedCard(moved);
    for (UIView *each in @[renamed, moved]) {
        UIView *sign = [UIView new];
        sign.accessibilityLabel = @"Your AI DJ";
        [each addSubview:sign];
    }
    renamed.accessibilityIdentifier = @"Components.UI.RecentsListRow";
    moved.shownIn = [UIView new];
    check(!early && SGDJArtworkIsConfirmedCard(renamed) && SGDJArtworkIsConfirmedCard(moved), @"and so is one that got another identifier or window");
    moved.shownIn = nil;
    kept.accessibilityLabel = @"DJ, Playlist, Some User";
    check(!SGDJArtworkIsConfirmedCard(kept), @"a cell given another card is looked at again at once");
}

// SGDJArtworkNeedsPlaceholder on its own: 0.8 s without Spotify's artwork, and not once that came. Both looks ask it only
// about a card that is not confirmed.
static void covers(void) {
    UIView *row = card(@"Components.UI.HomeCard", @"DJ, Playlist, Spotify"), *holder = [UIView new];
    [row addSubview:holder];
    UIImageView *ours = [UIImageView new];
    ours.accessibilityIdentifier = @"SGR.DJArtwork";
    ours.image = image();
    HarnessPlaceholderView *placeholder = [HarnessPlaceholderView new];
    placeholder.layer.contents = (__bridge id)image().CGImage;
    [holder addSubview:placeholder];
    BOOL early = SGDJArtworkNeedsPlaceholder(row, holder, NULL);
    sg_now += 0.7;
    early |= SGDJArtworkNeedsPlaceholder(row, holder, NULL);
    sg_now += 0.2;
    BOOL late = SGDJArtworkNeedsPlaceholder(row, holder, NULL);
    [holder addSubview:ours];
    check(!early && late && SGDJArtworkNeedsPlaceholder(row, holder, NULL), @"the cover comes after 0.8 s, Spotify's placeholder and the cover itself not counted as artwork");
    UIImageView *native = [UIImageView new];
    native.image = image();
    [holder addSubview:native];
    BOOL gone = !SGDJArtworkNeedsPlaceholder(row, holder, NULL);
    [native removeFromSuperview];
    sg_now += 2;
    check(gone && !SGDJArtworkNeedsPlaceholder(row, holder, NULL), @"Spotify's own takes its place at once, for good");

    UIView *next = card(@"Components.UI.HomeCard", @"DJ, Playlist, Spotify");
    [next addSubview:holder];
    BOOL retry = NO, inherited = SGDJArtworkNeedsPlaceholder(next, holder, &retry);
    sg_now += 0.9;
    check(!inherited && retry && SGDJArtworkNeedsPlaceholder(next, holder, NULL), @"in another card the wait starts over");

    UIView *layered = [UIView new];
    layered.layer.contents = (__bridge id)image().CGImage;
    BOOL drawn = SGDJArtworkNeedsPlaceholder(row, layered, NULL);
    sg_now += 2;
    check(!drawn && !SGDJArtworkNeedsPlaceholder(row, layered, NULL), @"artwork drawn into a layer counts as Spotify's");
}

static void enclosing(void) {
    UIView *first = card(@"Components.UI.HomeCard", @"DJ"), *second = card(@"Components.UI.RecentsListRow", @"DJ"), *wrapper = [UIView new], *holder = [UIView new];
    [wrapper addSubview:holder];
    BOOL none = !SGDJArtworkEnclosingCard(holder);
    [first addSubview:wrapper];
    sg_now += 0.3;
    BOOL found = SGDJArtworkEnclosingCard(holder) == first;
    [second addSubview:wrapper];
    check(none && found && SGDJArtworkEnclosingCard(holder) == second, @"an image's card is found once mounted, and again when its wrapper moves to another");
}

// Home's section with the DJ, kept on its cell.
static void sections(void) {
    UICollectionViewCell *cell = [[UICollectionViewCell alloc] initWithFrame:CGRectZero];
    UIView *root = [UIView new], *deep = [UIView new], *deeper = [UIView new];
    [root addSubview:deep];
    [deep addSubview:deeper];
    BOOL before = sectionContainsDJ(cell, root);
    [deeper addSubview:[DJMDCView new]];   // too deep for the root's shape to tell
    BOOL soon = sectionContainsDJ(cell, root);
    sg_now += 0.3;
    check(!before && !soon && sectionContainsDJ(cell, root), @"a section without the DJ is searched again after 0.25 s");
    sg_now += 10;
    check(sectionContainsDJ(cell, root), @"one with it stays found");
    check(!sectionContainsDJ(cell, [UIView new]), @"another root in the cell is searched at once");
    UIView *filling = [UIView new];
    BOOL empty = sectionContainsDJ(cell, filling);
    [filling addSubview:[DJMDCView new]];
    check(!empty && sectionContainsDJ(cell, filling), @"and so is one that got another child");
    UICollectionView *list = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:[UICollectionViewFlowLayout new]];
    [list addSubview:[DJMDCView new]];
    check(!sectionContainsDJ(cell, list), @"a shelf's own list is not searched");
    check(!sectionContainsDJ(cell, nil) && !objc_getAssociatedObject(cell, &kDJCheckKey), @"a cell with no root keeps nothing");
}

// The mod's cover in one look: on the DJ's card alone, once, over what Spotify adds, and gone when the cell is another's.
static void drawing(NSString *look, void (*draw)(UIView *), UIImage *__strong *cover, CGFloat radius, UIView *(^overlayOf)(UIView *)) {
    *cover = image();
    UIView *row = card(@"Components.UI.HomeCard", @"DJ, Playlist, Spotify"), *holder = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
    [row addSubview:holder];
    draw(holder);
    UIImageView *overlay = (UIImageView *)overlayOf(holder);
    check(overlay && overlay.superview == holder && overlay.image == *cover && CGRectEqualToRect(overlay.frame, holder.bounds) && overlay.layer.cornerRadius == radius,
          [look stringByAppendingString:@": the DJ's card gets the cover, with its corners"]);
    draw(holder);
    [holder addSubview:[UIView new]];
    holder.bounds = CGRectMake(0, 0, 60, 60);
    draw(holder);
    check(overlayOf(holder) == overlay && holder.subviews.count == 2 && holder.subviews.lastObject == overlay && CGRectEqualToRect(overlay.frame, holder.bounds),
          [look stringByAppendingString:@": laid out again it is the same one, in front and as large as the image"]);
    row.accessibilityLabel = @"DJ, Playlist, Some User";
    draw(holder);
    check(!overlay.superview && !overlayOf(holder) && holder.subviews.count == 1, [look stringByAppendingString:@": the cell given another playlist loses it"]);
    row.accessibilityLabel = @"DJ, Playlist, Spotify";
    draw(holder);
    check(overlayOf(holder).superview == holder && holder.subviews.count == 2, [look stringByAppendingString:@": and gets it again for the DJ"]);
}

// Home's own cell (HomeSections.x) through the hook: which root it tells apart, and what it forgets for the next section.
static void cells(void) {
    CGRect frame = CGRectMake(0, 0, 100, 100);
    HarnessCell *cell = [[objc_getClass("_TtC12Element_List18CollectionViewCell") alloc] initWithFrame:frame];
    UIView *outer = [UIView new], *plain = [UIView new], *dj = [UIView new], *deep = [UIView new];
    [cell.contentView addSubview:outer];
    [outer addSubview:plain];
    [dj addSubview:deep];
    [deep addSubview:[DJMDCView new]];
    UICollectionViewLayoutAttributes *attributes = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
    [cell preferredLayoutAttributesFittingAttributes:attributes];
    BOOL none = !sg_kindWasDJ;
    cell.whileSizing = ^{ [plain removeFromSuperview]; [outer addSubview:dj]; };
    [cell preferredLayoutAttributesFittingAttributes:attributes];
    cell.whileSizing = nil;
    check(none && sg_kindWasDJ, @"a section whose DJ comes in while Spotify sizes it is the DJ's");
    // The next section in the same root, alike down to where the root's shape is told.
    [deep.subviews.firstObject removeFromSuperview];
    [deep addSubview:[UIView new]];
    [cell prepareForReuse];
    [cell preferredLayoutAttributesFittingAttributes:attributes];
    check(!sg_kindWasDJ, @"a cell used again is searched anew");
}

int main(void) {
    @autoreleasepool {
        publishers();
        otherSigns();
        covers();
        enclosing();
        sections();
        drawing(@"native", SGDJDraw, &SGDJCover, 4, ^(UIView *holder) { return (UIView *)objc_getAssociatedObject(holder, &SGDJOverlayKey); });
        drawing(@"redesign", SGRDJDraw, &SGRDJCover, SGRRadiusCover, ^(UIView *holder) { return (UIView *)objc_getAssociatedObject(holder, &SGRDJOverlayKey); });
        cells();
    }
    printf(failures ? "FAILED: %d\n" : "all passed\n", failures);
    return failures ? 1 : 0;
}
